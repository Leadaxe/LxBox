// §046 — Tunnel apps tab. OS-level split-tunneling control.
//
// UI для `tun_apps` storage shape (mode + packages list).
// Builder applyTunPackages() трансформирует это в config.tun.{include,exclude}_package.
// Native слой BoxVpnService.kt:557-560 далее пробрасывает в VpnService.Builder.
//
// Списки применяются в `builder.establish()`: ядро зовёт `openTun` при каждом
// старте box-инстанса, а reload (`startOrReloadService`) его пересобирает —
// хватает лёгкой перезагрузки, не только full restart (§076: Home-banner
// «Apply / Restart»); на устройстве не сверено. В Proxy-режиме tun нет —
// список не действует.

import 'dart:async';

import 'package:flutter/material.dart';

import '../controllers/home_controller.dart';
import '../controllers/subscription_controller.dart';
import '../services/app_info_cache.dart';
import '../services/settings_storage.dart' show SettingsStorage, TunAppsConfig;
import 'app_picker_screen.dart';
import 'lazy_persist_mixin.dart';
import 'settings_screen.dart';
import '../services/l10n/locale_controller.dart';
import '../widgets/app_uid_subtitle.dart';

class TunAppsTab extends StatefulWidget {
  const TunAppsTab({
    super.key,
    required this.homeController,
    required this.subController,
  });

  final HomeController homeController;
  final SubscriptionController subController;

  @override
  State<TunAppsTab> createState() => _TunAppsTabState();
}

