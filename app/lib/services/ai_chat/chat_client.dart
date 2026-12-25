import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../app_log.dart';
import '../subscription/user_agent.dart';
import 'link_check.dart';
import 'model_usage.dart';

/// Адрес сервера чата по умолчанию.
const kAiChatServer = String.fromEnvironment(
  'LXBOX_AI_CHAT_URL',
  defaultValue: 'https://chat.lxbox-bot.workers.dev',
);

/// Запасной путь к тому же серверу: ретранслятор на Google. Им идут, когда
/// сервер напрямую не открывается.
const kAiChatRelay = String.fromEnvironment(
  'LXBOX_AI_CHAT_RELAY_URL',
  defaultValue:
      'https://script.google.com/macros/s/AKfycbx0jqB8PVI4izb3htv75MCLlki5M4roSrrJ4jzrtuCyR7h1P-V4CgnHljfgOPqkIIT-/exec',
);

/// Адреса сервера чата: прямой и ретранслятор.
typedef AiChatAddress = ({String server, String relay});

/// Файл с новым адресом: сервер переезжает без выпуска приложения.
const _kAddressUrl = String.fromEnvironment(
  'LXBOX_AI_CHAT_ADDRESS_URL',
  defaultValue:
      'https://raw.githubusercontent.com/Leadaxe/LxBox/main/app/assets/ai_chat.json',
);

/// Версия протокола.
const kAiChatProtocol = 1;

/// Ответ сервера: конверт с `items` или с `error`.
final class AiChatReply {
  const AiChatReply({
    this.items = const [],
    this.done = true,
    this.errorCode,
    this.errorMessage = '',
    this.error = const {},
    this.usedPct,
    this.model,
    this.modelRequests = const [],
    this.check,
    this.ownUsed = const {},
    this.ok = true,
    this.body = const {},
  });

  /// Весь ответ: для опроса.
  final Map<String, dynamic> body;

  final List<Map<String, dynamic>> items;

  /// Модель закончила ход; `false` — ждёт данных или результатов.
  final bool done;
  final String? errorCode;
  final String errorMessage;

  /// Объект ошибки целиком: `retry_at`, `limit`.
  final Map<String, dynamic> error;

  /// Израсходовано лимита кода, %.
  final int? usedPct;

  /// Имя модели, которая ответила; обычный режим его не называет.
  final String? model;

  /// «Своя модель»: запросы, которые телефон шлёт поставщику сам.
  final List<Map<String, dynamic>> modelRequests;

  /// Итог «Проверить»: `ok`, `tools`.
  final Map<String, dynamic>? check;

  /// Модель спрашивал сервер: сколько ушло на этот `seq` всего, по моделям.
  final Map<String, AiUsed> ownUsed;

  /// `false` — ответа не было: нет связи.
  final bool ok;

  /// Та же ошибка со словами сервиса.
  AiChatReply withDetail(String detail) => detail.isEmpty
      ? this
      : AiChatReply(
          items: items,
          done: done,
          errorCode: errorCode,
          errorMessage: errorMessage,
          error: {...error, 'detail': detail},
          usedPct: usedPct,
          model: model,
          modelRequests: modelRequests,
          check: check,
          ownUsed: ownUsed,
          ok: ok);

