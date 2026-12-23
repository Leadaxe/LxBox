import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../models/tunnel_status.dart';
import '../../vpn/box_vpn_client.dart';
import '../../vpn/platform_channels.dart';
import '../../vpn/cc_channel.dart';
import '../config_dirty_check.dart';
import '../settings_storage.dart';
import '../subscription/user_agent.dart';
import 'usage_counters.dart';
import 'usage_events.dart';
import 'usage_identity.dart';
import 'usage_stats_service.dart';

/// Статистика использования, этап 3 — отправка отчёта и удаление данных.
///
/// Проверка «пора ли» идёт при событиях окна — открытие, возврат из фона,
/// смена состояния туннеля, согласие — и по таймеру окна на ближайший срок.
/// Без окна её делает фоновый проход обновления (`BackgroundUpdateJobService`,
/// тот же движок без окна): после каждой проверки сюда уходит срок следующей
/// ([usageDueAt]), а сервис VPN при подъёме туннеля просит проход сам. Все
/// сроки («не раньше», случайная задержка) лежат в файле состояния.
///
/// Регистрация — сводка без дней: уходит сразу, один раз на ID, пока полных
/// суток ещё нет ([usageRegistrationDue]).
///
/// Окно и проход без окна — два изолята одного процесса `:ui`: проверка идёт
/// только под захватом в Kotlin (`BackgroundUpdate`, `usageClaim`), поэтому
/// двух отправок сразу не бывает.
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

/// Новое состояние после ответа на отчёт за период, кончающийся [periodTo];
/// `null` — регистрация (сводка без дней): граница отправленных суток не
/// двигается.
UsageStatsState applyUsageAnswer(
  UsageStatsState s,
  UsageAnswer a, {
  required DateTime now,
  required String? periodTo,
  Random? random,
}) {
  final registration = periodTo == null;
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
      floor: registration ? s.floor : periodTo,
      lastSent: now,
      notBefore: now.add(next),
      re: false,
      registered: true,
      lastResult: 'accepted',
    );
  } else if (a.code == 400 || a.code == 413) {
    // Регистрацию старый сервер не знает — больше не повторять.
    out = out.copyWith(
        floor: registration ? s.floor : periodTo,
        registered: registration ? true : null,
        notBefore: now.add(next),
        lastResult: 'dropped');
  } else if (registration && j == null) {
    // Регистрация и ответ не от сервера (502/520 сети Cloudflare, не JSON):
    // разовый сбой — повтор через час, как без ответа.
    out = out.copyWith(
        notBefore: now.add(_retryNoAnswer), lastResult: 'refused');
  } else {
    out = out.copyWith(notBefore: now.add(next), lastResult: 'refused');
  }
  final newid = j?['newid'];
  if (newid == 1 || newid == true) {
    out = out.copyWith(id: newUsageId(random), idCreated: now, re: true);
  }
  return out;
}

/// Регистрация нужна: согласие есть, с этим ID сервер ещё ничего не принял и
/// ID не выдан взамен по `newid` (иначе сервер посчитает сменённого человека
/// новым). Полных суток нет — это проверяет отправка.
bool usageRegistrationDue(UsageStatsState s) =>
    s.share && !s.stopped && !s.registered && !s.re;

/// Случайная задержка не длиннее этого: срок дальше — после перевода часов
/// назад, проверка разыграет его заново.
const kUsageDelayMax = Duration(minutes: 60);

/// Срок задержки, если он правдоподобен ([kUsageDelayMax] от [now]), иначе
/// `null`.
DateTime? usageDelayValid(DateTime? d, DateTime now) =>
    d == null || d.isAfter(now.add(kUsageDelayMax)) ? null : d;

/// Срок следующей проверки для прохода без окна; `null` — будить не нужно.
/// [hasDays] — есть полные сутки для обычной сводки; [pathPossible] — в
/// текущем режиме путь вообще бывает (нет — «только прокси» на SOCKS при
/// «только через туннель»: будить незачем, смену режима окно пересчитает).
DateTime? usageDueAt(UsageStatsState s, DateTime now,
    {required bool hasDays, bool pathPossible = true}) {
  if (!s.share || s.stopped || !pathPossible) return null;
  DateTime? due;
  for (final t in [s.notBefore, usageDelayValid(s.delayUntil, now)]) {
    if (t != null && t.isAfter(now) && (due == null || t.isAfter(due))) due = t;
  }
  // Срок дальше 7 суток проверка не ждёт (перевод часов назад).
  if (due != null && due.difference(now) > const Duration(days: 7, hours: 1)) {
    return now;
  }
  if (due != null) return due;
  // Регистрация сделана, полных суток нет — до местной полуночи слать нечего.
  if (!hasDays && !usageRegistrationDue(s)) {
    return DateTime(now.year, now.month, now.day + 1);
  }
  return now;
}

