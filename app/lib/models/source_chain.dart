// §393 C1 — источник-цепочка хопов (SPEC 110).
//
// Цепочка — это МАРШРУТ («клиент → хоп 1 → хоп 2 → … → цель»), а не точка
// ВЫБОРА между маршрутами. Поэтому она живёт третьим типом ИСТОЧНИКА рядом с
// подпиской и сервером, а Направлением не является (§393 L5 — лаунчер прошёл
// через неверную модель и переносил её, SPEC 110 «Ревизия»).
//
// Для остального приложения цепочка выглядит УЗЛОМ: попадает в общий пул,
// отбирается фильтрами Направлений наравне с серверами подписки, эмитится
// одним outbound'ом типа `chain`.
//
// Канон — `contract/schema/source_chain.schema.json`; эталон реализации —
// `configtypes.SourceChain` лаунчера. Имена полей повторяют ядро
// (`option.ChainOutboundOptions` форка, `option/chain_lx.go`) везде, кроме
// [hops]: ключ ядра `outbounds` рядом с составом группы читался бы как то же
// самое, а смысл у него другой (позиции маршрута, не взаимозаменяемые опции).
// В конфиг [hops] уходит именно под ключом `outbounds` — форма ядра неизменна.

import 'package:collection/collection.dart';

import '../services/json_clone.dart' show deepCloneJson;
import 'codec/node_link_record.dart' show nodeLinkToRecord;
import 'core_reject_verdict.dart' show StoredWarning;
import 'node_link.dart';

/// Значение поля `type` эмитируемого outbound'а. Ядро без тега сборки
/// `with_lx_chain` этот тип не знает и отвергает конфиг ЦЕЛИКОМ (§393 C5).
const String kChainOutboundType = 'chain';

// §761 — `idle_timeout`, `strip_evasion`, `strip` у цепочки сняты (ядро
// v1.14.4-lx.37-rc.2 отвергает их, контракт 1.1.184): модель их не держит,
// чтение старой записи или бэкапа их молча отбрасывает, запись не пишет.

/// Источник-цепочка: маршрут через несколько позиций подряд.
///
/// Неизменяемая модель, как [Direction]: мутации идут через [copyWith], а
/// хранение — записями `kind: chain` в `sources[]` в
/// `lxbox_settings.json` (§439/§509, кодек `codec/chain_record.dart`). Место
/// цепочки в общем списке источников — индекс записи, поля позиции нет.
class SourceChain {
  const SourceChain({
    required this.tag,
    this.enabled = true,
    this.hops = const [],
    this.rewrite = const {},
    this.folderId = '',
    this.warnings = const [],
  });

  /// Тег будущего outbound'а — он же id записи и ЕДИНСТВЕННОЕ имя цепочки
  /// (§594: отдельной подписи нет — фильтр Направления видит то же имя, что
  /// пользователь). §609 — редактируется, как тег узла: ссылки на старый тег
  /// (позиции ДРУГИХ цепочек, правила, `route_final`, detour, DNS)
  /// переписывает `SettingsStorage.renameChain`.
  final String tag;

  /// Выключенная цепочка не эмитится и не попадает в пул — как выключенная
  /// подписка. Ссылка на неё из другой цепочки деградирует ту цепочку
  /// целиком (`chain_hop_missing`), потому что маршрут без хопа — другой
  /// маршрут.
  final bool enabled;

  /// Позиции В ПОРЯДКЕ ПАКЕТА: `[0]` — первый хоп от клиента, последняя —
  /// та, чей адрес видит цель.
  ///
  /// НЕ «кто через кого»: у `detour` стрелка смотрит в обратную сторону, и
  /// перепутать их значит собрать РАБОТАЮЩИЙ, но не тот маршрут (SPEC 110
  /// T3) — ошибка, которую пользователь заметит только по геолокации.
  ///
  /// Позицией может быть узел, группа подписки, Направление, служебный тег
  /// шаблона или ДРУГАЯ ЦЕПОЧКА (только позицией 0 и только объявленная ВЫШЕ
  /// по списку — этим порядком исключены циклы между цепочками).
  ///
  /// Позиция — ссылка на узел (D-112): узел папки или подписки и группа
  /// подписки — пара `{id контейнера, сырой тег}`, остальное — корневая
  /// `{tag}`. Финальный тег позиции вычисляет сборка.
  ///
  /// Инварианты ядра (`protocol/chain/chain.go:85-100`): минимум две
  /// позиции, непустые, без повторов, без ссылки на саму цепочку. Нарушение
  /// ЛЮБОГО не даёт стартовать ВСЕМУ конфигу, а не одной цепочке, — поэтому
  /// проверяет их [chainEmitError], и не прошедшая цепочка не эмитится вовсе.
  final List<NodeLink> hops;

