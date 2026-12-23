import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../app_log.dart';
import '../l10n/locale_controller.dart';
import '../subscription/user_agent.dart';
import 'model_path.dart';

/// Поставщик моделей с API формата OpenAI.
final class AiProvider {
  const AiProvider({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.models,
    required this.keyPage,
    required this.limitsPage,
    required this.keySteps,
  });

  final String id;
  final String name;

  /// Адрес, к которому приписывается путь запроса. Из ответа сервера адрес не
  /// берут никогда: туда уходит ключ человека.
  final String baseUrl;

  /// Проверенные нами модели; первая — по умолчанию.
  final List<String> models;

  /// Страница, где человек получает ключ.
  final String keyPage;

  /// Страница, где видны лимиты ключа.
  final String limitsPage;
  final List<String> Function() keySteps;
}

List<String> _googleSteps() => [
      getLocalText.s("Open Google AI Studio with the button below. You need a Google account."),
      getLocalText.s("Tap Create API key. If it asks for a project, choose Create project, any name will do."),
      getLocalText.s("Copy the key (Copy key), come back here and paste it."),
      getLocalText.s("Tap “Check connection”."),
    ];

/// Все поставщики; новый — это ещё одна запись.
const kAiProviders = [
  AiProvider(
    id: 'google',
    name: 'Google',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai/',
    models: [
      'gemini-3.5-flash-lite',
      'gemini-3.1-flash-lite',
    ],
    keyPage: 'https://aistudio.google.com/apikey',
    limitsPage: 'https://aistudio.google.com/rate-limit',
    keySteps: _googleSteps,
  ),
];

/// «Своя модель»: поставщик, ключ человека и имя модели.
final class AiOwnModel {
  const AiOwnModel({
    required this.provider,
    required this.key,
    required this.model,
    this.on = true,
  });

  final AiProvider provider;
  final String key;
  final String model;

  /// Отвечает она; `false` — настроена, но включён обычный режим.
  final bool on;

  AiOwnModel turned({required bool on}) =>
      AiOwnModel(provider: provider, key: key, model: model, on: on);

  AiOwnModel withModel(String id) =>
      AiOwnModel(provider: provider, key: key, model: id, on: on);

  /// Ключ копируют с пробелами и переводами строк.
  static String cleanKey(String raw) =>
      raw.replaceAll(RegExp('[\\s\u200B-\u200D\u2060\uFEFF]'), '');

  Map<String, Object?> toJson() =>
      {'provider': provider.id, 'key': key, 'model': model, 'on': on};

  /// [draft] — черновик: ключ в нём ещё не введён.
  static AiOwnModel? fromJson(Object? j, {bool draft = false}) {
    if (j is! Map) return null;
    final key = j['key'];
    final model = j['model'];
    if (key is! String ||
        key.isEmpty && !draft ||
        model is! String ||
        model.isEmpty) {
      return null;
    }
    for (final p in kAiProviders) {
      if (p.id == j['provider']) {
        return AiOwnModel(
            provider: p, key: key, model: model, on: j['on'] == true);
      }
    }
    return null;
  }

  /// Адрес запроса; `null` — путь не простой относительный. Полный адрес или
  /// `..` увели бы ключ в чужое место.
  Uri? endpoint(Object? path) {
    if (path is! String ||
        !RegExp(r'^[\w-][\w.-]*(/[\w-][\w.-]*)*$').hasMatch(path) ||
        path.contains('..')) {
      return null;
    }
    return Uri.parse('${provider.baseUrl.replaceFirst(RegExp(r'/+$'), '')}/$path');
  }

  static const _minSecret = 8;

  /// Текст без ключа. [parts] — убрать и его куски: в отказе поставщик может
  /// процитировать начало или конец ключа.
  String hideKey(String text, {bool parts = false}) {
    if (key.length < _minSecret) return text;
    var out = text;
    for (final k in {key, Uri.encodeComponent(key), Uri.encodeQueryComponent(key)}) {
      out = out.replaceAll(k, '***');
    }
    if (!parts) return out;
    final pieces = {
      for (var i = 0; i + _minSecret <= key.length; i++)
        key.substring(i, i + _minSecret),
    };
    final b = StringBuffer();
    var i = 0;
    while (i < out.length) {
      var end = i;
      while (end + _minSecret <= out.length &&
          pieces.contains(out.substring(end, end + _minSecret))) {
        end++;
      }
      if (end > i) {
        b.write('***');
        i = end + _minSecret - 1;
      } else {
        b.write(out[i++]);
      }
    }
    return b.toString();
  }
}

/// Клиент, который помнит, было ли соединение: `openUrl` отвечает, когда TLS
/// уже готов. Обрыв до этого — связь, после — молчание модели.
class _ModelClient extends http.BaseClient {
  final _inner = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  bool connected = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await request.finalize().toBytes();
    final out = await _inner.openUrl(request.method, request.url);
    connected = true;
    out
      ..followRedirects = request.followRedirects
      ..contentLength = body.length;
    request.headers.forEach(out.headers.set);
    out.add(body);
    final r = await out.close();
    return http.StreamedResponse(r, r.statusCode,
        contentLength: r.contentLength < 0 ? null : r.contentLength);
  }

  @override
  void close() => _inner.close(force: true);
}

