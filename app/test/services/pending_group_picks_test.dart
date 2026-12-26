// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/build_records_store.dart';
import 'package:lxbox/services/config_dirty_check.dart';
import 'package:lxbox/services/contract/group_genus.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/pending_group_picks.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempRoot);
  final String tempRoot;
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

NodeSpec _node(String name) => parseAll(decode(
        'vless://11111111-2222-3333-4444-555555555555@$name.example:443'
        '?security=none#$name'))
    .single;

String _sha(String text) => sha256.convert(utf8.encode(text)).toString();

/// Выбор группы без VPN — парой «группа → член» под отпечаток конфига на
/// диске; пересчёт при сохранении сборки; снятие живым выбором. Применяет
/// пары служба (`PendingGroupPicksTest.kt`).
void main() {
  late Directory tempDir;

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lxbox_pending_picks_');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    ConfigDirtyCheck.resetForTesting();
    PendingGroupPicks.resetForTesting();
    BuildRecordsStore.resetForTesting();
  });

  tearDown(() async {
    SettingsStorage.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  Future<Directory> dir() => ConfigDirtyCheck.configDir();

  /// Конфиг на диске; [built] — текст последней сборки (записи сборки под
  /// его отпечаток), иначе — импорт, редактор, Debug API.
  Future<void> diskConfig(String text, {bool built = true}) async {
    final d = (await dir()).path;
    File('$d/singbox_config.json').writeAsStringSync(text);
    final records = File('$d/${BuildRecordsStore.fileName}');
    if (built) {
      records.writeAsStringSync(jsonEncode({'config_sha256': _sha(text)}));
    } else if (records.existsSync()) {
      records.deleteSync();
    }
  }

  Future<File> picksFile() async =>
      File('${(await dir()).path}/${PendingGroupPicks.fileName}');

  String config(Map<String, String?> defaults) => jsonEncode({
        'outbounds': [
          for (final e in defaults.entries)
            {
              'tag': e.key,
              'type': 'selector',
              'outbounds': ['x', 'y'],
              'default': ?e.value,
            },
        ],
      });

  group('файл пар', () {
    test('выбор без VPN — пара под отпечаток конфига на диске', () async {
      const cfg = '{"outbounds":[]}';
      await diskConfig(cfg);
      await PendingGroupPicks.picked('GSel', 'G2');
      expect(await PendingGroupPicks.read(), {'GSel': 'G2'});
      expect(await PendingGroupPicks.readSha(), _sha(cfg));
    });

    test('конфиг на диске сменился — прежние члены ждут сборки', () async {
      await diskConfig('{"a":1}');
      await PendingGroupPicks.picked('A', 'a1');
      await diskConfig('{"a":2}');
      await PendingGroupPicks.picked('B', 'b1');
      expect(await PendingGroupPicks.read(), {'A': '', 'B': 'b1'});
      expect(await PendingGroupPicks.readSha(), _sha('{"a":2}'));
    });

    test('на диске не текст сборки — пара ждёт сборки, без члена', () async {
      // Импорт, редактор конфига, Debug API: теги карты сборки к нему не
      // относятся.
      await diskConfig('{"imported":1}', built: false);
      await PendingGroupPicks.picked('GSel', 'G2');
      expect(await PendingGroupPicks.read(), {'GSel': ''});
    });

    test('конфиг закреплён в Debug API — пара ждёт сборки', () async {
      await diskConfig('{}');
      await SettingsStorage.setConfigLockedForDebug(true);
      await PendingGroupPicks.picked('GSel', 'G2');
      expect(await PendingGroupPicks.read(), {'GSel': ''});
    });

    test('снятие последней пары удаляет файл', () async {
      await diskConfig('{}');
      await PendingGroupPicks.awaitBuild('vpn-1');
      expect(await PendingGroupPicks.read(), {'vpn-1': ''});
      await PendingGroupPicks.forget('vpn-1');
      expect((await picksFile()).existsSync(), isFalse);
    });

    test('фильтр сервера по умолчанию Направления', () async {
      await diskConfig('{}');
      await PendingGroupPicks.defaultFilterEdited('vpn-1', 'DE', 'DE');
      expect((await picksFile()).existsSync(), isFalse);
      await PendingGroupPicks.defaultFilterEdited('vpn-1', '', 'NL');
      expect(await PendingGroupPicks.read(), {'vpn-1': ''});
      await PendingGroupPicks.defaultFilterEdited('vpn-1', 'NL', '');
      expect((await picksFile()).existsSync(), isFalse);
    });

    test('поля службы и чужие ключи файла не мешают чтению', () async {
      (await picksFile()).writeAsStringSync(jsonEncode({
        'format': 1,
        'config_sha256': 'abc',
        'picks': {'G': 'm', 'bad': 1},
      }));
      expect(await PendingGroupPicks.read(), {'G': 'm'});
    });
  });

  group('сохранение конфига', () {
    test('сборка: члены — из `default`, отпечаток — нового текста', () async {
      await diskConfig('{}');
      await PendingGroupPicks.picked('GSel', 'old');
      await PendingGroupPicks.awaitBuild('vpn-1');
      await PendingGroupPicks.awaitBuild('vpn-2');
      await PendingGroupPicks.awaitBuild('vpn-3');
      await PendingGroupPicks.awaitBuild('gone');
      final text = config({
        'GSel': 'G2',
        'vpn-1': 'node-x',
        'vpn-2': 'vpn-2-auto', // фильтр ничего не поймал — двойник
        'vpn-3': 'block', // пустое Направление
      });
      await PendingGroupPicks.configSaving(text, fromBuild: true);
      expect(await PendingGroupPicks.read(), {'GSel': 'G2', 'vpn-1': 'node-x'});
      expect(await PendingGroupPicks.readSha(), _sha(text));
    });

    test('сборка без `default` у группы — пара снимается', () async {
      await diskConfig('{}');
      await PendingGroupPicks.picked('G', 'x');
      await PendingGroupPicks.configSaving(config({'G': null}),
          fromBuild: true);
      expect((await picksFile()).existsSync(), isFalse);
    });

    test('чужой текст (импорт, редактор, Debug API) — файл удаляется',
        () async {
      await diskConfig('{}');
      await PendingGroupPicks.picked('G', 'x');
      await PendingGroupPicks.configSaving(config({'G': 'x'}),
          fromBuild: false);
      expect((await picksFile()).existsSync(), isFalse);
    });

    test('пары другого слота не переносятся', () async {
      (await picksFile()).writeAsStringSync(jsonEncode({
        'format': 1,
        'config_sha256': 'abc',
        'workspace': 'another slot',
        'picks': {'G': 'x'},
      }));
      await PendingGroupPicks.configSaving(config({'G': 'x'}),
          fromBuild: true);
      expect((await picksFile()).existsSync(), isFalse);
    });

    test('файла нет — сохранение его не создаёт', () async {
      await PendingGroupPicks.configSaving(config({'G': 'x'}),
          fromBuild: true);
      expect((await picksFile()).existsSync(), isFalse);
    });

    test('правка без ожидания перед сборкой — пересчёт её видит', () async {
      // Меню фильтра на главном: пара уходит без ожидания, следом сборка.
      await diskConfig('{}');
      final text = config({'vpn-1': 'node-x'});
      unawaited(PendingGroupPicks.defaultFilterEdited('vpn-1', '', 'NL'));
      await PendingGroupPicks.configSaving(text, fromBuild: true);
      // Файл с диска, мимо очереди.
      final j = jsonDecode((await picksFile()).readAsStringSync()) as Map;
      expect(j['picks'], {'vpn-1': 'node-x'});
      expect(j['config_sha256'], _sha(text));
    });

    test('при запущенном VPN: правка → сборка → пара под новый конфиг',
        () async {
      // Пересборка и перезагрузка сразу после правки: служба применит пару
      // этой перезагрузкой (она её и снимет, `PendingGroupPicksTest.kt`).
      await diskConfig('{}');
      await PendingGroupPicks.defaultFilterEdited('vpn-1', 'DE', 'NL');
      final text = config({'vpn-1': 'nl-1'});
      await PendingGroupPicks.configSaving(text, fromBuild: true);
      expect(await PendingGroupPicks.read(), {'vpn-1': 'nl-1'});
      expect(await PendingGroupPicks.readSha(), _sha(text));
    });

    test('настройки заменены целиком: пары забыты, отметка ждёт сборки',
        () async {
      await diskConfig('{}');
      await PendingGroupPicks.picked('G', 'x');
      await PendingGroupPicks.settingsReplaced();
      expect(await PendingGroupPicks.read(), isEmpty);
      final j = jsonDecode((await picksFile()).readAsStringSync()) as Map;
      expect(j[PendingGroupPicks.replacedKey], isA<String>());
      // Чужой текст (импорт, редактор) сеять не может: отметка ждёт.
      await PendingGroupPicks.configSaving(config({'G': 'x'}),
          fromBuild: false);
      final k = jsonDecode((await picksFile()).readAsStringSync()) as Map;
      expect(k[PendingGroupPicks.replacedKey], isA<String>());
      // Последняя пара снята — файл с отметкой остаётся.
      await PendingGroupPicks.awaitBuild('G');
      await PendingGroupPicks.forget('G');
      expect((await picksFile()).existsSync(), isTrue);
    });

    test('новое Направление не берёт выбор удалённого тёзки', () async {
      await diskConfig('{}');
      await PendingGroupPicks.created('jump');
      final text = config({'jump': 'jump-auto'});
      await PendingGroupPicks.configSaving(text, fromBuild: true);
      expect(await PendingGroupPicks.read(), {'jump': 'jump-auto'});
      // Дальше Направление обычное: выбор человека сборка не трогает.
      await PendingGroupPicks.forget('jump');
      await PendingGroupPicks.awaitBuild('jump');
      await PendingGroupPicks.configSaving(text, fromBuild: true);
      expect(await PendingGroupPicks.read(), isEmpty);
    });

    test('pickedDefault: только селектор с выбранным членом', () {
      final cfg = jsonDecode(jsonEncode({
        'outbounds': [
          {'tag': 'u', 'type': 'urltest', 'default': 'a'},
          {'tag': 's', 'type': 'selector', 'default': 'a'},
          {'tag': 'e', 'type': 'selector', 'default': ''},
        ],
      }));
      expect(pickedDefault(cfg, 's'), 'a');
      expect(pickedDefault(cfg, 'u'), isNull);
      expect(pickedDefault(cfg, 'e'), isNull);
      expect(pickedDefault(cfg, 'none'), isNull);
      expect(pickedDefault('not a map', 's'), isNull);
    });
  });

  group('контроллер подписок', () {
    SubscriptionController subWithGroup() {
      final a = _node('a');
      final b = _node('b');
      final g = AutoSelectSpec(
        id: 'g',
        tag: 'G',
        label: 'G',
        genus: GroupGenus.manual,
        manualDefault: 'a',
      );
      final sub = SubscriptionController();
      sub.debugSetEntries([
        SubscriptionEntry(
          list: SubscriptionServers(
            id: 's1',
            name: 'sub',
            enabled: true,
            tagPrefix: '',
            detourPolicy: DetourPolicy.defaults,
            url: 'https://example.com/sub',
            nodes: [a, b, g],
          ),
          nodeCount: 3,
        ),
      ]);
      sub.debugSetLastEmittedTagMap({'a': a, 'b': b});
      sub.debugSetLastEmittedGroupMap({'G': g});
      return sub;
    }

    test('выбор без VPN — пара с итоговым тегом члена', () async {
      await diskConfig('{}');
      final sub = subWithGroup();
      expect(await sub.rememberGroupMember('G', 'b', live: false), isTrue);
      expect(await PendingGroupPicks.read(), {'G': 'b'});
      // Чужая группа (не своя у источника) пары не даёт.
      expect(await sub.rememberGroupMember('vpn-1', 'a', live: false),
          isFalse);
      expect(await PendingGroupPicks.read(), {'G': 'b'});
    });

    test('живой выбор снимает пару, даже без карты групп', () async {
      await diskConfig('{}');
      await PendingGroupPicks.picked('G', 'b');
      await PendingGroupPicks.picked('vpn-1', 'x');
      final sub = SubscriptionController(); // карта групп не поднята
      expect(await sub.rememberGroupMember('G', 'a', live: true), isFalse);
      // Направление: выбор на главном экране при запущенном VPN.
      await sub.rememberGroupMember('vpn-1', 'y', live: true);
      expect(await PendingGroupPicks.read(), isEmpty);
    });

    test('редактор группы папки: «Selected server» сменился — пара',
        () async {
      await diskConfig('{}');
      final folder = FolderServers(
        id: 'f',
        name: 'F',
        enabled: true,
        tagPrefix: 'F:',
        detourPolicy: const DetourPolicy(),
        members: [
          FolderMember(raw: 'vless://u1@1.1.1.1:443?type=tcp&security=none#A'),
          FolderMember(raw: 'vless://u2@2.2.2.2:443?type=tcp&security=none#B'),
          FolderMember.auto(AutoSelectSpec(
            id: 'g-pick',
            tag: 'Pick',
            label: 'Pick',
            genus: GroupGenus.manual,
            membership: ExplicitMembers([
              NodeLink(folderId: 'f', tag: 'A'),
              NodeLink(folderId: 'f', tag: 'B'),
            ]),
            manualDefault: 'A',
          )),
        ],
      );
      final sub = SubscriptionController();
      sub.debugSetEntries([SubscriptionEntry(list: folder, nodeCount: 3)]);
      final group = folder.members[2].node! as AutoSelectSpec;
      sub.debugSetLastEmittedTagMap({
        'F:A': folder.members[0].node!,
        'F:B': folder.members[1].node!,
      });
      sub.debugSetLastEmittedGroupMap({'F:Pick': group});

      // Без смены выбора — пары нет.
      expect(await sub.updateAutoMemberAt(0, 2, group), isNull);
      expect(await PendingGroupPicks.read(), isEmpty);

      // Экран группы без VPN: тап по отмеченному — пара, состав прежний.
      final before = sub.entries.single.list;
      expect(await sub.rememberGroupMember('F:Pick', 'F:A', live: false),
          isTrue);
      expect(await PendingGroupPicks.read(), {'F:Pick': 'F:A'});
      expect(identical(sub.entries.single.list, before), isTrue,
          reason: 'тот же выбор — настройки не переписываются');
      await PendingGroupPicks.forget('F:Pick');

      expect(
          await sub.updateAutoMemberAt(
              0, 2, group.copyWith(manualDefault: 'B')),
          isNull);
      expect(await PendingGroupPicks.read(), {'F:Pick': 'F:B'});
      // Живой выбор после правки (VPN включён) снимает пару.
      await sub.rememberGroupMember('F:Pick', 'F:A', live: true);
      expect(await PendingGroupPicks.read(), isEmpty);
    });
  });
}