  /// JSON merge-patch (RFC 7396) поверх опций узла, ключ — тип outbound'а.
  /// Применяется к узлам позиций со второй.
  ///
  /// Формой не правится и правиться не должен: произвольный патч по всем
  /// типам протоколов урезанная форма молча потеряла бы. `null`-значение
  /// внутри патча УДАЛЯЕТ ключ (RFC 7396) — поэтому хранится и переживает
  /// round-trip как есть, без «чистки пустого».
  final Map<String, dynamic> rewrite;

  /// `id` папки, в которой лежит цепочка; пусто — корень списка источников.
  ///
  /// Как у лаунчера: цепочка в папке — узел её `nodes[]` (BACKUP.md,
  /// `sources[].nodes[]` — «узлы всех видов»). В памяти цепочки остаются
  /// одним списком в порядке источников, а раскладку по папкам делает
  /// единственный читатель/писатель `sources[]` (`sources_rules.dart`).
  /// Сборке папка безразлична, кроме одного: цепочка выключенной папки не
  /// эмитится. Префикс и detour папки к цепочке не применяются (у лаунчера
  /// так же: `FolderDetour` пропускает Chain).
  ///
  /// Меняется только переносом (`SettingsStorage.moveChainToFolder`): правка
  /// и переименование держат папку записанной цепочки.
  final String folderId;

  bool get inFolder => folderId.isNotEmpty;

  /// Хранимые записи отчёта, как у сервера: сегодня это вердикт ядра
  /// `core_rejected` у цепочки, которую выключила страховка. Ведёт их
  /// хранилище (`_updateChain`), правка их не передаёт.
  final List<StoredWarning> warnings;

  SourceChain copyWith({
    String? tag,
    bool? enabled,
    List<NodeLink>? hops,
    Map<String, dynamic>? rewrite,
    String? folderId,
    List<StoredWarning>? warnings,
  }) =>
      SourceChain(
        // §609 — тег редактируется (как у узлов); ссылки на старый тег
        // переписывает `SettingsStorage.renameChain`, не copyWith.
        tag: tag ?? this.tag,
        enabled: enabled ?? this.enabled,
        hops: hops ?? this.hops,
        rewrite: rewrite ?? this.rewrite,
        folderId: folderId ?? this.folderId,
        warnings: warnings ?? this.warnings,
      );

  /// Канон `source_chain.schema.json`: маршрут и его настройки, без полей
  /// записи источника (`tag`, `enabled`).
  /// Пустой `rewrite` ключа не создаёт.
  Map<String, dynamic> toCanonJson() => {
        'hops': [for (final h in hops) nodeLinkToRecord(h)],
        if (rewrite.isNotEmpty) 'rewrite': deepCloneJson(rewrite),
      };

  static const _eq = DeepCollectionEquality();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SourceChain &&
          tag == other.tag &&
          enabled == other.enabled &&
          _eq.equals(hops, other.hops) &&
          _eq.equals(rewrite, other.rewrite) &&
          folderId == other.folderId &&
          _eq.equals(warnings, other.warnings));

  @override
  int get hashCode => Object.hash(tag, enabled, _eq.hash(hops),
      _eq.hash(rewrite), folderId, _eq.hash(warnings));
}

