import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';

import '../settings_storage.dart';
import '../subscription/user_agent.dart';

/// §769 — ответ сервера как есть: статус, заголовки, тело.
///
/// [headers] — `null`, когда источник заголовков не отдаёт (запрос ядра через
/// узел); пустой список — сервер их не прислал.
class HttpReply {
  const HttpReply({
    this.status = 0,
    this.headers,
    this.contentType = '',
    this.body = '',
    this.bodyBytes = 0,
    this.truncated = false,
    this.binary = false,
    this.elapsedMs = 0,
    this.error = '',
  });

  final int status;
  final List<(String, String)>? headers;
  final String contentType;
  final String body;
  final int bodyBytes;
  final bool truncated;
  final bool binary;
  final int elapsedMs;
  final String error;

  bool get ok => error.isEmpty;
}

/// §769 — текстовый ли Content-Type. Пустой тип — решает само тело.
bool isTextualContentType(String contentType) {
  final t = contentType.toLowerCase().split(';').first.trim();
  if (t.isEmpty) return true;
  return t.startsWith('text/') ||
      t.contains('json') ||
      t.contains('xml') ||
      t.contains('javascript') ||
      t.contains('x-www-form-urlencoded');
}

/// §769 — тело бинарное: тип не текстовый, или байты не UTF-8, или есть NUL.
bool isBinaryBody(String contentType, List<int> bytes) {
  if (!isTextualContentType(contentType)) return true;
  if (bytes.contains(0)) return true;
  try {
    utf8.decode(bytes);
    return false;
  } on FormatException {
    return true;
  }
}

/// §769 — то же правило для тела, которое уже пришло строкой (ядро декодирует
/// сам; битые байты становятся U+FFFD).
bool isBinaryText(String contentType, String body) =>
    !isTextualContentType(contentType) ||
    body.contains('\u0000') ||
    body.contains('�');

/// Как запрос из приложения доберётся до ядра.
enum ReplyRoute {
  /// tun ловит трафик L×Box.
  tunnel,

  /// Режим proxy с HTTP-совместимым inbound: явно через локальный прокси.
  localProxy,

  /// Режим proxy, протокол SOCKS: `HttpClient` его не умеет — не шлём.
  socksOnly,

  /// L×Box в списке исключений раздельного туннелирования — мимо туннеля.
  bypass,
}

/// §769 — путь запроса по настройкам режима и раздельного туннелирования.
ReplyRoute replyRouteFor({
  required VpnModeConfig mode,
  required TunAppsConfig tunApps,
  required String ownPackage,
}) {
  if (!mode.hasTun) {
    return mode.proxyProtocol == VpnModeConfig.protoSocks
        ? ReplyRoute.socksOnly
        : ReplyRoute.localProxy;
  }
  if (tunApps.isDeny && tunApps.packages.contains(ownPackage)) {
    return ReplyRoute.bypass;
  }
  return ReplyRoute.tunnel;
}

Future<ReplyRoute> resolveReplyRoute() async {
  final mode = await SettingsStorage.getVpnMode();
  final apps = await SettingsStorage.getTunApps();
  var own = '';
  try {
    own = (await PackageInfo.fromPlatform()).packageName;
  } catch (_) {}
  return replyRouteFor(mode: mode, tunApps: apps, ownPackage: own);
}

/// §769 — один `GET` из приложения: редиректы не следуют, таймаут и кламп
/// тела. Отмена — [cancel] (рвёт соединение, результат не приходит).
class HttpReplyFetch {
  static const timeout = Duration(seconds: 10);
  static const int maxBytes = 64 * 1024;

  HttpClient? _client;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  /// `null` — отменено.
  Future<HttpReply?> run(String url, {VpnModeConfig? viaProxy}) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..userAgent = resolveAppUserAgent();
    _client = client;
    if (viaProxy != null) {
      final host = viaProxy.proxyListen == VpnModeConfig.listenPublic
          ? VpnModeConfig.listenLocal
          : viaProxy.proxyListen;
      client.findProxy = (_) => 'PROXY $host:${viaProxy.proxyPort}';
      if (viaProxy.effectiveAuth) {
        client.addProxyCredentials(
          host,
          viaProxy.proxyPort,
          '',
          HttpClientBasicCredentials(
              viaProxy.proxyUsername, viaProxy.proxyPassword),
        );
      }
    }
    final sw = Stopwatch()..start();
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
      req.followRedirects = false;
      final resp = await req.close().timeout(timeout);
      final headers = <(String, String)>[];
      resp.headers.forEach((name, values) {
        for (final v in values) {
          headers.add((name, v));
        }
      });
      final bytes = <int>[];
      var truncated = false;
      await for (final chunk in resp.timeout(timeout)) {
        final room = maxBytes - bytes.length;
        if (chunk.length > room) {
          bytes.addAll(chunk.take(room));
          truncated = true;
          break;
        }
        bytes.addAll(chunk);
      }
      sw.stop();
      final ct = resp.headers.contentType?.toString() ??
          resp.headers.value(HttpHeaders.contentTypeHeader) ??
          '';
      // Обрезка могла рассечь многобайтовый символ — хвост не делает тело
      // бинарным.
      final binary = isBinaryBody(
          ct, truncated ? bytes.sublist(0, _utf8SafeEnd(bytes)) : bytes);
      if (_cancelled) return null;
      return HttpReply(
        status: resp.statusCode,
        headers: headers,
        contentType: ct,
        body: binary ? '' : utf8.decode(bytes, allowMalformed: true),
        bodyBytes: bytes.length,
        truncated: truncated,
        binary: binary,
        elapsedMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      if (_cancelled) return null;
      return HttpReply(error: _errorText(e));
    } finally {
      client.close(force: true);
    }
  }

  static int _utf8SafeEnd(List<int> b) {
    var end = b.length;
    // Откатываемся через продолжения 10xxxxxx и стартовый байт символа.
    var i = end - 1;
    var cont = 0;
    while (i >= 0 && cont < 3 && (b[i] & 0xC0) == 0x80) {
      i--;
      cont++;
    }
    if (i >= 0 && (b[i] & 0xC0) == 0xC0) end = i;
    return end;
  }

  static String _errorText(Object e) {
    if (e is TimeoutException) return 'Timed out';
    if (e is SocketException) return e.message.isEmpty ? '$e' : e.message;
    if (e is HandshakeException) return 'TLS: ${e.message}';
    return e.toString();
  }
}
