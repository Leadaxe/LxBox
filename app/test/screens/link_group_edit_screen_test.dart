import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/link_group_edit_screen.dart';
import 'package:lxbox/services/builder/node_link_pool.dart';
import 'package:lxbox/services/settings_storage.dart'
    show LinkGroupDeleteImpact;
import 'package:lxbox/widgets/outbound_picker.dart';

// Задача 782 W3 — экран группы из ссылок (group-screen): строки-ссылки с
// местом и ⚠, «Add member» кладёт ссылку в конец, сохранение возвращает
// группу, режим — общая сетка, удаление называет группы, где она стоит.

SocksSpec _node(String tag) => SocksSpec(
      id: 'id-$tag',
      tag: tag,
      label: tag,
      server: 'h.example',
      port: 1080,
      rawSource: '',
    );

final _server = UserServer(
  id: 'srv',
  name: '',
  enabled: true,
  tagPrefix: '',
  detourPolicy: DetourPolicy.defaults,
  nodes: [_node('home')],
);

final _folder = FolderServers(
  id: 'F1',
  name: 'Work',
  enabled: true,
  tagPrefix: '',
  detourPolicy: DetourPolicy.defaults,
  members: [FolderMember(raw: '', node: _node('de-1'))],
);

const _directions = [Direction(tag: 'vpn-1', label: 'VPN')];

Future<LinkGroupEditResult?> _pump(
  WidgetTester tester,
  LinkGroup group, {
  List<LinkGroup> others = const [],
  List<NodeWarning> warnings = const [],
  LinkGroupDeleteImpact? impact,
  Future<void> Function()? act,
}) async {
  tester.view.physicalSize = const Size(900, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final groups = [group, ...others];
  LinkGroupEditResult? result;
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => ElevatedButton(
        onPressed: () async {
          result = await Navigator.push<LinkGroupEditResult>(
            context,
            MaterialPageRoute(
              builder: (_) => LinkGroupEditScreen(
                initial: group,
                entries: [
                  SubscriptionEntry(list: _server),
                  SubscriptionEntry(list: _folder),
                ],
                directions: _directions,
                groups: groups,
                pool: computeNodeLinkPool([_server, _folder],
                    directions: _directions,
                    linkGroupTags: [for (final g in groups) g.tag]),
                buildWarnings: warnings,
                takenTags: const ['vpn-1', 'home'],
                deleteImpact: impact == null ? null : () async => impact,
              ),
            ),
          );
        },
        child: const Text('open'),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  if (act != null) await act();
  return result;
}

void main() {
  testWidgets('строки-ссылки: место, ⚠ Not found и выпавший на сборке',
      (tester) async {
    await _pump(
      tester,
      LinkGroup(tag: 'g1', members: [
        GroupMember.direction('vpn-1'),
        const GroupMember.node(NodeLink(folderId: 'F1', tag: 'de-1')),
        const GroupMember.node(NodeLink(tag: 'ghost')),
        GroupMember.folder('F1'),
      ]),
      warnings: const [
        RegistryWarning(
            code: 'group_member_dropped',
            params: {'tag': 'g1', 'member': 'de-1'},
            ownerTag: 'g1'),
      ],
    );
    expect(find.text('Auto group · g1'), findsOneWidget);
    expect(find.text('Direction'), findsOneWidget);
    expect(find.text('Folder · Work · ⚠ Left out of the last build'),
        findsWidgets);
    expect(find.text('Server · ⚠ Not found'), findsOneWidget);
    expect(find.text('All nodes of this folder'), findsOneWidget);
  });

  testWidgets('Add member кладёт ссылку в конец; Save возвращает группу',
      (tester) async {
    final r = await _pump(tester, const LinkGroup(tag: 'g1'), act: () async {
      await tester.tap(find.text('Add member'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('member-branch-nodes')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('home').last);
      await tester.pumpAndSettle();
      expect(find.text('Server'), findsOneWidget);
      // Новая группа — priority failover; переключаем на fastest.
      await tester.tap(find.text('fastest node'));
      await tester.pumpAndSettle();
      expect(find.text('Tolerance (ms)'), findsOneWidget);
      await tester.tap(find.byTooltip('Save'));
      await tester.pumpAndSettle();
    });
    expect(r?.saved?.members, const [GroupMember.node(NodeLink(tag: 'home'))]);
    expect(r?.saved?.params.mode, UrltestMode.fastest);
  });

  testWidgets('занятое имя запирает сохранение', (tester) async {
    await _pump(tester, const LinkGroup(tag: 'g1'), act: () async {
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'home');
      await tester.pump();
      expect(
          find.text(
              'This name is already taken by a server, chain, group or direction'),
          findsOneWidget);
    });
  });

  testWidgets('удаление: подтверждение называет группы, где она стоит',
      (tester) async {
    final r = await _pump(tester, const LinkGroup(tag: 'g1'), others: const [
      LinkGroup(tag: 'outer', members: [GroupMember.node(NodeLink(tag: 'g1'))]),
    ], act: () async {
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete auto group'));
      await tester.pumpAndSettle();
      expect(find.textContaining('"outer"'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
    });
    expect(r?.wasDeleted, isTrue);
  });

  // Задача 783 — правила, route_final и DNS на группу: выбор одной цели
  // замены (по умолчанию vpn-1) вместо висячей цели.
  testWidgets(
      'удаление: подтверждение называет detour, правила и DNS и даёт '
      'выбор цели', (tester) async {
    final r = await _pump(tester, const LinkGroup(tag: 'g1'),
        impact: (
          rules: const ['Streaming', '#3'],
          routeFinal: true,
          dnsServers: const ['Cloudflare DoH'],
          detours: const ['Work'],
        ), act: () async {
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete auto group'));
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      for (final name in const [
        '"Streaming"',
        '"#3"',
        '"Cloudflare DoH"',
        '"Work"',
      ]) {
        expect(find.descendant(of: dialog, matching: find.textContaining(name)),
            findsOneWidget);
      }
      final picker = find.byKey(const ValueKey('delete-retarget-picker'));
      expect(picker, findsOneWidget);
      expect(tester.widget<OutboundPicker>(picker).value, 'vpn-1');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
    });
    expect(r?.wasDeleted, isTrue);
    expect(r?.deleteTarget, 'vpn-1');
  });

  testWidgets('удаление без правил, route_final и DNS — без выбора цели',
      (tester) async {
    final r = await _pump(tester, const LinkGroup(tag: 'g1'),
        impact: (
          rules: const <String>[],
          routeFinal: false,
          dnsServers: const <String>[],
          detours: const ['Work'],
        ), act: () async {
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete auto group'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('delete-retarget-picker')),
          findsNothing);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
    });
    expect(r?.wasDeleted, isTrue);
  });
}
