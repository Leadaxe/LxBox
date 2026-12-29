// ===========================================================================
// §300 — фасад DNS-настроек под probe-эталон (ProbeController §296).
// Контроллер владеет storage + чистой логикой; экран (dns_settings_screen)
// становится тонким. Здесь — load()/snapshot + чистые static-решения.
// §439 A1 — серверы и правила DNS приходят из хранения моделями §294, сырых
// записей контроллер не видит.
//
// Что НЕ входит (§300 scope-cuts): resolveDisplayedServers/ResolvedServer/
// dns_server_resolver.dart — downstream VIEW (§294 их сохранил); контроллер их
// КОРМИТ, не поглощает. renameDnsServerTagRefs/cleanDnsRulesForPersist —
// оборачиваем, не переписываем. custom_rules dual-write — это §295 (device).
//
// Per-call stateless: без мутабельного состояния; экран держит своё.
// ===========================================================================

import '../../models/custom_rule.dart';
import '../../models/dns_ref.dart';
import '../../models/parser_config.dart';
// §300 — resolver/ResolvedServer живут в screens/ (§294 их VIEW-слой);
// контроллер их ВЫЗЫВАЕТ (pure-функции, односторонняя зависимость, не цикл).
// Перенос в services/ — отдельный шаг, не расширяем scope D1.
import 'dns_server_resolver.dart';
import '../../models/outbound_option.dart' show OutboundOption;
import '../builder/build_config.dart' show cachedPresetRuleSetPaths, varIntInBounds;
import '../builder/dns_ip_rules.dart';
import '../builder/post_steps.dart';
import '../builder/preset_expand.dart';
import '../builder/rule_set_registry.dart';
import '../rule_set_contents.dart';
import '../rule_set_downloader.dart';
import '../settings_storage.dart';
import '../rule_target_servers.dart';
import '../template_loader.dart';

/// §300 — типизированный снимок всего, что нужно экрану DNS-настроек. Заменяет
/// разрозненные `setState`-присвоения `_load()`: одно значение, поля 1:1 с
/// прежними полями State.
class DnsSettingsSnapshot {
  const DnsSettingsSnapshot({
    required this.servers,
    required this.templateByTag,
    required this.presetServersByTag,
    required this.rules,
    required this.templateRulesByName,
    required this.presetRulesByPresetId,
    required this.presetLabelByPresetId,
    required this.presetDnsEnable,
    required this.outboundOptions,
    this.targetServers = const [],
    required this.customRules,
    required this.dnsMirrorsByRuleId,
    this.ruleSets = const [],
    required this.strategy,
    required this.dnsFinal,
    required this.defaultResolver,
    required this.resolverReset,
    this.presetServedTagsByPresetId = const {},
    this.cacheCapacity = '',
    this.optimistic = true,
    this.storeCache = true,
    this.resolverNoStale = true,
  });

  final List<DnsServerRef> servers;
  final Map<String, Map<String, dynamic>> templateByTag;
  final Map<String, Map<String, dynamic>> presetServersByTag;
  final List<DnsRuleRef> rules;
  final Map<String, Map<String, dynamic>> templateRulesByName;
  final Map<String, List<Map<String, dynamic>>> presetRulesByPresetId;
  final Map<String, String> presetLabelByPresetId;
  final Map<String, bool> presetDnsEnable;
  final List<OutboundOption> outboundOptions;

  /// Задача 790 — цели раздела Servers пикера detour (сервер, Tailscale,
  /// цепочка, группа).
  final List<RuleTargetServer> targetServers;
  final List<CustomRule> customRules;
  final Map<String, List<DnsMirrorEntry>> dnsMirrorsByRuleId;

  /// 692 — наборы правил, как их запишет сборка: по ним вкладка узнаёт
  /// состав списков своих правил ([DnsController.ruleSetContents]).
  final List<Map<String, dynamic>> ruleSets;
  final String strategy;
  final String dnsFinal;
  final String defaultResolver;

  /// §121 — исчезнувший resolver-tag сброшен на дефолт → экран должен
  /// `markDirty()` (persist битого ref не должен дожить до билда).
  final bool resolverReset;

  /// §578 — пресет с `for_each_node` → теги узлов, которые он обслуживает
  /// (подпись строки пресета). Пресета без `for_each_node` здесь нет.
  final Map<String, List<String>> presetServedTagsByPresetId;

  /// §580 — кэш DNS: `dns_cache_capacity` (строкой, как в storage),
  /// `dns_optimistic`, `dns_store_cache`. Не задано или вне границ — значение
  /// по умолчанию шаблона.
  final String cacheCapacity;
  final bool optimistic;
  final bool storeCache;

