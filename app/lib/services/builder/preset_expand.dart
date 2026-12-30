import '../../config/consts.dart' show kDirectOutboundTag;
import '../../models/custom_rule.dart';
import '../../models/parser_config.dart';
import '../contract/registry.dart';
import '../json_clone.dart';
import 'if_engine.dart';
import 'preset_node_loop.dart' show kPresetNodeRecordFieldNames;
import 'rule_tree_emit.dart' show ruleSetFormatOf;

/// Результат expansion одного `CustomRule(kind: preset)` через его
/// `SelectableRule`-определение в шаблоне (spec §033).
///
/// Все поля — уже готовые к merge фрагменты с подставленными `@var`'ами.
/// `null` / пустой список = пресет не вносит этого типа содержимого
/// (например, optional var = null выкинул fragment целиком).
class PresetFragments {
  final List<Map<String, dynamic>> dnsServers;

  /// DNS-правила пресета в порядке шаблона (§253: `dns_rule` может быть
  /// массивом `dns_rules` — напр. `[predefined-AAAA-#if, route]` у ru-direct).
  final List<Map<String, dynamic>> dnsRules;
  final List<Map<String, dynamic>> ruleSets;

  /// Route-правила пресета в порядке шаблона (§246: `rule` может быть
  /// массивом — напр. `[resolve ipv4_only, route]` у ru-direct).
  final List<Map<String, dynamic>> routingRules;
  final List<String> warnings;

  const PresetFragments({
    this.dnsServers = const [],
    this.dnsRules = const [],
    this.ruleSets = const [],
    this.routingRules = const [],
    this.warnings = const [],
  });

  bool get isEmpty =>
      dnsServers.isEmpty &&
      dnsRules.isEmpty &&
      ruleSets.isEmpty &&
      routingRules.isEmpty;
}

/// §246: не-терминальные route rule actions sing-box 1.14 — правило
/// продолжает матчинг дальше по цепочке (в отличие от route/reject/
/// hijack-dns). Outbound-override и reject-backstop к ним не применяются.
const _kIntermediateActions = {'resolve', 'sniff', 'route-options'};

/// §253: DNS rule actions, которым `server` не нужен. Закрытый список —
/// у ядра `route` И `evaluate` без server = fatal на старте, а неизвестный
/// action = decode error; опечатка в шаблоне не должна доезжать до ядра.
const _kServerlessDnsActions = {'predefined', 'reject', 'route-options'};

/// §555 (контракт 1.1.70): типы DNS-серверов sing-box, у которых адрес
/// (`server`) обязателен. Это схема ядра, а не имена переменных шаблона.
const _kAddressDnsServerTypes = {'udp', 'tcp', 'tls', 'https', 'quic', 'h3'};

/// §555 — DNS-сервер адресного типа без `server` после подстановки (пустая
/// переменная дала Dropped ключа). Ядро такой сервер не примет. Легаси-форма
/// без `type` сюда не попадает.
bool dnsServerMissingAddress(Map<String, dynamic> server) {
  final type = server['type'];
  if (type is! String || !_kAddressDnsServerTypes.contains(type)) return false;
  final address = server['server'];
  return address is! String || address.trim().isEmpty;
}

/// §555 — источник набора правил по его `type` (remote — `url`, local —
/// `path`, inline — ключ `rules` со списком, в т.ч. пустым). Возвращает недостающее поле или null, если
/// источник на месте. Тип не распознан — `url/path`.
String? ruleSetMissingSource(Map<String, dynamic> rs) {
  bool has(String k) {
    final v = rs[k];
    if (v is String) return v.trim().isNotEmpty;
    if (v is List) return v.isNotEmpty;
    return v != null;
  }

  return switch (rs['type']) {
    'remote' => has('url') ? null : 'url',
    'local' => has('path') ? null : 'path',
    // Источник inline-набора — сам ключ `rules` со списком; пустой список
    // ядро принимает, это не «нет источника».
    'inline' => rs['rules'] is List ? null : 'rules',
    _ => 'url/path',
  };
}

/// §555 — фрагмент выпал гейтом валидности после Dropped-каскада: код
/// `template_fragment_dropped {owner, kind, reason}` в накопитель сборки.
/// Фрагмент, целиком снятый `#if`/`#enable` автора, сюда не приходит.
void reportFragmentDropped(String owner, String kind, String reason) =>
    reportTemplateWarning(templateWarnFragmentDropped,
        {'owner': owner, 'kind': kind, 'reason': reason});

/// §571 — имена списков полей-условий в `registry/allowlists.json`
/// (контракт 1.1.81, TEMPLATE_LANG §5.1).
const _kRouteRuleConditions = 'route_rule_conditions';
const _kDnsRuleConditions = 'dns_rule_conditions';

/// §571/§104 — в правиле после Dropped-каскада осталось хоть одно поле-условие
/// из списка реестра [list]. Правило без условий матчило бы весь трафик
/// (все запросы), поэтому выпадает; `action` в списки не входит.
///
/// Значение-условие считается, если оно не `null` и не пустой список (ядро
/// пустой список условием не считает). Список объектов — под-правила
/// логического правила (контракт 1.1.107, TEMPLATE_LANG §5.1): условие есть,
/// только если оно есть у КАЖДОГО из них (по тому же списку, рекурсивно, при
/// `and` и `or` одинаково) — под-правило без условий делает «без условий» всё
/// правило (у `or` оно ловило бы весь трафик, у `and` молча ослабляло бы
/// условие). Прежняя норма §571 («хоть у одного») заменена. Реестр не загружен или списка нет —
/// гейт не срабатывает (правило остаётся как написано), как у Go
/// `hasRuleCondition`.
bool hasRuleCondition(Map<String, dynamic> rule, String list) {
  final conds = ContractRegistry.I.allowlistValues(list);
  if (conds == null || conds.isEmpty) return true;
  return _hasCondition(rule, conds);
}

bool _hasCondition(Map<dynamic, dynamic> rule, Set<String> conds) {
  for (final e in rule.entries) {
    if (!conds.contains(e.key)) continue;
    final v = e.value;
    // §588 — нулевое значение JSON (`null`, `""`, `[]`, `{}`, `false`, `0`)
    // условием не считается (TEMPLATE_LANG §5.1, контракт 1.1.82).
    if (isZeroJsonValue(v)) continue;
    if (v is List) {
      final subRules = v.whereType<Map>().toList();
      if (subRules.isEmpty) return true;
      if (subRules.every((m) => _hasCondition(m, conds))) return true;
      return false;
    }
    return true;
  }
  return false;
}

/// §104 (контракт 1.1.101/1.1.107, TEMPLATE_LANG §5.1) — ссылки `rule_set`
/// правила и его под-правил (`type: logical`, `rules`, на любой глубине)
/// против живых тегов ([isLive]).
///
/// - висячие ВСЕ ссылки правила или любого под-правила → `null`: выпадает
///   всё правило (ссылку не снимаем с сохранением остальных полей);
/// - висячее имя рядом с живыми убирается из списка (форма списка
///   сохраняется);
/// - ссылок нет / все живые → [rule] как есть (тот же объект).
///
/// [self] = false — ссылки верхнего уровня не трогать (у вызывающего свой
/// гейт), только под-правила.
Map<String, dynamic>? cleanRuleSetRefsDeep(
    Map<String, dynamic> rule, bool Function(String) isLive,
    {bool self = true}) {
  var out = rule;
  if (self) {
    final ref = rule['rule_set'];
    if (ref is String) {
      if (ref.isNotEmpty && !isLive(ref)) return null;
    } else if (ref is List) {
      final refs = ref.whereType<String>().where((r) => r.isNotEmpty).toList();
      if (refs.isNotEmpty) {
        final present = refs.where(isLive).toList();
        if (present.isEmpty) return null;
        if (present.length != ref.length) out = {...out, 'rule_set': present};
      }
    }
  }
  final subs = rule['rules'];
  if (rule['type'] == 'logical' && subs is List) {
    final next = <dynamic>[];
    var changed = false;
    for (final s in subs) {
      if (s is! Map) {
        next.add(s);
        continue;
      }
      final m = s is Map<String, dynamic> ? s : Map<String, dynamic>.from(s);
      final c = cleanRuleSetRefsDeep(m, isLive);
      if (c == null) return null;
      if (!identical(c, s)) changed = true;
      next.add(c);
    }
    if (changed) out = {...out, 'rules': next};
  }
  return out;
}

