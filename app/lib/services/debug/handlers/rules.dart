import 'dart:convert';

import 'package:collection/collection.dart';

import '../../../config/consts.dart' show kDirectOutboundTag;
import '../../../models/custom_rule.dart';
import '../../../models/preset_rule_set.dart';
import '../../../models/parser_config.dart'
    show SelectableRule, kUserRuleNumStart;
import '../../../models/rule_tree.dart'
    show RuleNode, parseRuleTreeBody, ruleTreeBodyToJson, ruleTreeLeaves;
import '../../contract/rule_conditions.dart';
import '../../builder/post_steps.dart' show presetDnsEnableVar;
import '../../builder/rule_order.dart';
import '../../dns/preset_full_names.dart';
import '../../listed_values.dart';
import '../../preset_on_change.dart';
import '../../rule_set_files.dart';
import '../../settings_storage.dart';
import '../../template_loader.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../serializers/rules.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import '_shared.dart';

/// §256 — тест-хук для чистого парсера тела правила (без storage/rebuild),
/// чтобы покрыть read/write симметрию DNS-полей. Суффикс `ForTest` —
/// конвенция «вызывать только из тестов» (meta-аннотацию не тянем в deps).
CustomRule ruleFromJsonStrictForTest(Map<String, dynamic> j) =>
    _ruleFromJsonStrict(j);

/// `/rules/*` — CRUD для custom routing rules (§030).
///
/// Работает поверх [SettingsStorage.getCustomRules] / [saveCustomRules] —
/// тот же write-путь что и UI, атомарность read-modify-write на уровне storage.
///
/// Routes:
/// - `GET    /rules`             → list (alias для /state/rules)
/// - `POST   /rules`             → create (UUID генерится сервером)
/// - `POST   /rules/reorder`     → reorder (body: `{"order":[id,...]}`)
/// - `GET    /rules/{id}`        → single
/// - `PATCH  /rules/{id}`        → partial update
/// - `DELETE /rules/{id}`        → remove
/// - `POST /rules/move`          → §370 переставить одно правило по оси `num`
///                                  (зеркало drag'а: `{id, after}`)
///
/// Любой write принимает `?rebuild=true` — после успешного write'а
/// регенерирует sing-box конфиг (см. [maybeRebuild]).
Future<DebugResponse> rulesHandler(DebugRequest req, DebugContext ctx) async {
  final path = req.path;

  if (path == '/rules') {
    return switch (req.method) {
      'GET' => _list(),
      'POST' => _create(req, ctx),
      _ => throw BadRequest('method ${req.method} not allowed on /rules'),
    };
  }

  if (path == '/rules/reorder') {
    if (req.method != 'POST') {
      throw BadRequest('reorder requires POST, got ${req.method}');
    }
    return _reorder(req);
  }

  // §370 — точечный move (зеркало drag'а в UI).
  if (path == '/rules/move') {
    if (req.method != 'POST') {
      throw BadRequest('move requires POST, got ${req.method}');
    }
    return _move(req);
  }

  if (path.startsWith('/rules/')) {
    final id = path.substring('/rules/'.length);
    if (id.isEmpty || id.contains('/')) {
      throw NotFound('rule path: $path');
    }
    return switch (req.method) {
      'GET' => _single(id),
      'PATCH' => _update(id, req, ctx),
      'DELETE' => _delete(id, req, ctx),
      _ => throw BadRequest('method ${req.method} not allowed on /rules/{id}'),
    };
  }

  throw NotFound('rules path: $path');
}

Future<DebugResponse> _list() async {
  final rules = await SettingsStorage.getCustomRules();
  final serialized = await Future.wait(rules.map(serializeCustomRule));
  return JsonResponse(serialized);
}

Future<DebugResponse> _single(String id) async {
  final rules = await SettingsStorage.getCustomRules();
  for (final r in rules) {
    if (r.id == id) {
      return JsonResponse(await serializeCustomRule(r));
    }
  }
  throw NotFound('rule: $id');
}

Future<DebugResponse> _create(DebugRequest req, DebugContext ctx) async {
  final body = req.jsonBodyAsMap();
  // `id` и `num` из body (например, из ответа GET) не применяются: id — всегда
  // новый UUID, место даёт ось порядка ниже, двигает правило `/rules/move`.
  var rule = _ruleFromJsonStrict(body);
  if (!body.containsKey('enabled') && await _presetNeedsFiles(rule)) {
    rule = rule.withEnabled(false);
  }
  final rules = await SettingsStorage.getCustomRules();
  // §398 — пресет в списке один (экран Routing схлопывает повторы и молча
  // теряет лишнюю копию); каталог в UI второй копии не даёт, API — тоже.
  if (rule.kind == CustomRuleKind.preset &&
      rules.any((r) =>
          r.kind == CustomRuleKind.preset && r.presetId == rule.presetId)) {
    throw Conflict('preset "${rule.presetId}" is already in the rules: '
        'one rule per preset; PATCH the existing one');
  }
  await _checkPresetVars(rule);
  rule = (await PresetFullNames.load()).completeRule(rule);
  // §370 — тот же путь, что UI (`_addCustomRule`): пресет садится на свой
  // шаблонный `num`, пользовательское правило — в конец занятой части зоны.
  rule.orderNum ??= rule.kind == CustomRuleKind.preset
      ? (await _templateNumFor(rule.presetId)) ?? nextUserRuleNum(rules)
      : nextUserRuleNum(rules);
  rules.add(rule);
  await SettingsStorage.saveCustomRules(sortRulesByNum(rules));
  await _presetSwitched(rule);
  final extras = await maybeRebuild(req, ctx);
  final serialized = await serializeCustomRule(rule);
  return JsonResponse({...serialized, ...extras}, status: 201);
}

