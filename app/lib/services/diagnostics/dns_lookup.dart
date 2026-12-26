import 'dart:async';
import 'dart:io';

import '../../vpn/cc_channel.dart';
import 'connection_test.dart';
import 'dns_message.dart';
import 'dns_server_query.dart';
import 'net_target.dart';
import 'system_dns.dart';

/// Задача 822 — ответы DNS рядом: система, ядро, выбранный сервер.

const kDefaultDnsServer = 'https://1.1.1.1/dns-query';
const kDnsLookupTypes = [
  'A', 'AAAA', 'CNAME', 'MX', 'TXT', 'NS', 'SOA', 'HTTPS', 'CAA', //
];

/// Типы, которые спрашивает тест ядра (глубина DNS).
const kCoreDnsTypes = ['A', 'AAAA', 'HTTPS'];

enum DnsSource { system, core, server }

enum DnsOutcome {
  ok('ok'),
  failed('failed'),
  timeout('timeout'),
  busy('busy'),
  vpnOff('vpn_off'),
  unsupported('unsupported'),
  notAsked('not_asked');

  const DnsOutcome(this.wire);
  final String wire;
}

class DnsSourceAnswer {
  const DnsSourceAnswer(
    this.source, {
    this.server,
    this.outcome = DnsOutcome.ok,
    this.elapsedMs,
    this.intercepted = false,
    this.records = const [],
    this.empty = const [],
    this.failed = const [],
    this.fakeIp = false,
    this.error = '',
  });
  final DnsSource source;
  final String? server;
  final DnsOutcome outcome;
  final int? elapsedMs;
  final bool intercepted;
  final List<DnsRecord> records;
  final List<String> empty;
  final List<({String type, String error})> failed;

  /// Адреса придумало ядро: сравнивать их с настоящими нельзя.
  final bool fakeIp;
  final String error;

  Set<String> get addresses => {
        for (final r in records)
          if (r.type == 'A' || r.type == 'AAAA') r.value,
      };
}

typedef DnsSign = ({String code, DnsSource source, String address});

enum DnsVerdict { same, different, suspicious, incomplete }

/// Спросить один тип; ошибка — исключением.
typedef DnsAsk = Future<DnsReply> Function(String type);

String dnsErrorText(Object e) => switch (e) {
      TimeoutException() => 'timeout',
      SocketException() => e.osError?.message ?? e.message,
      HandshakeException() => 'TLS error',
      FormatException() => e.message,
      SystemDnsError() => e.message,
      _ => '$e',
    };

/// Все [types] у одного источника разом.
Future<DnsSourceAnswer> collectDnsAnswer(
  DnsSource source,
  List<String> types,
  DnsAsk ask, {
  String? server,
  bool intercepted = false,
}) async {
  final clock = Stopwatch()..start();
  final records = <DnsRecord>[];
  final seen = <String>{};
  final empty = <String>[];
  final failed = <({String type, String error})>[];
  var timeouts = 0;
  final got = await Future.wait([
    for (final t in types)
      () async {
        try {
          return (await ask(t), null);
        } catch (e) {
          return (null, e);
        }
      }(),
  ]);
  for (final (i, (reply, error)) in got.indexed) {
    final type = types[i];
    if (reply == null) {
      if (error is TimeoutException) timeouts++;
      failed.add((type: type, error: dnsErrorText(error!)));
      continue;
    }
    if (reply.rcode != 0) {
      failed.add((type: type, error: reply.rcodeName));
      continue;
    }
    // Цепочка CNAME приходит с каждым типом — одна запись один раз.
    for (final r in reply.records) {
      if (seen.add('${r.type} ${r.name} ${r.value}')) records.add(r);
    }
    if (!reply.records.any((r) => r.type == type)) empty.add(type);
  }
  final none = failed.length == types.length;
  return DnsSourceAnswer(
    source,
    server: server,
    outcome: !none
        ? DnsOutcome.ok
        : timeouts == types.length
            ? DnsOutcome.timeout
            : DnsOutcome.failed,
    elapsedMs: clock.elapsedMilliseconds,
    intercepted: intercepted,
    records: records,
    empty: empty,
    failed: failed,
    error: none ? failed.first.error : '',
  );
}

