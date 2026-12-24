import 'dart:convert';

import 'config_node.dart';

/// §355 — один пострадавший от мёртвой ноды-корня: DNS-сервер или нода,
/// зависящие от неё напрямую (detour) или через Направление/цепочку.
class DependentRef {
  const DependentRef({
    required this.kind,
    required this.tag,
    this.via,
    this.chain,
    this.chainPosition,
    this.handshake = false,
  });

  /// `'dns'` — DNS-сервер конфига; `'node'` — outbound/endpoint.
  final String kind;

  /// Тег зависимого (dns-tag или tag ноды).
  final String tag;

  /// Тег узла, на который зависимый ссылается СВОИМ detour'ом, когда это не
  /// сам корень (обычно Направление: `yandex_udp → via vpn-2`). `null` — прямой
  /// detour на корень.
  final String? via;

  /// Задача 761 (доработка 30.11) — зависимость задала цепочка: узел стоит в
  /// цепочке [chain] на позиции [chainPosition] (с 0, как у ядра) и ведётся
  /// через позицию перед ним. `null` — зависимость по собственному `detour`.
  final String? chain;
  final int? chainPosition;

  /// Узел WARP только открывает туннель через корень (`handshake_detour`):
  /// открытый туннель без корня работает, поэтому в пострадавших его нет.
  final bool handshake;

  bool get isDns => kind == 'dns';

  @override
  bool operator ==(Object other) =>
      other is DependentRef &&
      other.kind == kind &&
      other.tag == tag &&
      other.via == via &&
      other.chain == chain &&
      other.chainPosition == chainPosition &&
      other.handshake == handshake;

  @override
  int get hashCode =>
      Object.hash(kind, tag, via, chain, chainPosition, handshake);

  @override
  String toString() => 'DependentRef($kind $tag via=$via)';
}

/// §355 — граф detour-зависимостей собранного конфига (статика) + запрос
/// «кто пострадал от мёртвой ноды» (динамика подаётся аргументами).
///
/// Статика строится из configRaw одним проходом (аналог [ParsedConfig.parse],
/// но со стороны рёбер): ноды/endpoints с `detour`, DNS-серверы с `detour`,
/// состав selector/urltest-групп. Пересоздаётся на смену configRaw — держит
/// HomeController (та же parse-once дисциплина §091).
///
/// Динамика — два уже существующих потока (§355: никакой новой диагностики):
/// выбор selector-групп (groups-стрим CC) и замеры пинга (`delayByDirection`).
class DependencyGraph {
  const DependencyGraph._({
    required Map<String, List<DependentRef>> dependentsOf,
    required Map<String, List<String>> selectorMembers,
    required Map<String, List<String>> urltestMembers,
    required Set<String> payloadTags,
  })  : _dependentsOf = dependentsOf,
        _selectorMembers = selectorMembers,
        _urltestMembers = urltestMembers,
        _payloadTags = payloadTags;

  const DependencyGraph.empty()
      : _dependentsOf = const {},
        _selectorMembers = const {},
        _urltestMembers = const {},
        _payloadTags = const {};

  /// Обратные рёбра: цель (нода или Направление) → кто на неё ссылается detour'ом.
  final Map<String, List<DependentRef>> _dependentsOf;

  /// selector-группы → члены (болеют по текущему ВЫБОРУ — см. [computeSick]).
  final Map<String, List<String>> _selectorMembers;

  /// urltest-группы → члены (самолечатся §308: больны только когда мертвы ВСЕ).
  final Map<String, List<String>> _urltestMembers;

  /// Теги payload-нод (не control) — кандидаты в dead-корни.
  final Set<String> _payloadTags;

  bool get isEmpty =>
      _dependentsOf.isEmpty && _selectorMembers.isEmpty && _payloadTags.isEmpty;

  /// Прямые зависимые узла (без транзитивности) — для секции «кто через меня»
  /// на живой ноде.
  List<DependentRef> directDependents(String tag) =>
      _dependentsOf[tag] ?? const [];