Future<DebugResponse> _update(
  String id,
  DebugRequest req,
  DebugContext ctx,
) async {
  final body = req.jsonBodyAsMap();
  final rules = await SettingsStorage.getCustomRules();
  final idx = rules.indexWhere((r) => r.id == id);
  if (idx < 0) throw NotFound('rule: $id');
  final current = rules[idx];
  if (body.containsKey('id') && body['id'] != id) {
    throw BadRequest('field "id" is read-only and differs from the rule in '
        'the path ("$id")');
  }
  if (body.containsKey('body')) {
    // Прочитанные вместе с телом плоские поля — его же пересказ.
    final shown = await serializeCustomRule(current);
    body.removeWhere((k, v) =>
        _treeRuleFields.contains(k) &&
        !_besideBody.contains(k) &&
        const DeepCollectionEquality().equals(shown[k], v));
  }
  final updated =
      (await PresetFullNames.load()).completeRule(_patchRule(current, body));
  // Правило, негодное ещё до запроса, остаётся правимым: его можно
  // переименовать и выключить.
  final problem = _ruleProblem(updated);
  if (problem != null && problem != _ruleProblem(current)) {
    throw BadRequest(problem);
  }
  _checkKindFollows(updated, _fieldKind(body, 'kind'));
  await _checkPresetVars(updated, was: current);
  rules[idx] = updated;
  // 814 — снятая «Allow moving this rule» возвращает правило наверх сразу, как
  // на экране.
  final repinned = updated.kind == CustomRuleKind.preset &&
      pinRequiredRuleNums(
          rules, (await TemplateLoader.load()).selectableRules);
  await SettingsStorage.saveCustomRules(
      repinned ? sortRulesByNum(rules) : rules);
  await _presetSwitched(updated, was: current);
  final extras = await maybeRebuild(req, ctx);
  final serialized = await serializeCustomRule(updated);
  return JsonResponse({...serialized, ...extras});
}

/// Пресет со скачиваемыми наборами: из каталога на экране Routing он тоже
/// добавляется выключенным — сначала файлы, потом включение.
Future<bool> _presetNeedsFiles(CustomRule rule) async {
  if (rule is! CustomRulePreset) return false;
  final preset = (await TemplateLoader.load())
      .selectableRules
      .where((p) => p.presetId == rule.presetId)
      .firstOrNull;
  return preset != null &&
      remoteRuleSetsOfPreset(
              preset, rule, await SettingsStorage.getAllVars())
          .isNotEmpty;
}

/// §266 — выключатель пресета или его DNS меняет и связанную настройку, как на
/// экране: FakeIP включён — `resolve_enabled` выключен, и наоборот.
Future<void> _presetSwitched(CustomRule rule, {CustomRule? was}) async {
  if (rule is! CustomRulePreset) return;
  final preset = (await TemplateLoader.load())
      .selectableRules
      .where((p) => p.presetId == rule.presetId)
      .firstOrNull;
  if (preset == null) return;
  if (was is CustomRulePreset &&
      was.presetId == rule.presetId &&
      was.enabled == rule.enabled &&
      presetDnsEnableVar(was, preset) == presetDnsEnableVar(rule, preset)) {
    return;
  }
  await applyPresetOnChange(preset, rule);
}

/// Переменные пресета: имя, которого у пресета нет, и значение не из закрытого
/// списка — 400 с перечнем. Молча принятое имя ничего бы не меняло.
/// Значение, которое у правила [was] уже стоит, не сверяется: ответ `GET` можно
/// отправить обратно, а правило — переименовать и выключить.
Future<void> _checkPresetVars(CustomRule rule, {CustomRule? was}) async {
  if (rule is! CustomRulePreset) return;
  final template = await TemplateLoader.load();
  final had = was is CustomRulePreset && was.presetId == rule.presetId
      ? was.varsValues
      : const <String, String>{};
  final names = presetVarNames(template, rule.presetId);
  for (final MapEntry(:key, :value) in rule.varsValues.entries) {
    if (names != null && !names.contains(key) && !had.containsKey(key)) {
      throw BadRequest('vars_values.$key: preset "${rule.presetId}" has no such '
          'variable; allowed: ${names.join(', ')}');
    }
    final decl = presetVarDecl(template, rule.presetId, key);
    if (recordValueFits(decl, value) || had[key] == value) continue;
    throw BadRequest('vars_values.$key must be one of: '
        '${listedValuesText(decl!.optionValues)}');
  }
}

