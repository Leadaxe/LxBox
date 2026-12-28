import 'package:flutter/material.dart';

import '../../../services/l10n/locale_controller.dart';
import '../../../services/settings_storage.dart';
import '../../../widgets/blocks.dart';
import 'update_status_row.dart';
import 'usage_stats_block.dart';

/// §707 итер. 9 — кнопка уведомления VPN → её ключ секции `native_prefs`
/// (JSON-истина, зеркало `boxvpn_boot` пишет SettingsStorage).
const Map<String, String> kNotificationButtonPrefKeys = {
  'stop': NativePrefsKeys.notificationStop,
  'restart': NativePrefsKeys.notificationRestart,
  'send': NativePrefsKeys.notificationSend,
};

/// Кнопки уведомления из хранилища (дефолт — все включены).
Future<Map<String, bool>> loadNotificationButtons() async => {
      for (final e in kNotificationButtonPrefKeys.entries)
        e.key: await SettingsStorage.getNativeBool(e.value),
    };

/// Записать кнопку уведомления: JSON + зеркало, уведомление обновляет натив.
Future<void> saveNotificationButton(String button, bool enabled) async {
  final key = kNotificationButtonPrefKeys[button];
  if (key == null) return;
  await SettingsStorage.setNativeBool(key, enabled);
}

/// General tab для App Settings.
///
/// Stateless — все значения и callback'и приходят от
/// `_AppSettingsScreenState`, который остаётся source-of-truth и делает
/// setState + side-effect внутри каждого callback'а. Поведение идентично
/// инлайн-версии (parent rebuild'ит этот widget на каждый setState).
class GeneralTab extends StatelessWidget {
  const GeneralTab({
    super.key,
    required this.loaded,
    required this.autoStart,
    required this.autoCheckUpdates,
    required this.autoPing,
    required this.pingConcurrency,
    required this.nodeBudget,
    required this.haptic,
    required this.autoReloadOnChange,
    required this.padding,
    required this.onAutoStartChanged,
    required this.onAutoCheckUpdatesChanged,
    required this.onAutoPingChanged,
    required this.onPingConcurrencyChanged,
    required this.onNodeBudgetChanged,
    required this.onHapticChanged,
    required this.onAutoReloadOnChangeChanged,
    required this.onAddQuickSettingsTile,
    required this.onOpenBackup,
    required this.region,
    required this.detectedRegion,
    required this.onEditRegion,
    this.notificationButtons = const {},
    this.onNotificationButtonChanged,
  });

  final bool loaded;
  final bool autoStart;
  final bool autoCheckUpdates;
  final bool autoPing;

  /// §713 — параллельность проверки серверов (`ping_options.concurrency`).
  final int pingConcurrency;

  /// Бюджет узлов приложения (`node_budget`).
  final int nodeBudget;
  final bool haptic;

  /// §338 — автоперезапуск VPN при любом изменении конфига (жизнь без плашек).
  final bool autoReloadOnChange;
  final EdgeInsets padding;

  final ValueChanged<bool> onAutoStartChanged;
  final ValueChanged<bool> onAutoCheckUpdatesChanged;
  final ValueChanged<bool> onAutoPingChanged;

  /// §713 — `null` = сброс к дефолту.
  final ValueChanged<int?> onPingConcurrencyChanged;

  /// Бюджет узлов — `null` = сброс к дефолту.
  final ValueChanged<int?> onNodeBudgetChanged;
  final ValueChanged<bool> onHapticChanged;
  final ValueChanged<bool> onAutoReloadOnChangeChanged;
  final VoidCallback onAddQuickSettingsTile;
  final VoidCallback onOpenBackup;

  /// §425 — регион использования: `auto` | `none` | код страны.
  final String region;

  /// §425 — автоопределённая страна (`''` — не определилась).
  final String detectedRegion;
  final VoidCallback onEditRegion;

  /// §707 итер. 8 — кнопки уведомления VPN; ключа нет — кнопка включена.
  final Map<String, bool> notificationButtons;
  final void Function(String button, bool enabled)? onNotificationButtonChanged;

