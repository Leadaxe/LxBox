// Задача 822 — DNS: разбор пакетов, поддельный сервер, признаки подмены.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/connection_test.dart';
import 'package:lxbox/services/diagnostics/dns_lookup.dart';
import 'package:lxbox/services/diagnostics/dns_message.dart';
import 'package:lxbox/services/diagnostics/dns_server_query.dart';
import 'package:lxbox/services/diagnostics/net_target.dart';
import 'package:lxbox/services/diagnostics/system_dns.dart';

/// Ответ на [query] с записями (тип, данные); имя — ссылкой на вопрос.
Uint8List reply(Uint8List query, List<(int, List<int>)> records,
    {int rcode = 0, bool truncated = false}) {
  // Вопрос — до EDNS (11 байт в конце).
  final question = query.sublist(12, query.length - 11);
  final b = BytesBuilder()
    ..add([query[0], query[1], truncated ? 0x83 : 0x81, 0x80 | rcode])
    ..add([0, 1, 0, records.length, 0, 0, 0, 0])
    ..add(question);
  for (final (type, data) in records) {
    b
      ..add([0xc0, 12, type >> 8, type & 255, 0, 1, 0, 0, 1, 44])
      ..add([data.length >> 8, data.length & 255])
      ..add(data);
  }
  return b.takeBytes();
}

int typeOf(Uint8List q) => q[q.length - 15] << 8 | q[q.length - 14];

