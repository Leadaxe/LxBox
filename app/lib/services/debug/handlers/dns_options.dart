import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';

import '../../../models/custom_rule.dart';
import '../../../models/dns_ref.dart';
import '../../../models/parser_config.dart';
import '../../../models/record_codec.dart';
import '../../builder/post_steps.dart' show presetDnsEnableVar;
import '../../dns/dns_server_links.dart';
import '../../dns/preset_full_names.dart';
import '../../json_clone.dart' show deepCloneJson;
import '../../listed_values.dart';
import '../../settings_storage.dart';
import '../../template_loader.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import '_shared.dart';

/// `/settings/dns_options/*` — DNS-серверы и правила DNS.
///
/// Routes:
/// - `GET  /servers`, `GET /servers/{tag}`  → `{tag, kind, enabled, record,
///                                    used_by}`
/// - `POST /servers`                 → одна запись в конец списка
/// - `PATCH /servers/{tag}`          → только присланные поля
/// - `DELETE /servers/{tag}`         → удалить
/// - `POST /servers/move`            → `{"tag","after":tag|null}`
/// - `PUT  /servers`                 → весь список; чего в нём нет, удаляется
/// - то же у `/rules`; адрес правила — `key` из `GET /rules`, имя или `ref`
///
/// Одиночные вызовы правят запись в списке хранилища, остальные записи и их
/// порядок не меняются. Сервер, на который ссылаются, не удаляется и не
/// выключается без `?target=` — тега, на который перейдут ссылки (409 с
/// перечнем).
Future<DebugResponse> dnsOptionsHandler(
    DebugRequest req, DebugContext ctx) async {
  final parts =
      req.path.substring('/settings/dns_options/'.length).split('/');
  final item = parts.length == 2 ? pathItem(parts[1]) : '';
  final servers = parts.first == 'servers';
  if (!servers && parts.first != 'rules' ||
      parts.length > 2 ||
      parts.length == 2 && item.isEmpty) {
    throw NotFound('settings path: ${req.path}');
  }
  if (parts.length == 1) {
    return switch (req.method) {
      'GET' => servers ? _listServers(ctx) : _listRules(ctx),
      'POST' => servers ? _addServer(req, ctx) : _addRule(req, ctx),
      'PUT' => servers ? _putDnsServers(req, ctx) : _putDnsRules(req, ctx),
      _ => throw _notAllowed(req),
    };
  }
  return switch (req.method) {
    'GET' => servers ? _getServer(item, ctx) : _getRule(item, ctx),
    'PATCH' =>
      servers ? _patchServer(item, req, ctx) : _patchRule(item, req, ctx),
    'DELETE' =>
      servers ? _deleteServer(item, req, ctx) : _deleteRule(item, req, ctx),
    'POST' when item == 'move' =>
      servers ? _moveServer(req, ctx) : _moveRule(req, ctx),
    _ => throw _notAllowed(req),
  };
}

BadRequest _notAllowed(DebugRequest req) =>
    BadRequest('method ${req.method} not allowed on ${req.path}');

// ─── Записи: проверки, общие для списка и для одной ──────────────────────────

/// Образец записи DNS-сервера для текста 400.
const String _dnsServerRecordSample =
    '{"kind":"user","tag":"my-dns","enabled":true,"body":{"type":"udp","server":"1.1.1.1"}}';

/// Образец записи DNS-правила для текста 400.
const String _dnsRuleRecordSample =
    '{"kind":"user","name":"corp","enabled":true,"body":{"domain_suffix":[".corp"],"server":"my-dns"}}';

/// Поля записей DNS по виду. Кодек читает хранение терпимо и незнакомый ключ
/// пропускает, поэтому вход API сверяется здесь.
const _dnsServerFields = {
  'user': {'kind', 'tag', 'enabled', 'body', 'description'},
  'preset': {'kind', 'ref', 'tag', 'enabled', 'description'},
  'template': {'kind', 'tag', 'enabled', 'vars', 'description'},
};
const _dnsRuleFields = {
  'user': {'kind', 'name', 'enabled', 'body'},
  'srs': {'kind', 'name', 'id', 'srsUrl', 'server', 'rule', 'body', 'enabled'},
  'preset': {'kind', 'ref', 'enabled'},
  'template': {'kind', 'name', 'enabled'},
};

/// Записи `dns.<key>[]` хранения берут из `/state/storage` и отправляют
/// обратно, поэтому такая запись не сверяется — в ней мог остаться ключ прежней
/// версии.
bool _isStored(List<Object?> stored, Object? record) =>
    stored.any((s) => const DeepCollectionEquality().equals(s, record));

