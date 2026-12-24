import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import 'usage_counters.dart';

/// Статистика использования, этап 3 — согласие, ID и отметки отправки.
///
/// Всё это — в одном файле `share.json` рядом со счётчиками
/// (`no_backup/usage_stats/`): ни бэкап, ни перенос, ни дамп, ни слоты рабочих
/// пространств его не берут. Поэтому и обе галочки живут здесь, а не в
/// настройках: восстановленный на другом телефоне бэкап не включит отправку
/// без согласия, смена пространства не вернёт вопрос и не сменит ID.

const kUsageShareFile = 'share.json';

/// Отметка для сервиса VPN (`UsageJournal.kt`): сколько суток держать журнал.
/// Есть только при включённой статистике.
const kUsageWindowFile = 'window';

/// Окно счётчиков при включённой статистике.
const kUsageWindowDaysOn = 30;

/// ID заменяется через 12 месяцев после создания.
const kUsageIdLifetime = Duration(days: 365);

/// Случайный UUID v4.
String newUsageId([Random? random]) {
  final r = random ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// Локальная дата `YYYY-MM-DD`.
String usageDate(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? _parseDate(String? s) => s == null ? null : DateTime.tryParse(s);

/// Состояние статистики на устройстве.
class UsageStatsState {
  const UsageStatsState({
    this.share = false,
    this.onlyTunnel = true,
    this.noRoaming = true,
    this.id,
    this.idCreated,
    this.re = false,
    this.floor,
    this.lastSent,
    this.notBefore,
    this.delayUntil,
    this.asked = false,
    this.stopped = false,
    this.lastCode,
    this.lastResult,
    this.lastAt,
    this.registered = false,
  });

  /// «Share usage statistics».
  final bool share;

  /// «Send only through the VPN or proxy».
  final bool onlyTunnel;

  /// «Don't send while roaming»: нет ключа в файле — включено.
  final bool noRoaming;
  final String? id;
  final DateTime? idCreated;

  /// ID создан по просьбе сервера (`newid`) и ещё не принят ни в одном
  /// отчёте: отчёт несёт `"re":1`.
  final bool re;

  /// Последние сутки, уже отправленные или выброшенные (`YYYY-MM-DD`): период
  /// начинается со следующих. Журнал правит только сервис, поэтому «очистить
  /// период» — это сдвиг этой даты.
  final String? floor;
  final DateTime? lastSent;

  /// Следующая попытка — не раньше.
  final DateTime? notBefore;

  /// Случайная задержка после того, как условия впервые выполнены.
  final DateTime? delayUntil;

  /// Разовый вопрос уже задан.
  final bool asked;

  /// Сервер ответил «stop»: сама статистика больше не включается.
  final bool stopped;

  /// Код последнего ответа; `null` — ответа не было.
  final int? lastCode;

  /// Итог последней попытки словами: `accepted`, `refused`, `dropped`,
  /// `stopped`, `no_answer`.
  final String? lastResult;
  final DateTime? lastAt;

  /// С этим ID сервер уже что-то принял (или отверг навсегда: `400`, `413`) —
  /// регистрация (сводка без дней) больше не нужна. Сбрасывается вместе с ID
  /// при выключении и включении галочки.
  final bool registered;

  DateTime? get floorDay => _parseDate(floor);

  /// Окно счётчиков, суток.
  int get windowDays => share ? kUsageWindowDaysOn : kUsageWindowDaysOff;

  static const _unset = Object();

  UsageStatsState copyWith({
    bool? share,
    bool? onlyTunnel,
    bool? noRoaming,
    Object? id = _unset,
    Object? idCreated = _unset,
    bool? re,
    Object? floor = _unset,
    Object? lastSent = _unset,
    Object? notBefore = _unset,
    Object? delayUntil = _unset,
    bool? asked,
    bool? stopped,
    Object? lastCode = _unset,
    Object? lastResult = _unset,
    Object? lastAt = _unset,
    bool? registered,
  }) =>
      UsageStatsState(
        share: share ?? this.share,
        onlyTunnel: onlyTunnel ?? this.onlyTunnel,
        noRoaming: noRoaming ?? this.noRoaming,
        id: identical(id, _unset) ? this.id : id as String?,
        idCreated: identical(idCreated, _unset)
            ? this.idCreated
            : idCreated as DateTime?,
        re: re ?? this.re,
        floor: identical(floor, _unset) ? this.floor : floor as String?,
        lastSent:
            identical(lastSent, _unset) ? this.lastSent : lastSent as DateTime?,
        notBefore: identical(notBefore, _unset)
            ? this.notBefore
            : notBefore as DateTime?,
        delayUntil: identical(delayUntil, _unset)
            ? this.delayUntil
            : delayUntil as DateTime?,
        asked: asked ?? this.asked,
        stopped: stopped ?? this.stopped,
        lastCode: identical(lastCode, _unset) ? this.lastCode : lastCode as int?,
        lastResult: identical(lastResult, _unset)
            ? this.lastResult
            : lastResult as String?,
        lastAt: identical(lastAt, _unset) ? this.lastAt : lastAt as DateTime?,
        registered: registered ?? this.registered,
      );

  /// Счётчики — до последних 2 полных суток: всё раньше не войдёт ни в один
  /// отчёт, даже если сервис ещё не подрезал журнал.
  UsageStatsState cutToOffWindow(DateTime now) {
    final cut = usageDate(
        DateTime(now.year, now.month, now.day - kUsageWindowDaysOff - 1));
    final cur = floor;
    return copyWith(
        floor: cur != null && cur.compareTo(cut) >= 0 ? cur : cut);
  }

  /// Галочка включена: новый ID, отметка «stop» снята.
  UsageStatsState turnedOn(DateTime now, [Random? random]) => copyWith(
        share: true,
        stopped: false,
        id: newUsageId(random),
        idCreated: now,
        re: false,
        delayUntil: null,
        registered: false,
      );

  /// Галочка выключена: ID стёрт, счётчики — до 2 суток.
  UsageStatsState turnedOff(DateTime now) => copyWith(
        share: false,
        id: null,
        idCreated: null,
        re: false,
        delayUntil: null,
        registered: false,
      ).cutToOffWindow(now);

  Map<String, Object?> toJson() => {
        'share': share,
        'only_tunnel': onlyTunnel,
        'no_roaming': noRoaming,
        if (id != null) 'id': id,
        if (idCreated != null) 'id_at': idCreated!.toIso8601String(),
        if (re) 're': true,
        if (floor != null) 'floor': floor,
        if (lastSent != null) 'last_sent': lastSent!.toIso8601String(),
        if (notBefore != null) 'not_before': notBefore!.toIso8601String(),
        if (delayUntil != null) 'delay_until': delayUntil!.toIso8601String(),
        if (asked) 'asked': true,
        if (stopped) 'stopped': true,
        if (lastCode != null) 'last_code': lastCode,
        if (lastResult != null) 'last_result': lastResult,
        if (lastAt != null) 'last_at': lastAt!.toIso8601String(),
        // Пишется всегда: отсутствие ключа — файл прежней версии.
        'reg': registered,
      };

  factory UsageStatsState.fromJson(Map<String, dynamic> j) {
    DateTime? t(String k) => j[k] is String ? DateTime.tryParse(j[k]) : null;
    final id = j['id'];
    return UsageStatsState(
      share: j['share'] == true,
      onlyTunnel: j['only_tunnel'] != false,
      noRoaming: j['no_roaming'] != false,
      id: id is String && id.isNotEmpty ? id : null,
      idCreated: t('id_at'),
      re: j['re'] == true,
      floor: j['floor'] is String ? j['floor'] as String : null,
      lastSent: t('last_sent'),
      notBefore: t('not_before'),
      delayUntil: t('delay_until'),
      asked: j['asked'] == true,
      stopped: j['stopped'] == true,
      lastCode: j['last_code'] is int ? j['last_code'] as int : null,
      lastResult: j['last_result'] is String ? j['last_result'] as String : null,
      lastAt: t('last_at'),
      // Файл прежней версии (ключа нет): сервер уже принимал сводки с этим
      // ID — регистрация не нужна.
      registered: j.containsKey('reg')
          ? j['reg'] == true
          : _legacyRegistered(j, t('id_at')),
    );
  }
}

/// Файл прежней версии: сервер уже принимал (или отверг) сводку именно с
/// нынешним ID — отметка отправки не раньше выдачи ID. Отправки прежнего ID
/// (выключили и включили до обновления) не в счёт.
bool _legacyRegistered(Map<String, dynamic> j, DateTime? idAt) {
  if (j['share'] != true || idAt == null) return false;
  DateTime? t(String k) => j[k] is String ? DateTime.tryParse(j[k]) : null;
  final at = t('last_sent') ??
      (j['last_result'] == 'accepted' || j['last_result'] == 'dropped'
          ? t('last_at')
          : null);
  return at != null && !at.isBefore(idAt);
}

/// Файл состояния. Читается с диска перед каждым решением; пишется через
/// временный файл с переименованием.
class UsageStatsStore {
  UsageStatsStore(this.dir);

  final Directory dir;

  File get file => File('${dir.path}/$kUsageShareFile');
  File get windowMarker => File('${dir.path}/$kUsageWindowFile');

  /// Подмена для тестов.
  static UsageStatsStore? debugOverride;

  static Future<UsageStatsStore?> locate() async {
    final o = debugOverride;
    if (o != null) return o;
    // `files/` приложения (`getApplicationSupportDirectory` на Android) →
    // соседний `no_backup/usage_stats`, тот же каталог, что у счётчиков. Без
    // канала VPN: настройки открываются и без него, а в тестах нет таймера.
    try {
      final files = await getApplicationSupportDirectory();
      return UsageStatsStore(Directory(
          '${files.parent.path}/no_backup/$kUsageStatsDir'));
    } catch (_) {
      return null;
    }
  }

  Future<UsageStatsState> read() async {
    try {
      if (!await file.exists()) return const UsageStatsState();
      final j = jsonDecode(await file.readAsString());
      if (j is Map<String, dynamic>) return UsageStatsState.fromJson(j);
    } catch (_) {}
    return const UsageStatsState();
  }

  Future<void> write(UsageStatsState s) async {
    await dir.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(s.toJson()), flush: true);
    await tmp.rename(file.path);
    // Сервис держит журнал 30 суток только при включённой статистике.
    try {
      if (s.share) {
        await windowMarker.writeAsString('$kUsageWindowDaysOn');
      } else if (await windowMarker.exists()) {
        await windowMarker.delete();
      }
    } catch (_) {}
  }
}

/// Суточные счётчики периода: окно по галочке, без суток до [UsageStatsState.floor].
Future<List<UsageDay>> readUsagePeriod(
  UsageCounterFiles files,
  UsageStatsState s,
  DateTime now,
) async {
  var start = await files.ensureSince(now);
  final floor = s.floorDay;
  // Отметка не раньше сегодняшних суток — часы переведены назад; не глушить.
  final today = DateTime(now.year, now.month, now.day);
  if (floor != null && floor.isAfter(start) && floor.isBefore(today)) {
    start = floor;
  }
  var journal = '';
  String? alive;
  try {
    if (await files.journal.exists()) journal = await files.journal.readAsString();
    if (await files.alive.exists()) alive = (await files.alive.readAsString()).trim();
  } catch (_) {}
  return reduceUsageJournal(
    journal: journal,
    alive: alive,
    now: now,
    windowDays: s.windowDays,
    since: start,
  );
}