/// Патч правила телом `PATCH /rules/{id}` (snake_case, как у POST).
///
/// Отсутствующий ключ оставляет поле как есть; `"dns": null` и
/// `"resolve": null` очищают опцию. Смена `kind` сначала переводит правило в
/// новый вид ([_retype]), затем поля патчатся `copyWith` этого вида; поле,
/// которого у вида нет (`preset_id` у inline, `srs_url` у preset), — 400
/// ([_checkRuleFields]).
///
/// Поля читаются в прежнем порядке: при нескольких битых полях 400 называет
/// то же поле.
CustomRule _patchRule(CustomRule current, Map<String, dynamic> request) {
  final body = _withoutUnchanged(current, request);
  final name = fieldString(body, 'name');
  final enabled = fieldBool(body, 'enabled');
  final kind = _fieldKind(body, 'kind') ?? current.kind;
  _checkRuleFields(body, kind);
  final domains = fieldStringList(body, 'domains');
  final domainSuffixes = fieldStringList(body, 'domain_suffixes');
  final domainKeywords = fieldStringList(body, 'domain_keywords');
  final domainRegexes = fieldStringList(body, 'domain_regexes'); // §712
  final ipCidrs = fieldStringList(body, 'ip_cidrs');
  final ports = _fieldPorts(body);
  final portRanges = fieldStringList(body, 'port_ranges');
  final packages = fieldStringList(body, 'packages');
  final packageRegexes = fieldStringList(body, 'package_regexes'); // §712
  final protocols = fieldStringList(body, 'protocols');
  // §240 — L4-транспорт (tcp/udp/icmp).
  final network = fieldStringList(body, 'network');
  final ipIsPrivate = fieldBool(body, 'ip_is_private');
  // §030/new_fields — source-ось + inbound.
  final sourceIpCidrs = fieldStringList(body, 'source_ip_cidrs');
  final sourceIpIsPrivate = fieldBool(body, 'source_ip_is_private');
  final inbounds = fieldStringList(body, 'inbounds');
  // §051 — wifi-условия. `wifi_ssids` остаётся as-is, `wifi_bssids`
  // нормализуем lower-case на write-side для consistency.
  final wifiSsids = fieldStringList(body, 'wifi_ssids');
  final rawBssids = fieldStringList(body, 'wifi_bssids');
  final wifiBssids = rawBssids == null ? null : _validateBssids(rawBssids);
  // §694 — тип/лимитность сети.
  final networkTypes = fieldStringList(body, 'network_type');
  final networkIsExpensive = fieldBool(body, 'network_is_expensive');
  // ## 12 — `srs_urls` (список) главнее `srs_url`; одиночный `srs_url`
  // заменяет весь список одним набором.
  final srsUrlList = fieldStringList(body, 'srs_urls');
  final srsUrl = fieldString(body, 'srs_url');
  final srsUrls = srsUrlList ?? (srsUrl == null ? null : [srsUrl]);
  final outbound = fieldString(body, 'outbound');
  // Preset-kind поля (task 011 / spec §033).
  final presetId = fieldString(body, 'preset_id');
  final varsValues = fieldStringMap(body, 'vars_values');
  final json = fieldString(body, 'json');
  // §117 задача 3 — DNS-опция. `"dns": null` явно очищает поле.
  final clearDns = body.containsKey('dns') && body['dns'] == null;
  final dns = clearDns ? null : _fieldRuleDns(body, 'dns');
  // §247 — resolve-опция. `"resolve": null` явно очищает поле.
  final clearResolve = body.containsKey('resolve') && body['resolve'] == null;
  final resolve = clearResolve ? null : _fieldRuleResolve(body, 'resolve');

  final root = _fieldRuleBody(body,
      target: current is CustomRuleTree ? current.body.target : const {});
  final interval = _fieldInterval(body);

  return switch (_retype(current, kind, body: root != null)) {
    final CustomRuleTree r => _patchTree(
        r,
        () => r.copyWith(
          name: name,
          enabled: enabled,
          domains: domains,
          domainSuffixes: domainSuffixes,
          domainKeywords: domainKeywords,
          domainRegexes: domainRegexes,
          ipCidrs: ipCidrs,
          ports: ports,
          portRanges: portRanges,
          packages: packages,
          packageRegexes: packageRegexes,
          protocols: protocols,
          network: network,
          ipIsPrivate: ipIsPrivate,
          sourceIpCidrs: sourceIpCidrs,
          sourceIpIsPrivate: sourceIpIsPrivate,
          inbounds: inbounds,
          wifiSsids: wifiSsids,
          wifiBssids: wifiBssids,
          networkTypes: networkTypes,
          networkIsExpensive: networkIsExpensive,
          srsUrls: srsUrls,
          outbound: outbound,
          dns: dns,
          clearDns: clearDns,
          resolve: resolve,
          clearResolve: clearResolve,
          root: root,
          updateIntervalHours: interval,
        ),
      ),
    final CustomRulePreset r => r.copyWith(
        name: name,
        enabled: enabled,
        presetId: presetId,
        varsValues: varsValues,
      ),
    final CustomRuleJson r =>
      _withPartsOut(_withJsonText(r, json), outbound)
          .copyWith(name: name, enabled: enabled),
  };
}

/// Текст json-правила: прежний текст не перепроверяется, новый проходит ту же
/// проверку, что при создании.
CustomRuleJson _withJsonText(CustomRuleJson r, String? json) {
  if (json == null || json == r.json) return r;
  _checkJsonText(json);
  return r.copyWith(json: json);
}

/// Поля, которые правило-дерево (`inline` | `srs`) применяет. Вид у дерева
/// вычисляемый, поэтому набор полей у них один: правило с наборами и доменами
/// `GET` отдаёт как `srs` вместе с `domains`.
const _treeRuleFields = {
  'name',
  'enabled',
  'kind',
  'outbound',
  'domains',
  'domain_suffixes',
  'domain_keywords',
  'domain_regexes',
  'ip_cidrs',
  'ports',
  'port_ranges',
  'packages',
  'package_regexes',
  'protocols',
  'network',
  'ip_is_private',
  'source_ip_cidrs',
  'source_ip_is_private',
  'inbounds',
  'wifi_ssids',
  'wifi_bssids',
  'network_type',
  'network_is_expensive',
  'srs_url',
  'srs_urls',
  'update_interval_hours',
  'body',
  'dns',
  'resolve',
};
const _presetRuleFields = {
  'name',
  'enabled',
  'kind',
  'preset_id',
  'vars_values',
};
const _jsonRuleFields = {'name', 'enabled', 'kind', 'json', 'outbound'};

/// Поля ответа, которые запись принимает и не применяет: ответ `GET`, `POST`
/// или `PATCH` можно отправить обратно. `body` здесь нет — см.
/// [_withoutUnchanged].
const _readOnlyRuleFields = {
  'id',
  'num',
  'rebuilt',
  'config_bytes',
  'rebuild_error',
};
const _readOnlyTreeFields = {'srs'};
const _readOnlyPresetFields = {'effective_outbound', 'preset', 'ready'};

