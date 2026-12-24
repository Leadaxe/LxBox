import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../app_log.dart';
import '../l10n/locale_controller.dart';
import '../subscription/user_agent.dart';
import 'ai_level.dart';
import 'model_path.dart';

/// Поставщик моделей с API формата OpenAI.
final class AiProvider {
  const AiProvider({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.groups,
    required this.keyPage,
    required this.limitsPage,
    required this.keySteps,
  });

  final String id;
  final String name;

  /// Адрес, к которому приписывается путь запроса. Из ответа сервера адрес не
  /// берут никогда: туда уходит ключ человека.
  final String baseUrl;

  /// Проверенные нами модели по силе, в каждой группе — в порядке очереди.
  /// Новая модель — новая строка здесь, и больше нигде.
  final Map<AiLevel, List<String>> groups;

  List<String> modelsOf(AiLevel l) => groups[l] ?? const [];

  /// Из чего выбирает человек: группы, где есть хоть одна модель.
  List<AiLevel> get levels => [
        for (final l in AiLevel.values)
          if (modelsOf(l).isNotEmpty) l,
      ];

  /// Выбранная группа или, если в ней пусто, ближайшая ниже.
  AiLevel nearest(AiLevel l) =>
      levels.lastWhere((x) => x.index <= l.index, orElse: () => levels.first);

  /// Кого спрашивать по очереди: с выбранной группы и вниз до конца.
  List<String> queueFrom(AiLevel l) => [
        for (final x in levels.reversed)
          if (x.index <= nearest(l).index) ...modelsOf(x),
      ];

  /// Сила модели, выбранной по имени прежней сборкой; незнакомая — Low.
  AiLevel levelOf(Object? model) => AiLevel.values.firstWhere(
      (l) => modelsOf(l).contains(model),
      orElse: () => AiLevel.low);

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
    groups: {
      AiLevel.medium: ['gemini-3-flash-preview'],
      AiLevel.low: ['gemini-3.5-flash-lite', 'gemini-3.1-flash-lite'],
    },
    keyPage: 'https://aistudio.google.com/apikey',
    limitsPage: 'https://aistudio.google.com/rate-limit',
    keySteps: _googleSteps,
  ),
];

/// Действующий список; тесты подставляют свой.
List<AiProvider> aiProviders = kAiProviders;

/// До какой модели дошла очередь: внутри ответа на одно сообщение продолжает
/// ответившая, к отказавшим не возвращаемся.
class AiModelQueue {
  int at = 0;

  /// Ключ не принят или нет связи: перебирать незачем и соседнему запросу.
  bool stopped = false;
}

/// «Своя модель»: поставщик, ключ человека и сила.
final class AiOwnModel {
  const AiOwnModel({
    required this.provider,
    required this.key,
    this.level = AiLevel.low,
    this.on = true,
  });

  final AiProvider provider;
  final String key;

  /// С какой группы моделей начинать. У промокода своя такая же настройка.
  final AiLevel level;

  List<String> get queue => provider.queueFrom(level);

  /// Чем назваться серверу чата: на весь шаг одно и то же.
  Map<String, Object?> get forServer => {'model': queue.first, 'auto': true};

  /// Отвечает она; `false` — настроена, но включён обычный режим.
  final bool on;

  AiOwnModel turned({required bool on}) =>
      AiOwnModel(provider: provider, key: key, level: level, on: on);

  AiOwnModel withLevel(AiLevel l) =>
      AiOwnModel(provider: provider, key: key, level: l, on: on);

  /// Ключ копируют с пробелами и переводами строк.
  static String cleanKey(String raw) =>
      raw.replaceAll(RegExp('[\\s\u200B-\u200D\u2060\uFEFF]'), '');

  Map<String, Object?> toJson() =>
      {'provider': provider.id, 'key': key, 'level': level.name, 'on': on};

