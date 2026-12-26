import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Задача 822 — точное время: насколько часы телефона расходятся с мировым.
/// Часы приложение не переводит.

/// Shadowsocks 2022 и другие протоколы с меткой времени допускают 30 с.
const kClockLimit = Duration(seconds: 30);

const kNtpServers = [
  (host: 'time.cloudflare.com', port: 123),
  (host: 'time.google.com', port: 123),
  (host: 'pool.ntp.org', port: 123),
];
final kHttpsDateUrls = [
  Uri.parse('https://www.cloudflare.com/'),
  Uri.parse('https://www.google.com/'),
  Uri.parse('https://ya.ru/'),
];

enum ExactTimeSource {
  ntp,

  /// Заголовок `Date`: точность — секунда.
  https,
}

class ExactTimeResult {
  const ExactTimeResult({
    required this.deviceTime,
    this.offset,
    this.precision = Duration.zero,
    this.source,
    this.server = '',
    this.error = '',
  });

  /// Часы телефона, UTC.
  final DateTime deviceTime;

  /// Телефон минус точное время: плюс — телефон спешит. `null` — не узнали.
  final Duration? offset;
  final Duration precision;
  final ExactTimeSource? source;
  final String server;
  final String error;

  DateTime? get exactTime => offset == null ? null : deviceTime.subtract(offset!);

  /// Ровно 30 с — уже за пределом.
  bool? get withinLimit => offset == null ? null : offset!.abs() < kClockLimit;
}

typedef NtpServer = ({String host, int port});

/// Спросить NTP по очереди, не ответил никто — HTTPS. Не бросает.
/// [now] — часы телефона (в тестах сдвинутые).
Future<ExactTimeResult> checkExactTime({
  List<NtpServer> servers = kNtpServers,
  List<Uri>? httpsUrls,
  DateTime Function() now = DateTime.now,
  Duration timeout = const Duration(seconds: 3),
}) async {
  final errors = <String>[];
  for (final s in servers) {
    try {
      return await _askNtp(s, now, timeout);
    } catch (e) {
      errors.add('${s.host}: ${_short(e)}');
    }
  }
  for (final url in httpsUrls ?? kHttpsDateUrls) {
    try {
      return await _askHttps(url, now, timeout);
    } catch (e) {
      errors.add('${url.host}: ${_short(e)}');
    }
  }
  return ExactTimeResult(deviceTime: now().toUtc(), error: errors.join('; '));
}

String _short(Object e) => switch (e) {
      TimeoutException() => 'no answer',
      SocketException() => e.osError?.message ?? e.message,
      HandshakeException() => 'wrong certificate',
      FormatException() => e.message,
      _ => '$e',
    };

const _ntpEpochOffset = 2208988800; // 1900 → 1970, секунды

/// Метка NTP → микросекунды Unix. Старший бит секунд снят — следующая эра
/// (с 2036 года).
int _ntpToMicros(ByteData d, int at) {
  var seconds = d.getUint32(at);
  if (seconds & 0x80000000 == 0) seconds += 0x100000000;
  final micros = (d.getUint32(at + 4) * 1000000) >> 32;
  return (seconds - _ntpEpochOffset) * 1000000 + micros;
}

/// Ответ NTP → точное время в середине обмена. [cookie] — метка, которую
/// сервер обязан вернуть: чужой или запоздалый пакет не принимается.
/// `null` — пакет не наш.
int? _readNtp(Uint8List p, Uint8List cookie) {
  if (p.length < 48) return null;
  for (var i = 0; i < 8; i++) {
    if (p[24 + i] != cookie[i]) return null;
  }
  final d = ByteData.sublistView(p);
  final stratum = p[1];
  if (p[0] & 7 != 4 || p[0] >> 6 == 3 || stratum == 0 || stratum > 15) {
    throw const FormatException('the server has no exact time');
  }
  return (_ntpToMicros(d, 32) + _ntpToMicros(d, 40)) ~/ 2;
}

