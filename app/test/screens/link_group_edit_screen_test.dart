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
  Future<void> Function(SubscriptionEntry e)? hydrate,
  List<SubscriptionEntry> extraEntries = const [],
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
                  ...extraEntries,
                ],
                directions: _directions,
                groups: groups,
                pool: computeNodeLinkPool([_server, _folder],
                    directions: _directions,
                    linkGroupTags: [for (final g in groups) g.tag]),
                buildWarnings: warnings,
                takenTags: const ['vpn-1', 'home'],
                deleteImpact: impact == null ? null : () async => impact,
                hydrate: hydrate,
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

/// W6 — переход на вкладку [label] («Settings» / «Members · N»).
Future<void> _tab(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(Tab, label));
  await tester.pumpAndSettle();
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
    // W6 — группа с участниками открывается на Settings.
    expect(find.widgetWithText(TextField, 'Name'), findsOneWidget);
    await _tab(tester, 'Members · 4');
    expect(find.text('Direction'), findsOneWidget);
    expect(find.text('Folder · Work · ⚠ Left out of the last build'),
        findsOneWidget);
    expect(find.text('Server · ⚠ Not found'), findsOneWidget);
    // Строка контейнера: заголовок — имя, вторая строка — фильтр и счёт.
    expect(find.text('Work'), findsOneWidget);
    expect(
        find.text(
            'Folder · all nodes · 1 nodes · ⚠ Left out of the last build'),
        findsOneWidget);
  });

  group('033 P11 — окно «Nodes from»', () {
    Future<void> openFolderWindow(WidgetTester tester) async {
      await tester.tap(find.text('Add member'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('member-branch-F1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nodes of this folder…'));
      await tester.pumpAndSettle();
      expect(find.text('Nodes from Work'), findsOneWidget);
    }

    Finder field() => find.byKey(const ValueKey('member-filter-field'));
    FilledButton apply(WidgetTester tester) => tester
        .widget<FilledButton>(find.byKey(const ValueKey('member-filter-apply')));

    testWidgets('счёт, невалидная регулярка, Add; повтор не добавляется',
        (tester) async {
      final r =
          await _pump(tester, const LinkGroup(tag: 'g1'), act: () async {
        await openFolderWindow(tester);
        expect(find.text('matched: 1 / 1 nodes'), findsOneWidget);
        await tester.enterText(field(), '(');
        await tester.pump();
        expect(find.text('Invalid regex'), findsOneWidget);
        expect(apply(tester).onPressed, isNull);
        await tester.enterText(field(), 'zz');
        await tester.pump();
        expect(find.text('No nodes match'), findsOneWidget);
        await tester.enterText(field(), 'DE');
        await tester.pump();
        expect(find.text('matched: 1 / 1 nodes'), findsOneWidget);
        expect(apply(tester).onPressed, isNotNull);
        await tester.tap(find.byKey(const ValueKey('member-filter-apply')));
        await tester.pumpAndSettle();
        expect(find.text('Folder · only DE · 1 nodes'), findsOneWidget);

        // Тот же член ещё раз — строка не дублируется.
        await openFolderWindow(tester);
        await tester.enterText(field(), 'DE');
        await tester.tap(find.byKey(const ValueKey('member-filter-apply')));
        await tester.pumpAndSettle();
        expect(find.text('Folder · only DE · 1 nodes'), findsOneWidget);

        // Тот же контейнер с инверсией — вторая строка, ⚠ нет совпадений.
        await openFolderWindow(tester);
        await tester.enterText(field(), 'DE');
        await tester.tap(find.byKey(const ValueKey('member-filter-invert')));
        await tester.pump();
        expect(find.text('No nodes match'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('member-filter-apply')));
        await tester.pumpAndSettle();
        expect(
            find.text('Folder · except DE · 0 nodes · ⚠ No nodes match now'),
            findsOneWidget);
        await tester.tap(find.byTooltip('Save'));
        await tester.pumpAndSettle();
      });
      expect(r?.saved?.members, [
        GroupMember.folder('F1', filter: 'DE'),
        GroupMember.folder('F1', filter: 'DE', invert: true),
      ]);
    });

    testWidgets('тап по строке правит фильтр; ⚠ Invalid filter',
        (tester) async {
      final r = await _pump(
          tester,
          LinkGroup(tag: 'g1', members: [
            GroupMember.folder('F1', filter: '('),
          ]), act: () async {
        await _tab(tester, 'Members · 1');
        expect(find.text('Folder · only ( · ⚠ Invalid filter'),
            findsOneWidget);
        await tester.tap(find.text('Work'));
        await tester.pumpAndSettle();
        expect(find.text('Save'), findsOneWidget);
        await tester.enterText(field(), '');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('member-filter-apply')));
        await tester.pumpAndSettle();
        expect(find.text('Folder · all nodes · 1 nodes'), findsOneWidget);
        await tester.tap(find.byTooltip('Save'));
        await tester.pumpAndSettle();
      });
      expect(r?.saved?.members, [GroupMember.folder('F1')]);
    });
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
      expect(find.widgetWithText(Tab, 'Members · 1'), findsOneWidget);
      // Новая группа — priority failover; переключаем на fastest.
      await _tab(tester, 'Settings');
      await tester.tap(find.text('fastest node'));
      await tester.pumpAndSettle();
      expect(find.text('Tolerance (ms)'), findsOneWidget);
      await tester.tap(find.byTooltip('Save'));
      await tester.pumpAndSettle();
    });
    expect(r?.saved?.members, const [GroupMember.node(NodeLink(tag: 'home'))]);
    expect(r?.saved?.params.mode, UrltestMode.fastest);
  });

  testWidgets('W6: новая группа — Members; правки обеих вкладок сохраняет ✓',
      (tester) async {
    final r = await _pump(tester, const LinkGroup(tag: 'g1'), act: () async {
      // Пустая группа открывается на Members.
      expect(find.text('Add member'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Name'), findsNothing);
      await _tab(tester, 'Settings');
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'grp');
      await tester.pump();
      await _tab(tester, 'Members · 0');
      await tester.tap(find.text('Add member'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('member-branch-nodes')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('home').last);
      await tester.pumpAndSettle();
      // Правка имени пережила переход между вкладками.
      await _tab(tester, 'Settings');
      expect(find.widgetWithText(TextField, 'grp'), findsOneWidget);
      await tester.tap(find.byTooltip('Save'));
      await tester.pumpAndSettle();
    });
    expect(r?.saved?.tag, 'grp');
    expect(r?.saved?.members, const [GroupMember.node(NodeLink(tag: 'home'))]);
  });

  testWidgets('W6: плашка «Not in the last build» видна на обеих вкладках',
      (tester) async {
    await _pump(
      tester,
      LinkGroup(tag: 'g1', members: [GroupMember.direction('vpn-1')]),
      warnings: const [
        RegistryWarning(
            code: 'group_empty', params: {'tag': 'g1'}, ownerTag: 'g1'),
      ],
      act: () async {
        const banner = 'Not in the last build: none of its members is live.';
        expect(find.text(banner), findsOneWidget);
        await _tab(tester, 'Members · 1');
        expect(find.text(banner), findsOneWidget);
      },
    );
  });

  testWidgets('окно фильтра и дерево догружают подписку без узлов',
      (tester) async {
    final hydrated = <String>[];
    final off = SubscriptionServers(
      id: 'S9',
      name: 'Lib',
      enabled: false,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      url: 'https://example-9.com/sub',
      nodes: const [],
    );
    await _pump(
      tester,
      LinkGroup(tag: 'g1', members: [GroupMember.subscription('S9')]),
      extraEntries: [SubscriptionEntry(list: off)],
      hydrate: (e) async => hydrated.add(e.list.id),
      act: () async {
        await _tab(tester, 'Members · 1');
        await tester.tap(find.text('Lib').first);
        await tester.pumpAndSettle();
        expect(find.textContaining('Nodes from'), findsOneWidget);
        expect(hydrated, ['S9']);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        // Дерево Add member — та же догрузка; папки и узлы с данными — нет.
        await tester.tap(find.text('Add member'));
        await tester.pumpAndSettle();
        expect(hydrated, ['S9', 'S9']);
      },
    );
  });

  testWidgets('W6: у группы без участников плашки «none is live» нет',
      (tester) async {
    await _pump(
      tester,
      const LinkGroup(tag: 'g1'),
      warnings: const [
        RegistryWarning(
            code: 'group_empty', params: {'tag': 'g1'}, ownerTag: 'g1'),
      ],
      act: () async {
        expect(
            find.text('Not in the last build: none of its members is live.'),
            findsNothing);
        expect(find.text('Add member'), findsOneWidget);
      },
    );
  });

  testWidgets('занятое имя запирает сохранение', (tester) async {
    await _pump(tester, const LinkGroup(tag: 'g1'), act: () async {
      await _tab(tester, 'Settings');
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