/// §439 §3.4 — ключ формы 2.23.2 в записи 1.0 → 400. Кодек записей незнакомые
/// ключи пропускает, и template-сервер с `varValues` лёг бы без значений
/// переменных при ответе 200, а preset-правило с `presetId` получило бы 400 без
/// названия поля.
void _rejectLegacyDnsKeys(
  Map<dynamic, dynamic> record,
  List<String> legacyKeys,
  String sample,
  String kinds,
) {
  for (final key in legacyKeys) {
    if (record.containsKey(key)) {
      throw BadRequest('"$key" is the 2.23.2 storage form; expected a record '
          'like $sample ($kinds)');
    }
  }
}

/// Прочитать и проверить запись сервера [s]; [at] — её место в теле запроса.
Future<DnsServerRef> _checkedServer(Map<dynamic, dynamic> s,
    {required String at, required List<Object?> stored}) async {
  // `vars` записи 1.0 — `varValues` формы 2.23.2.
  _rejectLegacyDnsKeys(s, const ['varValues'], _dnsServerRecordSample,
      'kind user|preset|template');
  final read = dnsServerFromRecord(s.cast<String, dynamic>());
  final server = read.value;
  if (server == null) {
    throw BadRequest('${read.dropped}; expected a record like '
        '$_dnsServerRecordSample (kind user|preset|template)');
  }
  if (_isStored(stored, s)) return server;
  checkFields(s, _dnsServerFields[s['kind']]!, at: at);
  await _checkServerContent(s, server, at: at, stored: stored);
  return server;
}

Future<void> _checkServerContent(Map<dynamic, dynamic> s, DnsServerRef server,
    {required String at, required List<Object?> stored}) async {
  final b = s['body'];
  if (b is Map && b.containsKey('tag') && b['tag'] != s['tag']) {
    throw BadRequest('field "$at.body.tag" is not read; '
        'the server tag is "$at.tag"');
  }
  if (server is DnsServerTemplate) {
    await _checkDnsServerVars(server, stored, at: at);
  }
}

/// Переменные template-сервера с закрытым списком: чужое значение — 400. Уже
/// сохранённое у сервера с этим тегом не сверяется.
Future<void> _checkDnsServerVars(
  DnsServerTemplate server,
  List<Object?> stored, {
  required String at,
}) async {
  final template = await TemplateLoader.load();
  final had = stored
      .whereType<Map>()
      .where((s) => s['kind'] == 'template' && s['tag'] == server.tag)
      .firstOrNull?['vars'];
  for (final MapEntry(:key, :value) in server.varValues.entries) {
    final decl = dnsServerVarDecl(template, server.tag, key);
    if (recordValueFits(decl, value)) continue;
    if (had is Map && had[key] == value) continue;
    throw BadRequest('$at.vars.$key must be one of: '
        '${listedValuesText(decl!.optionValues)}');
  }
}

/// Прочитать и проверить запись правила [r]; [at] — её место в теле запроса.
DnsRuleRef _checkedRule(Map<dynamic, dynamic> r,
    {required String at, required List<Object?> stored}) {
  // `ref` записи 1.0 — `presetId` формы 2.23.2.
  _rejectLegacyDnsKeys(r, const ['presetId'], _dnsRuleRecordSample,
      'kind user|preset|srs|template');
  final read = dnsRuleFromRecord(r.cast<String, dynamic>());
  final rule = read.value;
  if (rule == null) {
    throw BadRequest('${read.dropped}; expected a record like '
        '$_dnsRuleRecordSample (kind user|preset|srs|template)');
  }
  if (_isStored(stored, r)) return rule;
  checkFields(r, _dnsRuleFields[r['kind']]!, at: at);
  // §593 — `enabled` записи пресета не читается.
  if (r['kind'] == 'preset' && r['enabled'] == false) {
    throw BadRequest('field "$at.enabled" is not read for a preset '
        'record: its DNS is turned off by the preset variable "dns_enable"');
  }
  return rule;
}

// ─── Весь список ─────────────────────────────────────────────────────────────

/// §439 §3.4 — `{"servers": [<запись dns.servers[] 1.0>]}`: `kind`
/// `user|preset|template`, тег сервера — поле записи, у `preset` — `ref`
/// `<preset_id>:<tag>`. Нечитаемая запись (в том числе форма 2.23.2
/// `kind: inline` и снимок без `kind`) — 400 с образцом формы записи.
Future<DebugResponse> _putDnsServers(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'servers'});
  if (!body.containsKey('servers')) {
    throw const BadRequest('field "servers" required (list of dns-server objects)');
  }
  final raw = body['servers'];
  if (raw is! List) {
    throw const BadRequest('field "servers" must be array');
  }
  final stored = await SettingsStorage.dnsRecords('servers');
  final servers = <DnsServerRef>[];
  for (final (i, s) in raw.indexed) {
    if (s is! Map) {
      throw const BadRequest('each servers[i] must be an object');
    }
    servers.add(await _checkedServer(s, at: 'servers[$i]', stored: stored));
  }
  await SettingsStorage.saveDnsServers(servers);
  final kept = {for (final s in servers) s.tag};
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'settings-dns-servers',
    'count': servers.length,
    'removed': [
      for (final s in stored)
        if (DnsServerLinks.tagOf(s) case final t
            when t.isNotEmpty && !kept.contains(t))
          t,
    ],
    ...extras,
  });
}