Future<ExactTimeResult> _askNtp(
    NtpServer server, DateTime Function() now, Duration timeout) async {
  final clock = Stopwatch()..start();
  final addresses = InternetAddress.tryParse(server.host) != null
      ? [InternetAddress(server.host)]
      : await InternetAddress.lookup(server.host).timeout(timeout);
  final to = addresses.firstWhere((a) => a.type == InternetAddressType.IPv4,
      orElse: () => addresses.first);
  final socket = await RawDatagramSocket.bind(
      to.type == InternetAddressType.IPv4
          ? InternetAddress.anyIPv4
          : InternetAddress.anyIPv6,
      0);
  final done = Completer<int>();
  final r = Random.secure();
  // В метке отправки — случайные байты, а не часы телефона.
  final cookie =
      Uint8List.fromList([for (var i = 0; i < 8; i++) r.nextInt(256)]);
  final packet = Uint8List(48)
    ..[0] = 0x23 // версия 4, клиент
    ..setRange(40, 48, cookie);
  final sub = socket.listen((e) {
    if (e != RawSocketEvent.read || done.isCompleted) return;
    final got = socket.receive();
    if (got == null) return;
    try {
      final t = _readNtp(got.data, cookie);
      if (t != null) done.complete(t);
    } catch (e) {
      done.completeError(e);
    }
  }, onError: (Object e) {
    if (!done.isCompleted) done.completeError(e);
  });
  try {
    clock.reset();
    final before = now().toUtc();
    if (socket.send(packet, to, server.port) != packet.length) {
      throw const SocketException('not sent');
    }
    final exact = await done.future.timeout(timeout);
    // Длительность — по монотонному таймеру: часы могли перевести посреди
    // обмена.
    final trip = clock.elapsed;
    return _result(before, exact, trip, trip ~/ 2, ExactTimeSource.ntp,
        server.host);
  } finally {
    await sub.cancel();
    socket.close();
  }
}

ExactTimeResult _result(DateTime before, int exactMicros, Duration trip,
    Duration precision, ExactTimeSource source, String server) {
  final middle = before.microsecondsSinceEpoch + trip.inMicroseconds ~/ 2;
  return ExactTimeResult(
    deviceTime: before.add(trip),
    offset: Duration(microseconds: middle - exactMicros),
    precision: precision,
    source: source,
    server: server,
  );
}

/// Сертификат при сбитых часах не проходит, а проверка нужна именно тогда.
/// Отказ прощается, только если по часам телефона срок сертификата ещё не
/// наступил или уже вышел; дата из ответа обязана попасть внутрь этого срока.
Future<ExactTimeResult> _askHttps(
    Uri url, DateTime Function() now, Duration timeout) async {
  X509Certificate? forgiven;
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..badCertificateCallback = (cert, _, _) {
      final device = now();
      if (device.isAfter(cert.startValidity) &&
          device.isBefore(cert.endValidity)) {
        return false;
      }
      forgiven = cert;
      return true;
    };
  try {
    return await () async {
      final req = await client.headUrl(url);
      req.followRedirects = false;
      final clock = Stopwatch()..start();
      final before = now().toUtc();
      final resp = await req.close();
      final trip = clock.elapsed;
      await resp.drain<void>();
      final value = resp.headers.value(HttpHeaders.dateHeader);
      if (value == null) throw const FormatException('no Date in the answer');
      final DateTime date;
      try {
        date = HttpDate.parse(value);
      } on HttpException {
        throw const FormatException('a wrong Date in the answer');
      }
      final cert = forgiven;
      if (cert != null &&
          (date.isBefore(cert.startValidity) || date.isAfter(cert.endValidity))) {
        throw const FormatException('wrong certificate');
      }
      // Доли секунды сервер отбросил: берём середину.
      return _result(before, date.microsecondsSinceEpoch + 500000, trip,
          const Duration(seconds: 1), ExactTimeSource.https, url.host);
    }()
        .timeout(timeout * 2);
  } finally {
    client.close(force: true);
  }
}
