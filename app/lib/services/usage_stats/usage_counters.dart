import 'dart:io';

import '../../vpn/box_vpn_client.dart';

/// Статистика использования — суточные счётчики работы туннеля.
///
/// Журнал пишет сервис VPN (`UsageJournal.kt`, процесс `:bg`): отметки старта
/// и остановки с настенным и монотонным временем, плюс отметка «жив» раз в
/// минуту. Окно журнал только читает и сводит по локальным календарным
/// суткам ([reduceUsageJournal]); файлы не правит — один писатель на файл.
/// Исключение — метка начала счёта (`since`): её пишет только окно.
///
/// Каталог — `no_backup` приложения (рядом с `files`): системный бэкап его
/// не берёт; бэкап, перенос и дамп приложения его не читают.

const kUsageStatsDir = 'usage_stats';
const kUsageJournalFile = 'sessions.log';
const kUsageAliveFile = 'alive';
const kUsageSinceFile = 'since';

/// Сколько полных прошлых суток хранится, пока статистика не включена.
/// Включённая статистика (этап отправки) держит до 30.
const kUsageWindowDaysOff = 2;

/// Сутки периода.
class UsageDay {
  UsageDay(this.day);

  /// Полночь локальных суток.
  final DateTime day;
  int seconds = 0;
  int starts = 0;

  /// Из [seconds] — на Wi-Fi и на мобильной сети (отметки вида сети в
  /// журнале, этап 2; время до первой отметки и на прочих сетях — ни там,
  /// ни там).
  int wifiSeconds = 0;
  int cellSeconds = 0;

  /// Туннель (или локальный прокси) работал в эти сутки.
  bool get active => seconds > 0 || starts > 0;
}

class _Mark {
  const _Mark(this.kind, this.wall, this.elapsed);
  final String kind;
  final int wall;
  final int elapsed;

  bool get opens => kind == 's' || kind == 'c';

  /// Отметка вида сети: `W` Wi-Fi, `M` мобильная, `O` прочая, `N` нет сети.
  bool get net => kind == 'W' || kind == 'M' || kind == 'O' || kind == 'N';

  static _Mark? parse(String line) {
    final p = line.trim().split(' ');
    if (p.length != 3 || p[0].length != 1) return null;
    final wall = int.tryParse(p[1]);
    final el = int.tryParse(p[2]);
    if (wall == null || el == null) return null;
    return _Mark(p[0], wall, el);
  }
}

DateTime _dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