/// 031F — поле, которое не будет применено, отклоняется до записи: иначе
/// ответ об успехе скрывал бы потерянное условие или выход.
void _checkRuleFields(Map<String, dynamic> j, CustomRuleKind kind) {
  if (j.containsKey('body') &&
      kind != CustomRuleKind.inline &&
      kind != CustomRuleKind.srs) {
    throw BadRequest('field "body" does not apply to kind=${kind.name}');
  }
  final (known, readOnly) = switch (kind) {
    CustomRuleKind.inline ||
    CustomRuleKind.srs =>
      (_treeRuleFields, _readOnlyTreeFields),
    CustomRuleKind.preset => (_presetRuleFields, _readOnlyPresetFields),
    CustomRuleKind.json => (_jsonRuleFields, const <String>{}),
  };
  if (kind == CustomRuleKind.preset && j.containsKey('outbound')) {
    throw const BadRequest('field "outbound" does not apply to a preset rule; '
        'use "vars_values": {"outbound": "vpn-1"}');
  }
  final extra = [
    for (final k in j.keys)
      if (!known.contains(k) &&
          !readOnly.contains(k) &&
          !_readOnlyRuleFields.contains(k))
        k,
  ];
  if (extra.isNotEmpty) {
    bool elsewhere(String k) =>
        _treeRuleFields.contains(k) ||
        _presetRuleFields.contains(k) ||
        _jsonRuleFields.contains(k);
    final other = extra.where(elsewhere).toList();
    final unknown = extra.whereNot(elsewhere).toList();
    throw BadRequest([
      if (unknown.isNotEmpty) 'rule: unknown field(s) ${unknown.join(', ')}',
      if (other.isNotEmpty)
        'rule: field(s) ${other.join(', ')} do not apply to kind=${kind.name}',
      'allowed: ${known.join(', ')}',
    ].join('; '));
  }
  // `"srs": "https://…"` — не сводка из ответа, а перепутанное имя поля.
  if (j['srs'] != null && j['srs'] is! Map) {
    throw const BadRequest(
        'field "srs" is read-only; rule sets go in "srs_url" or "srs_urls"');
  }
}

/// Условия правила целиком, в форме sing-box: простое правило или группа
/// `{"type": "logical", "mode": "and"|"or", "rules": [...]}`, у любого узла
/// `"invert": true`; наборы — `refs`. Плоские условия рядом — 400: они бы
/// спорили с деревом. Направление — в `outbound`, не в теле.
RuleNode? _fieldRuleBody(Map<String, dynamic> j,
    {Map<String, dynamic> target = const {}}) {
  if (!j.containsKey('body')) return null;
  final beside = [
    for (final k in j.keys)
      if (_treeRuleFields.contains(k) && !_besideBody.contains(k)) k,
  ];
  if (beside.isNotEmpty) {
    throw BadRequest('"body" holds all conditions of the rule: move '
        '${beside.join(', ')} into it');
  }
  final raw = j['body'];
  if (raw is! Map) {
    throw BadRequest('field "body" must be object, got ${raw.runtimeType}');
  }
  final body = raw.cast<String, dynamic>();
  // `GET` показывает тело вместе с целью правила: прежняя ничего не меняет.
  final other = [
    for (final k in RuleConditionTable.targetKeys)
      if (body.containsKey(k) && body[k] != target[k]) k,
  ];
  if (other.isNotEmpty) {
    throw BadRequest('"body" holds only conditions: ${other.join(', ')} '
        'inside it is not read, the exit goes at the top level in "outbound". '
        'A plain rule needs no "body": {"domain_suffixes": ["example.com"], '
        '"outbound": "vpn-1"}');
  }
  final tree = parseRuleTreeBody(body, ruleConditionTable);
  if (tree == null) {
    throw const BadRequest('"body" is not a rule: use sing-box conditions, '
        'e.g. {"domain_suffix": ["example.com"], "invert": true}, or a group '
        '{"type": "logical", "mode": "and"|"or", "rules": [...]}; rule sets go '
        'in "refs": ["https://example.com/a.srs"]');
  }
  if (ruleTreeLeaves(tree.root).any((l) =>
      l.$2.conditions.isEmpty && l.$2.refs.isEmpty && l.$2.ruleSet.isEmpty)) {
    throw const BadRequest('"body": every rule in it needs a condition');
  }
  return tree.root;
}

/// Поля правила, которые с `body` не спорят.
const _besideBody = {
  'name',
  'enabled',
  'kind',
  'outbound',
  'update_interval_hours',
  'body',
  'dns',
  'resolve',
};

/// Период обновления наборов правила, часы; 0 — не обновлять самому.
int? _fieldInterval(Map<String, dynamic> j) {
  final v = fieldInt(j, 'update_interval_hours');
  if (v != null && v < 0) {
    throw const BadRequest('field "update_interval_hours" must be >= 0 '
        '(0 = never)');
  }
  return v;
}

/// Ответ `GET` правила, чьё дерево плоскими полями не выражается, несёт `body`
/// и ссылки наборов всего дерева. Отправленные без изменений, они ничего не
/// меняют и снимаются; изменённые остаются и будут отклонены.
Map<String, dynamic> _withoutUnchanged(
    CustomRule current, Map<String, dynamic> request) {
  if (current is! CustomRuleTree) return request;
  final refs = current.allRefs;
  final shown = <String, Object?>{
    'body': ruleTreeBodyToJson(current.body),
    if (current.hasGroups && refs.isNotEmpty) ...{
      'srs_url': refs.first,
      'srs_urls': refs,
    },
  };
  const eq = DeepCollectionEquality();
  return {
    for (final e in request.entries)
      if (!shown.containsKey(e.key) || !eq.equals(shown[e.key], e.value))
        e.key: e.value,
  };
}

/// Чего правилу не хватает, чтобы работать; `null` — годно. Правило без
/// условий не ловит всё: сборка его пропускает, экран правила не сохраняет.
String? _ruleProblem(CustomRule r) => switch (r) {
      CustomRuleTree(:final root)
          when root is RuleLeaf &&
              root.conditions.isEmpty &&
              root.refs.isEmpty &&
              root.ruleSet.isEmpty =>
        'the rule has no conditions: add at least one, e.g. '
            '"domain_suffixes": ["example.com"]',
      CustomRuleTree() => null,
      CustomRulePreset(:final presetId) => presetId.isEmpty
          ? 'field "preset_id" required for preset rules'
          : null,
      CustomRuleJson(:final json) => json.trim().isEmpty
          ? 'field "json" required for json rules'
          : null,
    };

