import 'dart:convert';

import '../config/consts.dart'
    show kBlockOutboundTag, kDirectOutboundTag;
import '../models/custom_rule.dart';
import '../models/dns_ref.dart';
import '../models/parser_config.dart';
import '../models/record_codec.dart';
import 'builder/rule_order.dart' show nextUserRuleNum;
import 'copy_names.dart' show nextCopyLabel;
import 'dns/preset_full_names.dart';
import 'json_clone.dart' show deepCloneJson;
import 'parser/uri_utils.dart' show newUuidV4;
import 'storage_migration/legacy_form_v0.dart'
    show readLegacyCustomRule, readLegacyDnsRule, readLegacyDnsServer;

/// §396 — обмен правилами роутинга файлом (export/import выбранных правил).
///
/// Wire-format — конверт, симметричный бэкапу (`backup_service.dart`):
///
/// ```json
/// {
///   "app": "lxbox",
///   "kind": "rules",
///   "format": 2,
///   "created_at": "<ISO8601 UTC>",
///   "source_app_version": "2.23.3+22303",
///   "rules": [ { "kind": …, "id": …, "name": …, "enabled": …, "body": … } ],
///   "dns_servers": [ { "kind": "user", "tag": …, "body": … } ],
///   "dns_rules": [ { "kind": "user", "name": …, "body": … } ]
/// }
/// ```
///
/// §439 — `format: 2`: элементы — записи хранения 1.0, их пишет и читает кодек
/// записей (`models/record_codec.dart`). Файл правил — обмен между
/// установками LxBox, поэтому поля LxBox (`verbatim`, `update_interval_hours`,
/// `description`, `vars` сервера) едут все. `format: 1` (форма хранения
/// 2.23.2) читают замороженные читатели `legacy_form_v0.dart`.
///
/// Экспорт пишет правила as is (включая `id`/`enabled`/`num`) — вся санация
/// на стороне импорта: id перегенерируется, чужая ось `num` не переносится,
/// висячие ссылки лечатся (§5 спеки).

/// Версия схемы конверта, которую пишет экспорт. Читатель отвергает
/// `format` выше неё — файл из более новой версии приложения может нести
/// несовместимую семантику полей.
const int kRulesExportFormatVersion = 2;

/// `format` файлов до §439: элементы в форме хранения 2.23.2.
const int kRulesFormatLegacy = 1;

/// Дефолт лечения висячего outbound-тега — тот же, что у удаления Направления
/// (`SettingsStorage.deleteDirection`, §202): основное Направление, существует всегда.
const String kImportOutboundFallback = 'vpn-1';

/// Build JSON-строки экспорта для выбранных правил (+ опциональные
/// DNS-секции второго экрана) — записями хранения.
String buildRulesExport(
  List<CustomRule> rules, {
  String? appVersion,
  List<DnsServerRef> dnsServers = const [],
  List<DnsRuleRef> dnsRules = const [],
}) =>
    const JsonEncoder.withIndent('  ').convert(_rulesExportMap(rules,
        appVersion: appVersion,
        dnsServers: dnsServers,
        dnsRules: dnsRules,
        createdAt: true));

/// Задача 819 — тот же конверт для ссылки: компактный, без `created_at`
/// (длина ссылки ограничена, дата создания в ней ничего не даёт).
String buildRulesLinkJson(
  List<CustomRule> rules, {
  String? appVersion,
  List<DnsServerRef> dnsServers = const [],
  List<DnsRuleRef> dnsRules = const [],
}) =>
    jsonEncode(_rulesExportMap(rules,
        appVersion: appVersion,
        dnsServers: dnsServers,
        dnsRules: dnsRules,
        createdAt: false));