  Widget _notificationButton(String button, String title, {String? subtitle}) =>
      BlockSwitchRow(
        key: ValueKey('notification-button-$button'),
        title: title,
        subtitle: subtitle,
        value: notificationButtons[button] ?? true,
        onChanged: loaded && onNotificationButtonChanged != null
            ? (v) => onNotificationButtonChanged!(button, v)
            : null,
      );

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: padding,
      children: [
        // §425 — регион использования: общая настройка, потребители — пулы
        // WARP (loc.<cc>), дальше региональные дефолты правил.
        Block(
          children: [
            BlockValueRow(
              title: getLocalText.s("Usage region"),
              value: regionLabel(region, detectedRegion),
              subtitle: getLocalText.s("The country you use the app in. Drives region-specific defaults: today the WARP SNI pool, later routing rule presets. Auto = country of the mobile network, then of the device locale."),
              onTap: loaded ? onEditRegion : null,
            ),
          ],
        ),
        BlockTitle(getLocalText.s("Behavior")),
        Block(
          children: [
            BlockSwitchRow(
              title: getLocalText.s("Auto-start on boot"),
              subtitle: getLocalText.s("Start VPN when device turns on"),
              value: autoStart,
              onChanged: loaded ? onAutoStartChanged : null,
            ),
            // §338 — автоприменение изменений конфига к живому туннелю. Настройка
            // не про подписки: источник изменения любой (узел, detour, DNS,
            // routing, per-app), поэтому живёт в Behavior, а не в Subscriptions.
            BlockSwitchRow(
              title: getLocalText.s("Auto-restart VPN on settings change"),
              subtitle: [
                getLocalText.s("Apply every config change to the running tunnel by itself, so no banner is left to tap. Each apply drops the tunnel for about 3 seconds and kills open connections."),
                getLocalText.s("While this is on, the per-subscription \"On update\" setting is hidden — everything is applied immediately. Turning it off brings each subscription's own choice back."),
              ].join('\n'),
              value: autoReloadOnChange,
              onChanged: loaded ? onAutoReloadOnChangeChanged : null,
            ),
          ],
        ),
        BlockTitle(getLocalText.s("Quick connect")),
        Block(
          children: [
            BlockRow(
              title: getLocalText.s("Quick Settings tile"),
              subtitle: getLocalText.s("Add to status-bar shade for one-tap toggle. Android 13+ shows a system prompt; on older versions edit the shade manually."),
              trailing: FilledButton.tonal(
                onPressed: onAddQuickSettingsTile,
                child: Text(getLocalText.s("Add")),
              ),
            ),
            BlockRow(
              title: getLocalText.s("Home-screen shortcut"),
              subtitle: getLocalText.s("Long-press the L×Box icon on your home screen → \"Connect\" when the VPN is off, \"Disconnect\" when it is on. Android 11 and newer."),
            ),
          ],
        ),
        BlockTitle(getLocalText.s("VPN notification buttons")),
        Block(
          children: [
            _notificationButton('stop', getLocalText.s("Stop")),
            _notificationButton('restart', getLocalText.s("Restart")),
            _notificationButton(
              'send',
              getLocalText.s("Send"),
              subtitle: getLocalText.s("Appears only while a Tailscale node has Allow Taildrop."),
            ),
          ],
        ),
        BlockTitle(getLocalText.s("Updates")),
        Block(
          children: [
            BlockSwitchRow(
              title: getLocalText.s("Check for updates on launch"),
              subtitle: getLocalText.s("Pings github.com once a day for new releases. Tap the message to open the update page — the GitHub release or the app's store page. Later hides it until the next launch, Ignore skips this version."),
              value: autoCheckUpdates,
              onChanged: loaded ? onAutoCheckUpdatesChanged : null,
            ),
            const UpdateStatusRow(),
          ],
        ),
        const UsageStatsBlock(),
        BlockTitle(getLocalText.s("Feedback")),
        Block(
          children: [
            BlockSwitchRow(
              title: getLocalText.s("Auto-ping after connect"),
              subtitle: getLocalText.s("Ping nodes of active group 5s after VPN starts (once per connect)"),
              value: autoPing,
              onChanged: loaded ? onAutoPingChanged : null,
            ),
            // §713 — параллельность проверки серверов.
            BlockNumberRow(
              key: const ValueKey('ping-concurrency'),
              title: getLocalText.s("Parallel checks"),
              subtitle: getLocalText.s(
                  "How many servers the ping and Test servers measure at once. Fewer requests look quieter to the network, more finish faster. Range %1\$d..%2\$d, default %3\$d",
                  SettingsStorage.pingConcurrencyMin,
                  SettingsStorage.pingConcurrencyMax,
                  SettingsStorage.pingConcurrencyDefault),
              enabled: loaded,
              value: pingConcurrency,
              defaultValue: SettingsStorage.pingConcurrencyDefault,
              min: SettingsStorage.pingConcurrencyMin,
              max: SettingsStorage.pingConcurrencyMax,
              onChanged: onPingConcurrencyChanged,
            ),
            _nodeBudget(context),
            BlockSwitchRow(
              title: getLocalText.s("Haptic feedback"),
              subtitle: getLocalText.s("Vibrate on connect, disconnect and errors. Respects system \"Touch feedback\" setting"),
              value: haptic,
              onChanged: loaded ? onHapticChanged : null,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Block(
          children: [
            BlockLinkRow(
              title: getLocalText.s("Backup & restore"),
              subtitle: getLocalText.s("Export subscriptions, routing setup and preferences as JSON."),
              onTap: onOpenBackup,
            ),
          ],
        ),
      ],
    );
  }

  /// Общий лимит узлов приложения. Верхнего потолка нет; больше умолчания —
  /// предупреждение цветом.
  Widget _nodeBudget(BuildContext context) {
    final over = nodeBudget > SettingsStorage.nodeBudgetDefault;
    return BlockNumberRow(
      key: const ValueKey('node-budget'),
      title: getLocalText.s("Node budget"),
      details: Text(
        getLocalText.s("Above %d the app may freeze or be killed by the system",
            SettingsStorage.nodeBudgetDefault),
        style: over
            ? TextStyle(color: blockToneColor(context, BlockTone.warning))
            : null,
      ),
      enabled: loaded,
      value: nodeBudget,
      defaultValue: SettingsStorage.nodeBudgetDefault,
      min: SettingsStorage.nodeBudgetMin,
      fieldWidth: 76,
      onChanged: onNodeBudgetChanged,
    );
  }

  /// §425 — подпись значения региона для плитки и диалога.
  static String regionLabel(String region, String detected) {
    if (region == 'none') return getLocalText.s("Not set");
    if (region == 'auto') {
      return detected.isEmpty
          ? getLocalText.s("Auto · country not detected")
          : getLocalText.s("Auto · %s", detected.toUpperCase());
    }
    return region.toUpperCase();
  }
}