/// Контракт 1.1.216 — `outbound` json-правила: Направление частей с `@outbound`
/// (`vars.outbound` записи); `""` снимает выбор. У правила без `@outbound` в частях
/// поля нет — 400, а не молчаливое «принято».
CustomRuleJson _withPartsOut(CustomRuleJson r, String? outbound) {
  if (outbound == null) return r;
  if (!r.usesOut) {
    throw const BadRequest('field "outbound" applies to a json rule only '
        'when its parts hold "outbound": "$kRulePartOutRef"');
  }
  // Reject и drop — действия, не Направление (контракт 1.1.216): в окне
  // правила их нет в выборе, модель держит их как «выбора нет».
  if (kRulePartOutNotDirection.contains(outbound)) {
    throw BadRequest('"outbound" of a json rule with "$kRulePartOutRef" is a '
        'Direction; "$outbound" is not one');
  }
  return r.copyWith(out: outbound);
}

/// §757 — PATCH правила-дерева: плоские поля меняют корень-простой узел; у
/// правила с группами условий плоские поля не выражаются — 400.
CustomRule _patchTree(CustomRuleTree r, CustomRuleTree Function() patch) {
  try {
    return patch();
  } on StateError {
    throw const BadRequest(
        'the rule has condition groups: change them with "body", the whole '
        'tree as GET shows it');
  }
}

/// Правило [r], переведённое в вид [kind]. `inline` и `srs` — одно дерево,
/// вид у него вычисляется, поэтому между ними правило остаётся как есть, со
/// всеми условиями. У прочих видов общих с деревом полей нет: остаются id,
/// имя, вкл/выкл и место.
CustomRule _retype(CustomRule r, CustomRuleKind kind, {bool body = false}) {
  if (r.kind == kind) return r;
  switch (kind) {
    case CustomRuleKind.inline:
    case CustomRuleKind.srs:
      if (r is! CustomRuleTree) {
        return CustomRuleTree(
            id: r.id, name: r.name, enabled: r.enabled, orderNum: r.orderNum);
      }
      // §757 — наборы правила с группами лежат в под-правилах и здесь не
      // правятся.
      if (r.hasGroups && !body) {
        throw const BadRequest(
            'rule has condition groups: kind follows the rule tree');
      }
      return r;
    case CustomRuleKind.preset:
      return CustomRulePreset(
          id: r.id,
          name: r.name,
          enabled: r.enabled,
          orderNum: r.orderNum,
          presetId: '');
    case CustomRuleKind.json:
      return CustomRuleJson(
          id: r.id, name: r.name, enabled: r.enabled, orderNum: r.orderNum);
  }
}

/// `kind` запроса должен совпасть с видом, который следует из полей: иначе
/// `"kind": "srs"` без набора молча осталось бы `inline`.
void _checkKindFollows(CustomRule rule, CustomRuleKind? asked) {
  if (asked == null || asked == rule.kind) return;
  throw BadRequest(asked == CustomRuleKind.srs
      ? 'kind=srs needs a rule set: add "srs_urls": ["https://example.com/a.srs"]'
      : 'kind=${asked.name} does not match a rule with rule sets: drop "kind" '
          'or remove the sets with "srs_urls": []');
}

/// `ports` — числа 0–65535 строками. Негодное значение модель отбросила бы
/// молча, и правило ловило бы больше, чем просили.
List<String>? _fieldPorts(Map<String, dynamic> m) {
  final ports = fieldStringList(m, 'ports');
  for (final p in ports ?? const <String>[]) {
    final n = int.tryParse(p.trim());
    if (n == null || n < 0 || n > 65535) {
      throw BadRequest('field "ports": "$p" is not a port (0-65535); '
          'a range goes in "port_ranges", e.g. "8000:9000"');
    }
  }
  return ports;
}

Future<DebugResponse> _delete(
  String id,
  DebugRequest req,
  DebugContext ctx,
) async {
  final rules = await SettingsStorage.getCustomRules();
  final idx = rules.indexWhere((r) => r.id == id);
  if (idx < 0) throw NotFound('rule: $id');
  final removed = rules.removeAt(idx);
  await SettingsStorage.saveCustomRules(rules);
  final extras = await maybeRebuild(req, ctx);
  // Задача 792 — файлы наборов, как при удалении на экране Routing, но только
  // после пересборки: сохранённый конфиг ссылается на них, пока его не
  // пересобрали (`config_dirty` не переживает перезапуск, старт с прежним
  // конфигом без файла падает). Без `rebuild` файлы остаются сиротами до
  // ближайшей чистки.
  final filesDeleted = extras['rebuilt'] == true;
  if (filesDeleted) {
    SelectableRule? preset;
    if (removed is CustomRulePreset) {
      final template = await TemplateLoader.load();
      for (final sr in template.selectableRules) {
        if (sr.presetId == removed.presetId) preset = sr;
      }
    }
    await deleteRuleSetFilesOfRemovedRule(removed, rules, preset);
  }
  return JsonResponse({
    'ok': true,
    'action': 'rules-delete',
    'id': id,
    'rule_set_files_deleted': filesDeleted,
    ...extras,
  });
}

