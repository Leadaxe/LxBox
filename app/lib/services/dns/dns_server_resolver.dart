import 'package:collection/collection.dart' show mergeSort;

import '../../models/custom_rule.dart';
import '../../models/dns_ref.dart';
import '../../models/parser_config.dart' show WizardVar;
import '../builder/post_steps.dart'
    show resolveTemplateDnsServerBody;
import '../builder/preset_expand.dart' show normalizeDnsDetour;
import 'dns_server_holds.dart';
import 'resolved_server.dart';

/// §044: render list — typed `ResolvedServer` для каждой ref-записи.
///
/// Single source of truth для полей:
/// - `tag` — из ref'а (синтезируется в body для display)
/// - `description` — из ref'а если переопределён, иначе из canonical
/// - `enabled` — из ref'а
/// - `body` — для inline это `ref.body` + injected tag; для template —
///   §117-обёртка `{vars, server}` с подставленными `@var`'ами (значения из
///   `ref.varValues` / дефолты) + нормализованный detour (display = emit);
///   для preset — canonical lookup + strip meta + injected tag
///
/// `kind` / `overrides` / `presetLabel` / `vars` / `varValues` /
/// `lockedByPreset` — typed accessors на `ResolvedServer`.
///
/// — pure.
List<ResolvedServer> resolveDisplayedServers(
  List<DnsServerRef> servers,
  Map<String, Map<String, dynamic>> templateByTag,
  Map<String, Map<String, dynamic>> presetServersByTag, {
  // §117 задача 3: tag → имя routing-правила с активной DNS-опцией
  // (lifecycle-лок «used by <правило>»).
  Map<String, String> ruleRefsByTag = const {},
  // §680 — значения пикеров вкладки: сервер под ними залочен с меткой
  // [dnsFinalLabel] / [defaultResolverLabel] (caller передаёт локализованные).
  String dnsFinal = '',
  String defaultResolver = '',
  String dnsFinalLabel = 'DNS Final',
  String defaultResolverLabel = 'Default Domain Resolver',
}) {
  final out = <ResolvedServer>[];
  for (final ref in servers) {
    final tag = ref.tag;
    if (tag.isEmpty) continue;

    final ServerKind kind;
    final Map<String, dynamic> body;
    ServerKind? overrides;
    String? presetLabel;
    var presetId = '';
    String? canonicalDescription;
    var vars = const <WizardVar>[];
    var varValues = const <String, String>{};

    switch (ref) {
      case DnsServerInline():
        kind = ServerKind.inline;
        body = Map<String, dynamic>.from(ref.body);
        // Override-detection (preset wins over template).
        if (presetServersByTag.containsKey(tag)) {
          overrides = ServerKind.preset;
          final p = presetServersByTag[tag]!;
          presetLabel = p['_preset_label']?.toString();
          presetId = p['_preset_id']?.toString() ?? '';
          canonicalDescription = p['description']?.toString();
        } else if (templateByTag.containsKey(tag)) {
          overrides = ServerKind.template;
          canonicalDescription = templateByTag[tag]?['description']?.toString();
        }
      case DnsServerPreset():
        kind = ServerKind.preset;
        final p = presetServersByTag[tag];
        if (p == null) continue; // orphan
        body = Map<String, dynamic>.from(p)
          ..remove('_preset_label')
          ..remove('_preset_id');
        presetLabel = p['_preset_label']?.toString();
        presetId = ref.presetId.isNotEmpty
            ? ref.presetId
            : p['_preset_id']?.toString() ?? '';
        canonicalDescription = p['description']?.toString();
      case DnsServerTemplate():
        kind = ServerKind.template;
        final t = templateByTag[tag];
        if (t == null) continue; // orphan
        // §117: обёртка `{description, enabled, vars?, server}` — body это
        // `server` с подставленными vars; display показывает emit-форму
        // (detour normalized), поэтому direct-out в диалоге не светится.
        varValues = ref.varValues;
        final resolvedBody =
            resolveTemplateDnsServerBody(t, varValues: varValues);
        if (resolvedBody == null) continue; // malformed wrapper
        normalizeDnsDetour(resolvedBody);
        body = resolvedBody;
        vars = (t['vars'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(WizardVar.fromJson)
            .toList();
        canonicalDescription = t['description']?.toString();
    }

    // Synthesize tag в body (single source of truth — ref.tag).
    // Strip meta (description/enabled из canonical body не нужны).
    body
      ..['tag'] = tag
      ..remove('description')
      ..remove('enabled');

    // Resolved description: ref.description если есть; иначе canonical's.
    final refDesc = ref.description;
    final description = (refDesc != null && refDesc.isNotEmpty)
        ? refDesc
        : (canonicalDescription ?? '');

    out.add(ResolvedServer(
      kind: kind,
      tag: tag,
      description: description,
      enabled: ref.enabled,
      body: body,
      overrides: overrides,
      presetLabel: presetLabel,
      presetId: presetId,
      vars: vars,
      varValues: varValues,
      usedByRule: ruleRefsByTag[tag],
    ));
  }
  // §044: render-order — template → preset → inline (см. ServerKind enum).
  // Внутри группы порядок человека; `List.sort` его держит только до 32 строк.
  // §695 — override стоит на месте своей записи: ключ — вид canonical'а.
  mergeSort(out,
      compare: (a, b) => (a.overrides ?? a.kind)
          .index
          .compareTo((b.overrides ?? b.kind).index));
  final listRefs = dnsServerListRefs(
    out,
    dnsFinal: dnsFinal,
    defaultResolver: defaultResolver,
    dnsFinalLabel: dnsFinalLabel,
    defaultResolverLabel: defaultResolverLabel,
  );
  // §695 итерация 4 — те же ссылки без членства в группе: держат выключение.
  final disableRefs = dnsServerListRefs(
    out,
    dnsFinal: dnsFinal,
    defaultResolver: defaultResolver,
    dnsFinalLabel: dnsFinalLabel,
    defaultResolverLabel: defaultResolverLabel,
    includeGroups: false,
  );
  // §695 итерация 4 — включённые группы, которые сборка не выпустит: тот
  // же критерий эмиссии ([dnsServerRefEmitted]) и та же неподвижная точка,
  // что у фильтра членов сборки.
  final emptied = dnsGroupsEmptiedInBuild(out, templateByTag);
  // §695 — члены групп по списку.
  final listTags = {for (final s in out) s.tag};
  final liveTags = {
    for (final s in out)
      if (s.enabled || s.forceIncluded) s.tag,
  };
  return [
    for (final s in out)
      s.withListState(
        usedByList: listRefs[s.tag],
        disableHeldBy: disableRefs[s.tag],
        groupMembersInList:
            s.isGroup ? _groupMembers(s, listTags).length : 0,
        groupLiveMembers: s.isGroup ? _groupMembers(s, liveTags).length : 0,
        emptiedInBuild: emptied.contains(s.tag),
      ),
  ];
}

/// §695 итерация 4 (лаунчер SPEC 212, `EmptiedDNSGroups`) — теги групп
/// [servers], которые сборка эмитит, но снимает: после чистки состава по
/// эмитируемым записям не осталось ни одного члена. Эмитируется запись,
/// включённая или force-include (пресет, DNS-опция правила, `required`
/// шаблона). Неподвижная точка: снятая группа уходит из состава объемлющей.
/// Ключ `hosts` не учитывается. — pure.
Set<String> dnsGroupsEmptiedInBuild(
  List<ResolvedServer> servers,
  Map<String, Map<String, dynamic>> templateByTag,
) {
  final alive = <String>{
    for (final s in servers)
      if (s.enabled ||
          s.forceIncluded ||
          (s.kind == ServerKind.template &&
              templateByTag[s.tag]?['required'] == true))
        s.tag,
  };
  final emptied = <String>{};
  for (var changed = true; changed;) {
    changed = false;
    for (final g in servers) {
      if (!g.isGroup || !alive.contains(g.tag) || emptied.contains(g.tag)) {
        continue;
      }
      if (_groupMembers(g, alive).isEmpty) {
        alive.remove(g.tag);
        emptied.add(g.tag);
        changed = true;
      }
    }
  }
  return emptied;
}

/// §695 — члены группы [g] (теги `servers[]`, без себя), которые есть в
/// [tags].
Set<String> _groupMembers(ResolvedServer g, Set<String> tags) => {
      for (final m in (g.body['servers'] as List<dynamic>? ?? const []))
        if (m?.toString() case final t? when t != g.tag && tags.contains(t)) t,
    };

/// §680 — кто из самого списка ссылается на сервер: tag → метки источников.
/// Расчёт ссылок — [dnsServerListHolds] (общий с импортом бэкапа, §681);
/// здесь только подписи: группа и `domain_resolver` — description
/// сервера-источника, иначе его тег; [dnsFinal] / [defaultResolver] — метки
/// [dnsFinalLabel] / [defaultResolverLabel]. Держит любая запись списка,
/// включённая или нет (§680, §695 правило 3). [includeGroups] `false` —
/// без членства в группе (`servers[]` и `hosts`): так считается, кто держит
/// выключение (§695 итерация 4). — pure.
Map<String, List<String>> dnsServerListRefs(
  List<ResolvedServer> servers, {
  String dnsFinal = '',
  String defaultResolver = '',
  String dnsFinalLabel = 'DNS Final',
  String defaultResolverLabel = 'Default Domain Resolver',
  bool includeGroups = true,
}) {
  final labelByTag = <String, String>{};
  for (final s in servers) {
    labelByTag.putIfAbsent(
        s.tag, () => s.description.isNotEmpty ? s.description : s.tag);
  }
  final holds = dnsServerListHolds(
    [
      for (final s in servers)
        (tag: s.tag, body: s.body),
    ],
    dnsFinal: dnsFinal,
    defaultResolver: defaultResolver,
  );
  final refs = <String, List<String>>{};
  for (final e in holds.entries) {
    final labels = <String>[];
    for (final h in e.value) {
      if (!includeGroups && h.kind == DnsHoldKind.group) continue;
      final label = switch (h.kind) {
        DnsHoldKind.dnsFinal => dnsFinalLabel,
        DnsHoldKind.defaultDomainResolver => defaultResolverLabel,
        _ => labelByTag[h.source] ?? h.source,
      };
      if (!labels.contains(label)) labels.add(label);
    }
    if (labels.isNotEmpty) refs[e.key] = labels;
  }
  return refs;
}

/// §680 — дефолтный сервер для авто-выбора (DNS-опция правила,
/// `domain_resolver` hostname-адреса): `google_udp`, если он в [tags];
/// иначе первый пригодный ([eligible] — не fakeip/hosts); иначе пусто.
/// [tags] — только теги списка: сервер вне списка дал бы висящую ссылку.
/// — pure.
String defaultDnsServerTag(
  List<String> tags, {
  bool Function(String tag)? eligible,
}) {
  if (tags.contains('google_udp')) return 'google_udp';
  for (final t in tags) {
    if (t.isNotEmpty && (eligible == null || eligible(t))) return t;
  }
  return '';
}

/// Tags доступные в dropdown'ах (DNS Final / Default Resolver / per-rule).
/// Filter `enabled` на ref-level. §695 правило 2: выключенное выбрать
/// нельзя, исключений для force-include нет (выбранное включено: лок +
/// нормализация [normalizeReferencedDnsServers]).
///
/// pure.
List<String> enabledServerTags(List<ResolvedServer> displayedServers) {
  final out = <String>[];
  for (final s in displayedServers) {
    if (!s.enabled) continue;
    if (s.tag.isEmpty) continue;
    out.add(s.tag);
  }
  return out;
}

/// §117 (задача 4b): rename тега inline-сервера — каскад по ссылкам в
/// state'е DNS-экрана, чтобы переименование не орфанило рефы:
/// - `domain_resolver` в body других inline-серверов;
/// - §699: `servers` и `hosts` inline-групп (и override шаблонных);
/// - значения vars типа `dns_servers` (dom_resolver) у template-серверов;
/// - `server` в §061 DNS-правилах (kind inline/srs);
/// - `dns_final` / `dns_default_domain_resolver`.
///
/// Мутирует [servers]/[rules] in-place; обновлённые resolver-значения
/// возвращает record'ом. Рефы routing-правил (задача 3) — отдельным
/// [renameRuleDnsServerTag] (другой storage). — pure.
({String dnsFinal, String defaultResolver}) renameDnsServerTagRefs({
  required List<DnsServerRef> servers,
  required List<DnsRuleRef> rules,
  required Map<String, Map<String, dynamic>> templateByTag,
  required String oldTag,
  required String newTag,
  required String dnsFinal,
  required String defaultResolver,
}) {
  for (var i = 0; i < servers.length; i++) {
    final entry = servers[i];
    switch (entry) {
      case DnsServerInline(:final body):
        var next = body;
        if (body['domain_resolver'] == oldTag) {
          next = {...next, 'domain_resolver': newTag};
        }
        // §699 — `servers` и `hosts` групп (inline и override шаблонной):
        // без этого переименованный член выпадал из группы на сборке как
        // `unknown`. Строка (Listable ядра) остаётся строкой.
        if (body['type'] == 'group') {
          for (final key in const ['servers', 'hosts']) {
            final v = next[key];
            if (v is List && v.contains(oldTag)) {
              next = {
                ...next,
                key: [for (final m in v) m == oldTag ? newTag : m],
              };
            } else if (v == oldTag) {
              next = {...next, key: newTag};
            }
          }
        }
        if (!identical(next, body)) {
          servers[i] = entry.copyWith(body: next);
        }
      case DnsServerTemplate(:final varValues) when varValues.isNotEmpty:
        // Только vars типа dns_servers — enum-значение может текстуально
        // совпасть с тегом, его не трогаем.
        final wrapper = templateByTag[entry.tag];
        final dnsVarNames = <String>{
          for (final d in (wrapper?['vars'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>())
            if (d['type'] == 'dns_servers' && d['name'] is String)
              d['name'] as String,
        };
        if (dnsVarNames.any((name) => varValues[name] == oldTag)) {
          servers[i] = entry.copyWith(varValues: {
            for (final e in varValues.entries)
              e.key: dnsVarNames.contains(e.key) && e.value == oldTag
                  ? newTag
                  : e.value,
          });
        }
      case DnsServerTemplate() || DnsServerPreset():
        break;
    }
  }

  for (var i = 0; i < rules.length; i++) {
    final entry = rules[i];
    switch (entry) {
      case DnsRuleInline(:final rule) when rule['server'] == oldTag:
        rules[i] = entry.copyWith(rule: {...rule, 'server': newTag});
      case DnsRuleSrs(:final server) when server == oldTag:
        rules[i] = entry.copyWith(server: newTag);
      // §439 A1 — сборка читает `server` и из `body` (форма §294).
      case DnsRuleSrs(:final body?) when body['server'] == oldTag:
        rules[i] = entry.copyWith(body: {...body, 'server': newTag});
      default:
        break;
    }
  }

  return (
    dnsFinal: dnsFinal == oldTag ? newTag : dnsFinal,
    defaultResolver: defaultResolver == oldTag ? newTag : defaultResolver,
  );
}

/// §117 (задача 4b): rename тега в DNS-опциях routing-правил (задача 3,
/// `dns.serverTag`). Возвращает обновлённый список; если ссылок нет —
/// исходный (identical — caller может не персистить). — pure.
List<CustomRule> renameRuleDnsServerTag(
  List<CustomRule> rules,
  String oldTag,
  String newTag,
) {
  var changed = false;
  final out = rules.map((cr) {
    final dns = cr.dns;
    if (dns == null || dns.serverTag != oldTag) return cr;
    changed = true;
    return switch (cr) {
      CustomRuleTree() => cr.copyWith(dns: dns.copyWith(serverTag: newTag)),
      CustomRulePreset() => cr,
      // §225 — json-правило не имеет dns-опции (cr.dns==null отсеян выше).
      CustomRuleJson() => cr,
    };
  }).toList(growable: false);
  return changed ? out : rules;
}

/// §033: orphan-cleanup safety — only persist entries whose source still
/// exists. UI mutation already filtered, но keep guard symmetric с
/// resolveDnsRulesList semantics.
///
/// pure.
List<DnsRuleRef> cleanDnsRulesForPersist(
  List<DnsRuleRef> rules,
  Map<String, Map<String, dynamic>> templateRulesByName,
  Map<String, List<Map<String, dynamic>>> presetRulesByPresetId,
) {
  return rules
      .where((e) => switch (e) {
            DnsRuleInline() || DnsRuleSrs() => true,
            DnsRuleTemplate(:final name) =>
              templateRulesByName.containsKey(name),
            DnsRulePreset(:final presetId) =>
              presetRulesByPresetId.containsKey(presetId),
          })
      .toList();
}

/// §682 — Default Domain Resolver через туннель: резолвер ищет адреса узлов,
/// пока туннеля ещё нет, и запрос через `detour` ждёт сам себя. Возвращает
/// тег Направления, когда предупреждать, иначе null:
/// - одиночный сервер — его `detour` после нормализации (`direct-out` = нет);
/// - группа — только если ВСЕ эмитируемые члены (есть в списке, включены или
///   залочены) с `detour`; тег — первого из них. Хоть один прямой член,
///   член-группа или ни одного эмитируемого — null.
/// Тела берутся из [servers] (template — с подставленными vars). — pure.
String? defaultResolverTunnelDetour(
  String resolverTag,
  List<ResolvedServer> servers,
) {
  final byTag = {for (final s in servers) s.tag: s};
  String? detourOf(ResolvedServer s) {
    if (s.body['type'] == 'group') return null;
    final body = Map<String, dynamic>.of(s.body);
    normalizeDnsDetour(body);
    final d = body['detour'];
    return d is String && d.isNotEmpty ? d : null;
  }

  final selected = byTag[resolverTag];
  if (selected == null) return null;
  if (selected.body['type'] != 'group') return detourOf(selected);
  final members = selected.body['servers'];
  if (members is! List) return null;
  String? first;
  var emitted = 0;
  for (final m in members) {
    final member = byTag[m?.toString() ?? ''];
    if (member == null || member.tag == selected.tag) continue;
    if (!member.enabled && !member.forceIncluded) continue;
    emitted++;
    final d = detourOf(member);
    if (d == null) return null;
    first ??= d;
  }
  return emitted == 0 ? null : first;
}
