import 'dart:async';
import 'dart:io';

import 'connection_test.dart';

/// Задача 822 — через какой сервер открывается сайт: напрямую и по серверам.
/// Соединение идёт через тег сервера, выбор в группах не трогается.

const kExitScanLimit = 20;
const kExitScanMaxLimit = 100;

/// Ядро держит 4 теста разом (`connectionTestConcurrency`); одно место —
/// человеку на другой вкладке.
const kExitScanParallel = 3;

/// Срок одной проверки.
const kExitCheckTimeout = Duration(seconds: 10);

class ExitCheckResult {
  const ExitCheckResult(
    this.exit, {
    this.outcome = 'ok',
    this.failedStage = '',
    this.error = '',
    this.httpStatus,
    this.elapsedMs,
  });

  /// Тег сервера; пусто — напрямую.
  final String exit;

  /// `ok` — сайт ответил по HTTP, каким бы ни был код.
  final String outcome;
  final String failedStage;
  final String error;
  final int? httpStatus;
  final int? elapsedMs;

  /// Сайт ответил отказом или ошибкой: связь есть, а человеку он не открылся.
  bool get refused =>
      outcome == 'ok' && siteReplyOf(httpStatus) != SiteReply.opens;
  bool get opened => outcome == 'ok' && !refused;

  factory ExitCheckResult.ofTrace(String exit, ConnectionTestTrace t) {
    final r = t.result;
    final stream = t.transportError.isNotEmpty ? t.transportError : r?.error ?? '';
    if (stream.isNotEmpty) {
      return ExitCheckResult(exit,
          outcome: switch (stream) {
            'timeout' => 'timeout',
            'busy' => 'busy',
            _ => 'failed',
          },
          error: stream,
          elapsedMs: r?.elapsedMs);
    }
    if (r != null && r.httpStatus > 0) {
      return ExitCheckResult(exit,
          httpStatus: r.httpStatus, elapsedMs: r.elapsedMs);
    }
    final error = t.rootStage?.error ?? 'no HTTP answer';
    return ExitCheckResult(exit,
        outcome: error.contains('timeout') || error.contains('deadline')
            ? 'timeout'
            : 'failed',
        failedStage: failedStageOf(t),
        error: error,
        elapsedMs: r?.elapsedMs);
  }
}

/// Класс упавшей стадии — как у проверки адреса (`AssistantLogic.failedStage`):
/// `dns | route | tunnel | connect | tls | http`.
String failedStageOf(ConnectionTestTrace trace) {
  const dns = {'app_dns', 'lookup', 'dns', 'dns_member', 'dns_rules'};
  final root = trace.rootStage;
  if (root == null) return '';
  // Соединение к DNS-серверу упало — это DNS, а не выход.
  TestStage? cur = root;
  for (var i = 0; cur != null && i < 64; i++) {
    if (dns.contains(cur.kind)) return 'dns';
    cur = cur.parent == 0 || cur.parent == cur.id
        ? null
        : trace.stage(cur.parent);
  }
  return switch (root.kind) {
    'route' || 'group' => 'route',
    'detour' || 'chain' || 'node' || 'wake' || 'wg_handshake' || 'auth' ||
    'quic' || 'masque' || 'transport' || 'transport_response' || 'xhttp' ||
    'reality' || 'tls' || 'proxy_header' =>
      'tunnel',
    'target_tls' => 'tls',
    'first_byte' || 'http' => 'http',
    _ => 'connect',
  };
}

typedef ExitCheck = Future<ExitCheckResult> Function(String exit);

class ExitScanResult {
  const ExitScanResult({
    required this.direct,
    required this.results,
    required this.total,
    required this.notChecked,
    required this.complete,
  });
  final ExitCheckResult? direct;

  /// Открылось, отказал, не соединился; внутри — быстрые первыми.
  final List<ExitCheckResult> results;

  /// Серверов в группе, с теми, до кого не дошёл предел.
  final int total;
  final List<String> notChecked;

  /// Проверено всё, что просили; `false` — вышел срок или остановлено.
  final bool complete;

  int get opened => results.where((r) => r.opened).length;
  int get refused => results.where((r) => r.refused).length;
}

