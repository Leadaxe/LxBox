part of '../post_steps.dart';

// ===========================================================================
// §043: DNS servers — refs by kind (симметрия с §061 DNS rules)
// §117: template-серверы в обёртке `{description, enabled, vars?, server}`
// ===========================================================================

/// §117: tag template-server-обёртки `{description, enabled, vars?, server}`.
/// Single source of truth — `server.tag` (top-level `tag` больше нет).
String? templateDnsServerTag(Map<String, dynamic> entry) {
  final server = entry['server'];
  if (server is! Map) return null;
  final tag = server['tag'];
  return (tag is String && tag.isNotEmpty) ? tag : null;
}

/// §117: tag → wrapper map для `dns_options.servers` шаблона. Используется
/// и build'ом (applyCustomDns), и UI (вкладка DNS экрана Routing, DnsSettingsTab) — единая точка.
Map<String, Map<String, dynamic>> templateDnsServersByTag(
  List<Map<String, dynamic>> templateServers,
) {
  return {
    for (final s in templateServers)
      if (templateDnsServerTag(s) != null) templateDnsServerTag(s)!: s,
  };
}

/// §117: резолв template-обёртки в sing-box server body.
///
/// Deep-copy `server` + подстановка `@var`-плейсхолдеров: значение юзера из
/// `varValues` ref-записи (непустое после подрезки, §441 Н3) → иначе
/// `default_value` определения (пустой → null → ключи с этим `@var`
/// выпадают, семантика §033). Обёртка без `vars` (local_dns_resolver) —
/// чистая копия `server`.
///
/// §441 (SPEC 129 §4.1) — `@name`, которого сервер не объявил, из записи не
/// подставляется: глобальный проход сборки `dns_options` не видит, и литерал
/// `@name` ушёл бы в конфиг. Ключ с таким плейсхолдером выпадает, имя — в
/// [unknownVarsOut] (сборка называет его warning'ом).
///
/// §555 / §570 (контракт 1.1.70, §66) — телу видны ВСЕ переменные шаблона,
/// как телам пресетов: имя, которого сервер не объявил, берётся из
/// [globalVars] (свои `vars` сервера сильнее). Пустое значение — Dropped
/// ключа. Неизвестным остаётся имя, которого нет ни у сервера, ни в шаблоне.
///
/// `detour` здесь НЕ нормализуется — это делает caller
/// ([resolveDnsServersBodies] / UI), у которого есть контекст знакомых
/// outbound'ов.
Map<String, dynamic>? resolveTemplateDnsServerBody(
  Map<String, dynamic> wrapper, {
  Map<String, dynamic> varValues = const {},
  Map<String, String> globalVars = const {},
  List<String>? unknownVarsOut,
}) {
  final server = wrapper['server'];
  if (server is! Map) return null;
  final body = deepCopyJson(Map<String, dynamic>.from(server));
  final varsMap = <String, dynamic>{};
  for (final d
      in (wrapper['vars'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()) {
    final name = d['name']?.toString();
    if (name == null || name.isEmpty) continue;
    final user = varValues[name]?.toString().trim();
    if (user != null && user.isNotEmpty) {
      varsMap[name] = user;
    } else {
      final def = d['default_value']?.toString() ?? '';
      varsMap[name] = def.isEmpty ? null : def;
    }
  }
  for (final e in globalVars.entries) {
    varsMap.putIfAbsent(e.key, () => e.value.isEmpty ? null : e.value);
  }
  final result = walk(body, (name) {
    if (!varsMap.containsKey(name)) {
      unknownVarsOut?.add(name);
      return Dropped.instance;
    }
    final v = varsMap[name];
    return v ?? Dropped.instance;
  });
  return result is Map<String, dynamic> ? result : null;
}

/// §043: Auto-discovery + orphan cleanup для `dns_options.servers`.
///
/// Используется и UI (DnsSettingsTab — вкладка DNS экрана Routing) и build-time pipeline'ом — единая
/// точка истины. Persist'ит в storage если результат отличается от
/// сохранённого.
///
/// **Resolve order — user → preset → template:**
/// - Walk stored entries; orphan-cleanup'им template/preset entries чьи tag'и
///   не существуют в текущем template / active preset'ах. Inline keep всегда.
///   Повтор тега — первая запись побеждает.
/// - Auto-discovery: для каждого preset/template-server'а tag которого нет
///   в storage — append'им новую entry со значением `enabled` из template'а
///   (для template) либо `true` (для preset).
///
/// §439 — ключи [presetServersByTag] — теги конфига: у серверов пресета они
/// в пространстве его id (`ru-direct:dns_ru`, `namespacePresetTags`), та же
/// форма, что у [DnsServerPreset.tag] из хранения. [presetIdByTag] (тег
/// сервера → `preset_id` пресета, который его внёс) заполняет
/// [DnsServerPreset.presetId] нового сервера; у сохранённого id берётся из
/// пространства тега.
///
/// §439 A1 — записи, которые кодек не читает (незнакомый вид), сюда не
/// приходят и сохранением не стираются: их держит репозиторий.
///
/// §695 правило 5 — после посева нормализация ссылок
/// ([normalizeReferencedDnsServers]): выключенная запись, на которую есть
/// ссылка, включается. Значения пикеров — [dnsFinal] / [defaultResolver]
/// (пусто = не проверять), цели DNS-опций маршрутных правил —
/// [ruleReferencedTags]. Каждое включение — строка в лог приложения.
Future<List<DnsServerRef>> resolveDnsServersList({
  required List<Map<String, dynamic>> templateServers,
  required Map<String, Map<String, dynamic>> presetServersByTag,
  Map<String, String> presetIdByTag = const {},
  String dnsFinal = '',
  String defaultResolver = '',
  Set<String> ruleReferencedTags = const {},
}) async {
  final stored = await SettingsStorage.getDnsServers();
  // §680 — посев шаблонных серверов один раз: признак «список создан» —
  // наличие ключа `dns.servers`. Пустой сохранённый список не досевается.
  final seeded = await SettingsStorage.hasDnsServersList();
  // §117: template-серверы — обёртки `{description, enabled, vars?, server}`,
  // tag живёт в `server.tag`.
  final templateByTag = templateDnsServersByTag(templateServers);

  // Step 1: orphan-cleanup, preserving user order.
  final result = <DnsServerRef>[];
  final seen = <String>{};
  for (final entry in stored) {
    if (seen.contains(entry.tag)) continue;
    final keep = switch (entry) {
      DnsServerInline() => true,
      DnsServerTemplate() => templateByTag.containsKey(entry.tag),
      DnsServerPreset() => presetServersByTag.containsKey(entry.tag),
    };
    if (!keep) continue; // orphan
    result.add(entry);
    seen.add(entry.tag);
  }

  // Step 2: auto-discover missing preset entries (preset > template priority).
  for (final tag in presetServersByTag.keys) {
    if (seen.contains(tag)) continue;
    result.add(DnsServerPreset(
        enabled: true, tag: tag, presetId: presetIdByTag[tag] ?? ''));
    seen.add(tag);
  }
  // Step 3: посев шаблонных серверов (наследуют enabled из template) — только
  // на первом запуске, пока ключа нет (§680). Дальше список принадлежит
  // пользователю: новые серверы шаблона появляются в каталоге по (+).
  if (!seeded) {
    for (final s in templateServers) {
      final tag = templateDnsServerTag(s);
      if (tag == null) continue;
      if (seen.contains(tag)) continue;
      final enabled = s['enabled'] != false;
      result.add(DnsServerTemplate(enabled: enabled, tag: tag));
      seen.add(tag);
    }
  }

  // Step 4 (§695 правило 5): на что есть ссылка, то включено. Старое
  // состояние (до 2.25.17 можно было выключить группу под пикерами) лечится
  // здесь; у консистентного списка шаг ничего не меняет.
  final normalized = normalizeReferencedDnsServers(
    result,
    templateByTag: templateByTag,
    presetServersByTag: presetServersByTag,
    dnsFinal: dnsFinal,
    defaultResolver: defaultResolver,
    ruleReferencedTags: ruleReferencedTags,
  );
  for (final e in normalized.enabled.entries) {
    AppLog.I.info(
        'DNS server "${e.key}" enabled: referenced by ${e.value.join(', ')}');
  }

  // Step 5: persist if changed (не писать на каждый load). Посев меняет
  // состав — ключ записывается, и шаг 3 больше не выполняется.
  if (!const ListEquality<DnsServerRef>().equals(stored, normalized.list)) {
    await SettingsStorage.saveDnsServers(normalized.list);
  }
  return normalized.list;
}

/// §695 правило 5 — выключенные записи [servers], на которые есть ссылка по
/// правилу 3, получают `enabled: true`. Ссылки (независимо от `enabled`
/// ссылающейся записи): `domain_resolver` другого сервера списка ([dnsServerListHolds]; тело
/// template — после подстановки vars),
/// [dnsFinal] / [defaultResolver], цель DNS-опции маршрутного правила
/// ([ruleReferencedTags]). Сам сервер пресета ссылкой не считается: его
/// выключатель хранится как есть, сборка эмитит его force-include (§117);
/// [presetServersByTag] — только тела для ссылок. Возвращает список
/// (порядок прежний) и включённые теги → источники в словаре `used_by`
/// (`server:<tag>`, `final`, `rule`). §695 итерация 4 — членство в группе
/// (и ключ `hosts`) не включает: член выключается, группа его пропускает.
/// — pure.
({List<DnsServerRef> list, Map<String, List<String>> enabled})
    normalizeReferencedDnsServers(
  List<DnsServerRef> servers, {
  required Map<String, Map<String, dynamic>> templateByTag,
  Map<String, Map<String, dynamic>> presetServersByTag = const {},
  String dnsFinal = '',
  String defaultResolver = '',
  Set<String> ruleReferencedTags = const {},
}) {
  if (servers.every((s) => s.enabled)) {
    return (list: servers, enabled: const {});
  }
  final bodies = <({String tag, Map<String, dynamic> body})>[
    for (final s in servers)
      if (s.tag.isNotEmpty)
        if (switch (s) {
          DnsServerInline(:final body) => body,
          DnsServerTemplate(:final tag, :final varValues) =>
            switch (templateByTag[tag]) {
              final t? => resolveTemplateDnsServerBody(t, varValues: varValues),
              null => null,
            },
          DnsServerPreset(:final tag) => presetServersByTag[tag],
        }
            case final body?)
          (tag: s.tag, body: body),
  ];
  final holds = dnsServerListHolds(bodies,
      dnsFinal: dnsFinal, defaultResolver: defaultResolver);
  final enabled = <String, List<String>>{};
  final list = <DnsServerRef>[];
  for (final s in servers) {
    final by = s.enabled
        ? const <String>[]
        : [
            for (final h in holds[s.tag] ?? const <DnsServerHold>[])
              // §695 итерация 4 — членство в группе выключению не мешает:
              // группа выключенного члена пропускает (лаунчер SPEC 212).
              if (h.kind != DnsHoldKind.group) h.usedBy,
            if (ruleReferencedTags.contains(s.tag)) 'rule',
          ];
    if (by.isEmpty) {
      list.add(s);
    } else {
      enabled[s.tag] = by;
      list.add(s.withEnabled(true));
    }
  }
  return (list: list, enabled: enabled);
}

/// §043 + §044 + §117: Resolves ref-list в final list of sing-box server
/// bodies для `config.dns.servers`.
///
/// Source резолва:
/// - `kind: inline` → `entry.body` (partial, без tag/description/enabled — §044).
/// - `kind: template` → `templateByTag[entry.tag]` — обёртка
///   `{description, enabled, vars?, server}`; body = `server` с подставленными
///   `@var`'ами (значения юзера из `entry.varValues` или дефолты — §117).
/// - `kind: preset` → lookup `presetServersByTag[entry.tag]`.
///
/// Synthesis (запротоколированная магия §044):
/// - `body['tag'] = entry.tag` — single source of truth, инжект из ref'а.
/// - Strip `description` / `enabled` (sing-box их не использует) из body
///   независимо от source'а.
/// - Filter `enabled != false` на уровне ref'а (вычитаем disabled-серверы).
///   §117 исключение (lifecycle, locked №7): сервер, реферимый активным
///   пресетом (tag есть в `presetServersByTag`) ИЛИ активным правилом с
///   DNS-опцией (tag в [ruleReferencedTags], задача 3), — **force-include**
///   независимо от `enabled` — иначе DNS-правило ссылается в пустоту.
/// - `detour` нормализуется ([normalizeDnsDetour]): `direct-out` → ключ не
///   пишется (§117 решение №2). §441 (SPEC 129 Н10, вторая линия
///   fail-closed) — `detour` на тег, которого нет в [knownOutboundTags],
///   сервер НЕ эмитит: снятый ключ пустил бы его запросы мимо выбранного
///   маршрута. Тег — в [detourDroppedOut], warning — в [warningsOut]; ссылки
///   на него лечит [healDetourDroppedDnsRefs]. `knownOutboundTags == null` —
///   проверка только на direct-out.
/// - §312: члены DNS-групп (`type: group`) фильтруются пост-проходом по
///   реально эмитированным тегам ([_filterDnsGroupMembers]); каждый дроп —
///   warning в [warningsOut]. Storage НЕ трогается: выключенный член при
///   обратном включении «встаёт на место» (решение юзера §312 №3). §443
///   (SPEC 129 Н10) — группа, опустевшая от членов, выпавших второй линией,
///   выпадает сама и идёт в [detourDroppedOut].
/// - `tailscale` второй линией не выпадает никогда: `detour` у типа нет
///   ([normalizeDnsDetour] снимает ключ), висячий `endpoint` снимает
///   [_sanitizeTailscaleDnsServers] прежним механизмом (NODE_SECTIONS §6).
/// - §699: ключ `hosts` групп чистится после членов ([_filterDnsGroupHosts]),
///   на ядре без SPEC 143 снимается целиком ([coreVersion]).
List<Map<String, dynamic>> resolveDnsServersBodies({
  required List<DnsServerRef> resolved,
  required Map<String, Map<String, dynamic>> templateByTag,
  required Map<String, Map<String, dynamic>> presetServersByTag,
  Set<String>? knownOutboundTags,
  Set<String> ruleReferencedTags = const {},
  List<String>? warningsOut,
  // §435 — эмитированные endpoint'ы `tailscale`: цели поля `endpoint`
  // DNS-сервера того же типа. `null` = проверку не делать (вызовы UI).
  Set<String>? tailscaleEndpointTags,
  // §441 (Н10) — теги серверов, выпавших из-за висячего `detour`.
  Set<String>? detourDroppedOut,
  // §784 — те же серверы с их висячим `detour` (сервер, цель) — для Home.
  List<DroppedDnsDetour>? droppedDetoursOut,
  // §695 итерация 4 — группы, не попавшие в конфиг без единого члена.
  Set<String>? emptyGroupsOut,
  // §555/§570 (§66) — переменные шаблона, видимые телам шаблонных серверов.
  Map<String, String> globalVars = const {},
  // §699 — версия ядра (`BuildSettings.coreVersion`) для гейта ключа `hosts`
  // групп; пусто — fail-open, ключ эмитится.
  String coreVersion = '',
}) {
  final out = <Map<String, dynamic>>[];
  final seen = <String>{};
  final detourDropped = <String>{};
  // §441 (Н10) — висячий detour после подстановки: сервер не эмитится.
  bool dropForDetour(Map<String, dynamic> body, String tag) {
    final dangling = normalizeDnsDetour(body, knownOutbounds: knownOutboundTags);
    if (dangling == null) return false;
    warningsOut?.add(
        'DNS server "$tag" dropped: its detour "$dangling" is not in the config.');
    detourDropped.add(tag);
    detourDroppedOut?.add(tag);
    droppedDetoursOut
        ?.add(DroppedDnsDetour(server: tag, detour: dangling));
    return true;
  }

  for (final entry in resolved) {
    final tag = entry.tag;
    if (tag.isEmpty) continue;
    if (!dnsServerRefEmitted(
      enabled: entry.enabled,
      presetReferenced: presetServersByTag.containsKey(tag),
      ruleReferenced: ruleReferencedTags.contains(tag),
      required: entry is DnsServerTemplate &&
          templateByTag[tag]?['required'] == true,
    )) {
      continue;
    }
    if (seen.contains(tag)) continue;
    final unknownVars = <String>[];
    final Map<String, dynamic>? body = switch (entry) {
      DnsServerInline(:final body) => Map<String, dynamic>.from(body),
      DnsServerTemplate(:final varValues) => switch (templateByTag[tag]) {
          final t? => resolveTemplateDnsServerBody(t,
              varValues: varValues,
              globalVars: globalVars,
              unknownVarsOut: unknownVars),
          null => null,
        },
      DnsServerPreset() => switch (presetServersByTag[tag]) {
          final p? => Map<String, dynamic>.from(p),
          null => null,
        },
    };
    if (body == null) continue;
    for (final name in unknownVars.toSet()) {
      warningsOut?.add('DNS server "$tag": "@$name" is declared neither by '
          'the server nor by the template, the key with it is left out.');
    }
    body
      ..remove('enabled')
      ..remove('description')
      ..remove('_preset_label')
      ..remove('_preset_id')
      ..remove('_origin')
      ..remove('_overrides');
    body['tag'] = tag; // ensure tag set (даже если body lost его при edit'е)
    // §555 (контракт 1.1.70) — шаблонный сервер адресного типа, у которого
    // пустая переменная сняла `server`: ядро его не примет, выпадает с кодом
    // (owner — тег сервера). Правила на него отсеет фильтр эмитированных
    // тегов (dns_rules). Пресетные серверы гейтит expandPreset.
    if (entry is DnsServerTemplate && dnsServerMissingAddress(body)) {
      reportFragmentDropped(tag, 'dns.servers', 'server');
      continue;
    }
    seen.add(tag);
    if (dropForDetour(body, tag)) continue;
    out.add(body);
  }
  if (tailscaleEndpointTags != null) {
    _sanitizeTailscaleDnsServers(out, tailscaleEndpointTags, warningsOut);
  }
  _filterDnsGroupMembers(
    out,
    allRefTags: {
      for (final e in resolved)
        if (e.tag.isNotEmpty) e.tag,
    },
    detourDropped: detourDropped,
    detourDroppedOut: detourDroppedOut,
    emptyGroupsOut: emptyGroupsOut,
    warningsOut: warningsOut,
  );
  _filterDnsGroupHosts(
    out,
    allRefTags: {
      for (final e in resolved)
        if (e.tag.isNotEmpty) e.tag,
    },
    detourDropped: detourDropped,
    coreVersion: coreVersion,
    warningsOut: warningsOut,
  );
  return out;
}

/// §117/§671 — эмитится ли ref-запись DNS-сервера: включённая, либо
/// реферимая активным пресетом или правилом с DNS-опцией (force-include,
/// locked №7). Один критерий для сборки и превью редактора.
///
/// §699 — [required]: `required: true` у обёртки шаблонного сервера
/// (контракт, корпус `dns/required_ignores_state`, BACKUP.md §9 п. 5) —
/// эмитится и при `enabled: false` в состоянии.
bool dnsServerRefEmitted({
  required bool enabled,
  bool presetReferenced = false,
  bool ruleReferenced = false,
  bool required = false,
}) =>
    enabled || presetReferenced || ruleReferenced || required;

/// §312/§671 — причина, по которой член [member] группы [selfTag] не
/// эмитится, или `null` (член остаётся). [kept] — уже принятые члены (повтор),
/// [knownTags] — все ref-теги, [emittedTags] — реально эмитированные,
/// [detourDropped] — выпавшие второй линией. Порядок проверок значим.
/// Общая для сборки ([_filterDnsGroupMembers]) и превью JSON-вкладки
/// ([previewDnsGroupMembers]).
String? dnsGroupMemberDropReason(
  String member, {
  required String selfTag,
  required List<String> kept,
  required Set<String> knownTags,
  required Set<String> emittedTags,
  Set<String> detourDropped = const {},
}) {
  if (member == selfTag) return 'itself';
  if (kept.contains(member)) return 'duplicate';
  // Тега нет ни в одном ref'е — опечатка/удалён: надо чинить группу.
  if (member.isEmpty || !knownTags.contains(member)) return 'unknown';
  if (detourDropped.contains(member)) return 'dangling detour';
  // Ref есть, но не эмитится — выключен: включение вернёт члена.
  if (!emittedTags.contains(member)) return 'disabled';
  return null;
}

/// §671 — состав группы в превью редактора: [members] через тот же критерий,
/// что у сборки. [emittedByTag] — известные редактору серверы: тег →
/// эмитится ли ([dnsServerRefEmitted]). Член, которого редактор не знает
/// (нет в [emittedByTag]), превью не судит и оставляет — полный ref-список
/// и вторая линия (`detour`) видны только сборке.
({List<String> kept, List<String> disabled}) previewDnsGroupMembers(
  List<String> members, {
  required String selfTag,
  required Map<String, bool> emittedByTag,
}) {
  final known = {...emittedByTag.keys, ...members};
  final emitted = {
    for (final m in members)
      if (emittedByTag[m] ?? true) m,
  };
  final kept = <String>[];
  final disabled = <String>[];
  for (final m in members) {
    final reason = dnsGroupMemberDropReason(m,
        selfTag: selfTag, kept: kept, knownTags: known, emittedTags: emitted);
    if (reason == null) {
      kept.add(m);
    } else if (reason == 'disabled' && !disabled.contains(m)) {
      disabled.add(m);
    }
  }
  return (kept: kept, disabled: disabled);
}

/// §435 — санитайзер ребра `endpoint` у DNS-серверов `tailscale`
/// (NODE_SECTIONS.md §3 п. 5, §6): висячий `endpoint` → сервер выбрасывается
/// целиком (ядро отвергло бы конфиг); второй сервер на тот же узел →
/// выбрасывается (ограничение ядра: не больше одного на узел). Правила на
/// выброшенный сервер чинит вызывающий (`applyCustomDns`). Работает и для
/// корневых серверов из формы DNS-сервера, и для узловых.
void _sanitizeTailscaleDnsServers(
  List<Map<String, dynamic>> out,
  Set<String> endpointTags,
  List<String>? warningsOut,
) {
  final usedEndpoints = <String>{};
  out.removeWhere((body) {
    if (body['type'] != 'tailscale') return false;
    final tag = body['tag']?.toString() ?? '';
    final ep = body['endpoint'];
    if (ep is! String || ep.isEmpty || !endpointTags.contains(ep)) {
      warningsOut?.add(
          'DNS server "$tag" dropped: its Tailscale endpoint "${ep ?? ''}" is not in the config.');
      return true;
    }
    if (!usedEndpoints.add(ep)) {
      warningsOut?.add(
          'DNS server "$tag" dropped: Tailscale endpoint "$ep" already has a DNS server (the core allows one per node).');
      return true;
    }
    return false;
  });
}

/// §312 — пост-проход фильтра членов DNS-групп (`type: group`, kernel
/// SPEC 033). Именно ПОСЛЕ сборки всего списка: доступность члена зависит от
/// полного набора эмитящихся тегов, включая серверы, стоящие в списке ниже
/// группы.
///
/// Правило (решение юзера §312 №3): недоступный член выкидывается ИЗ ЭМИССИИ
/// с warning'ом («ворчание в лог» — [warningsOut] → emitWarnings-снекбар §105
/// + AppLog); storage не мутируется. Причины различаются в тексте:
/// - `disabled` — тег известен ref-списку, но не эмитится (enabled: false);
/// - `unknown`  — тега нет вовсе (опечатка через JSON-вкладку / удалён);
/// - `dangling detour` — сервер выпал из-за висячего `detour` (§441 Н10);
/// - `itself`   — самовключение (ядро роняет конфиг — снимаем до старта);
/// - `duplicate` — повтор (группа = множество, порядок не значим).
///
/// §695 итерация 4 — группа, пустая после фильтра, в конфиг не попадает
/// (warning, тег в `emptyGroupsOut`); до неё эмитилась пустой и `EmptyDnsGroup`
/// блокировал сборку.
///
/// §443 (SPEC 129 Н10) — исключение: группа, опустевшая оттого, что её члены
/// выпали второй линией (`dangling detour`, в том числе вложенные группы,
/// опустевшие так же), выпадает сама и лечится как сервер — тег уходит в
/// [detourDropped] (и [detourDroppedOut]), ссылки на неё закрывает
/// [healDetourDroppedDnsRefs].
void _filterDnsGroupMembers(
  List<Map<String, dynamic>> out, {
  required Set<String> allRefTags,
  Set<String> detourDropped = const {},
  Set<String>? detourDroppedOut,
  Set<String>? emptyGroupsOut,
  List<String>? warningsOut,
}) {
  final emittedTags = <String>{
    for (final b in out)
      if (b['tag'] is String) b['tag'] as String,
  };
  // Неподвижная точка: группа, чьи члены все недоступны и хотя бы один выпал
  // второй линией, выпадает; её выпадение может опустошить объемлющую группу.
  final dropped = {...detourDropped};
  for (var changed = true; changed;) {
    changed = false;
    for (final body in out) {
      final tag = body['tag'];
      if (body['type'] != 'group' || tag is! String) continue;
      if (dropped.contains(tag)) continue;
      final members = [
        for (final raw in (body['servers'] as List<dynamic>? ?? const []))
          raw?.toString() ?? '',
      ];
      final alive = members.any((m) =>
          m != tag &&
          allRefTags.contains(m) &&
          !dropped.contains(m) &&
          emittedTags.contains(m));
      if (!alive && members.any(dropped.contains)) {
        dropped.add(tag);
        changed = true;
      }
    }
  }
  out.removeWhere((body) {
    final tag = body['tag'];
    if (body['type'] != 'group' ||
        tag is! String ||
        !dropped.contains(tag) ||
        detourDropped.contains(tag)) {
      return false;
    }
    warningsOut?.add("DNS group '$tag' dropped: its members were dropped "
        '(dangling detour)');
    detourDroppedOut?.add(tag);
    return true;
  });
  for (final body in out) {
    if (body['type'] != 'group') continue;
    final selfTag = body['tag'] as String;
    final kept = <String>[];
    for (final raw in (body['servers'] as List<dynamic>? ?? const [])) {
      final m = raw?.toString() ?? '';
      final dropReason = dnsGroupMemberDropReason(
        m,
        selfTag: selfTag,
        kept: kept,
        knownTags: allRefTags,
        emittedTags: emittedTags,
        detourDropped: dropped,
      );
      if (dropReason != null) {
        warningsOut?.add(
          "DNS group '$selfTag': member '$m' dropped ($dropReason)",
        );
      } else {
        kept.add(m);
      }
    }
    body['servers'] = kept;
  }
  // §695 итерация 4 (лаунчер SPEC 212, корпус
  // `group_empty_after_prune_dropped`) — группа без единого оставшегося
  // члена (все выключены, неизвестны, выпали) в конфиг не попадает: без
  // состава она ничего не резолвит, а ядро пустую отвергает. Неподвижная
  // точка: выпавшая группа уходит из состава объемлющей и может опустошить
  // её. Тег — в [emptyGroupsOut]; ссылки на него чинят §604 (DNS-правило
  // выпадает), §680 (`domain_resolver` снимается) и §419 (`dns.final`,
  // `default_domain_resolver` — замена только в конфиге, без записи).
  for (var changed = true; changed;) {
    changed = false;
    final emptied = <String>{
      for (final body in out)
        if (body['type'] == 'group' &&
            (body['servers'] as List<dynamic>? ?? const []).isEmpty)
          body['tag'] as String,
    };
    if (emptied.isEmpty) break;
    out.removeWhere((body) {
      final tag = body['tag'];
      if (!emptied.contains(tag)) return false;
      warningsOut
          ?.add("DNS group '$tag' has no members left — not emitted");
      emptyGroupsOut?.add(tag as String);
      return true;
    });
    for (final body in out) {
      if (body['type'] != 'group') continue;
      final members = body['servers'] as List<dynamic>;
      final kept = [
        for (final m in members)
          if (!emptied.contains(m?.toString())) m,
      ];
      if (kept.length == members.length) continue;
      for (final m in members) {
        if (emptied.contains(m?.toString())) {
          warningsOut?.add("DNS group '${body['tag']}': member '$m' dropped "
              '(no members left)');
        }
      }
      body['servers'] = kept;
      changed = true;
    }
  }
}

/// §699 — пост-проход ключа `hosts` DNS-групп (ядро SPEC 143), после
/// фильтра членов ([_filterDnsGroupMembers]): правила ядра проверяются по
/// уже очищенным `servers`. Тег остаётся, если он эмитирован, имеет тип
/// `hosts`, не повторяется, не равен тегу группы и не стоит в её `servers`.
/// Выпавший — warning на каждый (как у членов, [dnsGroupMemberDropReason] +
/// `not hosts` / `also a member`); storage не мутируется. Пустой список —
/// ключ снимается (у ядра `[]` = ключа нет). Строка (Listable ядра)
/// пишется списком.
///
/// Гейт ядра — после чистки: ядро старше
/// [kDnsGroupHostsMinCoreVersion] (`coreSupportsDnsGroupHosts`) отвергло бы
/// конфиг целиком на `unknown field`, ключ снимается с warning'ом.
void _filterDnsGroupHosts(
  List<Map<String, dynamic>> out, {
  required Set<String> allRefTags,
  Set<String> detourDropped = const {},
  String coreVersion = '',
  List<String>? warningsOut,
}) {
  final typeByTag = <String, String>{
    for (final b in out)
      if (b['tag'] case final String tag) tag: b['type']?.toString() ?? '',
  };
  final emittedTags = typeByTag.keys.toSet();
  final supported = coreSupportsDnsGroupHosts(coreVersion);
  for (final body in out) {
    if (body['type'] != 'group' || !body.containsKey('hosts')) continue;
    final selfTag = body['tag'] as String;
    final members = {
      for (final m in (body['servers'] as List<dynamic>? ?? const []))
        m?.toString() ?? '',
    };
    final raw = body['hosts'];
    final kept = <String>[];
    for (final h in raw is List ? raw : [if (raw != null && raw != '') raw]) {
      final tag = h is String ? h : (h?.toString() ?? '');
      final reason = dnsGroupMemberDropReason(
            tag,
            selfTag: selfTag,
            kept: kept,
            knownTags: allRefTags,
            emittedTags: emittedTags,
            detourDropped: detourDropped,
          ) ??
          (typeByTag[tag] != 'hosts'
              ? 'not hosts'
              : members.contains(tag)
                  ? 'also a member'
                  : null);
      if (reason != null) {
        warningsOut?.add("DNS group '$selfTag': hosts '$tag' dropped ($reason)");
      } else {
        kept.add(tag);
      }
    }
    if (kept.isEmpty) {
      body.remove('hosts');
    } else if (!supported) {
      body.remove('hosts');
      warningsOut?.add('DNS group "$selfTag": hosts need core '
          '$kDnsGroupHostsMinCoreVersion or newer');
    } else {
      body['hosts'] = kept;
    }
  }
}