/// §588 — подстановка списка правил пресета с признаком «ссылка без
/// значения» на каждое правило (контракт 1.1.100, TEMPLATE_LANG §5.1).
///
/// Обход поэлементный, но каждый элемент идёт через тот же List-обход, что и
/// массив целиком (`[элемент]`): array-element `#if` и сплайс работают как
/// раньше (§246), а элементы массива `_walkList` и так обходит независимо.
/// Признак ставится на всё, что дал исходный элемент.
List<({Map<String, dynamic> rule, bool emptyRef})> substituteRulesTracked(
  List<dynamic> rules,
  Map<String, dynamic> vars, {
  VarResolver? extra,
}) {
  final out = <({Map<String, dynamic> rule, bool emptyRef})>[];
  for (final r in rules) {
    final before = templateEmptyRefCount;
    final walked =
        substituteVars(<dynamic>[deepCopyJson(r)], vars, extra: extra);
    final emptyRef = templateEmptyRefCount != before;
    for (final item in (walked is List ? walked : const [])) {
      if (item is Map<String, dynamic>) {
        out.add((rule: item, emptyRef: emptyRef));
      }
    }
  }
  return out;
}

/// §588 — гейт «правило без условий» (контракт 1.1.100): условия снял сбой
/// (хоть одна ссылка без значения) → выпадение с `template_fragment_dropped`
/// и `false`; так написал автор → `template_rule_unconditional` и `true`
/// (правило идёт в конфиг). Правило с условием → `true` без кода.
bool _unconditionalGate(Map<String, dynamic> rule, bool emptyRef,
    {required String list, required String owner, required String kind}) {
  if (hasRuleCondition(rule, list)) return true;
  if (emptyRef) {
    reportFragmentDropped(owner, kind, 'rule_set');
    return false;
  }
  reportTemplateWarning(
      templateWarnRuleUnconditional, {'owner': owner, 'kind': kind});
  return true;
}

/// Результат merge всех preset-фрагментов от разных CustomRule'ов.
class BundleMerge {
  final List<Map<String, dynamic>> dnsServers;
  final List<Map<String, dynamic>> dnsRules;
  final List<Map<String, dynamic>> ruleSets;
  final List<Map<String, dynamic>> routingRules;
  final List<String> warnings;

  const BundleMerge({
    this.dnsServers = const [],
    this.dnsRules = const [],
    this.ruleSets = const [],
    this.routingRules = const [],
    this.warnings = const [],
  });
}

/// Pure-function expansion (spec §033).
///
/// Берёт `CustomRule(kind: preset)` + найденный по `presetId`
/// `SelectableRule`, возвращает подготовленные `PresetFragments`.
///
/// Алгоритм:
/// 1. Для каждой `preset.vars[i]` резолвим значение:
///    - есть в `rule.varsValues[name]` и не пустое → берём.
///    - иначе `required=true` → `defaultValue` (пустой → broken preset, warn).
///    - иначе `required=false` → `null` (при подстановке ключи с unresolved
///      `@var` удаляются из родительского Map).
/// 2. Deep-copy и substitute `@var` в `rule_set` / `dns_rules` / `rule` /
///    `dns_servers` через [substituteVars].
/// 3. Фильтр `dns_servers`: пресет БЕЗ var'а `dns_server` (§354 — сервер
///    зашит литералом в правилах) эмитит ВСЕ объявленные; пресет С var'ом —
///    только выбранный (`dns_server == null` → пустой список). §354: если
///    выбранный — группа (§312), вместе с ней едут её члены (одноуровнево),
///    иначе группа приедет пустой → EmptyDnsGroup (fatal).
/// 4. Если `detour == 'direct-out'` в DNS-сервере — удаляем ключ (direct
///    не требует detour).
/// 5. Валидация критичных полей — если после substitute у `rule` нет
///    `outbound`/`action`, у DNS-правила нет ни `server`, ни serverless
///    `action` (§253), у DNS-сервера нет `tag` → фрагмент отбрасывается.
/// `srsPaths` — mapping `rule_set.tag → local .srs path` для remote-rule_set'ов
/// пресета (pre-resolved через `RuleSetDownloader.cachedPathForPreset`).
/// Если pre-resolved path есть, `type: "remote"` в фрагменте заменяется на
/// `{type: "local", path: <cached>}` — sing-box ничего не качает сам
/// (spec §011 compliance). Если path нет, remote-rule_set пропускается +
/// warning: правило не активно до первого download'а через UI (spec §033,
/// task 011).
///
/// §643 (контракт 1.1.119, TEMPLATE_LANG §6.5–§6.7) — пресет с обходом узлов:
///
/// - `for_each_node` — тело повторяется для каждого узла из [nodes] (порядок
///   конфига), у которого `#filter` истинен; узел виден телу как `@node`
///   ([presetNodeResolver]). Фрагменты повторов склеиваются подряд. Нет
///   подходящих узлов — пресет пуст. Теги такого пресета не неймспейсятся:
///   их уникальность даёт тег узла (`@{node}-dns`), а ссылки пользователя на
///   `<тег>-dns` остаются рабочими.
/// - `for_each_node_do` — обход ради сбора значений в переменные пресета
///   ([collectNodeLoopValues]); тело раскрывается один раз с итоговыми
///   значениями, без `@node`, теги в неймспейсе пресета, как у обычного.
PresetFragments expandPreset(
  CustomRulePreset rule,
  SelectableRule preset, {
  Map<String, String> srsPaths = const {},
  Map<String, String> globalVars = const {},
  List<PresetNode> nodes = const [],
}) {
  final loop = preset.nodeLoop;
  if (loop == null) {
    return _expandPresetBody(rule, preset,
        srsPaths: srsPaths, globalVars: globalVars);
  }
  if (loop.isNodeDo) {
    final collected =
        collectNodeLoopValues(rule, preset, nodes, globalVars: globalVars);
    if (collected.error != null) {
      return PresetFragments(warnings: [collected.error!]);
    }
    return _expandPresetBody(rule, preset,
        srsPaths: srsPaths,
        globalVars: globalVars,
        varsOverride: collected.values);
  }
  final resolvedVars = presetVarsMap(rule, preset, globalVars: globalVars);
  if (resolvedVars.error != null) {
    return PresetFragments(warnings: [resolvedVars.error!]);
  }
  final parts = <PresetFragments>[
    for (final node in _loopMatches(loop, nodes, resolvedVars.vars))
      _expandPresetBody(rule, preset,
          srsPaths: srsPaths,
          globalVars: globalVars,
          nodeVars: presetNodeResolver(node),
          namespace: false),
  ];
  return PresetFragments(
    dnsServers: [for (final p in parts) ...p.dnsServers],
    dnsRules: [for (final p in parts) ...p.dnsRules],
    ruleSets: [for (final p in parts) ...p.ruleSets],
    routingRules: [for (final p in parts) ...p.routingRules],
    // Одна и та же строка от каждого повтора — одна запись.
    warnings: {for (final p in parts) ...p.warnings}.toList(),
  );
}

