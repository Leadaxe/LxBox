part of '../post_steps.dart';

/// Post-step: наполнение `config.dns`. В шаблоне `dns_options.servers`
/// (плюс override от пользователя в SettingsStorage). Шаблон использует
/// имена серверов (`cloudflare_udp`, `google_doh`) в `route.default_domain_resolver`
/// — если секция dns пустая, sing-box падает на старте.
///
/// Очищаем wizard-only поля (`enabled`, `description`) перед записью.
///
/// **Servers (без изменений):** `extraServers` от bundle-пресетов
/// дедуплицируются с template/user серверами по `tag`.
///
/// **Rules (§061 + §032 + §033):** структурированный список
/// `dns_options.rules` в storage — `{enabled, kind, name?, presetId?,
/// srsUrl?, id?, server?, rule?}`. Унифицированный kind set с `custom_rules`:
///
///   - `kind: inline`   — `name` (freeform) + `rule` body inline (sing-box DNS-rule shape)
///   - `kind: srs`      — `name` + `id` + `srsUrl` + `server` (DNS-server tag);
///                        builder резолвит cached path по id, регистрирует
///                        `rule_set: {type: local, path}` и эмитит DNS-rule
///                        `{rule_set: <tag>, server: <server>}`. UI пока
///                        не редактируется — model only.
///   - `kind: preset`   — `presetId` (== `selectable_rule.preset_id`).
///                        Independent enable от `custom_rules.kind:preset`
///                        с тем же presetId. varsValues live в custom_rules.
///   - `kind: template` — `name` (== `template.dnsOptions.rules[i].name`).
///                        DNS-only (для route'инга template-defaults нет).
///
/// Body для `kind: template` берётся из `templateDnsOptions.rules`,
/// для `kind: preset` — из `extraDnsRulesByPresetId[presetId]` (заполняется
/// `applyPresetBundles` только если DNS-aspect enabled).
///
/// Перед сборкой делаем `resolveDnsRulesList` — auto-discovery недостающих
/// записей + orphan cleanup. Изменённый список сохраняется в storage сразу.
///
/// §439 A1 — записи, которые модель не выражает (в том числе формы §032:
/// `kind: user`, `kind: rule`), до сборки не доходят и в хранении остаются.
Future<void> applyCustomDns(
  Map<String, dynamic> config,
  Map<String, dynamic> templateDnsOptions, {
  List<Map<String, dynamic>> extraServers = const [],
  // §439 — тег сервера из [extraServers] → `preset_id` его пресета.
  Map<String, String> extraServerPresetIds = const {},
  Map<String, List<Map<String, dynamic>>> extraDnsRulesByPresetId = const {},
  Set<String> activePresetIdsWithDnsRule = const {},
  Map<String, String> dnsSrsCachedPaths = const {},
  List<DnsMirrorEntry> dnsMirrors = const [],
  List<String>? warningsOut, // §312 — дропы членов DNS-групп → emitWarnings
  // §784 — серверы, выпавшие из-за висячего `detour` (сервер, цель) → Home.
  List<DroppedDnsDetour>? droppedDnsDetoursOut,
  // §695 итерация 4 — DNS-группы, не попавшие в конфиг без единого члена:
  // замена ссылок на них (§419) не персистится.
  Set<String>? emptyDnsGroupsOut,
  // §441/§443 (SPEC 129 Н10) — умолчания шаблона; вторая линия читает
  // `dns_default_domain_resolver` — замену резолверов на сервер, выпавший из-за
  // висячего detour ([healDetourDroppedDnsRefs]). `dns.final` на такой сервер
  // не заменяется, а снимается с заглушкой `reject`.
  Map<String, String> resolverDefaults = const {},
  // §555/§570 (§66) — переменные шаблона для тел шаблонных DNS-серверов.
  Map<String, String> globalVars = const {},
  // §695 правило 5 — значения пикеров DNS Final / Default Domain Resolver
  // (vars после подстановки дефолтов) для нормализации списка.
  ({String dnsFinal, String defaultResolver}) resolverPickers =
      (dnsFinal: '', defaultResolver: ''),
  // §699 — версия ядра для гейта ключа `hosts` DNS-групп; пусто — fail-open.
  String coreVersion = '',
}) async {
  final dns = (config['dns'] as Map<String, dynamic>?) ?? <String, dynamic>{};

  // §043: resolve dns servers через kind-discriminated refs (симметрия с
  // §061 DNS rules, бывший feature §041). Builder получает только final bodies через resolver;
  // storage хранит refs `{enabled, kind, tag, body?}`.
  final templateServers =
      (templateDnsOptions['servers'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((s) => Map<String, dynamic>.from(s))
          .toList();
  // §117: template-серверы — обёртки `{description, enabled, vars?, server}`.
  final templateByTag = templateDnsServersByTag(templateServers);
  final presetServersByTag = <String, Map<String, dynamic>>{
    for (final s in extraServers)
      if (s['tag'] is String && (s['tag'] as String).isNotEmpty)
        s['tag'] as String: Map<String, dynamic>.from(s),
  };

  // §117 задача 3: серверы, реферимые активными правилами (rule-источники
  // mirror-группы) — force-include в dns.servers (lifecycle, locked №7).
  final ruleReferencedTags = <String>{
    for (final m in dnsMirrors)
      if (m.ruleId != null && m.serverTag.isNotEmpty) m.serverTag,
  };

  // Auto-discover + orphan cleanup + legacy migration + §695 нормализация
  // ссылок (пикеры — параметрами).
  final resolvedServers = await resolveDnsServersList(
    templateServers: templateServers,
    presetServersByTag: presetServersByTag,
    presetIdByTag: extraServerPresetIds,
    dnsFinal: resolverPickers.dnsFinal,
    defaultResolver: resolverPickers.defaultResolver,
    ruleReferencedTags: ruleReferencedTags,
  );

  // §117: known outbound-теги (outbounds + endpoints уже в конфиге на этом
  // шаге пайплайна) — для зачистки dangling `detour` у DNS-серверов.
  final knownOutboundTags = <String>{
    for (final o in (config['outbounds'] as List<dynamic>? ?? const []))
      if (o is Map && o['tag'] is String) o['tag'] as String,
    for (final e in (config['endpoints'] as List<dynamic>? ?? const []))
      if (e is Map && e['tag'] is String) e['tag'] as String,
  };
  // §435 — цели `endpoint` DNS-сервера `tailscale`: только эмитированные
  // endpoint'ы этого типа (узел, снятый гейтом ядра, сюда не попал).
  final tailscaleEndpointTags = <String>{
    for (final e in (config['endpoints'] as List<dynamic>? ?? const []))
      if (e is Map && e['type'] == 'tailscale' && e['tag'] is String)
        e['tag'] as String,
  };

  // Refs → final bodies для sing-box config.
  // §441 — теги серверов, выпавших из-за висячего detour (Н10).
  final detourDropped = <String>{};
  final serverBodies = resolveDnsServersBodies(
    resolved: resolvedServers,
    templateByTag: templateByTag,
    presetServersByTag: presetServersByTag,
    knownOutboundTags: knownOutboundTags,
    ruleReferencedTags: ruleReferencedTags,
    warningsOut: warningsOut,
    tailscaleEndpointTags: tailscaleEndpointTags, // §435
    detourDroppedOut: detourDropped, // §441
    droppedDetoursOut: droppedDnsDetoursOut, // §784
    emptyGroupsOut: emptyDnsGroupsOut, // §695 итерация 4
    globalVars: globalVars, // §555/§570
    coreVersion: coreVersion, // §699
  );
  dns['servers'] = serverBodies;

  // §117: реально эмитированные серверы — фильтр mirror'ов с пропавшим
  // serverTag (тихо, без warning — решение №3).
  //
  // §441 (Н10) — сервер, выпавший из-за висячего detour, не «пропал»: правила
  // на него остаются и становятся отказом ([healDetourDroppedDnsRefs]), иначе
  // их домены ушли бы в `dns.final`.
  final emittedServerTags = <String>{
    for (final s in serverBodies)
      if (s['tag'] is String) s['tag'] as String,
    ...detourDropped,
  };
  final listedServerTags = {
    for (final s in resolvedServers) s.tag,
    ...emittedServerTags,
  };
  bool serverAlive(String ref) =>
      isLiveServerRef(ref, emittedServerTags, listed: listedServerTags);

  // §033: resolve DNS rules — auto-discover + orphan cleanup + persist
  final templateRules = (templateDnsOptions['rules'] as List<dynamic>? ?? const [])
      .whereType<Map<String, dynamic>>()
      .toList();
  final resolved = await resolveDnsRulesList(
    templateRules: templateRules,
    activePresetIdsWithDnsRule: activePresetIdsWithDnsRule,
  );
  final templateRulesByName = <String, Map<String, dynamic>>{
    for (final r in templateRules)
      if (r['name'] is String && (r['name'] as String).isNotEmpty)
        r['name'] as String: r,
  };

  final outRules = <Map<String, dynamic>>[];
  // Дополнительные rule_set'ы из kind: srs DNS-правил (registered как local).
  // Возвращаем наружу через config — caller должен мерджить в route.rule_set.
  final extraDnsSrsRuleSets = <Map<String, dynamic>>[];

  // §117 (решение №6): mirror-группа эмитится один раз, атомарно, в порядке
  // routing-правил. Якорь — первая kind:preset запись §061-списка; без
  // preset-якоря — перед template-блоком; совсем без якоря — в конец.
  var mirrorGroupEmitted = false;
  void emitMirrorGroup() {
    if (mirrorGroupEmitted) return;
    mirrorGroupEmitted = true;
    for (final m in dnsMirrors) {
      final rule = dnsMirrorRule(m, emittedServerTags);
      if (rule == null) continue;
      // §771 — владелец: правило-дерево по ruleId; у пресета метка уже на
      // теле (его id копии).
      if (ruleOwner[rule] == null && m.ruleId != null) {
        ruleOwner[rule] = m.ruleId;
      }
      outRules.add(rule);
    }
  }

  // §588 (контракт 1.1.101) — теги наборов, попавших в конфиг: итоговый
  // `route.rule_set` плюс наборы srs-правил этого шага (включённых, с
  // сервером и скачанным файлом). По ним чистятся ссылки `rule_set` своих
  // DNS-правил.
  final liveRuleSetTags = <String>{
    for (final rs in ((config['route'] as Map<String, dynamic>?)?['rule_set']
            as List<dynamic>? ??
        const []))
      if (rs is Map && rs['tag'] is String) rs['tag'] as String,
    for (final e in resolved)
      if (e is DnsRuleSrs &&
          e.enabled &&
          dnsSrsCachedPaths[e.id] != null &&
          switch (e.server ?? e.body?['server']) {
            final String s => serverAlive(s),
            _ => false,
          })
        e.name.isNotEmpty ? e.name : 'dns_srs_${e.id}',
  };

  for (final entry in resolved) {
    if (entry is DnsRulePreset) {
      if (dnsMirrors.isNotEmpty) {
        // §117: запись — позиционный якорь группы; тела preset-правил живут
        // в mirror-группе (порядок routing-правил), per-preset тумблер уже
        // учтён при её сборке (§257: магическая var dns_enable; своего
        // `enabled` у записи нет, §593).
        emitMirrorGroup();
        continue;
      }
      // Legacy-ветка (вызовы без dnsMirrors — shim'ы/старые тесты):
      // позиционная эмиссия тел по записи, как до §117 (§253: правил
      // может быть несколько — порядок шаблона). В сборке ветка тел не
      // получает: `extraDnsRulesByPresetId` непуст только вместе с
      // `dnsMirrors` (custom_rules.dart, §117).
      final bodies = extraDnsRulesByPresetId[entry.presetId];
      if (bodies != null) outRules.addAll(bodies);
      continue;
    }
    if (entry is DnsRuleTemplate &&
        dnsMirrors.isNotEmpty &&
        !mirrorGroupEmitted) {
      emitMirrorGroup(); // нет preset-якоря → группа перед template-блоком
    }
    if (!entry.enabled) continue;
    switch (entry) {
      case DnsRuleInline(:final rule, :final name):
        // §588 (контракт 1.1.101) — висячие ссылки `rule_set` (набор
        // выключен, не скачан, нет в конфиге): имя рядом с живыми убирается;
        // не осталось ни одного — правило выпадает с кодом, а не остаётся
        // «весь DNS на server».
        final kept = cleanDanglingDnsRuleSet(rule, liveRuleSetTags);
        if (kept == null) {
          reportFragmentDropped(
              name.isNotEmpty ? name : 'dns_options', 'dns.rules', 'rule_set');
          continue;
        }
        // §604 — `server` на сервер, которого нет в `dns.servers` (удалён,
        // выключен, выпал): ядро отвечало бы «DNS server not found» на каждый
        // запрос. Правило выпадает с кодом. Serverless-действия (без `server`)
        // не проверяются; выпавшие по detour (§441) входят в
        // [emittedServerTags] — их лечит [healDetourDroppedDnsRefs]. Локальный
        // тег сервера пресета живой, как у наборов.
        final ruleServer = kept['server'];
        if (ruleServer is String &&
            !serverAlive(ruleServer)) {
          reportFragmentDropped(
              name.isNotEmpty ? name : 'dns_options', 'dns.rules', 'server');
          continue;
        }
        dnsEntryName[kept] = name; // 692
        outRules.add(kept);
      case DnsRuleTemplate(:final name):
        final t = templateRulesByName[name];
        if (t != null) {
          final clean = Map<String, dynamic>.from(t)
            ..remove('name')
            ..remove('enabled_default');
          outRules.add(clean);
        }
      case DnsRuleSrs(
          :final id,
          :final name,
          :final body,
          :final srsUrl,
          server: final legacyServer,
          rule: final legacyRule,
        ):
        // §439 A1 — `server` и доп. условия: форма §033 (ключи верхнего
        // уровня) раньше `body` §294. До A1 сборка читала только форму §033,
        // и srs-правило формы §294 в конфиг не попадало.
        final bodyServer = body?['server'];
        final server =
            legacyServer ?? (bodyServer is String ? bodyServer : null);
        final rule = legacyRule ?? body;
        // §604 — без `server` или со `server` на отсутствующий сервер правило
        // выпадает с кодом (раньше — молча).
        if (server == null || !serverAlive(server)) {
          reportFragmentDropped(
              name.isNotEmpty ? name : 'dns_options', 'dns.rules', 'server');
          continue;
        }
        final path = dnsSrsCachedPaths[id];
        if (path == null) {
          // §588 (контракт 1.1.101) — файл набора не скачан: набор не попал
          // в конфиг, правило выпадает с кодом (раньше — молча).
          reportFragmentDropped(
              name.isNotEmpty ? name : 'dns_options', 'dns.rules', 'rule_set');
          continue;
        }
        final tag = name.isNotEmpty ? name : 'dns_srs_$id';
        extraDnsSrsRuleSets.add({
          'type': 'local',
          'tag': tag,
          // §757 (§181 п. 1) — формат по расширению ссылки.
          'format': ruleSetFormatOf(srsUrl ?? ''),
          'path': path,
        });
        final dnsRule = <String, dynamic>{
          'rule_set': tag,
          'server': server,
        };
        // Optional extra fields from rule body (e.g., extra match conditions)
        if (rule != null) {
          for (final e in rule.entries) {
            if (e.key == 'rule_set' || e.key == 'server') continue;
            dnsRule[e.key] = e.value;
          }
        }
        dnsEntryName[dnsRule] = name; // 692
        outRules.add(dnsRule);
      case DnsRulePreset():
        break; // обработан выше
    }
  }
  // §117: якоря не нашлось (нет preset/template записей) → группа в конец.
  if (dnsMirrors.isNotEmpty) emitMirrorGroup();
  if (outRules.isNotEmpty) dns['rules'] = outRules;
  config['dns'] = dns;
  // §441/§443 (SPEC 129 Н10) — правила, `dns.final` и резолверы на серверы,
  // выпавшие из-за висячего detour: одно место политики.
  warningsOut?.addAll(healDetourDroppedDnsRefs(
    config,
    detourDropped: detourDropped,
    defaults: resolverDefaults,
  ));
  if (extraDnsSrsRuleSets.isNotEmpty) {
    // Подмешиваем в route.rule_set (sing-box рекомендует rule_set'ы держать
    // в одном месте). DNS-rule ссылается на этот tag по имени.
    final route = (config['route'] as Map<String, dynamic>?) ?? <String, dynamic>{};
    final existing = (route['rule_set'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        <Map<String, dynamic>>[];
    final knownTags = <String>{
      for (final rs in existing)
        if (rs['tag'] is String) rs['tag'] as String,
    };
    for (final rs in extraDnsSrsRuleSets) {
      final tag = rs['tag'];
      if (tag is String && knownTags.add(tag)) {
        existing.add(rs);
      }
    }
    route['rule_set'] = existing;
    config['route'] = route;
  }

  config['dns'] = dns;
}

/// §588 (контракт 1.1.101, TEMPLATE_LANG §5.1) — ссылки `rule_set` своего
/// DNS-правила против тегов наборов [live], попавших в конфиг.
///
/// - ссылок нет (ключа нет, пустая строка, пустой список, не строка/список)
///   или все живые → [rule] как есть;
/// - часть висячих → копия правила со списком уцелевших (форма списка
///   сохраняется);
/// - висячие ВСЕ → `null`: правило выпадает целиком, ссылку не снимаем с
///   сохранением правила по `server`.
///
/// Живой считается и локальный тег, однозначно принадлежащий одному
/// префиксованному `<preset_id>:<tag>`: его позже перепишет
/// [healPresetTagPrefix] (§103 C7).
Map<String, dynamic>? cleanDanglingDnsRuleSet(
    Map<String, dynamic> rule, Set<String> live) {
  // §104 (контракт 1.1.107) — то же в под-правилах логического правила.
  return cleanRuleSetRefsDeep(rule, (ref) => liveTagOf(ref, live) != null);
}

/// Указывает ли [ref] на работающий DNS-сервер. [live] — включённые, [listed] —
/// все серверы списка: свой сервер главнее серверов пресетов и выключенным, а
/// имя, общее у двух пресетов, не угадывается.
bool isLiveServerRef(String ref, Set<String> live,
        {required Set<String> listed}) =>
    live.contains(liveTagOf(ref, listed));

/// Тег из [live], на который указывает [ref]: он сам либо единственный
/// `<preset_id>:<ref>`. `null` — такого нет или их несколько.
String? liveTagOf(String ref, Set<String> live) {
  if (live.contains(ref)) return ref;
  final named = live.where((t) {
    final sep = t.indexOf(':');
    return sep > 0 && t.substring(sep + 1) == ref;
  }).toList();
  return named.length == 1 ? named.single : null;
}

/// §061 + §033: разрешает текущий список DNS-правил из storage.
///
/// Делает три вещи в одном проходе:
/// 1. **Orphan cleanup:** записи `kind: template/preset` чьи identifiers больше
///    не существуют в текущем шаблоне / активных custom_rules.kind:preset —
///    выбрасываются. `kind: inline/srs` всегда сохраняются.
/// 2. **Auto-discovery:** template-правила и `kind: preset` записи для
///    активных custom_rules.kind:preset (с dns_rule в шаблоне) которые
///    появились/обнаружились впервые — добавляются (preset перед template-
///    блоком, template — в конец).
/// 3. **Persist:** если результат отличается от storage — сохраняем сразу.
///
/// §439 A1 — записи, которые модель не выражает (незнакомый вид, формы §032),
/// сюда не приходят и сохранением не стираются: их держит репозиторий.
///
/// Используется и `applyCustomDns` (build pipeline), и `DnsSettingsTab`
/// (вкладка DNS экрана Routing, UI load) — единая точка истины.
Future<List<DnsRuleRef>> resolveDnsRulesList({
  required List<Map<String, dynamic>> templateRules,
  required Set<String> activePresetIdsWithDnsRule,
}) async {
  final stored = await SettingsStorage.getDnsRulesList();

  final templateNames = <String>{
    for (final r in templateRules)
      if (r['name'] is String && (r['name'] as String).isNotEmpty)
        r['name'] as String,
  };

  final result = <DnsRuleRef>[];
  final seenTemplateNames = <String>{};
  final seenPresetIds = <String>{};

  for (final entry in stored) {
    switch (entry) {
      // SRS-записи всегда сохраняются (cached file проверяется на build,
      // не здесь).
      case DnsRuleInline() || DnsRuleSrs():
        result.add(entry);
      case DnsRuleTemplate(:final name):
        if (templateNames.contains(name)) {
          result.add(entry);
          seenTemplateNames.add(name);
        }
      case DnsRulePreset(:final presetId):
        // Mandatory link (§033): запись сохраняется только если есть
        // соответствующий active custom_rules.kind:preset И preset имеет
        // dns_rule в шаблоне.
        if (activePresetIdsWithDnsRule.contains(presetId)) {
          result.add(entry);
          seenPresetIds.add(presetId);
        }
    }
  }

  // §061 default order: inline (user) → preset → template.
  // Auto-discovery вставляет новые preset DNS rules ПЕРЕД первой
  // template-записью (чтобы preset имел приоритет в матчинге); новые
  // template-defaults — append в конец (lowest priority).
  //
  // Stored entries сохраняют свой пользовательский порядок (юзер мог
  // перетащить через drag-handle); auto-discovery затрагивает только
  // НОВЫЕ записи.
  var templateBlockStart = result.indexWhere((e) => e is DnsRuleTemplate);
  if (templateBlockStart < 0) templateBlockStart = result.length;

  // Auto-discover недостающие preset DNS rules — вставляем перед template-блоком.
  // §033 auto-link: для каждого active custom_rules.kind:preset (имеющего
  // dns_rule в шаблоне) создаём соответствующую `kind: preset` запись в
  // dns_options.rules с enabled=true.
  for (final pid in activePresetIdsWithDnsRule) {
    if (seenPresetIds.contains(pid)) continue;
    result.insert(
        templateBlockStart, DnsRulePreset(presetId: pid));
    templateBlockStart++;
  }

  // Auto-discover недостающие template-defaults — append в конец
  for (final r in templateRules) {
    final name = r['name'];
    if (name is! String || name.isEmpty) continue;
    if (seenTemplateNames.contains(name)) continue;
    final enabledDefault = r['enabled_default'] != false;
    result.add(DnsRuleTemplate(name: name, enabled: enabledDefault));
  }

  // §117 (решение №6): kind:preset записи — часть атомарной mirror-группы;
  // держим их соседними (компакция к позиции первой). Standalone-правила
  // могут стоять только выше или ниже группы целиком, не внутри.
  final firstPresetIdx = result.indexWhere((e) => e is DnsRulePreset);
  if (firstPresetIdx >= 0) {
    final presetBlock =
        result.whereType<DnsRulePreset>().toList(growable: false);
    if (presetBlock.length > 1) {
      result.removeWhere((e) => e is DnsRulePreset);
      result.insertAll(firstPresetIdx, presetBlock);
    }
  }

  // Persist если изменилось.
  if (!const ListEquality<DnsRuleRef>().equals(stored, result)) {
    await SettingsStorage.saveDnsRulesList(result);
  }
  return result;
}

/// Итоговое DNS-правило одного mirror'а в `dns.rules` или `null`, если оно
/// не эмитится (сервер не попал в [emittedServerTags]). Вынесено из
/// `applyCustomDns` для раннера корпуса `rule_dns` (§135 контракта).
Map<String, dynamic>? dnsMirrorRule(
    DnsMirrorEntry m, Set<String> emittedServerTags) {
  if (m.presetId != null) {
    // Preset-источник: body несёт server (serverless-действия §253 —
    // predefined/reject — без него, эмитятся как есть). Defensive:
    // dangling server (преcет-сервер не дожил до dns.servers) → тихо
    // пропускаем.
    final srv = m.body['server'];
    if (srv is String && !emittedServerTags.contains(srv)) return null;
    return m.body;
  }
  if (m.serverless) {
    // §256 — Rule-источник, serverless (Force IPv4 predefined, §683 Fixed
    // IP): тело самодостаточно, server не подставляем и не режем по его
    // отсутствию.
    return m.body;
  }
  // Rule-источник: пропавший сервер → DNS-rule тихо не эмитится
  // (решение №3).
  if (!emittedServerTags.contains(m.serverTag)) return null;
  return {...m.body, 'server': m.serverTag};
}
