import 'dart:async' show unawaited;

import '../controllers/subscription_controller.dart';
import '../models/direction.dart';
import 'l10n/locale_controller.dart';
import 'outside_edits.dart';
import 'pending_group_picks.dart';
import 'settings_storage.dart';
import 'link_groups/link_group_texts.dart';

/// §275 — единственная точка мутации Направлений для кода приложения.
///
/// Инвариант §248: storage-heal detour-ссылок ОБЯЗАН зеркалиться в in-memory
/// `_entries` контроллера — storage уже вылечен, но `_entries` живёт с init(),
/// и без сброса следующий `_persist()` (rename, toggle члена, авто-refresh)
/// воскресил бы вылеченную ссылку на диске, а `generateConfig()` собрал бы
/// конфиг с ней вопреки показанному юзеру уведомлению.
///
/// Инвариант держался на внимательности в каждом call-site и разъехался:
/// `POST /directions` лечил storage и не зеркалил (heal отменялся следующим
/// persist'ом). Нарушение невидимо — storage корректен, тесты зелёные,
/// расходится только зеркало, а стреляет через несвязанный `_persist()`
/// позже, поэтому ревью его структурно не ловит.
///
/// Здесь heal и ресинк — одна операция, разделить их вызывающий не может.
/// Голые `SettingsStorage.updateDirection/deleteDirection` помечены
/// `@visibleForTesting`: новый вызов из `lib/` теперь жёлтый в IDE и красный
/// в CI-analyze (гоняется на весь проект), то есть «забыл» ловится сразу,
/// а не тихо потом.
///
/// Чего класс НЕ закрывает (осознанно):
/// - bulk-overwrite (`setDirections`) heal не даёт — но проходит через явный
///   `bulkReplace` (§292), чтобы `setDirections` тоже стал `@visibleForTesting`;
/// - `sub == null` (контроллер ещё не готов) — ресинк молча пропускается,
///   это законно: без контроллера нет и `_entries`, которые расходятся;
/// - третий род ссылки — `include[]` (§393 A3) — закрыт: storage-heal живёт в
///   `_deleteDirection`, а зеркало для экранного буфера Направлений выдаётся
///   тем же классом ([clearIncludeRefs]), потому что `include` — ЕДИНСТВЕННЫЙ
///   род ссылки, живущий не в чужом storage-ключе, а в самом списке
///   Направлений: экран держит его копию в `_directions` и после мутации
///   перезаписывает диск через [bulkReplace] — без зеркала stale-буфер
///   воскресил бы вычеркнутый тег.
class DirectionMutations {
  const DirectionMutations._();

  /// Создать Направление. Heal'ов не даёт (новый тег ни на что не ссылается),
  /// поэтому [DirectionHealResult] не возвращает — симметрия с
  /// `SettingsStorage.addDirection`.
  ///
  /// §393 A3 — [tag] опционален (по умолчанию первый свободный `vpn-N`).
  /// throws [StateError] на конфликте тега (`empty`/`reserved`/`duplicate`/
  /// `auto_twin`, см. `directionTagConflict`). Лимита на количество нет.
  static Future<Direction> add({String? label, String? tag}) async {
    // ignore: invalid_use_of_visible_for_testing_member
    final made = await SettingsStorage.addDirection(label: label, tag: tag);
    unawaited(PendingGroupPicks.created(made.tag));
    return made;
  }

  /// Сохранить Направление + зеркальный ресинк. [sub] — контроллер (nullable:
  /// Debug API может отработать до готовности UI).
  ///
  /// throws [StateError] если Направления нет в storage.
  static Future<DirectionHealResult> update(
    Direction direction,
    SubscriptionController? sub,
  ) async {
    // ignore: invalid_use_of_visible_for_testing_member
    final healed = await SettingsStorage.updateDirection(direction);
    _resync(healed, direction.tag, sub);
    return healed;
  }

  /// Правка [edited], начатая с [opened], поверх записанного сейчас: чего
  /// человек не трогал, остаётся как есть. `null` — Направления больше нет.
  static Future<Direction?> overCurrent(
      Direction opened, Direction edited) async {
    final now = (await SettingsStorage.getDirections())
        .where((d) => d.tag == edited.tag)
        .firstOrNull;
    if (now == null) return null;
    final base = opened.toJson(), theirs = now.toJson();
    if (sameStored(base, theirs)) return edited;
    final merged = mergeOutside(base, edited.toJson(), theirs);
    return Direction.fromJson((merged! as Map).cast<String, dynamic>());
  }

