/// Строка времени холодного старта в журнале приложения (задача 772, раздел
/// «Замер этапов»): одна на процесс, от первой строки `main()` до первого
/// кадра с прочитанным конфигом и восстановленными узлами подписок. Только запись времени: на ход старта
/// не влияет — отметки ставятся побочно, ничего не ждут.
library;

import 'dart:io';

import 'app_log.dart';

final class StartupTiming {
  StartupTiming._();
  static final StartupTiming I = StartupTiming._();

  final Stopwatch _clock = Stopwatch();
  final Map<String, int> _marks = {};
  final Map<String, String> _notes = {};
  bool _bootstrapDone = false;
  bool _ready = false;
  bool _written = false;

  /// Первая строка `main()`. Без неё (тесты) все отметки — no-op.
  void start() {
    if (!_clock.isRunning && _marks.isEmpty) _clock.start();
  }

  /// Отметка [name] — мс от начала `main()`; повторная отметка того же
  /// имени не перезаписывает первую (пересоздание главной при смене
  /// пространства и восстановлении бэкапа).
  void mark(String name, {String? note}) {
    if (_written || !_clock.isRunning || _marks.containsKey(name)) return;
    _marks[name] = _clock.elapsedMilliseconds;
    if (note != null) _notes[name] = note;
  }

  /// Первый кадр после того, как прочитан сохранённый конфиг и узлы
  /// подписок восстановлены из кэша, — точка «готов».
  void readyShown() {
    if (_ready || !_clock.isRunning) return;
    mark('ready');
    _ready = true;
    _maybeWrite();
  }

  /// Конец bootstrap главной (при грязном конфиге — пересборка).
  void bootstrapDone({String? note}) {
    if (_bootstrapDone || !_clock.isRunning) return;
    mark('bootstrap', note: note);
    _bootstrapDone = true;
    _maybeWrite();
  }

  void _maybeWrite() {
    if (_written || !_bootstrapDone || !_ready) return;
    _written = true;
    final before = _beforeMainMs();
    final marks = _marks.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final parts = [
      for (final m in marks)
        '${m.key} ${m.value}${_notes[m.key] == null ? '' : ' (${_notes[m.key]})'}',
    ];
    final ready = _marks['ready']!;
    final tail = before == null
        ? 'ready $ready ms after main'
        : 'ready ${before + ready} ms after process start';
    AppLog.I.debug('Startup timing: '
        '${before == null ? '' : 'process start→main $before ms; '}'
        'from main, ms: ${parts.join(', ')}; $tail');
  }

  /// Возраст процесса к началу `main()` по `/proc` (Android, Linux):
  /// `null` — недоступно. Читается при записи строки, не на старте.
  int? _beforeMainMs() {
    if (!(Platform.isAndroid || Platform.isLinux)) return null;
    try {
      final stat = File('/proc/self/stat').readAsStringSync();
      final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
      // Поле 22 (starttime, тики от загрузки); после `)` поля идут с 3-го.
      final startTicks = int.parse(fields[22 - 3]);
      final uptimeS = double.parse(
          File('/proc/uptime').readAsStringSync().split(' ').first);
      // Тик ядра на Android и Linux — 1/100 с (USER_HZ).
      final ageMs = (uptimeS * 1000).round() - startTicks * 10;
      final before = ageMs - _clock.elapsedMilliseconds;
      return before < 0 ? null : before;
    } catch (_) {
      return null;
    }
  }

  /// Тесты: сбросить состояние.
  void resetForTesting() {
    _clock
      ..stop()
      ..reset();
    _marks.clear();
    _notes.clear();
    _bootstrapDone = false;
    _ready = false;
    _written = false;
  }
}
