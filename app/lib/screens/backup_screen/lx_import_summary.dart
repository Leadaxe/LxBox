import '../../services/l10n/locale_controller.dart';
import '../../services/lx_backup.dart';
import '../../services/lx_backup_import.dart';

/// §641 — сколько правил приёмника снял импорт: `count` предупреждения
/// [kWarnRulesReplaced] (detail `rules: <count>`, §640). 0 — замены не было:
/// файл без ключа `rules` или правил у приёмника не было.
int lxRulesReplacedCount(List<LxBackupWarning> warnings) {
  for (final w in warnings) {
    if (w.code != kWarnRulesReplaced) continue;
    final colon = w.detail.lastIndexOf(':');
    return int.tryParse(w.detail.substring(colon + 1).trim()) ?? 0;
  }
  return 0;
}

/// §641 — строки превью импорта LX Backup до применения.
///
/// [parsed] — `plan.file`: предупреждения плана в нём уже есть, и
/// [kWarnRulesReplaced] несёт число правил приёмника. Этот код — не отказ, а
/// будущая замена: в «Not applied as-is:» его нет, о нём говорит последняя
/// строка.
List<String> lxImportPreviewLines(LxBackupFile parsed) {
  final lines = <String>[
    getLocalText.s(
      "From %s %s",
      parsed.exportedByApp,
      parsed.exportedByVersion,
    ),
    // §393 B5 — Направления названы отдельной строкой: они не «часть
    // правил», а создаваемые сущности, и пользователь вправе увидеть,
    // сколько их заведётся, ДО применения.
    if (parsed.directions.isNotEmpty)
      getLocalText.s("Directions: %d", parsed.directions.length),
    // §393 C9 — цепочки хопов: тоже создаваемые сущности, и их число
    // пользователь вправе увидеть ДО применения.
    if (parsed.chains.isNotEmpty)
      getLocalText.s("Chains: %d", parsed.chains.length),
    // Фича 033 (задача 782 W3) — группы из ссылок: создаваемые сущности.
    if (parsed.groups.isNotEmpty)
      getLocalText.s("Auto groups: %d", parsed.groups.length),
    getLocalText.s("Rules: %d", parsed.rules.length),
    getLocalText.s("Subscriptions: %d", parsed.subscriptions.length),
    // §401 — одиночные узлы и члены папок: до этого их разбирали и не
    // применяли, и пользователь не видел ни строки о том, что приехало.
    if (parsed.servers.isNotEmpty)
      getLocalText.s("Servers: %d", parsed.servers.length),
    getLocalText.s("Variables: %d", parsed.vars.length),
    // §393 B8/B9 — секции, которые теперь применяются: пользователь должен
    // увидеть их ДО применения, а не обнаружить постфактум чужой DNS-сервер
    // в списке.
    if (parsed.dns != null && !parsed.dns!.isEmpty)
      getLocalText.s(
        "DNS entries: %d",
        parsed.dns!.servers.length + parsed.dns!.rules.length,
      ),
    if (parsed.warp.isNotEmpty)
      getLocalText.s("WARP accounts: %d", parsed.warp.length),
  ];
  final notApplied = [
    for (final w in parsed.warnings)
      if (w.code != kWarnRulesReplaced) w,
  ];
  if (notApplied.isNotEmpty) {
    lines.add('');
    lines.add(getLocalText.s("Not applied as-is:"));
    for (final w in notApplied.take(8)) {
      lines.add('• ${_warningText(w)}');
    }
    if (notApplied.length > 8) {
      lines.add('… +${notApplied.length - 8}');
    }
  }
  lines.add('');
  // §640 — файл без ключа `rules` правил приёмника не трогает.
  final replaced = lxRulesReplacedCount(parsed.warnings);
  lines.add(
    !parsed.rulesDeclared
        ? getLocalText.s("This file has no rules. The current rules stay.")
        : replaced > 0
        ? getLocalText.s("Importing replaces the current %d rule(s).", replaced)
        : getLocalText.s("Importing adds the file's rules."),
  );
  return lines;
}

