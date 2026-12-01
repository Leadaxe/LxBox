import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/warp/tls_record_split.dart';

/// ClientHello двумя TLS-записями (015-WARP, быстрый старт, P24).
void main() {
  /// Минимальный ClientHello с SNI [host] в одной записи.
  Uint8List clientHello(String host) {
    final name = ascii.encode(host);
    final sni = [
      0x00, 0x00, // ext type server_name
      ...u16(name.length + 5),
      ...u16(name.length + 3),
      0x00,
      ...u16(name.length),
      ...name,
    ];
    final other = [0x00, 0x0b, 0x00, 0x02, 0x01, 0x00]; // ec_point_formats
    final body = [
      0x03, 0x03, ...List.filled(32, 7), // version + random
      0x00, // session id
      0x00, 0x02, 0x13, 0x01, // cipher suites
      0x01, 0x00, // compression
      ...u16(other.length + sni.length),
      ...other,
      ...sni,
    ];
    final hs = [0x01, 0x00, ...u16(body.length), ...body];
    return Uint8List.fromList([0x16, 0x03, 0x01, ...u16(hs.length), ...hs]);
  }

  List<Uint8List> records(Uint8List bytes) {
    final out = <Uint8List>[];
    var i = 0;
    while (i < bytes.length) {
      final len = tlsRecordLength(Uint8List.sublistView(bytes, i))!;
      out.add(Uint8List.sublistView(bytes, i, i + len));
      i += len;
    }
    return out;
  }

  test('handshake → две записи того же типа и версии, тело то же', () {
    final rec = clientHello('api.cloudflareclient.com');
    final out = splitTlsRecord(rec);
    final rs = records(out);
    expect(rs, hasLength(2));
    for (final r in rs) {
      expect(r.sublist(0, 3), [0x16, 0x03, 0x01]);
    }
    expect([...rs[0].sublist(5), ...rs[1].sublist(5)], rec.sublist(5));
  });

  test('разрез — посреди имени в SNI', () {
    const host = 'api.cloudflareclient.com';
    final rec = clientHello(host);
    final rs = records(splitTlsRecord(rec));
    final head = ascii.decode(rs[0].sublist(rs[0].length - host.length ~/ 2));
    expect(head, host.substring(0, host.length ~/ 2));
    expect(ascii.decode(rs[1].sublist(5)), host.substring(host.length ~/ 2));
  });

  test('без SNI — разрез после первого байта', () {
    final rec = Uint8List.fromList([0x16, 0x03, 0x01, 0x00, 0x04, 9, 8, 7, 6]);
    final rs = records(splitTlsRecord(rec));
    expect(rs[0], [0x16, 0x03, 0x01, 0x00, 0x01, 9]);
    expect(rs[1], [0x16, 0x03, 0x01, 0x00, 0x03, 8, 7, 6]);
  });

  test('не handshake и неполная запись — как есть', () {
    final app = Uint8List.fromList([0x17, 0x03, 0x03, 0x00, 0x02, 1, 2]);
    expect(splitTlsRecord(app), same(app));
    final cut = Uint8List.fromList([0x16, 0x03, 0x01, 0x00, 0x09, 1, 2]);
    expect(splitTlsRecord(cut), same(cut));
  });

  test('ретранслятор: первая запись — двумя записями, дальше — как есть, '
      'ответ — обратно', () async {
    final upstream = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final got = BytesBuilder();
    final received = Completer<void>();
    final hello = clientHello('api.cloudflareclient.com');
    upstream.listen((s) {
      s.listen((d) {
        got.add(d);
        if (got.length >= hello.length + 5 + 3) {
          s.add([0xAA, 0xBB]);
          received.complete();
        }
      });
    });

    final relay = await TlsSplitRelay.open(
        InternetAddress.loopbackIPv4, upstream.port,
        timeout: const Duration(seconds: 2));
    final client =
        await Socket.connect(InternetAddress.loopbackIPv4, relay.port);
    final reply = Completer<List<int>>();
    client.listen((d) {
      if (!reply.isCompleted) reply.complete(d);
    });
    // Запись приходит кусками — ретранслятор копит её целиком.
    client.add(hello.sublist(0, 3));
    await client.flush();
    client.add([...hello.sublist(3), 0x17, 0x03, 0x03]);
    await client.flush();

    await received.future.timeout(const Duration(seconds: 5));
    expect(await reply.future.timeout(const Duration(seconds: 5)),
        [0xAA, 0xBB]);
    final bytes = got.takeBytes();
    final rs = records(Uint8List.sublistView(bytes, 0, hello.length + 5));
    expect(rs, hasLength(2));
    expect(bytes.sublist(hello.length + 5), [0x17, 0x03, 0x03]);

    client.destroy();
    relay.close();
    await upstream.close();
  });

  test('настоящий ClientHello dart:io: имя в SNI разрезано между записями',
      () async {
    const host = 'api.cloudflareclient.com';
    final upstream = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final got = BytesBuilder();
    final done = Completer<void>();
    upstream.listen((s) {
      s.listen((d) {
        got.add(d);
        final b = got.toBytes();
        final l1 = tlsRecordLength(b);
        if (l1 != null && b.length > l1) {
          final l2 = tlsRecordLength(Uint8List.sublistView(b, l1));
          if (l2 != null && b.length >= l1 + l2 && !done.isCompleted) {
            done.complete();
          }
        }
      });
    });
    final relay = await TlsSplitRelay.open(
        InternetAddress.loopbackIPv4, upstream.port,
        timeout: const Duration(seconds: 2));
    final raw = await Socket.connect(InternetAddress.loopbackIPv4, relay.port);
    final tls = SecureSocket.secure(raw, host: host)
        .then<Object?>((s) => s, onError: (Object _) => null);
    await done.future.timeout(const Duration(seconds: 5));
    final rs = records(got.takeBytes());
    expect(rs.length, greaterThanOrEqualTo(2));
    expect(rs[0][0], 0x16);
    expect(rs[1][0], 0x16);
    final a = latin1.decode(rs[0].sublist(5));
    final b = latin1.decode(rs[1].sublist(5));
    expect(a.contains(host), isFalse);
    expect(b.contains(host), isFalse);
    expect(a.endsWith(host.substring(0, host.length ~/ 2)), isTrue);
    expect(b.startsWith(host.substring(host.length ~/ 2)), isTrue);
    relay.close();
    await upstream.close();
    await tls;
  });
}

List<int> u16(int v) => [v >> 8, v & 0xff];