/// §393 D2 — итог вычистки позиций: сколько ПОЗИЦИЙ снято и список цепочек
/// после вычистки.
///
/// `positions` — счётчик для того же механизма, что rules/detours/includes
/// (§202/§248): snackbar пользователю, `healed`-блок в ответе Debug API.
/// Он обязан быть виден: цепочка 3+ хопов после вычистки эмитится
/// УКОРОЧЕННЫМ маршрутом, и молча подменить маршрут нельзя.
/// `touched` — теги задетых цепочек (диагностика Debug API: агент видит
/// последствие сразу, а не по пропавшему узлу).
typedef ChainHealResult = ({
  List<SourceChain> chains,
  int positions,
  List<String> touched,
});

/// §393 D2 — снять позиции, ссылающиеся на корневое имя [deletedTag]
/// (Направление, цепочка), из всех [chains].
///
/// Вычищается ПОЗИЦИЯ, а не цепочка (директива оператора 24.08): осознанное
/// удаление источника — высказывание про состав, и маршрут переживает его
/// укороченным. До D2 ссылки не чистились вовсе и цепочка с висячей позицией
/// деградировала целиком; граница сдвинута сознательно, а не по недосмотру.
///
/// Что НЕ делается здесь и почему:
///   • цепочка, оставшаяся с <2 позициями, НЕ удаляется — она остаётся в
///     списке видимой и правится руками. Удалить её значило бы каскадом
///     стереть пользовательские данные из-за удаления чужого источника;
///   • пустой [deletedTag] игнорируется: пустая позиция и так невалидна
///     ([chainEmitError]), а вычистка «по пустому тегу» съела бы их все;
///   • ссылки на узлы (пары и корневые узлы) гасит реестр ссылок
///     (`node_link_registry.dart`), а не эта функция.
///
/// Auto-двойник `<tag>-auto` снимается заодно — по той же причине, что в
/// [clearIncludeDirectionRefs]: UI-пикеры его не предлагают, но Debug API и
/// правленый бэкап записать его туда могут.
ChainHealResult clearChainHopRefs(
  List<SourceChain> chains,
  String deletedTag,
) {
  if (deletedTag.trim().isEmpty) {
    return (chains: chains, positions: 0, touched: const []);
  }
  final autoTag = '$deletedTag-auto';
  bool matches(NodeLink h) =>
      h.isRoot && (h.tag == deletedTag || h.tag == autoTag);
  var positions = 0;
  final touched = <String>[];
  final out = <SourceChain>[];
  for (final c in chains) {
    final kept = c.hops.where((h) => !matches(h)).toList(growable: false);
    if (kept.length == c.hops.length) {
      out.add(c);
      continue;
    }
    positions += c.hops.length - kept.length;
    touched.add(c.tag);
    out.add(c.copyWith(hops: kept));
  }
  return (chains: out, positions: positions, touched: touched);
}

/// §609 — переписать корневые позиции-ссылки цепочек по [retarget]
/// (старый тег → новый). Не совпало — тот же экземпляр цепочки.
List<SourceChain> retargetChainHopRefs(
  List<SourceChain> chains,
  Map<String, String> retarget,
) =>
    [
      for (final c in chains)
        if (c.hops.any((h) => h.isRoot && retarget.containsKey(h.tag)))
          c.copyWith(hops: [
            for (final h in c.hops)
              if (h.isRoot && retarget.containsKey(h.tag))
                NodeLink(tag: retarget[h.tag]!)
              else
                h,
          ])
        else
          c,
    ];

