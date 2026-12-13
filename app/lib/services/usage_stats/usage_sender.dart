import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../../models/tunnel_status.dart';
import '../../vpn/box_vpn_client.dart';
import '../settings_storage.dart';
import '../subscription/user_agent.dart';
import 'usage_counters.dart';
import 'usage_identity.dart';
import 'usage_stats_service.dart';

/// Статистика использования, этап 3 — отправка отчёта и удаление данных.
///
/// Без своих фоновых служб и будильников: проверка «пора ли» идёт при
/// событиях, которые у окна уже есть, — открытие, возврат из фона, смена
/// состояния туннеля, — и по одному таймеру окна на ближайший срок. Все сроки
/// («не раньше», случайная задержка) лежат в файле состояния, так что
/// закрытое окно ничего не теряет: проверка случится при следующем открытии.
///
/// Ни ID, ни тело отчёта в журнал приложения не пишутся: журнал уходит в дамп.

/// Адрес сервера статистики.
const kUsageStatsServer = 'https://stats.lxbox-bot.workers.dev';
const kUsageReportPath = '/v1/report';
const kUsageDeletePath = '/v1/delete';

/// Продукт в запросе удаления (как `p` отчёта).
const kUsageProduct = 'm';

const _requestTimeout = Duration(seconds: 20);
const _maxAnswerBytes = 4096;
const _retryNoAnswer = Duration(hours: 1);

/// Путь запроса.
class UsagePath {
  const UsagePath.plain()
      : proxy = null,
        user = null,
        password = null;
  const UsagePath.localProxy(String this.proxy, {this.user, this.password});

  /// `host:port` локального прокси приложения; `null` — обычный трафик
  /// приложения (при поднятом туннеле он идёт в туннель, как любой другой).
  final String? proxy;

  /// Логин и пароль прокси — как есть, без кодирования: строка `PROXY` их
  /// не раскодирует, поэтому они идут через `addProxyCredentials`.
  final String? user;
  final String? password;

  bool get viaProxy => proxy != null;
}

/// Ответ сервера; [code] `null` — ответа не было (сеть, тайм-аут).
class UsageAnswer {
  const UsageAnswer(this.code, [this.body]);
  const UsageAnswer.none()
      : code = null,
        body = null;

  final int? code;
  final String? body;

  Map<String, dynamic>? get json {
    final b = body;
    if (b == null) return null;
    try {
      final j = jsonDecode(b);
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    }
  }

  bool get accepted => code == 200 && json?['ok'] == true;
}

/// `next` ответа: целое 1…7, иначе 1.
int usageNextDays(Map<String, dynamic>? j) {
  final n = j?['next'];
  return n is int && n >= 1 && n <= 7 ? n : 1;
}

/// Новое состояние после ответа на отчёт за период, кончающийся [periodTo].
UsageStatsState applyUsageAnswer(
  UsageStatsState s,
  UsageAnswer a, {
  required DateTime now,
  required String periodTo,
  Random? random,
}) {
  var out = s.copyWith(lastCode: a.code, lastAt: now, delayUntil: null);
  if (a.code == null) {
    return out.copyWith(
        notBefore: now.add(_retryNoAnswer), lastResult: 'no_answer');
  }
  final j = a.json;
  if (j?['stop'] == true) {
    return out
        .turnedOff(now)
        .copyWith(stopped: true, notBefore: null, lastResult: 'stopped');
  }
  final next = Duration(days: usageNextDays(j));
  if (a.accepted) {
    out = out.copyWith(
      floor: periodTo,
      lastSent: now,
      notBefore: now.add(next),
      re: false,
      lastResult: 'accepted',
    );
  } else if (a.code == 400 || a.code == 413) {
    out = out.copyWith(
        floor: periodTo, notBefore: now.add(next), lastResult: 'dropped');
  } else {
    out = out.copyWith(notBefore: now.add(next), lastResult: 'refused');
  }
  final newid = j?['newid'];
  if (newid == 1 || newid == true) {
    out = out.copyWith(id: newUsageId(random), idCreated: now, re: true);
  }
  return out;
}

