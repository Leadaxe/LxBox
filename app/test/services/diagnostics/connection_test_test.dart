import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/connection_test.dart';

ConnectionTestEvent _stage(int id, int parent, String kind, int result,
        {String subject = '', String error = '', int dur = 0}) =>
    ConnectionTestEvent.fromMap({
      'event': 'stage',
      'id': id,
      'parent': parent,
      'kind': kind,
      'subject': subject,
      'start_ms': id,
      'duration_ms': dur,
      'result': result,
      'error': error,
      'attrs': [
        {'key': 'rule', 'value': 'route[1]'},
      ],
    });

void main() {
  group('причина при неудачном запросе DNS одного типа', () {
    ConnectionTestEvent s(int id, String kind, int result,
            {int parent = 0, String? answer}) =>
        ConnectionTestEvent.fromMap({
          'event': 'stage', 'id': id, 'parent': parent, 'kind': kind,
          'start_ms': id, 'result': result,
          'attrs': [
            if (answer != null) {'key': 'answer', 'value': answer},
          ],
        });
    ConnectionTestTrace run(List<ConnectionTestEvent> stages, int cause) {
      final t = ConnectionTestTrace();
      stages.forEach(t.apply);
      return t
        ..apply(ConnectionTestEvent.fromMap(
            {'event': 'result', 'root_cause': cause, 'elapsed_ms': 7}));
    }

    final dns = [
      s(1, 'app_dns', 1, answer: 'x.com. A 60 192.0.2.1'),
      s(2, 'app_dns', 2),
      s(3, 'dns', 2, parent: 2),
    ];

    test('адрес есть — причина в соединении, самая глубокая стадия', () {
      final t = run([
        ...dns,
        s(4, 'dial', 2),
        s(5, 'lookup', 1, parent: 4),
        s(6, 'tcp_connect', 2, parent: 4),
        s(7, 'target_tls', 2),
      ], 3);
      expect([t.result!.rootCause, t.rootStage!.kind, t.result!.elapsedMs],
          [6, 'tcp_connect', 7]);
    });

    test('вне DNS ничего не упало — причины нет', () {
      expect(run([...dns, s(4, 'dial', 1)], 2).result!.rootCause, 0);
    });

    test('адреса нет или причина не в DNS — как сказало ядро', () {
      expect(run([s(1, 'app_dns', 2), s(2, 'app_dns', 1), s(3, 'dial', 2)], 1)
          .result!.rootCause, 1);
      expect(run([...dns, s(4, 'dial', 2)], 4).result!.rootCause, 4);
    });
  });

  test('ответ сайта: 403, 407, 429, 451 — отказ, 5xx — ошибка, прочее — открылся', () {
    const o = SiteReply.opens, no = SiteReply.refused, bad = SiteReply.broken;
    expect([
      for (final c in [200, 301, 401, 403, 404, 407, 429, 451, 502]) siteReplyOf(c),
    ], [o, o, o, no, o, no, no, no, bad]);
  });

  test('stages build a tree; completion replaces the running stage', () {
    final t = ConnectionTestTrace()
      ..apply(_stage(1, 0, 'route', 0))
      ..apply(_stage(2, 0, 'dial', 0, subject: 'vless-nl'))
      ..apply(_stage(3, 2, 'lookup', 1, subject: 'nl.example.net'))
      ..apply(_stage(4, 3, 'dns', 1))
      ..apply(_stage(5, 2, 'tcp_connect', 2, error: 'timeout'))
      ..apply(_stage(1, 0, 'route', 1, dur: 3));

    final rows = t.rows();
    expect(rows.map((r) => (r.stage.id, r.depth)).toList(),
        [(1, 0), (2, 0), (3, 1), (4, 2), (5, 1)]);
    expect(t.stage(1)!.result, StageResult.ok);
    expect(t.stage(1)!.durationMs, 3);
    expect(t.stage(5)!.result, StageResult.failed);
    expect(t.finished, isFalse);
  });

  test('result finishes the trace; later events are ignored', () {
    final t = ConnectionTestTrace()
      ..apply(_stage(1, 0, 'tcp_connect', 2, error: 'refused'))
      ..apply(ConnectionTestEvent.fromMap({
        'event': 'result',
        'root_cause': 1,
        'findings': [
          {
            'code': 'failed_after_no_ack',
            'level': 2,
            'stages': [1],
            'attrs': <Map>[],
          },
        ],
      }))
      ..apply(_stage(2, 0, 'http', 1));

    expect(t.finished, isTrue);
    expect(t.rows(), hasLength(1));
    expect(t.rootStage!.kind, 'tcp_connect');
    expect(t.result!.findings.single.level, FindingLevel.problem);
    final text = traceToText(t,
        link: 'https://a.example/', depth: ConnectionTestDepth.http);
    expect(text, contains('✗ tcp_connect'));
    expect(text, contains('error: refused'));
    expect(text, contains('failed at tcp_connect: refused'));
    expect(text, contains('finding problem: failed_after_no_ack'));
  });

  test('unknown parent goes to the top level; unknown result is tolerated',
      () {
    final t = ConnectionTestTrace()..apply(_stage(7, 99, 'wake', 42));
    expect(t.rows().single.depth, 0);
    expect(t.stage(7)!.result, StageResult.notEvaluated);
  });

  test('siblings are ordered by start time, not by arrival', () {
    ConnectionTestEvent at(int id, int start) => ConnectionTestEvent.fromMap(
        {'event': 'stage', 'id': id, 'kind': 'k$id', 'start_ms': start});
    final t = ConnectionTestTrace()
      ..apply(at(1, 90)) // target_tls открылась раньше по приходу
      ..apply(at(2, 10))
      ..apply(at(3, 10));
    expect(t.rows().map((r) => r.stage.id).toList(), [2, 3, 1]);
  });

  test('stream error ends the trace', () {
    final t = ConnectionTestTrace()
      ..apply(ConnectionTestEvent.fromMap({'event': 'error', 'message': 'x'}));
    expect(t.finished, isTrue);
    expect(t.transportError, 'x');
  });

  test('normalizeCheckUrl', () {
    expect(normalizeCheckUrl('example.com'), 'https://example.com/');
    expect(normalizeCheckUrl(' http://a.b/c?d=1 '), 'http://a.b/c?d=1');
    expect(normalizeCheckUrl('https://a.b'), 'https://a.b/');
    expect(normalizeCheckUrl('ftp://a.b/'), isNull);
    expect(normalizeCheckUrl(''), isNull);
    expect(normalizeCheckUrl('a b'), isNull);
  });
}