  /// [draft] — черновик: ключ в нём ещё не введён.
  static AiOwnModel? fromJson(Object? j, {bool draft = false}) {
    if (j is! Map) return null;
    final key = j['key'];
    if (key is! String || key.isEmpty && !draft) return null;
    for (final p in aiProviders) {
      if (p.id == j['provider']) {
        return AiOwnModel(
            provider: p,
            key: key,
            level: j['level'] == null
                ? p.levelOf(j['model'])
                : AiLevel.parse(j['level']),
            on: j['on'] == true);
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
    this.silence = const Duration(seconds: 45),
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

  /// Сколько ждать молчащую модель, если за ней есть следующая.
  final Duration silence;

  /// Выполнить запрос сервера. Нет ответа — `status: 0`. Отказавшую
  /// модель сменяет следующая, меняется только имя; отказ — когда отказали все.
  Future<Map<String, Object?>> ask(
    AiOwnModel own,
    Map<String, dynamic> request, {
    bool retry = true,
    String? conversation,
    AiModelQueue? queue,
  }) async {
    final body = request['body'];
    final models = own.queue;
    final place = queue ?? AiModelQueue();
    final generation = _generation;
    for (var i = place.at.clamp(0, models.length - 1);;) {
      final last = i == models.length - 1;
      final r = await _askOne(
          own,
          {
            ...request,
            'body': {if (body is Map) ...body, 'model': models[i]},
          },
          models[i],
          retry,
          conversation,
          limit: last ? null : silence);
      final ok = switch (r.answer['status']) {
        final int s => s >= 200 && s < 300,
        _ => false,
      };
      if (!ok && !r.next) place.stopped = true;
      if (!r.next || place.stopped || generation != _generation) {
        return r.answer;
      }
      // Запросов бывает несколько разом: очередь идёт только вперёд, и
      // отказавших соседнему запросу не спрашивают.
      if (place.at <= i) place.at = i + 1;
      if (place.at >= models.length) return r.answer;
      AppLog.I.info('[ai-chat] model ${models[i]} refused '
          '(${r.answer['status']}), next: ${models[place.at]}');
      i = place.at;
    }
  }

  /// Поможет ли другая модель: лимит, перегрузка, нет такой, не тот запрос.
  /// Негодный ключ не примет ни одна, а из страны, где API недоступен, не
  /// ответит ни одна.
  static bool _another(int status, String body) =>
      status == 429 ||
      status == 404 ||
      status >= 500 ||
      status == 400 && !_aboutKey.hasMatch(body) && !_aboutPlace.hasMatch(body);

  /// Google: `status` отказа по стране — и всего API, и бесплатного лимита.
  static final _aboutPlace =
      RegExp('FAILED_PRECONDITION|location is not supported');

  /// Те же признаки, что у сервера чата.
  static final _aboutKey = RegExp(
      r'UNAUTHENTICATED|API_KEY_INVALID|\b(api|auth)[ _-]?key\b|invalid_api_key',
      caseSensitive: false);

  /// Один запрос одной модели. `next` — стоит спросить следующую.
  Future<({Map<String, Object?> answer, bool next})> _askOne(
    AiOwnModel own,
    Map<String, dynamic> request,
    String model,
    bool retry,
    String? conversation, {
    Duration? limit,
  }) async {
    final id = request['id'];
    final none = (
      answer: <String, Object?>{'id': id, 'status': 0, 'body': null},
      next: false,
    );
    final url = own.endpoint(request['path']);
    if (url == null) {
      AppLog.I.warning('[ai-chat] model: the path of the request is refused');
      return none;
    }
    final ms = request['timeout_ms'];
    final asked = Duration(
        milliseconds: ms is num ? ms.toInt().clamp(1000, 300000) : 120000);
    final wait = limit != null && limit < asked ? limit : asked;
    final body = jsonEncode(request['body']);
    void used(int tokens) => onUsed?.call(model, tokens, conversation);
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
            .timeout(wait - clock.elapsed);
        _lostPath = null;
        _lastTook = clock.elapsed;
        AppLog.I.info('[ai-chat] model $model → ${r.statusCode}, '
            '${clock.elapsedMilliseconds} ms');
        final answer = _body(own, r);
        used(_tokensOf(answer));
        return (
          answer: <String, Object?>{
            'id': id,
            'status': r.statusCode,
            'body': answer,
          },
          next: _another(
              r.statusCode, utf8.decode(r.bodyBytes, allowMalformed: true)),
        );
      } catch (e) {
        if (!_notConnected(client, e)) used(0);
        // Путь — сразу: позже могут выбрать другой сервер. Ждать его незачем.
        _lostPath = generation == _generation && _notConnected(client, e)
            ? _lostPath ?? findPath(own.provider.baseUrl)
            : null;
        // Только вид сбоя: в тексте бывает адрес, а журнал уходит на сервер.
        AppLog.I.warning('[ai-chat] model $model: '
            '${_lostPath == null ? 'no answer' : 'no connection'} '
            '(${e.runtimeType})');
        if (e is TimeoutException ||
            !retry ||
            i >= retryDelays.length ||
            generation != _generation ||
            clock.elapsed + retryDelays[i] >= wait) {
          // Соединение было, а ответа нет: молчит модель, а не сеть.
          return (answer: none.answer, next: _lostPath == null);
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
