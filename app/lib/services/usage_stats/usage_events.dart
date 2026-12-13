import 'package:flutter/services.dart';

import '../../vpn/platform_channels.dart';
import 'usage_counters.dart';

/// Статистика использования, этап 2 — суточные счётчики событий.
///
/// Счёт ведёт Kotlin (`UsageEvents.kt`): файл на процесс, один писатель —
/// `events.bg` сервиса (`:bg`) и `events.ui` стороны окна (`:ui`: Kotlin окна,
/// Dart окна и фонового прохода подписок через метод канала `usageEvent`).
/// Строка файла: `<yyyy-MM-dd> <номер> <число>`. Вид сети для сбоев (+1 Wi-Fi,
/// +2 мобильная) Kotlin берёт сам в момент события. Окно только читает и
/// сводит по полным суткам периода.
///
/// Хранятся только номер и число: ни текстов ошибок, ни адресов, ни имён.

const kUsageEventFiles = ['events.bg', 'events.ui'];
const kUsageStateFile = 'state.ui';
const kUsageNewbieFile = 'newbie';
const kUsageFirstStartFile = 'first_start';

const _channel = MethodChannel(PlatformChannels.methods);

/// Событие номера словаря [n]. [split] — сбой: Kotlin добавит +1 (Wi-Fi) или
/// +2 (мобильная сеть) по виду сети сейчас. Одна строка в месте события: не
/// ждёт, не бросает, не задерживает то, что считает.
void usageEvent(int n, {bool split = false}) {
  try {
    _channel
        .invokeMethod<void>('usageEvent', {'n': n, 'split': split})
        .catchError((Object _) {});
  } catch (_) {}
}

/// Последнее значение стороны окна: выбор сервера (10), доля неотвечающих
/// серверов (953); [once] — значение не перезаписывается (958).
void usageState(String key, int value, {bool once = false}) {
  try {
    _channel
        .invokeMethod<void>(
            'usageState', {'key': key, 'value': value, 'once': once})
        .catchError((Object _) {});
  } catch (_) {}
}