Future<DebugResponse> _putDnsRules(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'rules'});
  // §439 §3.4 — `{"rules": [<запись dns.rules[] 1.0>, …]}`: `kind`
  // `user|preset|srs|template`, читает кодек записей хранения. Форма 2.23.2
  // (`kind: inline`, `presetId`) и строка `rules_json` — 400.
  final arr = body['rules'];
  if (arr is! List) {
    throw const BadRequest('field "rules" required (array of dns rule records)');
  }
  final stored = await SettingsStorage.dnsRecords('rules');
  final links = await DnsServerLinks.load(ctx.registry.sub);
  final rules = <DnsRuleRef>[];
  for (final (i, r) in arr.indexed) {
    if (r is! Map) {
      throw const BadRequest('each rules[i] must be an object');
    }
    _checkedRule(r, at: 'rules[$i]', stored: stored);
    // Сохранённое раньше правило с пропавшим сервером возвращается как было.
    _useFullNames(links, r, at: 'rules[$i]', strict: !_isStored(stored, r));
    rules.add(dnsRuleFromRecord(r.cast<String, dynamic>()).value!);
  }
  await SettingsStorage.saveDnsRulesList(rules);
  final kept = [for (final r in arr) _ruleTitle(r)];
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'settings-dns-rules',
    'count': rules.length,
    'removed': [
      for (final r in stored)
        // Имена повторяются: сколько ушло, столько и названо.
        if (dnsRuleFromRecord(_map(r)).value != null &&
            !kept.remove(_ruleTitle(r)))
          _ruleTitle(r),
    ],
    ...extras,
  });
}

// ─── Один сервер ─────────────────────────────────────────────────────────────

Future<DebugResponse> _listServers(DebugContext ctx) async {
  final links = await DnsServerLinks.load(ctx.registry.sub);
  return JsonResponse({
    'servers': [
      for (final s in links.servers)
        if (DnsServerLinks.tagOf(s).isNotEmpty) _serverJson(links, s),
    ],
  });
}

Future<DebugResponse> _getServer(String tag, DebugContext ctx) async {
  final links = await DnsServerLinks.load(ctx.registry.sub);
  return JsonResponse(_serverJson(links, links.servers[_serverAt(links, tag)]));
}

Map<String, Object?> _serverJson(DnsServerLinks links, Object? record) {
  final tag = DnsServerLinks.tagOf(record);
  return {
    'tag': tag,
    'index': links.indexOf(tag),
    'kind': (record as Map)['kind'],
    'enabled': DnsServerLinks.isOn(record),
    'record': record,
    'used_by': [for (final l in links.visit(tag)) l.toJson()],
    // Для кнопки «Выключить»: членство в живой группе выключению не мешает.
    'turn_off_needs_target': DnsServerLinks.isOn(record) &&
        links.visit(tag, disabling: true).isNotEmpty,
  };
}

int _serverAt(DnsServerLinks links, String tag) {
  final i = links.indexOf(tag);
  if (i < 0) throw NotFound('dns server: $tag; tags: ${_tags(links)}');
  return i;
}

String _tags(DnsServerLinks links) => [
      for (final s in links.servers)
        if (DnsServerLinks.tagOf(s) case final t when t.isNotEmpty) t,
    ].join(', ');

Future<DebugResponse> _addServer(DebugRequest req, DebugContext ctx) async {
  final record = strictBody(
      req, {for (final f in _dnsServerFields.values) ...f, 'after'});
  final placed = record.containsKey('after');
  final after = placed ? _after(record) : null;
  record.remove('after');
  final links = await DnsServerLinks.load(ctx.registry.sub);
  final server =
      await _checkedServer(record, at: 'server', stored: const []);
  final catalog = links.template.dnsOptionsModel.wrappersByTag;
  switch (server) {
    case DnsServerPreset():
      throw const BadRequest('a preset server comes with its preset: turn on '
          'the preset with PATCH /rules/{id} {"enabled": true}');
    case DnsServerTemplate(:final tag) when !catalog.containsKey(tag):
      throw BadRequest('no server "$tag" in the catalog; allowed: '
          '${catalog.keys.join(', ')}');
    default:
  }
  if (links.indexOf(server.tag) >= 0) {
    throw Conflict('DNS server "${server.tag}" is already in the list; '
        'change it with PATCH /settings/dns_options/servers/{tag}');
  }
  final at = !placed
      ? links.servers.length
      : after == null
          ? 0
          : _serverAt(links, after) + 1;
  links.servers.insert(at, _withEnabled(record));
  _checkGroupAlive(links, at);
  await links.save(servers: true);
  return _serverReply(req, ctx, 'dns-server-add', server.tag, status: 201);
}