/// §393 C1 — почему цепочку [c] нельзя выпустить в конфиг; пусто = можно.
/// Порт `ChainEmitError` лаунчера (`core/config/chain_generator.go:54`,
/// код реестра `chain_invalid`).
///
/// Проверяются РОВНО инварианты ядра и в тех же словах: сообщение уезжает
/// пользователю, а сверять его с чужим текстом ошибки ядра тому, кто читает
/// лог, невозможно. Каждое из этих условий не даёт стартовать ВСЕМУ конфигу
/// (`protocol/chain/chain.go:85-100`), поэтому не прошедшая цепочка не
/// становится узлом вовсе: отдать её ядру «пусть само разберётся» значило бы
/// оставить пользователя без VPN, а не без одного маршрута.
String chainEmitError(SourceChain c) {
  final hops = c.hops;
  if (hops.isEmpty) return 'chain is empty: no positions set';
  if (hops.length < 2) {
    return 'chain has a single position: the core needs at least two';
  }
  final seen = <NodeLink>{};
  for (var i = 0; i < hops.length; i++) {
    final hop = hops[i];
    if (hop.tag.trim().isEmpty) return 'position ${i + 1} is empty';
    if (hop.isRoot && hop.tag == c.tag) {
      return 'position ${i + 1} references the chain itself';
    }
    if (!seen.add(hop)) return 'position ${i + 1} repeats "${hop.tag}"';
  }
  for (final e in c.rewrite.entries) {
    if (e.key.trim().isEmpty) return 'rewrite: empty outbound type name';
    // §761 — ядро v1.14.4-lx.37-rc.2 отвергает патч, который не объект или
    // трогает `detour`: путь узла на позиции задаёт цепочка, не патч.
    if (e.value is! Map) return 'rewrite: "${e.key}" is not an object';
    if ((e.value as Map).containsKey('detour')) {
      return 'rewrite: "${e.key}" changes detour — the chain sets it';
    }
  }
  // §761 — `strip` в конфиг не пишется, его ключи цепочку не валят.
  return '';
}

/// §393 C3 — sing-box outbound типа `chain` для цепочки [c].
/// Порт `ChainOutboundObject` лаунчера (`chain_generator.go:96`).
///
/// Ключ ядра — `outbounds`, наше поле — [SourceChain.hops] (см. комментарий у
/// типа). Порядок позиций сохраняется дословно: это порядок ПАКЕТА, и
/// сортировка/дедуп здесь были бы не нормализацией, а сменой маршрута.
///
/// [hopTags] — финальные теги позиций в порядке [SourceChain.hops]: ссылки
/// разрешает сборка (`node_link_resolve.dart`), модель финальных тегов не
/// знает.
Map<String, dynamic> chainOutboundObject(SourceChain c, List<String> hopTags) => {
      'tag': c.tag,
      'type': kChainOutboundType,
      'outbounds': [...hopTags],
      if (c.rewrite.isNotEmpty) 'rewrite': deepCloneJson(c.rewrite),
    };

/// §393 C1 — первый свободный `chain-N` среди [usedTags]. Тот же приём, что
/// [nextDirectionTag]: первая свободная позиция, а не «максимум + 1», — после
/// удаления средней цепочки номера не должны уползать вверх.
String nextChainTag(Iterable<String> usedTags) {
  final used = usedTags.toSet();
  for (var i = 1;; i++) {
    final tag = 'chain-$i';
    if (!used.contains(tag)) return tag;
  }
}

/// Нарушение порядка цепочек: [chain] ссылается на [hop] — цепочку, стоящую
/// НИЖЕ неё (или на себя). Сборка такую цепочку не соберёт
/// (`chain_hop_missing`), поэтому перенос, который к этому ведёт, не
/// выполняется.
typedef ChainOrderViolation = ({String chain, String hop});

/// Первое нарушение правила «позиция-цепочка стоит выше» в [chains] (в их
/// взаимном порядке); null — порядок цел.
ChainOrderViolation? chainOrderViolation(List<SourceChain> chains) {
  final all = {for (final c in chains) c.tag};
  final above = <String>{};
  for (final c in chains) {
    for (final h in c.hops) {
      if (h.isRoot && all.contains(h.tag) && !above.contains(h.tag)) {
        return (chain: c.tag, hop: h.tag);
      }
    }
    above.add(c.tag);
  }
  return null;
}

/// Итог переноса цепочки в папку или в корень.
final class ChainMoveResult {
  const ChainMoveResult._(this.isMoved, this.violation);

  /// Перенос записан.
  static const moved = ChainMoveResult._(true, null);

  /// Цепочка уже там — писать нечего.
  static const unchanged = ChainMoveResult._(false, null);

  /// Перенос сломал бы порядок цепочек — ничего не записано.
  const ChainMoveResult.blocked(ChainOrderViolation this.violation)
      : isMoved = false;

  final bool isMoved;
  final ChainOrderViolation? violation;

  bool get isBlocked => violation != null;
}