Map<String, dynamic> _rulesExportMap(
  List<CustomRule> rules, {
  required String? appVersion,
  required List<DnsServerRef> dnsServers,
  required List<DnsRuleRef> dnsRules,
  required bool createdAt,
}) {
  return <String, dynamic>{
    'app': 'lxbox',
    'kind': 'rules',
    'format': kRulesExportFormatVersion,
    if (createdAt) 'created_at': DateTime.now().toUtc().toIso8601String(),
    if (appVersion != null && appVersion.isNotEmpty)
      'source_app_version': appVersion,
    'rules': [for (final r in rules) ruleToRecord(r)],
    if (dnsServers.isNotEmpty)
      'dns_servers': [for (final s in dnsServers) dnsServerToRecord(s)],
    if (dnsRules.isNotEmpty)
      'dns_rules': [for (final r in dnsRules) dnsRuleToRecord(r)],
  };
}

/// Suggested filename экспорта: `lxbox-rules-{YYYYMMDD-HHMM}.json`
/// (образец — `BackupService.suggestedFilename`).
String suggestedRulesFilename() {
  final now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final date = '${now.year}${two(now.month)}${two(now.day)}'
      '-${two(now.hour)}${two(now.minute)}';
  return 'lxbox-rules-$date.json';
}

/// Распарсенный конверт импорта. Элементы [rawRules] намеренно dynamic —
/// per-element валидация (вплоть до «мусор, пропустить») живёт в
/// [sanitizeImportedRule], чтобы один битый элемент не ронял весь файл.
class RulesImportContents {
  const RulesImportContents({
    this.format = kRulesExportFormatVersion,
    this.createdAt,
    this.sourceAppVersion,
    required this.rawRules,
    this.rawDnsServers = const [],
    this.rawDnsRules = const [],
  });

  /// `format` конверта: форма элементов ([kRulesFormatLegacy] — 2.23.2).
  final int format;

  final DateTime? createdAt;
  final String? sourceAppVersion;
  final List<dynamic> rawRules;

  /// Опциональные DNS-секции конверта (`dns_servers[]` / `dns_rules[]`).
  final List<dynamic> rawDnsServers;
  final List<dynamic> rawDnsRules;
}

/// Parse + validate конверта. Throws [FormatException] на нечитаемый файл.
/// Тексты — как у `BackupService.parseImport`: английские, UI показывает
/// `e.message` в снекбаре as is.
RulesImportContents parseRulesImport(String raw) {
  final dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    throw const FormatException(
        'Not a valid JSON file. Make sure you picked a LxBox rules file.');
  }

  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Rules file root must be a JSON object.');
  }

  final app = decoded['app']?.toString();
  final kind = decoded['kind']?.toString();
  if (app != 'lxbox' || kind != 'rules') {
    // kind: backup — самая вероятная путаница: подсказываем, куда его нести.
    if (app == 'lxbox' && kind == 'backup') {
      throw const FormatException(
          'This is a LxBox backup file — restore it via Settings → Backup.');
    }
    throw const FormatException(
        'Not a LxBox rules file (missing or invalid app/kind markers).');
  }

  final format = decoded['format'];
  if (format is! int || format < 1) {
    throw const FormatException('Rules file has no valid format version.');
  }
  if (format > kRulesExportFormatVersion) {
    throw const FormatException(
        'Rules file is from a newer app version. Update LxBox and retry.');
  }

  final rules = decoded['rules'] ?? const <dynamic>[];
  // Контракт (BACKUP.md §12): пустой `rules[]` законен, если в файле есть
  // DNS-секции, — так выглядит экспорт одного DNS (§398).
  bool nonEmptyList(Object? v) => v is List && v.isNotEmpty;
  if (rules is! List ||
      (rules.isEmpty &&
          !nonEmptyList(decoded['dns_servers']) &&
          !nonEmptyList(decoded['dns_rules']))) {
    throw const FormatException('Rules file contains no rules.');
  }

  DateTime? createdAt;
  final createdRaw = decoded['created_at']?.toString();
  if (createdRaw != null) {
    createdAt = DateTime.tryParse(createdRaw);
  }

  final dnsServers = decoded['dns_servers'];
  final dnsRules = decoded['dns_rules'];

  return RulesImportContents(
    format: format,
    createdAt: createdAt,
    sourceAppVersion: decoded['source_app_version']?.toString(),
    rawRules: rules,
    rawDnsServers: dnsServers is List ? dnsServers : const [],
    rawDnsRules: dnsRules is List ? dnsRules : const [],
  );
}