/// Запросы к модели человека с телефона. Ответ — запись для `model_results`.
class AiModelCaller {
  AiModelCaller({
    http.Client Function()? client,
    this.findPath = AiModelPath.find,
    this.retryDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
    ],
  }) : _newClient = client ?? _ModelClient.new;

  final http.Client Function() _newClient;

  /// Запрос дошёл до поставщика: модель, её токены (в ответе не названы — 0) и
  /// разговор, для которого спрашивали.
  void Function(String model, int tokens, String? conversation)? onUsed;

  static int _tokensOf(Object? body) {
    final u = body is Map ? body['usage'] : null;
    int of(String k) => u is Map && u[k] is num ? (u[k] as num).toInt() : 0;
    return of('prompt_tokens') + of('completion_tokens');
  }

  final Future<AiModelPath> Function(String url) findPath;

  /// До поставщика не дошёл последний запрос: каким путём он шёл. `null` —
  /// соединение было, и дело в самой модели.
  Future<AiModelPath>? get lostPath => _lostPath;
  Future<AiModelPath>? _lostPath;

  /// Сколько шёл последний ответ поставщика.
  Duration? get lastTook => _lastTook;
  Duration? _lastTook;

  /// Соединения не было вовсе. Поддельный клиент тестов о соединении не
  /// говорит — там хватает вида ошибки.
  static bool _notConnected(http.Client client, Object e) =>
      client is _ModelClient
          ? !client.connected
          : e is SocketException || e is TlsException;

  /// Обрыв (перезапуск VPN, приложение свернули) — те же байты ещё раз.
  final List<Duration> retryDelays;

  final Set<http.Client> _open = {};
  int _generation = 0;

  /// Бросить начатое: разговора, которому нужен ответ, больше нет.
  void cancel() {
    _generation++;
    for (final c in _open.toList()) {
      c.close();
    }
  }

  /// Выполнить запрос сервера. Нет ответа — `status: 0`.
  Future<Map<String, Object?>> ask(
    AiOwnModel own,
    Map<String, dynamic> request, {
    bool retry = true,
    String? conversation,
  }) async {
    final id = request['id'];
    final none = {'id': id, 'status': 0, 'body': null};
    final url = own.endpoint(request['path']);
    if (url == null) {
      AppLog.I.warning('[ai-chat] model: the path of the request is refused');
      return none;
    }
    final ms = request['timeout_ms'];
    final limit = Duration(
        milliseconds: ms is num ? ms.toInt().clamp(1000, 300000) : 120000);
    final body = jsonEncode(request['body']);
    void used(int tokens) => onUsed?.call(
        switch (request['body']) {
          {'model': final String m} => m,
          _ => own.model,
        },
        tokens,
        conversation);
    final generation = _generation;
    final clock = Stopwatch()..start();
    _lostPath = null;
    _lastTook = null;
    for (var i = 0;; i++) {
      final client = _newClient();
      _open.add(client);
      try {
        final post = http.Request('POST', url)
          ..followRedirects = false // ключ — только по своему адресу
          ..headers['content-type'] = 'application/json'
          ..headers['user-agent'] = resolveAppUserAgent()
          ..headers['authorization'] = 'Bearer ${own.key}'
          ..body = body;
        final r = await () async {
          return http.Response.fromStream(await client.send(post));
        }()
            .timeout(limit - clock.elapsed);
        _lostPath = null;
        _lastTook = clock.elapsed;
        AppLog.I.info('[ai-chat] model ${own.model} → ${r.statusCode}, '
            '${clock.elapsedMilliseconds} ms');
        final answer = _body(own, r);
        used(_tokensOf(answer));
        return {'id': id, 'status': r.statusCode, 'body': answer};
      } catch (e) {
        if (!_notConnected(client, e)) used(0);
        // Путь — сразу: позже могут выбрать другой сервер. Ждать его незачем.
        _lostPath = generation == _generation && _notConnected(client, e)
            ? _lostPath ?? findPath(own.provider.baseUrl)
            : null;
        // Только вид сбоя: в тексте бывает адрес, а журнал уходит на сервер.
        AppLog.I.warning('[ai-chat] model ${own.model}: '
            '${_lostPath == null ? 'no answer' : 'no connection'} '
            '(${e.runtimeType})');
        if (e is TimeoutException ||
            !retry ||
            i >= retryDelays.length ||
            generation != _generation ||
            clock.elapsed + retryDelays[i] >= limit) {
          return none;
        }
      } finally {
        _open.remove(client);
        client.close();
      }
      await Future<void>.delayed(retryDelays[i]);
      if (generation != _generation) return none;
    }
  }

  /// Тело ответа для сервера чата: в отказе поставщик может назвать ключ.
  static Object? _body(AiOwnModel own, http.Response r) {
    if (r.statusCode == 401 || r.statusCode == 403) return null;
    final ok = r.statusCode >= 200 && r.statusCode < 300;
    final text = own.hideKey(utf8.decode(r.bodyBytes, allowMalformed: true),
        parts: !ok);
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }
}
