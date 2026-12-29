import '../../../models/custom_rule.dart';
import '../../../models/rule_tree.dart' show ruleTreeBodyToJson;
import '../../builder/rule_order.dart' show isRuleSortable;
import '../../rule_set_downloader.dart';
import '../../template_loader.dart';
import '../../usage_region.dart';

/// Serializer для `/state/rules` и `/rules/*` (§030 Custom rules, task 011).
///
/// Sealed-dispatch по `kind`: каждый variant эмитит только релевантные поля.
/// Не публикуем пустые массивы для полей которых у variant'а вообще нет —
/// это шумело в старом API (inline-поля у preset-rules создавали впечатление
/// что у preset есть match-матчеры).
///
/// Для preset-правил читаем шаблон (`TemplateLoader.load()`) чтобы отдать
/// `preset.label` / `remote_rule_sets` с детальным SRS-cache статусом каждого
/// remote-rule_set'а пресета — критично для диагностики «почему правило
/// показывает no-cached-file» без раскрытия UI.
Future<Map<String, Object?>> serializeCustomRule(CustomRule r) async {
  final base = <String, Object?>{
    'id': r.id,
    'name': r.name,
    'enabled': r.enabled,
    'kind': r.kind.name,
    // §370 — позиция на оси порядка. null = правило ещё не размечено
    // (storage до §370); разметка случается на загрузке экрана Routing.
    'num': r.orderNum,
  };
  switch (r) {
    case CustomRuleTree():
      // §757 — плоские поля — корень-простой узел; дерево, которое ими не
      // выражается (группы, `invert`, рукописный `rule_set`, ключи вне
      // формы), — целиком в `body` (форма записи `rules[].body`).
      final leaf = r.flatLeaf;
      final plain = leaf != null &&
          !leaf.invert &&
          leaf.ruleSet.isEmpty &&
          leaf.conditions.keys.every(kRuleFormFieldKeys.contains);
      final refs = r.allRefs;
      final firstCache = r.cacheIds.isEmpty ? null : r.cacheIds.first;
      final cachedPath = firstCache == null
          ? null
          : await RuleSetDownloader.cachedPath(firstCache);
      final mtime = firstCache == null
          ? null
          : await RuleSetDownloader.lastUpdated(firstCache);
      return {
        ...base,
        if (refs.isNotEmpty) ...{
          'srs_url': refs.first,
          // ## 12 — все наборы правила по порядку (`srs_url` = первый).
          'srs_urls': refs,
        },
        if (r.domains.isNotEmpty) 'domains': r.domains,
        if (r.domainSuffixes.isNotEmpty) 'domain_suffixes': r.domainSuffixes,
        if (r.domainKeywords.isNotEmpty) 'domain_keywords': r.domainKeywords,
        if (r.domainRegexes.isNotEmpty) 'domain_regexes': r.domainRegexes,
        if (r.ipCidrs.isNotEmpty) 'ip_cidrs': r.ipCidrs,
        if (r.ports.isNotEmpty) 'ports': r.ports,
        if (r.portRanges.isNotEmpty) 'port_ranges': r.portRanges,
        if (r.packages.isNotEmpty) 'packages': r.packages,
        if (r.packageRegexes.isNotEmpty) 'package_regexes': r.packageRegexes,
        if (r.protocols.isNotEmpty) 'protocols': r.protocols,
        // §240 — L4-транспорт (tcp/udp/icmp).
        if (r.network.isNotEmpty) 'network': r.network,
        if (r.ipIsPrivate) 'ip_is_private': true,
        // §030/new_fields — source-ось + inbound.
        if (r.sourceIpCidrs.isNotEmpty) 'source_ip_cidrs': r.sourceIpCidrs,
        if (r.sourceIpIsPrivate) 'source_ip_is_private': true,
        if (r.inbounds.isNotEmpty) 'inbounds': r.inbounds,
        // §051 — wifi-условия. Empty списки скрываем для consistency
        // с другими conditional полями (domains, packages, etc.).
        if (r.wifiSsids.isNotEmpty) 'wifi_ssids': r.wifiSsids,
        if (r.wifiBssids.isNotEmpty) 'wifi_bssids': r.wifiBssids,
        // §694 — тип/лимитность сети.
        if (r.networkTypes.isNotEmpty) 'network_type': r.networkTypes,
        if (r.networkIsExpensive) 'network_is_expensive': true,
        if (!plain) 'body': ruleTreeBodyToJson(r.body),
        'outbound': r.outbound,
        if (refs.isNotEmpty) 'update_interval_hours': r.updateIntervalHours,
        // §117 задача 3 — DNS-опция правила (DNS follows the rule).
        if (r.dns != null) 'dns': _serializeRuleDns(r.dns!),
        // §247 — resolve-опция (route action resolve) со стратегией версии
        // IP правила: сохранённая галка `force_ipv4` отдаётся как
        // `resolve.strategy: ipv4_only` — так правило и собирается.
        if (r.effectiveResolve case final res?)
          'resolve': _serializeRuleResolve(res),
        if (refs.isNotEmpty)
          'srs': {
            'cached': cachedPath != null,
            'path': cachedPath,
            'mtime': mtime?.toUtc().toIso8601String(),
          },
      };
    case CustomRulePreset():
      final preset = await _lookupPreset(r.presetId);
      final remoteRuleSets = <Map<String, Object?>>[];
      var inlineCount = 0;
      if (preset != null) {
        for (final rs in preset.ruleSets) {
          if (rs['type'] == 'remote') {
            final tag = rs['tag']?.toString() ?? '';
            final url = rs['url']?.toString() ?? '';
            if (tag.isEmpty) continue;
            final cacheId =
                RuleSetDownloader.presetCacheId(r.presetId, tag);
            final path = await RuleSetDownloader.cachedPathForPreset(
              r.presetId,
              tag,
            );
            final mtime = await RuleSetDownloader.lastUpdated(cacheId);
            remoteRuleSets.add({
              'tag': tag,
              'url': url,
              'cached': path != null,
              'path': path,
              'mtime': mtime?.toUtc().toIso8601String(),
            });
          } else {
            inlineCount++;
          }
        }
      }
      // §265 — ref-var значения живут в глобальном userVars, не в varsValues.
      // Если в varsValues затесались ref-ключи (осиротевшие с переезда var в
      // ref) — не показываем их: они не отражают реального значения.
      final refNames = preset == null
          ? const <String>{}
          : {for (final v in preset.vars) if (v.isRef) v.name};
      final cleanVarsValues = refNames.isEmpty
          ? r.varsValues
          : {
              for (final e in r.varsValues.entries)
                if (!refNames.contains(e.key)) e.key: e.value,
            };
      return {
        ...base,
        'preset_id': r.presetId,
        if (cleanVarsValues.isNotEmpty) 'vars_values': cleanVarsValues,
        'effective_outbound': r.outbound,
        if (preset != null)
          'preset': {
            'label': preset.label,
            'description': preset.description,
            'default_enabled':
                preset.enabledByDefaultIn(await UsageRegion.effective()),
            // §264/§370 — locked + ось порядка (симметрия Debug API).
            'locked': preset.locked,
            'num': preset.num,
            'is_sortable': isRuleSortable(r, preset),
            'inline_rule_sets': inlineCount,
            'remote_rule_sets': remoteRuleSets,
            'has_dns_rule': preset.dnsRules.isNotEmpty,
            // §253: пресет может нести несколько DNS-правил (массив
            // dns_rules в шаблоне); has_dns_rule оставлен для совместимости.
            'dns_rules_count': preset.dnsRules.length,
            'dns_servers_count': preset.dnsServers.length,
            'vars_count': preset.vars.length,
          },
        // Флаг «готово к build'у?» — все remote rule_set'ы закэшены.
        'ready': remoteRuleSets.every((rs) => rs['cached'] == true),
      };
    case CustomRuleJson():
      // §225 — raw-JSON правило: сырое тело в поле `json`.
      return {
        ...base,
        'json': r.json,
        // Контракт 1.1.216 — Направление частей с `@outbound` (пусто — не выбрано).
        if (r.usesOut) 'outbound': r.out,
      };
  }
}