/// В сводке были записи «уходит один раз» (958, 959).
bool usageReportHasOnce(Map<String, Object?> report) {
  final f = report['f'];
  return f is Map && (f.containsKey('958') || f.containsKey('959'));
}

/// Итог проверки «пора ли».
enum UsageCheck {
  /// Галочка выключена или сервер остановил статистику.
  off,

  /// Ещё не пришёл срок следующей попытки.
  wait,

  /// Нет пути: туннель (локальный прокси) не поднят.
  noPath,

  /// «Don't send while roaming» включена, а сеть в роуминге: отправка ждёт
  /// сети не в роуминге, срок и задержка не трогаются.
  roaming,

  /// Условия выполнены, идёт случайная задержка.
  delay,

  /// Нет ни одних полных суток, регистрация уже сделана — запроса нет.
  noDays,

  /// Попытка сделана.
  sent,

  /// Отправлена регистрация — сводка без дней.
  registration,

  /// Другая попытка уже идёт.
  busy,
}

/// Итог «Delete my data».
enum UsageDeleteResult { deleted, noId, unreachable, refused }

typedef UsagePost = Future<UsageAnswer> Function(
    UsagePath path, String apiPath, String body);

const _bgChannel = MethodChannel(PlatformChannels.bgUpdate);

/// Захват отправки в Kotlin (`BackgroundUpdate`, процесс `:ui`): один на окно
/// и проход без окна. Без канала (тесты) — свободен.
Future<bool> usageClaim(String token) async {
  try {
    return await _bgChannel.invokeMethod<bool>('usageClaim', {'token': token}) ??
        true;
  } on MissingPluginException {
    return true;
  } catch (_) {
    return true;
  }
}

Future<void> usageRelease(String token) async {
  try {
    await _bgChannel.invokeMethod<void>('usageRelease', {'token': token});
  } catch (_) {}
}

/// Срок следующей проверки — будильнику прохода без окна; [notRoaming] —
/// в роуминге не слать (задание ждёт сети не в роуминге).
Future<void> usageScheduleBackground(
    DateTime? due, bool needsTunnel, bool notRoaming) async {
  try {
    await _bgChannel.invokeMethod<void>('scheduleUsage', {
      'dueAtMs': due?.millisecondsSinceEpoch ?? (1 << 62),
      'needsTunnel': needsTunnel,
      'notRoaming': notRoaming,
    });
  } catch (_) {}
}

/// Сеть сейчас в роуминге (Kotlin; при поднятом VPN — нижележащая сеть, не
/// туннель). Без канала (тесты) или при ошибке — не в роуминге.
Future<bool> usageRoaming() async {
  try {
    return await _bgChannel.invokeMethod<bool>('usageRoaming') ?? false;
  } catch (_) {
    return false;
  }
}

/// Отметка «один раз ушёл» (958, 959) — через единственного писателя
/// `state.ui` (Kotlin `UsageState`); ждёт записи (проход без окна может
/// закончиться сразу после отправки).
Future<void> usageMarkOnceSent() =>
    usageStateWritten(kUsageOnceSentKey, 1, once: true);

/// В режиме туннеля путь бывает: при «только через туннель» в режиме
/// «только прокси» на SOCKS клиент приложения прокси не умеет — пути нет.
/// Режим — по конфигу работающего туннеля (без туннеля — по файлу конфига,
/// с которым его поднимет плитка); настройки — только запасной источник.
Future<bool> usageModeHasPath(bool onlyTunnel,
    {Future<UsagePath?> Function()? tunnelPath}) async {
  if (!onlyTunnel) return true;
  try {
    return (await (tunnelPath ?? usageTunnelPath)()) != null;
  } catch (_) {
    return true;
  }
}

/// Конфиг туннеля: работающего ядра (туннель поднят; у прохода без окна —
/// тем же вызовом через службу), иначе файл конфига — с ним служба стартует.
Future<String?> usageTunnelConfig({
  Future<String?> Function()? running,
  Future<String?> Function()? file,
}) async {
  try {
    final r =
        await (running ?? CcChannel.instance.getRunningConfig)();
    if (r != null && r.isNotEmpty) return r;
  } catch (_) {}
  try {
    return await (file ?? ConfigDirtyCheck.readSavedConfig)();
  } catch (_) {
    return null;
  }
}

