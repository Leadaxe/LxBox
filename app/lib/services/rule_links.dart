/// Задача 819 — правила ссылкой: `lxbox://rules/<данные>` и
/// `lxbox://rules/https://…`.
///
/// Запись общая со ссылками на подписку и сервер (`lxbox_links.dart`).
/// Прежние `lxbox://rules:…` и `lxbox:rules:…` читаются, но не пишутся:
/// первую Chrome не открывает. Данные —
/// JSON файла обмена правил (`buildRulesExportMap`), сжатый raw DEFLATE и
/// записанный base64url без `=`. Чтение снисходительное (обычный base64,
/// `=`, zlib-обёртка, несжатый JSON), запись — всегда одна форма.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show ZLibCodec, ZLibDecoder;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'lxbox_links.dart';

/// Начало ссылки с правилами, которую пишет приложение.
const String kRulesLinkPrefix = 'lxbox://rules/';

/// Задача 819 — предел длины ссылки с правилами внутри: одно сообщение
/// Telegram (4096) с запасом.
const int kRulesLinkMaxLength = 4000;

/// Предел файла правил: скачанного и распакованного из ссылки.
const int kRulesLinkMaxDownloadBytes = 5 * 1024 * 1024;

/// Тайм-аут скачивания файла правил.
const Duration kRulesLinkDownloadTimeout = Duration(seconds: 30);

/// Ссылка с правилами из JSON обмена (компактного, без `created_at`).
String encodeRulesLink(String compactJson) {
  final deflated =
      ZLibCodec(raw: true, level: 9).encode(utf8.encode(compactJson));
  final b64 = base64Url.encode(deflated).replaceAll('=', '');
  return '$kRulesLinkPrefix$b64';
}

/// Разобранная ссылка: либо JSON правил, либо адрес файла.
sealed class RulesLinkPayload {
  const RulesLinkPayload();
}

/// Правила внутри ссылки — JSON файла обмена.
final class RulesLinkInline extends RulesLinkPayload {
  const RulesLinkInline(this.json);
  final String json;
}

/// Правила по адресу файла (только https).
final class RulesLinkAddress extends RulesLinkPayload {
  const RulesLinkAddress(this.uri);
  final Uri uri;
}

/// Ошибка разбора ссылки; [message] показывается как есть (английский текст,
/// перевод — у вызывающего через `getLocalText`).
class RulesLinkException implements Exception {
  const RulesLinkException(this.message);
  final String message;
  @override
  String toString() => message;
}

const String kRulesLinkDamaged = 'This link has no rules or is damaged';
const String kRulesLinkHttpsOnly = 'Only https addresses are allowed';
const String kRulesLinkNotSupported = kLxboxLinkNotSupported;
const String kRulesLinkTooLarge = 'The file is too large';
const String kRulesLinkTimedOut = 'timed out';

/// Похоже ли на то, что поле «From link» примет: ссылка `lxbox://rules/`
/// или адрес `https://`.
bool looksLikeRulesLink(String text) =>
    isRulesLink(text) || text.trim().toLowerCase().startsWith('https://');

/// Ссылка ли это на правила — в любой из читаемых записей.
bool isRulesLink(String text) =>
    splitLxboxLink(text)?.action == kLxboxActionRules;

/// Разбор того, что ввёл или прислал пользователь: ссылка `lxbox://rules/…`
/// или голый адрес `https://…`. Бросает [RulesLinkException].
RulesLinkPayload parseRulesLink(String text) {
  final t = text.trim();
  final link = splitLxboxLink(t);
  final isLink = link != null;
  if (isLink && link.action != kLxboxActionRules) {
    throw const RulesLinkException(kRulesLinkNotSupported);
  }
  var payload = isLink ? link.data : t;
  if (payload.isEmpty) throw const RulesLinkException(kRulesLinkDamaged);
  // Адрес могли закодировать процентами (браузер, мессенджер).
  if (payload.toLowerCase().startsWith('http%3a') ||
      payload.toLowerCase().startsWith('https%3a')) {
    try {
      payload = Uri.decodeComponent(payload);
    } catch (_) {
      throw const RulesLinkException(kRulesLinkDamaged); // битые проценты
    }
  }
  final lower = payload.toLowerCase();
  if (lower.startsWith('http://')) {
    throw const RulesLinkException(kRulesLinkHttpsOnly);
  }
  if (lower.startsWith('https://')) {
    final uri = Uri.tryParse(payload);
    if (uri == null || uri.host.isEmpty) {
      throw const RulesLinkException(kRulesLinkDamaged);
    }
    return RulesLinkAddress(uri);
  }
  if (!isLink) {
    throw const RulesLinkException(kRulesLinkDamaged);
  }
  return RulesLinkInline(_decodeInline(payload));
}

