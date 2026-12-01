import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/services/chains/chain_form_validation.dart';
import 'package:lxbox/services/chains/chain_hop_candidate.dart';

// §393 C6 — валидация формы цепочки. ФОРМА — ЕДИНСТВЕННЫЙ РУБЕЖ (§393 L4):
// `sing-box check` ошибки старта не ловит, ядро отвергает конфиг ЦЕЛИКОМ, и
// пользователь остаётся без VPN, а не без одного маршрута.
//
// Тесты сверяют КОДЫ и УРОВНИ находок, не тексты: подпись меняется, инвариант
// нет (AGENTS.md — тестов на формат UI-строк не писать).

/// Тело vless-узла с REALITY: реестр (`tls.reality.enabled` requires
/// `tls.utls.enabled` с `set`) требует у него путь `tls.utls`.
Map<String, dynamic> _realityBody(String tag) => {
      'type': 'vless',
      'tag': tag,
      'server': '203.0.113.7',
      'server_port': 443,
      'uuid': 'b831381d-6324-4d53-ad4f-8cda48b30811',
      'tls': {
        'enabled': true,
        'server_name': 'example.com',
        'utls': {'enabled': true, 'fingerprint': 'chrome'},
        'reality': {
          'enabled': true,
          'public_key': 'jNXHt1yRo0vDuchQlIP6Z0ZvjT3KtzVI-T4E7RoLJS0',
          'short_id': '0123abcd',
        },
      },
    };

ChainHopCandidate _node(String tag,
        {bool reality = false, bool detour = false}) =>
    ChainHopCandidate(
        tag: tag,
        kind: ChainHopKind.node,
        body: reality ? _realityBody(tag) : null,
        detour: detour,
        outboundType: 'vless');

ChainHopCandidate _tunnel(String tag, {ChainHopKind kind = ChainHopKind.node}) =>
    ChainHopCandidate(
        tag: tag,
        kind: kind,
        outboundType: kind == ChainHopKind.node ? 'wireguard' : '');

ChainHopCandidate _chain(String tag, {bool below = false}) =>
    ChainHopCandidate(tag: tag, kind: ChainHopKind.chain, below: below);

ChainFormContext _ctx(
  List<ChainHopCandidate> cands, {
  bool targetsKnown = true,
  Set<String> taken = const {},
  String originalTag = 'via-de',
}) =>
    ChainFormContext(
      candidates: chainHopLookup(cands),
      targetsKnown: targetsKnown,
      takenTags: taken,
      originalTag: originalTag,
    );

Set<ChainIssueCode> _codes(List<ChainFormIssue> issues) =>
    issues.map((i) => i.code).toSet();

ChainFormIssue? _find(List<ChainFormIssue> issues, ChainIssueCode code) {
  for (final i in issues) {
    if (i.code == code) return i;
  }
  return null;
}

