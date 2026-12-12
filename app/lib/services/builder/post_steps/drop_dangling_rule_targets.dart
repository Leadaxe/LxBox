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
/// [wholeRuleOwners] — id правил, чьи записи снимаются только вместе
/// (json-правила: правило из нескольких частей, решение владельца
/// 12.12.2026). Висячая цель одной записи такого владельца снимает все его
/// записи, строка одна — по первой висячей цели. Пресеты и правила-деревья
/// сюда не входят: у них снимается только запись с висячей целью.
///
/// Мутирует [config]. Возвращает снятые правила в порядке списка.
List<DroppedRuleTarget> dropDanglingRuleTargets(
  Map<String, dynamic> config, {
  Map<String, String> ruleNameById = const {},
  Set<String> Function()? laterTags,
  Set<String> wholeRuleOwners = const {},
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
  final goneOwners = <String>{};
  for (var i = 0; i < rules.length; i++) {
    final r = rules[i];
    final out = r is Map ? r['outbound'] : null;
    if (out is! String || out.isEmpty || live.contains(out)) continue;
    later ??= laterTags?.call() ?? const {};
    if (later.contains(out)) continue;
    gone.add(i);
    final owner = ruleOwner[r as Object];
    if (owner != null && wholeRuleOwners.contains(owner)) {
      // Правило из частей: строка одна на правило.
      if (!goneOwners.add(owner)) continue;
    }
    final name = owner == null ? null : ruleNameById[owner];
    dropped.add(DroppedRuleTarget(
      rule: name == null || name.isEmpty ? 'Route rule #$i' : name,
      target: out,
    ));
  }
  // Части правила из частей уходят вместе с висячей: и до неё, и после.
  if (goneOwners.isNotEmpty) {
    for (var i = 0; i < rules.length; i++) {
      final r = rules[i];
      if (r is Map && goneOwners.contains(ruleOwner[r])) gone.add(i);
    }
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

/// Задача 790 — цель правила или detour DNS, которую пользователь выбрал
/// сервером, а в конфиге под этим тегом теперь узел подписки или папки:
/// источник выше по списку выпустил узел с тем же тегом и забрал его, сервер
/// получил суффикс. Пикер таких целей не предлагает, значит тег перехвачен
/// (или запись пришла импортом). Узлы подписок под запретом (владелец,
/// 03.12.2026): правило снимается, как при 784, DNS-сервер выпадает;
/// хранилище не трогается.
class CapturedTarget {
  const CapturedTarget({
    required this.owner,
    required this.target,
    required this.source,
    this.dns = false,
  });

  /// Имя правила или тег DNS-сервера.
  final String owner;

  /// Тег цели.
  final String target;

  /// Имя подписки или папки, чей узел носит тег.
  final String source;

  /// `true` — detour DNS-сервера, иначе цель правила.
  final bool dns;

  @override
  bool operator ==(Object other) =>
      other is CapturedTarget &&
      other.owner == owner &&
      other.target == target &&
      other.source == source &&
      other.dns == dns;

  @override
  int get hashCode => Object.hash(owner, target, source, dns);

  @override
  String toString() =>
      'CapturedTarget(${dns ? 'dns ' : ''}$owner → $target @ $source)';
}

/// Задача 790 — найти цели, перехваченные узлами подписок и папок, и снять
/// такие правила из `route.rules` (DNS-серверы снимает
/// `healLateDanglingDnsDetours` по `deadServerTags`).
///
/// - [nodeSourceByTag] — финальный тег узла подписки или папки → имя
///   источника (узлы одиночных серверов сюда не входят).
/// - Правило: цель в конфиге — такой тег, и это ровно цель, сохранённая в
///   своём правиле ([storedRuleTargetById]: id → `outbound` правила или
///   переменная `outbound` пресета). Правила, которые пресет раскладывает по
///   узлам (§578), сохранённой цели не имеют и сюда не попадают.
/// - DNS: `detour` сервера не из пресета ([presetDnsTags]) — такой тег.
List<CapturedTarget> findCapturedTargets(
  Map<String, dynamic> config, {
  required Map<String, String> nodeSourceByTag,
  Map<String, String> storedRuleTargetById = const {},
  Map<String, String> ruleNameById = const {},
  Set<String> presetDnsTags = const {},
}) {
  if (nodeSourceByTag.isEmpty) return const [];
  final out = <CapturedTarget>[];
  final seen = <CapturedTarget>{};
  final route = config['route'];
  final rules = route is Map ? route['rules'] : null;
  final gone = <int>{};
  if (rules is List) {
    for (var i = 0; i < rules.length; i++) {
      final r = rules[i];
      final target = r is Map ? r['outbound'] : null;
      if (target is! String) continue;
      final source = nodeSourceByTag[target];
      if (source == null) continue;
      final owner = ruleOwner[r as Object];
      if (owner == null || storedRuleTargetById[owner] != target) continue;
      final name = ruleNameById[owner];
      final c = CapturedTarget(
        owner: name == null || name.isEmpty ? 'Route rule #$i' : name,
        target: target,
        source: source,
      );
      gone.add(i);
      if (seen.add(c)) out.add(c);
    }
    // Новый список из тех же объектов: метки владельца (§771) при них.
    if (gone.isNotEmpty) {
      (route as Map)['rules'] = <dynamic>[
        for (var i = 0; i < rules.length; i++)
          if (!gone.contains(i)) rules[i],
      ];
    }
  }
  final dns = config['dns'];
  final servers = dns is Map ? dns['servers'] : null;
  if (servers is List) {
    for (final s in servers) {
      if (s is! Map) continue;
      final tag = s['tag'];
      final detour = s['detour'];
      if (tag is! String || detour is! String) continue;
      if (presetDnsTags.contains(tag)) continue;
      final source = nodeSourceByTag[detour];
      if (source == null) continue;
      final c = CapturedTarget(
          owner: tag, target: detour, source: source, dns: true);
      if (seen.add(c)) out.add(c);
    }
  }
  return out;
}
