import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;

import 'tls_record_split.dart';
import 'warp_reg_diagnostics.dart';

/// Запрос к API WARP упал на стадии [stage] (спека 015-WARP, P23).
class WarpStageException implements Exception {
  WarpStageException(this.stage, this.message);
  final WarpRegStage stage;
  final String message;
  @override
  String toString() => '${stage.label}: $message';
}

/// Транспорт запросов регистрации WARP. Пишет стадии в [record] (если дан)
/// и бросает [WarpStageException] при сетевом сбое.
abstract class WarpRegTransport {
  /// Умеет ли режим [WarpRegMode.split]. Нет — второго круга не будет.
  bool get supportsSplit;

  Future<http.Response> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    required WarpRegMode mode,
    required Duration timeout,
    WarpHostAttempt? record,
  });

  /// Тип сети для записи попытки; null — не узнали.
  Future<String?> networkType() async => null;

  void close() {}
}

/// Через готовый [http.Client] (тесты с MockClient). Стадий DNS/TCP/TLS не
/// различает: любой сбой — `TCP`, поэтому второго круга нет.
class ClientWarpRegTransport extends WarpRegTransport {
  ClientWarpRegTransport(this._client);
  final http.Client _client;

  @override
  bool get supportsSplit => false;

  @override
  Future<http.Response> send(String method, Uri uri,
      {required Map<String, String> headers,
      String? body,
      required WarpRegMode mode,
      required Duration timeout,
      WarpHostAttempt? record}) async {
    final sw = Stopwatch()..start();
    try {
      final req = http.Request(method, uri)..headers.addAll(headers);
      if (body != null) req.body = body;
      final resp = await _client
          .send(req)
          .then(http.Response.fromStream)
          .timeout(timeout);
      record?.add(WarpRegStage.http, sw.elapsedMilliseconds,
          resp.statusCode == 200 ? null : 'code ${resp.statusCode}');
      record?.httpStatus = resp.statusCode;
      return resp;
    } catch (e) {
      record?.add(WarpRegStage.tcp, sw.elapsedMilliseconds, '$e');
      throw WarpStageException(WarpRegStage.tcp, '$e');
    }
  }

  @override
  void close() => _client.close();
}

/// Боевой транспорт на dart:io: сам разрешает имя, соединяется, делает TLS с
/// настоящим именем хоста (проверка сертификата и SNI — как обычно) и
/// отдаёт готовый сокет в [HttpClient]. В режиме [WarpRegMode.split] TCP
/// идёт через [TlsSplitRelay]. Учитывает [WarpFaults].
class IoWarpRegTransport extends WarpRegTransport {
  @override
  bool get supportsSplit => true;

  @override
  Future<String?> networkType() async {
    try {
      final r = await Connectivity()
          .checkConnectivity()
          .timeout(const Duration(seconds: 1));
      if (r.isEmpty || r.contains(ConnectivityResult.none)) return 'none';
      if (r.contains(ConnectivityResult.vpn)) return 'vpn';
      if (r.contains(ConnectivityResult.ethernet)) return 'ethernet';
      if (r.contains(ConnectivityResult.wifi)) return 'wifi';
      if (r.contains(ConnectivityResult.mobile)) return 'cellular';
      return 'other';
    } catch (_) {
      return null;
    }
  }

