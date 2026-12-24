/// §761 — кольца и конфликты цепочек под перезапись `detour` ядра
/// (v1.14.4-lx.37-rc.2, SPEC 165 форка, ALGORITHM К1–К5).
///
/// Ядро ставит `detour` каждому узлу, до которого цепочка доходит на позиции
/// ≥ 1 (узел позиции или любой лист группы там, на любой глубине, выбранный и
/// нет, кроме `direct` и `block`). Одному узлу или группе нужен один путь.
/// Ядро на нарушение отвечает технической ошибкой и не грузит конфиг целиком.
///
/// Решение владельца 26.11: клиент кольца и конфликты НЕ разводит копиями, а
/// находит и объясняет, что сделать пользователю. Редактор не даёт сохранить,
/// сборка выбрасывает цепочку с предупреждением, конфиг собирается.
///
/// - **кольцо** — узел или группа достижимы на позиции 0 и на позиции выше той
///   же цепочки (`[A, Направление{A, X}]`), или собственный `detour` узла
///   позиции 0 ведёт в узел позиции выше;
/// - **конфликт** — узел или группа нужны цепочке на позиции ≥ 1 и
///   встречаются ещё где-то: на другой позиции ≥ 1 той же цепочки или в
///   другой цепочке на любой позиции; повтор тега. Общий вход двух цепочек
///   (один узел или Направление на позиции 0 обеих) — не конфликт;
/// - **фиксированный локальный порт** у узла позиции ≥ 1 (ALGORITHM К5):
///   ядро такой узел не загрузит. Порт не снимается — цепочка выпадает, как
///   у лаунчера (`chain_hop_local_port`, контракт 1.1.184);
/// - **помощник WARP** (`handshake_detour`) у узла позиции ≥ 1: ядро такому
///   узлу `detour` не ставит, путь до него шёл бы мимо позиций ниже.
///
/// Достижимость — по всем членам групп любой вложенности; `direct` и `block`
/// не считаются (как в ядре, `protocol/chain/rewrite.go`). Чистая функция над картой тел: её зовут сборка
/// ([applyChainTakeover]) и форма цепочки.
library;

const _kGroupTypes = {'selector', 'urltest'};
const _kNoPath = {'direct', 'block'};

/// Фиксированный локальный порт по типу узла (ALGORITHM К5).
const Map<String, List<String>> kChainHopLocalPortFields = {
  'wireguard': ['listen_port'],
  'tailscale': ['listen_port', 'relay_server_port'],
  'openconnect': ['dtls_local_port'],
};

/// Через кого узел идёт сам (`detour`) и через кого открывается (помощник
/// WARP, `handshake_detour`).
({String? detour, String? handshake}) _nextHops(Map<String, dynamic> body) {
  final d = body['detour'], h = body['handshake_detour'];
  return (
    detour: d is String ? d : null,
    handshake: h is String && h.isNotEmpty ? h : null,
  );
}

/// Значение, которое ядро считает незаданным (как `chainZeroJSON` лаунчера).
bool _unset(Object? v) =>
    v == null ||
    v == false ||
    v == 0 ||
    (v is String && v.isEmpty) ||
    (v is List && v.isEmpty) ||
    (v is Map && v.isEmpty);

/// Почему цепочка не собирается.
enum ChainTakeoverFault {
  /// Узел или группа на входе и на позиции выше той же цепочки.
  ring,

  /// Узел или группа на двух позициях ≥ 1 одной цепочки.
  twoPositions,

  /// Узел или группа нужны и другой цепочке.
  otherChain,

  /// Собственный `detour` узла позиции 0 ведёт в узел позиции выше.
  detourRing,

  /// Вложенная цепочка выше позиции 0.
  nestedChain,

  /// Тег хопа `<цепочка>#<i>` занят узлом или группой конфига.
  hopTagTaken,

  /// Фиксированный локальный порт у узла позиции ≥ 1 ([tag] — узел, [via] —
  /// тег позиции, поля — [ChainTakeoverFailure.fields]).
  localPort,

  /// Позиция повторяется.
  duplicate,

  /// Узел WARP с помощником ([tag]; [via] — тег позиции) на позиции ≥ 1:
  /// `detour` ему ядро не ставит, и он пошёл бы мимо позиций ниже.
  handshakeDetour,
}

