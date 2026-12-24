import 'dart:async';

import '../../../controllers/home_controller.dart';
import '../../../models/tunnel_status.dart';
import '../../../vpn/box_vpn_client.dart';
import '../../core_reject/core_reject_guard.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import 'action_params.dart';
import 'load_wait.dart';

/// `wait=<секунды>` у вызовов, которые поднимают VPN: ответ приходит, когда
/// VPN подключился, а не когда команда принята.
const Set<String> _kVpnWaitPaths = {
  '/action/start-vpn',
  '/action/start-vpn-headless',
  '/action/reconnect',
  '/action/reload-vpn',
};

const int kMaxVpnWaitSeconds = 60;

/// Замер серверов тоже ждёт сам, `wait` у него о другом: сколько мерить.
const String kNodesTestPath = '/nodes/test';

const String _kStopPath = '/action/stop-vpn';

/// Сколько `stop-vpn` ждёт остановки, если `wait` не задан.
const int kVpnStopSeconds = 10;

/// Сколько ждать; `null` — параметра нет, ответ сразу, как раньше.
Duration? vpnWaitOf(DebugRequest req) {
  final s = req.qInt('wait');
  if (s == null) return null;
  if (s < 1 || s > kMaxVpnWaitSeconds) {
    throw const BadRequest(
        'query param "wait" must be 1..$kMaxVpnWaitSeconds seconds');
  }
  return Duration(seconds: s);
}

/// Прибавка к пределу времени запроса. Неверное число ответит обработчик.
Duration vpnWaitBudget(DebugRequest request) {
  final req = actionParams(request).req;
  // Возврат снапшота ждёт перезапуска или подъёма VPN сам.
  if (req.path.startsWith('/snapshots/') && req.path.endsWith('/restore')) {
    return const Duration(seconds: kMaxVpnWaitSeconds);
  }
  if (req.path == kNodesTestPath) {
    final s = int.tryParse(req.query['wait'] ?? '') ?? 0;
    return s < 1 || s > kMaxVpnWaitSeconds ? Duration.zero : Duration(seconds: s);
  }
  final stop = req.path == _kStopPath;
  if (!stop && !_kVpnWaitPaths.contains(req.path)) return loadWaitBudget(req);
  final s =
      int.tryParse(req.query['wait'] ?? '') ?? (stop ? kVpnStopSeconds : 0);
  return s < 1 || s > kMaxVpnWaitSeconds ? Duration.zero : Duration(seconds: s);
}

const Duration _kReloadPoll = Duration(milliseconds: 200);

/// Старт: годится и уже поднятый VPN — старт его не трогает. [command]
/// возвращает причину отказа (пусто — неизвестна) или `null` — принято.
Future<Map<String, Object?>> waitVpnStart(
  HomeController home,
  Duration wait,
  Future<String?> Function() command,
) =>
    _wait(home, wait, (w) async {
      // Идёт прошлая остановка: её конец — не итог этого старта.
      w.skipDown = home.state.tunnel == TunnelStatus.stopping;
      final problem = await command();
      if (problem != null) {
        w.fail(problem);
      } else if (home.state.tunnel == TunnelStatus.connected) {
        w.up();
      }
    });

/// Старт через страховку: отказ ядра посреди прогона — ещё не итог, итог
/// даёт сам прогон.
Future<Map<String, Object?>> waitVpnGuard(
  HomeController home,
  Duration wait,
  Future<CoreRejectRun?> Function() run,
) =>
    _wait(home, wait, (w) async {
      w.ignoreDown = true;
      final r = await run();
      if (home.state.tunnel == TunnelStatus.connected) {
        w.up();
      } else {
        w.fail(r?.error ?? '');
      }
    });

/// Остановка и старт: прежнее соединение не считается, нужно новое.
Future<Map<String, Object?>> waitVpnReconnect(
  HomeController home,
  Duration wait,
) =>
    _wait(home, wait, (w) async {
      w.fresh = true;
      w.skipDown = switch (home.state.tunnel) {
        TunnelStatus.connected ||
        TunnelStatus.connecting ||
        TunnelStatus.stopping =>
          true,
        _ => false,
      };
      await home.reconnect();
      final problem = home.reloadRefusal ?? home.startProblem;
      if (problem != null) w.fail(problem);
    });

