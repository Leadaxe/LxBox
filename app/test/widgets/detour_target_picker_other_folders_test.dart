import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/widgets/detour_target_picker.dart';

/// Задача 239 (update 11.12.2026) — detour можно выбрать и из другой папки:
/// ветка на каждую включённую папку после «Standalone servers», выбор
/// сохраняется парой «id папки + сырой тег»; кольцо через политику папки
/// приглушено «leads back here».
///
/// Мутации, под которые тест обязан упасть: ветки других папок не строятся
/// (прежний запрет «чужие папки — никогда»); выключенная папка/член попадает
/// в ветку; своя папка дублируется веткой; проверка кольца снята.
SocksSpec _socks(String tag, int port) => SocksSpec(
  id: 'id-$tag',
  tag: tag,
  label: tag,
  server: 'h.example',
  port: port,
  rawSource: '',
);

UserServer _solo(String tag, {NodeLink detour = NodeLink.none}) => UserServer(
  id: 'solo-$tag',
  name: '',
  enabled: true,
  tagPrefix: '',
  detourPolicy: DetourPolicy(overrideDetour: detour),
  nodes: [_socks(tag, 1080)],
);

FolderServers _folder(
  String id,
  String name,
  List<FolderMember> members, {
  bool enabled = true,
  String prefix = '',
  NodeLink override = NodeLink.none,
}) => FolderServers(
  id: id,
  name: name,
  enabled: enabled,
  tagPrefix: prefix,
  detourPolicy: DetourPolicy(overrideDetour: override),
  members: members,
);