/// Теги DNS-серверов, на которые ссылаются правила (`dns.serverTag` +
/// `resolve.serverTag`). Экспорт предотмечает ими секцию DNS servers.
Set<String> referencedDnsServerTags(Iterable<CustomRule> rules) {
  final tags = <String>{};
  for (final r in rules) {
    final dnsTag = r.dns?.serverTag;
    if (dnsTag != null && dnsTag.isNotEmpty) tags.add(dnsTag);
    final resolveTag = r.resolve?.serverTag;
    if (resolveTag != null && resolveTag.isNotEmpty) tags.add(resolveTag);
  }
  return tags;
}

/// Типизированное предупреждение санации — текст рендерит UI через
/// `getLocalText` (§285: сервис строк не показывает).
enum ImportRuleWarningKind {
  /// `outbound` (или preset-override) ссылался на несуществующее Направление —
  /// заменён на [kImportOutboundFallback], правило выключено.
  outboundMissing,

  /// Задача 819, контракт (файл обмена правил): у правила-дерева нет цели —
  /// ставится [kImportOutboundFallback], правило выключено.
  outboundEmpty,

  /// `dns.serverTag` ссылался на несуществующий DNS-сервер — DNS-опция
  /// выключена, тег очищен (`forceIpv4` сохранён — глушилке §256 сервер
  /// не нужен).
  dnsServerMissing,

  /// `resolve.serverTag` ссылался на несуществующий DNS-сервер — сброшен
  /// в '' (= auto, §247).
  resolveServerMissing,
}

class ImportRuleWarning {
  const ImportRuleWarning(this.kind, this.missingTag);

  final ImportRuleWarningKind kind;

  /// Тег, которого не оказалось у получателя (для подстановки в текст).
  final String missingTag;
}

/// Причина, по которой элемент файла неимпортируем (disabled в превью).
enum ImportRuleRejectReason {
  /// Элемент — не объект или `kind` не из известного enum'а (файл от более
  /// новой версии с новым видом правил; остальные элементы живы).
  unsupportedEntry,

  /// §398 — пресеты вне обмена: пресет есть у каждого получателя (он из
  /// шаблона приложения), переносить нечего. Файлы v2.20.11 могли нести
  /// пресет в `rules[]` — отвергаем на импорте.
  presetNotTransferable,

  /// preset: `presetId` отсутствует в шаблоне получателя.
  unknownPreset,
}

/// Итог санации одного элемента `rules[]`.
class SanitizedImportRule {
  const SanitizedImportRule({
    this.rule,
    required this.displayLabel,
    this.warnings = const [],
    this.rejectReason,
    this.needsSrsDownload = false,
    this.renamedFrom,
  });

  /// Готовое к вставке правило (id уже перегенерирован). null → см.
  /// [rejectReason].
  final CustomRule? rule;

  /// Имя для строки превью: name из файла; для preset — live-label шаблона
  /// получателя (fallback: name/presetId из файла).
  final String displayLabel;

  final List<ImportRuleWarning> warnings;
  final ImportRuleRejectReason? rejectReason;

  /// Правилу нужен `.srs`-файл (CustomRuleSrs или preset с remote
  /// rule_set'ами) — приезжает выключенным, юзеру нужен ☁ (паттерн
  /// `_copyPreset`).
  final bool needsSrsDownload;

  /// Имя из файла, если оно было занято и правило приезжает под новым
  /// именем ([displayLabel], решение владельца 21.12.2026); иначе null.
  final String? renamedFrom;

  bool get importable => rule != null;
}

