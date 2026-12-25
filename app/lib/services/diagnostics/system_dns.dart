import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../vpn/box_vpn_client.dart';
import 'dns_lookup.dart';
import 'dns_message.dart';

/// Задача 822 — DNS сети телефона мимо VPN (`SystemDnsProbe.kt`).

class SystemDnsError implements Exception {
  const SystemDnsError(this.message);
  final String message;
}

/// Ответ натива: `answer` — пакет DNS; `addresses` — Android 9 и старше, где
/// есть только адреса, без TTL; `error` — причина словами.
typedef SystemDnsQuery = Future<Map<String, Object?>> Function(
    String name, int type, Uint8List query);

/// Подмена вызова в тестах.
SystemDnsQuery systemDnsQuery = BoxVpnClient.I.systemDnsQuery;

Future<DnsSourceAnswer> askSystemDns(String name, List<String> types) async {
  String? server;
  final a = await collectDnsAnswer(DnsSource.system, types, (type) async {
    final r = await systemDnsQuery(
        name, kDnsTypes[type]!, encodeDnsQuery(name, type));
    if (r['server'] case final String s when s.isNotEmpty) server = s;
    if (r['answer'] case final Uint8List bytes) return decodeDnsReply(bytes);
    if (r['addresses'] case final List list) {
      final v6 = type == 'AAAA';
      return DnsReply(records: [
        for (final ip in list)
          if (InternetAddress('$ip').type ==
              (v6 ? InternetAddressType.IPv6 : InternetAddressType.IPv4))
            DnsRecord(type, name, '$ip', null),
      ]);
    }
    if (r['timeout'] == true) throw TimeoutException('system DNS');
    throw SystemDnsError('${r['error'] ?? 'no answer'}');
  });
  return DnsSourceAnswer(
    DnsSource.system,
    server: server,
    outcome: a.outcome,
    elapsedMs: a.elapsedMs,
    records: a.records,
    empty: a.empty,
    failed: a.failed,
    error: a.error,
  );
}