/// Путь отправки по режиму туннеля: конфиг ядра → файл конфига →
/// сохранённые настройки (только когда конфиг не прочитать).
Future<UsagePath?> usageTunnelPath({
  Future<String?> Function()? running,
  Future<String?> Function()? file,
  Future<VpnModeConfig> Function()? saved,
}) async =>
    usagePathChoose(await usageTunnelConfig(running: running, file: file),
        saved ?? SettingsStorage.getVpnMode);

/// Только массив `inbounds` конфига — без разбора всего (мегабайты узлов):
/// срез от ключа (за ним двоеточие) до парной скобки с учётом строк. Строка
/// `"inbounds"` в роли значения (тег) пропускается. Не нашлось — `null`.
String? usageInboundsSlice(String raw) {
  bool ws(int c) => c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09;
  var from = 0;
  while (true) {
    final k = raw.indexOf('"inbounds"', from);
    if (k < 0) return null;
    from = k + 10;
    var i = from;
    while (i < raw.length && ws(raw.codeUnitAt(i))) {
      i++;
    }
    if (i >= raw.length || raw.codeUnitAt(i) != 0x3A) continue;
    i++;
    while (i < raw.length && ws(raw.codeUnitAt(i))) {
      i++;
    }
    if (i >= raw.length || raw.codeUnitAt(i) != 0x5B) continue;
    final arr = _matchArray(raw, i);
    if (arr != null) return arr;
  }
}

String? _matchArray(String raw, int start) {
  var depth = 0;
  var inStr = false;
  for (var i = start; i < raw.length; i++) {
    final c = raw.codeUnitAt(i);
    if (inStr) {
      if (c == 0x5C) {
        i++;
      } else if (c == 0x22) {
        inStr = false;
      }
      continue;
    }
    if (c == 0x22) {
      inStr = true;
    } else if (c == 0x5B) {
      depth++;
    } else if (c == 0x5D) {
      depth--;
      if (depth == 0) return raw.substring(start, i + 1);
    }
  }
  return null;
}

/// Путь по конфигу ядра: есть `tun` — обычный трафик приложения; иначе
/// приёмник `mixed-in` (вид, адрес, порт, логин). `null` — конфиг не
/// прочитать или в нём нет ни того, ни другого: судить по настройкам.
/// Сначала — по срезу `inbounds`; срез без `tun` и `mixed-in` — полный разбор.
({UsagePath? path})? usagePathFromConfig(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final slice = usageInboundsSlice(raw);
  if (slice != null) {
    try {
      final r = _pathFromInbounds(jsonDecode(slice));
      if (r != null) return r;
    } catch (_) {}
  }
  try {
    final j = jsonDecode(raw);
    return _pathFromInbounds(j is Map ? j['inbounds'] : null);
  } catch (_) {
    return null;
  }
}

({UsagePath? path})? _pathFromInbounds(Object? inbounds) {
  if (inbounds is! List) return null;
  final list = inbounds.whereType<Map>().toList();
  if (list.any((i) => i['type'] == 'tun')) {
    return (path: const UsagePath.plain());
  }
  final m = list.where((i) => i['tag'] == 'mixed-in').firstOrNull;
  if (m == null) return null;
  final port = m['listen_port'];
  if (port is! int) return null;
  final users = m['users'];
  final u = users is List && users.isNotEmpty && users.first is Map
      ? users.first as Map
      : null;
  final user = u?['username'];
  final pass = u?['password'];
  return (
    path: usageProxyFor(
      protocol: '${m['type']}',
      listen: m['listen'] is String ? m['listen'] as String : '127.0.0.1',
      port: port,
      auth: u != null,
      user: user is String ? user : '',
      password: pass is String ? pass : '',
    )
  );
}

/// Конфиг туннеля решает; настройки ([saved]) — только когда конфиг не
/// прочитать.
Future<UsagePath?> usagePathChoose(
    String? config, Future<VpnModeConfig> Function() saved) async {
  final fromConfig = usagePathFromConfig(config);
  if (fromConfig != null) return fromConfig.path;
  return usagePathFromMode(await saved());
}