  DateTime? get retryAt {
    final v = error['retry_at'];
    return v is num
        ? DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000)
        : null;
  }

  /// `null` — это не ответ сервера чата (страница прокси, обрыв).
  static AiChatReply? parse(String body) {
    final Object? j;
    try {
      j = jsonDecode(body);
    } on FormatException {
      return null;
    }
    if (j is! Map<String, dynamic> || j['v'] == null) return null;
    final l = j['limit'];
    final pct = l is Map ? l['used_percent'] : null;
    final e = j['error'];
    final used = pct is num
        ? pct.toInt().clamp(0, 100)
        : e is Map && e['code'] == 'code_limit'
            ? 100
            : null;
    final own = j['own_used'];
    int count(Object? v) => v is num && v > 0 ? v.toInt() : 0;
    final ownUsed = <String, AiUsed>{
      if (own is Map)
        for (final MapEntry(:key, :value) in own.entries)
          if (value is Map)
            '$key': (
              requests: count(value['requests']),
              tokens: count(value['tokens']),
            ),
    };
    if (e is Map<String, dynamic>) {
      final m = e['message'];
      return AiChatReply(
        errorCode: '${e['code']}',
        errorMessage: m is String ? m : '',
        error: e,
        usedPct: used,
        ownUsed: ownUsed,
      );
    }
    final items = j['items'];
    final asks = j['model_requests'];
    final model = j['model'];
    final check = j['check'];
    return AiChatReply(
      items: [
        if (items is List)
          for (final i in items)
            if (i is Map<String, dynamic>) i,
      ],
      done: j['done'] != false,
      usedPct: used,
      model: model is String && model.isNotEmpty ? model : null,
      modelRequests: [
        if (asks is List)
          for (final a in asks)
            if (a is Map<String, dynamic>) a,
      ],
      check: check is Map<String, dynamic> ? check : null,
      body: j,
      ownUsed: ownUsed,
    );
  }
}

/// Вид и текст сбоя связи одной строкой: «ClientException: Connection closed».
String _reason(Object e) {
  final text = '$e'.replaceAll('\n', ' ');
  final all = text.startsWith('${e.runtimeType}') ? text : '${e.runtimeType}: $text';
  return all.length > 200 ? all.substring(0, 200) : all;
}

class _Region {
  bool blocked = false;
}

/// Запросы к серверу чата. `null` вместо ответа — связи нет.
class AiChatClient {
  AiChatClient({
    http.Client Function()? client,
    this.otherPathAfter = const Duration(seconds: 60),
    this.relayRetries = const [Duration(seconds: 2), Duration(seconds: 5)],
    this.stepLimit = const Duration(seconds: 150),
  })  : _newClient = client ??
            (() => IOClient(HttpClient()
              ..connectionTimeout = const Duration(seconds: 15))),
        _region = _Region();

  AiChatClient._of(AiChatClient c)
      : _newClient = c._newClient,
        otherPathAfter = c.otherPathAfter,
        relayRetries = c.relayRetries,
        stepLimit = c.stepLimit,
        _region = c._region;

  /// Для ещё одного разговора: свои запросы и свой путь, о стране известно то
  /// же.
  AiChatClient another() => AiChatClient._of(this);

  final http.Client Function() _newClient;

  /// Ответа на шаг нет столько — он уходит и другим путём, первый не бросаем.
  /// Сервер повтор не считает новым: тот ждёт первый и получает его же ответ.
  final Duration otherPathAfter;

  /// Срок шага, какими бы путями он ни шёл. Ответ не теряется: повтор того же
  /// шага вернёт его готовым.
  final Duration stepLimit;

  /// Остался один ретранслятор (на нём разговор или напрямую «страна не
  /// обслуживается»), а он оборвался: через сколько спросить его снова.
  final List<Duration> relayRetries;

  /// Чем оборвать шаги, которые ещё идут.
  final Set<void Function()> _running = {};

  /// Ответ больше не нужен: оба пути оборвать.
  void cancel() {
    for (final stop in _running.toList()) {
      stop();
    }
  }

  /// Разговор перешёл на ретранслятор: до его конца другого пути нет (решение
  /// владельца, 24.12.2026). Хранится с разговором.
  bool onRelay = false;

  static const _shortTimeout = Duration(seconds: 30);
  static const _pingTimeout = Duration(seconds: 8);

  /// Сервер напрямую ответил, что страну не обслуживает: живой `/health` тогда
  /// ничего не обещает, разговор идёт только через ретранслятор.
  bool get _regionBlocked => _region.blocked;
  final _Region _region;

