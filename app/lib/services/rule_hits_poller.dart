import 'dart:async';

import 'package:flutter/widgets.dart';

import '../controllers/home_controller.dart';
import 'builder/rule_origins.dart';
import 'config_dirty_check.dart';
import 'config_staleness.dart';
import 'rule_hits.dart';
import '../vpn/cc_channel.dart';

/// §771 — опрос счётчиков срабатываний правил (ядро SPEC 167) для карточки
/// «By routing rule» экрана статистики: пока экран открыт — раз в [period].
///
/// [snapshot] `null` — показывать нечего (VPN выключен, ядро не ответило).
///
/// Свёрнутое приложение не опрашивает: на `paused`/`hidden` таймер
/// останавливается, на `resumed` запускается снова, если экран всё ещё
/// просит опрос ([setActive]).
class RuleHitsPoller extends ChangeNotifier with WidgetsBindingObserver {
  RuleHitsPoller(this._home, {CcChannel? cc})
      : _cc = cc ?? CcChannel.instance {
    final binding = WidgetsBinding.instance;
    _inForeground = _isForeground(binding.lifecycleState);
    binding.addObserver(this);
  }

  static const period = Duration(seconds: 5);

  final HomeController _home;
  final CcChannel _cc;

  RuleHitsSnapshot? snapshot;

  /// С какого момента идёт счёт: старт VPN, а после перезагрузки конфига
  /// (сумма счётчиков упала — ядро начало заново) — момент, когда это
  /// заметили.
  DateTime? since;

  Timer? _timer;
  bool _busy = false;
  bool _disposed = false;

  /// Карта сохранённого конфига и вердикт «ядро крутит сохранённый конфиг»;
  /// [_loadedForSaved] / [_loadedForRunning] — для каких текстов посчитаны.
  String? _loadedForSaved;
  String? _loadedForRunning;
  RuleOrigins? _origins;
  StalenessVerdict _verdict = StalenessVerdict.unknown;
  int _lastTotal = -1;

  /// Экран просит опрос; идёт он только при [_inForeground].
  bool _wanted = false;
  bool _inForeground = true;

  /// Таймер опроса идёт.
  bool get active => _timer != null;

  void setActive(bool value) {
    _wanted = value;
    _sync();
  }

  static bool _isForeground(AppLifecycleState? state) =>
      state != AppLifecycleState.paused &&
      state != AppLifecycleState.hidden &&
      state != AppLifecycleState.detached;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` — короткие переходы (шторка, звонок), не фон: как у
    // главного экрана, опрос не трогаем.
    if (state == AppLifecycleState.inactive) return;
    _inForeground = _isForeground(state);
    _sync();
  }

  void _sync() {
    final run = _wanted && _inForeground && !_disposed;
    if (run == active) return;
    if (run) {
      _timer = Timer.periodic(period, (_) => _tick());
      unawaited(_tick());
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _tick() async {
    if (_busy || _disposed) return;
    _busy = true;
    try {
      final next = await _read();
      if (_disposed) return;
      snapshot = next;
      notifyListeners();
    } finally {
      _busy = false;
    }
  }

  Future<RuleHitsSnapshot?> _read() async {
    final state = _home.state;
    if (!state.tunnelUp) {
      since = null;
      _lastTotal = -1;
      return null;
    }
    final List<CcRule> rules;
    try {
      rules = await _cc.getRules();
    } catch (_) {
      return null;
    }
    if (rules.isEmpty) return null;
    final total = rules.fold<int>(0, (s, r) => s + r.matchCount);
    // Старт или reload ядра (метка контроллера); сумма упала — ядро начало
    // заново мимо этого процесса UI: момент, когда это заметили.
    final started = _home.coreCountingSince;
    if (since == null || (started != null && started.isAfter(since!))) {
      since = started ?? DateTime.now();
    }
    if (_lastTotal >= 0 && total < _lastTotal) since = DateTime.now();
    _lastTotal = total;

    // Карта и вердикт пересчитываются, когда сменился сохранённый конфиг
    // или снапшот работающего конфига из ядра.
    if (!identical(state.configRaw, _loadedForSaved) ||
        !identical(state.runningConfigRaw, _loadedForRunning)) {
      _loadedForSaved = state.configRaw;
      _loadedForRunning = state.runningConfigRaw;
      final text = await ConfigDirtyCheck.readSavedConfig();
      _origins = text == null ? null : await RuleOriginsStore.loadFor(text);
      _verdict = text == null
          ? StalenessVerdict.unknown
          : await _home.savedConfigVerdict(text);
    }
    final origins = _origins;
    // Конфиг собран без карты (до обновления приложения или правкой руками):
    // раскладывать не по чему — пусть остаётся прежняя карточка.
    if (origins == null) return const RuleHitsSnapshot.unsupported();
    // Ядро крутит не сохранённый конфиг. Вердикт по снапшоту ядра; если
    // ответить нельзя (снапшота нет) — флаг «нужен перезапуск».
    final stale = switch (_verdict) {
      StalenessVerdict.stale => true,
      StalenessVerdict.unknown => state.configChangedNeedRestart,
      _ => false,
    };
    if (stale) return const RuleHitsSnapshot.reconnect();
    return matchRuleHits(origins, rules);
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