/// Сводит журнал по суткам: только полные прошлые сутки окна — от
/// `сегодня − windowDays` до вчера, не раньше суток после [since] (сутки
/// начала счёта неполные). Сутки без работы туннеля входят с нулями.
///
/// Длительность сессии — по монотонным часам (перевод часов её не портит,
/// отрицательной она не бывает); к суткам она относится от настенного
/// времени старта и делится по локальным полуночам. Сессия без остановки
/// (процесс убит или туннель ещё работает) длится до отметки «жив» того же
/// запуска.
List<UsageDay> reduceUsageJournal({
  required String journal,
  String? alive,
  required DateTime now,
  int windowDays = kUsageWindowDaysOff,
  DateTime? since,
}) {
  final today = _dayOf(now);
  var first = DateTime(today.year, today.month, today.day - windowDays);
  if (since != null) {
    final afterSince = DateTime(since.year, since.month, since.day + 1);
    if (afterSince.isAfter(first)) first = afterSince;
  }
  final days = <DateTime, UsageDay>{};
  for (var d = first; d.isBefore(today); d = DateTime(d.year, d.month, d.day + 1)) {
    days[d] = UsageDay(d);
  }
  if (days.isEmpty) return const [];

  void addInterval(int startWall, int durationMs, String? net) {
    if (durationMs <= 0) return;
    var cur = DateTime.fromMillisecondsSinceEpoch(startWall);
    final end = DateTime.fromMillisecondsSinceEpoch(startWall + durationMs);
    while (cur.isBefore(end)) {
      final d = _dayOf(cur);
      final next = DateTime(d.year, d.month, d.day + 1);
      final stop = next.isBefore(end) ? next : end;
      final bucket = days[d];
      if (bucket != null) {
        final sec = stop.difference(cur).inMilliseconds ~/ 1000;
        bucket.seconds += sec;
        if (net == 'W') bucket.wifiSeconds += sec;
        if (net == 'M') bucket.cellSeconds += sec;
      }
      cur = stop;
    }
  }

  int duration(_Mark from, _Mark to) {
    final mono = to.elapsed - from.elapsed;
    // Монотонные часы начались заново (перезагрузка) — по настенным, не
    // меньше нуля.
    if (mono >= 0) return mono;
    final wall = to.wall - from.wall;
    return wall > 0 ? wall : 0;
  }

  // Сессия делится отметками вида сети на отрезки; отрезок относится к виду
  // сети с его начала.
  _Mark? open;
  _Mark? seg;
  String? net;
  for (final line in journal.split('\n')) {
    final m = _Mark.parse(line);
    if (m == null) continue;
    if (m.opens) {
      if (m.kind == 's') {
        days[_dayOf(DateTime.fromMillisecondsSinceEpoch(m.wall))]?.starts++;
      }
      open = m;
      seg = m;
      net = null;
    } else if (m.kind == 'e') {
      final s = seg;
      if (open != null && s != null) addInterval(s.wall, duration(s, m), net);
      open = null;
      seg = null;
      net = null;
    } else if (m.net && open != null) {
      final s = seg;
      if (s != null) addInterval(s.wall, duration(s, m), net);
      seg = m;
      net = m.kind;
    }
  }
  final s = open;
  final g = seg;
  // Под отметкой — процессорное время службы (`usage_cpu.dart`).
  final a = alive == null ? null : _Mark.parse(alive.split('\n').first);
  if (s != null &&
      g != null &&
      a != null &&
      a.elapsed >= s.elapsed &&
      a.wall >= s.wall &&
      a.elapsed >= g.elapsed) {
    addInterval(g.wall, a.elapsed - g.elapsed, net);
  }
  for (final d in days.values) {
    if (d.seconds > 86400) d.seconds = 86400;
    if (d.wifiSeconds > d.seconds) d.wifiSeconds = d.seconds;
    if (d.cellSeconds > d.seconds) d.cellSeconds = d.seconds;
  }
  return days.values.toList()..sort((x, y) => x.day.compareTo(y.day));
}

/// Файлы счётчиков на устройстве.
class UsageCounterFiles {
  UsageCounterFiles(this.dir);

  final Directory dir;

  File get journal => File('${dir.path}/$kUsageJournalFile');
  File get alive => File('${dir.path}/$kUsageAliveFile');
  File get since => File('${dir.path}/$kUsageSinceFile');

  /// Текст файла каталога счётчиков (события, последние значения, отметки
  /// первого подключения); нет файла или не читается — `null`.
  Future<String?> readText(String name) async {
    try {
      final f = File('${dir.path}/$name');
      if (await f.exists()) return await f.readAsString();
    } catch (_) {}
    return null;
  }

  /// Каталог `no_backup/usage_stats` — сосед `filesDir` (так его строит
  /// Android: `dataDir/no_backup`). Без канала (юнит-тесты) — null.
  static Future<UsageCounterFiles?> locate() async {
    try {
      final files = await BoxVpnClient().getFilesDir();
      if (files == null || files.isEmpty) return null;
      return UsageCounterFiles(
          Directory('${Directory(files).parent.path}/no_backup/$kUsageStatsDir'));
    } catch (_) {
      return null;
    }
  }

  /// Начало счёта: первый запуск версии со счётчиками. Пишется один раз.
  Future<DateTime> ensureSince(DateTime now) async {
    try {
      if (await since.exists()) {
        final v = DateTime.tryParse((await since.readAsString()).trim());
        if (v != null) return v;
      }
      await dir.create(recursive: true);
      await since.writeAsString(now.toIso8601String());
    } catch (_) {}
    return now;
  }

  Future<List<UsageDay>> read(DateTime now,
      {int windowDays = kUsageWindowDaysOff}) async {
    final start = await ensureSince(now);
    String journalText = '';
    String? aliveText;
    try {
      if (await journal.exists()) journalText = await journal.readAsString();
      if (await alive.exists()) aliveText = (await alive.readAsString()).trim();
    } catch (_) {}
    return reduceUsageJournal(
      journal: journalText,
      alive: aliveText,
      now: now,
      windowDays: windowDays,
      since: start,
    );
  }
}