/// §643 — узлы, которые обслуживает пресет с `for_each_node`: `#filter`
/// истинен. Порядок — порядок [nodes]. Пресет без обхода, с
/// `for_each_node_do` (тело одно, узлам не принадлежит) или с ошибкой
/// переменных — пусто. Та же выборка, что у [expandPreset]: экраны маршрутов
/// и DNS показывают по ней, какие узлы обслуживает пресет.
List<PresetNode> presetForEachNodes(
  CustomRulePreset rule,
  SelectableRule preset,
  List<PresetNode> nodes, {
  Map<String, String> globalVars = const {},
}) {
  final loop = preset.nodeLoop;
  if (loop == null || !loop.isNode) return const [];
  final resolvedVars = presetVarsMap(rule, preset, globalVars: globalVars);
  if (resolvedVars.error != null) return const [];
  return _loopMatches(loop, nodes, resolvedVars.vars).toList();
}

/// §643 — обход пресета (любого вида) принимает узел [node]: `#filter`
/// истинен при значениях переменных пресета по умолчанию. Пресет без обхода
/// — false. Экран узла решает по этому видимость `Skip Tailscale presets`.
bool presetLoopAcceptsNode(
  SelectableRule preset,
  PresetNode node, {
  Map<String, String> globalVars = const {},
}) {
  final loop = preset.nodeLoop;
  if (loop == null) return false;
  final vars = presetVarsMap(
    CustomRulePreset(name: preset.label, presetId: preset.presetId),
    preset,
    globalVars: globalVars,
  ).vars;
  return _loopMatches(loop, [node], vars).isNotEmpty;
}

/// Резолвер имён обхода на узле [node]: имена узла (§6.6), затем словарь
/// переменных пресета [varsMap] (значение null — объявлена без значения).
VarResolver _loopResolver(PresetNode node, Map<String, dynamic> varsMap) {
  final nodeVars = presetNodeResolver(node);
  return (name) {
    final v = nodeVars(name);
    if (v != null) return v;
    if (!varsMap.containsKey(name)) return null;
    return varsMap[name] ?? Dropped.instance;
  };
}

Iterable<PresetNode> _loopMatches(
  PresetNodeLoop loop,
  List<PresetNode> nodes,
  Map<String, dynamic> varsMap, {
  bool hops = false,
}) sync* {
  final filter = loop.filter;
  // Задача 772 — клон фильтра один на обход, а не на каждый узел: `evalCond`
  // условие только читает. Клон нужен ради формы: он приводит карты к
  // `Map<String, dynamic>`, которую ждёт `evalCond`. `late` — клон
  // снимается лишь при первом узле, как и раньше.
  late final cond = deepCloneJson(filter);
  for (final node in nodes) {
    if (node.hop && !hops) continue;
    if (filter != null && !evalCond(cond, _loopResolver(node, varsMap))) {
      continue;
    }
    yield node;
  }
}

/// §643 (§6.7.3) — сбор `for_each_node_do`: значения переменных из `#do`
/// пресета [preset] на время сборки, по шагам нормы:
///
/// 1. база — значение записи ([CustomRulePreset.varsValues]), при его
///    отсутствии `default_value`; у `wizard_ui: internal` — только
///    `default_value`; при `unique` база без дублей ([presetVarsMap]);
/// 2. обход узлов с `#filter`;
/// 3. `#append` на каждом прошедшем узле: правая часть вычисляется как
///    вставка `#tpl` (имена узла, затем переменные пресета); пустое значение
///    — узел пропускается молча, дедупа нет;
/// 4. `#final`: `#unique` → `#sort` (байтовый, по возрастанию) → `#limit`;
/// 5. `unique` объявления.
///
/// [values] — имя → итоговый список (`text_list` в форме JSON-массива); в
/// запись ничего не пишется. [error] — ошибка переменных пресета (как у
/// [presetVarsMap]).
({Map<String, dynamic> values, String? error}) collectNodeLoopValues(
  CustomRulePreset rule,
  SelectableRule preset,
  List<PresetNode> nodes, {
  Map<String, String> globalVars = const {},
}) {
  final loop = preset.nodeLoop;
  if (loop == null || !loop.isNodeDo) return (values: const {}, error: null);
  final resolved = presetVarsMap(rule, preset,
      globalVars: globalVars, collected: loop.collect.keys.toSet());
  if (resolved.error != null) {
    return (values: const {}, error: resolved.error);
  }
  final varsMap = resolved.vars;
  final lists = <String, List<String>>{
    for (final name in loop.collect.keys)
      name: switch (varsMap[name]) {
        final String s => splitTextList(s),
        final List<dynamic> l => [for (final e in l) '$e'],
        _ => <String>[],
      },
  };
  for (final node in _loopMatches(loop, nodes, varsMap, hops: true)) {
    final resolve = _loopResolver(node, varsMap);
    for (final e in loop.collect.entries) {
      final rhs = _doOperationRhs(e.value, resolve);
      if (rhs == null) continue; // §656 — `#if` без ветки: узел пропущен
      final v = _appendValue(rhs, resolve);
      if (v != null) lists[e.key]!.add(v);
    }
  }
  final declByName = {for (final v in preset.vars) v.name: v};
  for (final e in lists.entries) {
    var list = e.value;
    final fin = loop.finals[e.key];
    if (fin != null) {
      if (fin.unique) list = _uniqueOrdered(list);
      if (fin.sort) list.sort(); // compareTo — по code units, байтовый
      final limit = fin.limit;
      if (limit != null && list.length > limit) list = list.sublist(0, limit);
    }
    if (declByName[e.key]?.unique ?? false) list = _uniqueOrdered(list);
    lists[e.key] = list;
  }
  return (values: lists, error: null);
}

/// §656 (контракт 1.1.125, §6.7.1) — правая часть операции `#do` на узле.
/// Обычная операция — её `#append`; операция под `#if…` — условие на
/// пространстве узла выбирает ветку-глагол (map-spread: `{}` при лжи без
/// `E` — null, узел пропущен молча). Ветки разобраны на загрузке.
Object? _doOperationRhs(Object op, VarResolver resolve) {
  if (op is! PresetDoIf) return op;
  final (taken, branch) =
      selectIfBranch(op.form, resolve, key: op.ifKey);
  if (!taken || branch is! Map) return null;
  final rhs = branch['#append'];
  if (rhs is String) return rhs;
  if (rhs is Map) return Map<String, dynamic>.from(rhs);
  return null;
}

/// Правая часть `#append` на узле: строка `"@имя"` ≡ вставка `@{имя}`,
/// `{"#tpl": …}` — как есть (§4.8). Пустое значение (нет пути, null, `""`,
/// объект, список) — null: узел пропускается.
String? _appendValue(Object rhs, VarResolver resolve) {
  final Map<String, dynamic> tpl;
  if (rhs is String) {
    tpl = {tplKey: rhs.startsWith('@') ? '@{${rhs.substring(1)}}' : rhs};
  } else if (rhs is Map) {
    tpl = Map<String, dynamic>.from(rhs);
  } else {
    return null;
  }
  final v = evalTpl(tpl, resolve);
  return (v is String && v.isNotEmpty) ? v : null;
}

List<String> _uniqueOrdered(List<String> list) {
  final seen = <String>{};
  return [
    for (final s in list)
      if (seen.add(s)) s,
  ];
}