/// Ответ ядра из стадий теста (глубина DNS).
DnsSourceAnswer dnsAnswerOfTrace(
    ConnectionTestTrace trace, String name, List<String> types) {
  final wanted = types.where(kCoreDnsTypes.contains).toList();
  final stages = [
    for (final s in trace.stages)
      if (s.kind == 'app_dns') s,
  ];
  final error = trace.transportError.isNotEmpty
      ? trace.transportError
      : trace.result?.error ?? '';
  if (stages.isEmpty) {
    return DnsSourceAnswer(DnsSource.core,
        outcome: switch (error) {
          'timeout' => DnsOutcome.timeout,
          'busy' => DnsOutcome.busy,
          _ => DnsOutcome.failed,
        },
        error: error.isEmpty ? 'no answer' : error);
  }
  final records = <DnsRecord>[];
  final seen = <String>{};
  final empty = <String>[];
  final failed = <({String type, String error})>[];
  String? server;
  var fake = false;
  for (final s in stages) {
    final type = s.attr('type');
    for (final d in trace.stages) {
      if (d.kind != 'dns' || d.parent != s.id) continue;
      server ??= d.subject;
      fake |= d.attr('type') == 'fakeip';
    }
    if (!wanted.contains(type)) continue;
    if (s.result == StageResult.failed) {
      failed.add((type: type, error: s.error));
      continue;
    }
    final own = [
      for (final a in s.attrsOf('answer')) ?parseCoreAnswer(a, name),
    ];
    for (final r in own) {
      if (seen.add('${r.type} ${r.name} ${r.value}')) records.add(r);
    }
    if (!own.any((r) => r.type == type)) empty.add(type);
  }
  final none = wanted.isNotEmpty && failed.length == wanted.length;
  return DnsSourceAnswer(
    DnsSource.core,
    server: server,
    outcome: none ? DnsOutcome.failed : DnsOutcome.ok,
    elapsedMs: trace.result?.elapsedMs,
    records: records,
    empty: empty,
    failed: failed,
    fakeIp: fake,
    error: none ? failed.first.error : '',
  );
}

/// Чужой ли сертификат на порту 443 адреса [ip] для имени [name]. `null` — не
/// узнать: порт закрыт, TLS оборван или срок сертификата мимо часов телефона.
typedef CertificateProbe = Future<bool?> Function(String name, String ip);

Future<bool?> wrongCertificateAt(String name, String ip) async {
  const timeout = Duration(seconds: 4);
  var wrong = false;
  Socket? raw;
  try {
    raw = await Socket.connect(ip, 443, timeout: timeout);
    final tls = await SecureSocket.secure(raw, host: name,
        onBadCertificate: (cert) {
      final now = DateTime.now();
      wrong = now.isAfter(cert.startValidity) && now.isBefore(cert.endValidity);
      return false;
    }).timeout(timeout);
    tls.destroy();
    return false;
  } catch (_) {
    return wrong ? true : null;
  } finally {
    raw?.destroy();
  }
}

/// Сравнение A и AAAA. Разные ответы — не подмена: у больших сайтов адреса
/// меняются. «Похоже на подмену» — только по признаку.
Future<({DnsVerdict verdict, List<DnsSign> signs})> judgeDnsAnswers(
  String name,
  List<DnsSourceAnswer> answers, {
  CertificateProbe probe = wrongCertificateAt,
}) async {
  final signs = <DnsSign>[
    for (final a in answers)
      if (a.fakeIp)
        for (final ip in a.addresses)
          (code: 'fakeip', source: a.source, address: ip),
  ];
  final real = [
    for (final a in answers)
      if (!a.fakeIp && a.addresses.isNotEmpty) a,
  ];
  // Адрес, который назвал и выбранный сервер, — настоящий, каким бы он ни был.
  final trusted = {
    for (final a in real)
      if (a.source == DnsSource.server && !a.intercepted) ...a.addresses,
  };
  // Публичный сервер такого имени не знает: частный адрес у домашнего
  // устройства — норма.
  final homeName = trusted.isEmpty &&
      answers.any((a) =>
          a.source == DnsSource.server &&
          !a.intercepted &&
          (a.outcome == DnsOutcome.ok ||
              a.failed.any((f) => f.error == 'NXDOMAIN')));
  final probes = <(DnsSource, String)>[];
  for (final a in real) {
    if (a.source == DnsSource.server && !a.intercepted) {
      for (final ip in a.addresses) {
        if (isStubIp(InternetAddress(ip))) {
          signs.add((code: 'stub_address', source: a.source, address: ip));
        }
      }
      continue;
    }
    final odd = a.addresses.difference(trusted);
    for (final ip in odd) {
      final parsed = InternetAddress(ip);
      if (isStubIp(parsed)) {
        signs.add((code: 'stub_address', source: a.source, address: ip));
      } else if (isPrivateIp(parsed) && !homeName) {
        signs.add((code: 'private_address', source: a.source, address: ip));
      }
    }
    if (trusted.isNotEmpty && odd.length == a.addresses.length) {
      probes.add((a.source, odd.first));
    }
  }
  if (!signs.any((s) => s.code != 'fakeip')) {
    final got = await Future.wait([
      for (final (_, ip) in probes) probe(name, ip),
    ]);
    for (final (i, (source, ip)) in probes.indexed) {
      if (got[i] == true) {
        signs.add((code: 'wrong_certificate', source: source, address: ip));
      }
    }
  }
  final sets = [for (final a in real) a.addresses];
  final DnsVerdict verdict;
  if (signs.any((s) => s.code != 'fakeip')) {
    verdict = DnsVerdict.suspicious;
  } else if (sets.length < 2) {
    verdict = DnsVerdict.incomplete;
  } else {
    verdict = sets.every((s) =>
            s.length == sets.first.length && s.containsAll(sets.first))
        ? DnsVerdict.same
        : DnsVerdict.different;
  }
  return (verdict: verdict, signs: signs);
}