/// Санация одного элемента `rules[]` (§5 спеки §396).
///
/// [directionTags] — теги ВСЕХ Направлений получателя (включая выключенные: ссылку
/// на выключенное Направление лечит существующая механика варнингов §274/§277).
/// [dnsServerTags] — union storage-refs ∪ template (источник дропдауна §117).
/// [existingNames] — видимые имена правил получателя (`visibleRuleNames`,
/// §279). Совпадение → правило приезжает под следующим свободным именем
/// «X → X #2, X #N → X #N+1» ([nextCopyLabel], решение владельца 21.12.2026;
/// раньше §398 такой элемент пропускал). Вызывающий добавляет в набор имена
/// уже выбранных элементов файла — см. [sanitizeImportedRules].
///
/// [format] — `format` конверта ([RulesImportContents.format]).
///
/// `num` здесь НЕ трогается — это забота [insertImportedRule].
SanitizedImportRule sanitizeImportedRule(
  dynamic rawEntry, {
  required Set<String> directionTags,
  required Set<String> dnsServerTags,
  required WizardTemplate template,
  Set<String> existingNames = const {},
  int format = kRulesExportFormatVersion,
  PresetFullNames? names,
}) {
  if (rawEntry is! Map<String, dynamic>) {
    return const SanitizedImportRule(
      displayLabel: '',
      rejectReason: ImportRuleRejectReason.unsupportedEntry,
    );
  }

  final label = rawEntry['name']?.toString() ?? '';
  final parsed = _ruleOfEntry(rawEntry, format);
  if (parsed == null) {
    return SanitizedImportRule(
      displayLabel: label,
      rejectReason: ImportRuleRejectReason.unsupportedEntry,
    );
  }

  // §398 — пресеты вне обмена: пресет есть у каждого получателя (он из
  // шаблона приложения). Файлы v2.20.11 могли нести его в `rules[]`, а
  // вторая копия пресета в списке ещё и неудаляема (seed §264 держит
  // инвариант по presetId) — отвергаем на входе.
  if (parsed.kind == CustomRuleKind.preset) {
    return SanitizedImportRule(
      displayLabel: label.isNotEmpty ? label : parsed.presetId,
      rejectReason: ImportRuleRejectReason.presetNotTransferable,
    );
  }

  final warnings = <ImportRuleWarning>[];
  // Короткие имена серверов и наборов пресета файл приносит от прежних версий.
  var rule = names?.completeRule(parsed) ?? parsed;

  // Занятое видимое имя — не пропуск, а следующее свободное имя копии
  // (решение владельца 21.12.2026: «X или X #NN => X #NN+1»).
  String? renamedFrom;
  if (existingNames.contains(parsed.name)) {
    renamedFrom = parsed.name;
    rule = rule.withName(nextCopyLabel(parsed.name, existingNames.contains));
  }
  var forceDisable = false;

  // ── outbound: тег Направления получателя, спец-теги или пусто («как в шаблоне»).
  final validOutbounds = <String>{
    '',
    kOutboundReject,
    kBlockOutboundTag,
    kDirectOutboundTag,
    ...directionTags,
  };
  final outbound = rule.outbound;
  if (rule is CustomRuleTree &&
      (outbound.isEmpty || _entryHasNoTarget(rawEntry, format))) {
    // Задача 819 (норма контракта): правило без цели приходит выключенным,
    // цель подставляет сторона — основное Направление.
    warnings.add(const ImportRuleWarning(ImportRuleWarningKind.outboundEmpty, ''));
    rule = rule.withOutbound(kImportOutboundFallback);
    forceDisable = true;
  } else if (!validOutbounds.contains(outbound)) {
    warnings.add(
        ImportRuleWarning(ImportRuleWarningKind.outboundMissing, outbound));
    rule = rule.withOutbound(kImportOutboundFallback);
    // Включённое правило сразу погнало бы трафик не туда, куда задумал
    // автор, — выключаем; причина названа в превью (§261: не мутируем молча).
    forceDisable = true;
  }

  // ── dns.serverTag / resolve.serverTag: только inline/srs (у preset DNS
  // живёт в шаблоне). Лечение мутирует копию через type-specific copyWith.
  final dns = rule.dns;
  if (dns != null &&
      dns.serverTag.isNotEmpty &&
      !dnsServerTags.contains(dns.serverTag)) {
    warnings.add(ImportRuleWarning(
        ImportRuleWarningKind.dnsServerMissing, dns.serverTag));
    rule = _withDns(
        rule, dns.copyWith(enabled: false, serverTag: ''));
  }
  final resolve = rule.resolve;
  if (resolve != null &&
      resolve.serverTag.isNotEmpty &&
      !dnsServerTags.contains(resolve.serverTag)) {
    warnings.add(ImportRuleWarning(
        ImportRuleWarningKind.resolveServerMissing, resolve.serverTag));
    rule = _withResolve(rule, resolve.copyWith(serverTag: ''));
  }

  // ── srs: кэша `.srs` у получателя нет — правило приезжает выключенным
  // («tap ☁ to download, then enable», предикат `_copyPreset`). §398 —
  // preset-ветки здесь больше нет: пресеты до этой точки не доходят.
  final needsSrs = rule.allRefs.isNotEmpty; // §757 — наборы дерева
  if (needsSrs || forceDisable) {
    rule = rule.withEnabled(false);
  }

  return SanitizedImportRule(
    rule: rule,
    displayLabel: rule.name,
    warnings: warnings,
    needsSrsDownload: needsSrs,
    renamedFrom: renamedFrom,
  );
}