/// §578/§656 — узел конфига для обхода: финальный тег, тело записи в
/// конфиге и поля записи (TEMPLATE_LANG §6.6) — у узла подписки записи нет,
/// все `false`.
class PresetNode {
  const PresetNode({
    required this.tag,
    required this.body,
    this.skipTailscalePresets = false,
    this.allowLocal = false,
    this.allowLan = false,
    this.allowGateway = false,
    this.ownRoutes = false,
    this.hop = false,
  });

  /// Звено родной цепочки другого узла. Участвует только в сборе
  /// `for_each_node_do` (защита входящих): маршрутов и имён пресеты на звено
  /// не заводят.
  final bool hop;

  final String tag;
  final Map<String, dynamic> body;

  /// `skip_tailscale_presets` (бывший `skip_presets`, контракт 1.1.126).
  final bool skipTailscalePresets;

  /// `allow_local` / `allow_lan` / `allow_gateway` (контракт 1.1.126).
  final bool allowLocal;
  final bool allowLan;
  final bool allowGateway;

  /// `own_routes` (пресет `tunnel-routes`).
  final bool ownRoutes;

  /// Поле записи по имени из [kPresetNodeRecordFields]; иное — null.
  bool? recordField(String name) => switch (name) {
        'skip_tailscale_presets' => skipTailscalePresets,
        'allow_local' => allowLocal,
        'allow_lan' => allowLan,
        'allow_gateway' => allowGateway,
        'own_routes' => ownRoutes,
        _ => null,
      };
}

/// §578/§656 — поля записи узла, видимые пресету. Перечень закрытый,
/// расширяется контрактом.
const Set<String> kPresetNodeRecordFields = kPresetNodeRecordFieldNames;

/// §578/§643 — резолвер имён узла (имя фиксировано, §6.6):
/// - `@node` — финальный тег;
/// - `@node.<поле записи>` — поле из [kPresetNodeRecordFields];
/// - `@node.body.<путь>` — поле тела, путь через точку.
///
/// Отсутствующее или пустое поле — [Dropped] (в условии ложь, в теле ключ
/// или элемент снимается). Имя вне неймспейса узла — null (решает словарь
/// переменных пресета).
VarResolver presetNodeResolver(PresetNode node) {
  const as = PresetNodeLoop.nodeName;
  const prefix = '$as.';
  return (String name) {
    if (name == as) return node.tag;
    if (!name.startsWith(prefix)) return null;
    final field = name.substring(prefix.length);
    final record = node.recordField(field);
    if (record != null) return record;
    if (!field.startsWith('body.')) return Dropped.instance;
    Object? cur = node.body;
    for (final part in field.substring('body.'.length).split('.')) {
      if (cur is! Map || !cur.containsKey(part)) return Dropped.instance;
      cur = cur[part];
    }
    if (cur == null) return Dropped.instance;
    if (cur is String && cur.isEmpty) return Dropped.instance;
    // Задача 772 — скаляр клон не меняет (JSON-круг строки, целого, булева
    // и конечного дробного даёт равное значение того же типа); клонируются
    // только карты и списки.
    if (cur is String || cur is bool || cur is int) return cur;
    if (cur is double && cur.isFinite) return cur;
    return deepCloneJson(cur);
  };
}