/// Отказ одной цепочки. Позиции — с 0.
///
/// [tag] — узел или группа, которой нужны два пути; [via] — тег позиции,
/// через которую [tag] достижим на [position] (равен [tag], если он стоит
/// позицией сам). [other*] — второе место: та же цепочка или [otherChain].
/// Для [ChainTakeoverFault.detourRing] [via] — цель `detour`.
class ChainTakeoverFailure {
  const ChainTakeoverFailure({
    required this.chain,
    required this.fault,
    required this.position,
    required this.tag,
    this.via = '',
    this.otherChain = '',
    this.otherPosition = 0,
    this.otherVia = '',
    this.fields = const [],
  });

  final String chain;
  final ChainTakeoverFault fault;
  final int position;
  final String tag;
  final String via;
  final String otherChain;
  final int otherPosition;
  final String otherVia;

  /// Для [ChainTakeoverFault.localPort] — поля портов узла.
  final List<String> fields;

  /// Что сделать: копия какой группы и для какой позиции. Внутри цепочки —
  /// копия группы верхней позиции без [tag]; если [tag] стоит там позицией
  /// сам — копия группы нижней позиции.
  ({String group, int position})? get copyHint {
    if (via.isNotEmpty && via != tag) return (group: via, position: position);
    if (otherVia.isNotEmpty && otherVia != tag) {
      return (group: otherVia, position: otherPosition);
    }
    return null;
  }

  /// Место [tag]: позиция [n] (с 1) и группа [v], если узел стоит там не
  /// сам, а внутри неё.
  String _place(int n, String v) =>
      v.isEmpty || v == tag ? 'position $n' : 'position $n, inside "$v"';

  /// EN-строка для `emitWarnings` (позиции с 1, как в прочих строках цепочек).
  String get warning {
    final head = 'Hop chain "$chain" was dropped: ';
    final p = position + 1;
    final op = otherPosition + 1;
    final hint = copyHint;
    return head +
        switch (fault) {
          ChainTakeoverFault.ring => hint == null
              ? '"$tag" is the entry and also at position $p.'
              : hint.position == 0
                  ? '"$tag" at position $p is also inside "${hint.group}" at '
                      'the entry — make a copy of "${hint.group}" without '
                      '"$tag" for the entry.'
                  : '"$tag" is the entry and also inside "${hint.group}" at '
                      'position ${hint.position + 1} — make a copy of '
                      '"${hint.group}" without "$tag" for this position.',
          ChainTakeoverFault.twoPositions => hint == null
              ? '"$tag" is at positions $op and $p.'
              : '"$tag" is at positions $op and $p — make a copy of '
                  '"${hint.group}" without "$tag" for position '
                  '${hint.position + 1}.',
          ChainTakeoverFault.otherChain =>
            '"$tag" is used in chains "$otherChain" (${_place(op, otherVia)}) '
                'and "$chain" (${_place(p, via)}) — make a copy of "$tag" '
                '(and its nodes; WireGuard copies need other keys) for one of '
                'them.',
          ChainTakeoverFault.detourRing =>
            'the detour of "$tag" at the entry leads to "$via", which the '
                'chain takes over higher up — remove that detour or take '
                '"$via" out of this chain.',
          ChainTakeoverFault.nestedChain =>
            'nested chain "$tag" at position $p — a nested chain is only '
                'allowed at the entry.',
          ChainTakeoverFault.localPort => via == tag
              ? '"$tag" at position $p has a fixed local port '
                  '(${fields.join(', ')}) — remove the port from the node, or '
                  'put a copy of the node without the port at this position.'
              : '"$tag" inside "$via" at position $p has a fixed local port '
                  '(${fields.join(', ')}) — remove the port from the node, or '
                  'use a copy of the node without the port in "$via".',
          ChainTakeoverFault.hopTagTaken =>
            'the tag "$tag" is taken by a node or group; the core needs it '
                'for the chain\'s hop — rename that node.',
          ChainTakeoverFault.handshakeDetour =>
            '"$tag"${via == tag ? '' : ' inside "$via"'} at position $p has a '
                'handshake detour, so it would bypass the positions before it '
                '— put it at the entry, or use a copy without the handshake '
                'detour.',
          ChainTakeoverFault.duplicate =>
            '"$tag" is used more than once — one node or group has one path.',
        };
  }
}

/// Узлы и группы конфига: тег → (секция, тело).
typedef ChainBodies = Map<String, ({String section, Map<String, dynamic> body})>;