  /// §643 (TEMPLATE_LANG §6.9) — `dns_resolver_no_stale`: резолвер по
  /// умолчанию не отдаёт из кэша ответ с истёкшим TTL. Не задано — значение
  /// по умолчанию шаблона.
  final bool resolverNoStale;
}

class DnsController {
  const DnsController._();

  /// Читает всё состояние DNS-экрана (template + storage), резолвит серверы/
  /// правила (auto-discover/orphan-cleanup/persist-if-changed как раньше),
  /// строит превью-mirror'ы и считает §121 resolver-autoreset. Чистый
  /// read+derive. Возвращает [DnsSettingsSnapshot].
  ///
  /// §578 — [presetNodes]: узлы источников для пресетов с обходом узлов
  /// (`presetNodesForView`); без них такой пресет не даёт ни серверов, ни
  /// правил, и сохранённые ссылки на его серверы ушли бы как сироты.
  static Future<DnsSettingsSnapshot> load({
    List<PresetNode> presetNodes = const [],
  }) async {
    final template = await TemplateLoader.load();
    final vars = await SettingsStorage.getAllVars();

    // Parse dns_options from template (§279 — typed DnsOptionsModel; raw
    // остаётся только у machine-полей `rules`).
    final templateServersRaw = [
      for (final s in template.dnsOptionsModel.servers) s.wrapper,
    ];
    final templateRulesRaw =
        (template.dnsOptions['rules'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();

    // §043: storage хранит kind-discriminated refs. §117: template-серверы —
    // обёртки `{description, enabled, vars?, server}`.
    final templateByTag = template.dnsOptionsModel.wrappersByTag;

    // §125: активные Направления для outbound-пикера vars (storage, не template).
    final directions = await SettingsStorage.getDirections();
    final outboundOptions = <OutboundOption>[
      const OutboundOption(value: 'direct-out', label: 'direct'),
      for (final c in directions)
        if (c.enabled || c.isRequired)
          OutboundOption(value: c.tag, label: c.displayLabel),
    ];
    final targetServers = collectRuleTargetServers(
      lists: await SettingsStorage.getServerLists(),
      chains: await SettingsStorage.getChains(),
      groups: await SettingsStorage.getLinkGroups(),
      directions: directions,
    );

    // §033: build template rules map by name
    final templateRulesByName = <String, Map<String, dynamic>>{
      for (final r in templateRulesRaw)
        if (r['name'] is String && (r['name'] as String).isNotEmpty)
          r['name'] as String: r,
    };

    // §033/§121: build active preset rules maps by presetId + dns_servers.
    // §121 — routing-тоггл = король: выключенный пресет не порождает DNS.
    final presetRulesByPresetId = <String, List<Map<String, dynamic>>>{};
    final presetLabelByPresetId = <String, String>{};
    final presetDnsEnable = <String, bool>{}; // §257
    final presetServersWithLabel = <Map<String, dynamic>>[];
    // §439 — тег сервера → `preset_id` пресета, внёсшего его первым (как
    // дедуп серверов сборки).
    final presetIdByServerTag = <String, String>{};
    // §578 — `preset_id` для записи хранения: только серверы в пространстве
    // пресета (`<preset_id>:<тег>`), как у сборки (`custom_rules.dart`). Тег
    // сервера пресета с `for_each_node` (`<тег узла>-dns`) пространства не имеет:
    // с `preset_id` модель `DnsServerPreset` достроила бы его до
    // `tailscale:<тег>-dns`. Владелец такого сервера на экране — из пометок
    // `_preset_id`/`_preset_label` тела (карта выше), не из хранения.
    final storedPresetIdByTag = <String, String>{};
    final presetServedTagsByPresetId = <String, List<String>>{};
    final activeRules = await SettingsStorage.getCustomRules();
    final allPresets = template.selectableRules;
    final activePresetIdsWithDnsRule = <String>{};
    for (final cr in activeRules) {
      if (cr is! CustomRulePreset) continue;
      if (cr.presetId.isEmpty) continue;
      if (!cr.enabled) continue; // §121: routing off → пресет мёртв целиком
      SelectableRule? match;
      for (final p in allPresets) {
        if (p.presetId == cr.presetId) {
          match = p;
          break;
        }
      }
      if (match == null) continue;
      if (match.dnsRules.isNotEmpty) {
        activePresetIdsWithDnsRule.add(cr.presetId);
      }
      // §257: тумблер DNS-блока пресета — магическая var dns_enable.
      if (match.vars.any((v) => v.name == 'dns_enable')) {
        presetDnsEnable[cr.presetId] = presetDnsEnableVar(cr, match);
      }
      final fragments = expandPreset(cr, match, nodes: presetNodes);
      // §643 — подпись «обслуживаемые узлы» только у `for_each_node`: у
      // `for_each_node_do` тело одно, пресет на экране как обычный.
      if (match.nodeLoop?.isNode ?? false) {
        presetServedTagsByPresetId[cr.presetId] = [
          for (final n in presetForEachNodes(cr, match, presetNodes)) n.tag,
        ];
      }
      if (match.dnsRules.isNotEmpty) {
        presetRulesByPresetId[cr.presetId] = fragments.dnsRules;
      }
      presetLabelByPresetId[cr.presetId] = match.label;
      for (final s in fragments.dnsServers) {
        final tag = s['tag'];
        if (tag is String && tag.isNotEmpty) {
          presetIdByServerTag.putIfAbsent(tag, () => cr.presetId);
          if (tag.startsWith('${cr.presetId}:')) {
            storedPresetIdByTag.putIfAbsent(tag, () => cr.presetId);
          }
        }
        final annotated = Map<String, dynamic>.from(s)
          ..['_preset_label'] = match.label;
        presetServersWithLabel.add(annotated);
      }
    }

    // §033: resolve current rules list (auto-discover + orphan cleanup +
    // persist if changed).
    final resolvedRules = await resolveDnsRulesList(
      templateRules: templateRulesRaw,
      activePresetIdsWithDnsRule: activePresetIdsWithDnsRule,
    );

    // §043: resolve servers refs list.
    final presetServersByTag = <String, Map<String, dynamic>>{
      for (final s in presetServersWithLabel)
        if (s['tag'] is String && (s['tag'] as String).isNotEmpty)
          s['tag'] as String: s,
    };
    // `_preset_id` — для Reset в редакторе сервера (пресет известен, когда
    // override схлопывается обратно в preset-ref).
    presetServersByTag.forEach(
        (tag, s) => s['_preset_id'] = presetIdByServerTag[tag]);
    // §695 правило 5 — нормализация списка: выбранное в пикерах и цели
    // DNS-опций правил включаются (те же ссылки, что и у сборки).
    final templateDefaults = <String, String>{
      for (final v in template.vars) v.name: v.defaultValue,
    };
    String defaultOf(String name) => templateDefaults[name] ?? '';
    // Пустая строка (а не отсутствие ключа) — тоже «не задано»: `stage()`
    // пишет все три var разом, поэтому в storage мог осесть `''`.
    final storedFinal = vars['dns_final'] ?? '';
    final storedResolver = vars['dns_default_domain_resolver'] ?? '';
    var dnsFinal =
        storedFinal.isNotEmpty ? storedFinal : defaultOf('dns_final');
    var defaultResolver = storedResolver.isNotEmpty
        ? storedResolver
        : defaultOf('dns_default_domain_resolver');
    final ruleRefsByTag = <String, String>{
      for (final cr in activeRules)
        if (cr.dnsMirrorActive)
          cr.dns!.serverTag: cr.name.isNotEmpty ? cr.name : 'rule',
    };
    final resolvedServers = await resolveDnsServersList(
      templateServers: templateServersRaw,
      presetServersByTag: presetServersByTag,
      presetIdByTag: storedPresetIdByTag,
      dnsFinal: dnsFinal,
      defaultResolver: defaultResolver,
      ruleReferencedTags: ruleRefsByTag.keys.toSet(),
    );

    // §117: реальные тела DNS-mirror'ов (rule-источники) для превью.
    final previewRules = [
      for (final cr in activeRules)
        if (cr.dnsMirrorEligible && !(cr.dns?.enabled ?? false))
          switch (cr) {
            CustomRuleTree() =>
              cr.copyWith(dns: cr.dns!.copyWith(enabled: true)),
            _ => cr,
          }
        else
          cr,
    ];
    final mirrorSrsPaths = <String, String>{
      for (final cr in previewRules)
        // §757 — ключ — id кэша набора по ссылке.
        for (final c in cr.cacheIds)
          c: await RuleSetDownloader.cachedPath(c) ?? '<srs>',
    };
    final ruleSets = RuleSetRegistry();
    final unifiedMirrors = applyAllCustomRules(
      ruleSets,
      previewRules,
      allPresets,
      srsPaths: mirrorSrsPaths,
      presetSrsPaths: await cachedPresetRuleSetPaths(previewRules, allPresets),
    );
    // §257: правило может нести ДВА mirror'а — группируем списком.
    final dnsMirrorsByRuleId = <String, List<DnsMirrorEntry>>{};
    for (final m in unifiedMirrors.dnsMirrors) {
      final id = m.ruleId;
      if (id == null || id.isEmpty) continue;
      (dnsMirrorsByRuleId[id] ??= []).add(m);
    }

    // §121: автосброс DNS Final / Default Resolver на template-дефолт, если
    // выбранный сервер исчез из каталога.
    final availableTags = enabledServerTags(resolveDisplayedServers(
        resolvedServers, templateByTag, presetServersByTag,
        ruleRefsByTag: ruleRefsByTag));
    // §327 — единственный источник дефолта для DNS-var'ов: `default_value`
    // шаблона. Раньше их было три (пусто на экране, `cloudflare_udp` в
    // автосбросе, `dns_shield` в шаблоне) — экран показывал «выберите» на
    // чистой установке, хотя билдер собирал конфиг с шаблонным дефолтом
    // (`build_config.dart` — `userVars[name] ?? defaultValue`).
    // `defaultOf` / `dnsFinal` / `defaultResolver` — выше (§695).
    var resolverReset = false;
    if (dnsFinal.isNotEmpty && !availableTags.contains(dnsFinal)) {
      dnsFinal = defaultOf('dns_final');
      resolverReset = true;
    }
    if (defaultResolver.isNotEmpty &&
        !availableTags.contains(defaultResolver)) {
      defaultResolver = defaultOf('dns_default_domain_resolver');
      resolverReset = true;
    }

    // §580 — кэш DNS. Переменные новые: у сохранённого состояния без них
    // действует значение по умолчанию шаблона; сохранённое вне границ — тоже.
    String varOrDefault(String name) {
      final v = vars[name] ?? '';
      return v.trim().isNotEmpty ? v.trim() : defaultOf(name);
    }

    bool boolVar(String name) =>
        varOrDefault(name).toLowerCase() == 'true';
    var cacheCapacity = varOrDefault('dns_cache_capacity');
    if (!varIntInBounds('dns_cache_capacity', cacheCapacity)) {
      cacheCapacity = defaultOf('dns_cache_capacity');
    }

    return DnsSettingsSnapshot(
      servers: resolvedServers,
      templateByTag: templateByTag,
      presetServersByTag: presetServersByTag,
      rules: resolvedRules,
      templateRulesByName: templateRulesByName,
      presetRulesByPresetId: presetRulesByPresetId,
      presetLabelByPresetId: presetLabelByPresetId,
      presetDnsEnable: presetDnsEnable,
      outboundOptions: outboundOptions,
      targetServers: targetServers,
      customRules: activeRules,
      dnsMirrorsByRuleId: dnsMirrorsByRuleId,
      ruleSets: ruleSets.getRuleSets(),
      // §327 — fallback берётся из шаблона, не из литерала-копии.
      strategy: (vars['dns_strategy']?.isNotEmpty ?? false)
          ? vars['dns_strategy']!
          : defaultOf('dns_strategy'),
      dnsFinal: dnsFinal,
      defaultResolver: defaultResolver,
      resolverReset: resolverReset,
      presetServedTagsByPresetId: presetServedTagsByPresetId,
      cacheCapacity: cacheCapacity,
      optimistic: boolVar('dns_optimistic'),
      storeCache: boolVar('dns_store_cache'),
      resolverNoStale: boolVar('dns_resolver_no_stale'),
    );
  }

  /// 692 — тег набора DNS-правила `srs` в ответе [ruleSetContents].
  static String srsRuleSetKey(DnsRuleSrs r) => 'dns_srs:${r.id}';

  /// 692 — состав наборов, на которые ссылаются DNS-правила вкладки: записи
  /// [rules] и правила маршрутизации [mirrors]. Файлы читает ядро, большие —
  /// секундами: вкладка зовёт это после загрузки.
  static Future<Map<String, RuleSetContents>> ruleSetContents({
    required List<Map<String, dynamic>> ruleSets,
    required List<DnsRuleRef> rules,
    required Iterable<DnsMirrorEntry> mirrors,
  }) async {
    final srs = <String, String>{
      for (final r in rules)
        if (r is DnsRuleSrs)
          srsRuleSetKey(r): ?await RuleSetDownloader.cachedPath(r.id),
    };
    final live = {for (final rs in ruleSets) if (rs['tag'] case final String t) t};
    final asked = dnsRuleSetTags([
      for (final r in rules)
        if (r is DnsRuleInline) r.rule,
      for (final m in mirrors) m.body,
    ]);
    // Локальный тег набора пресета (`geoip-ru`) — тот же набор.
    final byRef = {for (final t in asked) t: liveTagOf(t, live) ?? t};
    final found = await ruleSetContentsByTag([
      ...ruleSets,
      for (final e in srs.entries)
        {'type': 'local', 'tag': e.key, 'path': e.value},
    ], {
      ...srs.keys,
      ...byRef.values,
    });
    return {
      ...found,
      for (final e in byRef.entries) e.key: ?found[e.value],
    };
  }

  /// 692 — DNS-правило [entry] не попадёт в конфиг: в нём одни IP-адреса.
  static bool isIpOnly(DnsRuleRef entry, Map<String, RuleSetContents> sets) =>
      switch (entry) {
        DnsRuleInline(:final rule) => withoutDnsIpMatch(rule, sets) == null,
        DnsRuleSrs() =>
          withoutDnsIpMatch({'rule_set': srsRuleSetKey(entry)}, sets) == null,
        _ => false,
      };

  /// Чего не хватает DNS-правилу [entry], чтобы попасть в конфиг: сервера или
  /// набора. `null` — всего хватает. [servers] — включённые серверы
  /// вкладки, [listed] — все.
  static ({String? server, String? ruleSet})? missingFor(DnsRuleRef entry,
      List<Map<String, dynamic>> ruleSets, Set<String> servers,
      {required Set<String> listed}) {
    final (rule, server) = switch (entry) {
      DnsRuleInline(:final rule) => (rule, rule['server']),
      DnsRuleSrs(:final server, :final body) => (null, server ?? body?['server']),
      _ => (null, null),
    };
    if (server is String &&
        !isLiveServerRef(server, servers, listed: listed)) {
      return (server: server, ruleSet: null);
    }
    if (rule == null) return null;
    final live = {
      for (final rs in ruleSets)
        // `<srs>` — файл набора не скачан.
        if (rs['tag'] case final String t when rs['path'] != '<srs>') t,
    };
    if (cleanDanglingDnsRuleSet(rule, live) != null) return null;
    return (
      server: null,
      ruleSet: dnsRuleSetTags([rule])
          .firstWhere((t) => liveTagOf(t, live) == null),
    );
  }

  /// §300 D3 — staged-запись DNS-секции (servers/rules/dns-vars). custom_rules
  /// НЕ входит — это §295 (device-required). Всегда `flush: false` — дисковый
  /// flush делает `LazyPersistMixin` экрана на dispose/paused.
  static Future<void> stage({
    required List<DnsServerRef> servers,
    required List<DnsRuleRef> rules,
    required Map<String, Map<String, dynamic>> templateRulesByName,
    required Map<String, List<Map<String, dynamic>>> presetRulesByPresetId,
    required String strategy,
    required String dnsFinal,
    required String defaultResolver,
    String? cacheCapacity,
    bool? optimistic,
    bool? storeCache,
    bool? resolverNoStale,
  }) async {
    await SettingsStorage.saveDnsServers(servers, flush: false);
    final cleaned = cleanDnsRulesForPersist(
      rules,
      templateRulesByName,
      presetRulesByPresetId,
    );
    await SettingsStorage.saveDnsRulesList(cleaned, flush: false);
    await SettingsStorage.setVar('dns_strategy', strategy, flush: false);
    await SettingsStorage.setVar('dns_final', dnsFinal, flush: false);
    await SettingsStorage.setVar(
        'dns_default_domain_resolver', defaultResolver,
        flush: false);
    // §580 — кэш DNS; значение вне границ экран не передаёт.
    if (cacheCapacity != null &&
        varIntInBounds('dns_cache_capacity', cacheCapacity)) {
      await SettingsStorage.setVar('dns_cache_capacity', cacheCapacity,
          flush: false);
    }
    if (optimistic != null) {
      await SettingsStorage.setVar('dns_optimistic', '$optimistic',
          flush: false);
    }
    if (storeCache != null) {
      await SettingsStorage.setVar('dns_store_cache', '$storeCache',
          flush: false);
    }
    // §643 — резолвер по умолчанию: объектная форма, меняется только поле
    // `disable_optimistic_cache`; `server` — `dns_default_domain_resolver`.
    if (resolverNoStale != null) {
      await SettingsStorage.setVar(
          'dns_resolver_no_stale', '$resolverNoStale',
          flush: false);
    }
  }
}