  /// Дойдёт ли до помощника следующий шаг: оба пути сразу, без модели.
  Future<bool> ping(AiChatAddress at) async {
    final tries = [
      if (!(onRelay || _regionBlocked) || at.relay.isEmpty)
        _alive('${at.server}/health'),
      if (at.relay.isNotEmpty) _alive(at.relay),
    ];
    final done = Completer<bool>();
    var left = tries.length;
    for (final t in tries) {
      unawaited(t.then((ok) {
        left--;
        if (!done.isCompleted && (ok || left == 0)) done.complete(ok);
      }));
    }
    final ok = await done.future;
    AppLog.I.info('[ai-chat] ping → ${ok ? 'ok' : 'no answer'}');
    return ok;
  }

  /// Сколько ждать основной адрес, когда запасной уже ответил.
  static const _directGrace = Duration(seconds: 2);

  /// То же для показа человеку: какой путь ответил и за сколько.
  Future<AiServerProbe> probe(AiChatAddress at) async {
    final direct = '${at.server}/health';
    final clock = Stopwatch()..start();
    Future<Duration?> timed(String url) async =>
        await _alive(url) ? clock.elapsed : null;
    AiServerProbe good(String url, Duration took, {bool backup = false}) =>
        AiServerProbe(ok: true, url: url, took: took, backup: backup);

    final first = _regionBlocked && at.relay.isNotEmpty
        ? Future<Duration?>.value()
        : timed(direct);
    final second =
        at.relay.isEmpty ? Future<Duration?>.value() : timed(at.relay);
    // Основной ответил — он и показан, хотя бы запасной и был быстрее.
    final early = await Future.any([
      first,
      second.then((r) => r == null
          ? first
          : first.timeout(_directGrace, onTimeout: () => null)),
    ]);
    if (early != null) return good(direct, early);
    if (await second case final took?) {
      return good(at.relay, took, backup: true);
    }
    return AiServerProbe(ok: false, url: direct, took: clock.elapsed);
  }