class DnsLookupResult {
  const DnsLookupResult(this.name, this.answers, this.verdict, this.signs);
  final String name;
  final List<DnsSourceAnswer> answers;
  final DnsVerdict verdict;
  final List<DnsSign> signs;
}

/// Полный запрос. [target] — домен или IP (тогда обратная запись). [askSystem]
/// `false` — сеть телефона не спрашивается; [checkCertificates] `false` — к
/// адресам, которые расходятся, приложение не подключается.
Future<DnsLookupResult> lookupDns(
  NetTarget target, {
  List<String>? types,
  DnsServerAddress? server,
  required bool vpnUp,
  CcChannel? core,
  bool askSystem = true,
  bool checkCertificates = true,
  CertificateProbe probe = wrongCertificateAt,
}) async {
  final name = target.isIp ? reverseDnsName(target.ip!) : target.value;
  final want = types ?? (target.isIp ? const ['PTR'] : kDnsLookupTypes);
  final srv = server ?? DnsServerAddress.parse(kDefaultDnsServer)!;
  final answers = await Future.wait([
    askSystem
        ? askSystemDns(name, want)
        : Future.value(const DnsSourceAnswer(DnsSource.system,
            outcome: DnsOutcome.notAsked)),
    _askCore(name, want, vpnUp: vpnUp, core: core),
    collectDnsAnswer(
        DnsSource.server, want, (t) => askDnsServer(srv, name, t),
        server: srv.text, intercepted: vpnUp && srv.plain),
  ]);
  final j = await judgeDnsAnswers(name, answers,
      probe: checkCertificates ? probe : (_, _) async => null);
  return DnsLookupResult(target.value, answers, j.verdict, j.signs);
}

Future<DnsSourceAnswer> _askCore(String name, List<String> types,
    {required bool vpnUp, CcChannel? core}) async {
  if (!vpnUp) {
    return const DnsSourceAnswer(DnsSource.core, outcome: DnsOutcome.vpnOff);
  }
  if (!types.any(kCoreDnsTypes.contains)) {
    return const DnsSourceAnswer(DnsSource.core,
        outcome: DnsOutcome.unsupported,
        error: 'the core answers only for A, AAAA and HTTPS');
  }
  final cc = core ?? CcChannel.instance;
  if (cc.connectionTestBusy) {
    return const DnsSourceAnswer(DnsSource.core, outcome: DnsOutcome.busy);
  }
  final trace = await cc.connectionTestByRules(
      link: 'https://$name/',
      depth: ConnectionTestDepth.dns,
      timeout: const Duration(seconds: 15));
  return dnsAnswerOfTrace(trace, name, types);
}

/// Адреса домена для сверки с наборами: от системного DNS, а если он отдал одни
/// адреса FakeIP — от сервера по умолчанию.
Future<List<InternetAddress>> resolveRealAddresses(
    String domain, List<String> fakeRanges) async {
  final all = await InternetAddress.lookup(domain)
      .timeout(const Duration(seconds: 5));
  final real = [
    for (final a in all)
      if (!fakeRanges.any((r) => ipInCidr(a, r))) a,
  ];
  if (real.isNotEmpty || fakeRanges.isEmpty) return real;
  return resolveByDefaultServer(domain);
}

/// Адреса домена от сервера по умолчанию (DoH): имя видит только он.
Future<List<InternetAddress>> resolveByDefaultServer(String domain) async {
  final srv = DnsServerAddress.parse(kDefaultDnsServer)!;
  final a = await collectDnsAnswer(DnsSource.server, const ['A', 'AAAA'],
      (t) => askDnsServer(srv, domain, t));
  if (a.addresses.isEmpty) {
    throw SocketException(a.error.isEmpty ? 'no addresses' : a.error);
  }
  return [for (final ip in a.addresses) InternetAddress(ip)];
}
