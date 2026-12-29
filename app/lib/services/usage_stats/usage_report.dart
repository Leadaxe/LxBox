import 'usage_counters.dart';
import 'usage_dictionary.dart';

/// Статистика использования — отчёт ровно в том виде, в каком он уйдёт на
/// сервер (раздел «The report» задачи статистики). В этом этапе отправки нет:
/// отчёт только показывается на экране «See what is sent».
///
/// Поля `id` нет: ID создаётся при включении статистики, а включить её пока
/// нельзя. В именах полей и значениях нет слов «vpn» и «proxy».

/// Что известно о приложении и устройстве.
class UsageReportContext {
  const UsageReportContext({
    required this.version,
    required this.channel,
    required this.sdk,
    required this.lang,
    this.sysLang,
    this.region,
    this.appRegion,
    this.installed,
    this.asOf,
  });

  final String version;

  /// `github` / `play` / `fdroid` / `other`.
  final String channel;
  final int sdk;
  final String lang;

  /// Язык из настроек телефона (`ru`, `fil`); `null` — поля нет.
  final String? sysLang;

  /// Регион из настроек телефона (`RU`, `419`); `null` — поля нет.
  final String? region;

  /// Регион, по которому решило приложение (`UsageRegion.effective()`): `RU`;
  /// `''` — региона нет; `null` — поля нет.
  final String? appRegion;

  /// Время первой установки; в отчёт — день, пока с установки меньше 30
  /// дней, дальше только месяц.
  final DateTime? installed;

  /// Сегодня — от него считается возраст установки, когда в отчёте нет дней
  /// (предпросмотр в день установки).
  final DateTime? asOf;
}

/// Значение с шагом [step] (0,05 у долей): целым числом, если оно целое.
num roundToStep(double x, int perUnit) {
  final r = (x * perUnit).round();
  if (r % perUnit == 0) return r ~/ perUnit;
  return r / perUnit;
}

/// Один знак после запятой.
num oneDecimal(double x) => roundToStep(x, 10);

/// Нижняя граница корзины записи [e] для числа [count].
int bucketOf(UsageEntry e, int count) {
  final bounds = e.values.map((v) => v.code).toList()..sort();
  final step = e.step;
  if (step != null && count > step) {
    // Последняя корзина кончается на [step]; дальше шаги по [step]:
    // 1001–2000 → 1001, 2001–3000 → 2001, … не выше [UsageEntry.max].
    final lower = (count - 1) ~/ step * step + 1;
    final max = e.max?.toInt();
    return max != null && lower > max ? max : lower;
  }
  var out = bounds.isEmpty ? 0 : bounds.first;
  for (final b in bounds) {
    if (count >= b) out = b;
  }
  return out;
}

/// Уровень изменения группы: доля изменённых настроек → 0, 20, 50, 70, 100.
int levelOf(double share) {
  if (share <= 0) return 0;
  if (share <= 0.2) return 20;
  if (share <= 0.5) return 50;
  if (share <= 0.7) return 70;
  return 100;
}

/// Значение записи [e] для отчёта из сырого [raw]: число для `flag`/`choice`,
/// количество для `bucket`, доля 0–1 для `level` и `share`, частота в сутки
/// для `rate`.
num encodeValue(UsageEntry e, num raw) {
  switch (e.type) {
    case UsageEntryType.flag:
      return raw == 0 ? 0 : 1;
    case UsageEntryType.choice:
      return raw.toInt();
    case UsageEntryType.bucket:
      return bucketOf(e, raw.toInt());
    case UsageEntryType.level:
      return levelOf(raw.toDouble());
    case UsageEntryType.share:
      return roundToStep(raw.toDouble().clamp(0, 1).toDouble(), 20);
    case UsageEntryType.rate:
      final max = (e.max ?? 1000).toDouble();
      final v = raw.toDouble();
      return oneDecimal(v < 0 ? 0 : (v > max ? max : v));
  }
}

/// Отчёт. [features] — сырые значения записей по номеру; уходят только
/// отличные от умолчания (у записи без умолчания — всегда).
Map<String, Object?> buildUsageReport({
  required UsageDictionary dictionary,
  required UsageReportContext context,
  required List<UsageDay> days,
  required Map<int, num> features,
}) {
  final f = <String, num>{};
  for (final e in dictionary.entries) {
    if (e.retired) continue;
    final raw = features[e.number];
    if (raw == null) continue;
    final v = encodeValue(e, raw);
    if (e.hasDefault && v == e.defaultValue) continue;
    f['${e.number}'] = v;
  }
  final inst = context.installed;
  final report = <String, Object?>{
    'p': dictionary.product,
    'v': context.version,
    'ch': context.channel,
    'sdk': context.sdk,
    'lang': context.lang,
    'sys_lang': ?context.sysLang,
    'region': ?context.region,
    'app_region': ?context.appRegion,
    if (inst != null)
      'inst': usageInstallMark(
          inst, days.isNotEmpty ? days.last.day : context.asOf),
  };
  if (days.isNotEmpty) {
    final active = days.where((d) => d.active).length;
    final share =
        days.fold<double>(0, (s, d) => s + d.seconds / 86400) / days.length;
    final starts = days.fold<int>(0, (s, d) => s + d.starts) / days.length;
    report.addAll({
      'from': _date(days.first.day),
      'to': _date(days.last.day),
      'days': days.length,
      'active_days': active,
      'act': days.map((d) => d.active ? '1' : '0').join(),
      'on_share': roundToStep(share.clamp(0, 1).toDouble(), 20),
      'starts_per_day': oneDecimal(starts),
    });
  }
  report['f'] = f;
  return report;
}

/// Дата первой установки для шапки: меньше 30 дней до [asOf] (последний день
/// отчёта; без дней — сегодня) — `ГГГГ-ММ-ДД`, иначе `ГГГГ-ММ`. Граница
/// считается от последнего дня отчёта, чтобы повторная отправка того же
/// отчёта давала то же значение. Без [asOf] — месяц.
String usageInstallMark(DateTime installed, DateTime? asOf) {
  final month =
      '${installed.year}-${installed.month.toString().padLeft(2, '0')}';
  if (asOf == null) return month;
  final age = DateTime.utc(asOf.year, asOf.month, asOf.day)
      .difference(
          DateTime.utc(installed.year, installed.month, installed.day))
      .inDays;
  return age < 30 ? _date(installed) : month;
}

String _date(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
