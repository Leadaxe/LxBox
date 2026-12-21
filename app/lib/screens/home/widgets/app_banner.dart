import 'dart:async';

import 'package:flutter/material.dart';

import '../../../services/core_reject/core_reject_guard.dart';
import '../../../services/core_reject/core_reject_state.dart';
import '../core_reject_ui.dart';

import '../../../models/home_state.dart';
import '../../../services/chains/chain_trouble_state.dart' show ChainTrouble;
import '../../../services/l10n/count_label.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../services/source_update_notice.dart';

/// §116 — единый banner-механизм для home. Принцип: **баннер = чистая
/// проекция наблюдаемого состояния**. Не отдельный стор и не императивный
/// контроллер с замыканиями — источники правды это существующие notifier'ы
/// (`HomeState`/`SubscriptionController`), баннеры деривятся из них на каждый
/// rebuild через [activeBanners]. Единственная реальная машинерия —
/// центральный auto-dismiss таймер в [BannerStack] (раньше размазан в
/// `_onControllerChange`). Подробности — docs/spec/tasks/116.
///
/// SnackBar'ы (низ, `ScaffoldMessenger`) — иной UX (event vs state) и вне
/// скоупа: их гоняет Flutter.

enum BannerPalette { info, warning, error }

/// 801 (часть 2) — текст плашки автообновления.
String sourceUpdateBannerText(SourceUpdateNotice n) {
  final servers = countLabel(n.servers,
      getLocalText.plural("%d servers", n.servers), getLocalText.s("1 server"));
  if (n.subscriptions && n.ruleSets) {
    return getLocalText.s("Subscriptions and rule sets updated: %s", servers);
  }
  if (n.subscriptions) return getLocalText.s("Subscriptions updated: %s", servers);
  return getLocalText.s("Rule sets updated");
}

/// Декриптор плашки — чистые данные, без поведения. `autoDismiss == null` →
/// persistent (живёт, пока его guard в [activeBanners] истинен). `onDismiss`
/// (если задан) рисует крестик и вызывается auto-dismiss таймером.
class AppBanner {
  const AppBanner({
    required this.key,
    required this.message,
    required this.icon,
    required this.palette,
    this.title = '',
    this.actionLabel = '',
    this.onAction,
    this.autoDismiss,
    this.onTap,
    this.onDismiss,
  });

  /// Фича 478 — заголовок плашки над текстом; пусто = плашка однострочная,
  /// как все прежние.
  final String title;

  /// Фича 478 — подпись кнопки действия; пусто = кнопки нет.
  final String actionLabel;
  final VoidCallback? onAction;

  final String key;
  final String message;
  final IconData icon;
  final BannerPalette palette;
  final Duration? autoDismiss;
  final VoidCallback? onTap;
  final VoidCallback? onDismiss;
}

/// Действия, которые плашки диспатчат. Строятся в `home_controls` (есть
/// context/controller) и прокидываются сюда, чтобы [activeBanners] оставалась
/// чистой функцией без UI-зависимостей.
class BannerActions {
  const BannerActions({
    required this.onRebuild,
    required this.onConfirmStop,
    required this.onClearError,
    required this.onShareCrash,
    required this.onDismissCrash,
    required this.onShowCoreRejected,
    required this.onDismissCoreRejected,
    this.onOpenChain,
    this.onDismissChainTroubles,
    this.onDismissSourceUpdate,
    this.onDismissCoreStop,
  });

  /// Крестик плашки «Stopped: …» (ядро не поднялось).
  final VoidCallback? onDismissCoreStop;

  /// 801 (часть 2) — тап и крестик плашки «обновились подписки / наборы
  /// правил».
  final VoidCallback? onDismissSourceUpdate;

  /// §761 — кнопка плашки выпадающей цепочки: редактор цепочки по тегу.
  final void Function(String chainTag)? onOpenChain;

  /// §761 — крестик плашки выпадающих цепочек: скрыть до следующего
  /// изменения конфига.
  final VoidCallback? onDismissChainTroubles;

  final VoidCallback onRebuild;
  final VoidCallback onConfirmStop;
  final VoidCallback onClearError;

  /// §316 — открыть/отдать краш-репорт ядра.
  final VoidCallback onShareCrash;

  /// §316 — «понял, больше не напоминай про этот краш».
  final VoidCallback onDismissCrash;

  /// Фича 478 — кнопка Show плашки: список выключенных ядром серверов.
  final VoidCallback onShowCoreRejected;

  /// Фича 478 — крестик плашки.
  final VoidCallback onDismissCoreRejected;
}