/// Перезапуск ядра на живом VPN: статус при нём не меняется, конец виден по
/// счёту удавшихся перезапусков в службе.
Future<Map<String, Object?>> waitVpnReload(
  HomeController home,
  Duration wait,
) =>
    _wait(home, wait, (w) async {
      w.fresh = true;
      if (!home.canReload) {
        w.fail(home.state.tunnel == TunnelStatus.connected
            ? 'another restart is still running, try again in a few seconds'
            : 'VPN is off, there is nothing to restart');
        return;
      }
      final vpn = BoxVpnClient();
      final before = await vpn.getReloadsDone();
      if (!await home.reloadVpn()) {
        w.fail(home.reloadRefusal ?? '');
        return;
      }
      while (!w.isDone) {
        final done = await vpn.getReloadsDone();
        if (before != null && done != null && done > before) {
          if (home.state.tunnel == TunnelStatus.connected) w.up();
          return;
        }
        await Future<void>.delayed(_kReloadPoll);
      }
    });

/// Остановка. Ответ — когда служба закрыла ядро и объявила «остановлен»: по
/// этому же состоянию проба узлов и другие вызовы отказывают «VPN is running».
Future<Map<String, Object?>> waitVpnStop(
  HomeController home,
  Duration wait,
) async {
  final clock = Stopwatch()..start();
  final before = await BoxVpnClient().getVpnStatus();
  final off = before == TunnelStatus.disconnected ||
      before == TunnelStatus.revoked;
  // И при выключенном VPN: остановка гасит идущий прогон страховки.
  final ok = await home.stop().timeout(wait, onTimeout: () => false);
  bool shown() => switch (home.state.tunnel) {
        TunnelStatus.disconnected || TunnelStatus.revoked => true,
        _ => false,
      };
  // Экран узнаёт об остановке событием, оно отстаёт; служба не ответила в
  // свой срок — событие и есть ответ.
  final limit = ok ? _kStopEvent : wait - clock.elapsed;
  final event = Stopwatch()..start();
  // Экран мог отстать и считать VPN выключенным: без ответа службы на саму
  // остановку спросить и её.
  Future<bool> down() async =>
      shown() &&
      (ok ||
          switch (await BoxVpnClient().getVpnStatus()) {
            TunnelStatus.disconnected || TunnelStatus.revoked => true,
            _ => false,
          });
  while (!await down() && event.elapsed < limit) {
    await Future<void>.delayed(_kStopPoll);
  }
  if (!ok && !await down()) {
    throw NotStopped(
        state: home.state.tunnel.name, waitedMs: clock.elapsedMilliseconds);
  }
  return {'already_stopped': off, 'waited_ms': clock.elapsedMilliseconds};
}

const Duration _kStopPoll = Duration(milliseconds: 50);
const Duration _kStopEvent = Duration(seconds: 1);

class _Waiter {
  _Waiter(this._home) : _connectsBefore = _home.connectCount;

  final HomeController _home;
  final int _connectsBefore;

  /// `null` — подключился, иначе причина (пусто — неизвестна).
  final _done = Completer<String?>();

  /// Нужно новое соединение, не то, что было до команды.
  bool fresh = false;

  /// Ближайшая остановка — часть самой команды.
  bool skipDown = false;

  /// Остановки не итог: решает команда.
  bool ignoreDown = false;

  bool get isDone => _done.isCompleted;

  void up() {
    if (!isDone) _done.complete(null);
  }

  void fail(String reason) {
    if (!isDone) _done.complete(reason);
  }

  void onVerdict(String? reason) {
    if (reason == null) {
      if (!fresh || _home.connectCount > _connectsBefore) up();
    } else if (ignoreDown) {
      return;
    } else if (skipDown) {
      skipDown = false;
    } else {
      fail(reason);
    }
  }
}

Future<Map<String, Object?>> _wait(
  HomeController home,
  Duration wait,
  Future<void> Function(_Waiter w) command,
) async {
  final clock = Stopwatch()..start();
  final w = _Waiter(home);
  final verdicts = home.startVerdicts.listen(w.onVerdict);
  try {
    unawaited(command(w).catchError((Object e) => w.fail('$e')));
    final reason = await w._done.future.timeout(wait, onTimeout: () => '');
    if (reason == null) {
      return {'connected': true, 'waited_ms': clock.elapsedMilliseconds};
    }
    w.fail(reason); // останавливает опрос после срока
    throw NotConnected(
      state: home.state.tunnel.name,
      reason: reason.isEmpty ? null : reason,
      waitedMs: clock.elapsedMilliseconds,
    );
  } finally {
    unawaited(verdicts.cancel());
  }
}
