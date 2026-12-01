import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// ClientHello двумя TLS-записями (спека 015-WARP, быстрый старт, P24).
///
/// Замер на T2 LTE (29.11.2026): к `api.cloudflareclient.com` TCP встаёт, после
/// ClientHello — тишина; разрез по TCP-сегментам не помогает, а ClientHello,
/// разложенный в две TLS-записи, проходит. Здесь — только разрез на записи;
/// TCP-сегменты не режутся (обе записи уходят одной записью в сокет).

/// Длина первой TLS-записи (заголовок 5 байт + тело) в [buf], или null, если
/// заголовок ещё не пришёл целиком.
int? tlsRecordLength(List<int> buf) {
  if (buf.length < 5) return null;
  return 5 + ((buf[3] << 8) | buf[4]);
}

/// Смещение разреза внутри тела handshake-записи: середина имени в SNI, а
/// если SNI не нашёлся — после первого байта.
int tlsSplitOffset(Uint8List payload) {
  final sni = _sniNameRange(payload);
  if (sni != null && sni.$2 >= 2) return sni.$1 + sni.$2 ~/ 2;
  return 1;
}

/// (начало, длина) имени хоста в SNI внутри тела записи с ClientHello.
(int, int)? _sniNameRange(Uint8List p) {
  int u16(int i) => (p[i] << 8) | p[i + 1];
  try {
    if (p.isEmpty || p[0] != 0x01) return null; // не ClientHello
    var i = 4; // тип (1) + длина (3)
    i += 2 + 32; // версия + random
    i += 1 + p[i]; // session id
    i += 2 + u16(i); // cipher suites
    i += 1 + p[i]; // compression
    final extEnd = i + 2 + u16(i);
    i += 2;
    while (i + 4 <= extEnd && i + 4 <= p.length) {
      final type = u16(i);
      final len = u16(i + 2);
      final data = i + 4;
      if (type == 0) {
        // server_name: list len (2), name type (1), name len (2), name
        final nameLen = u16(data + 3);
        final start = data + 5;
        if (start + nameLen > p.length) return null;
        return (start, nameLen);
      }
      i = data + len;
    }
  } on RangeError {
    return null;
  }
  return null;
}

/// Переписывает одну TLS-запись [record] (заголовок + тело целиком) в две
/// записи того же типа и версии. Не handshake (`0x16`) или тело короче двух
/// байт — возвращает как есть.
Uint8List splitTlsRecord(Uint8List record, {int? at}) {
  final total = tlsRecordLength(record);
  if (total == null || total != record.length || record[0] != 0x16) {
    return record;
  }
  final payload = Uint8List.sublistView(record, 5);
  if (payload.length < 2) return record;
  var cut = at ?? tlsSplitOffset(payload);
  if (cut < 1 || cut >= payload.length) cut = 1;
  final out = BytesBuilder(copy: false);
  void rec(Uint8List body) {
    out.add([record[0], record[1], record[2], body.length >> 8, body.length & 0xff]);
    out.add(body);
  }

  rec(Uint8List.sublistView(payload, 0, cut));
  rec(Uint8List.sublistView(payload, cut));
  return out.takeBytes();
}

/// Петлевой ретранслятор на 127.0.0.1: принимает одно соединение, ведёт его
/// на настоящий адрес и переписывает первую запись клиента в две записи.
/// TLS и SNI остаются у клиента (настоящее имя хоста); ретранслятор только
/// гонит байты.
class TlsSplitRelay {
  TlsSplitRelay._(this._server, this._upstream);

  final ServerSocket _server;
  final Socket _upstream;
  Socket? _client;
  bool _closed = false;

  int get port => _server.port;

  /// Соединяется с [address]:[port] (это стадия TCP) и открывает петлевой
  /// порт. Ошибка соединения — исключение, ретранслятора нет.
  static Future<TlsSplitRelay> open(InternetAddress address, int port,
      {required Duration timeout}) async {
    final upstream = await Socket.connect(address, port, timeout: timeout);
    final ServerSocket server;
    try {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    } catch (_) {
      upstream.destroy();
      rethrow;
    }
    return TlsSplitRelay._(server, upstream).._start();
  }

  void _start() {
    StreamSubscription<Socket>? acceptSub;
    acceptSub = _server.listen((client) {
      acceptSub?.cancel();
      _server.close();
      if (_closed) {
        client.destroy();
        return;
      }
      _client = client;
      _pipe(client);
    }, onError: (_) => close());
  }

  void _pipe(Socket client) {
    final pending = BytesBuilder();
    var firstSent = false;
    client.listen((data) {
      if (firstSent) {
        _upstream.add(data);
        return;
      }
      pending.add(data);
      final buf = pending.toBytes();
      final len = tlsRecordLength(buf);
      if (len == null || buf.length < len) return;
      firstSent = true;
      pending.clear();
      final first = Uint8List.sublistView(buf, 0, len);
      _upstream.add(splitTlsRecord(first));
      if (buf.length > len) _upstream.add(Uint8List.sublistView(buf, len));
    }, onError: (_) => close(), onDone: close, cancelOnError: true);
    _upstream.listen(client.add,
        onError: (_) => close(), onDone: close, cancelOnError: true);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _server.close();
    _upstream.destroy();
    _client?.destroy();
  }
}
