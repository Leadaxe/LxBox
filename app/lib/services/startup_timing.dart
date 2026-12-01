/// Строка времени холодного старта в журнале приложения (задача 772, раздел
/// «Замер этапов»): одна на процесс, от первой строки `main()` до первого
/// кадра с прочитанным конфигом и восстановленными узлами подписок. Только
/// запись времени: на ход старта не влияет — отметки ставятся побочно,
/// ничего не ждут.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../vpn/platform_channels.dart';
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
    unawaited(_write());
  }

  Future<void> _write() async {
    final before = await _beforeMainMs();
    // По времени, при равном — в порядке отметок.
    final order = _marks.keys.toList();
    final marks = _marks.entries.toList()
      ..sort((a, b) {
        final byTime = a.value.compareTo(b.value);
        return byTime != 0
            ? byTime
            : order.indexOf(a.key).compareTo(order.indexOf(b.key));
      });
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

  /// Тест-шов: возраст процесса вместо нативного вызова.
  @visibleForTesting
  Future<int?> Function()? processAgeForTesting;

  static const MethodChannel _utils = MethodChannel(PlatformChannels.utils);

  /// Возраст процесса к началу `main()`: натив отдаёт возраст процесса на
  /// момент вызова (`SystemClock.uptimeMillis() −
  /// Process.getStartUptimeMillis()`), из него вычитается время от `main()`
  /// до середины вызова. Спрашивается при записи строки, не на старте.
  /// `null` — не Android или вызов не удался.
  Future<int?> _beforeMainMs() async {
    final probe = processAgeForTesting;
    if (probe == null && !Platform.isAndroid) return null;
    try {
      final sentMs = _clock.elapsedMilliseconds;
      final age = probe != null
          ? await probe()
          : await _utils.invokeMethod<int>('processAgeMs');
      if (age == null) return null;
      final atMs = (sentMs + _clock.elapsedMilliseconds) ~/ 2;
      final before = age - atMs;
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
    processAgeForTesting = null;
  }
}
