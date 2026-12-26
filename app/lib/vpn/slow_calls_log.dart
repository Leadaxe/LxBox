import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../services/app_log.dart';

/// Служебные вызовы, на которые Android не ответил в срок: сами по себе не
/// поломка (так бывает, пока телефон загружается), поэтому серия — одна
/// обычная строка, а имена вызовов — в debug. Решение владельца 25.12.2026:
/// красные строки людей пугают.
class SlowCallsLog {
  SlowCallsLog._();
  static final SlowCallsLog I = SlowCallsLog._();

  /// Серия кончилась, если столько не было новых.
  static const quiet = Duration(seconds: 10);

  /// Долгая серия пишется частями, иначе о зависании узнали бы только потом.
  static const longest = Duration(minutes: 1);

  int _count = 0;
  final _span = Stopwatch();
  /// Сколько длится серия: ожидание первого вызова и всё до последнего.
  Duration _took = Duration.zero;
  Duration _head = Duration.zero;
  Timer? _timer;

  void add(String method, Duration waited) {
    AppLog.I.debug(
        'BoxVpnClient: $method timed out after ${waited.inSeconds}s');
    if (_count++ == 0) {
      _head = waited;
      _span
        ..reset()
        ..start();
    }
    _took = _head + _span.elapsed;
    _timer?.cancel();
    if (_span.elapsed >= longest) {
      _flush();
    } else {
      _timer = Timer(quiet, _flush);
    }
  }

  /// Счётчик общий на процесс: в связке тестов его оставляет чужой тест.
  @visibleForTesting
  void resetForTest() {
    _timer?.cancel();
    _timer = null;
    _count = 0;
  }

  void _flush() {
    _timer?.cancel();
    _timer = null;
    AppLog.I.info('The VPN service was slow to answer: '
        '$_count ${_count == 1 ? 'request' : 'requests'} in ${_took.inSeconds} s');
    _count = 0;
    _span.stop();
  }
}
