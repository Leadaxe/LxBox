import 'dart:async';

import 'package:flutter/material.dart';

import '../models/custom_rule.dart';
import '../models/parser_config.dart';
import '../services/builder/preset_expand.dart' show PresetNode;
import '../services/dns/preset_full_names.dart';
import '../services/settings_storage.dart';
import '../widgets/ui_helpers.dart';
import '../services/url_launcher.dart' as ul;
import '../widgets/outbound_picker.dart';
import '../widgets/wifi_entry.dart';
import '../widgets/wifi_manual_add_dialog.dart';
import '../widgets/wifi_permission_dialog.dart';
import '../widgets/wifi_saved_picker_sheet.dart';
import 'app_picker_screen.dart';
import 'custom_rule_edit/edit_controller.dart';
import 'custom_rule_edit/sections/conditions_section.dart'
    show ConditionAssist;
import 'custom_rule_edit/sections/wifi_section.dart' show WifiHint, wifiHintFromError;
import 'custom_rule_edit/tabs/dns_tab.dart';
import 'custom_rule_edit/tabs/params_tab.dart';
import 'custom_rule_edit/tabs/view_tab.dart';
import '../services/l10n/locale_controller.dart';
import '../widgets/focus_safe_tab_bar_view.dart';

/// Редактор `CustomRule` (spec §030).
///
/// Все match-поля заполняются параллельно — sing-box внутри категории
/// (domain-family, port-family) матчит OR, между категориями AND. Правило
/// вида `domain_suffix=[.ru] & port=[443]` = "любой .ru домен И порт 443".
/// Протокол — отдельно, всегда AND (на routing rule level).
///
/// `kind=srs` — remote `.srs` rule_set по URL. Port/protocol всё равно
/// применяются (на routing rule level).
///
/// §053 Stage 3 — state живёт в [CustomRuleEditController]; tab'ы /
/// sections подписываются через [CustomRuleEditScope]. Screen State
/// держит только owner-ship controller'а + UI-actions требующие
/// BuildContext (save/back/delete dialog'и, picker'ы, snackbar'ы).
class CustomRuleEditScreen extends StatefulWidget {
  const CustomRuleEditScreen({
    super.key,
    required this.initial,
    required this.outboundOptions,
    required this.existingNames,
    this.preset,
    this.displayName,
    this.presetNodes = const [],
    this.targetServers = const [],
  });

  final CustomRule initial;

  /// Задача 790 — цели раздела Servers пикера Action.
  final List<RuleTargetServer> targetServers;

  /// §578 — узлы для превью пресета с обходом узлов (View-таб), тот же отбор,
  /// что у строки пресета на экране маршрутов.
  final List<PresetNode> presetNodes;
  final List<OutboundOption> outboundOptions;
  final Set<String> existingNames;

  /// §279 (§3.5.1) — live display-имя preset-правила (label из локализованного
  /// шаблона + порядковый суффикс копии) для read-only Name-поля. null —
  /// не preset-правило либо fallback на `initial.name`/`preset.label`.
  final String? displayName;

  /// Bundle-пресет (spec §033). Обязателен когда `initial.kind == preset` —
  /// форма рендерит его `vars` для юзер-ввода. Null для preset-правила =
  /// broken-preset (пресет удалён/переименован в шаблоне) — показываем
  /// fallback-экран с Delete.
  final SelectableRule? preset;

  @override
  State<CustomRuleEditScreen> createState() => _CustomRuleEditScreenState();
}

