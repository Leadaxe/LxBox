import '../json_clone.dart';

/// §771 — владелец записи `route.rules` / `dns.rules`: id правила вкладки
/// Rules, которое её выпустило. Метка висит на самом объекте записи (по
/// идентичности), поэтому переживает снятия и перестройки списков, которые
/// переносят те же объекты; копия записи метку теряет — шаг, делающий копию,
/// переносит метку сам.
final Expando<String> ruleOwner = Expando<String>('ruleOwner');

/// §771 — одна запись итогового списка правил: кто её выпустил, тип записи
/// (`default` / `logical`, как `Type` у `GetRules` ядра) и глагол действия
/// (`route`, `reject`, `sniff`… — то, что ядро пишет в `Action` до скобки).
class RuleOrigin {
  const RuleOrigin({this.owner, required this.type, required this.verb});

  /// id правила вкладки Rules; `null` — запись без владельца (миксин,
  /// DNS Settings, служебная запись сборки).
  final String? owner;
  final String type;
  final String verb;

  Map<String, dynamic> toJson() => {
        if (owner != null) 'owner': owner,
        'type': type,
        'verb': verb,
      };

  factory RuleOrigin.fromJson(Map<String, dynamic> m) => RuleOrigin(
        owner: m['owner'] as String?,
        type: '${m['type'] ?? ''}',
        verb: '${m['verb'] ?? ''}',
      );

  /// Тип и глагол записи конфига — в той же форме, что у ядра.
  factory RuleOrigin.ofRule(Map<String, dynamic> rule, {String? owner}) =>
      RuleOrigin(
        owner: owner,
        type: rule['type'] == 'logical' ? 'logical' : 'default',
        verb: switch (rule['action']) {
          final String a when a.isNotEmpty => a,
          // Без action: route-правило с outbound и DNS-правило с server.
          _ => 'route',
        },
      );
}

/// §771 — карта «индекс записи в итоговом конфиге → её происхождение» для
/// `route.rules` и `dns.rules`. Строится в конце сборки; по ней вкладка Rules
/// раскладывает счётчики ядра (`GetRules`: `Index`, `MatchCount`) по своим
/// правилам.
class RuleOrigins {
  const RuleOrigins({this.route = const [], this.dns = const []});

  final List<RuleOrigin> route;
  final List<RuleOrigin> dns;

  Map<String, dynamic> toJson() => {
        'route': [for (final o in route) o.toJson()],
        'dns': [for (final o in dns) o.toJson()],
      };

  factory RuleOrigins.fromJson(Map<String, dynamic> m) => RuleOrigins(
        route: _list(m['route']),
        dns: _list(m['dns']),
      );

  static List<RuleOrigin> _list(Object? raw) => [
        if (raw is List)
          for (final e in raw)
            if (e is Map) RuleOrigin.fromJson(Map<String, dynamic>.from(e)),
      ];

  /// Карта по итоговому [config]. [before] — конфиг до миксинов: миксины
  /// работают по глубокой копии, меток в [config] нет. Тогда списки
  /// выравниваются по порядку глубоким сравнением: запись, совпавшая с
  /// записью [before], получает её владельца, вставленная миксином — без
  /// владельца.
  factory RuleOrigins.of(Map<String, dynamic> config,
          {Map<String, dynamic>? before}) =>
      RuleOrigins(
        route: _origins(_rules(config, 'route'),
            before == null ? null : _rules(before, 'route')),
        dns: _origins(
            _rules(config, 'dns'), before == null ? null : _rules(before, 'dns')),
      );

  static List<Map<String, dynamic>> _rules(
      Map<String, dynamic> config, String section) {
    final s = config[section];
    final rules = s is Map ? s['rules'] : null;
    return [
      if (rules is List)
        for (final r in rules)
          if (r is Map<String, dynamic>) r,
    ];
  }

  static List<RuleOrigin> _origins(
      List<Map<String, dynamic>> rules, List<Map<String, dynamic>>? before) {
    if (before == null) {
      return [for (final r in rules) RuleOrigin.ofRule(r, owner: ruleOwner[r])];
    }
    final out = <RuleOrigin>[];
    var from = 0;
    for (final r in rules) {
      String? owner;
      for (var k = from; k < before.length; k++) {
        if (deepEqualsJson(before[k], r)) {
          owner = ruleOwner[before[k]];
          from = k + 1;
          break;
        }
      }
      out.add(RuleOrigin.ofRule(r, owner: owner));
    }
    return out;
  }
}