/// §641 — итог импорта LX Backup одной строкой для снека: что применилось, по
/// видам, только ненулевое; затем замена правил и неприменённое.
///
/// Правила считаются по файлу, остальное — по счётчикам применения [r]:
/// повторный импорт того же файла ничего не добавляет и говорит об этом.
String lxImportSnackText(LxImportResult r) {
  final file = r.file;
  // §641 — замена правил приёмника не отказ: в «не применено» не идёт, а
  // названа отдельно.
  final replaced = lxRulesReplacedCount(file.warnings);
  final skipped = file.warnings
      .where((w) => w.code != kWarnRulesReplaced)
      .length;
  final rules = file.rules.length;
  final applied = [
    if (rules > 0) getLocalText.s("rules: %d", rules),
    if (r.appliedDirections > 0)
      getLocalText.s("directions: %d", r.appliedDirections),
    if (r.appliedSubscriptions > 0)
      getLocalText.s("subscriptions: %d", r.appliedSubscriptions),
    if (r.appliedServers > 0) getLocalText.s("servers: %d", r.appliedServers),
    if (r.appliedFolders > 0) getLocalText.s("folders: %d", r.appliedFolders),
    if (r.appliedChains > 0) getLocalText.s("chains: %d", r.appliedChains),
    if (r.appliedGroups > 0) getLocalText.s("auto groups: %d", r.appliedGroups),
    if (r.appliedSettings > 0)
      getLocalText.s("settings: %d", r.appliedSettings),
  ].join(', ');
  final tail = [
    if (replaced > 0) getLocalText.s("Rules replaced: %d", replaced),
    if (skipped > 0) getLocalText.s("Not applied: %d", skipped),
  ];
  if (applied.isEmpty && tail.isEmpty) {
    return _isEmptyFile(file)
        ? getLocalText.s("Nothing to import: the file is empty.")
        : getLocalText.s("Import finished: nothing has changed.");
  }
  final head = applied.isEmpty && replaced == 0
      ? getLocalText.s("Nothing imported")
      : getLocalText.s("Imported");
  return [
    head,
    if (applied.isNotEmpty) applied[0].toUpperCase() + applied.substring(1),
    ...tail,
  ].join('. ');
}

/// Сколько показывать [text]: строку длиннее 60 знаков (по-китайски — 30: один
/// знак там несёт больше) за 4 секунды не прочесть.
Duration lxImportSnackDuration(String text) {
  final limit = LocaleController.I.effectiveTag.startsWith('zh') ? 30 : 60;
  return Duration(seconds: text.length > limit ? 10 : 4);
}

bool _isEmptyFile(LxBackupFile f) =>
    f.rules.isEmpty &&
    f.directions.isEmpty &&
    f.subscriptions.isEmpty &&
    f.servers.isEmpty &&
    f.folders.isEmpty &&
    f.chains.isEmpty &&
    f.groups.isEmpty &&
    f.vars.isEmpty &&
    (f.dns?.isEmpty ?? true) &&
    f.warp.isEmpty &&
    f.mixins.isEmpty &&
    f.nativePrefs.isEmpty &&
    (f.routeFinal ?? '').isEmpty;

/// Строка предупреждения: у неясной цели (контракт 1.1.232) — что случилось с
/// записью, у прочих — что затронуто.
String _warningText(LxBackupWarning w) {
  if (w.code != kWarnUnknownOutbound || w.reason != kTargetReasonAmbiguous) {
    return w.detail;
  }
  return w.kind == kTargetKindDnsServer
      ? getLocalText.s(
          "%s — it is unclear which of the servers with this name is meant, the DNS server is imported turned off",
          w.detail)
      : getLocalText.s(
          "%s — it is unclear which of the servers with this name is meant, the rule is imported turned off",
          w.detail);
}
