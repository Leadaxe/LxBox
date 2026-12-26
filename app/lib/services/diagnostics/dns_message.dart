import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Задача 822 — запрос и ответ DNS в байтах (RFC 1035).

const kDnsTypes = {
  'A': 1,
  'NS': 2,
  'CNAME': 5,
  'SOA': 6,
  'PTR': 12,
  'MX': 15,
  'TXT': 16,
  'AAAA': 28,
  'HTTPS': 65,
  'CAA': 257,
};
final _typeNames = {for (final e in kDnsTypes.entries) e.value: e.key};

const _rcodes = {
  1: 'FORMERR',
  2: 'SERVFAIL',
  3: 'NXDOMAIN',
  4: 'NOTIMP',
  5: 'REFUSED',
};

/// Запись ответа. [ttl] — `null`, если источник его не говорит.
class DnsRecord {
  const DnsRecord(this.type, this.name, this.value, this.ttl);
  final String type;
  final String name;
  final String value;
  final int? ttl;
}

class DnsReply {
  const DnsReply({this.rcode = 0, this.records = const [], this.truncated = false});
  final int rcode;
  final List<DnsRecord> records;

  /// Ответ не влез в UDP: спросить по TCP.
  final bool truncated;

  String get rcodeName => rcode == 0 ? '' : _rcodes[rcode] ?? 'RCODE$rcode';
}

/// Запрос одной записи. [id] у DoH — 0, чтобы ответ можно было кэшировать.
Uint8List encodeDnsQuery(String name, String type, {int? id}) {
  final b = BytesBuilder();
  void u16(int v) => b
    ..addByte(v >> 8 & 255)
    ..addByte(v & 255);
  u16(id ?? Random.secure().nextInt(0x10000));
  u16(0x0100); // рекурсия нужна
  for (final v in const [1, 0, 0, 1]) {
    u16(v);
  }
  for (final label in name.split('.')) {
    final bytes = ascii.encode(label);
    if (bytes.isEmpty || bytes.length > 63) {
      throw const FormatException('not a domain name');
    }
    b
      ..addByte(bytes.length)
      ..add(bytes);
  }
  b.addByte(0);
  u16(kDnsTypes[type]!);
  u16(1);
  // EDNS: ответ по UDP до 1232 байт.
  b.addByte(0);
  u16(41);
  u16(1232);
  for (var i = 0; i < 6; i++) {
    b.addByte(0);
  }
  return b.takeBytes();
}

/// Разбор ответа; кривой пакет — [FormatException].
DnsReply decodeDnsReply(Uint8List data) {
  try {
    final r = _Reader(data)..at = 2;
    final flags = r.u16();
    if (flags & 0x8000 == 0) throw const FormatException('not a DNS answer');
    final questions = r.u16();
    final answers = r.u16();
    r.at = 12;
    for (var i = 0; i < questions; i++) {
      r.name();
      r.at += 4;
    }
    final out = <DnsRecord>[];
    for (var i = 0; i < answers; i++) {
      final name = r.name();
      final type = r.u16();
      r.at += 2;
      final ttl = r.u16() << 16 | r.u16();
      final length = r.u16();
      final end = r.at + length;
      if (end > data.length) throw const FormatException('cut DNS answer');
      final known = _typeNames[type];
      if (known != null) {
        out.add(DnsRecord(known, name, r.value(known, end), ttl));
      }
      r.at = end;
    }
    return DnsReply(
        rcode: flags & 15, records: out, truncated: flags & 0x0200 != 0);
  } on RangeError {
    throw const FormatException('cut DNS answer');
  }
}

class _Reader {
  _Reader(this.data);
  final Uint8List data;
  int at = 0;

  int u8() => data[at++];
  int u16() => u8() << 8 | u8();
  int u32() => u16() << 16 | u16();
  Uint8List bytes(int n) => Uint8List.sublistView(data, at, at += n);
  String text(int n) => utf8.decode(bytes(n), allowMalformed: true);

  String name() {
    final labels = <String>[];
    int? back;
    // Сжатые имена могут ссылаться друг на друга по кругу.
    for (var jumps = 0; jumps < 64;) {
      final n = u8();
      if (n == 0) {
        if (back != null) at = back;
        return labels.isEmpty ? '.' : labels.join('.');
      }
      if (n & 0xc0 == 0xc0) {
        final to = (n & 0x3f) << 8 | u8();
        back ??= at;
        at = to;
        jumps++;
      } else {
        labels.add(text(n));
        if (labels.length > 128) break;
      }
    }
    throw const FormatException('a loop in a DNS name');
  }

  String value(String type, int end) {
    switch (type) {
      case 'A' || 'AAAA':
        return InternetAddress.fromRawAddress(bytes(end - at)).address;
      case 'CNAME' || 'NS' || 'PTR':
        return name();
      case 'MX':
        return '${u16()} ${name()}';
      case 'TXT':
        final parts = StringBuffer();
        while (at < end) {
          parts.write(text(u8()));
        }
        return '$parts';
      case 'SOA':
        return [name(), name(), for (var i = 0; i < 5; i++) u32()].join(' ');
      case 'CAA':
        final flags = u8();
        final tag = text(u8());
        return '$flags $tag "${text(end - at)}"';
      default:
        return _https(end);
    }
  }

  static const _params = {
    0: 'mandatory',
    1: 'alpn',
    2: 'no-default-alpn',
    3: 'port',
    4: 'ipv4hint',
    5: 'ech',
    6: 'ipv6hint',
  };

  String _https(int end) {
    final out = ['${u16()}', name()];
    while (at < end) {
      final key = u16();
      final stop = u16() + at;
      final v = <String>[];
      switch (key) {
        case 1:
          while (at < stop) {
            v.add(text(u8()));
          }
        case 3:
          v.add('${u16()}');
        case 4 || 6:
          while (at < stop) {
            v.add(InternetAddress.fromRawAddress(bytes(key == 4 ? 4 : 16))
                .address);
          }
        case 0:
          while (at < stop) {
            final k = u16();
            v.add(_params[k] ?? 'key$k');
          }
        default:
          if (stop > at) v.add(base64.encode(bytes(stop - at)));
      }
      at = stop;
      final name = _params[key] ?? 'key$key';
      out.add(v.isEmpty ? name : '$name="${v.join(',')}"');
    }
    return out.join(' ');
  }
}

/// Запись из атрибута `answer` теста ядра: `[имя ]ТИП TTL значение`.
DnsRecord? parseCoreAnswer(String text, String question) {
  final m =
      RegExp(r'^(?:(\S+) )?([A-Z0-9]+) (\d+) (.*)$').firstMatch(text.trim());
  if (m == null) return null;
  final owner = m[1] ?? question;
  return DnsRecord(m[2]!, _bare(owner), _bareValue(m[2]!, m[4]!), int.parse(m[3]!));
}

String _bare(String name) => name.length > 1 && name.endsWith('.')
    ? name.substring(0, name.length - 1)
    : name;

String _bareValue(String type, String v) =>
    type == 'CNAME' || type == 'NS' || type == 'PTR' ? _bare(v) : v;

/// Имя для обратной записи IP.
String reverseDnsName(InternetAddress ip) => ip.type == InternetAddressType.IPv4
    ? '${ip.rawAddress.reversed.join('.')}.in-addr.arpa'
    : '${[
        for (final b in ip.rawAddress.reversed)
          '${(b & 15).toRadixString(16)}.${(b >> 4).toRadixString(16)}',
      ].join('.')}.ip6.arpa';
