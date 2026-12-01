part of '../post_steps.dart';

/// §784 — правило маршрутизации, снятое сборкой: его цель (`outbound`) не
/// записана в конфиг. [rule] — имя правила вкладки Rules (или «Route rule
/// #N», если записи не выпускало правило вкладки), [target] — пропавшая
/// цель.
class DroppedRuleTarget {
  const DroppedRuleTarget({required this.rule, required this.target});

  final String rule;
  final String target;

  @override
  bool operator ==(Object other) =>
      other is DroppedRuleTarget &&
      other.rule == rule &&
      other.target == target;

  @override
  int get hashCode => Object.hash(rule, target);

  @override
  String toString() => 'DroppedRuleTarget($rule → $target)';
}

/// §784 — DNS-сервер, выпавший из конфига: его `detour` ([detour]) не
/// записан в конфиг (вторая линия fail-closed, §441). [server] — тег сервера.
class DroppedDnsDetour {
  const DroppedDnsDetour({required this.server, required this.detour});

  final String server;
  final String detour;

  @override
  bool operator ==(Object other) =>
      other is DroppedDnsDetour &&
      other.server == server &&
      other.detour == detour;

  @override
  int get hashCode => Object.hash(server, detour);

  @override
  String toString() => 'DroppedDnsDetour($server → $detour)';
}

/// §784 — страховка сборки: запись `route.rules` с `outbound` на тег, которого
/// нет в `outbounds[]`/`endpoints[]` конфига, снимается. Ядро отвергает такую
/// ссылку и не стартует с конфигом целиком, а валидатор (`validateConfig`,
/// `DanglingOutboundRef`) остановил бы всю сборку: VPN оставался на старом
/// конфиге, и новые настройки не применялись.
///
/// Висячая цель достижима мимо пикеров: правило из сырого JSON на
/// несуществующее Направление, пресет с переменной `outbound` на удалённое
/// Направление, правило, пережившее удаление цели. Хранилище не трогается —
/// вернётся цель, вернётся и правило.
///
/// Предикат и множество живых тегов — ровно те, что у валидатора (теги
/// фактических записей `outbounds[]` и `endpoints[]`), поэтому после шага
/// `DanglingOutboundRef` по правилам в собранном конфиге не остаётся.
/// Правило снимается, а не уводится на `route.final` (решение по задаче:
/// следующие правила должны продолжать срабатывать, как будто снятого нет).
///
/// Имя правила — по метке владельца записи ([ruleOwner], §771) из
/// [ruleNameById]; записи без владельца — «Route rule #N» по позиции в
/// списке до снятия.
///
/// [laterTags] — теги, которые в конфиг допишут шаги ПОСЛЕ этого (миксины):
/// правило на такой тег живое. Зовётся лениво, только когда нашлась
/// висячая на этот момент цель.
///
/// Мутирует [config]. Возвращает снятые правила в порядке списка.
List<DroppedRuleTarget> dropDanglingRuleTargets(
  Map<String, dynamic> config, {
  Map<String, String> ruleNameById = const {},
  Set<String> Function()? laterTags,
}) {
  final route = config['route'];
  if (route is! Map) return const [];
  final rules = route['rules'];
  if (rules is! List) return const [];
  final live = <String>{
    for (final key in const ['outbounds', 'endpoints'])
      for (final o in (config[key] as List<dynamic>? ?? const []))
        if (o is Map && o['tag'] is String) o['tag'] as String,
  };
  Set<String>? later;
  final dropped = <DroppedRuleTarget>[];
  final gone = <int>{};
  for (var i = 0; i < rules.length; i++) {
    final r = rules[i];
    final out = r is Map ? r['outbound'] : null;
    if (out is! String || out.isEmpty || live.contains(out)) continue;
    later ??= laterTags?.call() ?? const {};
    if (later.contains(out)) continue;
    gone.add(i);
    final owner = ruleOwner[r as Object];
    final name = owner == null ? null : ruleNameById[owner];
    dropped.add(DroppedRuleTarget(
      rule: name == null || name.isEmpty ? 'Route rule #$i' : name,
      target: out,
    ));
  }
  // Новый список из тех же объектов: метки владельца (§771) при них.
  // Исходный список может быть неизменяемым (ответ реестра правил).
  if (gone.isNotEmpty) {
    route['rules'] = <dynamic>[
      for (var i = 0; i < rules.length; i++)
        if (!gone.contains(i)) rules[i],
    ];
  }
  return dropped;
}

/// §784 — EN-строка отчёта сборки (лог) для снятого правила.
String droppedRuleTargetLine(DroppedRuleTarget d) =>
    'Rule "${d.rule}" left out of the config: its target "${d.target}" '
    'does not exist.';