Future<DebugResponse> _serverReply(
    DebugRequest req, DebugContext ctx, String action, String tag,
    {int status = 200,
    List<DnsServerLink>? moved,
    String? target}) async {
  final extras = await maybeRebuild(req, ctx);
  final links = await DnsServerLinks.load(ctx.registry.sub);
  return JsonResponse({
    'ok': true,
    'action': action,
    ..._serverJson(links, links.servers[_serverAt(links, tag)]),
    ..._movedJson(moved, target),
    ...extras,
  }, status: status);
}

Map<String, dynamic> _withEnabled(Map<String, dynamic> record) =>
    {...record, if (!record.containsKey('enabled')) 'enabled': true};

Map<String, Object?> _movedJson(List<DnsServerLink>? moved, String? target) => {
      if (moved != null && target != null)
        'moved': {
          'target': target,
          'refs': [for (final l in moved) l.toJson()],
        },
    };

Future<DebugResponse> _patchServer(
    String tag, DebugRequest req, DebugContext ctx) async {
  final links = await DnsServerLinks.load(ctx.registry.sub);
  final i = _serverAt(links, tag);
  final was = links.servers[i] as Map;
  final kind = was['kind'] as String;
  final body = strictBody(req, {
    ..._dnsServerFields[kind]!.where((f) =>
        f != 'kind' && f != 'ref' && (f != 'tag' || kind == 'user')),
  }, shown: [
    {'kind': kind, 'tag': tag},
  ]);
  if (body.isEmpty) throw const BadRequest('nothing to change');
  final enabled = fieldBool(body, 'enabled');
  if (enabled == false && links.isPreset(tag)) {
    throw BadRequest(_presetServerRefusal(links, tag));
  }

  final next = _patched(was, body, const {'body', 'vars'});
  final read = dnsServerFromRecord(next.cast<String, dynamic>());
  final server = read.value;
  if (server == null) throw BadRequest('${read.dropped}');
  if (body['vars'] case final Map vars) {
    _checkVarNames(links, tag, vars, was['vars']);
  }
  await _checkServerContent(next, server, at: 'server', stored: links.servers);

  List<DnsServerLink>? moved;
  final target = req.q('target');
  final turnsOff = enabled == false && DnsServerLinks.isOn(was);
  if (target != null && enabled != false) {
    throw const BadRequest(
        'target is read only together with "enabled": false');
  }
  if (server.tag != tag) {
    if (links.indexOf(server.tag) >= 0) {
      throw Conflict('DNS server "${server.tag}" is already in the list');
    }
    final fixed = links.visit(tag).where((l) => l.fixed);
    if (fixed.isNotEmpty) {
      throw Conflict(
          'DNS server "$tag" cannot be renamed: it is built into '
          '${_linkNames(fixed)}',
          conflicts: [for (final l in fixed) l.toJson()]);
    }
    links.visit(tag, to: server.tag);
  }
  links.servers[i] = next;
  if (turnsOff) {
    moved = _release(links, server.tag, target, disabling: true);
  }
  _checkGroupAlive(links, i);
  await _save(links);
  return _serverReply(req, ctx, 'dns-server-update', server.tag,
      moved: moved, target: target);
}

/// [was] с полями [body]: `null` убирает ключ, объекты [nested] сливаются по
/// ключам, остальное заменяется.
Map<String, dynamic> _patched(
    Map<dynamic, dynamic> was, Map<String, dynamic> body, Set<String> nested) {
  final next = was.cast<String, dynamic>().map(MapEntry.new);
  for (final MapEntry(:key, :value) in body.entries) {
    if (value == null) {
      next.remove(key);
    } else if (nested.contains(key)) {
      if (value is! Map) throw BadRequest('field "$key" must be object');
      final had = next[key];
      next[key] = _patched(had is Map ? had : const {},
          value.cast<String, dynamic>(), const {});
    } else {
      next[key] = value;
    }
  }
  return next;
}

/// Имя, которого у сервера каталога нет, хранилище отбросило бы молча.
void _checkVarNames(DnsServerLinks links, String tag, Map<dynamic, dynamic> vars,
    Object? stored) {
  final names = [
    for (final s in links.template.dnsOptionsModel.servers)
      if (s.tag == tag)
        for (final v in s.vars) v.name,
  ];
  for (final k in vars.keys) {
    if (names.contains(k) || stored is Map && stored.containsKey(k)) continue;
    throw BadRequest('vars.$k: DNS server "$tag" has no such variable; '
        'allowed: ${names.join(', ')}');
  }
}

