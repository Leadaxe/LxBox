import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/widgets/detour_target_picker.dart';

// Задача 782 W3 — пикер detour показывает корневые группы из ссылок
// (решение владельца 01.12.2026); группа, в составе которой носитель уже
// есть (напрямую или через раскрытие папки), не выбирается.

SocksSpec _node(String tag) => SocksSpec(
      id: 'id-$tag',
      tag: tag,
      label: tag,
      server: 'h.example',
      port: 1080,
      rawSource: '',
    );

void main() {
  final server = UserServer(
    id: 'srv',
    name: '',
    enabled: true,
    tagPrefix: '',
    detourPolicy: DetourPolicy.defaults,
    nodes: [_node('home'), _node('other')],
  );
  final folder = FolderServers(
    id: 'F1',
    name: 'Work',
    enabled: true,
    tagPrefix: '',
    detourPolicy: DetourPolicy.defaults,
    members: [FolderMember(raw: '', node: _node('de-1'))],
  );
  final groups = [
    const LinkGroup(tag: 'mine', members: [
      GroupMember.node(NodeLink(tag: 'home')),
    ]),
    LinkGroup(tag: 'viaFolder', members: [GroupMember.folder('F1')]),
    const LinkGroup(tag: 'free', members: [
      GroupMember.node(NodeLink(tag: 'other')),
    ]),
    const LinkGroup(tag: 'off', enabled: false),
  ];

  Future<DetourTarget?> open(WidgetTester tester, NodeLink holder,
      {required String tap}) async {
    final controller = SubscriptionController();
    controller.debugSetEntries([
      SubscriptionEntry(list: server),
      SubscriptionEntry(list: folder),
    ]);
    DetourTarget? result;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showDetourTargetPicker(
                context,
                controller: controller,
                linkGroups: groups,
                holder: [holder],
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // Выключенная группа — не цель.
    expect(find.byKey(const ValueKey('detour-group-off')), findsNothing);
    await tester.tap(find.text(tap));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('своя группа не выбирается, чужая — да', (tester) async {
    final none = await open(tester, const NodeLink(tag: 'home'), tap: 'mine');
    expect(none, isNull, reason: 'кольцо: тап не закрывает пикер');
    expect(find.text('leads back here'), findsOneWidget);
    await tester.tap(find.text('free'));
    await tester.pumpAndSettle();
  });

  testWidgets('группа с папкой, где лежит узел, — кольцо', (tester) async {
    final r = await open(tester, const NodeLink(folderId: 'F1', tag: 'de-1'),
        tap: 'viaFolder');
    expect(r, isNull);
    await tester.tap(find.text('free'));
    await tester.pumpAndSettle();
  });

  testWidgets('группа выбирается корневой ссылкой', (tester) async {
    final r = await open(tester, const NodeLink(tag: 'home'), tap: 'free');
    expect(r?.link, const NodeLink(tag: 'free'));
  });

  test('detourGroupLoops: прямой член и раскрытие папки', () {
    expect(
        detourGroupLoops('mine',
            holder: const [NodeLink(tag: 'home')],
            lists: [server, folder],
            linkGroups: groups),
        isTrue);
    expect(
        detourGroupLoops('viaFolder',
            holder: const [NodeLink(folderId: 'F1', tag: 'de-1')],
            lists: [server, folder],
            linkGroups: groups),
        isTrue);
    expect(
        detourGroupLoops('free',
            holder: const [NodeLink(tag: 'home')],
            lists: [server, folder],
            linkGroups: groups),
        isFalse);
  });
}