ChainBodies chainBodiesOf(Map<String, dynamic> config) {
  final out = <String, ({String section, Map<String, dynamic> body})>{};
  for (final key in const ['outbounds', 'endpoints']) {
    final list = config[key];
    if (list is! List) continue;
    for (final e in list) {
      if (e is Map<String, dynamic> && e['tag'] is String) {
        out[e['tag'] as String] = (section: key, body: e);
      }
    }
  }
  return out;
}

/// Отказы цепочек [chains] (теги в порядке объявления) над [bodies].
/// Во втором месте конфликта стоит цепочка выше по списку — выпадает
/// нижняя. Цепочка, выпавшая сама, мест не занимает.
List<ChainTakeoverFailure> checkChainTakeover(
  ChainBodies bodies,
  List<String> chains,
) =>
    _runTakeover(bodies, chains).failures;

/// Собранная цепочка: позиции и что она достигает (тег → первое место).
typedef _BuiltChain = ({
  String chain,
  List<String> positions,
  Map<String, ({int position, String via})> reached,
});

({List<ChainTakeoverFailure> failures, List<_BuiltChain> built}) _runTakeover(
  ChainBodies bodies,
  List<String> chains,
) {
  // Тег → места в собранных цепочках выше: (цепочка, позиция, через что).
  final claimed = <String, List<({String chain, int position, String via})>>{};
  final failures = <ChainTakeoverFailure>[];
  final built = <_BuiltChain>[];
  for (final chainTag in chains) {
    final raw = bodies[chainTag]?.body['outbounds'];
    if (raw is! List) continue;
    final positions = [for (final p in raw) '$p'];
    final r = _checkOne(chainTag, positions, bodies, claimed);
    if (r.failure != null) {
      failures.add(r.failure!);
      continue;
    }
    built.add((chain: chainTag, positions: positions, reached: r.reached));
    for (final e in r.reached.entries) {
      claimed.putIfAbsent(e.key, () => []).add(
          (chain: chainTag, position: e.value.position, via: e.value.via));
    }
  }
  return (failures: failures, built: built);
}

/// Узел, которому цепочка заменила собственный `detour` (доработка 29.11,
/// LxBox#233) или прописала его, когда своего нет (решения 30.11,
/// [setsDetour]). Позиции — с 0, как у ядра.
///
/// [via] — тег позиции, через которую узел достигнут (равен [node], если узел
/// стоит позицией сам; иначе — группа позиции). [prev] — тег позиции ниже:
/// ядро ставит узлу `detour = <chain>#<position − 1>`, трафик узла идёт через
/// [prev] везде, не только в цепочке. [detour] — собственный `detour` узла;
/// `null` — своего нет, цепочка его прописала.
class ChainDetourOverride {
  const ChainDetourOverride({
    required this.chain,
    required this.node,
    required this.position,
    required this.via,
    required this.detour,
    required this.prev,
  });

  final String chain;
  final String node;
  final int position;
  final String via;
  final String? detour;
  final String prev;

  /// Узел пришёл через группу позиции.
  bool get viaGroup => via != node;

  /// Своего `detour` у узла нет: цепочка его прописала, а не заменила.
  bool get setsDetour => detour == null;

  @override
  String toString() =>
      'ChainDetourOverride($chain, $node, $position, $via, $detour, $prev)';
}

/// Узлы, у которых собранные цепочки [chains] заменяют собственный `detour`.
///
/// Условия (все): цепочка собирается (не выпала за кольцо, конфликт, порт);
/// узел достигается на позиции ≥ 1 — сам или листом группы любой
/// вложенности (`direct`, `block` и группы не в счёт, как у
/// [checkChainTakeover]); у узла в [bodies] непустой собственный `detour`;
/// этот `detour` не равен тегу позиции ниже (путь тот же). Позиция 0 ядром
/// не переписывается. Выключенная цепочка в собранный конфиг не попадает —
/// её отсеивает вызывающий, не передавая в [chains].
///
/// [includeSet] — плюс узлы без собственного `detour` при тех же прочих
/// условиях: цепочка им его прописывает ([ChainDetourOverride.setsDetour]).
List<ChainDetourOverride> chainDetourOverrides(
  ChainBodies bodies,
  List<String> chains, {
  bool includeSet = false,
}) {
  final out = <ChainDetourOverride>[];
  for (final c in _runTakeover(bodies, chains).built) {
    for (final e in c.reached.entries) {
      final i = e.value.position;
      if (i < 1) continue;
      final body = bodies[e.key]?.body;
      if (body == null || _kGroupTypes.contains(body['type'])) continue;
      final d = body['detour'];
      final own = d is String && d.isNotEmpty ? d : null;
      if (own == null && !includeSet) continue;
      final prev = c.positions[i - 1];
      if (own == prev) continue;
      out.add(ChainDetourOverride(
        chain: c.chain,
        node: e.key,
        position: i,
        via: e.value.via,
        detour: own,
        prev: prev,
      ));
    }
  }
  return out;
}

