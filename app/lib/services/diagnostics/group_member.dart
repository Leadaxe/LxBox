import '../../vpn/cc_channel.dart';
import 'connection_test.dart';

/// §779 — через какой узел группы прошла проверка.
///
/// Источник — стадия `group` теста соединения ядра (`selected`; при повторе
/// failover — `fallback_for`, SPEC 168). Нет стадии (STUN с явным тегом идёт
/// без стадий, сбой до выбора) — выбор группы на старте из `GetGroups`.
/// Правило общее с лаунчером.
class GroupMember {
  const GroupMember({
    required this.chain,
    this.fallbackFor = '',
    this.atStart = false,
  });

  /// Узел; у вложенной группы — `группа → узел` (разделитель ` → `).
  final String chain;

  /// Узел, чей dial упал перед повтором failover; пусто — повтора не было.
  final String fallbackFor;

  /// Выбор группы на момент старта, а не узел из стадий.
  final bool atStart;
}

/// Разделитель цепочки групп — как у лаунчера.
const kGroupChainSeparator = ' → ';

/// Участник по стадиям:
/// 1. `selected` последней (наибольший id) стадии `group`; если её subject — не
///    проверяемая группа, перед узлом — эта группа;
/// 2. стадии `group` нет (ручная группа прямо на узлы: ядро пишет только
///    `dial` type=selector) — attr `inside` последней стадии, где он есть и
///    не равен тегу группы.
GroupMember? groupMemberFromStages(Iterable<TestStage> stages, String groupTag) {
  TestStage? last;
  TestStage? inside;
  for (final s in stages) {
    final ins = s.attr('inside');
    if (ins.isNotEmpty && ins != groupTag && (inside == null || s.id > inside.id)) {
      inside = s;
    }
    if (s.kind != 'group' || s.attr('selected').isEmpty) continue;
    if (last == null || s.id > last.id) last = s;
  }
  if (last == null) {
    return inside == null ? null : GroupMember(chain: inside.attr('inside'));
  }
  final selected = last.attr('selected');
  return GroupMember(
    chain: last.subject == groupTag
        ? selected
        : '${last.subject}$kGroupChainSeparator$selected',
    fallbackFor: last.attr('fallback_for'),
  );
}

/// Выбор группы [tag] на старте: `selected`, пока это тоже группа (не больше 8
/// шагов). `null` — тег не группа ядра (обычный узел) или группы не получить.
GroupMember? groupSelectionAtStart(List<CcGroup> groups, String tag) {
  final byTag = {for (final g in groups) g.tag: g};
  var g = byTag[tag];
  if (g == null) return null;
  final chain = <String>[];
  for (var i = 0; i < 8 && g != null; i++) {
    final sel = g.selected;
    if (sel.isEmpty) break;
    chain.add(sel);
    g = byTag[sel];
  }
  if (chain.isEmpty) return null;
  return GroupMember(chain: chain.join(kGroupChainSeparator), atStart: true);
}
