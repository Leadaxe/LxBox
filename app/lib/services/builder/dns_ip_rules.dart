import '../rule_set_contents.dart';
import 'rule_origins.dart' show ruleOwner;

/// 692 — IP-адресам не место в правилах DNS (решение владельца 25.12.2026):
/// правило DNS работает по доменам, адреса из списка или из самого правила на
/// выбор DNS не влияют, правило из одних адресов в конфиг не идёт.

/// Имя записи вкладки DNS на объекте её правила — для строк предупреждений
/// (у правил вкладки Rules имя берётся по [ruleOwner]).
final Expando<String> dnsEntryName = Expando<String>('dnsEntryName');

const _kDomainKeys = [
  'domain', 'domain_suffix', 'domain_keyword', 'domain_regex', //
];

bool _isSet(Object? v) =>
    v != null &&
    v != false &&
    v != 0 &&
    v != '' &&
    !(v is List && v.isEmpty) &&
    !(v is Map && v.isEmpty);

bool _isLogical(Map<dynamic, dynamic> r) => r['type'] == 'logical';

List<String> _tags(Object? v) => switch (v) {
      final String s when s.isNotEmpty => [s],
      final List<dynamic> l => [...l.whereType<String>()],
      _ => const [],
    };

/// Обычные правила внутри [rules], включая вложенные в логические.
Iterable<Map<dynamic, dynamic>> _leaves(Object? rules) sync* {
  if (rules is! List) return;
  for (final r in rules) {
    if (r is! Map) continue;
    if (_isLogical(r)) {
      yield* _leaves(r['rules']);
    } else {
      yield r;
    }
  }
}

Object? _dnsRules(Map<String, dynamic> config) {
  final dns = config['dns'];
  return dns is Map ? dns['rules'] : null;
}

/// Теги наборов, на которые ссылаются DNS-правила [rules].
Set<String> dnsRuleSetTags(Object? rules) =>
    {for (final r in _leaves(rules)) ..._tags(r['rule_set'])};

/// Состав наборов, на которые ссылаются DNS-правила [config].
Future<Map<String, RuleSetContents>> dnsRuleSetContents(
    Map<String, dynamic> config) {
  final route = config['route'];
  return ruleSetContentsByTag(route is Map ? route['rule_set'] : null,
      dnsRuleSetTags(_dnsRules(config)));
}

/// Ядро перестаёт сверять ответ DNS с адресами, если хоть одно правило несёт
/// такое условие или действие (`dns/router.go`,
/// `defaultRuleDisablesLegacyDNSMode`, `dnsRuleActionDisablesLegacyDNSMode`).
/// Тогда `strategy`, `ip_cidr` и т. п. в DNS-правилах — ошибка запуска.
bool dnsRulesDisableAddressFilter(Object? rules,
    [Map<String, RuleSetContents> sets = const {}]) {
  if (rules is! List) return false;
  bool byAction(Map<dynamic, dynamic> r) =>
      const {'evaluate', 'respond'}.contains(r['action']) ||
      _isSet(r['race']) ||
      _isSet(r['speculative']) ||
      _isSet(r['disable_optimistic_cache']);
  return rules.whereType<Map<dynamic, dynamic>>().any(byAction) ||
      _leaves(rules).any((r) =>
          const [
            'query_type', 'ip_version', 'match_response', 'response_rcode', //
            'response_answer', 'response_ns', 'response_extra',
          ].any((k) => k == 'response_rcode' ? r[k] != null : _isSet(r[k])) ||
          _tags(r['rule_set']).any((t) => sets[t]?.hasQueryType ?? false));
}

/// DNS-правило [rule] без условий по IP-адресам: `ip_cidr`, `ip_is_private`,
/// `rule_set_ip_cidr_accept_empty` и ссылки на наборы из одних адресов.
/// Менять нечего — тот же объект; после снятия не осталось ни одного условия
/// по домену — `null`: без условия правило перехватило бы чужие запросы.
///
/// Не трогаются: правило с `match_response` (сверка с ответом записана
/// явно), набор с `rule_set_ip_cidr_match_source` (адрес клиента, а не сайта)
/// и `ip_accept_any` (адресов не называет). Последние два при
/// [filterDisabled] ядро не загрузит — тогда снимаются и они.
Map<String, dynamic>? withoutDnsIpMatch(
  Map<String, dynamic> rule,
  Map<String, RuleSetContents> sets, {
  bool filterDisabled = false,
}) {
  if (_isLogical(rule)) {
    final nested = rule['rules'];
    if (nested is! List) return rule;
    var changed = false;
    var lost = false;
    final kept = <Object?>[];
    for (final r in nested) {
      final next = r is Map<String, dynamic>
          ? withoutDnsIpMatch(r, sets, filterDisabled: filterDisabled)
          : r;
      if (!identical(next, r)) changed = true;
      if (next == null) {
        lost = true;
      } else {
        kept.add(next);
      }
    }
    if (!changed) return rule;
    if (kept.isEmpty) return null;
    // `and` без снятой части стало бы шире: остаться может, только если его
    // держит домен. `or` без части — уже.
    if (lost && rule['mode'] != 'or' && !_leaves(kept).any(_hasDomain)) {
      return null;
    }
    return {...rule, 'rules': kept};
  }

  if (_isSet(rule['match_response'])) return rule;
  final drop = <String>{
    for (final k in const ['ip_cidr', 'ip_is_private'])
      if (_isSet(rule[k])) k,
    if (filterDisabled && _isSet(rule['ip_accept_any'])) 'ip_accept_any',
  };
  final tags = _tags(rule['rule_set']);
  final bySource =
      _isSet(rule['rule_set_ip_cidr_match_source']) && !filterDisabled;
  final left = [
    for (final t in tags)
      if (bySource || !(sets[t]?.ipOnly ?? false)) t,
  ];
  final addressLost = drop.isNotEmpty || left.length != tags.length;
  if (_isSet(rule['rule_set_ip_cidr_accept_empty'])) {
    drop.add('rule_set_ip_cidr_accept_empty');
  }
  if (!addressLost && drop.isEmpty) return rule;
  final out = {
    for (final e in rule.entries)
      if (!drop.contains(e.key)) e.key: e.value,
  };
  if (left.length != tags.length) {
    if (left.isEmpty) {
      out.remove('rule_set');
    } else {
      out['rule_set'] = left;
    }
  }
  return addressLost && !_hasDomain(out) ? null : out;
}

