import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../app_log.dart';
import '../l10n/locale_controller.dart';
import '../subscription/user_agent.dart';
import '../usage_stats/usage_sender.dart'
    show UsagePath, resolveUsagePath, usagePathClient;
import 'ai_level.dart';
import 'model_path.dart';

/// Сервис с API формата OpenAI: заготовка из [kAiProviders] или она же с
/// правками человека.
final class AiProvider {
  const AiProvider({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.groups,
    this.keyPage = '',
    this.limitsPage = '',
    this.keySteps = _noSteps,
    this.keyNote = _noText,
    this.keyButton = _noText,
    this.custom = false,
  });

  final String id;
  final String name;

  /// Адрес, к которому приписывается путь запроса. Из ответа сервера адрес не
  /// берут никогда: туда уходит ключ человека.
  final String baseUrl;

  /// Модели по силе, в каждой группе — в порядке очереди. У заготовки —
  /// проверенные нами: новая модель — новая строка там, и больше нигде.
  final Map<AiLevel, List<String>> groups;

  /// «Свой адрес»: его, как и модели, вписывает человек.
  final bool custom;

  /// Как назвать сервис в чате: у своего адреса имени нет, есть хост.
  String get title {
    if (!custom) return name;
    final u = Uri.tryParse(baseUrl);
    if (u == null || u.host.isEmpty) return name;
    return u.hasPort ? '${u.host}:${u.port}' : u.host;
  }

  /// Чей это ключ: схема, хост и порт. Ключ с другого места сюда не уходит.
  String get place => custom ? '$id ${aiOrigin(baseUrl)}' : id;

  /// Свой адрес внутри заготовки.
  AiProvider at(String url) => custom ? _edited(baseUrl: url) : this;

  AiProvider withModels(Map<AiLevel, List<String>> g) => _edited(groups: {
        for (final l in AiLevel.values)
          if (g[l] case final List<String> m when m.isNotEmpty) l: [...m],
      });

  /// Одна модель — для «Проверить».
  AiProvider only(String model) => _edited(groups: {
        AiLevel.low: [model],
      });

  AiProvider _edited({String? baseUrl, Map<AiLevel, List<String>>? groups}) =>
      AiProvider(
        id: id,
        name: name,
        baseUrl: baseUrl ?? this.baseUrl,
        groups: groups ?? this.groups,
        keyPage: keyPage,
        limitsPage: limitsPage,
        keySteps: keySteps,
        keyNote: keyNote,
        keyButton: keyButton,
        custom: custom,
      );

  /// Заготовка, из которой сделан сервис.
  AiProvider get preset =>
      aiProviders.firstWhere((p) => p.id == id, orElse: () => this);

  /// Те же модели в том же порядке.
  bool sameModels(AiProvider b) => AiLevel.values.every((l) {
        final x = modelsOf(l), y = b.modelsOf(l);
        return x.length == y.length &&
            x.indexed.every((e) => e.$2 == y[e.$1]);
      });

  bool same(AiProvider b) =>
      id == b.id && baseUrl == b.baseUrl && sameModels(b);

  List<String> modelsOf(AiLevel l) => groups[l] ?? const [];

  /// Из чего выбирает человек: группы, где есть хоть одна модель.
  List<AiLevel> get levels => [
        for (final l in AiLevel.values)
          if (modelsOf(l).isNotEmpty) l,
      ];

  /// Выбранная группа или, если в ней пусто, ближайшая ниже.
  AiLevel nearest(AiLevel l) =>
      levels.lastWhere((x) => x.index <= l.index,
          orElse: () => levels.isEmpty ? l : levels.first);

  /// Кого спрашивать по очереди: с выбранной группы и вниз до конца. Одну и ту
  /// же модель дважды не спрашивают.
  List<String> queueFrom(AiLevel l) => {
        for (final x in levels.reversed)
          if (x.index <= nearest(l).index) ...modelsOf(x),
      }.toList();

  /// Сила модели, выбранной по имени прежней сборкой; незнакомая — Low.
  AiLevel levelOf(Object? model) => AiLevel.values.firstWhere(
      (l) => modelsOf(l).contains(model),
      orElse: () => AiLevel.low);