/// Чистая проекция: состояние → упорядоченный список активных плашек. Guard'ы
/// и есть «условия» (untilCondition/untilReload — это просто «пока guard
/// истинен»). Порядок стабильный (как в исходном home_controls). `configDirty`/
/// `busy` приходят из `SubscriptionController` плоскими bool'ами — функция
/// чистая и тестируется без контроллера.
List<AppBanner> activeBanners(
  HomeState s, {
  required bool configDirty,
  required bool busy,
  required BannerActions actions,
  bool crashPending = false,
  List<DisabledNode> coreRejected = const [],
  List<ChainTrouble> chainTroubles = const [],
  SourceUpdateNotice? sourceUpdate,
  String coreStop = '',
}) {
  final a = actions;
  final out = <AppBanner>[];
  // VPN остановлен, потому что ядро не поднялось (старт или перезапуск
  // отказал, в т.ч. без окна). Первой: без неё человек видит выключенный
  // VPN и не знает почему. Живёт до крестика, нового старта, подъёма VPN.
  if (coreStop.isNotEmpty && !s.tunnelUp) {
    out.add(AppBanner(
      key: 'core_stopped',
      message: coreStop,
      icon: Icons.error_outline,
      palette: BannerPalette.error,
      onDismiss: a.onDismissCoreStop,
    ));
  }
  // Фича 478 — ядро не приняло часть серверов, они выключены, VPN поднят.
  // Живёт, пока человек не закроет крестиком; состояние плашки в бэкап не
  // едет. Первой — это итог последнего нажатия Start.
  if (coreRejected.isNotEmpty) {
    out.add(AppBanner(
      key: 'core_rejected',
      title: coreRejectBannerTitle(coreRejected.length),
      message: coreRejectBannerText(coreRejected,
          restart: CoreRejectState.I.bannerOnRestart),
      icon: Icons.warning_amber_outlined,
      palette: BannerPalette.warning,
      actionLabel: coreRejectShowLabel(),
      onAction: a.onShowCoreRejected,
      onDismiss: a.onDismissCoreRejected,
    ));
  }
  // §316 — ядро упало в прошлой сессии. Плашка ОДНА на краш: `crashPending`
  // гаснет, как только `CrashBannerState` записал штамп файла (тап или
  // крестик). Первой в списке — это самое важное, что можно сказать
  // пользователю про прошлый запуск.
  if (crashPending) {
    out.add(AppBanner(
      key: 'core_crash',
      message: getLocalText.s("The core crashed last session — tap to share the report"),
      icon: Icons.bug_report_outlined,
      palette: BannerPalette.error,
      onTap: a.onShareCrash,
      onDismiss: a.onDismissCrash,
    ));
  }
  // §761 — сохранённая цепочка, которую сборка выбрасывает (кольцо или
  // конфликт под перезапись `detour` ядра). Одна плашка на все: первая
  // цепочка с причиной и тем, что сделать, остальные — счётчиком. Кнопка
  // открывает редактор первой; исправили её — плашка переходит к следующей.
  if (chainTroubles.isNotEmpty) {
    final first = chainTroubles.first;
    final more = chainTroubles.length - 1;
    out.add(AppBanner(
      key: 'chain_trouble',
      title: getLocalText.s("Hop chain \"%s\" is not built", first.chain.tag),
      message: more > 0
          ? '${first.message}\n${getLocalText.s("More chains are not built: %d.", more)}'
          : first.message,
      icon: Icons.link_off,
      palette: BannerPalette.warning,
      actionLabel: getLocalText.s("Open chain"),
      onAction: a.onOpenChain == null
          ? null
          : () => a.onOpenChain!(first.chain.tag),
      onDismiss: a.onDismissChainTroubles,
    ));
  }
  // 801 (часть 2) — автоматическое обновление сменило подписки или наборы
  // правил, туннель сам не перезапускался. Информационная: тап и крестик
  // скрывают, старт / reload VPN гасит (`SourceUpdateNotice`).
  if (sourceUpdate != null && sourceUpdate.active) {
    out.add(AppBanner(
      key: 'source_updated',
      message: sourceUpdateBannerText(sourceUpdate),
      icon: Icons.cloud_done_outlined,
      palette: BannerPalette.info,
      onTap: a.onDismissSourceUpdate,
      onDismiss: a.onDismissSourceUpdate,
    ));
  }
  if (configDirty && !busy) {
    out.add(AppBanner(
      key: 'settings_changed',
      message: getLocalText.s("Settings changed — tap to rebuild config"),
      icon: Icons.build_circle_outlined,
      palette: BannerPalette.info,
      onTap: a.onRebuild,
    ));
  }
  // §076: «restart» показываем только когда rebuild уже сделан
  // (configDirty=false) но running config устарел.
  //
  // §338 — `s.autoApplying`: между saveParsedConfig (ставит needRestart) и
  // завершением авто-reload'а (~1–3с) флаг честно взведён — но звать юзера
  // перезапускать VPN, который вот-вот перезапустится сам, нельзя: мигание
  // читается как «плашка выскочила, галка не работает». Если reload
  // сорвётся (cooldown/не-connected), окно закроется с невзятым флагом — и
  // плашка честно вернётся как fallback. §667 — окно держит контроллер
  // (`applyIfAutoReload`), поэтому подавление работает на любом пути
  // применения, не только на воронке home.
  // 801 — `restartQuiet`: расхождение только от загрузок подписок — тихо,
  // новый состав применится на следующем старте VPN.
  if (s.tunnelUp && s.configChangedNeedRestart && !configDirty &&
      !s.autoApplying && !s.restartQuiet) {
    out.add(AppBanner(
      key: 'restart',
      message: getLocalText.s("Config changed — restart VPN to apply"),
      icon: Icons.info_outline,
      palette: BannerPalette.warning,
      onTap: a.onConfirmStop,
    ));
  }
  // §116 — конфиг не прочёлся при живом туннеле: постоянная ошибка, тап =
  // рестарт (в этом app «restart VPN» = confirmStop → юзер стартует заново).
  if (s.configLoadError) {
    out.add(AppBanner(
      key: 'config_load_error',
      message: getLocalText.s("Config loading error"),
      icon: Icons.restart_alt,
      palette: BannerPalette.error,
      onTap: a.onConfirmStop,
    ));
  }
  // §262 — детектор здоровья DNS рисует свой баннер в Live-профайлере
  // (live_events_tab), не через этот верхний стек.
  // §166 — lastError больше НЕ показывается верхним баннером: ошибки идут
  // всплывашкой СНИЗУ (SnackBar в home_screen._onControllerChange). Баннер
  // сверху перекрывал контент и был навязчив. config_load_error (выше) —
  // отдельный actionable-баннер (рестарт), остаётся.
  return out;
}

