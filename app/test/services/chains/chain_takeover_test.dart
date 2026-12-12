// §761 — кольца и конфликты цепочек под перезапись `detour` ядра
// v1.14.4-lx.37-rc.2: одному узлу или группе нужен один путь. Решение
// владельца 26.11: клиент копий не делает — цепочка выпадает с подсказкой.
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/services/chains/chain_form_validation.dart'
    show chainOnePathMessage, directionLabelLookup;
import 'package:lxbox/services/chains/chain_takeover.dart';

Map<String, dynamic> _cfg(List<Map<String, dynamic>> outbounds,
        [List<Map<String, dynamic>> endpoints = const []]) =>
    {'outbounds': outbounds, 'endpoints': endpoints};

Map<String, dynamic>? _byTag(Map<String, dynamic> c, String tag) {
  for (final key in const ['outbounds', 'endpoints']) {
    for (final e in (c[key] as List)) {
      if ((e as Map)['tag'] == tag) return e.cast<String, dynamic>();
    }
  }
  return null;
}

Map<String, dynamic> _n(String tag, [String type = 'vless']) =>
    {'tag': tag, 'type': type};
Map<String, dynamic> _g(String tag, List<String> m) =>
    {'tag': tag, 'type': 'selector', 'outbounds': m};
Map<String, dynamic> _c(String tag, List<String> p) =>
    {'tag': tag, 'type': 'chain', 'outbounds': p};