/// [varsOverride] (§643) — значения, собранные `for_each_node_do`: поверх
/// словаря переменных пресета, только на время этой сборки.
PresetFragments _expandPresetBody(
  CustomRulePreset rule,
  SelectableRule preset, {
  Map<String, String> srsPaths = const {},
  Map<String, String> globalVars = const {},
  VarResolver? nodeVars,
  bool namespace = true,
  Map<String, dynamic> varsOverride = const {},
}) {
  final warnings = <String>[];

  // §534 — словарь переменных собирает [presetVarsMap]: тот же, по которому
  // путь скачивания/UI (`isRuleSetEnabledFor`) решает гейт наборов.
  final resolvedVars = presetVarsMap(rule, preset,
      globalVars: globalVars, collected: varsOverride.keys.toSet());
  final varsError = resolvedVars.error;
  if (varsError != null) {
    warnings.add(varsError);
    return PresetFragments(warnings: warnings);
  }
  final varsMap = varsOverride.isEmpty
      ? resolvedVars.vars
      : {...resolvedVars.vars, ...varsOverride};

  final expandedRuleSets = <Map<String, dynamic>>[];
  for (final rs in preset.ruleSets) {
    // SPEC 107: гейт фрагмента — #enable (канон) либо легаси
    // `enabled: "@var"` (§045). Отсутствие обоих = always-on.
    if (!fragmentGateSatisfied(rs, varsMap, extra: nodeVars)) continue;

    final copy = deepCopyJson(rs);
    final result = substituteVars(copy, varsMap, extra: nodeVars);
    if (result is! Map<String, dynamic>) continue;
    if (result['tag'] is! String) continue;
    // §555 — набор без источника по `type` не выпадает молча.
    final missingSource = ruleSetMissingSource(result);
    if (missingSource != null) {
      reportFragmentDropped(preset.presetId, 'route.rule_set', missingSource);
      continue;
    }
    // Служебные ключи гейта — прочь из результата. ВАЖНО: `enabled` снимается
    // ТОЛЬКО в строковой форме "@var" (наша мета-конвенция). Булев `enabled`
    // — настоящее поле sing-box (`tls.enabled`, `cache_file.enabled`), его
    // удаление меняло бы конфиг (ловушка SPEC 107 §11.2).
    stripFragmentGateKeys(result);

    // Remote rule_set — заменяем на local через кэш (spec §011 compliance,
    // task 011). Без path → skip + warning: правило будет частично рабочим
    // (routing rule зарегистрируется, но rule_set не матчит).
    if (result['type'] == 'remote') {
      final tag = result['tag'] as String;
      final url = result['url'];
      final localPath = srsPaths[tag];
      if (localPath == null) {
        warnings.add(
          'preset "${preset.presetId}": remote rule_set "$tag" skipped — '
          'no cached file (download first)',
        );
        continue;
      }
      // Сохраняем tag/format/description, заменяем источник на local file.
      result
        ..['type'] = 'local'
        ..remove('url')
        ..remove('download_detour')
        ..remove('update_interval')
        ..['path'] = localPath;
      // §757 (§181 п. 1) — без явного `format` — по расширению ссылки
      // (`.json` — `source`, иначе `binary`).
      if (result['format'] is! String) {
        result['format'] = ruleSetFormatOf(url is String ? url : '');
      }
    }
    expandedRuleSets.add(result);
  }

  final expandedTags = {
    for (final rs in expandedRuleSets) rs['tag'] as String,
  };

  // §253: DNS-правила — тот же array-walk, что у route-правил §246 ниже
  // (array-element `#if` force_ipv4-гейта AAAA-правила ru-direct: false без
  // else → элемент выпадает из массива).
  final dnsRules = <Map<String, dynamic>>[];
  {
    // §588 — поэлементно, с признаком «ссылка без значения» на правило.
    for (final t in substituteRulesTracked(preset.dnsRules, varsMap,
        extra: nodeVars)) {
      final result = t.rule;
      // §588 — правило целиком снято ложным `#if` (map-spread): выключил
      // автор, не деградация — без кода (паритет с Go `len(m) == 0`).
      if (result.isEmpty) continue;
      // Валидность элемента: `server` (route-семантика) ИЛИ serverless
      // action из закрытого списка. Ни того ни другого (optional-var
      // выпал / кривой шаблон / опечатка в action) → drop silently
      // (§033 — прежний гейт `server is String` для single-формы).
      final action = result['action'];
      final serverless =
          action is String && _kServerlessDnsActions.contains(action);
      if (result['server'] is! String && !serverless) {
        reportFragmentDropped(preset.presetId, 'dns.rules', 'server/action');
        continue;
      }

      // Dangling-rule_set guard — паритет с route-правилами (§011/§045):
      // DNS-правило со ссылкой на незарегистрированный tag уронило бы ядро
      // на старте (у legacy single-формы guard'а не было — повезло, что
      // ru-direct ссылается только на inline-set'ы).
      // §104 (контракт 1.1.107) — ссылки `rule_set` под-правил логического
      // правила: висячие все у любого под-правила (набор не объявлен или
      // remote `.srs` не скачан) → выпадает всё правило; висячее имя рядом
      // с живыми убирается.
      {
        final deep = cleanRuleSetRefsDeep(result, expandedTags.contains,
            self: false);
        if (deep == null) {
          reportFragmentDropped(preset.presetId, 'dns.rules', 'rule_set');
          continue;
        }
        if (!identical(deep, result)) result['rules'] = deep['rules'];
      }
      final refTag = result['rule_set'];
      if (refTag is String && refTag.isNotEmpty) {
        if (!expandedTags.contains(refTag)) {
          // §570 — одна запись: код (подсказка про скачивание — строка набора
          // правил выше, «no cached file»), без второй строки.
          reportFragmentDropped(preset.presetId, 'dns.rules', 'rule_set');
          continue;
        }
      } else if (refTag is List) {
        final present = refTag
            .whereType<String>()
            .where(expandedTags.contains)
            .toList();
        if (present.isEmpty) {
          // §570 — одна запись: код (подсказка про скачивание — строка набора
          // правил выше, «no cached file»), без второй строки.
          reportFragmentDropped(preset.presetId, 'dns.rules', 'rule_set');
          continue;
        }
        result['rule_set'] = present.length == 1 ? present.first : present;
      } else if (refTag != null) {
        // §219-паритет с route-правилами: невалидная форма (пустая String,
        // int/bool/Map из кривого шаблона) → снимаем ссылку, правило живёт
        // (деградация вместо fatal «rule-set not found» у ядра).
        result.remove('rule_set');
        warnings.add(
          'preset "${preset.presetId}": DNS rule rule_set has invalid '
          'value (${refTag.runtimeType}) — reference dropped',
        );
      }
      // §571/§588 — ни одного поля-условия (реестр, dns_rule_conditions):
      // правило перехватывало бы все запросы. Сбой (ссылка без значения) →
      // выпадает; так написал автор → в конфиг с предупреждением.
      if (!_unconditionalGate(result, t.emptyRef,
          list: _kDnsRuleConditions,
          owner: preset.presetId,
          kind: 'dns.rules')) {
        continue;
      }
      dnsRules.add(result);
    }
  }

  final routingRules = <Map<String, dynamic>>[];
  {
    // §246: substitute гоняется по массиву ЦЕЛИКОМ — array-element `#if`
    // (гейт `{"and": ["@force_ipv4"]}` у resolve-правила ru-direct/ru-inside)
    // живёт в обходе List: false без else → элемент выпадает (Dropped).
    // Поэлементный substitute сломал бы гейт — standalone-Map `#if`
    // мержится map-spread'ом (false → пустой Map), а не выпадает.
    // <dynamic>: if_engine._walkList мутирует список in-place через
    // addAll(List<dynamic>) — типизированный List<Map> тут упадёт на cast.
    //
    // §588 — поэлементно ([substituteRulesTracked]): каждый элемент идёт тем
    // же List-обходом, семантика `#if` элемента прежняя.
    for (final t in substituteRulesTracked(preset.rules, varsMap,
        extra: nodeVars)) {
      final result = t.rule;
      // §588 — правило целиком снято ложным `#if` (map-spread): без кода.
      if (result.isEmpty) continue;
      if (result['outbound'] is! String && result['action'] is! String) {
        // После substitute нет ни outbound, ни action (optional-var
        // выпал / кривой шаблон) → элемент выпадает с кодом (§033, §555).
        reportFragmentDropped(preset.presetId, 'route.rules', 'outbound/action');
        continue;
      }

      // §246: промежуточные правила (resolve/sniff/route-options) не
      // роутят — outbound-override и reject-backstop к ним не применяются
      // (override заменил бы `action: resolve` на outbound юзера и убил
      // семантику). Их присутствие в конфиге решает `#if`-гейт шаблона
      // (ru-direct/ru-inside: resolve эмитится по bool-var `@force_ipv4`).
      final isIntermediate = _kIntermediateActions.contains(result['action']);
      if (!isIntermediate) {
        // Universal outbound override через `varsValues['outbound']` —
        // юзер всегда может заменить template-решение любым Направлением
        // (reject → direct, direct → vpn-1, reject → vpn-2, и в обратную
        // сторону). Template-форма (`action: reject`, hardcoded outbound,
        // `@outbound`-placeholder) рассматривается как default; override
        // бьёт её полностью.
        //
        // `varsValues['outbound']` проверяется здесь, а не пропускается
        // через `substituteVars`, потому что preset может не иметь `@outbound`
        // substitution (см. Block Ads: `rule: {rule_set, action: reject}`
        // без `vars`) — но override юзера всё равно должен применяться.
        //
        // Семантика:
        // - override пустой/отсутствует → template-решение as is
        // - override == "reject" → `action: reject`, `outbound` убирается
        //   (sing-box не принимает `outbound: "reject"` — это не tag'а)
        // - override == любой другой tag → `outbound: <tag>`, `action` убирается
        final override = rule.varsValues['outbound'];
        if (override != null && override.isNotEmpty) {
          result.remove('action');
          result.remove('outbound');
          if (override == 'reject') {
            result['action'] = 'reject';
          } else {
            result['outbound'] = override;
          }
        }

        // ⚠ reject→action normalization — БЕЗУСЛОВНЫЙ backstop, НЕ удалять.
        //
        // `reject` в sing-box — это `action`, а НЕ outbound-tag. Правило
        // `{outbound: "reject"}` валидатор реджектит как dangling ref
        // (`DanglingOutboundRef`, validator.dart) → fatal → ядро не стартует.
        //
        // Override-ветка выше конвертит reject только когда юзер ЯВНО выбрал
        // его в OutboundPicker (`varsValues['outbound']` проставлен). Но `reject`
        // может прийти и template-дефолтом: пресет `unknown-traffic` имеет
        // `rule.outbound: "@outbound"` + var.default_value: "reject". Если юзер
        // просто включил пресет и не трогал пикер — ключа в `varsValues` нет,
        // override == null, ветка выше пропускается, а substitute уже подставил
        // `@outbound` → "reject" в `result['outbound']`. Без этого backstop'а
        // литерал `outbound: "reject"` уезжал в route.rules → fatal у юзеров
        // (см. §033 unknown-traffic). Поэтому нормализуем ФИНАЛЬНЫЙ результат
        // независимо от того, override это или дефолт.
        //
        // Это инвариант билдера (контракт sing-box reject=action), а НЕ забота
        // автора шаблона — поэтому фикс здесь, а не `#if` в wizard_template.json.
        if (result['outbound'] == 'reject') {
          result.remove('outbound');
          result['action'] = 'reject';
        } else if (result['outbound'] == 'drop') {
          // §656 (TEMPLATE_LANG §6.5.2) — второй сентинел переменной
          // `outbound`: `drop` ≡ `action: reject` + `method: drop`.
          result.remove('outbound');
          result['action'] = 'reject';
          result['method'] = 'drop';
        }
      }

      // Dangling-rule_set guard (§011 + §045): если ссылка на tag, которого
      // нет в expandedRuleSets — drop правила целиком (или выкинуть его из
      // массива). Иначе sing-box упадёт: `rule-set not found: <tag>`.
      // §246: guard поэлементный — битый элемент дропается, остальные живут.
      //
      // Поддерживаются обе формы: String (один tag) и List<String> (массив,
      // OR-семантика sing-box'а). Из массива выживший один tag даунгрейдим
      // до String — идиоматичнее.
      // §104 (контракт 1.1.107) — ссылки `rule_set` под-правил логического
      // правила: висячие все у любого под-правила (набор не объявлен или
      // remote `.srs` не скачан) → выпадает всё правило; висячее имя рядом
      // с живыми убирается.
      {
        final deep = cleanRuleSetRefsDeep(result, expandedTags.contains,
            self: false);
        if (deep == null) {
          reportFragmentDropped(preset.presetId, 'route.rules', 'rule_set');
          continue;
        }
        if (!identical(deep, result)) result['rules'] = deep['rules'];
      }
      final refTag = result['rule_set'];
      if (refTag is String && refTag.isNotEmpty) {
        if (!expandedTags.contains(refTag)) {
          // §570 — одна запись: код (подсказка про скачивание — строка набора
          // правил выше, «no cached file»), без второй строки.
          reportFragmentDropped(preset.presetId, 'route.rules', 'rule_set');
          continue;
        }
      } else if (refTag is List) {
        final present = refTag
            .whereType<String>()
            .where(expandedTags.contains)
            .toList();
        if (present.isEmpty) {
          // §570 — одна запись: код (подсказка про скачивание — строка набора
          // правил выше, «no cached file»), без второй строки.
          reportFragmentDropped(preset.presetId, 'route.rules', 'rule_set');
          continue;
        }
        // Один остался → даунгрейд до string. >1 → оставляем массив.
        result['rule_set'] = present.length == 1 ? present.first : present;
      } else if (refTag != null) {
        // §219 — refTag не null, но и не валидная форма: пустая String либо
        // непредусмотренный тип (int/bool/Map из кривого шаблона). Раньше
        // молча проходило как валидное правило; теперь — drop + warning
        // (деградация вместо fatal, ср. §172/§217).
        result.remove('rule_set');
        warnings.add(
          'preset "${preset.presetId}": routing rule rule_set has invalid '
          'value (${refTag.runtimeType}) — reference dropped',
        );
      }
      // Без `rule_set` правило матчит по другим полям (domain/protocol/
      // port/…). §571/§588 — если не осталось ни одного поля-условия (реестр,
      // route_rule_conditions), правило матчит весь трафик: сбой (ссылка без
      // значения) → выпадает; так написал автор → в конфиг с предупреждением.
      if (!_unconditionalGate(result, t.emptyRef,
          list: _kRouteRuleConditions,
          owner: preset.presetId,
          kind: 'route.rules')) {
        continue;
      }
      routingRules.add(result);
    }
  }

  // Какие из `preset.dns_servers` эмитим.
  //
  // Пресет БЕЗ var'а `dns_server` (§354: ru-direct — группа зашита литералом
  // в правилах) → эмитим ВСЕ объявленные: выбирать нечего, а недоэмиссия
  // оставила бы правило со ссылкой в пустоту.
  //
  // Пресет С var'ом (fakeip и пр.) → только выбранный (контракт §033). Если
  // выбранный — ГРУППА (§312), вместе с ней едут её члены: без них группа
  // приедет пустой (эмиссионный фильтр §312 выкинет их как unknown, дальше
  // validator упрётся в EmptyDnsGroup — fatal до старта ядра). Одноуровнево:
  // вложенных групп в шаблоне нет, а ядро вложенность разворачивает само.
  final hasDnsServerVar = preset.vars.any((v) => v.name == 'dns_server');
  final selectedDns = varsMap['dns_server'] as String?;
  Set<String>? wanted; // null = без фильтра (эмитим все)
  if (hasDnsServerVar) {
    wanted = {};
    if (selectedDns != null && selectedDns.isNotEmpty) {
      wanted.add(selectedDns);
      for (final s in preset.dnsServers) {
        if (s['tag'] != selectedDns) continue;
        if (s['type'] != 'group') break;
        for (final m in (s['servers'] as List<dynamic>? ?? const [])) {
          if (m is String && m.isNotEmpty) wanted.add(m);
        }
        break;
      }
    }
  }

  // Порядок как в шаблоне (группа объявлена перед членами); дедуп по тегу
  // делает mergeFragments.
  final dnsServers = <Map<String, dynamic>>[];
  for (final s in preset.dnsServers) {
    if (wanted != null && !wanted.contains(s['tag'])) continue;
    final copy = deepCopyJson(s);
    final result = substituteVars(copy, varsMap, extra: nodeVars);
    if (result is! Map<String, dynamic>) continue;
    if (result['tag'] is! String) continue;
    // §555 — адресный сервер без адреса ядро не примет: выпадает с кодом,
    // правила на него отсеет фильтр эмитированных тегов (dns_rules).
    if (dnsServerMissingAddress(result)) {
      reportFragmentDropped(preset.presetId, 'dns.servers', 'server');
      continue;
    }
    normalizeDnsDetour(result);
    dnsServers.add(result);
  }

  final fragments = PresetFragments(
    dnsServers: dnsServers,
    dnsRules: dnsRules,
    ruleSets: expandedRuleSets,
    routingRules: routingRules,
    warnings: warnings,
  );
  return namespace
      ? namespacePresetTags(preset.presetId, fragments)
      : fragments;
}