void main() {
  group('здоровая цепочка', () {
    test('две живые позиции — ни находок, ни запрета на сохранение', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['home', 'de-exit']),
        _ctx([_node('home'), _node('de-exit')]),
      );
      expect(issues, isEmpty);
      expect(chainFormCanSave(issues), isTrue);
    });
  });

  group('инварианты ядра — блокирующие', () {
    test('одна позиция: ядро односкачковую цепочку отвергает', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['home']),
        _ctx([_node('home')]),
      );
      expect(_codes(issues), contains(ChainIssueCode.tooFewHops));
      expect(_find(issues, ChainIssueCode.tooFewHops)!.level,
          ChainIssueLevel.blocking);
      expect(chainFormCanSave(issues), isFalse);
    });

    test('пустая позиция блокирует (приезжает из restore, формой не набрать)',
        () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['home', '  ']),
        _ctx([_node('home')]),
      );
      expect(_codes(issues), contains(ChainIssueCode.emptyHop));
      expect(chainFormCanSave(issues), isFalse);
    });

    test('дубль позиции блокирует и называет повторившийся тег', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['home', 'de', 'home']),
        _ctx([_node('home'), _node('de')]),
      );
      final dup = _find(issues, ChainIssueCode.duplicateHop);
      expect(dup, isNotNull);
      expect(dup!.level, ChainIssueLevel.blocking);
      expect(dup.hops, ['home']);
      expect(chainFormCanSave(issues), isFalse);
    });

    test('самоссылка блокирует отдельным кодом, а не «дублем»', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['home', 'via-de']),
        _ctx([_node('home')]),
      );
      expect(_codes(issues), contains(ChainIssueCode.selfReference));
      expect(_find(issues, ChainIssueCode.selfReference)!.level,
          ChainIssueLevel.blocking);
      expect(chainFormCanSave(issues), isFalse);
    });

    test('вложенная цепочка позицией 0 законна', () {
      // Звено — это «узел через предыдущую позицию»; первая позиция звеном не
      // является, и цепочка там пересобираться не должна.
      final issues = validateChainForm(
        const ChainFormState(tag: 'outer', hops: ['inner', 'de-exit']),
        _ctx([_chain('inner'), _node('de-exit')], originalTag: 'outer'),
      );
      expect(_codes(issues), isNot(contains(ChainIssueCode.nestedNotFirst)));
      expect(chainFormCanSave(issues), isTrue);
    });

    test('вложенная цепочка позицией ≥1 блокирует (check это НЕ ловит)', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'outer', hops: ['home', 'inner']),
        _ctx([_node('home'), _chain('inner')], originalTag: 'outer'),
      );
      final nested = _find(issues, ChainIssueCode.nestedNotFirst);
      expect(nested, isNotNull);
      expect(nested!.level, ChainIssueLevel.blocking);
      expect(nested.hops, ['inner']);
      expect(chainFormCanSave(issues), isFalse);
    });

    test('ссылка на цепочку НИЖЕ по списку блокирует (циклы исключены порядком)',
        () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'outer', hops: ['later', 'de-exit']),
        _ctx([_chain('later', below: true), _node('de-exit')],
            originalTag: 'outer'),
      );
      final fwd = _find(issues, ChainIssueCode.forwardChainReference);
      expect(fwd, isNotNull);
      expect(fwd!.level, ChainIssueLevel.blocking);
      expect(fwd.hops, ['later']);
      expect(chainFormCanSave(issues), isFalse);
    });

    test('цепочка ВЫШЕ по списку — законная позиция', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'outer', hops: ['earlier', 'de-exit']),
        _ctx([_chain('earlier'), _node('de-exit')], originalTag: 'outer'),
      );
      expect(_codes(issues),
          isNot(contains(ChainIssueCode.forwardChainReference)));
      expect(chainFormCanSave(issues), isTrue);
    });
  });

  // §761 — один путь на узел: что сборка не разведёт копиями, форма запирает.
  group('один путь на узел или группу', () {
    ({String section, Map<String, dynamic> body}) ob(Map<String, dynamic> b) =>
        (section: 'outbounds', body: b);
    final bodies = {
      'home': ob({'tag': 'home', 'type': 'vless'}),
      'de': ob({'tag': 'de', 'type': 'vless'}),
      'vpn-1': ob({
        'tag': 'vpn-1',
        'type': 'selector',
        'outbounds': ['home', 'de'],
      }),
      'wg': (section: 'endpoints', body: {'tag': 'wg', 'type': 'wireguard'}),
      'other': ob({
        'tag': 'other',
        'type': 'chain',
        'outbounds': ['de', 'wg'],
      }),
    };

    test('WireGuard на позиции ≥ 1 другой цепочки — ошибка, называет обе', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'mine', hops: ['home', 'wg']),
        ChainFormContext(bodies: bodies),
      );
      final i = _find(issues, ChainIssueCode.onePath)!;
      expect(i.level, ChainIssueLevel.blocking);
      expect(i.message, contains('"wg"'));
      expect(i.message, contains('"other"'));
      expect(i.message, contains('in chain "mine" (position 2)'));
      expect(i.message, isNot(contains('here')));
      expect(i.message, contains('make a copy'));
      expect(chainFormCanSave(issues), isFalse);
    });

    test('узел с фиксированным портом на позиции 2 — ошибка с подсказкой', () {
      final withPort = {
        ...bodies,
        'wgp': (
          section: 'endpoints',
          body: {'tag': 'wgp', 'type': 'wireguard', 'listen_port': 51820},
        ),
      };
      final issues = validateChainForm(
        const ChainFormState(tag: 'mine', hops: ['home', 'wgp']),
        ChainFormContext(bodies: withPort),
      );
      final i = _find(issues, ChainIssueCode.onePath)!;
      expect(i.level, ChainIssueLevel.blocking);
      expect(
          i.message,
          '"wgp" at position 2 of chain "mine" has a fixed local port '
          '(listen_port) — remove the port from the node, or put a copy of '
          'the node without the port at this position.');
      expect(i.hops, ['wgp']);
      expect(chainFormCanSave(issues), isFalse);
    });

    test('[home, vpn-1{home, de}] — ошибка с подсказкой про копию vpn-1', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'mine', hops: ['home', 'vpn-1']),
        ChainFormContext(bodies: bodies),
      );
      final i = _find(issues, ChainIssueCode.onePath)!;
      expect(i.message, contains('make a copy of "vpn-1" without "home"'));
      expect(i.hops, containsAll(['home', 'vpn-1']));
    });

    test('общий вход с другой цепочкой — не ошибка', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'mine', hops: ['de', 'home']),
        ChainFormContext(bodies: bodies),
      );
      expect(_codes(issues), isNot(contains(ChainIssueCode.onePath)));
    });
  });

  // Доработка 29.11 (LxBox#233) — цепочка заменила собственный detour узла:
  // предупреждение на узел, сохранение не блокируется.
  group('detour заменён цепочкой', () {
    ({String section, Map<String, dynamic> body}) ob(Map<String, dynamic> b) =>
        (section: 'outbounds', body: b);
    final bodies = {
      'A': ob({'tag': 'A', 'type': 'vless'}),
      'B': ob({'tag': 'B', 'type': 'vless'}),
      'Z': ob({'tag': 'Z', 'type': 'vless'}),
      'C': ob({'tag': 'C', 'type': 'vless', 'detour': 'Z'}),
      'X': ob({'tag': 'X', 'type': 'vless', 'detour': 'Z'}),
      'G': ob({
        'tag': 'G',
        'type': 'selector',
        'outbounds': ['X'],
      }),
    };

    test('узел позиции 3 со своим detour — предупреждение, не блок', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'mine', hops: ['A', 'B', 'C']),
        ChainFormContext(
          bodies: bodies,
          candidates: chainHopLookup([
            _node('A'),
            _node('B'),
            _node('C', detour: true),
          ]),
        ),
      );
      final w = _find(issues, ChainIssueCode.detourReplaced)!;
      expect(w.level, ChainIssueLevel.warning);
      expect(w.hops, ['C']);
      expect(issues.where((i) => i.hops.contains('C')), hasLength(1),
          reason: 'на узел — одна плашка');
      expect(chainFormCanSave(issues), isTrue);
      final o = chainFormDetourOverrides(
              const ChainFormState(tag: 'mine', hops: ['A', 'B', 'C']), bodies)
          .single;
      expect((o.node, o.position, o.detour, o.prev), ('C', 2, 'Z', 'B'));
    });

    test('лист группы на позиции — находка через группу', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'mine', hops: ['A', 'G']),
        ChainFormContext(bodies: bodies),
      );
      final w = _find(issues, ChainIssueCode.detourReplaced)!;
      expect(w.hops, ['G']);
    });

    test('detour равен позиции ниже — без находки', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'mine', hops: ['Z', 'C']),
        ChainFormContext(bodies: bodies),
      );
      expect(_codes(issues), isNot(contains(ChainIssueCode.detourReplaced)));
    });

    test('выключенная цепочка — без находки', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'mine', hops: ['A', 'C'], enabled: false),
        ChainFormContext(bodies: bodies),
      );
      expect(_codes(issues), isNot(contains(ChainIssueCode.detourReplaced)));
    });

    test('узел без своего detour — в редакторе строки нет', () {
      // Прописать detour позициям — назначение цепочки; об этом говорит
      // только экран узла.
      final issues = validateChainForm(
        const ChainFormState(tag: 'mine', hops: ['A', 'B']),
        ChainFormContext(bodies: bodies),
      );
      expect(issues, isEmpty);
    });

    test('цепочка с блокирующей находкой — без находки', () {
      final issues = validateChainForm(
        const ChainFormState(tag: '', hops: ['A', 'C']),
        ChainFormContext(bodies: bodies),
      );
      expect(_codes(issues), contains(ChainIssueCode.tagEmpty));
      expect(_codes(issues), isNot(contains(ChainIssueCode.detourReplaced)));
    });
  });

  group('detour (T7) — зависит от позиции', () {
    test('детур позиции 0 — ПРЕДУПРЕЖДЕНИЕ, сохранять не мешает', () {
      // Узел идёт в сеть как есть, вместе со своим детуром: реальный путь
      // ДЛИННЕЕ показанного. Это работает, и запрещать нечего.
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['home', 'de-exit']),
        _ctx([_node('home', detour: true), _node('de-exit')]),
      );
      final w = _find(issues, ChainIssueCode.detourAtEntry);
      expect(w, isNotNull);
      expect(w!.level, ChainIssueLevel.warning);
      expect(w.blocks, isFalse);
      expect(chainFormCanSave(issues), isTrue);
    });

    test('детур позиций ≥1 без тел конфига — справки нет', () {
      // Решения 30.11: справку `detour не действует` сняли; о замене detour
      // говорит только detourReplaced, а он считается по телам конфига.
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['home', 'de-exit']),
        _ctx([_node('home'), _node('de-exit', detour: true)]),
      );
      expect(issues, isEmpty);
    });

    test('детур и на входе, и на звене — только находка входа', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['home', 'de-exit']),
        _ctx([_node('home', detour: true), _node('de-exit', detour: true)]),
      );
      expect(_codes(issues), {ChainIssueCode.detourAtEntry});
      expect(chainFormCanSave(issues), isTrue);
    });
  });

  // §760 снято (ядро v1.14.4-lx.37-rc.2 узлы на позициях не копирует):
  // туннель на позиции ≥1 — не находка.
  test('WG-узел второй позицией — без находки про туннель', () {
    final issues = validateChainForm(
      const ChainFormState(tag: 'via-wg', hops: ['home', 'wg-nl']),
      _ctx([_node('home'), _tunnel('wg-nl')]),
    );
    // Остаётся только находка про UDP-туннель за TCP-позицией.
    expect(_codes(issues), {ChainIssueCode.wgBehindTcpHop});
  });

  group('потерянные позиции', () {
    test('исчезнувший тег — предупреждение с перечнем, сохранять не мешает', () {
      // Запереть форму значило бы не дать починить ровно ту цепочку, которую
      // пользователь пришёл чинить.
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['home', 'gone', 'de-exit']),
        _ctx([_node('home'), _node('de-exit')]),
      );
      final m = _find(issues, ChainIssueCode.missingHops);
      expect(m, isNotNull);
      expect(m!.level, ChainIssueLevel.warning);
      expect(m.hops, ['gone']);
      expect(chainFormCanSave(issues), isTrue);
    });

    test('снимок целей не готов — о потере молчим', () {
      // Объявить позиции потерянными до загрузки конфига значило бы покрасить
      // красным рабочую цепочку.
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['home', 'de-exit']),
        _ctx(const [], targetsKnown: false),
      );
      expect(_codes(issues), isNot(contains(ChainIssueCode.missingHops)));
    });

    test('перечислены ВСЕ пропавшие, а не первая', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['gone-a', 'gone-b']),
        _ctx([_node('home')]),
      );
      expect(_find(issues, ChainIssueCode.missingHops)!.hops,
          ['gone-a', 'gone-b']);
    });
  });

  group('имя цепочки', () {
    test('пустой тег блокирует', () {
      final issues = validateChainForm(
        const ChainFormState(tag: '', hops: ['a', 'b']),
        _ctx([_node('a'), _node('b')], originalTag: ''),
      );
      expect(_codes(issues), contains(ChainIssueCode.tagEmpty));
      expect(chainFormCanSave(issues), isFalse);
    });

    test('занятый тег блокирует: два outbound\'а с одним именем ядро отвергает',
        () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'vpn-1', hops: ['a', 'b']),
        _ctx([_node('a'), _node('b')],
            taken: {'vpn-1'}, originalTag: 'via-de'),
      );
      expect(_codes(issues), contains(ChainIssueCode.tagTaken));
      expect(chainFormCanSave(issues), isFalse);
    });

    test('своё же имя занятым не считается', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['a', 'b']),
        _ctx([_node('a'), _node('b')], taken: {'via-de'}),
      );
      expect(_codes(issues), isNot(contains(ChainIssueCode.tagTaken)));
      expect(chainFormCanSave(issues), isTrue);
    });
  });

  group('порядок показа', () {
    test('блокирующие идут раньше мягких', () {
      final issues = validateChainForm(
        const ChainFormState(tag: 'via-de', hops: ['home']),
        _ctx([_node('home', detour: true)]),
      );
      expect(issues.first.level, ChainIssueLevel.blocking);
      expect(issues.last.blocks, isFalse);
    });
  });
}
