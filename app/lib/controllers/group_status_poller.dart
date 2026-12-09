import 'dart:async';

import 'package:flutter/widgets.dart';

import '../vpn/cc_channel.dart';

/// §795 (ядро lx.51, SPEC 168 §6.1) — живое состояние одной группы для
/// экрана узла: `getGroup(tag)` раз в [pollEvery], пока экран открыт, туннель
/// поднят и приложение на переднем плане; раз в секунду — уведомление, чтобы
/// «Last check» / «Next check» тикали.
///
/// Ядро не шлёт кадров на старт и конец проверки (решение владельца в ядре):
/// динамика только опросом. [group] — последний удачный ответ; `null` —
/// ещё не ответило, туннель опущен или группы нет в работающем ядре.
class GroupStatusPoller extends ChangeNotifier with WidgetsBindingObserver {
  GroupStatusPoller({
    required this.tag,
    required this.tunnelUp,
    Future<CcGroup?> Function(String tag)? fetch,
    this.pollEvery = 2,
  }) : _fetch = fetch ?? CcChannel.instance.getGroup;

  final String tag;

  /// Туннель поднят (читается на каждом тике).
  final bool Function() tunnelUp;

  /// Опрос — раз в столько тиков (секунд).
  final int pollEvery;

  final Future<CcGroup?> Function(String tag) _fetch;

  CcGroup? _group;
  CcGroup? get group => _group;

  Timer? _timer;
  int _tick = 0;
  bool _inFlight = false;
  bool _disposed = false;

  /// Начать опрос: сразу запрос, дальше по таймеру.
  void start() {
    if (_timer != null) return;
    WidgetsBinding.instance.addObserver(this);
    _resume();
  }

  void _resume() {
    _timer?.cancel();
    _tick = 0;
    unawaited(_poll());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
  }

  void _onTick() {
    if (_disposed) return;
    _tick++;
    if (_tick % pollEvery == 0) unawaited(_poll());
    // время «назад / через» сдвигается каждую секунду
    if (_group != null) notifyListeners();
  }

  Future<void> _poll() async {
    if (_inFlight || _disposed) return;
    if (!tunnelUp()) {
      if (_group != null) {
        _group = null;
        notifyListeners();
      }
      return;
    }
    _inFlight = true;
    try {
      final g = await _fetch(tag);
      if (_disposed) return;
      // null при живом туннеле (ядро не STARTED, группы нет): прошлое
      // значение не держим — оно бы застыло.
      _group = g;
      notifyListeners();
    } finally {
      _inFlight = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.resumed) {
      _resume();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _pause();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pause();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