  /// Malformed JSON → пустой граф (запросы отдают пусто, UI молчит — та же
  /// деградация, что у [ParsedConfig.parse]).
  ///
  /// [chainDetour] — узлы, которым цепочка заменила или прописала `detour`
  /// (тег узла → тег позиции перед ним): ядро ведёт их через эту позицию,
  /// поэтому зависят они от неё, а не от собственного `detour` (задача 761,
  /// доработка 30.11). Считает вызывающий (`chainDetourOverrides`).
  factory DependencyGraph.fromConfig(
    String configRaw, {
    Map<String, ({String prev, String chain, int position})> chainDetour =
        const {},
  }) {
    if (configRaw.isEmpty) return const DependencyGraph.empty();
    final dependents = <String, List<DependentRef>>{};
    final selectorMembers = <String, List<String>>{};
    final urltestMembers = <String, List<String>>{};
    final payload = <String>{};
    try {
      final cfg = jsonDecode(configRaw) as Map<String, dynamic>;
      final raws = [
        ...(cfg['outbounds'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>(),
        ...(cfg['endpoints'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>(),
      ];
      for (final o in raws) {
        final tag = o['tag'];
        if (tag is! String || tag.isEmpty) continue;
        final type = o['type'] as String? ?? '';
        if (!ConfigNode.kControlTypes.contains(type)) payload.add(tag);
        final byChain = chainDetour[tag];
        final detour = byChain?.prev ?? o['detour'];
        if (detour is String && detour.isNotEmpty) {
          (dependents[detour] ??= []).add(DependentRef(
            kind: 'node',
            tag: tag,
            chain: byChain?.chain,
            chainPosition: byChain?.position,
          ));
        }
        final helper = o['handshake_detour'];
        if (helper is String && helper.isNotEmpty) {
          (dependents[helper] ??= [])
              .add(DependentRef(kind: 'node', tag: tag, handshake: true));
        }
        if (type == 'selector' || type == 'urltest') {
          final members = (o['outbounds'] as List<dynamic>? ?? const [])
              .whereType<String>()
              .toList();
          (type == 'selector' ? selectorMembers : urltestMembers)[tag] =
              members;
        }
      }
      final servers = (cfg['dns']?['servers'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>();
      for (final s in servers) {
        final tag = s['tag'];
        final detour = s['detour'];
        if (tag is! String || tag.isEmpty) continue;
        if (detour is String && detour.isNotEmpty) {
          (dependents[detour] ??= [])
              .add(DependentRef(kind: 'dns', tag: tag));
        }
      }
    } catch (_) {
      return const DependencyGraph.empty();
    }
    return DependencyGraph._(
      dependentsOf: dependents,
      selectorMembers: selectorMembers,
      urltestMembers: urltestMembers,
      payloadTags: payload,
    );
  }

  /// Health ноды по замерам всех Направлений (§355 §3.3): у замеров нет
  /// таймстампов, поэтому правило консервативное — «жива, если хоть в одном
  /// Направлении >0»; dead — только когда замеры есть и ВСЕ отрицательные;
  /// без замеров — unknown (false, не тревожим).
  static bool _isDead(String tag, Map<String, Map<String, int>> delays) {
    var seen = false;
    for (final direction in delays.values) {
      final v = direction[tag];
      if (v == null) continue;
      if (v >= 0) return false;
      seen = true;
    }
    return seen;
  }

  /// «Корни беды» → их транзитивные пострадавшие (§355 §3.4).
  ///
  /// [selections] — текущий выбор selector-групп (тег группы → выбранный член;
  /// только selector'ы: urltest-выбор сюда не подавать — те самолечатся §308).
  /// [delays] — `HomeState.delayByDirection` как есть.
  ///
  /// Возвращает только корни с непустым списком пострадавших (dead-нода, от
  /// которой никто не зависит, — не тревога, просто мёртвая нода).
  Map<String, List<DependentRef>> computeSick({
    required Map<String, String> selections,
    required Map<String, Map<String, int>> delays,
  }) {
    if (isEmpty) return const {};
    // dead-кандидаты: только payload-ноды с подтверждённой смертью.
    final dead = <String>{
      for (final tag in _payloadTags)
        if (_isDead(tag, delays)) tag,
    };
    if (dead.isEmpty) return const {};

    // Направления, где выбран данный узел (обратный индекс выбора).
    final selectedIn = <String, List<String>>{};
    selections.forEach((group, selected) {
      if (_selectorMembers.containsKey(group)) {
        (selectedIn[selected] ??= []).add(group);
      }
    });

    // Urltest-группы, у которых мёртв весь состав, и обратный индекс
    // «член → его urltest-группы» — один раз на вызов: [dead] внутри вызова
    // не меняется. Раньше на каждой вершине обхода перебирались все группы с
    // `contains`/`every` по составу — при сотнях мёртвых корней и составе на
    // тысячу узлов это сотни миллисекунд на каждый слив массового пинга.
    // Порядок групп у члена — порядок [_urltestMembers], как у прежнего
    // `forEach`, поэтому обход и `via` не меняются.
    final deadGroupsOf = <String, List<String>>{};
    _urltestMembers.forEach((group, members) {
      if (!members.every(dead.contains)) return;
      for (final m in members) {
        final list = deadGroupsOf[m] ??= <String>[];
        if (list.isEmpty || list.last != group) list.add(group);
      }
    });

    final result = <String, List<DependentRef>>{};
    for (final root in dead) {
      final visited = <String>{root};
      final queue = <String>[root];
      final affected = <DependentRef>[];
      while (queue.isNotEmpty) {
        final cur = queue.removeLast();
        // 1. Прямые зависимые (detour на cur). DNS — лист; нода заражается
        //    и распространяет дальше.
        for (final dep in _dependentsOf[cur] ?? const <DependentRef>[]) {
          if (dep.handshake || !visited.add(dep.tag)) continue;
          affected.add(DependentRef(
            kind: dep.kind,
            tag: dep.tag,
            via: cur == root ? null : cur,
            chain: dep.chain,
            chainPosition: dep.chainPosition,
          ));
          if (!dep.isDns) queue.add(dep.tag);
        }
        // 2. Selector-Направления, где cur сейчас выбран, — заражаются как
        //    транзитные узлы (в affected не попадают: они контекст, не жертва).
        for (final group in selectedIn[cur] ?? const <String>[]) {
          if (visited.add(group)) queue.add(group);
        }
        // 3. Urltest-группы больны только при ПОЛНОСТЬЮ мёртвом составе.
        for (final group in deadGroupsOf[cur] ?? const <String>[]) {
          if (visited.add(group)) queue.add(group);
        }
      }
      if (affected.isNotEmpty) result[root] = affected;
    }
    return result;
  }
}