/// Включённая группа без единого включённого члена в конфиг не попадает, а с
/// членом `fakeip` или `hosts` конфиг не собирается.
void _checkGroupAlive(DnsServerLinks links, int i) {
  final record = links.servers[i];
  final body = links.bodyOf(record);
  if (!DnsServerLinks.isOn(record) || body?['type'] != 'group') return;
  for (final m in links.liveMembers(body!)) {
    final at = links.indexOf(m);
    final type = at < 0 ? null : links.bodyOf(links.servers[at])?['type'];
    if (type == 'fakeip' || type == 'hosts') {
      throw BadRequest('DNS server "$m" ($type) cannot be a member of a group');
    }
  }
  if (links.liveMembers(body).isNotEmpty) return;
  throw Conflict('DNS group "${DnsServerLinks.tagOf(record)}" would have no '
      'enabled servers; add or turn on one of its servers first');
}

Future<DebugResponse> _deleteServer(
    String tag, DebugRequest req, DebugContext ctx) async {
  final links = await DnsServerLinks.load(ctx.registry.sub);
  final i = _serverAt(links, tag);
  if (links.isPreset(tag)) {
    if ((links.servers[i] as Map)['kind'] == 'preset') {
      throw BadRequest(_presetServerRefusal(links, tag));
    }
    // Своя правка сервера пресета: без неё он снова такой, как в пресете.
    links.servers[i] =
        dnsServerToRecord(DnsServerPreset(enabled: true, tag: tag));
    await links.save(servers: true);
    return _serverReply(req, ctx, 'dns-server-reset', tag);
  }
  final target = req.q('target');
  final moved = _release(links, tag, target, disabling: false);
  links.servers.removeWhere((s) => DnsServerLinks.tagOf(s) == tag);
  await _save(links);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'dns-server-delete',
    'tag': tag,
    ..._movedJson(moved, target),
    ...extras,
  });
}

Future<void> _save(DnsServerLinks links) async {
  final err = await links.save(servers: true, rules: true);
  if (err != null) {
    throw Conflict('nothing changed: a node that names this DNS server could '
        'not be updated: ${err.renderEn()}');
  }
}

String _linkNames(Iterable<DnsServerLink> links) => [
      for (final l in links) l.name.isEmpty ? l.kind : '${l.kind} "${l.name}"',
    ].join(', ');

/// Перевести ссылки сервера [tag] на [target]; нет замены, а ссылки есть — 409
/// с перечнем.
List<DnsServerLink> _release(DnsServerLinks links, String tag, String? target,
    {required bool disabling}) {
  final refs = links.visit(tag, disabling: disabling);
  final fixed = refs.where((l) => l.fixed).toList();
  final done = disabling ? 'turned off' : 'deleted';
  List<Map<String, Object?>> json(List<DnsServerLink> l) =>
      [for (final x in l) x.toJson()];
  if (fixed.isNotEmpty) {
    throw Conflict(
        'DNS server "$tag" is built into ${_linkNames(fixed)}, a replacement does '
        'not help; nothing $done. '
        '${disabling ? 'Turn off or delete that first' : 'Turn it off instead: '
            'PATCH /settings/dns_options/servers/${Uri.encodeComponent(tag)} '
            '{"enabled": false}'}',
        conflicts: json(refs));
  }
  final allowed = links.targetsFor(tag, refs);
  if (target == null) {
    if (refs.isEmpty) return const [];
    throw Conflict(
        'DNS server "$tag" is used by ${_linkNames(refs)}; nothing $done. '
        '${allowed.isEmpty ? 'No other enabled server can replace it' : 'Repeat with ?target=<replacement>: ${allowed.join(', ')}'}',
        conflicts: json(refs));
  }
  if (!allowed.contains(target)) {
    throw BadRequest('target "$target" is not a replacement target; '
        'allowed: ${allowed.join(', ')}');
  }
  links.visit(tag, to: target, disabling: disabling);
  return refs;
}

/// Почему сервер пресета так не выключить и какой вызов это сделает.
String _presetServerRefusal(DnsServerLinks links, String tag) {
  final preset = links.presetOf(tag)!;
  return 'DNS server "$tag" belongs to preset "$preset" and stays in the list '
      'while the preset uses it. ${_presetOffCall(links, preset)}';
}