/// Санация всех элементов `rules[]` файла по порядку. [takenNames] — видимые
/// имена правил получателя; имя каждого принятого элемента добавляется в
/// набор, так что одноимённые записи одного файла приезжают как «X» и
/// «X #2». Набор мутируется.
List<SanitizedImportRule> sanitizeImportedRules(
  List<dynamic> rawRules, {
  required Set<String> directionTags,
  required Set<String> dnsServerTags,
  required WizardTemplate template,
  required Set<String> takenNames,
  int format = kRulesExportFormatVersion,
  PresetFullNames? names,
}) {
  final items = <SanitizedImportRule>[];
  for (final entry in rawRules) {
    final item = sanitizeImportedRule(
      entry,
      directionTags: directionTags,
      dnsServerTags: dnsServerTags,
      template: template,
      existingNames: takenNames,
      format: format,
      names: names,
    );
    if (item.importable) takenNames.add(item.rule!.name);
    items.add(item);
  }
  return items;
}

/// Элемент `rules[]` → правило с новым `id`; `null` — элемент неимпортируем.
///
/// `id` файла не читается: `CustomRule` сам выдаёт новый UUID, и повторный
/// импорт не коллизирует. Элемент без известного `kind` — мусор или вид из
/// более новой версии: его не угадываем как inline. `format: 1` читает
/// замороженный читатель 2.23.2 (поле неверного типа бросает — элемент
/// отвергается), `format: 2` — кодек записей путём хранения: inline-тело,
/// которое модель не выражает, остаётся сырым правилом.
/// Задача 819 — у записи формата 2 нет цели: в теле-объекте нет ни
/// `outbound`, ни `action`. Чтение записи такую цель молча делает direct
/// (норма хранилища), поэтому при импорте смотрим на исходную запись.
bool _entryHasNoTarget(Map<String, dynamic> entry, int format) {
  if (format == kRulesFormatLegacy) return false;
  final body = entry['body'];
  if (body is! Map) return false;
  return !body.containsKey('outbound') && !body.containsKey('action');
}

CustomRule? _ruleOfEntry(Map<String, dynamic> entry, int format) {
  final withoutId = {...entry}..remove('id');
  if (format == kRulesFormatLegacy) {
    final kind = entry['kind']?.toString();
    if (!CustomRuleKind.values.any((k) => k.name == kind)) return null;
    try {
      return readLegacyCustomRule(withoutId);
    } catch (_) {
      return null;
    }
  }
  return ruleFromRecord(withoutId, unknownAsVerbatim: true).value;
}