/// Рендерит список плашек + централизованно держит auto-dismiss таймеры
/// (по `key`; перезапускаются, если у того же ключа сменился `message` —
/// новая ошибка ресетит 15с). Таймеры отменяются при исчезновении ключа и в
/// `dispose`.
class BannerStack extends StatefulWidget {
  const BannerStack({super.key, required this.banners});

  final List<AppBanner> banners;

  @override
  State<BannerStack> createState() => _BannerStackState();
}

class _BannerStackState extends State<BannerStack> {
  final Map<String, ({Timer timer, String forMessage})> _timers = {};

  @override
  void initState() {
    super.initState();
    _reconcileTimers();
  }

  @override
  void didUpdateWidget(BannerStack old) {
    super.didUpdateWidget(old);
    _reconcileTimers();
  }

  void _reconcileTimers() {
    final present = {for (final b in widget.banners) b.key: b};
    // Снять таймеры исчезнувших ключей.
    _timers.removeWhere((k, e) {
      if (!present.containsKey(k)) {
        e.timer.cancel();
        return true;
      }
      return false;
    });
    // Запустить/перезапустить таймеры для autoDismiss-плашек.
    for (final b in widget.banners) {
      final d = b.autoDismiss;
      if (d == null) continue;
      final existing = _timers[b.key];
      if (existing != null && existing.forMessage == b.message) continue;
      existing?.timer.cancel();
      _timers[b.key] = (
        timer: Timer(d, () {
          _timers.remove(b.key);
          if (mounted) b.onDismiss?.call();
        }),
        forMessage: b.message,
      );
    }
  }

  @override
  void dispose() {
    for (final e in _timers.values) {
      e.timer.cancel();
    }
    super.dispose();
  }

  ({Color bg, Color fg}) _colors(ColorScheme cs, BannerPalette p) =>
      switch (p) {
        BannerPalette.info => (bg: cs.primaryContainer, fg: cs.onPrimaryContainer),
        BannerPalette.warning =>
          (bg: cs.tertiaryContainer, fg: cs.onTertiaryContainer),
        BannerPalette.error => (bg: cs.errorContainer, fg: cs.onErrorContainer),
      };

  @override
  Widget build(BuildContext context) {
    if (widget.banners.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final b in widget.banners) ...[
          const SizedBox(height: 8),
          _row(context, cs, b),
        ],
      ],
    );
  }

  Widget _row(BuildContext context, ColorScheme cs, AppBanner b) {
    final c = _colors(cs, b.palette);
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: b.title.isEmpty
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Icon(b.icon, size: 16, color: c.fg),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (b.title.isNotEmpty)
                  Text(b.title,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: c.fg)),
                Text(b.message,
                    style: TextStyle(fontSize: 13, color: c.fg)),
                if (b.actionLabel.isNotEmpty)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: b.onAction,
                      style: TextButton.styleFrom(
                        foregroundColor: c.fg,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(b.actionLabel),
                    ),
                  ),
              ],
            ),
          ),
          if (b.onDismiss != null)
            IconButton(
              tooltip: getLocalText.s("Dismiss"),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              icon: Icon(Icons.close, size: 18, color: c.fg),
              onPressed: b.onDismiss,
            ),
        ],
      ),
    );
    if (b.onTap == null) return content;
    // §163 — `behavior: opaque`: ловить тап по ВСЕЙ площади плашки, включая
    // padding и пустую зону справа от короткого текста. Дефолтный
    // `deferToChild` регистрирует тап лишь при попадании точно в непрозрачный
    // child (иконку/текст), из-за чего «tap to rebuild config» не реагировал
    // на нажатие по большей части ширины (жалобы юзеров).
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: b.onTap,
      child: content,
    );
  }
}