class _TunAppsTabState extends State<TunAppsTab>
    with WidgetsBindingObserver, LazyPersistMixin<TunAppsTab> {
  TunAppsConfig _cfg = const TunAppsConfig(mode: 'off', packages: <String>[]);
  // §076: `_appliedCfg` / `_isModified` / `_listEq` / local restart banner +
  // button — удалены. Staging через LazyPersistMixin (§085 R4 / §107):
  //   - mutations → markDirty() + setState; буфер сразу в _cache (stageChanges)
  //   - dispose / AppLifecycleState.paused → flushToDisk (atomic write)
  //   - markDirty set'ит subController.configDirty = true sync
  //   - home banner показывает «Apply / Restart» глобально
  bool _loading = true;

  @override
  SubscriptionController get lazyController => widget.subController;

  @override
  void initState() {
    super.initState();
    widget.subController.addListener(_onOutside);
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.subController.removeListener(_onOutside);
    super.dispose();
  }

  Future<void> _load() async {
    final cfg = await SettingsStorage.getTunApps();
    await rememberStored();
    if (!mounted || rereadOutdated) return;
    setState(() {
      _cfg = cfg;
      _loading = false;
    });
    // 693 итер. 3: данные и иконку приложения запрашивает сама плитка, когда
    // появляется на экране (_TunAppTile.initState), а не вкладка для всех
    // пакетов разом. Имена и UID всех приложений даёт один loadAllApps.
    // Подсказка об общем UID считается по полному списку приложений.
    if (cfg.packages.isNotEmpty) unawaited(AppInfoCache.loadAllApps());
  }

  /// §107: staging — `_cfg` в `_cache` на каждую мутацию; дисковый flush —
  /// mixin'ом (flushToDisk) на dispose/paused. `configDirty` уже set'нут в
  /// `markDirty()` синхронно — не трогаем.
  @override
  List<String> get stagedSections => const ['tun_apps'];

  @override
  Future<void> rereadBuffers() => _load();

  void _onOutside() {
    if (!_loading) unawaited(followOutside());
  }

  @override
  Future<void> stageChanges() async {
    await SettingsStorage.setTunApps(_cfg, flush: false);
  }

  void _setMode(String mode) {
    setState(() {
      _cfg = _cfg.copyWith(mode: mode);
    });
    markDirty();
  }

  Future<void> _pickApps() async {
    final opened = storedNow;
    final result = await Navigator.push<AppPickerResult>(
      context,
      MaterialPageRoute(
        builder: (_) => AppPickerScreen(selected: _cfg.packages.toSet()),
      ),
    );
    if (result == null || !mounted) return;
    final newPackages = List<String>.from(result.packages)..sort();
    setState(() {
      _cfg = _cfg.copyWith(packages: newPackages);
    });
    markDirty(since: opened);
  }

  void _removeApp(String pkg) {
    setState(() {
      _cfg = _cfg.copyWith(
        packages: _cfg.packages.where((p) => p != pkg).toList(),
      );
    });
    markDirty();
  }

  void _clearAll() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getLocalText.s("Clear all apps?")),
        content: Text(
          getLocalText.plural("Remove all %1\$d apps from the list. Mode (%2\$s) is kept.", _cfg.packages.length, _cfg.mode),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(getLocalText.s("Cancel")),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              setState(() => _cfg = _cfg.copyWith(packages: const <String>[]));
              markDirty();
            },
            child: Text(getLocalText.s("Clear")),
          ),
        ],
      ),
    );
  }

  void _openVpnSettingsSystem() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          subController: widget.subController,
          homeController: widget.homeController,
          initialTab: 0, // 0 = System (VpnService toggles); per-app split
                          // — это System-level фича, не Core sing-box.
        ),
      ),
    );
  }

  void _showHelp() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getLocalText.s("Tunnel apps — OS-level split")),
        content: SingleChildScrollView(
          child: Text(getLocalText.s("This is OS-level split-tunneling. It controls which apps see the VPN tunnel at all — packets from excluded apps go directly via cellular/wifi without entering sing-box.\n\n• Off — every app uses the VPN (default)\n• Allow-list — ONLY listed apps go through VPN; everything else bypasses\n• Deny-list — listed apps bypass VPN; everything else goes through\n\nNote: apps in the Allow-list still go through your normal routing rules. Apps that bypass the tunnel are not visible to sing-box at all — your custom rules with package_name will not match them.\n\nChanges apply when the tunnel is created next — restart or reload the core from the home screen banner (Android reads the list only while creating the tun interface).\n\nIn Proxy mode there is no tun interface, so this list has no effect.")),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(getLocalText.s("OK")),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    // Подписка на icon-cache updates: re-render когда AppInfo подгружаются.
    return AnimatedBuilder(
      animation: AppInfoCache.revision,
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    // §076: tunnelUp / showRestartBanner — удалены. Home banner показывает
    // «Apply / Restart» глобально через configDirty + configChangedNeedRestart.
    final bottomPad = MediaQuery.of(context).padding.bottom + 24;

    // 693 итер. 3: список ленивый — плитки строятся только для видимых
    // строк. Сортировка — один раз на build, не на плитку.
    final sorted = _cfg.isOff || _cfg.packages.isEmpty
        ? const <String>[]
        : _sortedPackages();
    final head = <Widget>[
        // ─── Header: Mode + tooltip + overflow ───
        Row(
          children: [
            Text(getLocalText.s("Mode"), style: tt.titleMedium),
            const SizedBox(width: 4),
            Tooltip(
              message:
                  'OS-level split-tunneling. Apps in Allow-list go through tun '
                  '— routing rules apply normally. Apps outside Allow-list (or '
                  'in Deny-list) bypass VPN entirely; sing-box doesn\'t see '
                  'them, custom rules with package_name won\'t match.',
              triggerMode: TooltipTriggerMode.tap,
              child: Icon(
                Icons.info_outline,
                size: 18,
                color: cs.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            PopupMenuButton<String>(
              tooltip: getLocalText.s("More"),
              icon: const Icon(Icons.more_vert),
              onSelected: (v) {
                switch (v) {
                  case 'vpn_system':
                    _openVpnSettingsSystem();
                  case 'clear':
                    _clearAll();
                  case 'help':
                    _showHelp();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'vpn_system',
                  child: ListTile(
                    leading: const Icon(Icons.tune),
                    title: Text(getLocalText.s("VPN settings (System)")),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'clear',
                  enabled: _cfg.packages.isNotEmpty,
                  child: Text(getLocalText.s("Clear all")),
                ),
                PopupMenuItem(
                    value: 'help', child: Text(getLocalText.s("Help"))),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'off', label: Text(getLocalText.s("Off"))),
            ButtonSegment(
                value: 'allow', label: Text(getLocalText.s("Allow-list"))),
            ButtonSegment(
                value: 'deny', label: Text(getLocalText.s("Deny-list"))),
          ],
          selected: {_cfg.mode},
          onSelectionChanged: (s) => _setMode(s.first),
        ),
        const SizedBox(height: 8),
        Text(
          _modeDescription(_cfg.mode),
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),

        // §076: локальный «Restart needed» banner удалён.
        // Home banner единый source-of-truth для «Apply / Restart».

        if (!_cfg.isOff) ...[
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                getLocalText.s("Apps in this list (%d)", _cfg.packages.length),
                style: tt.titleMedium,
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: _pickApps,
                icon: const Icon(Icons.add, size: 18),
                label: Text(getLocalText.s("Add app")),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_cfg.packages.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                getLocalText.s("No apps yet. Tap \"Add app\" to pick."),
                textAlign: TextAlign.center,
                style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
        ],
    ];
    final indexOf = <String, int>{
      for (var i = 0; i < sorted.length; i++) sorted[i]: head.length + i,
    };

    return ListView.builder(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
      itemCount: head.length + sorted.length,
      // Плитка держит своё состояние (запрос уже сделан), когда строка
      // сдвигается после прихода имён и пересортировки.
      findChildIndexCallback: (key) =>
          key is ValueKey<String> ? indexOf[key.value] : null,
      itemBuilder: (context, i) {
        if (i < head.length) return head[i];
        final pkg = sorted[i - head.length];
        return _TunAppTile(
          key: ValueKey<String>(pkg),
          pkg: pkg,
          onRemove: () => _removeApp(pkg),
        );
      },
    );
  }

  List<String> _sortedPackages() {
    final list = List<String>.from(_cfg.packages);
    list.sort((a, b) {
      final na = AppInfoCache.of(a)?.appName ?? a;
      final nb = AppInfoCache.of(b)?.appName ?? b;
      return na.toLowerCase().compareTo(nb.toLowerCase());
    });
    return list;
  }

  String _modeDescription(String mode) {
    switch (mode) {
      case 'allow':
        return 'Only selected apps go through VPN. Others bypass via cellular/wifi.';
      case 'deny':
        return 'Selected apps bypass VPN. Others go through.';
      default:
        return 'All apps go through VPN (default).';
    }
  }
}

/// 693 итер. 3: плитка сохранённого приложения. Данные и иконку запрашивает
/// при появлении на экране — один раз в initState, не на каждый пересбор по
/// [AppInfoCache.revision]: иначе приложение без иконки (пустой ответ)
/// запрашивалось бы по кругу. Ушла с экрана и вернулась — одна новая попытка.
class _TunAppTile extends StatefulWidget {
  const _TunAppTile({super.key, required this.pkg, required this.onRemove});

  final String pkg;
  final VoidCallback onRemove;

  @override
  State<_TunAppTile> createState() => _TunAppTileState();
}

class _TunAppTileState extends State<_TunAppTile> {
  @override
  void initState() {
    super.initState();
    AppInfoCache.ensure(widget.pkg);
  }

  @override
  void didUpdateWidget(covariant _TunAppTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pkg != widget.pkg) AppInfoCache.ensure(widget.pkg);
  }

  @override
  Widget build(BuildContext context) {
    final pkg = widget.pkg;
    final info = AppInfoCache.of(pkg);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    // §109: метка только при ПОДТВЕРЖДЁННОМ native'ом not-found.
    // «Ещё грузится» / «проверка сорвалась (timeout)» → обычный tile без
    // метки (раньше любая неудача красила «uninstalled» до конца сессии).
    final uninstalled = AppInfoCache.isNotFound(pkg);
    final displayName = info?.appName ?? pkg;

    Widget leading;
    final icon = info?.icon;
    final placeholder = CircleAvatar(
      radius: 18,
      backgroundColor: cs.surfaceContainerHighest,
      child: Icon(
        uninstalled ? Icons.help_outline : Icons.android,
        size: 20,
        color: cs.onSurfaceVariant,
      ),
    );
    if (icon != null) {
      // 693 итер. 2: декодировать в размер плитки (36 dp × 3), битая
      // картинка → та же заглушка.
      leading = Opacity(
        opacity: uninstalled ? 0.4 : 1.0,
        child: Image.memory(
          icon,
          width: 36,
          height: 36,
          cacheWidth: 108,
          cacheHeight: 108,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => placeholder,
        ),
      );
    } else {
      leading = placeholder;
    }

    return ListTile(
      leading: leading,
      title: Text(
        displayName,
        style: TextStyle(
          color: uninstalled ? cs.onSurfaceVariant : null,
        ),
      ),
      subtitle: AppUidSubtitle(
        text: uninstalled ? getLocalText.s("%s — not installed; the system ignores it", pkg) : pkg,
        uid: uninstalled ? null : info?.uid,
        peers: uninstalled ? const [] : AppInfoCache.uidPeers(pkg),
        style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
      trailing: IconButton(
        icon: const Icon(Icons.close, size: 20),
        tooltip: getLocalText.s("Remove"),
        onPressed: widget.onRemove,
      ),
    );
  }
}