class _CustomRuleEditScreenState extends State<CustomRuleEditScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final CustomRuleEditController _ctrl;

  /// §757 — вкладки Params | DNS | View (у пресета — Params | View).
  late final TabController _tabs;
  int _tabIndex = 0;

  /// §567 — почему SSID сейчас не читается (null — всё в порядке или
  /// причина без подсказки). Проверяется при открытии экрана и при
  /// возврате в приложение (из системных настроек), не на rebuild.
  WifiHint? _wifiHint;
  List<String> _wifiMissing = const [];

  @override
  void initState() {
    super.initState();
    _ctrl = CustomRuleEditController(
      initial: widget.initial,
      preset: widget.preset,
      existingNames: widget.existingNames,
      displayName: widget.displayName,
      presetNodes: widget.presetNodes,
    );
    _tabs = TabController(
        length: _ctrl.kind == CustomRuleKind.preset ? 2 : 3, vsync: this)
      ..addListener(_onTabChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshWifiHint());
  }

  /// §757 — уход с Params на DNS / View из JSON-вида (как у окна правила
  /// лаунчера): тело раскладывается в форму, чтобы DNS видел актуальные
  /// условия; не раскладывается — Discard (остаться на выбранной вкладке
  /// без правок JSON) / Keep editing (назад на Params). У json-правила без
  /// формы вопроса нет — вкладки показывают то, что есть.
  void _onTabChanged() {
    final from = _tabIndex;
    if (_tabs.index == from) return;
    _tabIndex = _tabs.index;
    if (from != 0 || !_ctrl.jsonMode) return;
    final reason = _ctrl.applyJsonToForm();
    if (reason == null || !_ctrl.formAvailable) return;
    unawaited(() async {
      if (await askDiscardJson(context, reason)) {
        _ctrl.discardJson();
      } else if (mounted) {
        _tabs.animateTo(0);
      }
    }());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabs.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshWifiHint());
  }

  Future<void> _refreshWifiHint() async {
    final result = await ul.UrlLauncher.getCurrentWifiInfo();
    if (!mounted) return;
    final (hint, missing) = switch (result) {
      ul.WifiInfoError(:final reason, :final missing) =>
        (wifiHintFromError(reason, missing), missing),
      _ => (null, const <String>[]),
    };
    _wifiMissing = missing;
    if (hint != _wifiHint) setState(() => _wifiHint = hint);
  }

  // ─── Save / delete / back ────────────────────────────────────────────

  Future<void> _save() async {
    // §447 — одна проверка для всех путей сохранения: Save в AppBar и Save
    // из диалога несохранённых правок раньше обходили гейт кнопки формы, и
    // массив или невалидный JSON уходили в правила.
    final blocked = _ctrl.saveBlockReason;
    if (blocked != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(blocked)),
      );
      return;
    }
    // §279 — у preset-правила `name` — снапшот label'а (fallback, display
    // резолвит live); поле read-only, дедуп/переименование НЕ применяем —
    // иначе display-резолвнутый existingNames переписал бы снапшот.
    if (widget.initial.kind == CustomRuleKind.preset) {
      Navigator.pop(
          context, _CustomRuleEditResult.saved(_ctrl.snapshot()));
      return;
    }
    final name = _ctrl.nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(getLocalText.s("Name is required"))),
      );
      return;
    }
    String finalName = name;
    if (widget.existingNames.contains(name)) {
      var i = 2;
      while (widget.existingNames.contains('$name ($i)')) {
        i++;
      }
      finalName = '$name ($i)';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(getLocalText.s("Name in use — renamed to \"%s\"", finalName))),
      );
    }

    // §051 Phase 2 — preflight permission check если у правила есть wifi
    // условия. Без NEARBY_WIFI_DEVICES + ACCESS_BACKGROUND_LOCATION sing-box
    // не сможет прочитать SSID и rule не сматчится. Лучше предупредить
    // СЕЙЧАС чем юзер удивится «правило сохранил а не работает».
    if (_ctrl.hasWifiCondition) {
      final missing = <String>[];
      if (!await ul.UrlLauncher.checkBackgroundLocationPermission()) {
        missing.add('android.permission.ACCESS_BACKGROUND_LOCATION');
      }
      if (!await ul.UrlLauncher.checkNearbyWifiPermission()) {
        missing.add('android.permission.NEARBY_WIFI_DEVICES');
      }
      if (missing.isNotEmpty && mounted) {
        await WifiPermissionDialog.show(context, missing: missing);
        // Не блокируем save — юзер мог нажать «Allow Wi-Fi info» и нам
        // надо сохранить правило в любом случае. Permission'ы прорастут
        // при следующем connect (или сразу если runtime grant прошёл).
      }
    }

    if (!mounted) return;
    final saved = _ctrl.snapshot().withName(finalName);
    Navigator.pop(context, _CustomRuleEditResult.saved(saved));
  }

  Future<void> _delete() async {
    final confirmed = await showDeleteConfirmDialog(
      context,
      title: getLocalText.s("Delete rule?"),
      // §279 — display-имя (live-label пресета), fallback — снапшот.
      message: getLocalText.s(
          "Remove \"%s\" permanently?", widget.displayName ?? widget.initial.name),
    ); // §219
    if (confirmed == true && mounted) {
      Navigator.pop(context, _CustomRuleEditResult.deleted());
    }
  }

  /// Обработчик back (system + AppBar leading). Если unsaved — confirm
  /// с тремя опциями: Save / Keep editing / Discard.
  Future<void> _handleBack() async {
    if (!_ctrl.isDirty()) {
      Navigator.pop(context);
      return;
    }
    final action = await showUnsavedChangesDialog(context); // §219
    if (!mounted) return;
    if (action == 'save') {
      _save(); // сам сделает Navigator.pop при успехе
    } else if (action == 'discard') {
      Navigator.pop(context);
    }
    // 'keep' / null — остаёмся на экране
  }

  // ─── SRS cloud menu (long-press на ☁) ────────────────────────────────

  /// Контекстное меню для cloud-иконки URL'а (long-press).
  /// - Refresh SRS = тот же `downloadSrs` что и tap
  /// - Clear cache = удалить локальный `.srs` файл, не трогая правило.
  ///   После очистки `_enabled` сбрасывается в false — без cache правило
  ///   не может работать, switch в UI тоже заблокируется.
  Future<void> _showCloudMenu(Offset pos) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        pos.dx,
        pos.dy,
        overlay.size.width - pos.dx,
        overlay.size.height - pos.dy,
      ),
      items: [
        PopupMenuItem<String>(
          value: 'refresh',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.refresh, size: 20),
            title: Text(getLocalText.s("Refresh SRS")),
          ),
        ),
        PopupMenuItem<String>(
          value: 'clear',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.cloud_off_outlined,
                size: 20, color: Theme.of(context).colorScheme.error),
            title: Text(getLocalText.s("Clear cached file"),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        ),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case 'refresh':
        unawaited(_ctrl.downloadSrs());
      case 'clear':
        await _ctrl.clearSrsCache();
    }
  }

  // ─── Wi-Fi pickers (§051 Phase 2) ────────────────────────────────────

  /// §757 — Wi-Fi для условия Wi-Fi: текущая сеть, сохранённые, вручную.
  /// Рамка условия сама дописывает строки SSID / BSSID.
  Future<List<WifiEntry>> _addCurrentWifi() async {
    final result = await ul.UrlLauncher.getCurrentWifiInfo();
    if (!mounted) return const [];
    switch (result) {
      case ul.WifiInfoSuccess(:final ssid, :final bssid):
        await SettingsStorage.addToWifiHistory(ssid, bssid);
        return [WifiEntry(ssid, bssid)];
      case ul.WifiInfoError(:final reason, :final missing):
        if (reason == 'permission_missing' ||
            reason == 'fine_location_missing') {
          await WifiPermissionDialog.show(
            context,
            missing: missing.isNotEmpty ? missing : _defaultWifiMissing,
          );
          if (mounted) unawaited(_refreshWifiHint());
          return const [];
        }
        if (reason == 'location_disabled') {
          _showLocationOffSnackBar();
          return const [];
        }
        if (!mounted) return const [];
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 3),
            content: Text(switch (reason) {
              'no_wifi' => getLocalText.s("Not connected to Wi-Fi."),
              'unknown_ssid' => getLocalText.s("Android did not report the network name. Check that Location permission is set to \"Precise\" and \"Allow all the time\"."),
              _ => getLocalText.s("Could not read current Wi-Fi (%s).", reason),
            }),
          ),
        );
        return const [];
    }
  }

  /// §567 — SecurityException без списка: показываем оба разрешения, как
  /// до §567.
  static const _defaultWifiMissing = [
    'android.permission.ACCESS_BACKGROUND_LOCATION',
    'android.permission.NEARBY_WIFI_DEVICES',
  ];

  void _showLocationOffSnackBar() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        content: Text(getLocalText.s(
            "Location is turned off. Turn it on in system settings.")),
        action: SnackBarAction(
          label: getLocalText.s("Settings"),
          onPressed: () => unawaited(ul.UrlLauncher.openLocationSettings()),
        ),
      ),
    );
  }

  Future<List<WifiEntry>> _pickSavedWifi() async {
    final result = await showWifiSavedPickerSheet(
      context,
      excludeRuleId: widget.initial.id,
    );
    if (result == null || !mounted) return const [];
    return result.toList();
  }

  Future<List<WifiEntry>> _manualAddWifi() async {
    final result = await showWifiManualAddDialog(context);
    if (result == null || !mounted) return const [];
    await SettingsStorage.addToWifiHistory(result.ssid, result.bssid);
    return [result];
  }

  /// §567 — tap по подсказке секции Wi-Fi ведёт туда, где причина
  /// чинится: геолокация — системный тумблер, разрешения — диалог с
  /// кнопками «Allow Wi-Fi info» / «Open Settings».
  Future<void> _onTapWifiHint() async {
    switch (_wifiHint) {
      case null:
        return;
      case WifiHint.locationOff:
        await ul.UrlLauncher.openLocationSettings();
      case WifiHint.preciseLocation ||
            WifiHint.backgroundLocation ||
            WifiHint.nearbyWifi:
        await WifiPermissionDialog.show(context,
            missing: _wifiMissing.isNotEmpty
                ? _wifiMissing
                : _defaultWifiMissing);
    }
    if (mounted) unawaited(_refreshWifiHint());
  }

  /// §757 — выбор приложений для поля пакетов условия Apps.
  Future<List<String>?> _openAppPicker(List<String> selected) async {
    final result = await Navigator.push<AppPickerResult>(
      context,
      MaterialPageRoute(
        builder: (_) => AppPickerScreen(selected: selected.toSet()),
      ),
    );
    if (result == null || !mounted) return null;
    return result.packages;
  }

  void _onBoolVarFailed(String varDisplay) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(getLocalText.s("Failed to download SRS for \"%s\". Check internet and try again.", varDisplay)),
      ),
    );
  }

  // ─── Build ───────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final actions = ParamsTabActions(
      onSave: _save,
      onDelete: _delete,
      assist: ConditionAssist(
        pickApps: _openAppPicker,
        addCurrentWifi: _addCurrentWifi,
        pickSavedWifi: _pickSavedWifi,
        manualWifi: _manualAddWifi,
        onOpenWifiPermissions: _onTapWifiHint,
        wifiHint: _wifiHint,
      ),
      onShowCloudMenu: _showCloudMenu,
      onBoolVarFailed: _onBoolVarFailed,
    );

    return CustomRuleEditScope(
      notifier: _ctrl,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          unawaited(_handleBack());
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(getLocalText.s("Edit rule")),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: _handleBack,
            ),
            actions: [
              // §264 — locked-пресет (traffic-processing) нельзя удалить:
              // delete-иконку скрываем.
              if (!(_ctrl.preset?.locked ?? false))
                IconButton(
                  tooltip: getLocalText.s("Delete rule"),
                  icon: Icon(Icons.delete_outline,
                      color: Theme.of(context).colorScheme.error),
                  onPressed: _delete,
                ),
              _SaveIconButton(controller: _ctrl, onPressed: _save),
            ],
            bottom: TabBar(
              controller: _tabs,
              tabs: [
                Tab(text: getLocalText.s("Params")),
                if (_tabs.length == 3) Tab(text: getLocalText.s("DNS")),
                Tab(text: getLocalText.s(1, "View")),
              ],
            ),
          ),
          body: FocusSafeTabBarView(
            controller: _tabs,
            children: [
              ParamsTab(
                outboundOptions: widget.outboundOptions,
                targetServers: widget.targetServers,
                actions: actions,
              ),
              if (_tabs.length == 3) const DnsTab(),
              const ViewTab(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Save-icon в AppBar: подсвечивается primary-цветом если `isDirty()`.
/// Вынесено в отдельный widget чтобы rebuild ограничивался только этой
/// кнопкой (а не всем AppBar'ом) когда controller notify'ит.
class _SaveIconButton extends StatelessWidget {
  const _SaveIconButton({required this.controller, required this.onPressed});

  final CustomRuleEditController controller;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (ctx, _) {
        final dirty = controller.isDirty();
        // §447 — та же блокировка, что у Save формы; причина — в подсказке.
        final blocked = controller.saveBlockReason;
        return IconButton(
          tooltip: blocked ?? getLocalText.s("Save"),
          icon: Icon(Icons.save,
              color: dirty && blocked == null
                  ? Theme.of(ctx).colorScheme.primary
                  : null),
          onPressed: blocked == null ? onPressed : null,
        );
      },
    );
  }
}

/// Результат редактора — либо сохранение, либо удаление.
class _CustomRuleEditResult {
  const _CustomRuleEditResult._({this.saved, this.wasDeleted = false});
  final CustomRule? saved;
  final bool wasDeleted;

  factory _CustomRuleEditResult.saved(CustomRule rule) =>
      _CustomRuleEditResult._(saved: rule);
  factory _CustomRuleEditResult.deleted() =>
      const _CustomRuleEditResult._(wasDeleted: true);
}

/// Публичный wrapper для использования в RoutingScreen.
class CustomRuleEditResult {
  const CustomRuleEditResult._internal(this._inner);
  final _CustomRuleEditResult _inner;

  CustomRule? get saved => _inner.saved;
  bool get wasDeleted => _inner.wasDeleted;
}

Future<CustomRuleEditResult?> openCustomRuleEditor(
  BuildContext context, {
  required CustomRule initial,
  required List<OutboundOption> outboundOptions,
  required Set<String> existingNames,
  SelectableRule? preset,
  String? displayName,
  List<PresetNode> presetNodes = const [],
  List<RuleTargetServer> targetServers = const [],
}) async {
  final result = await Navigator.push<_CustomRuleEditResult>(
    context,
    MaterialPageRoute(
      builder: (_) => CustomRuleEditScreen(
        initial: initial,
        outboundOptions: outboundOptions,
        existingNames: existingNames,
        preset: preset,
        displayName: displayName,
        presetNodes: presetNodes,
        targetServers: targetServers,
      ),
    ),
  );
  if (result == null) return null;
  final saved = result.saved;
  if (saved == null || saved is CustomRulePreset) {
    return CustomRuleEditResult._internal(result);
  }
  // Короткие имена серверов и наборов пресета в JSON правила → полные.
  final names = await PresetFullNames.load();
  return CustomRuleEditResult._internal(
      _CustomRuleEditResult.saved(names.completeRule(saved)));
}