  /// Удалить Направление + зеркальный ресинк. [to] — цель замены для правил,
  /// `route_final` и DNS-серверов (задача 783), по умолчанию vpn-1.
  ///
  /// throws [StateError] на vpn-1 (неудаляем), [ArgumentError] на цели не из
  /// [deleteReplacementTags].
  static Future<DirectionHealResult> delete(
    String tag,
    SubscriptionController? sub, {
    String to = 'vpn-1',
  }) async {
    // ignore: invalid_use_of_visible_for_testing_member
    final healed = await SettingsStorage.deleteDirection(tag, to: to);
    _resync(healed, tag, sub);
    // §393 D2 — Направление тоже бывает ПОЗИЦИЕЙ цепочки: удалили его →
    // позиция уходит, цепочка живёт дальше. Счётчик едет вместе с
    // rules/detours/includes и показывается тем же snackbar'ом.
    final chains = await SettingsStorage.healChainHops(tag);
    return (
      rules: healed.rules,
      detours: healed.detours,
      includes: healed.includes,
      chainPositions: chains.positions,
      dnsServers: healed.dnsServers,
      groups: healed.groups,
    );
  }

  /// §292 — bulk-перезапись всего списка Направлений БЕЗ heal'а. Явный heal-free
  /// путь для трёх легитимных call-site'ов, которые не могут повесить ссылку:
  ///   • routing_screen — уже застейдженный список (heal сделан ранее по мутации);
  ///   • routing_srs_cache — staging-буфер экрана (flush mixin'ом на dispose);
  ///   • debug /directions reorder — тот же набор тегов, только порядок.
  /// Существование этого метода позволяет пометить `SettingsStorage.setDirections`
  /// `@visibleForTesting` (§275): голый bulk-overwrite из `lib/` теперь красный
  /// в CI, а осознанно heal-free случай проходит через названный вход.
  static Future<void> bulkReplace(
    List<Direction> directions, {
    bool flush = true,
  }) =>
      // ignore: invalid_use_of_visible_for_testing_member
      SettingsStorage.setDirections(directions, flush: flush);

  /// §292 — локализованные части heal-сообщения из [DirectionHealResult].
  /// Единый источник строк «N rule reference(s) switched to vpn-1» /
  /// «M detour reference(s) reset to None» — раньше дублировались дословно в
  /// `routing_screen._notifyHealed` (сырые строки) и `node_list` (l10n). Обе
  /// части нулевые → пустой список (call-site решает, показывать ли SnackBar).
  /// Обрамление (lead / join-разделитель) остаётся за call-site'ом.
  static List<String> healMessageParts(DirectionHealResult healed) => [
        if (healed.rules > 0)
          getLocalText.s(
              '%s rule reference(s) switched to vpn-1', '${healed.rules}'),
        if (healed.detours > 0)
          getLocalText.s(
              '%s detour reference(s) reset to None', '${healed.detours}'),
        // §393 A3 — третий род ссылки: удалённое Направление вычеркнуто из
        // `include` остальных.
        if (healed.includes > 0)
          getLocalText.s('%s direction option(s) removed', '${healed.includes}'),
        // §393 D2 — четвёртый род ссылки: удалённое Направление вычеркнуто из
        // ПОЗИЦИЙ цепочек. Сами цепочки остались, но маршрут стал короче —
        // молчать об этом нельзя.
        if (healed.chainPositions > 0)
          getLocalText.s(
              '%s chain position(s) removed', '${healed.chainPositions}'),
        // §441 — пятый род: DNS-сервер называл Направление (переменная типа
        // `outbound` у template, `body.detour` у user). Сервер переведён на
        // vpn-1, а не выпал на сборке.
        if (healed.dnsServers > 0)
          getLocalText.s(
              '%s DNS server(s) switched to vpn-1', '${healed.dnsServers}'),
        // Фича 033 (P5) — шестой род: член группы из ссылок снят (не уходит
        // на vpn-1).
        if (healed.groups.isNotEmpty) linkGroupsTouchedPart(healed.groups),
      ];

  /// Ресинк идемпотентен (`clearDetourDirectionRefs` → `healed == null`, когда
  /// чистить нечего), но гейт по счётчику оставлен: он документирует связь
  /// «storage вылечил N ссылок → зеркалим ровно этот tag».
  static void _resync(
    DirectionHealResult healed,
    String tag,
    SubscriptionController? sub,
  ) {
    if (healed.detours > 0) sub?.syncDetourDirectionRefsCleared(tag);
  }
}
