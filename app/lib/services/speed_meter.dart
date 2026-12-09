/// §800 — текущая скорость (байт/с) из накопленных итогов `CcStatus`
/// (`uplinkTotal` / `downlinkTotal`): изменение итога за время окна.
///
/// - Окно не короче [minWindow]: Stats получает тики каждые 0.1 с, и скорость
///   по одному тику прыгала бы; главный и так обновляется раз в секунду.
/// - Разрыв длиннее [maxGap] (поток спал в фоне) скоростью не считается:
///   окно начинается заново, показанное значение не меняется.
/// - Итог уменьшился (новая сессия ядра) — скорость 0, окно заново.
class SpeedMeter {
  SpeedMeter({
    this.minWindow = const Duration(seconds: 1),
    this.maxGap = const Duration(seconds: 3),
  });

  final Duration minWindow;
  final Duration maxGap;

  DateTime? _at;
  int _up = 0;
  int _down = 0;

  /// Последняя посчитанная скорость, байт/с.
  int upload = 0;
  int download = 0;

  /// Принимает итоги на момент [now]. `true` — скорость пересчитана.
  bool add(DateTime now, int upTotal, int downTotal) {
    final at = _at;
    if (at == null) {
      _restart(now, upTotal, downTotal);
      return false;
    }
    final dt = now.difference(at);
    if (dt > maxGap) {
      _restart(now, upTotal, downTotal);
      return false;
    }
    if (dt < minWindow) return false;
    final dUp = upTotal - _up;
    final dDown = downTotal - _down;
    final ms = dt.inMilliseconds;
    upload = dUp < 0 ? 0 : dUp * 1000 ~/ ms;
    download = dDown < 0 ? 0 : dDown * 1000 ~/ ms;
    _restart(now, upTotal, downTotal);
    return true;
  }

  /// Туннель остановлен: скорость 0, окно заново.
  void reset() {
    _at = null;
    upload = 0;
    download = 0;
  }

  void _restart(DateTime now, int up, int down) {
    _at = now;
    _up = up;
    _down = down;
  }
}