Future<void> _open(
  WidgetTester tester,
  SubscriptionController controller,
  void Function(DetourTarget?) onResult, {
  FolderServers? currentFolder,
  List<NodeLink> holder = const [],
  String selfDisplayTag = '',
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              onResult(
                await showDetourTargetPicker(
                  context,
                  controller: controller,
                  currentFolder: currentFolder,
                  holder: holder,
                  selfDisplayTag: selfDisplayTag,
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'одиночный сервер выбирает detour из папки — пара «папка + тег»',
    (tester) async {
      final work = _folder('F2', 'Work', [
        FolderMember(raw: '', node: _socks('de', 2001)),
        FolderMember(raw: '', node: _socks('off', 2002), enabled: false),
        FolderMember.auto(AutoSelectSpec(id: 'g', tag: 'auto', label: 'auto')),
      ], prefix: '[W]');
      final dead = _folder('F3', 'Dead', [
        FolderMember(raw: '', node: _socks('nl', 3001)),
      ], enabled: false);
      final controller = SubscriptionController()
        ..debugSetEntries([
          SubscriptionEntry(list: _solo('me')),
          SubscriptionEntry(list: work),
          SubscriptionEntry(list: dead),
        ]);

      DetourTarget? result;
      await _open(
        tester,
        controller,
        (r) => result = r,
        holder: const [NodeLink(tag: 'me')],
        selfDisplayTag: 'me',
      );

      // Ветка включённой папки: только включённый не-групповой член.
      final branch = find.text('Work (1)');
      expect(branch, findsOneWidget);
      expect(find.text('Dead (1)'), findsNothing);
      await tester.tap(branch);
      await tester.pumpAndSettle();
      expect(find.text('off'), findsNothing);
      expect(find.text('auto'), findsNothing);

      await tester.tap(find.text('de'));
      await tester.pumpAndSettle();
      expect(result?.link, const NodeLink(folderId: 'F2', tag: 'de'));
      // Подпись выбранного — финальная форма (префикс папки + тег).
      expect(result?.display, '[W] de');
    },
  );

  testWidgets('член папки: своя папка — в This folder, другая — веткой', (
    tester,
  ) async {
    final own = _folder('F1', 'Home', [
      FolderMember(raw: '', node: _socks('a', 1001)),
      FolderMember(raw: '', node: _socks('b', 1002)),
    ]);
    final other = _folder('F2', 'Work', [
      FolderMember(raw: '', node: _socks('de', 2001)),
    ]);
    final controller = SubscriptionController()
      ..debugSetEntries([
        SubscriptionEntry(list: own),
        SubscriptionEntry(list: other),
      ]);

    DetourTarget? result;
    await tester.pumpWidget(const SizedBox());
    await _open(
      tester,
      controller,
      (r) => result = r,
      currentFolder: own,
      holder: const [NodeLink(folderId: 'F1', tag: 'a')],
    );

    expect(find.text('This folder (2)'), findsOneWidget);
    expect(find.text('Home (2)'), findsNothing); // своя папка не дублируется
    await tester.tap(find.text('Work (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('de'));
    await tester.pumpAndSettle();
    expect(result?.link, const NodeLink(folderId: 'F2', tag: 'de'));
  });

  testWidgets('кольцо через общий detour папки — строка приглушена', (
    tester,
  ) async {
    // Папка Work целиком ходит через одиночку «me»: me → Work/de → me.
    final work = _folder('F2', 'Work', [
      FolderMember(raw: '', node: _socks('de', 2001)),
    ], override: const NodeLink(tag: 'me'));
    final controller = SubscriptionController()
      ..debugSetEntries([
        SubscriptionEntry(list: _solo('me')),
        SubscriptionEntry(list: work),
      ]);

    DetourTarget? result = DetourTarget.none;
    await _open(
      tester,
      controller,
      (r) => result = r,
      holder: const [NodeLink(tag: 'me')],
      selfDisplayTag: 'me',
    );
    await tester.tap(find.text('Work (1)'));
    await tester.pumpAndSettle();
    expect(find.text('leads back here'), findsOneWidget);
    final tile = tester.widget<ListTile>(
      find.byKey(const ValueKey('detour-folder-F2-0')),
    );
    expect(tile.enabled, isFalse);
    expect(tile.onTap, isNull);
    expect(result, DetourTarget.none);
  });

  testWidgets('одноимённые члены папки — строки без конфликта ключей', (
    tester,
  ) async {
    final work = _folder('F2', 'Work', [
      FolderMember(raw: '', node: _socks('de', 2001)),
      FolderMember(raw: '', node: _socks('de', 2002)),
    ]);
    final controller = SubscriptionController()
      ..debugSetEntries([
        SubscriptionEntry(list: _solo('me')),
        SubscriptionEntry(list: work),
      ]);
    await _open(
      tester,
      controller,
      (_) {},
      holder: const [NodeLink(tag: 'me')],
      selfDisplayTag: 'me',
    );
    await tester.tap(find.text('Work (2)'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('de'), findsNWidgets(2));
  });

  group('detourNodeLoopCheck', () {
    test('путь через общий detour подписки возвращается', () {
      final sub = SubscriptionServers(
        id: 'S1',
        name: 'Sub',
        enabled: true,
        tagPrefix: '',
        url: 'https://sub.example',
        detourPolicy: const DetourPolicy(overrideDetour: NodeLink(tag: 'me')),
        nodes: [_socks('jp', 4001)],
      );
      final work = _folder('F2', 'Work', [
        FolderMember(raw: '', node: _socks('de', 2001)),
      ], override: const NodeLink(folderId: 'S1', tag: 'jp'));
      final loops = detourNodeLoopCheck(
        holder: const [NodeLink(tag: 'me')],
        lists: [_solo('me'), sub, work],
      );
      expect(loops(const NodeLink(folderId: 'F2', tag: 'de')), isTrue);
    });

    test('путь через личный detour члена другой папки возвращается', () {
      final work = _folder('F2', 'Work', [
        FolderMember(
          raw: '',
          node: _socks('de', 2001),
          detour: const NodeLink(tag: 'me'),
        ),
      ]);
      final loops = detourNodeLoopCheck(
        holder: const [NodeLink(tag: 'me')],
        lists: [_solo('me'), work],
      );
      expect(loops(const NodeLink(folderId: 'F2', tag: 'de')), isTrue);
    });

    test('цепочка без возврата — не кольцо', () {
      final work = _folder('F2', 'Work', [
        FolderMember(raw: '', node: _socks('de', 2001)),
      ], override: const NodeLink(tag: 'other'));
      final loops = detourNodeLoopCheck(
        holder: const [NodeLink(tag: 'me')],
        lists: [_solo('me'), _solo('other'), work],
      );
      expect(loops(const NodeLink(folderId: 'F2', tag: 'de')), isFalse);
      expect(loops(const NodeLink(tag: 'other')), isFalse);
    });

    test('общий detour папки-носителя через члена другой папки — кольцо', () {
      // Носитель — вся папка Home (её общий detour); член Work ходит в
      // члена Home → Home → Work/de → Home/a.
      final home = _folder('F1', 'Home', [
        FolderMember(raw: '', node: _socks('a', 1001)),
      ]);
      final work = _folder('F2', 'Work', [
        FolderMember(
          raw: '',
          node: _socks('de', 2001),
          detour: const NodeLink(folderId: 'F1', tag: 'a'),
        ),
      ]);
      final loops = detourNodeLoopCheck(
        holder: const [NodeLink(folderId: 'F1', tag: 'a')],
        lists: [home, work],
      );
      expect(loops(const NodeLink(folderId: 'F2', tag: 'de')), isTrue);
    });

    test('выключенная папка в пути обрывает его — кольца нет', () {
      final work = _folder(
        'F2',
        'Work',
        [FolderMember(raw: '', node: _socks('de', 2001))],
        override: const NodeLink(tag: 'me'),
        enabled: false,
      );
      final loops = detourNodeLoopCheck(
        holder: const [NodeLink(tag: 'me')],
        lists: [_solo('me'), work],
      );
      expect(loops(const NodeLink(folderId: 'F2', tag: 'de')), isFalse);
    });
  });
}