/// Цепочки собранного конфига [bodies] в порядке объявления.
List<String> chainTagsOf(ChainBodies bodies) => [
      for (final e in bodies.entries)
        if (e.value.body['type'] == 'chain') e.key,
    ];

({ChainTakeoverFailure? failure, Map<String, ({int position, String via})> reached})
    _checkOne(
  String chainTag,
  List<String> positions,
  ChainBodies bodies,
  Map<String, List<({String chain, int position, String via})>> claimed,
) {
  const none = <String, ({int position, String via})>{};
  ChainTakeoverFailure fail(
    ChainTakeoverFault f,
    int i,
    String tag, {
    String via = '',
    String otherChain = '',
    int otherPosition = 0,
    String otherVia = '',
    List<String> fields = const [],
  }) =>
      ChainTakeoverFailure(
        chain: chainTag,
        fault: f,
        position: i,
        tag: tag,
        via: via,
        otherChain: otherChain,
        otherPosition: otherPosition,
        otherVia: otherVia,
        fields: fields,
      );

  final seen = <String>{};
  for (var i = 0; i < positions.length; i++) {
    if (!seen.add(positions[i])) {
      return (
        failure: fail(ChainTakeoverFault.duplicate, i, positions[i]),
        reached: none
      );
    }
  }
  for (var i = 0; i < positions.length; i++) {
    final hop = '$chainTag#$i';
    if (bodies.containsKey(hop)) {
      return (
        failure: fail(ChainTakeoverFault.hopTagTaken, i, hop),
        reached: none
      );
    }
  }

  // Фиксированный локальный порт у узла позиции ≥ 1 — до колец и конфликтов,
  // как у лаунчера: такая цепочка мест не занимает.
  for (var i = 1; i < positions.length; i++) {
    final p = positions[i];
    final leaves = <String>[];
    void collect(String tag, Set<String> seen) {
      if (!seen.add(tag)) return;
      final b = bodies[tag]?.body;
      if (b == null) return;
      final t = b['type'];
      if (_kGroupTypes.contains(t)) {
        for (final m in (b['outbounds'] as List? ?? const [])) {
          collect('$m', seen);
        }
        return;
      }
      if (_kNoPath.contains(t) || t == 'chain') return;
      leaves.add(tag);
    }

    collect(p, <String>{});
    for (final leaf in leaves) {
      final b = bodies[leaf]!.body;
      if (_nextHops(b).handshake != null) {
        return (
          failure: fail(ChainTakeoverFault.handshakeDetour, i, leaf, via: p),
          reached: none
        );
      }
      final fields = [
        for (final f in kChainHopLocalPortFields[b['type']] ?? const <String>[])
          if (!_unset(b[f])) f,
      ];
      if (fields.isNotEmpty) {
        return (
          failure: fail(ChainTakeoverFault.localPort, i, leaf,
              via: p, fields: fields),
          reached: none
        );
      }
    }
  }

  // Тег → первое место в этой цепочке.
  final reached = <String, ({int position, String via})>{};
  for (var i = 0; i < positions.length; i++) {
    final p = positions[i];
    final entry = bodies[p];
    // Висячую позицию судит граф-санитайзер сборки.
    if (entry == null) continue;
    if (entry.body['type'] == 'chain') {
      if (i >= 1) {
        return (
          failure: fail(ChainTakeoverFault.nestedChain, i, p),
          reached: none
        );
      }
      continue;
    }
    // Обход в глубину, группа раньше членов: первым найдётся верхний общий
    // тег (группа, а не её узел).
    final order = <String>[];
    void walk(String tag, Set<String> path) {
      final b = bodies[tag]?.body;
      if (b == null) return;
      final t = b['type'];
      if (_kNoPath.contains(t) || t == 'chain') return;
      if (!path.add(tag)) return;
      if (!order.contains(tag)) order.add(tag);
      if (_kGroupTypes.contains(t)) {
        for (final m in (b['outbounds'] as List? ?? const [])) {
          walk('$m', path);
        }
      }
      path.remove(tag);
    }

    walk(p, <String>{});
    for (final tag in order) {
      final prev = reached[tag];
      if (prev != null && prev.position != i) {
        final f = prev.position == 0
            ? ChainTakeoverFault.ring
            : ChainTakeoverFault.twoPositions;
        return (
          failure: fail(f, i, tag,
              via: p,
              otherChain: chainTag,
              otherPosition: prev.position,
              otherVia: prev.via),
          reached: none
        );
      }
      for (final c in claimed[tag] ?? const <({String chain, int position, String via})>[]) {
        // Общий вход двух цепочек — не конфликт.
        if (c.position == 0 && i == 0) continue;
        return (
          failure: fail(ChainTakeoverFault.otherChain, i, tag,
              via: p,
              otherChain: c.chain,
              otherPosition: c.position,
              otherVia: c.via),
          reached: none
        );
      }
      reached.putIfAbsent(tag, () => (position: i, via: p));
    }
  }

  // Кольцо через detour: узел позиции 0 идёт своим путём, и если этот путь
  // (detour с переходами по detour и членам групп) заходит в узел позиции
  // выше — кольцо.
  final upper = {
    for (final e in reached.entries)
      if (e.value.position >= 1) e.key,
  };
  if (upper.isNotEmpty) {
    final entryLeaves = [
      for (final e in reached.entries)
        if (e.value.position == 0 &&
            !_kGroupTypes.contains(bodies[e.key]?.body['type']))
          e.key,
    ];
    for (final leaf in entryLeaves) {
      final start = _nextHops(bodies[leaf]?.body ?? const {});
      final queue = [?start.detour, ?start.handshake];
      final visited = <String>{};
      while (queue.isNotEmpty) {
        final t = queue.removeLast();
        if (!visited.add(t)) continue;
        if (upper.contains(t)) {
          return (
            failure: fail(ChainTakeoverFault.detourRing, 0, leaf, via: t),
            reached: none
          );
        }
        final b = bodies[t]?.body;
        if (b == null) continue;
        if (_kGroupTypes.contains(b['type'])) {
          for (final m in (b['outbounds'] as List? ?? const [])) {
            queue.add('$m');
          }
        }
        final next = _nextHops(b);
        queue.addAll([?next.detour, ?next.handshake]);
      }
    }
  }
  return (failure: null, reached: reached);
}

