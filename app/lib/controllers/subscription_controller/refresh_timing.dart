/// Строка времени этапов одного обновления подписки в журнале приложения
/// (задача 772, раздел «Замер этапов»). Только запись времени: на ход
/// обновления не влияет.
library;

import 'cache_rehydrate.dart';

/// Время этапов одного обновления: этапы идут подряд, каждый закрывается
/// отсечкой [lap] от предыдущей, так что сумма этапов равна `total`.
final class RefreshTiming {
  RefreshTiming(this.label) {
    _clock.start();
  }

  /// Замаскированный адрес подписки.
  final String label;

  final Stopwatch _clock = Stopwatch();
  int _lastUs = 0;
  final List<(String, int, String?)> _stages = [];
  String? _parseDetail;

  /// Закрыть этап [name]: время от прошлой отсечки. [note] — пояснение в
  /// скобках после времени.
  void lap(String name, {String? note}) {
    final now = _clock.elapsedMicroseconds;
    _stages.add((name, now - _lastUs, note));
    _lastUs = now;
  }

  /// Разбор прошёл в воркере. [calledAtUs] — вызов воркера, [returnedAtUs] —
  /// результат на main (оба по часам процесса), [replayUs] — воспроизведение
  /// журнала воркера. Без [timing] (подменённый воркер) — только пометка.
  void noteWorker(WorkerTiming? timing,
      {required int calledAtUs,
      required int returnedAtUs,
      required int replayUs}) {
    if (timing == null) {
      _parseDetail = 'no worker timing';
      return;
    }
    final spawn = timing.startedAtUs - calledAtUs;
    final back = returnedAtUs - timing.startedAtUs - timing.workUs;
    _parseDetail = 'spawn→start ${_ms(spawn)}, env ${_ms(timing.envUs)}, '
        'work ${_ms(timing.workUs - timing.envUs)}, return ${_ms(back)}, '
        'replay ${_ms(replayUs)}, parts ${timing.parts}';
  }

  /// Воркер отказал — разбор повторён на main.
  void noteMainFallback() => _parseDetail = 'worker failed, parsed on main';

  /// Пояснение к этапу разбора (для [lap] `parse`).
  String? get parseDetail => _parseDetail;

  /// Готовая строка. [result] — пометка исхода (например, пустой разбор).
  String render({String? result}) {
    final parts = [
      for (final (name, us, note) in _stages)
        '$name ${_ms(us)} ms${note == null ? '' : ' ($note)'}',
      'total ${_ms(_clock.elapsedMicroseconds)} ms',
    ];
    final head = result == null ? label : '$label, $result';
    return 'Refresh timing [$head]: ${parts.join(', ')}';
  }

  static int _ms(int us) => (us / 1000).round();
}