Future<DebugResponse> _reorder(DebugRequest req) async {
  final body = strictBody(req, const {'order'});
  final order = fieldStringList(body, 'order');
  if (order == null) {
    throw const BadRequest('body must contain "order": [id, ...]');
  }
  final rules = await SettingsStorage.getCustomRules();
  if (order.length != rules.length) {
    throw BadRequest(
      'order length ${order.length} != current rule count ${rules.length}',
    );
  }
  final byId = {for (final r in rules) r.id: r};
  final missing = byId.keys.toSet().difference(order.toSet());
  final extra = order.toSet().difference(byId.keys.toSet());
  if (missing.isNotEmpty || extra.isNotEmpty) {
    throw BadRequest(
      'order must contain exactly the current rule IDs '
      '(missing: $missing, extra: $extra)',
    );
  }
  final reordered = order.map((id) => byId[id]!).toList();
  // §370 — порядок задаёт ось `num`, а не позиция в массиве: без пересчёта
  // перестановка молча откатывалась бы при следующей загрузке (sortRulesByNum
  // вернул бы всё по старым номерам). Несортируемые держат свой номер, поэтому
  // они обязаны остаться на своих местах — иначе запрос противоречит инварианту.
  final sortable = await _sortablePredicate();
  var cursor = kUserRuleNumStart;
  for (final r in reordered) {
    if (!sortable(r)) continue;
    cursor++;
    r.orderNum = cursor;
  }
  final result = sortRulesByNum(reordered);
  if (!_sameIds(result, reordered)) {
    throw const BadRequest(
      'requested order conflicts with pinned rules (isSortable:false must '
      'keep their template position)',
    );
  }
  await SettingsStorage.saveCustomRules(result);
  return JsonResponse({
    'ok': true,
    'action': 'rules-reorder',
    'count': result.length,
    'nums': {for (final r in result) r.id: r.orderNum},
  });
}

/// §370 — переставить ОДНО правило: точное зеркало drag'а в UI
/// (`_onReorderCustomRule` → `placeRuleAfter`). Тело:
/// `{"id": "<uuid>", "after": "<uuid>"|null}` — `after: null` = в начало
/// сортируемой части.
///
/// Существует ради тестируемости: без него порядок можно было проверить
/// только тапами по экрану, а `/rules/reorder` задаёт список целиком и не
/// проверяет ленивый сдвиг (сохранение зазоров и шаблонных якорей).
Future<DebugResponse> _move(DebugRequest req) async {
  final body = strictBody(req, const {'id', 'after'});
  final id = fieldString(body, 'id');
  if (id == null || id.isEmpty) {
    throw const BadRequest('body must contain "id": "<rule uuid>"');
  }
  if (!body.containsKey('after')) {
    throw const BadRequest('body must contain "after": "<rule uuid>" or null');
  }
  final afterRaw = body['after'];
  if (afterRaw != null && afterRaw is! String) {
    throw const BadRequest('field "after" must be string or null');
  }

  final rules = await SettingsStorage.getCustomRules();
  final moved = rules.where((r) => r.id == id).firstOrNull;
  if (moved == null) throw NotFound('rule: $id');

  CustomRule? target;
  if (afterRaw is String) {
    target = rules.where((r) => r.id == afterRaw).firstOrNull;
    if (target == null) throw NotFound('rule (after): $afterRaw');
    if (identical(target, moved)) {
      throw const BadRequest('"after" must differ from "id"');
    }
  }

  final sortable = await _sortablePredicate();
  if (!sortable(moved)) {
    throw const BadRequest('rule is not sortable (isSortable:false); set '
        'vars_values.$kMoveEnabledVar to "true" if its preset has that setting');
  }

  // Разметка на случай storage до §370 — иначе `num` null и сдвиг некорректен.
  final template = await TemplateLoader.load();
  markRuleOrder(rules, template.selectableRules);

  placeRuleAfter(rules, moved, target, isSortable: sortable);
  final result = sortRulesByNum(rules);
  await SettingsStorage.saveCustomRules(result);
  return JsonResponse({
    'ok': true,
    'action': 'rules-move',
    'id': id,
    'after': afterRaw,
    'num': moved.orderNum,
    'order': [
      for (final r in result)
        {'id': r.id, 'name': r.name, 'preset_id': r.presetId, 'num': r.orderNum}
    ],
  });
}

/// §370 — предикат «правило можно двигать», построенный по шаблону.
/// Общий источник с UI (`_isSortable`): правило вне шаблона сортируемо.
Future<bool Function(CustomRule)> _sortablePredicate() async {
  final template = await TemplateLoader.load();
  final byId = {for (final sr in template.selectableRules) sr.presetId: sr};
  return (CustomRule r) => isRuleSortable(r, byId[r.presetId]);
}

/// §370 — шаблонный `num` пресета (null, если пресета в шаблоне нет).
Future<int?> _templateNumFor(String presetId) async {
  if (presetId.isEmpty) return null;
  final template = await TemplateLoader.load();
  for (final sr in template.selectableRules) {
    if (sr.presetId == presetId) return sr.num;
  }
  return null;
}

bool _sameIds(List<CustomRule> a, List<CustomRule> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].id != b[i].id) return false;
  }
  return true;
}

CustomRuleKind? _fieldKind(Map<String, dynamic> m, String key) {
  if (!m.containsKey(key)) return null;
  final v = m[key];
  if (v is! String) throw BadRequest('field "$key" must be string');
  for (final k in CustomRuleKind.values) {
    if (k.name == v) return k;
  }
  throw BadRequest('unknown kind: $v (expected inline|srs|preset|json)');
}

/// Строгий парсинг для POST — отклоняет пустое `name`, wrong-types, поля не
/// своего вида ([_checkRuleFields]) и правило, которое не работает
/// ([_ruleProblem]). Возвращает конкретный подкласс по `kind`.
CustomRule _ruleFromJsonStrict(Map<String, dynamic> j) {
  final rule = _readNewRule(j);
  final problem = _ruleProblem(rule);
  if (problem != null) throw BadRequest(problem);
  _checkKindFollows(rule, _fieldKind(j, 'kind'));
  return rule;
}