/// Точный вызов, который выключает DNS пресета, как переключатель на экране.
/// `vars_values` правила пишется целиком, поэтому прочие значения — в вызове.
String _presetOffCall(DnsServerLinks links, String presetId) {
  final rule = links.customRules
      .whereType<CustomRulePreset>()
      .where((r) => r.presetId == presetId && r.enabled)
      .firstOrNull;
  final SelectableRule? preset = links.template.selectableRules
      .where((p) => p.presetId == presetId)
      .firstOrNull;
  if (rule == null || preset == null) return 'The preset is not in use.';
  if (preset.vars.any((v) => v.name == 'dns_enable')) {
    if (!presetDnsEnableVar(rule, preset)) return 'Its DNS is already off.';
    final body = jsonEncode({
      'vars_values': {...rule.varsValues, 'dns_enable': 'false'},
    });
    return 'To turn its DNS off: PATCH /rules/${rule.id} $body';
  }
  if (preset.locked) return 'This preset cannot be turned off.';
  return 'It has no separate DNS switch; to turn off the whole preset: '
      'PATCH /rules/${rule.id} {"enabled": false}';
}

Future<DebugResponse> _moveServer(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'tag', 'after'});
  final tag = fieldString(body, 'tag');
  if (tag == null) throw const BadRequest('field "tag" required');
  final after = _after(body);
  final links = await DnsServerLinks.load(ctx.registry.sub);
  final list = links.servers;
  final moved = list[_serverAt(links, tag)];
  final anchor = after == null ? null : list[_serverAt(links, after)];
  if (identical(moved, anchor)) {
    throw const BadRequest('"after" must differ from "tag"');
  }
  list.remove(moved);
  list.insert(anchor == null ? 0 : _indexOf(list, anchor) + 1, moved);
  await links.save(servers: true);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'dns-server-move',
    'order': [
      for (final s in list)
        if (DnsServerLinks.tagOf(s) case final t when t.isNotEmpty) t,
    ],
    ...extras,
  });
}

String? _after(Map<String, dynamic> body) {
  if (!body.containsKey('after')) {
    throw const BadRequest('field "after" required; null puts it first');
  }
  return body['after'] == null ? null : fieldString(body, 'after');
}

int _indexOf(List<Object?> list, Object? item) =>
    list.indexWhere((x) => identical(x, item));

// ─── Одно правило ────────────────────────────────────────────────────────────

Map<String, dynamic> _map(Object? r) =>
    r is Map ? r.cast<String, dynamic>() : const {};

/// Адрес правила: своего id у записи нет, имя бывает пустым и повторяется.
/// Считается из содержимого без `enabled`, поэтому не зависит ни от места в
/// списке, ни от выключателя: вызов не попадёт в другое правило, даже если
/// предыдущий сдвинул список. У одинаковых записей он общий, см. [_ruleKeys].
String _ruleKey(Object? record) {
  Object? sorted(Object? v) => switch (v) {
        final Map m => {
            for (final k in m.keys.map((k) => '$k').toList()..sort())
              k: sorted(m[k]),
          },
        final List l => [for (final x in l) sorted(x)],
        _ => v,
      };
  final content = sorted({..._map(record)}..remove('enabled'));
  final hash = sha256.convert(utf8.encode(jsonEncode(content))).toString();
  return 'r-${hash.substring(0, 10)}';
}

/// Адреса правил по порядку. Одинаковые различает номер вместе с их числом
/// (`r-…-2of3`): ушло одно из них — прежние адреса остальных перестают
/// подходить, а не переходят к соседу.
List<String> _ruleKeys(List<Object?> rules) {
  final base = [for (final r in rules) _ruleKey(r)];
  final seen = <String, int>{};
  return [
    for (final k in base)
      switch (base.where((x) => x == k).length) {
        1 => k,
        final n => '$k-${seen[k] = (seen[k] ?? 0) + 1}of$n',
      },
  ];
}

/// Как правило назвать: имя, `ref` пресета, без них — `key`.
String _ruleTitle(Object? record) {
  final r = _map(record);
  for (final k in const ['name', 'ref']) {
    if (r[k] case final String s when s.isNotEmpty) return s;
  }
  return _ruleKey(record);
}

/// [links] — чтобы у записи пресета показать настоящий выключатель его DNS:
/// в самой записи `enabled` всегда true.
Map<String, Object?> _ruleJson(List<Object?> rules, int i,
    {DnsServerLinks? links}) {
  final r = _map(rules[i]);
  return {
    'key': _ruleKeys(rules)[i],
    'index': i,
    'kind': r['kind'],
    'name': r['name'] ?? r['ref'] ?? '',
    // Правило шаблона без ключа выключено, остальные включены.
    'enabled': r['kind'] == 'preset' && links != null
        ? links.presetDns.containsKey(r['ref'])
        : dnsRuleFromRecord(r).value?.enabled ?? r['enabled'] != false,
    'record': r,
  };
}