  /// Страница, где человек получает ключ.
  final String keyPage;

  /// Страница, где видны лимиты ключа.
  final String limitsPage;
  final List<String> Function() keySteps;

  /// Приписка под шагами и надпись на кнопке страницы ключа.
  final String Function() keyNote;
  final String Function() keyButton;
}

List<String> _noSteps() => const [];
String _noText() => '';

/// Схема, хост и порт адреса; пусто — адрес не введён или не годится.
String aiOrigin(String url) {
  final u = Uri.tryParse(url);
  return u == null || !u.isScheme('http') && !u.isScheme('https') || u.host.isEmpty
      ? ''
      : u.origin;
}

/// Введённый адрес API: без пробелов, косых черт на конце и хвостов, с
/// которыми его копируют из документации. `null` — это не адрес или он без
/// шифрования: `http://` нельзя, ключ и разговор ушли бы открыто.
String? aiCleanUrl(String raw) {
  var s = raw.replaceAll(RegExp('[\u200B-\u200D\u2060\uFEFF]'), '').trim();
  if (s.isEmpty || s.contains(RegExp(r'\s'))) return null;
  if (!s.contains('://')) {
    // Без схемы одно слово — это не адрес, а недописанное.
    if (!s.contains(RegExp('[.:]'))) return null;
    s = 'https://$s';
  }
  final u = Uri.tryParse(s);
  if (u == null ||
      !u.isScheme('https') ||
      aiOrigin(s).isEmpty ||
      u.userInfo.isNotEmpty) {
    return null;
  }
  var path = u.path;
  for (var was = ''; was != path;) {
    was = path;
    path = path.replaceFirst(RegExp(r'(/+|/chat/completions|/models)$'), '');
  }
  return '${u.origin}$path';
}

/// Адрес без шифрования.
bool aiIsPlainHttp(String url) =>
    url.trim().toLowerCase().startsWith('http://');

/// Имя модели, которое примет сервер чата.
bool aiModelNameOk(String name) =>
    RegExp(r'^[A-Za-z0-9_.:/@~+-]{1,120}$').hasMatch(name);

List<String> _googleSteps() => [
      getLocalText.s("Open Google AI Studio with the button below. You need a Google account."),
      getLocalText.s("Tap Create API key. If it asks for a project, choose Create project, any name will do."),
      getLocalText.s("Copy the key (Copy key), come back here and paste it."),
      getLocalText.s("Tap “Check connection”."),
    ];

String _googleNote() =>
    getLocalText.s("You do not need to set up payment (Set up billing).");
String _googleButton() => getLocalText.s("Open Google AI Studio");