void main() {
  test('записи всех видов', () {
    final q = encodeDnsQuery('example.com', 'A', id: 7);
    List<int> name(String s) => [
          for (final l in s.split('.')) ...[l.length, ...l.codeUnits],
          0,
        ];
    final r = decodeDnsReply(reply(q, [
      (1, [192, 0, 2, 1]),
      (28, [0x20, 1, 0xd, 0xb8, for (var i = 0; i < 11; i++) 0, 1]),
      (5, [1, 0x61, 0xc0, 12]),
      (15, [0, 10, ...name('mail.x')]),
      (16, [2, 0x76, 0x3d, 1, 0x31]),
      (6, [...name('ns'), ...name('root'), for (var i = 1; i < 6; i++) ...[0, 0, 0, i]]),
      (257, [0, 5, ...'issue'.codeUnits, ...'le.org'.codeUnits]),
      (65, [0, 1, 0, 0, 1, 0, 3, 2, 0x68, 0x32, 0, 4, 0, 4, 1, 1, 1, 1]),
      (99, [1]),
    ]));
    expect([for (final x in r.records) '${x.type} ${x.value}'], [
      'A 192.0.2.1',
      'AAAA 2001:db8::1',
      'CNAME a.example.com',
      'MX 10 mail.x',
      'TXT v=1',
      'SOA ns root 1 2 3 4 5',
      'CAA 0 issue "le.org"',
      'HTTPS 1 . alpn="h2" ipv4hint="1.1.1.1"',
    ]);
    expect([r.records.first.name, r.records.first.ttl], ['example.com', 300]);
  });

  test('обрезанный пакет и имя по кругу — ошибка, не зависание', () {
    final q = encodeDnsQuery('a.b', 'A', id: 1);
    final full = reply(q, [(1, [1, 2, 3, 4])]);
    for (final p in [
      Uint8List.sublistView(full, 0, full.length - 2),
      Uint8List.sublistView(full, 0, 5),
      Uint8List.fromList([...full.sublist(0, 12), 0xc0, 12, 0, 1, 0, 1]),
      q,
    ]) {
      expect(() => decodeDnsReply(p), throwsFormatException);
    }
  });

  test('обратное имя', () {
    expect(reverseDnsName(InternetAddress('192.0.2.7')), '7.2.0.192.in-addr.arpa');
    expect(reverseDnsName(InternetAddress('2001:db8::1')),
        '1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.b.d.0.1.0.0.2.ip6.arpa');
  });

  test('запись сервера', () {
    DnsServerAddress? p(String s) => DnsServerAddress.parse(s);
    expect(p('https://dns.x')!.https, Uri.parse('https://dns.x/dns-query'));
    expect([p('tls://dns.x')!.port, p('tls://dns.x')!.plain], [853, false]);
    expect([p('9.9.9.9')!.port, p('9.9.9.9:5353')!.port, p('9.9.9.9')!.plain],
        [53, 5353, true]);
    expect([p('[2620:fe::fe]:54')!.port, p('2620:fe::fe')!.port], [54, 53]);
    expect([p('dns.x'), p('http://x'), p('1.1.1.1:99999')], [null, null, null]);
  });

  test('обычный сервер: UDP, длинный ответ — по TCP, NXDOMAIN, молчание',
      () async {
    final tcp = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final udp = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4, tcp.port);
    addTearDown(() {
      udp.close();
      tcp.close();
    });
    udp.listen((e) {
      final got = e == RawSocketEvent.read ? udp.receive() : null;
      if (got == null) return;
      final a = switch (typeOf(got.data)) {
        1 => reply(got.data, [(1, [192, 0, 2, 1])]),
        16 => reply(got.data, const [], truncated: true),
        15 => reply(got.data, const [], rcode: 3),
        28 => reply(got.data, const []),
        _ => null,
      };
      if (a != null) udp.send(a, got.address, got.port);
    });
    tcp.listen((s) => s.listen((data) {
          final a = reply(Uint8List.fromList(data.sublist(2)),
              [(16, [2, 0x6f, 0x6b])]);
          s.add([a.length >> 8, a.length & 255, ...a]);
        }));
    final srv = DnsServerAddress.parse('127.0.0.1:${tcp.port}')!;
    final a = await collectDnsAnswer(
        DnsSource.server,
        ['A', 'AAAA', 'TXT', 'MX', 'NS'],
        (t) => askDnsServer(srv, 'x.com', t,
            timeout: const Duration(milliseconds: 400)));
    expect([for (final r in a.records) '${r.type} ${r.value}'],
        ['A 192.0.2.1', 'TXT ok']);
    expect(a.empty, ['AAAA']);
    expect([for (final f in a.failed) '${f.type} ${f.error}'],
        ['MX NXDOMAIN', 'NS timeout']);
    expect(a.outcome, DnsOutcome.ok);
  });

  DnsSourceAnswer from(DnsSource s, List<String> ips,
          {bool fake = false, bool caught = false, List<String> nx = const []}) =>
      DnsSourceAnswer(s,
          fakeIp: fake,
          intercepted: caught,
          failed: [for (final t in nx) (type: t, error: 'NXDOMAIN')],
          records: [
            for (final ip in ips)
              DnsRecord(ip.contains(':') ? 'AAAA' : 'A', 'x.com', ip, 60),
          ]);

  Future<(DnsVerdict, List<String>)> judge(List<DnsSourceAnswer> a,
      {bool? cert}) async {
    final r = await judgeDnsAnswers('x.com', a, probe: (_, _) async => cert);
    return (r.verdict, [for (final s in r.signs) '${s.code} ${s.address}']);
  }

  const sys = DnsSource.system, core = DnsSource.core, srv = DnsSource.server;

  test('разные ответы — не подмена', () async {
    expect(await judge([from(sys, ['1.1.1.1']), from(srv, ['1.1.1.1'])]),
        (DnsVerdict.same, isEmpty));
    for (final cert in [false, null]) {
      expect(
          await judge([from(sys, ['5.5.5.5']), from(srv, ['1.1.1.1'])],
              cert: cert),
          (DnsVerdict.different, isEmpty));
    }
    expect(await judge([from(srv, ['1.1.1.1'])]),
        (DnsVerdict.incomplete, isEmpty));
  });

  test('ясные признаки', () async {
    expect(await judge([from(sys, ['10.10.34.35']), from(srv, ['1.1.1.1'])]),
        (DnsVerdict.suspicious, ['private_address 10.10.34.35']));
    expect(await judge([from(sys, ['127.0.0.1']), from(srv, const [])]),
        (DnsVerdict.suspicious, ['stub_address 127.0.0.1']));
    expect(
        await judge([from(sys, ['5.5.5.5']), from(srv, ['1.1.1.1'])],
            cert: true),
        (DnsVerdict.suspicious, ['wrong_certificate 5.5.5.5']));
  });

  test('частный адрес без подозрения: его знает и сервер или имя домашнее',
      () async {
    expect(await judge([from(sys, ['192.168.1.5']), from(srv, ['192.168.1.5'])]),
        (DnsVerdict.same, isEmpty));
    expect(await judge([from(sys, ['192.168.1.5']), from(srv, const [], nx: ['A'])]),
        (DnsVerdict.incomplete, isEmpty));
  });

  test('FakeIP ядра — не признак и в сравнение не идёт', () async {
    expect(
        await judge([
          from(sys, ['1.1.1.1']),
          from(core, ['198.18.0.4'], fake: true),
          from(srv, ['1.1.1.1']),
        ]),
        (DnsVerdict.same, ['fakeip 198.18.0.4']));
  });

  test('ответ ядра из стадий теста', () {
    TestStage stage(int id, String kind, List<TestAttr> attrs,
            {int parent = 0, String subject = '', StageResult r = StageResult.ok, String error = ''}) =>
        TestStage(id: id, parent: parent, kind: kind, subject: subject, result: r, error: error, attrs: attrs);
    final t = ConnectionTestTrace()
      ..applyStage(stage(1, 'app_dns', const [
        (key: 'type', value: 'A'),
        (key: 'answer', value: 'CNAME 300 b.x.com.'),
        (key: 'answer', value: 'b.x.com. A 60 192.0.2.1'),
      ]))
      ..applyStage(stage(2, 'dns', const [(key: 'type', value: 'https')], parent: 1, subject: 'cf'))
      ..applyStage(stage(3, 'app_dns', const [(key: 'type', value: 'AAAA')]))
      ..applyStage(stage(4, 'app_dns', const [(key: 'type', value: 'HTTPS')], r: StageResult.failed, error: 'refused'))
      ..result = const TestResult(elapsedMs: 9);
    final a = dnsAnswerOfTrace(t, 'x.com', kDnsLookupTypes);
    expect([a.server, a.outcome, a.fakeIp, a.elapsedMs], ['cf', DnsOutcome.ok, false, 9]);
    expect([for (final r in a.records) '${r.name} ${r.type} ${r.value} ${r.ttl}'],
        ['x.com CNAME b.x.com 300', 'b.x.com A 192.0.2.1 60']);
    expect([a.empty, a.failed.single.type], [['AAAA'], 'HTTPS']);
  });

  test('VPN выключен: ядро не спрашивается, остальные отвечают', () async {
    final was = systemDnsQuery;
    addTearDown(() => systemDnsQuery = was);
    systemDnsQuery = (name, type, query) async => {
          'server': '192.168.1.1',
          'answer': reply(query, [if (type == 1) (1, [192, 0, 2, 1])]),
        };
    final udp = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(udp.close);
    udp.listen((e) {
      final got = e == RawSocketEvent.read ? udp.receive() : null;
      if (got == null) return;
      udp.send(
          reply(got.data, [if (typeOf(got.data) == 1) (1, [192, 0, 2, 1])]),
          got.address, got.port);
    });
    final r = await lookupDns(NetTarget.parse('x.com')!,
        types: ['A', 'MX'],
        server: DnsServerAddress.parse('127.0.0.1:${udp.port}'),
        vpnUp: false);
    expect([for (final a in r.answers) a.outcome],
        [DnsOutcome.ok, DnsOutcome.vpnOff, DnsOutcome.ok]);
    expect([r.answers[0].server, r.answers[2].intercepted, r.verdict],
        ['192.168.1.1', false, DnsVerdict.same]);
  });

  test('Android 9: только адреса, TTL неизвестен', () async {
    final was = systemDnsQuery;
    addTearDown(() => systemDnsQuery = was);
    systemDnsQuery = (name, type, query) async => type == 15
        ? {'server': 's', 'error': 'Android 10 or newer is needed'}
        : {'server': 's', 'addresses': ['192.0.2.1', '2001:db8::1']};
    final a = await askSystemDns('x.com', ['A', 'AAAA', 'MX']);
    expect([for (final r in a.records) '${r.type} ${r.value} ${r.ttl}'],
        ['A 192.0.2.1 null', 'AAAA 2001:db8::1 null']);
    expect(a.failed.single.type, 'MX');
  });
}