/// §103 C7 (D-012) — неймспейс тегов пресета: `<preset_id>:<tag>`.
///
/// Без префикса два пресета с одинаковым локальным тегом (`dns-ru`, `geoip`)
/// сталкиваются, и побеждает первый — второй молча теряет свой сервер.
/// Прежний дедуп first-wins сообщал о столкновении warning'ом, но решить его
/// пользователь не мог: теги задаёт автор шаблона, а не он.
///
/// Префиксуются только теги, ОБЪЯВЛЕННЫЕ внутри этого пресета, и ссылки на
/// них. Ссылка на чужой тег (общий rule_set, Направление, `direct-out`) остаётся
/// нетронутой — иначе правило начнёт указывать в никуда.
PresetFragments namespacePresetTags(String presetId, PresetFragments f) {
  if (presetId.isEmpty) return f;

  final localDnsTags = <String>{
    for (final s in f.dnsServers)
      if (s['tag'] is String) s['tag'] as String,
  };
  final localRuleSetTags = <String>{
    for (final rs in f.ruleSets)
      if (rs['tag'] is String) rs['tag'] as String,
  };
  if (localDnsTags.isEmpty && localRuleSetTags.isEmpty) return f;

  String qualify(String tag) => '$presetId:$tag';

  Object? mapRef(Object? value, Set<String> local) {
    if (value is String) return local.contains(value) ? qualify(value) : value;
    if (value is List) {
      return [
        for (final v in value)
          (v is String && local.contains(v)) ? qualify(v) : v,
      ];
    }
    return value;
  }

  final dnsServers = [
    for (final s in f.dnsServers)
      {
        ...s,
        'tag': qualify(s['tag'] as String),
        // Группа DNS ссылается на своих членов по тегу — те тоже
        // переименованы.
        if (s['servers'] != null) 'servers': mapRef(s['servers'], localDnsTags),
      },
  ];

  final ruleSets = [
    for (final rs in f.ruleSets) {...rs, 'tag': qualify(rs['tag'] as String)},
  ];

  // §104 — ссылки `rule_set` под-правил логического правила (любая
  // глубина) префиксуются так же, как ссылки верхнего уровня.
  Object? mapSubRules(Object? rules) {
    if (rules is! List) return rules;
    return [
      for (final s in rules)
        if (s is Map)
          {
            ...s,
            if (s['rule_set'] != null)
              'rule_set': mapRef(s['rule_set'], localRuleSetTags),
            if (s['rules'] != null) 'rules': mapSubRules(s['rules']),
          }
        else
          s,
    ];
  }

  final dnsRules = [
    for (final r in f.dnsRules)
      {
        ...r,
        if (r['type'] == 'logical' && r['rules'] != null)
          'rules': mapSubRules(r['rules']),
        if (r['server'] != null) 'server': mapRef(r['server'], localDnsTags),
        if (r['rule_set'] != null)
          'rule_set': mapRef(r['rule_set'], localRuleSetTags),
      },
  ];

  final routingRules = [
    for (final r in f.routingRules)
      {
        ...r,
        if (r['type'] == 'logical' && r['rules'] != null)
          'rules': mapSubRules(r['rules']),
        if (r['rule_set'] != null)
          'rule_set': mapRef(r['rule_set'], localRuleSetTags),
        // Route-правило с `action: resolve` несёт `server` — ссылку на
        // DNS-сервер, объявленный этим же пресетом. Без префикса она станет
        // битой: sing-box check такое пропускает, а в рантайме резолв
        // молча уходит не туда.
        if (r['server'] != null) 'server': mapRef(r['server'], localDnsTags),
      },
  ];

  return PresetFragments(
    dnsServers: dnsServers,
    dnsRules: dnsRules,
    ruleSets: ruleSets,
    routingRules: routingRules,
    warnings: f.warnings,
  );
}