/// Все сервисы; новый — это ещё одна запись.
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
    keyNote: _googleNote,
    keyButton: _googleButton,
  ),
  AiProvider(
    id: 'custom',
    name: '',
    baseUrl: '',
    groups: {},
    custom: true,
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
    this.viaServer = false,
  });

  final AiProvider provider;
  final String key;

  /// С какой группы моделей начинать. У промокода своя такая же настройка.
  final AiLevel level;

  List<String> get queue => provider.queueFrom(level);

  /// Чем назваться серверу чата: на весь шаг одно и то же.
  /// С галкой — и всё, чтобы сервер спросил сам: ключ нужен в каждом запросе,
  /// сервер его не помнит.
  Map<String, Object?> get forServer => {
        'model': queue.first,
        'auto': true,
        if (serverAsks) ...{
          'via': 'server',
          'service': serverService!.id,
          'models': queue,
          'key': key,
        },
      };

  /// Отвечает она; `false` — настроена, но включён обычный режим.
  final bool on;

  /// «Ходить через сервер L×Box»: сервис всегда спрашивает сервер, и ключ
  /// проходит через него; телефон сам не пробует. Без этого ключ с телефона
  /// уходит только сервису.
  final bool viaServer;

  /// Кого сервер умеет спрашивать: список в его коде, адрес в запросе он не
  /// принимает. Вписанный адрес узнаётся точным совпадением, похожий — свой.
  static const _serverAsks = {
    'https://api.openai.com/v1': (id: 'openai', name: 'OpenAI'),
    'https://openrouter.ai/api/v1': (id: 'openrouter', name: 'OpenRouter'),
    'https://api.deepseek.com': (id: 'deepseek', name: 'DeepSeek'),
    'https://api.deepseek.com/v1': (id: 'deepseek', name: 'DeepSeek'),
  };

  ({String id, String name})? get serverService => provider.id == 'google'
      ? (id: 'google', name: provider.name)
      : provider.custom
          ? _serverAsks[aiCleanUrl(provider.baseUrl)]
          : null;

  bool get canViaServer => serverService != null;

  /// Модель спрашивает сервер, а не телефон.
  bool get serverAsks => viaServer && canViaServer;

  AiOwnModel withVia(bool v) => AiOwnModel(
      provider: provider, key: key, level: level, on: on, viaServer: v);

  AiOwnModel turned({required bool on}) => AiOwnModel(
      provider: provider, key: key, level: level, on: on, viaServer: viaServer);

  AiOwnModel withLevel(AiLevel l) =>
      AiOwnModel(
          provider: provider, key: key, level: l, on: on, viaServer: viaServer);

  AiOwnModel withProvider(AiProvider p) =>
      AiOwnModel(
          provider: p, key: key, level: level, on: on, viaServer: viaServer);

  /// Своему адресу ключ не обязателен: модель в домашней сети живёт без него.
  /// Сервер L×Box спрашивает только известные сервисы, а им ключ нужен.
  bool get needsKey => !provider.custom || serverAsks;

  /// Есть всё, чтобы спрашивать: адрес, ключ, если он нужен, и хотя бы одна
  /// модель Low.
  bool get complete =>
      (key.isNotEmpty || !needsKey) &&
      aiOrigin(provider.baseUrl).isNotEmpty &&
      !(provider.custom && aiIsPlainHttp(provider.baseUrl)) &&
      provider.modelsOf(AiLevel.low).isNotEmpty;

  /// Человек ещё ничего не ввёл.
  bool get blank => key.isEmpty && provider.same(provider.preset);

  /// Ключ копируют с пробелами и переводами строк.
  static String cleanKey(String raw) =>
      raw.replaceAll(RegExp('[\\s\u200B-\u200D\u2060\uFEFF]'), '');

  Map<String, Object?> toJson() => {
        'provider': provider.id,
        if (provider.custom) 'url': provider.baseUrl,
        // Нетронутые модели не пишутся: новая версия даст свои.
        if (!provider.sameModels(provider.preset))
          'models': {
            for (final l in provider.levels) l.name: provider.modelsOf(l),
          },
        'key': key,
        'level': level.name,
        'on': on,
        if (viaServer) 'via_server': true,
      };

  static AiProvider _provider(AiProvider p, Map<Object?, Object?> j) {
    final url = j['url'], models = j['models'];
    return (url is String ? p.at(url) : p).withModels(models is Map
        ? {
            for (final l in AiLevel.values)
              if (models[l.name] case final List<Object?> m)
                l: [
                  for (final x in m)
                    if (x is String && aiModelNameOk(x)) x,
                ],
          }
        : p.groups);
  }

  /// [draft] — черновик: ключ в нём ещё не введён.
  static AiOwnModel? fromJson(Object? j, {bool draft = false}) {
    if (j is! Map) return null;
    final key = j['key'];
    if (key is! String) return null;
    for (final p in aiProviders) {
      if (p.id == j['provider']) {
        final own = AiOwnModel(
            provider: _provider(p, j),
            key: key,
            level: j['level'] == null
                ? p.levelOf(j['model'])
                : AiLevel.parse(j['level']),
            on: j['on'] == true,
            viaServer: j['via_server'] == true);
        return draft || own.complete ? own : null;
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

  /// Без ключа заголовка нет: пустой сервис может и отвергнуть.
  Map<String, String> get _auth =>
      key.isEmpty ? const {} : {'authorization': 'Bearer $key'};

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

/// Путь к модели через собственный прокси приложения; `null` — обычным
/// трафиком. В режиме Proxy туннеля нет, и запрос приложения шёл бы мимо VPN,
/// хотя человек включил его и ради модели. Прокси только SOCKS клиент не умеет,
/// модель на самом телефоне или в домашней сети ([_atHome]) через сервер не
/// открыть.
Future<UsagePath?> aiModelProxy(Uri url) async {
  if (_atHome(url.host)) return null;
  try {
    final path =
        await aiOwnProxyPath().timeout(const Duration(seconds: 3));
    return path != null && path.viaProxy ? path : null;
  } catch (e) {
    AppLog.I.warning('[ai-chat] path to the model: ${e.runtimeType}');
    return null;
  }
}

/// Адрес самого телефона или домашней сети: частный, link-local, имя без точки
/// или `.local`.
bool _atHome(String host) {
  final name = host.toLowerCase();
  final ip = InternetAddress.tryParse(name);
  if (ip == null) return !name.contains('.') || name.endsWith('.local');
  if (ip.isLoopback || ip.isLinkLocal) return true;
  final b = ip.rawAddress;
  if (b.length == 16) {
    // IPv4 внутри IPv6 (::ffff:192.168.1.5).
    final mapped = b.take(10).every((x) => x == 0) && b[10] == 255 && b[11] == 255;
    return mapped
        ? _atHome(b.skip(12).join('.'))
        : b[0] & 0xfe == 0xfc; // fc00::/7
  }
  return b[0] == 10 ||
      b[0] == 172 && b[1] & 0xf0 == 16 ||
      b[0] == 192 && b[1] == 168;
}

/// Путь, как у статистики и загрузки подписок. Подмена — для тестов.
@visibleForTesting
Future<UsagePath?> Function() aiOwnProxyPath = _ownProxyPath;
Future<UsagePath?> _ownProxyPath() => resolveUsagePath(true);

/// Клиент, который помнит, было ли соединение: `openUrl` отвечает, когда TLS
/// уже готов. Обрыв до этого — связь, после — молчание модели.
class _ModelClient extends http.BaseClient {
  HttpClient? _inner;
  bool _closed = false;
  bool connected = false;

  Future<HttpClient> _open(Uri url) async {
    if (_inner case final c?) return c;
    final path = await aiModelProxy(url);
    // Пока узнавали путь, запрос бросили.
    if (_closed) throw http.ClientException('closed');
    return _inner ??= usagePathClient(path ?? const UsagePath.plain())
      ..connectionTimeout = const Duration(seconds: 15);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await request.finalize().toBytes();
    final client = await _open(request.url);
    final out = await client.openUrl(request.method, request.url);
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
  void close() {
    _closed = true;
    _inner?.close(force: true);
  }
}

/// Запросы к модели человека с телефона. Ответ — запись для `model_results`.
class AiModelCaller {
  AiModelCaller({
    http.Client Function()? client,
    AiFindPath? findPath,
    this.retryDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
    ],
    this.silence = const Duration(seconds: 45),
  })  : _newClient = client ?? _ModelClient.new,
        findPath = findPath ?? AiModelPath.ofModel,
        findServerPath = findPath ?? AiModelPath.find;

  final http.Client Function() _newClient;

  /// Запрос дошёл до поставщика: модель, её токены (в ответе не названы — 0) и
  /// разговор, для которого спрашивали.
  void Function(String model, int tokens, String? conversation)? onUsed;

  static int _tokensOf(Object? body) {
    final u = body is Map ? body['usage'] : null;
    int of(String k) => u is Map && u[k] is num ? (u[k] as num).toInt() : 0;
    return of('prompt_tokens') + of('completion_tokens');
  }

  final AiFindPath findPath;

  /// Каким путём приложение идёт к серверу чата: он не через свой прокси.
  final AiFindPath findServerPath;

  /// До поставщика не дошёл последний запрос: каким путём он шёл. `null` —
  /// соединение было, и дело в самой модели.
  Future<AiModelPath>? get lostPath => _lostPath;
  Future<AiModelPath>? _lostPath;

  /// Последний ответ поставщика — отказ по стране.
  bool get placeRefused => _placePath != null;

  /// Последний ответ — отказ по стране: каким путём шёл запрос.
  Future<AiModelPath>? get placePath => _placePath;
  Future<AiModelPath>? _placePath;

  /// Кого спрашивали последней.
  String get lastModel => _lastModel;
  String _lastModel = '';

  /// Сколько шёл последний ответ поставщика.
  Duration? get lastTook => _lastTook;
  Duration? _lastTook;

  /// Чем сервис объяснил последний отказ 401 или 403: тело такого ответа серверу
  /// чата не уходит, слова видит только человек. Ключ в них скрыт.
  String get lastWords => _lastWords;
  String _lastWords = '';

  static String _wordsOf(AiOwnModel own, http.Response r) {
    final text = own
        .hideKey(utf8.decode(r.bodyBytes, allowMalformed: true), parts: true);
    Object? j;
    try {
      j = jsonDecode(text);
    } on FormatException {
      return ''; // страница прокси
    }
    if (j is List && j.isNotEmpty) j = j.first;
    final e = j is Map ? j['error'] ?? j : null;
    final m = e is Map ? e['message'] : e;
    if (m is! String) return '';
    final s = m.trim();
    return s.length > 300 ? '${s.substring(0, 300)}…' : s;
  }

  /// Тело запроса для [model]. Глубина раздумий и подпись мыслей у вызовов
  /// (`extra_content`) — только для Gemini: без подписи он отказывает, а чужой
  /// сервис может отказать на самих полях.
  static Map<Object?, Object?> _bodyFor(Object? body, String model) {
    final out = <Object?, Object?>{if (body is Map) ...body, 'model': model};
    if (model.startsWith('gemini-')) return out;
    out.remove('reasoning_effort');
    if (out['messages'] case final List messages) {
      out['messages'] = [
        for (final m in messages)
          if (m is Map && m['tool_calls'] is List)
            {
              ...m,
              'tool_calls': [
                for (final c in m['tool_calls'] as List)
                  c is Map ? ({...c}..remove('extra_content')) : c,
              ],
            }
          else
            m,
      ];
    }
    return out;
  }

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
            'body': _bodyFor(body, models[i]),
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
  /// У своего адреса 402 и 403 бывают и об одной модели: её нет в тарифе.
  static bool _another(int status, String body, bool custom) =>
      status == 429 ||
      custom &&
              (status == 402 || status == 403) &&
              !_aboutPlace.hasMatch(body) ||
      status == 404 ||
      status >= 500 ||
      status == 400 && !_aboutKey.hasMatch(body) && !_aboutPlace.hasMatch(body);

  /// Google: `status` отказа по стране — и всего API, и бесплатного лимита.
  static final _aboutPlace =
      RegExp('FAILED_PRECONDITION|location is not supported'
          // OpenAI и те, кто отвечает как он.
          '|unsupported_country_region_territory'
          '|country, region, or territory not supported',
          caseSensitive: false);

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
    _lostPath = _placePath = null;
    _lastTook = null;
    _lastWords = '';
    _lastModel = model;
    for (var i = 0;; i++) {
      final from = DateTime.now();
      final client = _newClient();
      _open.add(client);
      try {
        final post = http.Request('POST', url)
          ..followRedirects = false // ключ — только по своему адресу
          ..headers['content-type'] = 'application/json'
          ..headers['user-agent'] = resolveAppUserAgent()
          ..headers.addAll(own._auth)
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
        if (r.statusCode == 401 || r.statusCode == 403) {
          _lastWords = _wordsOf(own, r);
        }
        used(_tokensOf(answer));
        final words = utf8.decode(r.bodyBytes, allowMalformed: true);
        if (r.statusCode >= 400 && _aboutPlace.hasMatch(words)) {
          _placePath = findPath(own.provider.baseUrl,
              (from: from, to: DateTime.now(), lost: false));
        }
        return (
          answer: <String, Object?>{
            'id': id,
            'status': r.statusCode,
            'body': answer,
          },
          next: _another(r.statusCode, words, own.provider.custom),
        );
      } catch (e) {
        if (!_notConnected(client, e)) used(0);
        // Путь — сразу: позже могут выбрать другой сервер. Ждать его незачем.
        _lostPath = generation == _generation && _notConnected(client, e)
            ? _lostPath ??
                findPath(
                    own.provider.baseUrl, (from: from, to: DateTime.now(), lost: true))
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

/// Модель из списка сервиса. [tools] — умеет ли вызывать функции; `null` —
/// сервис об этом не говорит. [small] — окно меньше, чем нужно чату.
typedef AiListedModel = ({String name, bool? tools, bool small});

/// Столько токенов занимает длинный разговор с запасом.
const kAiModelWindow = 128000;

/// Ответ на запрос списка. [url] — адрес, по которому он нашёлся: бывает, что
/// в адресе не хватает `/v1`. [refused] — ключ не принят.
typedef AiModelList = ({List<AiListedModel> models, String url, bool refused});

/// `GET {адрес}/models` с ключом человека. Только на его адрес: за
/// перенаправлением не идёт.
Future<AiModelList> aiListModels(
  AiOwnModel own, {
  http.Client Function()? client,
  Duration limit = const Duration(seconds: 20),
}) async {
  final base = own.provider.baseUrl;
  final origin = aiOrigin(base);
  final none = (models: const <AiListedModel>[], url: base, refused: false);
  final refused = (models: const <AiListedModel>[], url: base, refused: true);
  var guessed = none;
  if (origin.isEmpty || own.key.isEmpty && own.needsKey) return none;
  final c = (client ?? _ModelClient.new)();
  final clock = Stopwatch()..start();
  try {
    for (final url in {
      base,
      if (own.provider.custom) ...['$origin/v1', '$origin/v1beta/openai'],
    }) {
      final get = http.Request(
          'GET', Uri.parse('${url.replaceFirst(RegExp(r'/+$'), '')}/models'))
        ..followRedirects = false
        ..headers['user-agent'] = resolveAppUserAgent()
        ..headers.addAll(own._auth);
      final r = await () async {
        return http.Response.fromStream(await c.send(get));
      }()
          .timeout(limit - clock.elapsed);
      AppLog.I.info('[ai-chat] list of models → ${r.statusCode}, '
          '${clock.elapsedMilliseconds} ms');
      // Google на негодный ключ отвечает 400.
      final key = r.statusCode == 401 ||
          r.statusCode == 403 ||
          r.statusCode == 400 &&
              AiModelCaller._aboutKey
                  .hasMatch(utf8.decode(r.bodyBytes, allowMalformed: true));
      if (key && url == base) return refused;
      // Угаданный путь мог оказаться другим API: родной Google на /v1 отвечает
      // 401 и на верный ключ. Ищем дальше.
      if (key) guessed = refused;
      if (r.statusCode == 200) {
        final models = _listed(r);
        if (models.isNotEmpty) {
          return (models: models, url: url, refused: false);
        }
      }
      if (url == base && r.statusCode != 404) return none;
    }
    return guessed;
  } catch (e) {
    // Только вид сбоя: в тексте бывает адрес.
    AppLog.I.warning('[ai-chat] list of models: no answer (${e.runtimeType})');
  } finally {
    c.close();
  }
  return none;
}

List<AiListedModel> _listed(http.Response r) {
  final Object? j;
  try {
    j = jsonDecode(utf8.decode(r.bodyBytes));
  } on FormatException {
    return const []; // страница сайта вместо API
  }
  final data = j is Map ? j['data'] : null;
  final out = <String, AiListedModel>{};
  for (final m in data is List ? data : const <Object?>[]) {
    if (m is! Map) continue;
    final id = m['id'];
    if (id is! String) continue;
    final name = id.replaceFirst(RegExp('^models/'), '');
    if (!aiModelNameOk(name)) continue;
    final can = m['supported_parameters'];
    final window = m['context_length'];
    out[name] = (
      name: name,
      tools: can is List ? can.contains('tools') : null,
      small: window is num && window < kAiModelWindow,
    );
  }
  return out.values.toList();
}