/// Итог проверки «пора ли».
enum UsageCheck {
  /// Галочка выключена или сервер остановил статистику.
  off,

  /// Ещё не пришёл срок следующей попытки.
  wait,

  /// Нет пути: туннель (локальный прокси) не поднят.
  noPath,

  /// Условия выполнены, идёт случайная задержка.
  delay,

  /// Нет ни одних полных суток — запроса нет.
  noDays,

  /// Попытка сделана.
  sent,

  /// Другая попытка уже идёт.
  busy,
}

/// Итог «Delete my data».
enum UsageDeleteResult { deleted, noId, unreachable, refused }

typedef UsagePost = Future<UsageAnswer> Function(
    UsagePath path, String apiPath, String body);

class UsageSender with WidgetsBindingObserver {
  UsageSender({
    Future<UsageStatsStore?> Function()? store,
    Future<UsagePath?> Function(bool onlyTunnel)? resolvePath,
    Future<List<UsageDay>> Function(UsageStatsState s, DateTime now)? period,
    Future<Map<String, Object?>> Function(
            List<UsageDay> days, String id, bool re, DateTime now)?
        report,
    UsagePost? post,
    DateTime Function()? clock,
    Random? random,
    this.checkOnChange = true,
  })  : _store = store ?? UsageStatsStore.locate,
        _resolvePath = resolvePath ?? resolveUsagePath,
        _period = period ?? _readPeriod,
        _report = report ?? _buildReport,
        _post = post ?? postUsage,
        _clock = clock ?? DateTime.now,
        _random = random ?? Random.secure();

  static final UsageSender I = UsageSender();

  final Future<UsageStatsStore?> Function() _store;
  final Future<UsagePath?> Function(bool onlyTunnel) _resolvePath;
  final Future<List<UsageDay>> Function(UsageStatsState s, DateTime now)
      _period;
  final Future<Map<String, Object?>> Function(
      List<UsageDay> days, String id, bool re, DateTime now) _report;
  final UsagePost _post;
  final DateTime Function() _clock;
  final Random _random;

  /// Смена галочки сразу запускает проверку (тесты зовут её сами).
  final bool checkOnChange;

  bool _running = false;
  Timer? _timer;
  StreamSubscription<TunnelStatusEvent>? _status;