CustomRule _readNewRule(Map<String, dynamic> j) {
  final name = fieldString(j, 'name') ?? '';
  if (name.trim().isEmpty) throw const BadRequest('field "name" required');
  final kind = _fieldKind(j, 'kind') ?? CustomRuleKind.inline;
  _checkRuleFields(j, kind);
  final enabled = fieldBool(j, 'enabled') ?? true;
  final outbound = fieldString(j, 'outbound') ?? kDirectOutboundTag;

  // §051 — общие wifi-условия. Валидируем BSSID format строго (на read-side
  // в model — tolerant lower-case). Empty list / null → no condition.
  final wifiSsids = fieldStringList(j, 'wifi_ssids') ?? const [];
  final wifiBssidsRaw = fieldStringList(j, 'wifi_bssids') ?? const [];
  final wifiBssids = _validateBssids(wifiBssidsRaw);
  // §694 — тип/лимитность сети (inline/srs).
  final networkTypes = fieldStringList(j, 'network_type') ?? const [];
  final networkIsExpensive = fieldBool(j, 'network_is_expensive') ?? false;
  // §030/new_fields — source-ось + inbound (inline/srs).
  final sourceIpCidrs = fieldStringList(j, 'source_ip_cidrs') ?? const [];
  final sourceIpIsPrivate = fieldBool(j, 'source_ip_is_private') ?? false;
  final inbounds = fieldStringList(j, 'inbounds') ?? const [];
  // §117 задача 3 — DNS-опция (inline/srs).
  final dns = _fieldRuleDns(j, 'dns');
  // §247 — resolve-опция (inline/srs).
  final resolve = _fieldRuleResolve(j, 'resolve');

  switch (kind) {
    // Вид дерева вычисляется: есть наборы — `srs`, нет — `inline`.
    case CustomRuleKind.inline:
    case CustomRuleKind.srs:
      final interval = _fieldInterval(j) ?? kDefaultSrsTtlHours;
      if (_fieldRuleBody(j) case final root?) {
        return CustomRuleTree(
          name: name,
          enabled: enabled,
          root: root,
          outbound: outbound,
          dns: dns,
          resolve: resolve,
          updateIntervalHours: interval,
        );
      }
      return CustomRuleTree.flat(
        name: name,
        enabled: enabled,
        srsUrl: fieldString(j, 'srs_url') ?? '',
        srsUrls: fieldStringList(j, 'srs_urls') ?? const [], // ## 12
        domains: fieldStringList(j, 'domains') ?? const [],
        domainSuffixes: fieldStringList(j, 'domain_suffixes') ?? const [],
        domainKeywords: fieldStringList(j, 'domain_keywords') ?? const [],
        domainRegexes: fieldStringList(j, 'domain_regexes') ?? const [],
        ipCidrs: fieldStringList(j, 'ip_cidrs') ?? const [],
        ports: _fieldPorts(j) ?? const [],
        portRanges: fieldStringList(j, 'port_ranges') ?? const [],
        packages: fieldStringList(j, 'packages') ?? const [],
        packageRegexes: fieldStringList(j, 'package_regexes') ?? const [],
        protocols: fieldStringList(j, 'protocols') ?? const [],
        network: fieldStringList(j, 'network') ?? const [],
        ipIsPrivate: fieldBool(j, 'ip_is_private') ?? false,
        sourceIpCidrs: sourceIpCidrs,
        sourceIpIsPrivate: sourceIpIsPrivate,
        inbounds: inbounds,
        wifiSsids: wifiSsids,
        wifiBssids: wifiBssids,
        networkTypes: networkTypes,
        networkIsExpensive: networkIsExpensive,
        outbound: outbound,
        dns: dns,
        resolve: resolve,
        updateIntervalHours: interval,
      );
    case CustomRuleKind.preset:
      return CustomRulePreset(
        name: name,
        enabled: enabled,
        presetId: fieldString(j, 'preset_id') ?? '',
        varsValues: fieldStringMap(j, 'vars_values'),
      );
    case CustomRuleKind.json:
      // §225 — raw-JSON правило: тело в поле `json` (сырой текст route.rule).
      final text = fieldString(j, 'json') ?? '';
      if (text.isNotEmpty) _checkJsonText(text);
      return _withPartsOut(CustomRuleJson(name: name, enabled: enabled, json: text),
          fieldString(j, 'outbound'));
  }
}

/// Текст json-правила. Правило из нескольких частей: массив — одно правило;
/// проверка та же, что в редакторе, текст ошибки — английский.
void _checkJsonText(String text) {
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    // Битый текст сохраняется как есть (как раньше): сборка пропустит.
  }
  if (decoded is List) {
    final err = jsonRuleArrayErrorEn(decoded);
    if (err != null) throw BadRequest(err);
  }
}

