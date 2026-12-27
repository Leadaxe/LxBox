/// Фича 478 — связка автомата страховки с живым приложением.
///
/// Автомат (`core_reject_guard.dart`) знает только этот интерфейс; всё, что
/// про туннель, сборку и хранение, живёт здесь. Так автомат остаётся
/// проверяемым юнитами, а связка — тонкой.
///
/// Лежал под `screens/home/`, хотя виджетов не знает вовсе: ни одного импорта
/// Flutter. Переехал в сервисы, когда прогон понадобился Debug API
/// (`core_reject_runner.dart`) — сервису нельзя зависеть от экрана.
library;

import '../../controllers/home_controller.dart';
import '../../controllers/subscription_controller.dart';
import '../../models/core_reject_verdict.dart';
import '../../models/ui_msg.dart';
import '../../vpn/box_vpn_client.dart';
import '../app_log.dart';
import 'core_error_parse.dart';
import 'core_reject_guard.dart';
import 'core_reject_state.dart';

/// Реализация [CoreRejectHost] поверх контроллеров.
///
/// [askPrompt] приходит снаружи: на пути с UI это показ диалога, на старте
/// без UI — [CoreRejectState.askPrompt] (очередь `answer=keep` с Debug API).
class AppCoreRejectHost implements CoreRejectHost {
  AppCoreRejectHost({
    required this.home,
    required this.sub,
    required this.rebuildAndSave,
    this.askPrompt,
    this.headless = false,
    this.checkConfig,
    BoxVpnClient? vpn,
  }) : _vpn = vpn ?? BoxVpnClient.I;

  /// `null` — проход обновления без окна (задача 818): реальных стартов там
  /// нет, только тихий цикл [CoreRejectGuard.runAfterRefusal].
  final HomeController? home;
  final SubscriptionController sub;
  final BoxVpnClient _vpn;

  /// §494 — реальный старт без Activity (`startVpnHeadless`), а не `startVPN`.
  final bool headless;

  /// Пересобрать конфиг и записать его на диск. Возвращает текст конфига или
  /// `null`, если пересобрать нечем (lock §037, fatal-валидация).
  final Future<String?> Function() rebuildAndSave;

  /// Проба ядром в обход канала окна: проходу без окна канал VPN окна
  /// недоступен, он ходит своим мостом. `null` — [BoxVpnClient.checkConfig].
  final Future<CoreCheck?> Function(String configJson)? checkConfig;

  /// Показ вопроса человеку; `null` — пути без UI.
  final Future<CoreRejectPrompt> Function(int limit)? askPrompt;

  /// Текст отказа последнего реального старта: его экран уже получил
  /// обычным путём (задача 791 ч. 6).
  String? lastStartError;

  @override
  Future<CoreAttempt> realStart() async {
    final home = this.home;
    if (home == null) return const CoreAttempt.unavailable();
    final error = headless
        ? await home.startAndAwaitVerdictHeadless(guarded: true)
        : await home.startAndAwaitVerdict(guarded: true);
    lastStartError = error;
    if (error == null) return const CoreAttempt.accepted();
    if (error.isEmpty) return const CoreAttempt.unavailable();
    return CoreAttempt.rejected(error);
  }

  /// Ошибка сборки последней неудачной пересборки — только если её оставила
  /// ЭТА пересборка (задача 791 ч. 7). `null` — сборка ошибки не оставила
  /// (lock §037, конфиг не записался).
  UiMsg? lastRebuildError;

  @override
  Future<RebuiltConfig?> rebuild() async {
    final before = sub.lastError;
    final json = await rebuildAndSave();
    if (json == null || json.isEmpty) {
      // `generateConfig` чистит ошибку в начале сборки, но ветка lock §037
      // выходит раньше — тогда в контроллере осталась чужая, старая.
      final after = sub.lastError;
      lastRebuildError = identical(after, before) ? null : after;
      return null;
    }
    // Теги — из обратной карты той же сборки (PARSING_PRINCIPLES §9.3): против них
    // проверяются кандидаты разбора строки ошибки. Порядок массивов — из
    // самого текста конфига, который уходит ядру (§653: индекс → тег).
    return RebuiltConfig.withConfigTags(
      configJson: json,
      configTags: CoreConfigTags.fromConfigJson(
        json,
        all: sub.lastEmittedTagMap.keys.toSet(),
      ),
    );
  }

  @override
  Future<CoreAttempt> check(String configJson) async {
    final check = checkConfig;
    final r = check != null
        ? await check(configJson)
        : await _vpn.checkConfig(configJson);
    // Моста нет (юнит, старый native, таймаут) — проверять нечем.
    if (r == null) return const CoreAttempt.unavailable();
    return r.ok ? const CoreAttempt.accepted() : CoreAttempt.rejected(r.error);
  }

  @override
  Future<CoreRejectNodeRef?> disableNode(String tag, String reason) async {
    final ref = await sub.disableNodeByCoreTag(tag, reason) ??
        await sub.disableChainByCoreTag(tag, reason);
    AppLog.I.warning(
      ref != null
          ? 'core rejected "$tag", disabled: $reason'
          : 'core rejected tag "$tag" with no matching node, no automation',
    );
    return ref;
  }

  @override
  Future<CoreRejectPrompt> askKeepChecking(int disabledCount) async {
    final ask = askPrompt;
    if (ask != null) return ask(disabledCount);
    // Debug API и прочие пути без экрана ждут ответ через CoreRejectState
    // (`GET/POST /core_reject/prompt`, в т.ч. заранее `answer=keep`).
    return CoreRejectState.I.askPrompt(disabledCount);
  }

  @override
  void onProgress(
    CoreRejectPhase phase,
    int round, {
    List<DisabledNode> disabledNodes = const [],
  }) =>
      CoreRejectState.I.onProgress(phase, round, disabledNodes: disabledNodes);
}