/// Путь по сохранённым настройкам режима (запасной источник).
UsagePath? usagePathFromMode(VpnModeConfig mode) {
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
    Future<bool> Function(String token)? claim,
    Future<void> Function(String token)? release,
    Future<void> Function(DateTime? due, bool needsTunnel, bool notRoaming)?
        schedule,
    Future<void> Function()? markOnceSent,
    Future<bool> Function(bool onlyTunnel)? modeHasPath,
    Future<bool> Function()? roaming,
    this.checkOnChange = true,
  })  : _claim = claim ?? usageClaim,
        _release = release ?? usageRelease,
        _schedule = schedule ?? usageScheduleBackground,
        _markOnceSent = markOnceSent ?? usageMarkOnceSent,
        _modeHasPath = modeHasPath ?? usageModeHasPath,
        _roaming = roaming ?? usageRoaming,
        _store = store ?? UsageStatsStore.locate,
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
  final Future<bool> Function(String token) _claim;
  final Future<void> Function(String token) _release;
  final Future<void> Function(DateTime? due, bool needsTunnel, bool notRoaming)
      _schedule;
  final Future<void> Function() _markOnceSent;
  final Future<bool> Function(bool onlyTunnel) _modeHasPath;
  final Future<bool> Function() _roaming;

  /// Метка захвата этого изолята.
  late final String _token = newUsageId(_random);

  /// Смена галочки сразу запускает проверку (тесты зовут её сами).
  final bool checkOnChange;

  bool _running = false;

  /// Проверку просили, пока шла другая: сделать ещё одну после неё (событие
  /// «туннель поднят» не должно теряться за проверкой на «подключается»).
  bool _again = false;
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
    if (_running) {
      _again = true;
      return UsageCheck.busy;
    }
    _running = true;
    try {
      var r = await _claimed(skipDelay: skipDelay, skipWait: skipWait);
      for (var i = 0; _again && i < 3; i++) {
        _again = false;
        r = await _claimed(skipDelay: false, skipWait: false);
      }
      await _arm();
      return r;
    } catch (_) {
      return UsageCheck.wait;
    } finally {
      _again = false;
      _running = false;
    }
  }

  /// Проверка под захватом: окно и проход без окна не шлют одновременно.
  Future<UsageCheck> _claimed(
      {required bool skipDelay, required bool skipWait}) async {
    if (!await _claim(_token)) return UsageCheck.busy;
    try {
      return await _check(skipDelay: skipDelay, skipWait: skipWait);
    } finally {
      await _release(_token);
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
    // Роуминг — до пути и задержки: ничего не пишется, накопленное и срок
    // остаются; фон ждёт сети не в роуминге (Kotlin).
    if (s.noRoaming && await _roaming()) return UsageCheck.roaming;
    final path = await _resolvePath(s.onlyTunnel);
    // Нет пути — срок задержки не трогаем: он разыгран один раз на отправку
    // и ждёт следующего подъёма туннеля (короткие включения VPN его не
    // сбрасывают).
    if (path == null) return UsageCheck.noPath;
    // Период — до задержки: без полных суток идёт регистрация, без задержки.
    final days = await _period(s, now);
    final registration = days.isEmpty;
    if (registration && !usageRegistrationDue(s)) {
      if (s.delayUntil != null) await store.write(s.copyWith(delayUntil: null));
      return UsageCheck.noDays;
    }
    if (!registration && !skipDelay && !skipWait) {
      // Срок дальше 60 минут вперёд бывает только после перевода часов
      // назад — разыгрывается заново.
      final d = usageDelayValid(s.delayUntil, now);
      if (d == null) {
        final minutes = 5 + _random.nextInt(56);
        await store.write(
            s.copyWith(delayUntil: now.add(Duration(minutes: minutes))));
        return UsageCheck.delay;
      }
      if (now.isBefore(d)) return UsageCheck.delay;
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
    final periodTo = registration
        ? null
        : report['to'] as String? ?? usageDate(days.last.day);
    // Срок «не раньше» — до запроса: падение посреди запроса не даст второй
    // отправки сразу.
    await store.write(
        s.copyWith(notBefore: now.add(_retryNoAnswer), delayUntil: null));
    final answer = await _post(path, kUsageReportPath, jsonEncode(report));
    final after = _clock();
    final cur = await store.read();
    // Пока шёл запрос, галочку выключили или нажали «Delete my data».
    final done = registration ? UsageCheck.registration : UsageCheck.sent;
    if (!cur.share || cur.id != id) return done;
    await store.write(
        applyUsageAnswer(cur, answer, now: after, periodTo: periodTo, random: _random));
    // «Один раз» (958, 959) — только после принятой обычной сводки с ними:
    // `f` регистрации сервер не хранит.
    if (!registration && answer.accepted && usageReportHasOnce(report)) {
      await _markOnceSent();
    }
    return done;
  }

  /// Пересчитать срок для фона (и таймер окна) без проверки — после смены
  /// режима VPN или протокола прокси. No-throw.
  Future<void> rescheduleBackground() async {
    try {
      await _arm();
    } catch (_) {}
  }

  /// Таймер окна на ближайший срок (пока окно живо) и срок прохода без окна.
  Future<void> _arm() async {
    _timer?.cancel();
    _timer = null;
    final s = await state();
    final now = _clock();
    var hasDays = false;
    if (s.share && !s.stopped) {
      try {
        hasDays = (await _period(s, now)).isNotEmpty;
      } catch (_) {}
    }
    // Режим туннеля (чтение конфига) — только когда статистика включена и
    // срок иначе был бы: у выключенной ничего не читается.
    var bg = usageDueAt(s, now, hasDays: hasDays);
    if (bg != null && s.onlyTunnel && !await _modeHasPath(true)) bg = null;
    await _schedule(bg, s.onlyTunnel, s.noRoaming);
    if (!s.share || s.stopped) return;
    DateTime? due;
    for (final t in [s.notBefore, usageDelayValid(s.delayUntil, now)]) {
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

  /// «Don't send while roaming».
  Future<UsageStatsState> setNoRoaming(bool on) async {
    final store = await _store();
    if (store == null) return const UsageStatsState();
    final next = (await store.read()).copyWith(noRoaming: on);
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
  ///
  /// [keepOn] — статистика остаётся включённой с новым ID (активен AI-чат).
  Future<UsageDeleteResult> deleteMyData({bool keepOn = false}) async {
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
    final off = cur.turnedOff(now);
    await store.write(
        (keepOn ? off.turnedOn(now, _random) : off).copyWith(asked: true));
    await _arm();
    return UsageDeleteResult.deleted;
  }

  /// Входы сборщика для «See what is sent»: период — тем же чтением, что у
  /// отправки; ID и `re` — только при включённой галочке.
  Future<({List<UsageDay> days, String? id, bool re})> previewInputs(
      {DateTime? now}) async {
    final at = now ?? _clock();
    final s = await state();
    final days = await _period(s, at);
    return (days: days, id: s.share ? s.id : null, re: s.share && s.re);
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

/// Проход без окна: проверка и отправка — та же, что у окна, когда Android
/// разбудил проход ради статистики ([due]). `null` — не будили.
Future<UsageCheck?> usageBackgroundCheck(
    {required bool due, UsageSender? sender}) async {
  if (!due) return null;
  return (sender ?? UsageSender.I).check();
}

/// «See what is sent»: то, что ушло бы сейчас, — тот же период и та же
/// идентичность, что у отправки ([UsageSender.previewInputs]), и тот же
/// сборщик. Без полных суток это и есть тело регистрации.
Future<UsageStatsView> buildCurrentUsageStatsView({DateTime? now}) async {
  final at = now ?? DateTime.now();
  final p = await UsageSender.I.previewInputs(now: at);
  return buildUsageStatsView(now: at, days: p.days, id: p.id, re: p.re);
}

/// Путь запроса сейчас. С [onlyTunnel] — только при поднятом туннеле, а в
/// режиме «только прокси» — через локальный прокси приложения, каким он
/// работает в ядре ([usageTunnelPath]); путь пакета не проверяется. `null` —
/// слать нельзя.
Future<UsagePath?> resolveUsagePath(bool onlyTunnel) async {
  if (!onlyTunnel) return const UsagePath.plain();
  final status = await BoxVpnClient().getVpnStatus();
  if (status != TunnelStatus.connected) return null;
  return usageTunnelPath();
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

/// HTTP-клиент пути [path]: напрямую или через локальный прокси приложения
/// с его логином и паролем. Закрывает вызывающий. Им же идёт запасная попытка
/// скачать подписку (`subscription/sources.dart`).
HttpClient usagePathClient(UsagePath path) {
  final hc = HttpClient()
    ..findProxy = (_) => path.viaProxy ? 'PROXY ${path.proxy}' : 'DIRECT';
  final proxy = path.proxy;
  final user = path.user;
  if (proxy != null && user != null) {
    final i = proxy.lastIndexOf(':');
    hc.addProxyCredentials(proxy.substring(0, i), int.parse(proxy.substring(i + 1)),
        '', HttpClientBasicCredentials(user, path.password ?? ''));
  }
  return hc;
}

/// Один POST: короткий тайм-аут, без повторов и перенаправлений, тело ответа —
/// не больше 4 КБ.
Future<UsageAnswer> postUsage(UsagePath path, String apiPath, String body,
    {String server = kUsageStatsServer}) async {
  final hc = usagePathClient(path)
    ..connectionTimeout = const Duration(seconds: 10);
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
