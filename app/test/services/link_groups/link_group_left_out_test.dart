import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/services/link_groups/link_group_graph.dart';

// Задача 782, проверка на эмуляторе: ⚠ «выпал на последней сборке» на экране
// группы. Член-контейнер выпал, только если в группу не попал ни один его
// узел.
void main() {
  final folder = GroupMember.folder('F1');
  const name = 'folder "Work"';

  test('контейнер: выпал один его узел — контейнер в сборке', () {
    expect(linkGroupMemberLeftOut(folder, name, ['de-1', 'de-2'], {'de-2'}),
        isFalse);
  });

  test('контейнер: выпали все узлы или он сам по имени — выпал', () {
    expect(
        linkGroupMemberLeftOut(
            folder, name, ['de-1', 'de-2'], {'de-1', 'de-2'}),
        isTrue);
    expect(linkGroupMemberLeftOut(folder, name, ['de-1'], {name}), isTrue);
    expect(linkGroupMemberLeftOut(folder, name, const [], {'x'}), isFalse);
  });

  test('узел: выпал по своему тегу', () {
    const node = GroupMember.node(NodeLink(folderId: 'F1', tag: 'de-2'));
    expect(linkGroupMemberLeftOut(node, 'de-2', ['de-2'], {'de-2'}), isTrue);
    expect(linkGroupMemberLeftOut(node, 'de-2', ['de-2'], {'de-1'}), isFalse);
  });
}
