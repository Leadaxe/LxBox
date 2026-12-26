import 'dart:convert';

import 'net_target.dart';

/// Задача 822 — подходит ли адрес под правила набора. Набор читает ядро
/// (`Libbox.inspectRuleSet` с большим пределом), здесь только сверка его
/// ответа; своего разбора `.srs` нет.

/// Сколько значений каждого списка просить у ядра: больше — ответ в десятки
/// мегабайт рядом с работающим туннелем.
const kRuleSetSearchLimit = 200000;

enum RuleSetVerdict {
  no,

  /// Подходит.
  yes,

  /// Адрес подходит, но у правила есть и другие условия (порт, протокол,
  /// программа).
  conditional,

  /// Набор пришёл не целиком, в пришедшем адреса нет.
  tooLarge,
}

/// Поля группы «адрес назначения»: хватает одного совпадения.
const _addressKeys = {
  'domain',
  'domain_suffix',
  'domain_keyword',
  'domain_regex',
  'ip_cidr',
  'adguard_domain',
};

Iterable<String> _values(Object? v) => switch (v) {
      final List l => l.map((e) => '$e'),
      null => const [],
      _ => ['$v'],
    };

/// Ответ `inspectRuleSet` (или тело набора `{"rules": […]}`) → вердикт по
/// каждому из [targets].
List<RuleSetVerdict> matchRuleSetJsonAll(String json, List<NetTarget> targets) {
  final m = jsonDecode(json);
  final tree = m is Map ? m['tree'] ?? m : null;
  if (tree is! Map) throw const FormatException('not a rule set');
  return [
    for (final t in targets)
      _any([
        for (final r in tree['rules'] as List? ?? const [])
          if (r is Map) ?_rule(r, t),
        if (tree.containsKey('rules_total')) RuleSetVerdict.tooLarge,
      ]),
  ];
}

/// ИЛИ: «да», затем «не целиком» (среди непришедшего может быть «да»).
RuleSetVerdict _any(Iterable<RuleSetVerdict> all) {
  for (final v in const [
    RuleSetVerdict.yes,
    RuleSetVerdict.tooLarge,
    RuleSetVerdict.conditional,
  ]) {
    if (all.contains(v)) return v;
  }
  return RuleSetVerdict.no;
}

/// И: «нет» решает всё.
RuleSetVerdict _all(Iterable<RuleSetVerdict> all) {
  for (final v in const [
    RuleSetVerdict.no,
    RuleSetVerdict.tooLarge,
    RuleSetVerdict.conditional,
  ]) {
    if (all.contains(v)) return v;
  }
  return RuleSetVerdict.yes;
}

RuleSetVerdict _not(RuleSetVerdict v) => switch (v) {
      RuleSetVerdict.yes => RuleSetVerdict.no,
      RuleSetVerdict.no => RuleSetVerdict.yes,
      _ => v,
    };

/// `null` — об адресе в правиле нет ничего, даже внутри: оно о программах, порте
/// или сети и на «есть ли там сайт» не отвечает. [flipped] — над правилом
/// нечётное число `invert`.
RuleSetVerdict? _rule(Map rule, NetTarget target, {bool flipped = false}) {
  final invert = rule['invert'] == true;
  final RuleSetVerdict v;
  if (rule['type'] == 'logical') {
    final inner = flipped != invert;
    final subs = <RuleSetVerdict>[];
    var others = false;
    for (final r in rule['rules'] as List? ?? const []) {
      if (r is! Map) continue;
      final sub = _rule(r, target, flipped: inner);
      sub == null ? others = true : subs.add(sub);
    }
    if (rule.containsKey('rules_total')) subs.add(RuleSetVerdict.tooLarge);
    if (subs.isEmpty) return null;
    if (rule['mode'] == 'or') {
      // «Программа ИЛИ сайт»: чужой сайт тут не лежит, а «не (программа ИЛИ
      // сайт)» для него зависит от программы.
      final any = _any(subs);
      v = others && inner && any == RuleSetVerdict.no
          ? RuleSetVerdict.conditional
          : any;
    } else {
      v = _all([...subs, if (others) RuleSetVerdict.conditional]);
    }
  } else {
    final about = <RuleSetVerdict>[];
    var others = false;
    for (final e in rule.entries) {
      final key = '${e.key}';
      if (_addressKeys.contains(key)) {
        about.add(_address(key, e.value, target)
            ? RuleSetVerdict.yes
            : rule.containsKey('${key}_total')
                ? RuleSetVerdict.tooLarge
                : RuleSetVerdict.no);
      } else if (key != 'type' && key != 'invert' && !key.endsWith('_total')) {
        others = true;
      }
    }
    if (about.isEmpty) return null;
    v = _all([
      _any(about),
      if (others) RuleSetVerdict.conditional,
    ]);
  }
  return invert ? _not(v) : v;
}

bool _address(String key, Object? value, NetTarget target) {
  final ip = target.ip;
  if (key == 'ip_cidr') {
    return ip != null && _values(value).any((c) => ipInCidr(ip, c));
  }
  if (ip != null) return false;
  final d = target.value;
  return switch (key) {
    'domain' => _values(value).contains(d),
    'domain_suffix' => _values(value).any((s) => _suffix(d, s)),
    'domain_keyword' => _values(value).any(d.contains),
    'domain_regex' => _values(value).any((s) => _regex(d, s)),
    'adguard_domain' => _values(value).any((s) => _adguard(d, s)),
    _ => false,
  };
}

/// `.example.com` — только поддомены, `example.com` — и сам домен.
bool _suffix(String d, String s) =>
    s.startsWith('.') ? d.endsWith(s) : d == s || d.endsWith('.$s');

bool _regex(String d, String source) {
  try {
    // Флаг в начале — запись Go, у Dart это параметр.
    final insensitive = source.startsWith('(?i)');
    return RegExp(insensitive ? source.substring(4) : source,
            caseSensitive: !insensitive)
        .hasMatch(d);
  } on FormatException {
    return false;
  }
}

/// Строка в записи ядра: `||example.com^`, `|example.com^`, `*` — любой текст.
bool _adguard(String d, String line) {
  var s = line;
  final suffix = s.startsWith('||');
  final start = !suffix && s.startsWith('|');
  if (suffix) s = s.substring(2);
  if (start) s = s.substring(1);
  final end = s.endsWith('^');
  if (end) s = s.substring(0, s.length - 1);
  final body = s.split('*').map(RegExp.escape).join('.*');
  return RegExp('${suffix ? r'(?:^|\.)' : start ? '^' : ''}$body${end ? r'$' : ''}')
      .hasMatch(d);
}