String usageDayKey(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

final _dayRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// Строки файла событий → сутки → номер → число. Нечитаемое пропускается.
Map<String, Map<int, int>> parseUsageEvents(String text) {
  final out = <String, Map<int, int>>{};
  for (final line in text.split('\n')) {
    final p = line.trim().split(' ');
    if (p.length != 3 || !_dayRe.hasMatch(p[0])) continue;
    final n = int.tryParse(p[1]);
    final c = int.tryParse(p[2]);
    if (n == null || c == null || n <= 0 || c <= 0) continue;
    final m = out.putIfAbsent(p[0], () => <int, int>{});
    m[n] = (m[n] ?? 0) + c;
  }
  return out;
}

/// Частоты событий за период: сумма по полным суткам [days] из всех файлов
/// [texts], делённая на число суток. Ноль не попадает.
Map<int, num> usageEventRates(Iterable<String> texts, List<UsageDay> days) {
  if (days.isEmpty) return const {};
  final keys = {for (final d in days) usageDayKey(d.day)};
  final sum = <int, int>{};
  for (final t in texts) {
    for (final e in parseUsageEvents(t).entries) {
      if (!keys.contains(e.key)) continue;
      for (final c in e.value.entries) {
        sum[c.key] = (sum[c.key] ?? 0) + c.value;
      }
    }
  }
  return {
    for (final e in sum.entries)
      if (e.value > 0) e.key: e.value / days.length,
  };
}

/// Доля времени туннеля на Wi-Fi (950) и на мобильной сети (951) за период.
/// Без времени туннеля — ничего.
Map<int, num> usageNetworkShares(List<UsageDay> days) {
  final total = days.fold<int>(0, (s, d) => s + d.seconds);
  if (total <= 0) return const {};
  final wifi = days.fold<int>(0, (s, d) => s + d.wifiSeconds);
  final cell = days.fold<int>(0, (s, d) => s + d.cellSeconds);
  return {950: wifi / total, 951: cell / total};
}

/// Файл последних значений: `<ключ> <число>`.
Map<String, int> parseUsageState(String text) {
  final out = <String, int>{};
  for (final line in text.split('\n')) {
    final p = line.trim().split(' ');
    if (p.length != 2) continue;
    final v = int.tryParse(p[1]);
    if (v != null) out[p[0]] = v;
  }
  return out;
}

/// Ключ, который этап отправки ставит после отчёта с 958/959: «один раз»
/// уже ушёл, больше не отправлять и не пересчитывать.
const kUsageOnceSentKey = 'once_sent';

/// Выбор сервера (10) и доля неотвечающих (953) из последних значений.
Map<int, num> usageStateFeatures(Map<String, int> state) => {
      10: ?state['pick'],
      953: ?state['silent'],
    };

/// «Уходит один раз» — откуда первый сервер (958) и дней от установки до
/// первого подключения (959). Только у новичка: установка не обновлялась до
/// первого запуска окна ([newbie] = `1`) и туннель уже поднимался
/// ([firstStart] = `<wall_ms> <install_ms>`). У прежних установок прошлого не
/// узнать — записей нет вовсе. 958 — только если источник первого сервера
/// отмечен.
Map<int, num> usageOnceFeatures({
  String? newbie,
  String? firstStart,
  required Map<String, int> state,
}) {
  if (newbie?.trim() != '1') return const {};
  if (state.containsKey(kUsageOnceSentKey)) return const {};
  final p = (firstStart ?? '').trim().split(' ');
  if (p.length != 2) return const {};
  final first = int.tryParse(p[0]);
  final inst = int.tryParse(p[1]);
  if (first == null || inst == null || first < inst) return const {};
  DateTime day(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return DateTime(t.year, t.month, t.day);
  }

  // Календарные сутки (в днях, не в часах: переход на летнее время).
  final a = day(inst), b = day(first);
  final days = DateTime.utc(b.year, b.month, b.day)
      .difference(DateTime.utc(a.year, a.month, a.day))
      .inDays;
  final code = days <= 0
      ? 0
      : days <= 3
          ? 1
          : days <= 7
              ? 4
              : 8;
  return {
    959: code,
    958: ?state['first_server'],
  };
}

/// Откуда первый сервер (958): коды словаря.
abstract final class UsageFirstServer {
  static const warp = 1;
  static const subscription = 2;
  static const pastedLink = 3;
  static const publicList = 4;
  static const other = 5;
}

/// Первый добавленный сервер: запоминается один раз (Kotlin не
/// перезаписывает ключ). Отчёт берёт его только у новичка.
void usageFirstServer(int code) => usageState('first_server', code, once: true);

/// Доля серверов без ответа по последней проверке (953): 0 — меньше 30 %,
/// 1 — 30–70 %, 2 — больше 70 %. [delays] — задержки проверенных серверов,
/// `-1` — не ответил. Пусто — `null`.
int? usageSilentShareCode(Iterable<int> delays) {
  var all = 0, silent = 0;
  for (final d in delays) {
    all++;
    if (d < 0) silent++;
  }
  if (all == 0) return null;
  final share = silent / all;
  if (share < 0.3) return 0;
  if (share <= 0.7) return 1;
  return 2;
}

/// Смены выбранного сервера у автогрупп Направлений ([autoTags]) между двумя
/// снимками групп ядра: `(group, from, to)` — тег автогруппы, сервер до и
/// после. Снимок до — тот же туннель ([before] пуст после остановки), пустой
/// выбор (группа ещё не проверена) не в счёт.
///
/// Считается только автогруппа, на которую указывает её Направление в обоих
/// снимках (выбран Auto): при сервере, выбранном руками, автогруппа
/// переключается вхолостую, трафик её не видит. Общий источник для счётчика
/// 952 и события автоматизации `ACTIVE_NODE_CHANGED` с `reason=urltest`.
List<({String group, String from, String to})> autoGroupSwitches(
  Map<String, String> before,
  Map<String, String> after,
  Set<String> autoTags,
) {
  final out = <({String group, String from, String to})>[];
  for (final tag in autoTags) {
    if (!tag.endsWith('-auto')) continue;
    final dir = tag.substring(0, tag.length - '-auto'.length);
    if (before[dir] != tag || after[dir] != tag) continue;
    final was = before[tag], now = after[tag];
    if (was == null || now == null || was.isEmpty || now.isEmpty) continue;
    if (was != now) out.add((group: tag, from: was, to: now));
  }
  return out;
}

/// Переключения Auto (952) между двумя снимками групп ядра — число
/// [autoGroupSwitches].
int usageAutoSwitches(
  Map<String, String> before,
  Map<String, String> after,
  Set<String> autoTags,
) =>
    autoGroupSwitches(before, after, autoTags).length;

/// Выбор сервера в Направлении [direction] (10): 0 — Auto (её автогруппа
/// `<тег>-auto`), 2 — напрямую, 1 — сервер выбран руками; `null` — выбора
/// нет.
int? usagePickCode(String? direction, String? selected) {
  if (direction == null || selected == null || selected.isEmpty) return null;
  if (selected == '$direction-auto') return 0;
  if (selected == 'direct-out') return 2;
  return 1;
}
