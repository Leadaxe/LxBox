import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/dependency_graph.dart';
import 'package:lxbox/services/chains/chain_takeover.dart'
    show chainDetourMapOf;

/// §355 — граф detour-зависимостей: health-правила и BFS-распространение.
void main() {
  /// Мини-конфиг инцидента 02.08.2026: dns `yandex_udp` → detour vpn-2
  /// (selector), в vpn-2 выбирается «RU»; плюс нода `chained` с прямым
  /// detour на «RU» и второе Направление vpn-9 поверх `chained` с dns `doh2`.
  String config({List<String> vpn2Members = const ['RU', 'DE']}) =>
      jsonEncode({
        'outbounds': [
          {'type': 'vless', 'tag': 'RU', 'server': '1.2.3.4'},
          {'type': 'vless', 'tag': 'DE', 'server': '5.6.7.8'},
          {'type': 'vless', 'tag': 'chained', 'detour': 'RU'},
          {'type': 'selector', 'tag': 'vpn-2', 'outbounds': vpn2Members},
          {
            'type': 'selector',
            'tag': 'vpn-9',
            'outbounds': ['chained', 'DE'],
          },
          {
            'type': 'urltest',
            'tag': 'auto-1',
            'outbounds': ['RU', 'DE'],
          },
        ],
        'endpoints': [
          {'type': 'wireguard', 'tag': 'wg-ep', 'detour': 'vpn-2'},
        ],
        'dns': {
          'servers': [
            {'type': 'udp', 'tag': 'yandex_udp', 'detour': 'vpn-2'},
            {'type': 'https', 'tag': 'doh2', 'detour': 'vpn-9'},
            {'type': 'udp', 'tag': 'plain', 'server': '8.8.8.8'},
          ],
        },
      });

  Map<String, Map<String, int>> delays(Map<String, int> flat) =>
      {'vpn-1': flat};

  test('репро инцидента: dead-нода, выбранная Направлением, заражает dns и ноды',
      () {
    final g = DependencyGraph.fromConfig(config());
    final sick = g.computeSick(
      selections: {'vpn-2': 'RU'},
      delays: delays({'RU': -1}),
    );
    expect(sick.keys, ['RU']);
    final tags = {for (final d in sick['RU']!) d.tag: d};
    // Прямой detour на корень — via null.
    expect(tags['chained']!.via, isNull);
    expect(tags['chained']!.kind, 'node');
    // Через Направление vpn-2 — via=vpn-2.
    expect(tags['yandex_udp']!.via, 'vpn-2');
    expect(tags['yandex_udp']!.isDns, isTrue);
    expect(tags['wg-ep']!.via, 'vpn-2');
    // chained болен → vpn-9 (selected=chained не задан) — doh2 НЕ заражён
    // без выбора chained в vpn-9.
    expect(tags.containsKey('doh2'), isFalse);
  });

  test('двухступенчатая цепочка: нода → Направление → нода → Направление → dns', () {
    final g = DependencyGraph.fromConfig(config());
    final sick = g.computeSick(
      selections: {'vpn-2': 'RU', 'vpn-9': 'chained'},
      delays: delays({'RU': -1}),
    );
    final tags = {for (final d in sick['RU']!) d.tag: d};
    expect(tags['doh2']!.via, 'vpn-9');
  });

  test('живой замер в любом Направлении снимает dead (консервативное правило)', () {
    final g = DependencyGraph.fromConfig(config());
    final sick = g.computeSick(
      selections: {'vpn-2': 'RU'},
      delays: {
        'vpn-1': {'RU': -1},
        'vpn-4': {'RU': 150},
      },
    );
    expect(sick, isEmpty);
  });

  test('нода без замеров — unknown, не тревожим', () {
    final g = DependencyGraph.fromConfig(config());
    final sick = g.computeSick(
      selections: {'vpn-2': 'RU'},
      delays: delays({'DE': 100}),
    );
    expect(sick, isEmpty);
  });

  test('dead-нода без зависимых — не корень', () {
    final g = DependencyGraph.fromConfig(config());
    // DE мертва, но выбор vpn-2 — RU (жива, замера нет), на DE никто не
    // ссылается detour'ом.
    final sick = g.computeSick(
      selections: {'vpn-2': 'RU'},
      delays: delays({'DE': -1}),
    );
    expect(sick, isEmpty);
  });

  test('urltest-Направление не болеет по выбору (самолечение §308)', () {
    final g = DependencyGraph.fromConfig(jsonEncode({
      'outbounds': [
        {'type': 'vless', 'tag': 'RU'},
        {'type': 'vless', 'tag': 'DE'},
        {
          'type': 'urltest',
          'tag': 'auto-x',
          'outbounds': ['RU', 'DE'],
        },
        {'type': 'vless', 'tag': 'onAuto', 'detour': 'auto-x'},
      ],
      'dns': {'servers': []},
    }));
    // Выбор auto-x=RU в selections подавать нельзя по контракту — но даже
    // если подали, selector-набора auto-x нет → выбор игнорируется.
    final sick = g.computeSick(
      selections: {'auto-x': 'RU'},
      delays: delays({'RU': -1}),
    );
    expect(sick, isEmpty);
  });

  test('urltest болен только при полностью мёртвом составе', () {
    final g = DependencyGraph.fromConfig(jsonEncode({
      'outbounds': [
        {'type': 'vless', 'tag': 'RU'},
        {'type': 'vless', 'tag': 'DE'},
        {
          'type': 'urltest',
          'tag': 'auto-x',
          'outbounds': ['RU', 'DE'],
        },
        {'type': 'vless', 'tag': 'onAuto', 'detour': 'auto-x'},
      ],
      'dns': {'servers': []},
    }));
    final sick = g.computeSick(
      selections: const {},
      delays: delays({'RU': -1, 'DE': -3}),
    );
    // Оба корня видят onAuto через мёртвый auto-x.
    expect(sick.keys, containsAll(['RU', 'DE']));
    expect(sick['RU']!.single.tag, 'onAuto');
    expect(sick['RU']!.single.via, 'auto-x');
  });

  test('смена выбора Направления на живую ноду снимает болезнь', () {
    final g = DependencyGraph.fromConfig(config());
    final sick = g.computeSick(
      selections: {'vpn-2': 'DE'},
      delays: delays({'RU': -1, 'DE': 120}),
    );
    // RU мертва, но выбор Направления — DE; зависимых через Направление нет. Прямой
    // detour chained на RU остаётся — RU корень с одним пострадавшим.
    expect(sick.keys, ['RU']);
    expect(sick['RU']!.map((d) => d.tag), ['chained']);
  });

  test('malformed JSON → пустой граф', () {
    final g = DependencyGraph.fromConfig('{broken');
    expect(g.isEmpty, isTrue);
    expect(g.computeSick(selections: const {}, delays: const {}), isEmpty);
  });

  test('directDependents отдаёт прямых зависимых без динамики', () {
    final g = DependencyGraph.fromConfig(config());
    expect(
      g.directDependents('vpn-2').map((d) => d.tag).toSet(),
      {'yandex_udp', 'wg-ep'},
    );
    expect(g.directDependents('RU').single.tag, 'chained');
  });

  /// Задача 761 (доработка 30.11): узел, которого перехватила цепочка, зависит
  /// от позиции перед ним, а не от собственного `detour`.
  group('перехват цепочкой', () {
    Map<String, dynamic> cfg({
      List<String> chain = const ['B', 'C'],
      bool withChain = true,
    }) =>
        {
          'outbounds': [
            {'type': 'socks', 'tag': 'A', 'server': '127.0.0.1'},
            {'type': 'socks', 'tag': 'B', 'server': '127.0.0.1'},
            {'type': 'socks', 'tag': 'C', 'server': '127.0.0.1', 'detour': 'A'},
            {'type': 'socks', 'tag': 'D', 'server': '127.0.0.1'},
            if (withChain) {'type': 'chain', 'tag': 'ch', 'outbounds': chain},
          ],
        };

    DependencyGraph graphOf(Map<String, dynamic> c) => DependencyGraph.fromConfig(
        jsonEncode(c),
        chainDetour: chainDetourMapOf(c));

    test('[B, C] при C.detour = A: от A никто не зависит, C зависит от B', () {
      final c = cfg();
      expect(chainDetourMapOf(c), {'C': (prev: 'B', chain: 'ch', position: 1)});
      final g = graphOf(c);
      expect(g.directDependents('A'), isEmpty);
      final dep = g.directDependents('B').single;
      expect(dep.tag, 'C');
      expect(dep.chain, 'ch');
      expect(dep.chainPosition, 1);
      final sick = g.computeSick(
          selections: const {}, delays: delays({'A': -1}));
      expect(sick, isEmpty);
    });

    test('мёртвая позиция B: C в пострадавших с цепочкой и позицией', () {
      final g = graphOf(cfg());
      final sick = g.computeSick(
          selections: const {}, delays: delays({'B': -1}));
      final c = sick['B']!.single;
      expect(c.tag, 'C');
      expect(c.chain, 'ch');
      expect(c.chainPosition, 1);
    });

    test('[B, D] без собственного detour: D зависит от B', () {
      final g = graphOf(cfg(chain: ['B', 'D']));
      expect(g.directDependents('B').map((d) => d.tag), ['D']);
      // C вне цепочки — по-прежнему зависит от A.
      expect(g.directDependents('A').map((d) => d.tag), ['C']);
    });

    test('[A, C] — detour равен позиции перед узлом: зависимость та же', () {
      final c = cfg(chain: ['A', 'C']);
      expect(chainDetourMapOf(c), isEmpty);
      expect(graphOf(c).directDependents('A').map((d) => d.tag), ['C']);
    });

    test('цепочки нет в собранном конфиге (выключена) — граф как раньше', () {
      final c = cfg(withChain: false);
      expect(chainDetourMapOf(c), isEmpty);
      expect(graphOf(c).directDependents('A').map((d) => d.tag), ['C']);
      expect(graphOf(c).directDependents('B'), isEmpty);
    });
  });
}
