import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'dns_message.dart';

/// Задача 822 — выбранный DNS-сервер: `https://…`, `tls://хост`, `IP` или
/// `IP:порт`.
class DnsServerAddress {
  const DnsServerAddress._(this.text, {this.https, this.host = '', this.port = 0, this.tls = false});

  final String text;
  final Uri? https;
  final String host;
  final int port;
  final bool tls;

  /// Обычный DNS: при включённом VPN запрос перехватывает ядро.
  bool get plain => https == null && !tls;

  static DnsServerAddress? parse(String input) {
    final s = input.trim();
    final uri = s.contains('://') ? Uri.tryParse(s) : null;
    if (uri != null) {
      if (uri.host.isEmpty) return null;
      if (uri.scheme == 'https') {
        final full = uri.path.isEmpty || uri.path == '/'
            ? uri.replace(path: '/dns-query')
            : uri;
        return DnsServerAddress._('$full', https: full);
      }
      if (uri.scheme != 'tls') return null;
      return DnsServerAddress._(s,
          host: uri.host, port: uri.hasPort ? uri.port : 853, tls: true);
    }
    final m = RegExp(r'^\[([^\]]+)\](?::(\d+))?$').firstMatch(s) ??
        RegExp(r'^([\d.]+)(?::(\d+))?$').firstMatch(s);
    final ip = InternetAddress.tryParse(m?[1] ?? s);
    final port = int.parse(m?[2] ?? '53');
    if (ip == null || port < 1 || port > 65535) return null;
    return DnsServerAddress._(s, host: ip.address, port: port);
  }
}

/// Один запрос к серверу. Бросает, если ответа нет.
Future<DnsReply> askDnsServer(
  DnsServerAddress server,
  String name,
  String type, {
  Duration timeout = const Duration(seconds: 5),
}) =>
    switch (server) {
      DnsServerAddress(:final https?) => _overHttps(https, name, type, timeout),
      DnsServerAddress(tls: true) => _overStream(server, name, type, timeout),
      _ => _overUdp(server, name, type, timeout),
    };

Future<DnsReply> _overHttps(
    Uri url, String name, String type, Duration timeout) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    return await () async {
      final req = await client.postUrl(url);
      final body = encodeDnsQuery(name, type, id: 0);
      req.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/dns-message')
        ..set(HttpHeaders.acceptHeader, 'application/dns-message')
        ..contentLength = body.length;
      req.add(body);
      final resp = await req.close();
      final data = await _collect(resp);
      if (resp.statusCode != 200) throw FormatException('HTTP ${resp.statusCode}');
      return decodeDnsReply(data);
    }()
        .timeout(timeout);
  } finally {
    client.close(force: true);
  }
}

Future<Uint8List> _collect(Stream<List<int>> s) async {
  final b = BytesBuilder(copy: false);
  await for (final part in s) {
    b.add(part);
    if (b.length > 65535) throw const FormatException('too long DNS answer');
  }
  return b.takeBytes();
}

bool _sameId(Uint8List a, Uint8List b) =>
    b.length >= 12 && a[0] == b[0] && a[1] == b[1];

Future<DnsReply> _overUdp(
    DnsServerAddress s, String name, String type, Duration timeout) async {
  final to = InternetAddress(s.host);
  final query = encodeDnsQuery(name, type);
  final socket = await RawDatagramSocket.bind(
      to.type == InternetAddressType.IPv4
          ? InternetAddress.anyIPv4
          : InternetAddress.anyIPv6,
      0);
  final done = Completer<DnsReply>();
  final sub = socket.listen((e) {
    if (e != RawSocketEvent.read || done.isCompleted) return;
    final got = socket.receive()?.data;
    if (got == null || !_sameId(query, got)) return;
    try {
      done.complete(decodeDnsReply(got));
    } catch (e) {
      done.completeError(e);
    }
  }, onError: (Object e) {
    if (!done.isCompleted) done.completeError(e);
  });
  final DnsReply reply;
  try {
    if (socket.send(query, to, s.port) != query.length) {
      throw const SocketException('not sent');
    }
    reply = await done.future.timeout(timeout);
  } finally {
    await sub.cancel();
    socket.close();
  }
  return reply.truncated ? _overStream(s, name, type, timeout) : reply;
}

/// TCP и TLS: перед сообщением — его длина.
Future<DnsReply> _overStream(
    DnsServerAddress s, String name, String type, Duration timeout) async {
  final Socket socket = s.tls
      ? await SecureSocket.connect(s.host, s.port, timeout: timeout)
      : await Socket.connect(s.host, s.port, timeout: timeout);
  try {
    final query = encodeDnsQuery(name, type);
    socket.add([query.length >> 8, query.length & 255, ...query]);
    return await () async {
      final b = BytesBuilder();
      await for (final part in socket) {
        b.add(part);
        final data = b.toBytes();
        if (data.length < 2) continue;
        final length = data[0] << 8 | data[1];
        if (data.length < length + 2) continue;
        return decodeDnsReply(Uint8List.sublistView(data, 2, length + 2));
      }
      throw const FormatException('cut DNS answer');
    }()
        .timeout(timeout);
  } finally {
    socket.destroy();
  }
}