int _ruleAt(List<Object?> rules, String address) {
  final keys = _ruleKeys(rules);
  final found = [
    for (final (i, r) in rules.indexed)
      if (keys[i] == address ||
          _ruleKey(r) == address ||
          _map(r)['name'] == address ||
          _map(r)['kind'] == 'preset' && _map(r)['ref'] == address ||
          _map(r)['kind'] == 'srs' && _map(r)['id'] == address)
        i,
  ];
  if (found.length == 1) return found.single;
  if (found.isEmpty) {
    throw NotFound('dns rule: $address; the key changes with the name or the '
        'body of the rule, read it again: GET /settings/dns_options/rules');
  }
  throw Conflict(
      '"$address" fits ${found.length} DNS rules, nothing changed; use the key',
      conflicts: [for (final i in found) _ruleJson(rules, i)]);
}

Future<DebugResponse> _listRules(DebugContext ctx) async {
  final links = await DnsServerLinks.load(ctx.registry.sub);
  return JsonResponse({
    'rules': [
      for (final (i, _) in links.rules.indexed)
        _ruleJson(links.rules, i, links: links),
    ],
  });
}

Future<DebugResponse> _getRule(String address, DebugContext ctx) async {
  final links = await DnsServerLinks.load(ctx.registry.sub);
  final rules = links.rules;
  return JsonResponse(_ruleJson(rules, _ruleAt(rules, address), links: links));
}

Future<DebugResponse> _addRule(DebugRequest req, DebugContext ctx) async {
  final record =
      strictBody(req, {for (final f in _dnsRuleFields.values) ...f, 'after'});
  final after = record.containsKey('after') ? _after(record) : null;
  record.remove('after');
  final links = await DnsServerLinks.load(ctx.registry.sub);
  final rule = _checkedRule(record, at: 'rule', stored: const []);
  if (rule is! DnsRuleInline) {
    throw const BadRequest('kind must be "user": a DNS rule of a preset or of '
        'the app is in the list by itself. A rule by a rule-set file: POST '
        '/rules with "srs_url" and "dns": {"enabled": true, "server_tag": '
        '"<tag>"}');
  }
  final next = _withEnabled(record);
  _useFullNames(links, next, at: 'rule');
  _checkNoTwin(links.rules, next);
  final at = after == null ? 0 : _placeAfter(links.rules, after);
  links.rules.insert(at, next);
  await links.save(rules: true);
  return _ruleReply(req, ctx, 'dns-rule-add', links, at, status: 201);
}

Future<DebugResponse> _ruleReply(DebugRequest req, DebugContext ctx,
    String action, DnsServerLinks links, int i,
    {int status = 200}) async {
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': action,
    ..._ruleJson(links.rules, i),
    'note': ?_offServerNote(links, _map(links.rules[i])),
    ...extras,
  }, status: status);
}

/// Включённое правило на выключенный сервер сохраняется, но не работает.
String? _offServerNote(DnsServerLinks links, Map<String, dynamic> rule) {
  if (rule['enabled'] == false) return null;
  final body = rule['body'];
  final tag = rule['server'] ?? (body is Map ? body['server'] : null);
  if (tag is! String || links.isPreset(tag)) return null;
  final i = links.indexOf(tag);
  if (i >= 0 && DnsServerLinks.isOn(links.servers[i])) return null;
  return 'DNS server "$tag" is off, so the rule does not work until it is on';
}

/// Второе такое же правило ничего не меняет, а адреса обоих сдвигает.
void _checkNoTwin(List<Object?> rules, Map<String, dynamic> rule) {
  if (rules.any((r) => _ruleKey(r) == _ruleKey(rule))) {
    throw const Conflict('the same DNS rule is already in the list');
  }
}

/// Имена серверов и наборов в [record] — полные, на месте: короткое имя сборка
/// не понимает. Выключенный сервер годится. [strict] — неизвестное имя и имя
/// из нескольких пресетов дают 400.
void _useFullNames(DnsServerLinks links, Map<dynamic, dynamic> record,
    {required String at, bool strict = true}) {
  final unclear =
      PresetFullNames.of(links).completeDnsRecord(record).firstOrNull;
  if (unclear == null || !strict) return;
  final what = unclear.isServer ? 'DNS server' : 'rule set';
  if (unclear.variants.isNotEmpty) {
    throw BadRequest('$at: several presets have $what "${unclear.name}", '
        'write the full name: ${unclear.variants.join(', ')}');
  }
  throw BadRequest('$at: no $what "${unclear.name}"'
      '${unclear.isServer ? '; tags: ${_tags(links)}' : ''}');
}