bool _hasDomain(Map<dynamic, dynamic> r) =>
    _kDomainKeys.any((k) => _isSet(r[k])) || _isSet(r['rule_set']);

/// Снимает IP-адреса с `dns.rules` конфига ([withoutDnsIpMatch]). Сами записи
/// пользователя не меняются. Ответ — строки предупреждений.
List<String> dropDnsIpMatches(
  Map<String, dynamic> config,
  Map<String, RuleSetContents> sets, {
  Map<String, String> ruleNames = const {},
}) {
  final rules = _dnsRules(config);
  if (rules is! List) return const [];
  final filterDisabled = dnsRulesDisableAddressFilter(rules, sets);
  final out = <String>{}; // у правила бывает несколько DNS-записей
  final kept = <dynamic>[];
  var changed = false;
  for (final (i, rule) in rules.indexed) {
    if (rule is! Map<String, dynamic>) {
      kept.add(rule);
      continue;
    }
    final next = withoutDnsIpMatch(rule, sets, filterDisabled: filterDisabled);
    if (identical(next, rule)) {
      kept.add(rule);
      continue;
    }
    changed = true;
    final name = ruleNames[ruleOwner[rule]] ?? dnsEntryName[rule] ?? '';
    final label = 'DNS rule ${name.isEmpty ? '#$i' : '"$name"'}';
    if (next == null) {
      out.add('$label left out: it has only IP addresses, they do not suit '
          'DNS.');
      continue;
    }
    ruleOwner[next] = ruleOwner[rule];
    dnsEntryName[next] = dnsEntryName[rule];
    kept.add(next);
    out.add('$label: IP address conditions removed, they do not suit DNS. '
        'The rule works by its domains.');
  }
  if (changed) (config['dns'] as Map)['rules'] = kept;
  return out.toList();
}

/// Правило, которое ни с чем не совпадает: `query_type` в нём выключает в ядре
/// сверку ответов DNS с адресами из наборов.
const Map<String, dynamic> kDnsAddressFilterOffRule = {
  'domain': ['dns-mode.invalid'],
  'query_type': ['TXT'],
  'action': 'reject',
};

/// Нужно ли дописать [kDnsAddressFilterOffRule]: DNS-правило ссылается на набор
/// с доменами и адресами, а сверку ничто не выключает. Без сверки адреса
/// набора ядро не смотрит, домены работают как раньше.
///
/// Не дописывается, если с ним ядро не загрузило бы другое правило: своя
/// `strategy`, условие по адресам ответа, набор из одних адресов или с
/// неизвестным составом. Проверяется конфиг после миксинов.
bool needsDnsAddressFilterOff(
    Map<String, dynamic> config, Map<String, RuleSetContents> sets) {
  final rules = _dnsRules(config);
  if (rules is! List || dnsRulesDisableAddressFilter(rules, sets)) return false;
  final leaves = _leaves(rules).toList();
  final mixed = leaves.any((r) =>
      !_isSet(r['rule_set_ip_cidr_match_source']) &&
      _tags(r['rule_set']).any((t) => sets[t]?.mixed ?? false));
  if (!mixed) return false;
  final strategy = rules.any(
      (r) => r is Map && _isSet(r['strategy']) && r['strategy'] != 'as_is');
  return !strategy &&
      !leaves.any((r) =>
          const [
            'ip_cidr', 'ip_is_private', 'ip_accept_any', //
            'rule_set_ip_cidr_accept_empty',
          ].any((k) => _isSet(r[k])) ||
          _tags(r['rule_set']).any((t) => sets[t]?.ipOnly ?? true));
}

/// Дописывает [kDnsAddressFilterOffRule] последним: индексы правил не едут.
void addDnsAddressFilterOff(Map<String, dynamic> config) {
  final dns = config['dns'];
  if (dns is! Map) return;
  dns['rules'] = <dynamic>[
    ...?(dns['rules'] as List?),
    Map<String, dynamic>.of(kDnsAddressFilterOffRule),
  ];
}