/// Один обход. [exits] — в порядке проверки. Остановка и срок отдают то, что
/// успело; уже начатые проверки ядро дочитывает само и результат теряется.
class ExitScan {
  ExitScan({
    required this.exits,
    required this.check,
    required this.checkDirect,
    this.limit = kExitScanLimit,
    this.wait,
    this.parallel = kExitScanParallel,
    this.busyPause = const Duration(milliseconds: 400),
    this.onProgress,
  });

  final List<String> exits;
  final ExitCheck check;

  /// `null` — напрямую не проверять.
  final Future<ExitCheckResult> Function()? checkDirect;
  final int limit;
  final Duration? wait;
  final int parallel;
  final Duration busyPause;

  /// После каждой проверки — частичный итог.
  final void Function(ExitScanResult partial)? onProgress;

  final _stopped = Completer<void>();

  void stop() {
    if (!_stopped.isCompleted) _stopped.complete();
  }

  Future<ExitScanResult> run() async {
    final askDirect = checkDirect;
    final queue = <String?>[if (askDirect != null) null, ...exits.take(limit)];
    final asked = queue.length;
    final done = <ExitCheckResult>[];
    ExitCheckResult? direct;
    var finished = 0;
    var next = 0;
    var closed = false;

    ExitScanResult partial() {
      final sorted = [...done]..sort((a, b) {
          int rank(ExitCheckResult r) => r.opened ? 0 : r.refused ? 1 : 2;
          if (rank(a) != rank(b)) return rank(a) - rank(b);
          return (a.elapsedMs ?? 1 << 30).compareTo(b.elapsedMs ?? 1 << 30);
        });
      final checked = {for (final r in done) r.exit};
      return ExitScanResult(
        direct: direct,
        results: sorted,
        total: exits.length,
        notChecked: [
          for (final e in exits)
            if (!checked.contains(e)) e,
        ],
        complete: finished == asked,
      );
    }

    Future<void> worker() async {
      while (!closed && next < queue.length) {
        final exit = queue[next++];
        ExitCheckResult r;
        while (true) {
          try {
            r = exit == null ? await askDirect!() : await check(exit);
          } catch (e) {
            r = ExitCheckResult(exit ?? '', outcome: 'failed', error: '$e');
          }
          // Место в ядре занял кто-то другой — подождать, а не считать отказом.
          if (r.outcome != 'busy' || closed) break;
          await Future<void>.delayed(busyPause);
          if (closed) return;
        }
        if (closed) return;
        if (exit == null) {
          direct = r;
        } else {
          done.add(r);
        }
        finished++;
        onProgress?.call(partial());
      }
    }

    final limitTime = wait;
    final timer = limitTime == null ? null : Timer(limitTime, stop);
    await Future.any([
      Future.wait([for (var i = 0; i < parallel; i++) worker()]),
      _stopped.future,
    ]);
    timer?.cancel();
    closed = true;
    return partial();
  }
}

/// Напрямую без ядра: VPN выключен.
Future<ExitCheckResult> checkDirectWithoutCore(String url) async {
  final clock = Stopwatch()..start();
  final client = HttpClient()..connectionTimeout = kExitCheckTimeout;
  try {
    final req = await client
        .getUrl(Uri.parse(url))
        .timeout(kExitCheckTimeout);
    req.followRedirects = false;
    final resp = await req.close().timeout(kExitCheckTimeout);
    return ExitCheckResult('',
        httpStatus: resp.statusCode, elapsedMs: clock.elapsedMilliseconds);
  } catch (e) {
    final (stage, text) = switch (e) {
      TimeoutException() => ('connect', 'timeout'),
      HandshakeException() => ('tls', e.osError?.message ?? e.message),
      SocketException() => (
          e.message.contains('host lookup') ? 'dns' : 'connect',
          e.osError?.message ?? e.message,
        ),
      _ => ('http', '$e'),
    };
    return ExitCheckResult('',
        outcome: text == 'timeout' ? 'timeout' : 'failed',
        failedStage: stage,
        error: text,
        elapsedMs: clock.elapsedMilliseconds);
  } finally {
    client.close(force: true);
  }
}