String _decodeInline(String payload) {
  // Порядок — норма контракта: убрать пробелы и переносы (мусор мессенджеров),
  // привести к алфавиту base64url, срезать `=`; затем raw deflate, zlib,
  // несжатый JSON — что первым даст JSON-объект.
  var s = payload
      .replaceAll(RegExp(r'\s'), '')
      .replaceAll('+', '-')
      .replaceAll('/', '_')
      .replaceAll('=', '');
  final pad = (4 - s.length % 4) % 4;
  if (pad == 3) throw const RulesLinkException(kRulesLinkDamaged);
  s += '=' * pad;
  final Uint8List bytes;
  try {
    bytes = base64Url.decode(s);
  } on FormatException {
    throw const RulesLinkException(kRulesLinkDamaged);
  }
  if (bytes.isEmpty) throw const RulesLinkException(kRulesLinkDamaged);
  final candidates = <List<int> Function()>[
    () => _inflateCapped(bytes, raw: true),
    () => _inflateCapped(bytes, raw: false),
    () => bytes,
  ];
  var tooLarge = false;
  for (final c in candidates) {
    final List<int> out;
    try {
      out = c();
    } on RulesLinkException {
      tooLarge = true; // больше предела; другой вариант ещё может подойти
      continue;
    } catch (_) {
      continue;
    }
    if (out.length > kRulesLinkMaxDownloadBytes) {
      tooLarge = true;
      continue;
    }
    try {
      final text = utf8.decode(out);
      if (text.trimLeft().startsWith('{')) return text;
    } on FormatException {
      // следующий вариант
    }
  }
  throw RulesLinkException(tooLarge ? kRulesLinkTooLarge : kRulesLinkDamaged);
}

/// Распаковка с пределом [kRulesLinkMaxDownloadBytes] (норма контракта:
/// распакованные данные ограничены, как файл): поток режется, как только
/// предел пройден, — короткая ссылка не раздует память.
List<int> _inflateCapped(Uint8List bytes, {required bool raw}) {
  final sink = _CappedSink(kRulesLinkMaxDownloadBytes);
  final conv = ZLibDecoder(raw: raw).startChunkedConversion(sink);
  conv
    ..add(bytes)
    ..close();
  return sink.bytes.takeBytes();
}

class _CappedSink implements Sink<List<int>> {
  _CappedSink(this.cap);
  final int cap;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    bytes.add(data);
    if (bytes.length > cap) throw const RulesLinkException(kRulesLinkTooLarge);
  }

  @override
  void close() {}
}

/// Скачивание файла правил по адресу с ходом загрузки и отменой.
///
/// [onProgress] получает принятые байты и полный размер (null — сервер его
/// не назвал). Отмена — [RulesDownload.cancel]: [result] завершается
/// `null`. Ошибка сети/HTTP — [RulesLinkException] с текстом без перевода.
class RulesDownload {
  RulesDownload(this.uri, {http.Client? client, this.onProgress})
      : _client = client ?? http.Client();

  final Uri uri;
  final void Function(int received, int? total)? onProgress;
  final http.Client _client;
  bool _cancelled = false;
  final _done = Completer<String?>();

  /// Текст файла; `null` — отменено.
  Future<String?> get result => _done.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _client.close();
    if (!_done.isCompleted) _done.complete(null);
  }

  /// Запускает скачивание; повторный вызов не нужен.
  Future<String?> start() {
    unawaited(_run());
    return result;
  }

  Future<void> _run() async {
    try {
      // Переадресации — вручную: контракт запрещает уход на не-https.
      var target = uri;
      http.StreamedResponse resp;
      for (var hop = 0;; hop++) {
        final req = http.Request('GET', target)..followRedirects = false;
        resp = await _client.send(req).timeout(kRulesLinkDownloadTimeout);
        final location = resp.headers['location'];
        if (!resp.isRedirect && !(resp.statusCode >= 300 &&
                resp.statusCode < 400 &&
                location != null)) {
          break;
        }
        if (_cancelled) return;
        if (location == null || hop >= 5) {
          throw RulesLinkException('HTTP ${resp.statusCode}');
        }
        target = target.resolve(location);
        if (target.scheme.toLowerCase() != 'https') {
          throw const RulesLinkException(kRulesLinkHttpsOnly);
        }
      }
      if (resp.statusCode != 200) {
        throw RulesLinkException('HTTP ${resp.statusCode}');
      }
      final total = resp.contentLength;
      if (total != null && total > kRulesLinkMaxDownloadBytes) {
        throw const RulesLinkException(kRulesLinkTooLarge);
      }
      final buf = BytesBuilder(copy: false);
      await for (final chunk
          in resp.stream.timeout(kRulesLinkDownloadTimeout)) {
        if (_cancelled) return;
        buf.add(chunk);
        if (buf.length > kRulesLinkMaxDownloadBytes) {
          throw const RulesLinkException(kRulesLinkTooLarge);
        }
        onProgress?.call(buf.length, total);
      }
      if (_cancelled) return;
      final String text;
      try {
        text = utf8.decode(buf.takeBytes());
      } on FormatException {
        throw const RulesLinkException(
            'Not a valid JSON file. Make sure you picked a LxBox rules file.');
      }
      if (!_done.isCompleted) _done.complete(text);
    } catch (e) {
      if (_cancelled || _done.isCompleted) return;
      _client.close();
      _done.completeError(e is RulesLinkException
          ? e
          : RulesLinkException(
              e is TimeoutException ? kRulesLinkTimedOut : e.toString()));
    }
  }
}