/// Сборка: цепочки с кольцом или конфликтом сняты из `outbounds` (ссылки на
/// них дочищает граф-санитайзер). Возвращает строки для `emitWarnings`.
List<String> applyChainTakeover(
  Map<String, dynamic> config, {
  void Function(ChainTakeoverFailure f)? onFailure,
}) {
  final bodies = chainBodiesOf(config);
  final chains = [
    for (final e in bodies.entries)
      if (e.value.body['type'] == 'chain') e.key,
  ];
  if (chains.isEmpty) return const [];
  final failures = checkChainTakeover(bodies, chains);
  if (failures.isEmpty) return const [];
  if (onFailure != null) failures.forEach(onFailure);
  final dropped = {for (final f in failures) f.chain};
  final list = config['outbounds'];
  if (list is List) {
    list.removeWhere((e) => e is Map && dropped.contains(e['tag']));
  }
  return [for (final f in failures) f.warning];
}

/// Куда цепочка ведёт перехваченный узел: [prev] — тег позиции перед ним,
/// [chain] и [position] (с 0, как у ядра) — где стоит сам узел.
typedef ChainDetourTarget = ({String prev, String chain, int position});

/// Задача 761 (доработка 30.11) — путь узлов по перехвату цепочек собранного
/// [config]: тег узла → позиция цепочки перед ним, для узлов, которым
/// цепочка заменила или прописала `detour`. Узел с `detour`, равным позиции
/// перед ним, сюда не входит — его путь и так тот. Граф зависимостей
/// (`DependencyGraph.fromConfig`) берёт отсюда, от кого узел зависит.
Map<String, ChainDetourTarget> chainDetourMapOf(Map<String, dynamic> config) {
  final bodies = chainBodiesOf(config);
  return {
    for (final o
        in chainDetourOverrides(bodies, chainTagsOf(bodies), includeSet: true))
      o.node: (prev: o.prev, chain: o.chain, position: o.position),
  };
}