/// Merge нескольких `PresetFragments` в финальные коллекции по правилам
/// spec §033:
/// - DNS-серверы и rule-sets дедуплицируются по `tag`: identical → silent
///   skip, non-identical под одним tag → first-wins + warning.
/// - DNS-rules и routing-rules append'ятся без дедупа (их order matters).
/// - Порядок определяется порядком входного списка (детерминированно).
BundleMerge mergeFragments(List<PresetFragments> all) {
  final dnsServers = <Map<String, dynamic>>[];
  final dnsServerByTag = <String, Map<String, dynamic>>{};
  final ruleSets = <Map<String, dynamic>>[];
  final ruleSetByTag = <String, Map<String, dynamic>>{};
  final dnsRules = <Map<String, dynamic>>[];
  final routingRules = <Map<String, dynamic>>[];
  final warnings = <String>[];

  for (final f in all) {
    warnings.addAll(f.warnings);

    for (final s in f.dnsServers) {
      final tag = s['tag'];
      if (tag is! String) {
        dnsServers.add(s);
        continue;
      }
      final existing = dnsServerByTag[tag];
      if (existing == null) {
        dnsServerByTag[tag] = s;
        dnsServers.add(s);
      } else if (!deepEqualsJson(existing, s)) {
        warnings.add('dns server "$tag" skipped: conflicts with earlier preset');
      }
    }

    for (final rs in f.ruleSets) {
      final tag = rs['tag'];
      if (tag is! String) {
        ruleSets.add(rs);
        continue;
      }
      final existing = ruleSetByTag[tag];
      if (existing == null) {
        ruleSetByTag[tag] = rs;
        ruleSets.add(rs);
      } else if (!deepEqualsJson(existing, rs)) {
        warnings.add('rule_set "$tag" skipped: conflicts with earlier preset');
      }
    }

    dnsRules.addAll(f.dnsRules); // §253: порядок внутри пресета сохранён
    routingRules.addAll(f.routingRules); // §246: порядок внутри пресета сохранён
  }

  return BundleMerge(
    dnsServers: dnsServers,
    dnsRules: dnsRules,
    ruleSets: ruleSets,
    routingRules: routingRules,
    warnings: warnings,
  );
}

/// §117: нормализация `detour` у DNS-сервера. Удаляет ключ когда
/// `direct-out` / пустая строка — direct не требует detour (решение №2:
/// «нет detour» = и дефолт, и fallback).
///
/// §441 (SPEC 129 Н10) — `detour` на тег, которого нет в [knownOutbounds]
/// (Направление исчезло из конфига, неотрезолвленный `@placeholder`),
/// ключ НЕ снимает: снятый ключ молча пускал запросы сервера напрямую, мимо
/// выбранного маршрута. Возвращает этот тег — сервер выбрасывает вызывающий
/// ([resolveDnsServersBodies]). `null` — висячей ссылки нет.
///
/// Не-String detour не трогаем — невалидную форму поймает sing-box check.
String? normalizeDnsDetour(
  Map<String, dynamic> server, {
  Set<String>? knownOutbounds,
}) {
  // §319 — у DNS-ГРУППЫ detour'а нет по определению: своего транспорта у неё
  // не бывает, запросы несут участники (каждый со своим detour). Ядро
  // принимает у `type: group` ровно {servers, mode, error_ttl, win_ttl}
  // (kernel SPEC 033) и падает на лишнем ключе — «start» отваливался с
  // ошибкой, стоило выбрать не-direct Направление. Чистим ЗДЕСЬ, а не только в
  // форме: у пострадавших ключ уже лежит в storage, и без этого конфиг
  // оставался бы битым до ручного захода в редактор.
  if (server['type'] == 'group') {
    server.remove('detour');
    return null;
  }
  // §435 — у DNS-сервера `tailscale` транспорт задаёт `endpoint` (узел
  // tailnet), поля `detour` у типа нет: лишний ключ роняет ядро на старте.
  // §699 — у `hosts` dial-полей нет вовсе (ответ локальный): то же самое.
  if (server['type'] == 'tailscale' || server['type'] == 'hosts') {
    server.remove('detour');
    return null;
  }
  final detour = server['detour'];
  if (detour is! String) return null;
  if (detour.isEmpty || detour == kDirectOutboundTag) {
    server.remove('detour');
    return null;
  }
  if (knownOutbounds != null && !knownOutbounds.contains(detour)) {
    return detour;
  }
  return null;
}

/// Рекурсивная подстановка `@var` + `#if` в JSON-фрагменте пресета.
///
/// §120: делегирует общему [walk]-движку ([if_engine.dart]) — тот же `#if`,
/// что и в config (единый механизм, не два параллельных). Контракт preset-нод
/// (отличается от build_config): значения в `vars` уже типизированы (приходят
/// из `WizardVar`-резолва пресета выше), а `null` для known-имени = optional-var
/// §033 → ключ/элемент выпадает.
///
/// Правила резолвера:
/// - `@name`, имя в `vars`, значение non-null → подставить значение;
/// - `@name`, имя в `vars`, значение null → [Dropped] (родитель удаляет);
/// - `@name`, имени нет в `vars` → оставить плейсхолдер (legacy/section-var);
/// - не-`@` строка → как есть.
///
/// §578 — [extra] (имена узла `for_each_node`) спрашивается первым; null от него —
/// имя не его, решает [vars].
dynamic substituteVars(
  dynamic obj,
  Map<String, dynamic> vars, {
  VarResolver? extra,
}) {
  return walk(obj, (name) {
    final own = extra?.call(name);
    if (own != null) return own;
    if (!vars.containsKey(name)) return null; // unknown → keep placeholder
    final v = vars[name];
    if (v == null) return Dropped.instance; // optional-var §033 → drop
    return v;
  });
}