/// Вставка санированного правила в список (мутирует [target]): назначение
/// `num` (§370) + append. Сортировку по оси и персист делает вызывающий —
/// один раз на весь импорт.
///
/// §398 — имя НЕ мутируется: конфликтные по имени элементы отбраковываются
/// санацией и сюда не доходят (дублей не создаём). Пресетов здесь тоже нет.
/// `num` — [nextUserRuleNum]: каждое следующее правило видит уже вставленные
/// предыдущие, поэтому мульти-импорт нумеруется последовательно.
CustomRule insertImportedRule(
  List<CustomRule> target,
  CustomRule rule, {
  required WizardTemplate template,
}) {
  rule.orderNum = nextUserRuleNum(target);
  target.add(rule);
  return rule;
}

// ─── §396 DNS-секции: санация dns_servers[] / dns_rules[] ────────────────

/// Почему элемент DNS-секции не будет импортирован (disabled в превью).
enum ImportDnsSkipReason {
  /// Не читается (кодек записей или читатель `format: 1` его не принял) или
  /// сам элемент — не объект.
  unsupportedEntry,

  /// Сервер/правило с этим tag/именем/дублем уже есть у получателя —
  /// его настройки НЕ перезаписываются чужим файлом.
  alreadyExists,

  /// template-сущность, которой нет в шаблоне этой версии приложения.
  notAvailable,

  /// `kind: preset` — такие refs резолвер §294 порождает и чистит сам
  /// при включении routing-пресета; поштучно не переносятся.
  managedByPresets,
}

/// Итог санации одного элемента DNS-секции. [item] — готовая к вставке
/// модель (у srs-правила `id` уже перегенерирован).
class SanitizedImportDnsItem<T extends Object> {
  const SanitizedImportDnsItem({
    this.item,
    required this.label,
    this.skipReason,
  });

  final T? item;
  final String label;
  final ImportDnsSkipReason? skipReason;

  bool get importable => item != null;
}

/// Санация элемента `dns_servers[]`.
///
/// [existingTags] — теги DNS-серверов получателя;
/// [templateServerTags] — теги шаблонных серверов его версии приложения.
SanitizedImportDnsItem<DnsServerRef> sanitizeImportedDnsServer(
  dynamic raw, {
  required Set<String> existingTags,
  required Set<String> templateServerTags,
  int format = kRulesExportFormatVersion,
}) {
  if (raw is! Map) {
    return const SanitizedImportDnsItem(
        label: '', skipReason: ImportDnsSkipReason.unsupportedEntry);
  }
  final map = raw.cast<String, dynamic>();
  final ref = format == kRulesFormatLegacy
      ? readLegacyDnsServer(map)
      : dnsServerFromRecord(map).value;
  if (ref == null) {
    return SanitizedImportDnsItem(
      label: (map['tag'] ?? map['ref'])?.toString() ?? '',
      skipReason: ImportDnsSkipReason.unsupportedEntry,
    );
  }
  final label = (ref.description?.isNotEmpty ?? false)
      ? '${ref.description} (${ref.tag})'
      : ref.tag;
  if (ref is DnsServerPreset) {
    return SanitizedImportDnsItem(
        label: label, skipReason: ImportDnsSkipReason.managedByPresets);
  }
  if (existingTags.contains(ref.tag)) {
    return SanitizedImportDnsItem(
        label: label, skipReason: ImportDnsSkipReason.alreadyExists);
  }
  if (ref is DnsServerTemplate && !templateServerTags.contains(ref.tag)) {
    return SanitizedImportDnsItem(
        label: label, skipReason: ImportDnsSkipReason.notAvailable);
  }
  return SanitizedImportDnsItem(item: ref, label: label);
}