  /// Страница входа в сеть или заглушка провайдера — не ответ.
  Future<bool> _alive(String url) async {
    final client = _newClient();
    try {
      final r = await client.get(Uri.parse(url), headers: {
        'user-agent': resolveAppUserAgent()
      }).timeout(_pingTimeout);
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      return j is Map && j['ok'] == true;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  /// [code] нет — чат включают своей моделью, промокод ей не нужен.
  Future<AiChatReply?> activate(
    AiChatAddress at, {
    required String? code,
    required String token,
    required Map<String, Object?> app,
  }) =>
      _send(at, '/v1/activate',
          jsonEncode({
            'v': kAiChatProtocol,
            if (code == null) 'own_model': true else 'code': code,
            'token': token,
            'app': app,
          }),
          timeout: _shortTimeout);

  Future<AiChatReply?> deactivate(AiChatAddress at, String token) =>
      _send(at, '/v1/deactivate', '{}',
          token: token, timeout: _shortTimeout);

  /// Письма в чат «L×Box»: само письмо, «можно ли писать» и отвязать.
  Future<AiChatReply?> letters(
          AiChatAddress at, String? token, Map<String, Object?> body,
          {Duration direct = _shortTimeout, Duration relay = _shortTimeout}) =>
      _send(at, '/v1/author', jsonEncode(body),
          token: token, timeout: direct, relayTimeout: relay);

  /// Нет ли нового в разговорах; [finish] — какие человек закончил.
  Future<AiChatReply?> poll(AiChatAddress at, String token,
          List<Map<String, Object?>> finish) =>
      _send(
          at,
          '/v1/poll',
          jsonEncode({
            'v': kAiChatProtocol,
            if (finish.isNotEmpty) 'finish': finish,
          }),
          token: token,
          timeout: _shortTimeout);

  /// [limit] — сколько осталось шагу; [repeated] — оборванный шаг повторит
  /// вызывающий, ретранслятор здесь второй раз не спрашивается. [talk] —
  /// запрос разговора на экране: идёт путём [onRelay]; [mark] — его шаг: только
  /// он и ставит [onRelay], а не оценка, жалоба или проверка.
  Future<AiChatReply?> chat(AiChatAddress at, String token, String body,
          {Duration? limit, bool repeated = false,
          bool talk = true, bool mark = true}) =>
      _race(at, '/v1/chat', body, token, limit ?? stepLimit, repeated, talk, talk && mark);

  /// `region` в ошибке — отказал сервис модели, а не сервер чата.
  void _noteRegion(AiChatReply r) => _region.blocked =
      r.errorCode == 'region_unsupported' && r.error['region'] != true;

  /// Шаг разговора. Ретранслятор — сразу, когда напрямую не дошло, или через
  /// [otherPathAfter], когда прямой путь молчит; ответом становится тот, что
  /// пришёл раньше, и отказ тоже. Другой запрос тогда обрывается, опоздавший
  /// ответ никто не прочтёт. После [onRelay] оба запроса — ретранслятором.
  Future<AiChatReply?> _race(
      AiChatAddress at, String path, String body, String token,
      Duration limit, bool repeated, bool talk, bool mark) {
    final done = Completer<AiChatReply?>();
    final open = <http.Client>{};
    final relayOnly = talk && onRelay && at.relay.isNotEmpty;
    AiChatReply? region;
    var left = 0;
    var again = 0;
    var both = false;
    var refused = false; // отказ по стране — и от ретранслятора
    Timer? early;
    Timer? end;
    late final void Function() stop;

    void finish(AiChatReply? r) {
      if (done.isCompleted) return;
      early?.cancel();
      end?.cancel();
      _running.remove(stop);
      done.complete(r);
      for (final c in open.toList()) {
        c.close();
      }
    }

    late final Future<void> Function() other;
    Future<void> go(bool relay) async {
      left++;
      final r = relay
          ? await _relay(at.relay, path, body,
              token: token, timeout: limit, open: open)
          : await _post(at.server, path, body,
              token: token, timeout: limit, open: open);
      left--;
      if (done.isCompleted) return;
      if (!relay && r != null) _noteRegion(r);
      if (r != null && r.errorCode != 'region_unsupported') {
        if (mark && relay) onRelay = true;
        return finish(r);
      }
      region = r ?? region;
      refused = refused || (relay && r != null);
      if (!both && !relayOnly) return other();
      if (left > 0) return;
      // Не дошло ни туда, ни сюда — или отказал и ретранслятор.
      if (!relayOnly && region == null || refused || at.relay.isEmpty) {
        return finish(region);
      }
      // Ретранслятор мог оборваться и случайно: одного раза для отказа мало.
      if (relayOnly && repeated || again == relayRetries.length) {
        return finish(region);
      }
      await Future<void>.delayed(relayRetries[again++]);
      if (!done.isCompleted) await go(true);
    }

    other = () async {
      both = true;
      early?.cancel();
      if (at.relay.isNotEmpty) return go(true);
      if (left == 0) finish(region);
    };
    stop = () => finish(null);
    _running.add(stop);
    if (at.relay.isNotEmpty) {
      early = Timer(otherPathAfter, () {
        if (!both && !done.isCompleted) {
          AppLog.I.info('[ai-chat] $path: no answer in '
              '${otherPathAfter.inSeconds} s, asking by the relay too');
          unawaited(other());
        }
      });
    }
    // Срок у шага один, кто бы ни молчал.
    end = Timer(limit, () => finish(null));
    unawaited(go(relayOnly));
    return done.future;
  }

  /// Сначала напрямую; через ретранслятор — если не дошло или сервер не
  /// обслуживает страну, откуда пришёл запрос. Остальные ошибки сервера
  /// окончательны: другим путём ответ был бы тем же.
  Future<AiChatReply?> _send(
    AiChatAddress at,
    String path,
    String body, {
    String? token,
    required Duration timeout,
    Duration? relayTimeout,
  }) async {
    AiChatReply? last;
    for (final relay in const [false, true]) {
      if (relay && at.relay.isEmpty) continue;
      final r = relay
          ? await _relay(at.relay, path, body,
              token: token, timeout: relayTimeout ?? timeout)
          : await _post(at.server, path, body,
              token: token, timeout: timeout);
      if (!relay && r != null) _noteRegion(r);
      if (r != null && r.errorCode != 'region_unsupported') {
        return r;
      }
      last = r ?? last;
    }
    return last;
  }

  /// Тот же запрос через ретранслятор: токен едет в теле, код ответа сервера —
  /// в `status`. Google отдаёт ответ перенаправлением, за которым клиент Dart
  /// после POST сам не идёт.
  Future<AiChatReply?> _relay(
    String relay,
    String path,
    String body, {
    String? token,
    required Duration timeout,
    Set<http.Client>? open,
  }) async {
    final client = _newClient();
    open?.add(client);
    final clock = Stopwatch()..start();
    try {
      final text = await () async {
        final post = http.Request('POST', Uri.parse(relay))
          ..followRedirects = false
          ..headers['content-type'] = 'application/json'
          ..headers['user-agent'] = resolveAppUserAgent()
          ..body = jsonEncode({
            'path': path,
            'token': ?token,
            'body': jsonDecode(body),
          });
        final sent = await client.send(post);
        final to = sent.headers['location'];
        final answer = await http.Response.fromStream(sent);
        if (sent.statusCode < 300 || sent.statusCode > 399 || to == null) {
          return utf8.decode(answer.bodyBytes);
        }
        final next = Uri.parse(relay).resolve(to);
        if (next.scheme != 'https') throw const FormatException('redirect');
        return utf8.decode((await client.get(next)).bodyBytes);
      }()
          .timeout(timeout);
      final j = jsonDecode(text);
      final reply = j is Map && j['body'] is Map
          ? AiChatReply.parse(jsonEncode(j['body']))
          : null;
      AppLog.I.info('[ai-chat] relay $path → ${j is Map ? j['status'] : '?'}'
          '${reply?.errorCode == null ? '' : ' ${reply!.errorCode}'}'
          ', ${clock.elapsedMilliseconds} ms');
      return reply;
    } catch (e) {
      AppLog.I.warning('[ai-chat] relay $path: no answer (${_reason(e)})'
          ', ${clock.elapsedMilliseconds} ms');
      return null;
    } finally {
      open?.remove(client);
      client.close();
    }
  }

  Future<AiChatReply?> _post(
    String server,
    String path,
    String body, {
    String? token,
    required Duration timeout,
    Set<http.Client>? open,
  }) async {
    final client = _newClient();
    open?.add(client);
    final clock = Stopwatch()..start();
    try {
      final r = await client
          .post(
            Uri.parse('$server$path'),
            headers: {
              'content-type': 'application/json',
              'user-agent': resolveAppUserAgent(),
              if (token != null) 'authorization': 'Bearer $token',
            },
            body: body,
          )
          .timeout(timeout);
      final reply = AiChatReply.parse(utf8.decode(r.bodyBytes));
      AppLog.I.info('[ai-chat] server $path → ${r.statusCode}'
          '${reply?.errorCode == null ? '' : ' ${reply!.errorCode}'}'
          ', ${clock.elapsedMilliseconds} ms');
      return reply;
    } catch (e) {
      AppLog.I.warning('[ai-chat] server $path: no answer (${_reason(e)})'
          ', ${clock.elapsedMilliseconds} ms');
      return null;
    } finally {
      open?.remove(client);
      client.close();
    }
  }

  /// Свежие адреса с GitHub; `null` — файла нет, он пуст или нет связи.
  Future<({String? server, String? relay})?> fetchAddress() async {
    final client = _newClient();
    try {
      final r = await client.get(Uri.parse(_kAddressUrl), headers: {
        'user-agent': resolveAppUserAgent()
      }).timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(r.body);
      if (j is! Map) return null;
      return (server: _https(j['server']), relay: _https(j['relay']));
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  static String? _https(Object? s) {
    if (s is! String) return null;
    final u = Uri.tryParse(s);
    if (u == null || u.scheme != 'https' || u.host.isEmpty) return null;
    return s.replaceFirst(RegExp(r'/+$'), '');
  }
}