/// §117 задача 3 / §256 — DNS-опция правила. Wire shape (snake_case как у
/// остальных полей API): `{"enabled": bool, "server_tag": dns-server-tag,
/// "force_ipv4": bool, "block_https": bool, "fixed_ips": [ip]}`. Отсутствие
/// ключа → null (поле не задано). §755: `block_https` независим, как
/// `force_ipv4`; без доменов в правиле сохраняется, но не действует.
///
/// §256: `enabled`/`server_tag`/`force_ipv4` независимы — DNS-опция может
/// нести только Force IPv4 (глушилка AAAA серверу не нужна). Поэтому
/// `enabled` дефолтит в false, а `server_tag` обязателен ТОЛЬКО когда
/// `enabled == true` (dedicated-server-mirror без tag'а бессмыслен). Сервер
/// по tag не валидируем — пропавший реф build тихо не эмитит (решение №3).
RuleDns? _fieldRuleDns(Map<String, dynamic> m, String key) {
  if (!m.containsKey(key)) return null;
  final v = m[key];
  if (v is! Map) throw BadRequest('field "$key" must be object');
  checkFields(v, const {
    'enabled',
    'server_tag',
    'force_ipv4',
    'block_https',
    'fixed_ips',
  }, at: key);
  final enabledRaw = v['enabled'];
  if (enabledRaw != null && enabledRaw is! bool) {
    throw BadRequest('field "$key.enabled" must be bool');
  }
  final enabled = enabledRaw == true;
  final forceRaw = v['force_ipv4'];
  if (forceRaw != null && forceRaw is! bool) {
    throw BadRequest('field "$key.force_ipv4" must be bool');
  }
  final forceIpv4 = forceRaw == true;
  final blockRaw = v['block_https'];
  if (blockRaw != null && blockRaw is! bool) {
    throw BadRequest('field "$key.block_https" must be bool');
  }
  final blockHttps = blockRaw == true;
  final tagRaw = v['server_tag'];
  if (tagRaw != null && tagRaw is! String) {
    throw BadRequest('field "$key.server_tag" must be string');
  }
  final tag = (tagRaw as String?) ?? '';
  if (enabled && tag.isEmpty) {
    throw BadRequest(
        'field "$key.server_tag" must be non-empty when enabled is true');
  }
  // §683 — Answer = Fixed IP: `fixed_ips` массив адресов; непустой = режим.
  final ipsRaw = v['fixed_ips'];
  if (ipsRaw != null && ipsRaw is! List) {
    throw BadRequest('field "$key.fixed_ips" must be array');
  }
  final ips = <String>[];
  for (final e in (ipsRaw as List?) ?? const []) {
    if (e is! String || RuleDns.ipRecordType(e) == null) {
      throw BadRequest('field "$key.fixed_ips" must hold IPv4/IPv6 addresses');
    }
    ips.add(e.trim());
  }
  return RuleDns(
    enabled: enabled,
    serverTag: tag,
    forceIpv4: forceIpv4,
    blockHttps: blockHttps,
    fixedIps: ips,
  );
}

/// §247 — resolve-опция правила. Wire shape (snake_case):
/// `{"only": bool, "strategy": "ipv4_only", "server_tag": "...",
///   "disable_cache": bool, "disable_optimistic_cache": bool,
///   "rewrite_ttl": uint, "timeout": "5s", "client_subnet": "1.2.3.0/24"}`.
/// Все поля кроме `only` опциональны. Отсутствие ключа → null (не задано).
RuleResolve? _fieldRuleResolve(Map<String, dynamic> m, String key) {
  if (!m.containsKey(key)) return null;
  final v = m[key];
  if (v is! Map) throw BadRequest('field "$key" must be object');
  checkFields(v, const {
    'only',
    'strategy',
    'server_tag',
    'disable_cache',
    'disable_optimistic_cache',
    'rewrite_ttl',
    'timeout',
    'client_subnet',
  }, at: key);
  const strategies = {'prefer_ipv4', 'prefer_ipv6', 'ipv4_only', 'ipv6_only'};
  final strategy = v['strategy']?.toString() ?? '';
  if (strategy.isNotEmpty && !strategies.contains(strategy)) {
    throw BadRequest(
        'field "$key.strategy" must be one of ${strategies.join('/')}');
  }
  // Strict bools — заданный ключ обязан быть bool (паттерн _fieldRuleDns);
  // отсутствие ключа = дефолт false.
  bool strictBool(String name) {
    final raw = v[name];
    if (raw == null) return false;
    if (raw is! bool) throw BadRequest('field "$key.$name" must be bool');
    return raw;
  }

  // rewrite_ttl: int или числовая строка; всё прочее (включая "abc") — 400,
  // а не тихо «не задано» (битое поле не должно молча теряться).
  final ttlRaw = v['rewrite_ttl'];
  final int? ttl;
  switch (ttlRaw) {
    case null:
      ttl = null;
    case final int n when n >= 0:
      ttl = n;
    case final String s when int.tryParse(s) != null && int.parse(s) >= 0:
      ttl = int.parse(s);
    default:
      throw BadRequest(
          'field "$key.rewrite_ttl" must be non-negative integer');
  }
  // timeout: duration-строка sing-box (та же проверка, что в UI-окне).
  final timeout = v['timeout']?.toString() ?? '';
  if (timeout.isNotEmpty && !RegExp(r'^\d+(ms|s|m|h)$').hasMatch(timeout)) {
    throw BadRequest('field "$key.timeout" must be duration (e.g. "5s")');
  }
  // client_subnet: IP или CIDR — битое значение валит конфиг на старте ядра,
  // поэтому режем на входе.
  final subnet = v['client_subnet']?.toString() ?? '';
  if (subnet.isNotEmpty && !_clientSubnetPattern.hasMatch(subnet)) {
    throw BadRequest(
        'field "$key.client_subnet" must be IP or CIDR (e.g. "1.2.3.0/24")');
  }
  return RuleResolve(
    only: strictBool('only'),
    strategy: strategy,
    serverTag: v['server_tag']?.toString() ?? '',
    disableCache: strictBool('disable_cache'),
    disableOptimisticCache: strictBool('disable_optimistic_cache'),
    rewriteTtl: ttl,
    timeout: timeout,
    clientSubnet: subnet,
  );
}

/// §247 — IPv4/IPv6-адрес с опциональным /prefix (лёгкая структурная
/// проверка; полную семантику проверит ядро).
final RegExp _clientSubnetPattern = RegExp(
    r'^([0-9]{1,3}(\.[0-9]{1,3}){3}|[0-9A-Fa-f:]+:[0-9A-Fa-f:]*)(/\d{1,3})?$');

/// §051 — strict BSSID validation для Debug API (write-side).
/// Принимает `xx:xx:xx:xx:xx:xx` (case-insensitive), нормализует к lower-case.
/// На любую невалидную строку — `BadRequest` с конкретным offending value.
final RegExp _bssidPattern =
    RegExp(r'^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$');

List<String> _validateBssids(List<String> raw) {
  final out = <String>[];
  for (final b in raw) {
    final trimmed = b.trim();
    if (!_bssidPattern.hasMatch(trimmed)) {
      throw BadRequest(
        'invalid wifi_bssid "$b" (expected xx:xx:xx:xx:xx:xx)',
      );
    }
    out.add(trimmed.toLowerCase());
  }
  return out;
}
