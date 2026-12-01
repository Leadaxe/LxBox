import 'dart:convert';
import 'dart:typed_data';

import '../../vpn/cc_channel.dart';
import 'connection_test.dart';

/// §769 — ответ сервера как есть: статус, заголовки, редиректы, тело.
/// Источник всегда ядро: запрос через узел (`GetURLViaOutbound`) или тест
/// соединения вкладки URL Check.
///
/// [headers] — `null`, когда источник заголовков не отдал; пустой список —
/// сервер их не прислал.
class HttpReply {
  /// Кламп тела, которое просим у ядра для блока Response (URL Check).
  static const int maxBytes = 64 * 1024;

  const HttpReply({
    this.status = 0,
    this.headers,
    this.headersTruncated = false,
    this.redirects = const [],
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
  final bool headersTruncated;
  final List<CcRedirectHop> redirects;
  final String contentType;
  final String body;
  final int bodyBytes;
  final bool truncated;
  final bool binary;
  final int elapsedMs;
  final String error;

  bool get ok => error.isEmpty;

  /// Запрос ядра через узел: тело уже строкой (ядро декодирует само).
  factory HttpReply.fromGetUrl(CcGetUrlResult r) => HttpReply(
        status: r.status,
        headers: r.headers,
        headersTruncated: r.headersTruncated,
        redirects: r.redirects,
        contentType: r.contentType,
        body: r.content,
        bodyBytes: utf8.encode(r.content).length,
        truncated: r.truncated,
        binary: isBinaryText(r.contentType, r.content),
        elapsedMs: r.elapsedMs,
        error: r.error,
      );

  /// Ответ, который сделал тест соединения. `null` — HTTP-обмена не было.
  static HttpReply? fromConnectionTest(TestResult r) {
    if (!r.hasReply) return null;
    final bytes = r.body ?? Uint8List(0);
    // Обрезка могла рассечь многобайтовый символ — хвост не делает тело
    // бинарным.
    final binary = isBinaryBody(r.contentType,
        r.truncated ? bytes.sublist(0, utf8SafeEnd(bytes)) : bytes);
    return HttpReply(
      status: r.httpStatus,
      headers: r.headers,
      headersTruncated: r.headersTruncated,
      contentType: r.contentType,
      body: binary ? '' : utf8.decode(bytes, allowMalformed: true),
      bodyBytes: bytes.length,
      truncated: r.truncated,
      binary: binary,
      elapsedMs: r.elapsedMs,
    );
  }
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

/// Конец тела без рассечённого многобайтового символа в хвосте.
int utf8SafeEnd(List<int> b) {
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
