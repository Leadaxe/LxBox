import 'dart:async';

import '../../models/tunnel_status.dart';
import '../../vpn/box_vpn_client.dart';
import '../../vpn/cc_channel.dart';
import '../app_log.dart';
import '../debug/debug_registry.dart';
import '../pending_group_picks.dart';
import '../settings_storage.dart';
import '../workspaces/workspace_controller.dart';
import 'snapshot_store.dart';

/// Настройки вернулись, а VPN не пришёл в прежнее состояние.
class SnapshotVpnError implements Exception {
  const SnapshotVpnError(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

/// Снапшоты: снять всё состояние приложения под именем и вернуть его, не
/// перезапуская приложение и не закрывая чат. VPN при возврате один раз
/// перезапускает ядро, если он был включён.
class SnapshotService {
  SnapshotService._();
  static final SnapshotService I = SnapshotService._();

  /// Имена самого приложения: через API их видно и можно вернуть, но не
  /// создать и не удалить.
  static const aiStep = 'ai_step';
  static const aiStart = 'ai_start';
  static const aiLast = 'ai_last';
  static bool isOwn(String name) =>
      const {aiStep, aiStart, aiLast}.contains(name);

  SnapshotStore get _store => SnapshotStore.I;
  BoxVpnClient get _vpn => BoxVpnClient();

  static const _poll = Duration(milliseconds: 200);
  static const _vpnLimit = Duration(seconds: 60);

  Future<void> _queue = Future.value();

  /// Снимать и возвращать — по одному.
  Future<T> _alone<T>(Future<T> Function() body) {
    final prev = _queue;
    final done = Completer<void>();
    _queue = done.future;
    return prev.then((_) => body()).whenComplete(done.complete);
  }

  static Map<String, String> _picksOf(Iterable<CcGroup> groups) => {
        for (final g in groups)
          if (g.selectable && g.selected.isNotEmpty) g.tag: g.selected,
      };

  /// Снапшоты, снятые при выключенном VPN: что выбрано в группах, ядро скажет
  /// только при следующем подъёме.
  final Set<String> _awaitPicks = {};

  /// Группы работающего ядра (зовёт `HomeController`).
  void noteGroups(List<CcGroup> groups) {
    if (_awaitPicks.isEmpty || groups.isEmpty) return;
    final names = List.of(_awaitPicks);
    _awaitPicks.clear();
    final picks = _picksOf(groups);
    for (final n in names) {
      unawaited(_store.addPicks(n, picks).catchError((Object e) {
        AppLog.I.warning('snapshot "$n": picks not saved: $e');
      }));
    }
  }

  /// Выбор в группе меняют до первого подъёма VPN: то, что скажет ядро, будет
  /// уже новым. Прежний — тот, что стоит в конфиге снапшота.
  void _onPick(String group) {
    for (final n in _awaitPicks) {
      unawaited(() async {
        final old = await _store.defaultOf(n, group);
        await _store.addPicks(n, {group: old ?? ''});
      }()
          .catchError((Object e) {
        AppLog.I.warning('snapshot "$n": pick not saved: $e');
      }));
    }
  }

  Future<List<SnapshotInfo>> list() => _store.list();
  Future<SnapshotInfo?> read(String name) => _store.read(name);

  Future<SnapshotInfo> take(String name) => _alone(() async {
        while (WorkspaceController.I.busy || WorkspaceController.I.switching) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        final clock = Stopwatch()..start();
        _awaitPicks.remove(name);
        PendingGroupPicks.onPick = _onPick;
        var status = await _vpn.getVpnStatus();
        // Служба не ответила вовремя — тоже «выключен», а окно видит VPN.
        for (var i = 0;
            i < 3 &&
                status == TunnelStatus.disconnected &&
                (DebugRegistry.I.home?.state.tunnelUp ?? false);
            i++) {
          await Future<void>.delayed(_poll);
          status = await _vpn.getVpnStatus();
        }
        final up = status == TunnelStatus.connected ||
            status == TunnelStatus.connecting;
        final picks = up ? await _livePicks() : const <String, String>{};
        await SettingsStorage.flushToDisk();
        final s = await _store.take(name,
            vpnUp: up, dirty: SettingsStorage.configDirty, picks: picks);
        if (!up) _awaitPicks.add(name);
        AppLog.I.info('snapshot "$name" taken in ${clock.elapsedMilliseconds} ms '
            '(vpn=${up ? 'on' : 'off'}, picks=${picks.length})');
        return s;
      });

  /// Выбор в ручных группах сейчас; без ядра — пусто.
  Future<Map<String, String>> currentPicks() async =>
      await _vpn.getVpnStatus() == TunnelStatus.connected
          ? await _livePicks()
          : const {};

  Future<Map<String, String>> _livePicks() async {
    try {
      final g = await CcChannel.instance.getGroups();
      if (g != null) return _picksOf(g);
    } catch (_) {
      // Ядро ещё поднимается: возьмём то, что знает окно.
    }
    return _picksOf(DebugRegistry.I.home?.state.ccGroups ?? const []);
  }

  Future<bool> delete(String name) => _alone(() async {
        _awaitPicks.remove(name);
        return _store.delete(name);
      });

  /// Вернуть состояние снапшота [s]. [SnapshotVpnError] — настройки вернулись,
  /// VPN нет; другая ошибка — не вернулись настройки, снапшот цел.
  Future<void> restore(SnapshotInfo s) => _alone(() async {
        AppLog.I.info('snapshot "${s.name}": restoring');
        WorkspaceController.I.restoring = true;
        try {
          await WorkspaceController.I
              .runSceneRestore(() => _store.copyBack(s));
          await _finish(s);
        } finally {
          WorkspaceController.I.restoring = false;
        }
      });

  /// Дольше этого убитое восстановление VPN не трогает: человек мог уже сам
  /// включить или выключить его.
  static const _tailFor = Duration(minutes: 3);

  /// Хвост восстановления, до которого не дошёл убитый процесс.
  Future<void> finishPending() => _alone(() async {
        final j = await _store.readJournal();
        if (j == null) return;
        final s = await _store.read(j.name);
        // Файлы не доведены на старте — теперь поздно: приложение работает на
        // том, что есть, и человек мог это править.
        if (s == null ||
            j.files ||
            DateTime.now().difference(j.at) > _tailFor) {
          return _store.clearJournal();
        }
        WorkspaceController.I.restoring = true;
        try {
          await _finish(s);
        } on SnapshotVpnError catch (e) {
          AppLog.I.warning('snapshot "${s.name}": VPN: $e');
        } finally {
          WorkspaceController.I.restoring = false;
        }
      });

  Future<void> _finish(SnapshotInfo s) async {
    final String? reason;
    try {
      reason = await _bringVpn(s.vpnUp);
    } finally {
      await _store.clearJournal();
    }
    if (reason != null) throw SnapshotVpnError(reason);
    AppLog.I.info('snapshot "${s.name}": restored');
  }

  /// VPN — как в снапшоте. Напрямую со службой: главный экран пересоздаётся, а
  /// у свёрнутого приложения его может не быть вовсе. `null` — готово.
  Future<String?> _bringVpn(bool up) async {
    final limit = DateTime.now().add(_vpnLimit);
    Future<TunnelStatus> settled() async {
      while (true) {
        final s = await _vpn.getVpnStatus();
        if (s != TunnelStatus.connecting && s != TunnelStatus.stopping ||
            DateTime.now().isAfter(limit)) {
          return s;
        }
        await Future<void>.delayed(_poll);
      }
    }

    var status = await settled();
    if (!up) {
      if (status != TunnelStatus.connected &&
          status != TunnelStatus.connecting) {
        return null;
      }
      return await _vpn.stopVPN() ? null : 'VPN did not stop';
    }
    if (status == TunnelStatus.connected) {
      final before = await _vpn.getReloadsDone();
      var sent = false;
      try {
        sent = await _vpn.reloadVPN();
      } catch (e) {
        AppLog.I.warning('snapshot: core restart: $e');
      }
      while (sent && DateTime.now().isBefore(limit)) {
        final done = await _vpn.getReloadsDone();
        if (before != null && done != null && done > before) {
          DebugRegistry.I.home?.coreRestartedOutside();
          return null;
        }
        status = await _vpn.getVpnStatus();
        if (status != TunnelStatus.connected) break;
        await Future<void>.delayed(_poll);
      }
      status = await settled();
      if (status == TunnelStatus.connected) return 'the core did not restart';
    }
    final r = await _vpn.startVpnHeadless();
    if (!r.started) {
      return r.needsConsent
          ? 'VPN permission is not granted'
          : 'VPN did not start';
    }
    // Служба принимает старт раньше, чем меняет статус.
    var seen = false;
    while (DateTime.now().isBefore(limit)) {
      status = await _vpn.getVpnStatus();
      if (status == TunnelStatus.connected) return null;
      if (status == TunnelStatus.connecting) {
        seen = true;
      } else if (seen) {
        return await _vpn.getLastCoreStop() ?? 'VPN did not start';
      }
      await Future<void>.delayed(_poll);
    }
    return await _vpn.getLastCoreStop() ?? 'VPN did not start in time';
  }
}
