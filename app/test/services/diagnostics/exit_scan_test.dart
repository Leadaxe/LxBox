// Задача 822 — обход серверов: предел, отмена, срок, частичный итог; маршрут
// из стадий ядра.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/config_node.dart';
import 'package:lxbox/services/diagnostics/connection_test.dart';
import 'package:lxbox/services/diagnostics/exit_scan.dart';
import 'package:lxbox/services/diagnostics/route_check.dart';
import 'package:lxbox/services/diagnostics/tool_runs.dart';

void main() {
  Future<ExitCheckResult> direct() async =>
      const ExitCheckResult('', httpStatus: 200, elapsedMs: 5);

  test('предел, не больше трёх разом, открывшиеся сверху', () async {
    var now = 0, most = 0;
    final r = await ExitScan(
      exits: [for (var i = 0; i < 9; i++) 's$i'],
      limit: 6,
      checkDirect: direct,
      check: (e) async {
        now++;
        most = now > most ? now : most;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        now--;
        final n = int.parse(e.substring(1));
        return n.isEven
            ? ExitCheckResult(e, httpStatus: 200, elapsedMs: 100 - n)
            : ExitCheckResult(e, outcome: 'failed', failedStage: 'tls', elapsedMs: 1);
      },
    ).run();
    expect(most, lessThanOrEqualTo(kExitScanParallel));
    expect([for (final x in r.results) x.exit].take(3), ['s4', 's2', 's0']);
    expect([r.complete, r.total, r.opened, r.notChecked],
        [true, 9, 3, ['s6', 's7', 's8']]);
    expect(r.direct!.httpStatus, 200);
  });

  test('отмена сразу отдаёт успевшее и больше ничего не начинает', () async {
    final started = <String>[];
    final hang = Completer<void>();
    late final ExitScan scan;
    scan = ExitScan(
      exits: ['a', 'b', 'c', 'd', 'e'],
      checkDirect: direct,
      check: (e) async {
        started.add(e);
        if (e != 'a') await hang.future;
        return ExitCheckResult(e, httpStatus: 204, elapsedMs: 1);
      },
      onProgress: (p) {
        if (p.results.isNotEmpty) scan.stop();
      },
    );
    final r = await scan.run();
    expect([for (final x in r.results) x.exit], ['a']);
    expect(r.complete, isFalse);
    final before = [...started];
    hang.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(started, before);
  });

  test('срок вышел — частичный итог', () async {
    final r = await ExitScan(
      exits: ['a', 'b'],
      wait: const Duration(milliseconds: 50),
      checkDirect: direct,
      check: (e) => e == 'a'
          ? Future.value(ExitCheckResult(e, httpStatus: 200, elapsedMs: 3))
          : Completer<ExitCheckResult>().future,
    ).run();
    expect([r.complete, r.results.length, r.notChecked], [false, 1, ['b']]);
  });

  test('ядро занято — повтор, а не отказ', () async {
    var n = 0;
    final r = await ExitScan(
      exits: ['a'],
      busyPause: Duration.zero,
      checkDirect: direct,
      check: (e) async => ++n < 3
          ? ExitCheckResult(e, outcome: 'busy', error: 'busy')
          : ExitCheckResult(e, httpStatus: 200),
    ).run();
    expect([n, r.opened], [3, 1]);
  });

  test('порядок: выбранный, по задержке, не измеренные, не ответившие', () {
    final d = {'slow': 900, 'fast': 50, 'dead': -1, 'now': 400};
    expect(
        orderExits(['dead', 'new1', 'slow', 'now', 'fast', 'new2'],
            selected: 'now', delayOf: (t) => d[t]),
        ['now', 'fast', 'slow', 'new1', 'new2', 'dead']);
  });

  TestStage stage(int id, String kind,
          {int parent = 0, String subject = '', StageResult r = StageResult.ok,
          String error = '', Map<String, String> a = const {}}) =>
      TestStage(id: id, parent: parent, kind: kind, subject: subject, result: r,
          error: error,
          attrs: [for (final e in a.entries) (key: e.key, value: e.value)]);
  ConnectionTestTrace trace(List<TestStage> s, [TestResult r = const TestResult()]) {
    final t = ConnectionTestTrace();
    s.forEach(t.applyStage);
    return t..result = r;
  }

  test('шаг отказа: сбой соединения к DNS — это DNS', () {
    const bad = StageResult.failed;
    String of(List<TestStage> s, int root) =>
        ExitCheckResult.ofTrace('x', trace(s, TestResult(rootCause: root)))
            .failedStage;
    expect(of([stage(1, 'lookup'), stage(2, 'dns', parent: 1), stage(3, 'tls', parent: 2, r: bad)], 3), 'dns');
    expect(of([stage(1, 'dial'), stage(2, 'tls', parent: 1, r: bad)], 2), 'tunnel');
    expect(of([stage(1, 'target_tls', r: bad)], 1), 'tls');
    expect(of([stage(1, 'first_byte', r: bad)], 1), 'http');
  });

  test('ответ 403 — сайт достигнут', () {
    final r = ExitCheckResult.ofTrace(
        'x', trace([], const TestResult(httpStatus: 403, elapsedMs: 7)));
    expect([r.outcome, r.httpStatus, r.elapsedMs], ['ok', 403, 7]);
  });

  final config = ParsedConfig.parse('{"outbounds":['
      '{"type":"selector","tag":"main","outbounds":["auto"]},'
      '{"type":"urltest","tag":"auto","outbounds":["de"]},'
      '{"type":"vless","tag":"de","detour":"fi"},'
      '{"type":"trojan","tag":"fi"}]}');

  test('маршрут: правило, группы, сервер и его цепочка', () {
    final r = routeCheckOfTrace(
        trace([
          stage(1, 'app_dns', a: {'type': 'A', 'answer': 'A 60 192.0.2.1', 'dns_rule': 'final'}),
          stage(2, 'dns', parent: 1, subject: 'cf'),
          stage(3, 'route', a: {
            'rule': 'route[3] rule_set=yt',
            'action': 'route(main)',
            'outbound': 'main',
            'outbound_type': 'selector',
          }),
          stage(4, 'group', subject: 'main', a: {'selected': 'auto'}),
          stage(5, 'group', subject: 'auto', a: {'selected': 'de'}),
        ]),
        host: 'x.com',
        config: config);
    expect([r.dnsServer, r.dnsRule, r.addresses], ['cf', 'final', ['192.0.2.1']]);
    expect([r.ruleIndex, r.ruleText, r.action, r.isFinal],
        [3, 'rule_set=yt', 'route', false]);
    expect([r.direction, r.exit, r.direct, r.blocked, r.error],
        ['main', 'de', false, false, '']);
    expect([for (final h in r.path) '${h.tag}:${h.type}'],
        ['main:selector', 'auto:urltest', 'de:vless', 'fi:trojan']);
  });

  test('маршрут: final напрямую и отказ правила', () {
    final d = routeCheckOfTrace(
        trace([stage(1, 'route', a: {'rule': 'final', 'action': 'route', 'outbound': 'direct-out', 'outbound_type': 'direct'})]),
        host: 'x.com', config: config);
    expect([d.isFinal, d.ruleIndex, d.direct, d.exit], [true, null, true, '']);
    final b = routeCheckOfTrace(
        trace([stage(1, 'route', r: StageResult.failed, error: 'rejected', a: {'rule': 'route[0] x', 'action': 'reject'})]),
        host: 'x.com', config: config);
    expect([b.blocked, b.action, b.path, b.error], [true, 'reject', isEmpty, '']);
  });

  test('MatchRoute: правило, цепочка, что решить не удалось; -1 — final', () {
    final r = routeCheckOfMatch({
      'rule_index': 0, 'rule': 'rule_set=yt', 'action': 'route',
      'outbound': 'main', 'chain': ['main', 'auto', 'de'],
      'addresses': ['192.0.2.1'], 'dns_server': 'cf', 'dns_rule': 'final',
      'not_evaluated': [
        {'rule_index': 0, 'rule': 'ip_cidr=10.0.0.0/8', 'reason': 'no address'},
      ],
    }, config: config);
    expect([r.ruleIndex, r.isFinal, r.direction, r.exit], [0, false, 'main', 'de']);
    expect([for (final h in r.path) h.tag], ['main', 'auto', 'de', 'fi']);
    expect(r.findings, ['rule_not_evaluated: ip_cidr=10.0.0.0/8: no address']);
    final f = routeCheckOfMatch({
      'rule_index': -1, 'rule': 'final', 'action': 'route',
      'outbound': 'direct-out', 'chain': ['direct-out'],
    }, config: config);
    expect([f.ruleIndex, f.isFinal, f.direct, f.error], [null, true, true, '']);
    final bad = routeCheckOfMatch(
        {'rule_index': -1, 'rule': '', 'error': 'invalid target'}, config: config);
    expect(bad.error, 'invalid target');
  });

  test('напрямую без ядра: код ответа и шаг отказа', () async {
    final was = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = was);
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen((r) => (r.response..statusCode = 451).close());
    final url = 'http://127.0.0.1:${s.port}/';
    expect((await checkDirectWithoutCore(url)).httpStatus, 451);
    await s.close(force: true);
    final off = await checkDirectWithoutCore(url);
    expect([off.outcome, off.failedStage], ['failed', 'connect']);
  });
}