void main() {
  test('[A, Направление{A, X}] → выпала, подсказка: копия без A для позиции 2',
      () {
    final c = _cfg([
      _n('A'),
      _n('X'),
      _n('direct', 'direct'),
      _g('vpn-1', ['A', 'X', 'direct']),
      _c('ch', ['A', 'vpn-1']),
    ]);
    final w = applyChainTakeover(c);
    expect(_byTag(c, 'ch'), isNull);
    expect(_byTag(c, 'vpn-1')!['outbounds'], ['A', 'X', 'direct'],
        reason: 'копий нет, группа не тронута');
    expect(c['outbounds'] as List, hasLength(4));
    expect(w.single, contains('"A" is the entry'));
    expect(w.single,
        contains('make a copy of "vpn-1" without "A" for this position'));
  });

  test('[Dir{A, B}, A] → выпала, подсказка: копия Dir без A для входа', () {
    final c = _cfg([
      _n('A'),
      _n('B'),
      _g('d', ['A', 'B']),
      _c('ch', ['d', 'A']),
    ]);
    final w = applyChainTakeover(c);
    expect(_byTag(c, 'ch'), isNull);
    expect(w.single, contains('make a copy of "d" without "A" for the entry'));
  });

  test('общий вход двух цепочек — не конфликт', () {
    final c = _cfg([
      _n('X'),
      _n('Y'),
      _c('c1', ['wg', 'X']),
      _c('c2', ['wg', 'Y']),
    ], [
      _n('wg', 'wireguard'),
    ]);
    expect(applyChainTakeover(c), isEmpty);
    expect(_byTag(c, 'c1'), isNotNull);
    expect(_byTag(c, 'c2'), isNotNull);
  });

  test('группа на позиции ≥ 1 в двух цепочках → нижняя выпала', () {
    final c = _cfg([
      _n('E1'),
      _n('E2'),
      _n('X'),
      _g('grp', ['X']),
      _c('c1', ['E1', 'grp']),
      _c('c2', ['E2', 'grp']),
    ]);
    final w = applyChainTakeover(c);
    expect(_byTag(c, 'c1'), isNotNull);
    expect(_byTag(c, 'c2'), isNull);
    expect(w.single, contains('"grp" is used in chains "c1" (position 2)'));
    expect(w.single, contains('WireGuard copies need other keys'));
  });

  test('узел на позиции ≥ 1 одной цепочки и на входе другой → конфликт', () {
    final c = _cfg([
      _n('E'),
      _n('N'),
      _n('Y'),
      _c('c1', ['E', 'N']),
      _c('c2', ['N', 'Y']),
    ]);
    applyChainTakeover(c);
    expect(_byTag(c, 'c2'), isNull);
  });

  test('две позиции ≥ 1 одной цепочки через группы → выпала', () {
    final c = _cfg([
      _n('E'),
      _n('A'),
      _n('B'),
      _g('g1', ['A']),
      _g('g2', ['A', 'B']),
      _c('ch', ['E', 'g1', 'g2']),
    ]);
    final w = applyChainTakeover(c);
    expect(_byTag(c, 'ch'), isNull);
    expect(w.single, contains('"A" is at positions 2 and 3'));
    expect(w.single, contains('copy of "g2" without "A" for position 3'));
  });

  test('вложенная chain на позиции 2 → выпала', () {
    final c = _cfg([
      _n('A'),
      _n('B'),
      _c('inner', ['A', 'B']),
      _n('E'),
      _c('outer', ['E', 'inner']),
    ]);
    final w = applyChainTakeover(c);
    expect(_byTag(c, 'outer'), isNull);
    expect(w.single, contains('nested chain'));
  });

  test('кольцо через detour: detour узла входа ведёт в позицию выше → выпала',
      () {
    final c = _cfg([
      {'tag': 'A', 'type': 'vless', 'detour': 'N'},
      _n('N'),
      _c('ch', ['A', 'N']),
    ]);
    final w = applyChainTakeover(c);
    expect(_byTag(c, 'ch'), isNull);
    expect(w.single, contains('remove that detour'));
  });

  test('тег хопа занят узлом → выпала', () {
    final c = _cfg([
      _n('A'),
      _n('B'),
      _n('ch#1'),
      _c('ch', ['A', 'B']),
    ]);
    applyChainTakeover(c);
    expect(_byTag(c, 'ch'), isNull);
  });

  test('цепочка без пересечений не меняется', () {
    final c = _cfg([
      _n('A'),
      _n('B'),
      _c('ch', ['A', 'B']),
    ]);
    expect(applyChainTakeover(c), isEmpty);
    expect((c['outbounds'] as List), hasLength(3));
  });

  // Фиксированный локальный порт у узла позиции ≥ 1 (ALGORITHM К5,
  // `chain_hop_local_port` лаунчера): цепочка выпадает, порт остаётся.
  test('WireGuard с listen_port на позиции 2 → выпала, порт не снят', () {
    final wg = {'tag': 'wg', 'type': 'wireguard', 'listen_port': 51820};
    final c = _cfg([
      _n('A'),
      _c('ch', ['A', 'wg']),
    ], [
      wg
    ]);
    final w = applyChainTakeover(c);
    expect(_byTag(c, 'ch'), isNull);
    expect(_byTag(c, 'wg')!['listen_port'], 51820);
    expect(w.single, contains('"wg" at position 2 has a fixed local port '
        '(listen_port)'));
  });

  test('порт у члена группы позиции 2 → выпала, подсказка называет группу',
      () {
    final c = _cfg([
      _n('A'),
      {'tag': 'ts', 'type': 'tailscale', 'relay_server_port': 3478},
      _n('B'),
      _g('G', ['B', 'ts']),
      _c('ch', ['A', 'G']),
    ]);
    final f = checkChainTakeover(chainBodiesOf(c), ['ch']).single;
    expect(f.fault, ChainTakeoverFault.localPort);
    expect(f.tag, 'ts');
    expect(f.via, 'G');
    expect(f.position, 1);
    expect(f.fields, ['relay_server_port']);
    expect(f.warning, contains('"ts" inside "G" at position 2'));
  });

  test('порт на входе, нулевой порт и поля сокета — не ошибка', () {
    final c = _cfg([
      {'tag': 'oc', 'type': 'openconnect', 'dtls_local_port': 0},
      _c('ch1', ['wg0', 'oc']),
      _n('B'),
      {'tag': 'wg2', 'type': 'wireguard', 'bind_interface': 'eth0'},
      _c('ch2', ['B', 'wg2']),
    ], [
      {'tag': 'wg0', 'type': 'wireguard', 'listen_port': 51820},
    ]);
    expect(applyChainTakeover(c), isEmpty);
  });

  test('цепочка, выпавшая из-за порта, мест не занимает', () {
    final c = _cfg([
      _n('A'),
      _n('X'),
      _c('ch1', ['A', 'wg']),
      _c('ch2', ['X', 'A']),
    ], [
      {'tag': 'wg', 'type': 'wireguard', 'listen_port': 1},
    ]);
    final f = checkChainTakeover(chainBodiesOf(c), ['ch1', 'ch2']);
    expect(f.map((e) => e.chain), ['ch1']);
  });

  // Как ядро (`protocol/chain/rewrite.go`): не считаются только `direct` и
  // `block`.
  test('узел типа dns в двух цепочках на позиции ≥ 1 — конфликт', () {
    final c = _cfg([
      _n('A'),
      _n('B'),
      _n('d', 'dns'),
      _c('ch1', ['A', 'd']),
      _c('ch2', ['B', 'd']),
    ]);
    final f = checkChainTakeover(chainBodiesOf(c), ['ch1', 'ch2']).single;
    expect(f.chain, 'ch2');
    expect(f.fault, ChainTakeoverFault.otherChain);
  });

  // Доработка 29.11 (LxBox#233) — цепочка заменила собственный detour узла.
  group('chainDetourOverrides', () {
    Map<String, dynamic> d(String tag, String detour, [String type = 'vless']) =>
        {'tag': tag, 'type': type, 'detour': detour};
    List<ChainDetourOverride> run(List<Map<String, dynamic>> obs) {
      final bodies = chainBodiesOf(_cfg(obs));
      return chainDetourOverrides(bodies, chainTagsOf(bodies));
    }

    test('узел позиции 3 со своим detour → одна находка, позиция ниже', () {
      final r = run([
        _n('A'),
        _n('B'),
        _n('Z'),
        d('C', 'Z'),
        _c('ch', ['A', 'B', 'C']),
      ]);
      expect(r, hasLength(1));
      final o = r.single;
      expect(o.chain, 'ch');
      expect(o.node, 'C');
      expect(o.position, 2);
      expect(o.via, 'C');
      expect(o.viaGroup, isFalse);
      expect(o.detour, 'Z');
      expect(o.prev, 'B');
    });

    test('позиция 1 (вход) — ядро не трогает', () {
      expect(run([d('A', 'Z'), _n('Z'), _n('B'), _c('ch', ['A', 'B'])]),
          isEmpty);
    });

    test('detour равен позиции ниже — путь тот же', () {
      expect(
          run([_n('A'), _n('B'), d('C', 'B'), _c('ch', ['A', 'B', 'C'])]),
          isEmpty);
    });

    test('нет собственного detour (или пустой) — нечего заменять', () {
      expect(run([_n('A'), _n('C'), _c('ch', ['A', 'C'])]), isEmpty);
      expect(run([_n('A'), d('C', ''), _c('ch', ['A', 'C'])]), isEmpty);
    });

    test('direct и block на позиции не считаются', () {
      expect(
          run([
            _n('A'),
            d('direct', 'Z', 'direct'),
            d('block', 'Z', 'block'),
            _n('Z'),
            _g('G', ['direct', 'block']),
            _c('ch', ['A', 'G']),
          ]),
          isEmpty);
    });

    test('лист группы на позиции — находка через группу, выбранный и нет', () {
      final r = run([
        _n('A'),
        _n('Z'),
        d('X', 'Z'),
        d('Y', 'Z'),
        _g('G', ['X', 'Y']),
        _c('ch', ['A', 'G']),
      ]);
      expect([for (final o in r) o.node], unorderedEquals(['X', 'Y']));
      expect(r.every((o) => o.via == 'G' && o.viaGroup && o.prev == 'A'),
          isTrue);
    });

    test('вложенная группа — лист любой глубины', () {
      final r = run([
        _n('A'),
        _n('Z'),
        d('X', 'Z'),
        _g('inner', ['X']),
        _g('outer', ['inner']),
        _c('ch', ['A', 'outer']),
      ]);
      expect(r.single.node, 'X');
      expect(r.single.via, 'outer');
      expect(r.single.position, 1);
    });

    test('выпавшая цепочка (кольцо) — предупреждения нет', () {
      expect(
          run([
            _n('A'),
            _n('Z'),
            d('X', 'Z'),
            _g('G', ['A', 'X']),
            _c('ch', ['A', 'G']),
          ]),
          isEmpty);
    });

    test('цепочки нет в списке (выключена, не собрана) — предупреждения нет',
        () {
      final bodies = chainBodiesOf(
          _cfg([_n('A'), _n('Z'), d('C', 'Z'), _c('ch', ['A', 'C'])]));
      expect(chainDetourOverrides(bodies, const []), isEmpty);
      expect(chainDetourOverrides(bodies, chainTagsOf(bodies)), hasLength(1));
    });
  });

  // Решения 30.11 — узлу без своего detour цепочка его прописывает.
  group('chainDetourOverrides includeSet', () {
    List<ChainDetourOverride> run(List<Map<String, dynamic>> obs) {
      final bodies = chainBodiesOf(_cfg(obs));
      return chainDetourOverrides(bodies, chainTagsOf(bodies),
          includeSet: true);
    }

    test('узел позиции 2 без detour → находка без detour, позиция ниже', () {
      final r = run([_n('A'), _n('B'), _c('ch', ['A', 'B'])]);
      final o = r.single;
      expect(o.node, 'B');
      expect(o.position, 1);
      expect(o.detour, isNull);
      expect(o.setsDetour, isTrue);
      expect(o.prev, 'A');
      expect(o.viaGroup, isFalse);
    });

    test('пустой detour — то же, что без detour', () {
      final o = run([
        _n('A'),
        {'tag': 'B', 'type': 'vless', 'detour': ''},
        _c('ch', ['A', 'B']),
      ]).single;
      expect(o.setsDetour, isTrue);
    });

    test('без includeSet такие узлы не отдаются', () {
      final bodies =
          chainBodiesOf(_cfg([_n('A'), _n('B'), _c('ch', ['A', 'B'])]));
      expect(chainDetourOverrides(bodies, chainTagsOf(bodies)), isEmpty);
    });

    test('замена и прописывание вместе, позиция 1 не в счёт', () {
      final r = run([
        _n('A'),
        _n('B'),
        _n('Z'),
        {'tag': 'C', 'type': 'vless', 'detour': 'Z'},
        _c('ch', ['A', 'B', 'C']),
      ]);
      expect({for (final o in r) o.node: o.detour},
          {'B': null, 'C': 'Z'});
    });

    test('лист группы на позиции', () {
      final r = run([
        _n('A'),
        _n('X'),
        _n('Y'),
        _g('G', ['X', 'Y']),
        _c('ch', ['A', 'G']),
      ]);
      expect([for (final o in r) o.node], unorderedEquals(['X', 'Y']));
      expect(r.every((o) => o.setsDetour && o.via == 'G' && o.prev == 'A'),
          isTrue);
    });

    test('вложенная группа — лист любой глубины', () {
      final o = run([
        _n('A'),
        _n('X'),
        _g('inner', ['X']),
        _g('outer', ['inner']),
        _c('ch', ['A', 'outer']),
      ]).single;
      expect(o.node, 'X');
      expect(o.via, 'outer');
      expect(o.setsDetour, isTrue);
    });

    test('direct и block на позиции не считаются', () {
      expect(
          run([
            _n('A'),
            _n('direct', 'direct'),
            _n('block', 'block'),
            _g('G', ['direct', 'block']),
            _c('ch', ['A', 'G']),
          ]),
          isEmpty);
      expect(run([_n('A'), _n('direct', 'direct'), _c('ch', ['A', 'direct'])]),
          isEmpty);
    });

    test('выключенная цепочка (нет в списке) и выпавшая — ничего', () {
      final bodies =
          chainBodiesOf(_cfg([_n('A'), _n('B'), _c('ch', ['A', 'B'])]));
      expect(chainDetourOverrides(bodies, const [], includeSet: true),
          isEmpty);
      expect(
          run([
            _n('A'),
            _n('X'),
            _g('G', ['A', 'X']),
            _c('ch', ['A', 'G']),
          ]),
          isEmpty);
    });
  });

  // Эмулятор 13.12: узел на позиции 1 стоит не сам — его включает
  // Направление по фильтру. Текст обязан назвать Направление подписью и
  // узел внутри него, а не выдавать узел за позицию.
  test('конфликт через Направление: место называет Направление и узел', () {
    final c = _cfg([
      _n('E'),
      _n('J730'),
      _n('J1'),
      _g('vpn-2', ['J730', 'J1']),
      _c('ch731', ['E', 'J730']),
      _c('chain-1', ['vpn-2', 'J1']),
    ]);
    final f = checkChainTakeover(chainBodiesOf(c), ['ch731', 'chain-1'])
        .firstWhere((f) => f.fault == ChainTakeoverFault.otherChain);
    final label = directionLabelLookup(
        const [Direction(tag: 'vpn-2', label: 'VPN ②', isDetour: true)]);
    final msg = chainOnePathMessage(f, directionLabel: label)!;
    expect(msg, contains('(position 1 (direction "⚙ VPN ②" includes "J730"))'));
    expect(msg, contains('in chain "ch731" (position 2)'));
    // Группа, которая не Направление, — названа тегом.
    final plain = chainOnePathMessage(f)!;
    expect(plain, contains('position 1 (group "vpn-2" includes "J730")'));
    // Строка журнала сборки — тоже с местом внутри группы.
    expect(f.warning, contains('position 1, inside "vpn-2"'));
  });
}