/// §534 — единый словарь переменных пресета: по нему и сборка
/// ([expandPreset]), и гейт наборов на пути скачивания/UI
/// (`isRuleSetEnabledFor` в `models/preset_rule_set.dart`). Одна сборка
/// словаря — одна семантика гейта; до §534 путь скачивания разбирал `@var`
/// сам и расходился с билдером.
///
/// Порядок и источники значений (spec §033, §264, §265):
/// 1. Обычные vars пресета: `rule.varsValues[name]` — явный выбор юзера
///    (пустая строка = «explicit none» → `null`, фрагменты с `@name`
///    выпадают); ключа нет → `default_value`; пустой дефолт → `null`.
/// 2. Ref-vars (§265): значение не в `varsValues`, а в глобальном userVars —
///    `globalVars[v.ref]`; пустое/отсутствующее → `null`.
/// 3. `globalVars` как fallback (§264): глобальные плейсхолдеры, не
///    объявленные среди `preset.vars` (напр. `@vpn_mode`), без перетирания
///    переменных пресета.
///
/// Required-var без значения (пустой явный выбор или пустой дефолт) →
/// `error` с тем же текстом, что [expandPreset] пишет в warnings; первая
/// такая ошибка побеждает. Словарь при этом всё равно собирается целиком
/// (у сломанной переменной — `null`): [expandPreset] на ошибке ничего не
/// выпускает и словарём не пользуется, а гейт пути скачивания вычисляется на
/// частичном словаре.
///
/// §643 (D-132): у `wizard_ui: internal` значение записи игнорируется —
/// база только `default_value`; у `text_list` с `unique` значение без
/// дублей. [collected] — имена, которые пишет `#do` обхода: пустая база у
/// них ошибкой required не считается (значение даст сбор).
({Map<String, dynamic> vars, String? error}) presetVarsMap(
  CustomRulePreset rule,
  SelectableRule preset, {
  Map<String, String> globalVars = const {},
  Set<String> collected = const {},
}) {
  final varsMap = <String, dynamic>{};
  String? error;
  for (final v in preset.vars) {
    // §265 — ref-var: значение НЕ в rule.varsValues (оно в глобальном
    // userVars) — подмешивается вторым проходом ниже из globalVars.
    if (v.isRef) continue;
    // §643 — переменная только для сборки: запись не читается.
    if (v.isInternal || collected.contains(v.name)) {
      final base = v.isInternal ? v.defaultValue : _presetVarBase(rule, v);
      varsMap[v.name] = base.isEmpty ? null : applyVarUnique(v, base);
      continue;
    }
    // Семантика (spec §033):
    // - varsValues содержит ключ → юзер явно выбрал значение (включая "")
    //     - непустое → используется
    //     - пустое → "explicit none" (только для optional; required валидация
    //       не даст дойти сюда через UI)
    // - varsValues НЕ содержит ключ → юзер не трогал → применяется
    //   `default_value` (если пустой + required → error; пустой + optional
    //   → null = фрагменты с `@name` dropped)
    final hasExplicit = rule.varsValues.containsKey(v.name);
    final explicit = rule.varsValues[v.name];
    if (hasExplicit) {
      if (explicit == null || explicit.isEmpty) {
        if (v.required) {
          error ??=
              'preset "${preset.presetId}": required var "${v.name}" set to empty';
        }
        varsMap[v.name] = null;
      } else {
        varsMap[v.name] = applyVarUnique(v, explicit);
      }
    } else if (v.defaultValue.isNotEmpty) {
      varsMap[v.name] = applyVarUnique(v, v.defaultValue);
    } else {
      if (v.required) {
        error ??= 'preset "${preset.presetId}": required var "${v.name}" unset';
      }
      varsMap[v.name] = null;
    }
  }

  // §265 — ref-vars: подмешиваем значение из глобального userVars по имени
  // (globalVars) в локальный varsMap, чтобы `@<ref>` в правилах пресета
  // резолвился глобальным значением (напр. `@resolve_enabled` в гейте
  // route-resolve — её же ставит пресет FakeIP). Пустое/отсутствующее →
  // null (фрагмент с `@ref` выпадет, как optional-var).
  for (final v in preset.vars) {
    if (!v.isRef) continue;
    final gv = globalVars[v.ref];
    varsMap[v.name] = (gv != null && gv.isNotEmpty) ? gv : null;
  }

  // §264 — глобальные vars как FALLBACK: правила пресета могут содержать
  // глобальные плейсхолдеры, не объявленные среди preset.vars — прежде всего
  // `@vpn_mode` в `#if`-гейте inbound (`tun-in`/`mixed-in`). Раньше эти правила
  // жили в `config.route.rules` (глобальный substitute, где vpn_mode есть);
  // переехав в пресет traffic-processing (§264), они потеряли бы доступ →
  // `#if @vpn_mode` не резолвится → inbound[] пустеет. Подмешиваем globalVars,
  // НЕ перетирая локальные preset-vars (putIfAbsent).
  for (final e in globalVars.entries) {
    varsMap.putIfAbsent(e.key, () => e.value);
  }
  return (vars: varsMap, error: error);
}

/// §643 — база пользовательской переменной сбора: значение записи (в т.ч.
/// явное пустое), при его отсутствии `default_value`.
String _presetVarBase(CustomRulePreset rule, WizardVar v) =>
    rule.varsValues.containsKey(v.name)
        ? (rule.varsValues[v.name] ?? '')
        : v.defaultValue;

/// SPEC 107 — гейт фрагмента пресета: `#enable` (канон) плюс легаси
/// `enabled: "@var"` (§045). Оба присутствуют → and.
///
/// Значения подставляются перед вычислением: тело фрагмента может ссылаться
/// на переменные пресета, которых нет в глобальном резолвере.
bool fragmentGateSatisfied(
  Map<String, dynamic> fragment,
  Map<String, dynamic> varsMap, {
  VarResolver? extra,
}) {
  final legacy = fragment['enabled'];
  if (legacy is String) {
    final substituted = substituteVars(legacy, varsMap, extra: extra);
    if (substituted is! String || substituted.trim().toLowerCase() != 'true') {
      return false;
    }
  } else if (legacy is bool && !legacy) {
    // Булев `false` у rule_set — исторически «выключено» (не поле sing-box:
    // у rule_set такого поля нет).
    return false;
  }

  final gate = fragment[enableKey];
  if (gate == null) return true;
  Object? resolve(String name) {
    final own = extra?.call(name);
    if (own != null) return own;
    final v = varsMap[name];
    if (v == null) return null;
    return v is String ? coerceVarValue(v, _gateVarType(v)) : v;
  }

  return evalCond(gate, resolve);
}

/// Тип для коэрции значения в гейте: варианты пресета приезжают плоскими
/// строками, объявления типов на этом пути нет. "true"/"false" трактуем как
/// bool, остальное — текст (равенство сравнивает строки как есть).
String _gateVarType(String raw) {
  final t = raw.trim().toLowerCase();
  return (t == 'true' || t == 'false') ? 'bool' : 'text';
}

/// Убирает служебные ключи гейта с ВЕРХНЕГО уровня фрагмента.
///
/// На верхнем уровне rule_set-фрагмента `enabled` — всегда наша
/// мета-конвенция (§045): у sing-box такого поля у rule_set нет, обе формы
/// (строка "@var" и bool) снимаются.
///
/// ВЛОЖЕННЫЕ объекты не трогаем: там `enabled` — настоящее поле sing-box
/// (`tls.enabled`, `cache_file.enabled`), и его удаление меняло бы конфиг
/// (ловушка SPEC 107 §11.2). Поэтому удаление точечное, а не обходом дерева.
void stripFragmentGateKeys(Map<String, dynamic> fragment) {
  fragment.remove(enableKey);
  fragment.remove('enabled');
}
