// Задача 822 — точное время: поддельные NTP и HTTPS, большая разница.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/exact_time.dart';

// Сертификат localhost только для этого теста, срок 2026-12-25…2081-09-27.
const _key = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgHFxzs2qkn+Vi16zV
UKpDYJ+bOtkhmvoBBIce8jWdPKGhRANCAARk4Jhk/gpdy8xQ6EG99kHcDe1IiONA
TEanlc2986cjiSgRty+eRX3kQCh/JGbi9Y9BpJBxRsYcxS/9MgYe8tcI
-----END PRIVATE KEY-----
''';
const _cert = '''
-----BEGIN CERTIFICATE-----
MIIBfjCCASWgAwIBAgIUE4qSsBngKKMqKi/bkokG9QbFEK4wCgYIKoZIzj0EAwIw
FDESMBAGA1UEAwwJbG9jYWxob3N0MCAXDTI2MTIyNTIyNDkzOVoYDzIwODEwOTI3
MjI0OTM5WjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwWTATBgcqhkjOPQIBBggqhkjO
PQMBBwNCAARk4Jhk/gpdy8xQ6EG99kHcDe1IiONATEanlc2986cjiSgRty+eRX3k
QCh/JGbi9Y9BpJBxRsYcxS/9MgYe8tcIo1MwUTAdBgNVHQ4EFgQU3eXSB8TBinX8
HM30mmk3hn9qAqAwHwYDVR0jBBgwFoAU3eXSB8TBinX8HM30mmk3hn9qAqAwDwYD
VR0TAQH/BAUwAwEB/zAKBggqhkjOPQQDAgNHADBEAiBvnmqnAZ6vacormvt4C+Eo
WYbBg6BRmVs7tjKyZT8E/QIgGz81Zw8Tp3tmnOFMwHU9YjStu4boA1CEJ3NpoGRe
bCc=
-----END CERTIFICATE-----
''';

void main() {
  // Биндинг соседних тестов сборки подменяет HttpClient.
  setUp(() {
    final was = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = was);
  });

  void u32(Uint8List p, int at, int v) =>
      ByteData.sublistView(p).setUint32(at, v);

  /// Сервер NTP, у которого сейчас [exact]; [spoil] портит ответ.
  Future<NtpServer> ntp(DateTime exact,
      {void Function(Uint8List p)? spoil, bool silent = false}) async {
    final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(s.close);
    s.listen((e) {
      final got = e == RawSocketEvent.read ? s.receive() : null;
      if (got == null || silent) return;
      final p = Uint8List(48)
        ..[0] = 0x24
        ..[1] = 2
        ..setRange(24, 32, got.data.sublist(40, 48));
      final micros = exact.microsecondsSinceEpoch;
      for (final at in const [32, 40]) {
        u32(p, at, (micros ~/ 1000000 + 2208988800) & 0xffffffff);
        u32(p, at + 4, ((micros % 1000000) << 32) ~/ 1000000);
      }
      spoil?.call(p);
      s.send(p, got.address, got.port);
    });
    return (host: '127.0.0.1', port: s.port);
  }

  const short = Duration(milliseconds: 300);

  test('часы отстают на два года: минус и мимо предела', () async {
    final exact = DateTime.utc(2028, 12, 26, 12);
    final device = DateTime.utc(2026, 12, 26, 12);
    final r = await checkExactTime(
        servers: [await ntp(exact)], now: () => device, timeout: short);
    expect([r.source, r.server, r.error], [ExactTimeSource.ntp, '127.0.0.1', '']);
    expect(r.offset!.inSeconds, closeTo(-731 * 86400, 1));
    expect(r.withinLimit, isFalse);
    expect(r.exactTime!.difference(exact).abs(), lessThan(short));
  });

  test('эра NTP после 2036 года', () async {
    final exact = DateTime.utc(2040, 5, 1);
    final r = await checkExactTime(
        servers: [await ntp(exact)], now: () => exact, timeout: short);
    expect(r.offset!.abs(), lessThan(const Duration(seconds: 1)));
    expect(r.withinLimit, isTrue);
  });

  test('предел: ровно 30 с — уже мимо', () {
    bool? of(int ms) => ExactTimeResult(
            deviceTime: DateTime.utc(2026), offset: Duration(milliseconds: ms))
        .withinLimit;
    expect([of(29999), of(30000), of(-29999), of(-30000)],
        [true, false, true, false]);
    expect(ExactTimeResult(deviceTime: DateTime.utc(2026)).withinLimit, isNull);
  });

  test('чужая метка и сервер без времени не принимаются — следующий', () async {
    final t = DateTime.utc(2026, 12, 26);
    final r = await checkExactTime(
        servers: [
          await ntp(t, spoil: (p) => p[24] ^= 0xff),
          await ntp(t, spoil: (p) => p[1] = 0),
          await ntp(t, silent: true),
          await ntp(t),
        ],
        now: () => t,
        timeout: short);
    expect(r.source, ExactTimeSource.ntp);
    expect(r.offset!.abs(), lessThan(const Duration(seconds: 1)));
  });

  Future<Uri> https(DateTime date) async {
    final s = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext(withTrustedRoots: false)
          ..useCertificateChainBytes(utf8.encode(_cert))
          ..usePrivateKeyBytes(utf8.encode(_key)));
    addTearDown(() => s.close(force: true));
    s.listen((r) {
      r.response.headers.set(HttpHeaders.dateHeader, HttpDate.format(date));
      r.response.close();
    }, onError: (_) {});
    return Uri.parse('https://localhost:${s.port}/');
  }

  test('NTP молчит — дата HTTPS; сбитые часы не мешают сертификату', () async {
    final exact = DateTime.utc(2030, 3, 1, 10);
    final r = await checkExactTime(
        servers: const [],
        httpsUrls: [await https(exact)],
        now: () => DateTime.utc(2001),
        timeout: const Duration(seconds: 3));
    expect([r.source, r.precision.inMilliseconds, r.withinLimit],
        [ExactTimeSource.https, 1000, false]);
    expect(r.exactTime!.difference(exact).abs(),
        lessThan(const Duration(seconds: 5)));
  });

  test('чужой сертификат при верных часах или дата вне его срока — отказ',
      () async {
    final valid = await https(DateTime.utc(2030));
    final outside = await https(DateTime.utc(2020));
    for (final (url, now) in [
      (valid, DateTime.utc(2030)),
      (outside, DateTime.utc(2001)),
    ]) {
      final r = await checkExactTime(
          servers: const [],
          httpsUrls: [url],
          now: () => now,
          timeout: const Duration(seconds: 3));
      expect([r.offset, r.source, r.withinLimit], [null, null, null]);
      expect(r.error, contains('wrong certificate'));
    }
  });
}