/// Санация элемента `dns_rules[]`.
///
/// [existingRules] — DNS-правила получателя;
/// [template] — для проверки preset/template-правил.
SanitizedImportDnsItem<DnsRuleRef> sanitizeImportedDnsRule(
  dynamic raw, {
  required List<DnsRuleRef> existingRules,
  required WizardTemplate template,
  int format = kRulesExportFormatVersion,
  PresetFullNames? names,
}) {
  if (raw is! Map) {
    return const SanitizedImportDnsItem(
        label: '', skipReason: ImportDnsSkipReason.unsupportedEntry);
  }
  final map = raw.cast<String, dynamic>();
  final parsed = format == kRulesFormatLegacy
      ? readLegacyDnsRule(map)
      : dnsRuleFromRecord(map).value;
  final ref =
      parsed == null || names == null ? parsed : _withFullNames(parsed, names);
  if (ref == null) {
    return SanitizedImportDnsItem(
      label: (map['name'] ?? map['presetId'] ?? map['ref'])?.toString() ?? '',
      skipReason: ImportDnsSkipReason.unsupportedEntry,
    );
  }

  switch (ref) {
    case DnsRulePreset():
      final exists = existingRules
          .any((r) => r is DnsRulePreset && r.presetId == ref.presetId);
      if (exists) {
        return SanitizedImportDnsItem(
            label: ref.presetId,
            skipReason: ImportDnsSkipReason.alreadyExists);
      }
      final known =
          template.selectableRules.any((sr) => sr.presetId == ref.presetId);
      if (!known) {
        return SanitizedImportDnsItem(
            label: ref.presetId,
            skipReason: ImportDnsSkipReason.notAvailable);
      }
      return SanitizedImportDnsItem(item: ref, label: ref.presetId);

    case DnsRuleTemplate():
      final exists = existingRules
          .any((r) => r is DnsRuleTemplate && r.name == ref.name);
      if (exists) {
        return SanitizedImportDnsItem(
            label: ref.name, skipReason: ImportDnsSkipReason.alreadyExists);
      }
      final known = (template.dnsOptions['rules'] as List<dynamic>? ??
              const [])
          .any((r) => r is Map && r['name'] == ref.name);
      if (!known) {
        return SanitizedImportDnsItem(
            label: ref.name, skipReason: ImportDnsSkipReason.notAvailable);
      }
      return SanitizedImportDnsItem(item: ref, label: ref.name);

    case DnsRuleInline():
      // Точный дубль (имя, тело, тумблер) → skip; иначе импортируем как есть.
      if (existingRules.contains(ref)) {
        return SanitizedImportDnsItem(
            label: ref.name, skipReason: ImportDnsSkipReason.alreadyExists);
      }
      return SanitizedImportDnsItem(item: ref, label: ref.name);

    case DnsRuleSrs():
      final dup =
          existingRules.any((r) => r is DnsRuleSrs && r.name == ref.name);
      if (dup) {
        return SanitizedImportDnsItem(
            label: ref.name, skipReason: ImportDnsSkipReason.alreadyExists);
      }
      // Кэш-файл `.srs` привязан к id — у получателя свой, id перегенерируем.
      return SanitizedImportDnsItem(
          item: ref.copyWith(id: newUuidV4()), label: ref.name);
  }
}

// ─── helpers: type-preserving запись dns/resolve ─────────────────────────
// У sealed-базы нет withDns/withResolve (опции есть только у inline/srs) —
// локальный pattern-match вместо расширения базового класса.

CustomRule _withDns(CustomRule rule, RuleDns dns) => switch (rule) {
      CustomRuleTree() => rule.copyWith(dns: dns),
      _ => rule,
    };

CustomRule _withResolve(CustomRule rule, RuleResolve resolve) =>
    switch (rule) {
      CustomRuleTree() => rule.copyWith(resolve: resolve),
      _ => rule,
    };

DnsRuleRef _withFullNames(DnsRuleRef rule, PresetFullNames names) {
  final record = deepCloneJson(dnsRuleToRecord(rule)) as Map<String, dynamic>;
  names.completeDnsRecord(record);
  return dnsRuleFromRecord(record).value ?? rule;
}