  /// Окно: проверять при открытии, возврате из фона и смене состояния туннеля.
  void attach() {
    if (_status != null) return;
    WidgetsBinding.instance.addObserver(this);
    _status = BoxVpnClient()
        .onStatusChanged
        .listen((_) => unawaited(check()), onError: (Object _) {});
    unawaited(check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(check());
  }

  Future<UsageStatsState> state() async =>
      await (await _store())?.read() ?? const UsageStatsState();

  /// Проверка «пора ли» и, если пора, одна попытка. [skipDelay] снимает
  /// случайную задержку, [skipWait] — и срок следующей попытки (только Debug
  /// API); остальные условия действуют.
  Future<UsageCheck> check({bool skipDelay = false, bool skipWait = false}) async {
    if (_running) return UsageCheck.busy;
    _running = true;
    try {
      final r = await _check(skipDelay: skipDelay, skipWait: skipWait);
      await _arm();
      return r;
    } catch (_) {
      return UsageCheck.wait;
    } finally {
      _running = false;
    }
  }

  Future<UsageCheck> _check({required bool skipDelay, required bool skipWait}) async {
    final store = await _store();
    if (store == null) return UsageCheck.off;
    var s = await store.read();
    if (!s.share || s.stopped) return UsageCheck.off;
    final now = _clock();
    final nb = s.notBefore;
    // Срок дальше 7 суток бывает только после перевода часов назад — не ждём.
    if (!skipWait &&
        nb != null &&
        now.isBefore(nb) &&
        nb.difference(now) <= const Duration(days: 7, hours: 1)) {
      return UsageCheck.wait;
    }
    final path = await _resolvePath(s.onlyTunnel);
    if (path == null) {
      // Условия перестали выполняться — задержка разыграется заново.
      if (s.delayUntil != null) await store.write(s.copyWith(delayUntil: null));
      return UsageCheck.noPath;
    }
    if (!skipDelay && !skipWait) {
      final d = s.delayUntil;
      if (d == null) {
        final minutes = 5 + _random.nextInt(56);
        await store.write(
            s.copyWith(delayUntil: now.add(Duration(minutes: minutes))));
        return UsageCheck.delay;
      }
      if (now.isBefore(d)) return UsageCheck.delay;
    }
    final days = await _period(s, now);
    if (days.isEmpty) {
      if (s.delayUntil != null) await store.write(s.copyWith(delayUntil: null));
      return UsageCheck.noDays;
    }
    // 12 месяцев — новый ID (без `re`: это не просьба сервера).
    final created = s.idCreated;
    if (s.id == null ||
        created == null ||
        !now.isBefore(created.add(kUsageIdLifetime))) {
      s = s.copyWith(id: newUsageId(_random), idCreated: now, re: false);
    }
    final id = s.id!;
    final report = await _report(days, id, s.re, now);
    final periodTo = report['to'] as String? ?? usageDate(days.last.day);
    // Срок «не раньше» — до запроса: падение посреди запроса не даст второй
    // отправки сразу.
    await store.write(
        s.copyWith(notBefore: now.add(_retryNoAnswer), delayUntil: null));
    final answer = await _post(path, kUsageReportPath, jsonEncode(report));
    final after = _clock();
    final cur = await store.read();
    // Пока шёл запрос, галочку выключили или нажали «Delete my data».
    if (!cur.share || cur.id != id) return UsageCheck.sent;
    await store.write(
        applyUsageAnswer(cur, answer, now: after, periodTo: periodTo, random: _random));
    return UsageCheck.sent;
  }

  /// Таймер окна на ближайший срок (пока окно живо).
  Future<void> _arm() async {
    _timer?.cancel();
    _timer = null;
    final s = await state();
    if (!s.share || s.stopped) return;
    final now = _clock();
    DateTime? due;
    for (final t in [s.notBefore, s.delayUntil]) {
      if (t != null && t.isAfter(now) && (due == null || t.isAfter(due))) {
        due = t;
      }
    }
    if (due == null) return;
    _timer = Timer(due.difference(now) + const Duration(seconds: 1),
        () => unawaited(check()));
  }

  /// Включить или выключить «Share usage statistics».
  Future<UsageStatsState> setShare(bool on) async {
    final store = await _store();
    if (store == null) return const UsageStatsState();
    final s = await store.read();
    final now = _clock();
    final next = on
        ? (s.share ? s : s.turnedOn(now, _random))
        : s.turnedOff(now);
    await store.write(next.copyWith(asked: true));
    if (checkOnChange) unawaited(check());
    return next;
  }

  Future<UsageStatsState> setOnlyTunnel(bool on) async {
    final store = await _store();
    if (store == null) return const UsageStatsState();
    final next = (await store.read()).copyWith(onlyTunnel: on);
    await store.write(next);
    if (checkOnChange) unawaited(check());
    return next;
  }

  /// Отметить вопрос заданным; `false` — файла статистики нет (тогда и
  /// спрашивать нельзя: ответ некуда записать).
  Future<bool> markAsked() async {
    final store = await _store();
    if (store == null) return false;
    await store.write((await store.read()).copyWith(asked: true));
    return true;
  }

  /// «Delete my data»: запрос серверу по тем же правилам пути, что и отчёт;
  /// только после принятого запроса стираются ID и период и выключается
  /// галочка. Нет пути или ответа — локально ничего не меняется.
  Future<UsageDeleteResult> deleteMyData() async {
    final store = await _store();
    if (store == null) return UsageDeleteResult.noId;
    final s = await store.read();
    final id = s.id;
    if (id == null) return UsageDeleteResult.noId;
    final path = await _resolvePath(s.onlyTunnel);
    if (path == null) return UsageDeleteResult.unreachable;
    final a = await _post(
        path, kUsageDeletePath, jsonEncode({'p': kUsageProduct, 'id': id}));
    if (a.code == null) return UsageDeleteResult.unreachable;
    if (!a.accepted) return UsageDeleteResult.refused;
    final now = _clock();
    final cur = await store.read();
    await store.write(cur.turnedOff(now).copyWith(asked: true));
    return UsageDeleteResult.deleted;
  }

  static Future<List<UsageDay>> _readPeriod(
      UsageStatsState s, DateTime now) async {
    final files = await UsageCounterFiles.locate();
    if (files == null) return const [];
    return readUsagePeriod(files, s, now);
  }

  static Future<Map<String, Object?>> _buildReport(
          List<UsageDay> days, String id, bool re, DateTime now) async =>
      (await buildUsageStatsView(now: now, days: days, id: id, re: re)).report;
}

/// «See what is sent»: то, что ушло бы сейчас, — тем же путём, что отчёт.
Future<UsageStatsView> buildCurrentUsageStatsView({DateTime? now}) async {
  final at = now ?? DateTime.now();
  final s = await UsageSender.I.state();
  final files = await UsageCounterFiles.locate();
  final days =
      files == null ? const <UsageDay>[] : await readUsagePeriod(files, s, at);
  return buildUsageStatsView(
    now: at,
    days: days,
    id: s.share ? s.id : null,
    re: s.share && s.re,
  );
}

/// Путь запроса сейчас. С [onlyTunnel] — только при поднятом туннеле, а в
/// режиме «только прокси» — через локальный прокси приложения; путь пакета
/// не проверяется. `null` — слать нельзя.
Future<UsagePath?> resolveUsagePath(bool onlyTunnel) async {
  if (!onlyTunnel) return const UsagePath.plain();
  final status = await BoxVpnClient().getVpnStatus();
  if (status != TunnelStatus.connected) return null;
  final mode = await SettingsStorage.getVpnMode();
  if (!mode.isProxy) return const UsagePath.plain();
  return usageProxyFor(
    protocol: mode.proxyProtocol,
    listen: mode.proxyListen,
    port: mode.proxyPort,
    auth: mode.effectiveAuth,
    user: mode.proxyUsername,
    password: mode.proxyPassword,
  );
}

/// Локальный прокси как путь HTTP-клиента. SOCKS-only клиент приложения не
/// умеет — тогда `null`: напрямую не шлём.
UsagePath? usageProxyFor({
  required String protocol,
  required String listen,
  required int port,
  required bool auth,
  required String user,
  required String password,
}) {
  if (protocol == 'socks') return null;
  final host = listen == '0.0.0.0' ? '127.0.0.1' : listen;
  final withAuth = auth && user.isNotEmpty;
  return UsagePath.localProxy('$host:$port',
      user: withAuth ? user : null, password: withAuth ? password : null);
}

/// Один POST: короткий тайм-аут, без повторов и перенаправлений, тело ответа —
/// не больше 4 КБ.
Future<UsageAnswer> postUsage(UsagePath path, String apiPath, String body,
    {String server = kUsageStatsServer}) async {
  final hc = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..findProxy = (_) => path.viaProxy ? 'PROXY ${path.proxy}' : 'DIRECT';
  final proxy = path.proxy;
  final user = path.user;
  if (proxy != null && user != null) {
    final i = proxy.lastIndexOf(':');
    hc.addProxyCredentials(proxy.substring(0, i), int.parse(proxy.substring(i + 1)),
        '', HttpClientBasicCredentials(user, path.password ?? ''));
  }
  try {
    return await () async {
      final req = await hc.postUrl(Uri.parse('$server$apiPath'));
      req.followRedirects = false;
      req.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.userAgentHeader, resolveAppUserAgent());
      req.add(utf8.encode(body));
      final res = await req.close();
      final bytes = <int>[];
      await for (final chunk in res) {
        bytes.addAll(chunk);
        if (bytes.length >= _maxAnswerBytes) break;
      }
      final text = utf8.decode(
          bytes.length > _maxAnswerBytes
              ? bytes.sublist(0, _maxAnswerBytes)
              : bytes,
          allowMalformed: true);
      return UsageAnswer(res.statusCode, text);
    }()
        .timeout(_requestTimeout);
  } catch (_) {
    return const UsageAnswer.none();
  } finally {
    hc.close(force: true);
  }
}