Future<DebugResponse> _patchRule(
    String address, DebugRequest req, DebugContext ctx) async {
  final links = await DnsServerLinks.load(ctx.registry.sub);
  final rules = links.rules;
  final i = _ruleAt(rules, address);
  final was = _map(rules[i]);
  final kind = was['kind'];
  if (kind == 'preset') {
    throw BadRequest('DNS of preset "${was['ref']}" is not changed here. '
        '${_presetOffCall(links, '${was['ref']}')}');
  }
  final fields = _dnsRuleFields[kind];
  if (fields == null) {
    throw BadRequest('this DNS rule is of a kind the app does not know '
        '("$kind"); it can only be moved or deleted');
  }
  final body = strictBody(req, {
    if (kind == 'template')
      'enabled'
    else
      ...fields.where((f) => f != 'kind' && f != 'id'),
  }, shown: [_ruleJson(rules, i)]);
  if (body.isEmpty) throw const BadRequest('nothing to change');
  fieldBool(body, 'enabled');
  if (body['name'] != null) fieldString(body, 'name');
  final next = deepCloneJson(_patched(was, body, const {'body', 'rule'}))
      as Map<String, dynamic>;
  final read = dnsRuleFromRecord(next);
  if (read.value == null) throw BadRequest('${read.dropped}');
  _useFullNames(links, next,
      at: 'rule',
      strict: body['enabled'] == true ||
          const ['server', 'body', 'rule'].any((k) => body[k] != null));
  if (_ruleKey(next) != _ruleKey(was)) _checkNoTwin(rules, next);
  rules[i] = next;
  await links.save(rules: true);
  return _ruleReply(req, ctx, 'dns-rule-update', links, i);
}

Future<DebugResponse> _deleteRule(
    String address, DebugRequest req, DebugContext ctx) async {
  final links = await DnsServerLinks.load(ctx.registry.sub);
  final rules = links.rules;
  final i = _ruleAt(rules, address);
  final gone = _ruleJson(rules, i);
  // Такие записи приложение заводит само: удалённая вернулась бы при сборке.
  switch (dnsRuleFromRecord(_map(rules[i])).value) {
    case DnsRulePreset(:final presetId)
        when links.customRules.any((r) =>
                r is CustomRulePreset && r.presetId == presetId && r.enabled) &&
            links.template.selectableRules.any(
                (p) => p.presetId == presetId && p.dnsRules.isNotEmpty):
      throw BadRequest('DNS of preset "$presetId" stays in the list while the '
          'preset is on. ${_presetOffCall(links, presetId)}');
    case DnsRuleTemplate(:final name)
        when (links.template.dnsOptions['rules'] as List? ?? const [])
            .any((r) => r is Map && r['name'] == name):
      throw BadRequest('DNS rule "$name" is built into the app. To turn it '
          'off: PATCH /settings/dns_options/rules/${gone['key']} '
          '{"enabled": false}');
    default:
  }
  rules.removeAt(i);
  await links.save(rules: true);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'dns-rule-delete',
    for (final k in const ['key', 'kind', 'name']) k: gone[k],
    ...extras,
  });
}

bool _ofPreset(Object? r) => _map(r)['kind'] == 'preset';

int _placeAfter(List<Object?> rules, String address) =>
    _afterRule(rules, rules[_ruleAt(rules, address)]);

/// Место сразу после [anchor]; правила пресетов — одна группа, место после неё.
int _afterRule(List<Object?> rules, Object? anchor) =>
    1 +
    (_ofPreset(anchor)
        ? rules.lastIndexWhere(_ofPreset)
        : _indexOf(rules, anchor));

/// Одинаковые правила остались в прежнем порядке: их адреса — по нему.
bool _sameTwinOrder(List<Object?> before, List<Object?> after) {
  final keys = _ruleKeys(before);
  final now = _ruleKeys(after);
  return [
    for (final (i, r) in before.indexed) now[_indexOf(after, r)] == keys[i],
  ].every((x) => x);
}

/// Записи пресетов — одна группа в порядке правил маршрутизации: двигаются
/// вместе, чужое правило между ними не встаёт (как на экране).
Future<DebugResponse> _moveRule(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'rule', 'after'});
  final address = fieldString(body, 'rule');
  if (address == null) throw const BadRequest('field "rule" required');
  final after = _after(body);
  final rules = await SettingsStorage.dnsRecords('rules');
  final moved = rules[_ruleAt(rules, address)];
  final anchor = after == null ? null : rules[_ruleAt(rules, after)];
  if (identical(moved, anchor) || _ofPreset(moved) && _ofPreset(anchor)) {
    throw const BadRequest('"after" must differ from "rule"; DNS rules of '
        'presets are one group and move together');
  }
  final before = [...rules];
  final block = _ofPreset(moved) ? rules.where(_ofPreset).toList() : [moved];
  rules.removeWhere((r) => block.any((b) => identical(b, r)));
  final at = anchor == null ? 0 : _afterRule(rules, anchor);
  rules.insertAll(at, block);
  if (!_sameTwinOrder(before, rules)) {
    throw const Conflict('this would swap two DNS rules with the same content; '
        'delete one of them instead');
  }
  await SettingsStorage.saveDnsRecords(rules: rules);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'dns-rule-move',
    'order': [
      for (final (i, _) in rules.indexed)
        {..._ruleJson(rules, i)}..remove('record'),
    ],
    ...extras,
  });
}
