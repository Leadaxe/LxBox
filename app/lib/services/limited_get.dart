/// Задача 825 — скачивание с пределом размера ответа.
library;

import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Предел распакованного тела подписки и набора правил, как в контракте
/// (`limits.json`, `max_body_bytes`) и в лаунчере.
const int kMaxDownloadBytes = 10 * 1024 * 1024;

/// Ответ больше предела. Повтор запроса не поможет.
class ResponseTooLargeException implements Exception {
  const ResponseTooLargeException();

  /// Английский текст; перевод подписки — `ErrKey.responseTooLarge`.
  static const text =
      "The server's response is too large (over ${kMaxDownloadBytes ~/ (1024 * 1024)} MB)";

  @override
  String toString() => text;
}

/// `client.get`, который читает тело потоком и обрывает его на [maxBytes].
/// Считаются байты после распаковки. Бросает [ResponseTooLargeException].
Future<http.Response> limitedGet(
  http.Client client,
  Uri url, {
  Map<String, String> headers = const {},
  int maxBytes = kMaxDownloadBytes,
}) async {
  final resp = await client.send(http.Request('GET', url)..headers.addAll(headers));
  final body = BytesBuilder(copy: false);
  // Выход из цикла исключением отменяет поток, и соединение закрывается.
  await for (final chunk in resp.stream) {
    if (body.length + chunk.length > maxBytes) {
      throw const ResponseTooLargeException();
    }
    body.add(chunk);
  }
  return http.Response.bytes(
    body.takeBytes(),
    resp.statusCode,
    request: resp.request,
    headers: resp.headers,
    isRedirect: resp.isRedirect,
    persistentConnection: resp.persistentConnection,
    reasonPhrase: resp.reasonPhrase,
  );
}