  @override
  Future<http.Response> send(String method, Uri uri,
      {required Map<String, String> headers,
      String? body,
      required WarpRegMode mode,
      required Duration timeout,
      WarpHostAttempt? record}) async {
    final host = uri.host;
    final port = uri.hasPort ? uri.port : 443;
    final fault = WarpFaults.of(host);

    Never fail(WarpRegStage stage, Stopwatch sw, String msg) {
      record?.add(stage, sw.elapsedMilliseconds, msg);
      throw WarpStageException(stage, msg);
    }

    // DNS
    var sw = Stopwatch()..start();
    final InternetAddress addr;
    try {
      final list = await InternetAddress.lookup(host).timeout(timeout);
      if (list.isEmpty) fail(WarpRegStage.dns, sw, 'no address');
      addr = list.firstWhere((a) => a.type == InternetAddressType.IPv4,
          orElse: () => list.first);
    } on WarpStageException {
      rethrow;
    } on TimeoutException {
      fail(WarpRegStage.dns, sw, 'timeout');
    } catch (e) {
      fail(WarpRegStage.dns, sw, _short(e));
    }
    record?.address = addr.address;
    record?.add(WarpRegStage.dns, sw.elapsedMilliseconds);

    // TCP
    sw = Stopwatch()..start();
    Socket raw;
    TlsSplitRelay? relay;
    try {
      if (fault == WarpHostFault.dead) {
        throw const SocketException('connection refused (test fault)');
      }
      if (mode == WarpRegMode.split) {
        relay = await TlsSplitRelay.open(addr, port, timeout: timeout);
        raw = await Socket.connect(InternetAddress.loopbackIPv4, relay.port,
            timeout: timeout);
      } else {
        raw = await Socket.connect(addr, port, timeout: timeout);
      }
    } catch (e) {
      relay?.close();
      fail(WarpRegStage.tcp, sw, _tcpError(e));
    }
    record?.add(WarpRegStage.tcp, sw.elapsedMilliseconds);

    // TLS
    sw = Stopwatch()..start();
    final SecureSocket sec;
    try {
      if (fault == WarpHostFault.tlsSilentPlain && mode == WarpRegMode.plain) {
        // Как на T2 LTE: TCP встал, на рукопожатие — тишина до таймаута.
        await Future<void>.delayed(timeout);
        throw TimeoutException('test fault');
      }
      sec = await SecureSocket.secure(raw, host: host).timeout(timeout);
    } catch (e) {
      raw.destroy();
      relay?.close();
      fail(WarpRegStage.tls, sw, _tlsError(e));
    }
    record?.add(WarpRegStage.tls, sw.elapsedMilliseconds);

    // HTTP
    sw = Stopwatch()..start();
    final hc = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..userAgent = null
      ..connectionFactory = (u, ph, pp) async =>
          ConnectionTask.fromSocket(Future<Socket>.value(sec), () {});
    try {
      final req = await hc.openUrl(method, uri).timeout(timeout);
      headers.forEach(req.headers.set);
      if (body != null) {
        final bytes = utf8.encode(body);
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final resp = await req.close().timeout(timeout);
      final bytes = await resp
          .fold<BytesBuilder>(BytesBuilder(), (b, d) => b..add(d))
          .timeout(timeout);
      final respHeaders = <String, String>{};
      resp.headers.forEach((k, v) => respHeaders[k] = v.join(','));
      record?.httpStatus = resp.statusCode;
      record?.add(WarpRegStage.http, sw.elapsedMilliseconds,
          resp.statusCode == 200 ? null : 'code ${resp.statusCode}');
      return http.Response.bytes(bytes.takeBytes(), resp.statusCode,
          headers: respHeaders);
    } on TimeoutException {
      fail(WarpRegStage.http, sw, 'no response (timeout)');
    } catch (e) {
      fail(WarpRegStage.http, sw, _short(e));
    } finally {
      hc.close(force: true);
      sec.destroy();
      relay?.close();
    }
  }

  static String _short(Object e) {
    if (e is SocketException) {
      final os = e.osError?.message;
      return (os != null && os.isNotEmpty) ? os : e.message;
    }
    if (e is HandshakeException) return e.message;
    return e.toString();
  }

  static String _tcpError(Object e) {
    if (e is SocketException && e.message.contains('timed out')) {
      return 'connect timeout';
    }
    return _short(e);
  }

  /// Текст для стадии TLS. Без названий способа — строка видна на экране.
  static String _tlsError(Object e) {
    if (e is TimeoutException) return 'no answer to the handshake';
    final s = _short(e);
    if (s.toLowerCase().contains('reset')) return 'connection reset';
    if (e is HandshakeException) return 'handshake failed: $s';
    return s;
  }
}
