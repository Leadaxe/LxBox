import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/connection_test.dart';
import 'package:lxbox/services/diagnostics/group_member.dart';
import 'package:lxbox/vpn/cc_channel.dart';

/// §779 — через какой узел группы прошла проверка: стадия `group`, иначе выбор
/// на старте. Правило общее с лаунчером.
void main() {
  TestStage group(int id, String subject, String selected, {String fallback = ''}) =>
      TestStage(
        id: id,
        parent: 0,
        kind: 'group',
        subject: subject,
        startMs: 0,
        durationMs: 0,
        result: StageResult.ok,
        error: '',
        attrs: [
          (key: 'selected', value: selected),
          if (fallback.isNotEmpty) (key: 'fallback_for', value: fallback),
        ],
      );

  test('узел — selected последней стадии group', () {
    final m = groupMemberFromStages([group(3, 'auto', 'DE'), group(7, 'auto', 'FR')], 'auto')!;
    expect(m.chain, 'FR');
    expect(m.atStart, isFalse);
    expect(m.fallbackFor, '');
  });

  test('повтор failover — fallback_for', () {
    final m = groupMemberFromStages(
        [group(3, 'auto', 'DE'), group(9, 'auto', 'FR', fallback: 'DE')], 'auto')!;
    expect(m.chain, 'FR');
    expect(m.fallbackFor, 'DE');
  });

  test('стадия внутренней группы — цепочка через стрелку', () {
    final m = groupMemberFromStages([group(4, 'proxy-out-auto', 'WARP')], 'proxy-out')!;
    expect(m.chain, 'proxy-out-auto → WARP');
  });

  TestStage dial(int id, String subject, String via) => TestStage(
        id: id, parent: 0, kind: 'dial', subject: subject, startMs: 0,
        durationMs: 0, result: StageResult.ok, error: '',
        attrs: [(key: 'type', value: 'vless'), (key: 'via_group', value: via)],
      );

  test('ручная группа: узел — subject стадии dial с via_group', () {
    expect(groupMemberFromStages([dial(3, 'CH #6', 'vpn-2')], 'vpn-2')!.chain, 'CH #6');
    expect(groupMemberFromStages([dial(3, 'CH #6', 'vpn-3,vpn-2')], 'vpn-3')!.chain,
        'vpn-2 → CH #6');
    expect(groupMemberFromStages([dial(3, 'CH #6', 'other')], 'vpn-2'), isNull);
  });

  // Ядро lx.44 (SPEC 139 §4): тест с тегом ручной группы пишет стадию `group`
  // на каждый selector цепочки, затем `dial` конечного узла с `via_group`.
  test('ручная группа, стадии lx.44: group на каждый selector и dial', () {
    final direct = groupMemberFromStages(
        [group(1, 'vpn-2', 'CH #6'), dial(2, 'CH #6', 'vpn-2')], 'vpn-2')!;
    expect(direct.chain, 'CH #6');
    expect(direct.atStart, isFalse);
    final nested = groupMemberFromStages([
      group(1, 'vpn-3', 'vpn-2'),
      group(2, 'vpn-2', 'CH #6'),
      dial(3, 'CH #6', 'vpn-3,vpn-2'),
    ], 'vpn-3')!;
    expect(nested.chain, 'vpn-2 → CH #6');
  });

  test('ручная группа без стадии group — attr inside', () {
    const dial = TestStage(
      id: 5, parent: 0, kind: 'tcp_connect', subject: '1.2.3.4:443', startMs: 0,
      durationMs: 0, result: StageResult.ok, error: '',
      attrs: [(key: 'inside', value: 'Proton')],
    );
    expect(groupMemberFromStages([dial], 'manual')!.chain, 'Proton');
  });

  test('стадии group нет — null', () {
    expect(groupMemberFromStages(const [], 'auto'), isNull);
  });

  test('выбор на старте разворачивает вложенные группы', () {
    const groups = [
      CcGroup(tag: 'proxy-out', type: 'selector', selectable: true, selected: 'proxy-out-auto', isExpand: false, items: []),
      CcGroup(tag: 'proxy-out-auto', type: 'urltest', selectable: false, selected: 'WARP', isExpand: false, items: []),
    ];
    final m = groupSelectionAtStart(groups, 'proxy-out')!;
    expect(m.chain, 'proxy-out-auto → WARP');
    expect(m.atStart, isTrue);
    expect(groupSelectionAtStart(groups, 'node-x'), isNull);
  });
}