/// §117 задача 3 — snake_case wire-shape DNS-опции (как остальные поля API).
Map<String, Object?> _serializeRuleDns(RuleDns dns) => {
      'enabled': dns.enabled,
      'server_tag': dns.serverTag,
      // §256 — Force IPv4 (AAAA-глушилка), скрываем когда выкл.
      if (dns.forceIpv4) 'force_ipv4': true,
      if (dns.blockHttps) 'block_https': true,
      // §683 — Answer = Fixed IP; скрываем, когда не задано.
      if (dns.fixedIps.isNotEmpty) 'fixed_ips': dns.fixedIps,
    };

/// §247 — resolve-опция. Пустые/дефолтные поля скрываем (симметрия
/// с conditional-эмиссией остальных полей API).
Map<String, Object?> _serializeRuleResolve(RuleResolve r) => {
      'only': r.only,
      if (r.strategy.isNotEmpty) 'strategy': r.strategy,
      if (r.serverTag.isNotEmpty) 'server_tag': r.serverTag,
      if (r.disableCache) 'disable_cache': true,
      if (r.disableOptimisticCache) 'disable_optimistic_cache': true,
      if (r.rewriteTtl != null) 'rewrite_ttl': r.rewriteTtl,
      if (r.timeout.isNotEmpty) 'timeout': r.timeout,
      if (r.clientSubnet.isNotEmpty) 'client_subnet': r.clientSubnet,
    };

Future<dynamic> _lookupPreset(String presetId) async {
  if (presetId.isEmpty) return null;
  final template = await TemplateLoader.load();
  for (final p in template.selectableRules) {
    if (p.presetId == presetId) return p;
  }
  return null;
}
