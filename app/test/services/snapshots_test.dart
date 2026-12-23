// 802 — снапшоты: снять и вернуть всё состояние. Главное здесь — не потерять
// настройки: срыв на каждом шаге, запись прежним владельцем сцены, другое
// пространство, импорт.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/config_dirty_check.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/snapshots.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/pending_group_picks.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/snapshots/snapshot_service.dart';
import 'package:lxbox/services/snapshots/snapshot_store.dart';
import 'package:lxbox/services/tailscale_state/state_store.dart';
import 'package:lxbox/services/workspaces/workspace_controller.dart';
import 'package:lxbox/services/workspaces/workspace_store.dart';
import 'package:lxbox/vpn/cc_channel.dart';

import '../parser/engine_test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadEngineSections);

  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final ws = WorkspaceController.I;
  final snaps = SnapshotService.I;

  late Directory root;
  Directory docs() => Directory('${root.path}/app_flutter');
  Directory files() => Directory('${root.path}/files');
  File settings() => File('${docs().path}/lxbox_settings.json');
  File config() => File('${files().path}/singbox_config.json');

  // Служба VPN.
  late String vpn;
  late int reloads;
  late List<String> called;
  late List<Map<String, Object?>> groups;
  late bool starts;

  void mock() {
    ConfigDirtyCheck.resetForTesting();
    messenger.setMockMethodCallHandler(
        paths,
        (call) async => call.method.contains('Documents')
            ? docs().path
            : call.method.contains('Support')
                ? files().path
                : null);
    messenger.setMockMethodCallHandler(methods, (call) async {
      called.add(call.method);
      switch (call.method) {
        case 'getFilesDir':
          return files().path;
        case 'saveConfig':
          await config().writeAsString((call.arguments as Map)['config'] as String);
          return true;
        case 'getConfig':
          return config().existsSync() ? config().readAsStringSync() : '{}';
        case 'isConfigFromOtherVersion':
          return false;
        case 'getVpnStatus':
          return {'status': vpn};
        case 'getReloadsDone':
          return reloads;
        case 'reloadVPN':
          reloads++;
          return true;
        case 'stopVPN':
          vpn = 'Stopped';
          return true;
        case 'startVpnHeadless':
          vpn = starts ? 'Started' : 'Stopped';
          return {'started': starts, 'needs_consent': !starts};
        case 'ccGetGroups':
          return vpn == 'Started' ? groups : null;
      }
      return null;
    });
  }

  Future<void> write(File f, String text) async {
    await f.parent.create(recursive: true);
    await f.writeAsString(text);
  }

  Future<void> scene(String tag) async {
    SettingsStorage.resetCacheForTesting();
    await write(settings(), jsonEncode({'storage_version': 1, 'vars': {'scene': tag}}));
    await write(File('${docs().path}/rule_sets/a.srs'), 'a-$tag');
    await write(File('${docs().path}/rule_sets/$tag.srs'), tag);
    await write(File('${files().path}/sub_cache/body'), 'body-$tag');
    await write(config(), '{"config":"$tag"}');
    await write(File('${files().path}/last_build_records.json'), '{"r":"$tag"}');
  }

  Future<String> sceneTag() async =>
      ((jsonDecode(await settings().readAsString()) as Map)['vars']
          as Map)['scene'] as String;

  /// Вся сцена равна той, что собрал [scene].
  Future<void> expectScene(String tag) async {
    expect(await sceneTag(), tag);
    expect({
      for (final f in Directory('${docs().path}/rule_sets').listSync())
        f.path.split('/').last,
    }, {'a.srs', '$tag.srs'});
    expect(File('${docs().path}/rule_sets/a.srs').readAsStringSync(), 'a-$tag');
    expect(File('${files().path}/sub_cache/body').readAsStringSync(),
        'body-$tag');
    expect(config().readAsStringSync(), '{"config":"$tag"}');
    expect(File('${files().path}/last_build_records.json').readAsStringSync(),
        '{"r":"$tag"}');
  }

  setUp(() async {
    PendingGroupPicks.resetForTesting();
    TailscaleStateStore.I.resetForTesting();
    WorkspaceStore.I.resetForTesting();
    ws.resetForTesting();
    root = await Directory.systemTemp.createTemp('lxbox_snap_');
    docs().createSync();
    files().createSync();
    vpn = 'Stopped';
    reloads = 0;
    called = [];
    groups = [];
    starts = true;
    mock();
    SettingsStorage.configDirty = false;
    await scene('before');
  });

  tearDown(() async {
    SnapshotStore.I.debugAfterStep = null;
    await PendingGroupPicks.read();
    PendingGroupPicks.resetForTesting();
    SettingsStorage.configDirty = false;
    messenger.setMockMethodCallHandler(paths, null);
    messenger.setMockMethodCallHandler(methods, null);
    try {
      root.deleteSync(recursive: true);
    } on FileSystemException {
      // Журнал приложения пишется в каталог сам.
    }
  });

  test('возвращается всё, приложение не перезапускается', () async {
    final s = await snaps.take('s');
    await scene('after');
    final gen = ws.generation;
    var closed = 0;
    ws.onSceneRestored = () => closed++;
    addTearDown(() => ws.onSceneRestored = null);
    await snaps.restore(s);
    await expectScene('before');
    expect([ws.generation, closed], [gen + 1, 1]);
    expect(SettingsStorage.configDirty, isFalse);
    expect(await ConfigDirtyCheck.isDirty(), isFalse);
    expect(await SettingsStorage.getVar('scene', ''), 'before');
    // VPN был выключен — его никто не трогал.
    expect(called, isNot(contains('startVpnHeadless')));
    expect(await SnapshotStore.I.readJournal(), isNull);
    // Снапшот остаётся.
    expect((await snaps.list()).single.name, 's');
  });

  test('настройки были новее конфига — остаются такими', () async {
    SettingsStorage.configDirty = true;
    final s = await snaps.take('s');
    await scene('after');
    SettingsStorage.configDirty = false;
    await snaps.restore(s);
    expect(SettingsStorage.configDirty, isTrue);
    SettingsStorage.configDirty = false;
    expect(await ConfigDirtyCheck.isDirty(), isTrue);
  });

  test('процесс убит после любого шага: старт доводит до снапшота', () async {
    final s = await snaps.take('s');
    await scene('after');
    // Диск в момент смерти на каждом шаге — отдельной копией.
    final deaths = <String, Directory>{};
    Future<void> die(String step) async {
      final to = Directory('${root.path}-$step');
      await Process.run('cp', ['-R', root.path, to.path]);
      deaths[step] = to;
    }

    SnapshotStore.I.debugAfterStep = die;
    await SnapshotStore.I.copyBack(s);
    SnapshotStore.I.debugAfterStep = null;
    expect(deaths.keys, ['scene', 'workspace', 'config', 'picks']);
    // И ещё одна: журнал уже есть, а файлы все прежние.
    final first = Directory('${root.path}-journal');
    await Process.run('cp', ['-R', deaths['scene']!.path, first.path]);
    deaths['journal'] = first;
    final keep = root;
    for (final d in deaths.entries) {
      root = d.value;
      mock();
      PendingGroupPicks.resetForTesting();
      if (d.key == 'journal') await scene('after');
      SettingsStorage.resetCacheForTesting();
      expect(await SnapshotStore.I.recover(), isFalse, reason: d.key);
      await expectScene('before');
      // Второй запуск файлы не трогает: остался только VPN.
      expect(await SnapshotStore.I.recover(), isNull);
      await snaps.finishPending();
      expect(await SnapshotStore.I.readJournal(), isNull);
      await d.value.delete(recursive: true);
    }
    root = keep;
    mock();
  });

  test('копирование сорвалось при живом процессе: снапшот цел, повтор удаётся',
      () async {
    final s = await snaps.take('s');
    await scene('after');
    SnapshotStore.I.debugAfterStep = (step) async {
      if (step == 'scene') throw const FileSystemException('disk full');
    };
    await expectLater(snaps.restore(s), throwsA(isA<FileSystemException>()));
    // Доводки на следующем старте нет: она стёрла бы новые правки человека.
    expect(await SnapshotStore.I.readJournal(), isNull);
    expect([ws.busy, ws.switching], [false, false]);
    SnapshotStore.I.debugAfterStep = null;
    await snaps.restore((await snaps.read('s'))!);
    await expectScene('before');
  });

  test('прежний контроллер не пишет ни во время возврата, ни после', () async {
    SettingsStorage.resetCacheForTesting();
    final old = SubscriptionController();
    addTearDown(old.dispose);
    await old.init();
    SubscriptionServers sub(String id) => SubscriptionServers(
        id: id, name: id, enabled: true, tagPrefix: '',
        detourPolicy: DetourPolicy.defaults, url: 'http://x/$id');
    await SettingsStorage.saveServerLists([sub('kept')]);
    final s = await snaps.take('s');
    old.debugSetEntries([SubscriptionEntry(list: sub('late'))]);
    SnapshotStore.I.debugAfterStep = (step) async {
      try {
        await old.toggleAt(0);
      } catch (_) {}
      await SettingsStorage.setVar('scene', 'late'); // тап по экрану
    };
    await snaps.restore(s);
    SnapshotStore.I.debugAfterStep = null;
    try {
      await old.toggleAt(0);
    } catch (_) {}
    SettingsStorage.clearCache();
    expect([for (final l in await SettingsStorage.getServerLists()) l.id],
        ['kept']);
    expect(await SettingsStorage.getVar('scene', ''), 'before');
  });

  test('удалённая подписка возвращается с узлами из кэша', () async {
    SettingsStorage.resetCacheForTesting();
    final sub = SubscriptionServers(
        id: 'x', name: 'x', enabled: true, tagPrefix: '',
        detourPolicy: DetourPolicy.defaults, url: 'http://x/x');
    await SettingsStorage.saveServerLists([sub]);
    final s = await snaps.take('s');
    await SettingsStorage.saveServerLists([]);
    await File('${files().path}/sub_cache/body').delete();
    await snaps.restore(s);
    expect((await SettingsStorage.getServerLists()).single.id, 'x');
    expect(File('${files().path}/sub_cache/body').existsSync(), isTrue);
  });

  test('импорт, заменивший всё, откатывается', () async {
    final s = await snaps.take('s');
    await ws.runExternalWrite(() async => scene('after'));
    expect(await PendingGroupPicks.configPredatesSettings(), isTrue);
    await snaps.restore(s);
    await expectScene('before');
    expect(await PendingGroupPicks.configPredatesSettings(), isFalse);
  });

  test('загружено другое пространство: возвращаются и сцена, и отметка',
      () async {
    await ws.saveAs('Home');
    await ws.copyTo('Work');
    final s = await snaps.take('s');
    await ws.load('Work', stopVpn: () async => false);
    expect(ws.current, 'Work');
    await scene('after');
    await snaps.restore(s);
    expect(ws.current, 'Home');
    await expectScene('before');
    // Слоты на месте, снапшота среди них нет.
    expect({for (final x in await WorkspaceStore.I.listSlots()) x.name},
        {'Home', 'Work'});
  });

  test('в настройки, бэкап и каталог пространств снапшот не попадает',
      () async {
    await snaps.take('s');
    expect(Directory('${root.path}/no_backup/snapshots/s').existsSync(), isTrue);
    expect(settings().readAsStringSync(), isNot(contains('snapshot')));
    expect(Directory('${docs().path}/workspaces').existsSync(), isFalse);
    expect(await WorkspaceStore.I.listSlots(), isEmpty);
  });

  group('выбор серверов и VPN', () {
    Map<String, Object?> group(String tag, String sel) => {
          'tag': tag, 'type': 'Selector', 'selectable': true, 'selected': sel,
          'items': <Object?>[],
        };

    test('VPN включён: выбор ядра возвращается, ядро перезапускается один раз',
        () async {
      vpn = 'Started';
      groups = [
        group('vpn-1', 'Berlin'),
        {...group('auto', 'x'), 'selectable': false},
      ];
      final s = await snaps.take('s');
      expect(s.picks, {'vpn-1': 'Berlin'});
      groups = [group('vpn-1', 'Paris')];
      await scene('after');
      await snaps.restore(s);
      expect(await PendingGroupPicks.read(), {'vpn-1': 'Berlin'});
      expect(reloads, 1);
      expect(called, isNot(contains('stopVPN')));
    });

    test('VPN был включён, помощник выключил: включается', () async {
      vpn = 'Started';
      final s = await snaps.take('s');
      vpn = 'Stopped';
      await snaps.restore(s);
      expect(vpn, 'Started');
      expect(reloads, 0);
    });

    test('VPN был выключен: прежние ждущие выборы, VPN выключается', () async {
      await PendingGroupPicks.awaitBuild('g');
      final s = await snaps.take('s');
      await PendingGroupPicks.forget('g');
      vpn = 'Started';
      await snaps.restore(s);
      expect(vpn, 'Stopped');
      expect(await PendingGroupPicks.read(), {'g': ''});
    });

    test('VPN был выключен: выбор узнаётся при первом подъёме', () async {
      final s = await snaps.take('s');
      expect(s.picks, isEmpty);
      CcGroup g(String sel) => CcGroup(
          tag: 'vpn-1', type: 'Selector', selectable: true, selected: sel,
          isExpand: false, items: const []);
      snaps.noteGroups([g('Berlin')]);
      snaps.noteGroups([g('Paris')]); // помощник переключил
      await WorkspaceStore.I.exclusive(() async {});
      final again = (await snaps.read('s'))!;
      expect(again.picks, {'vpn-1': 'Berlin'});
      await snaps.restore(again);
      expect(await PendingGroupPicks.read(), {'vpn-1': 'Berlin'});
    });

    test('VPN не поднялся: настройки вернулись, причина названа', () async {
      vpn = 'Started';
      final s = await snaps.take('s');
      await scene('after');
      vpn = 'Stopped';
      starts = false;
      await expectLater(
          snaps.restore(s),
          throwsA(isA<SnapshotVpnError>().having(
              (e) => e.reason, 'reason', 'VPN permission is not granted')));
      await expectScene('before');
      expect(await SnapshotStore.I.readJournal(), isNull);
    });
  });

  test('вход Tailscale удалённого узла цел, пока есть снапшот', () async {
    final index = File('${files().path}/${TailscaleStateStore.indexFileName}');
    final dir = Directory('${files().path}/${TailscaleStateStore.dirName}/home');
    await dir.create(recursive: true);
    await write(index, jsonEncode({
      'version': 1,
      'slots': {'Default': {'k': 'home'}},
      'legacy': <String>[],
      'explicit': <String>[],
    }));
    final s = await snaps.take('s');
    Future<void> build() => TailscaleStateStore.I.prepareForBuild(
        root: files().path,
        slot: 'Default',
        slotNames: {'Default'},
        lists: const [],
        coreStopped: () async => true);
    await build(); // узла больше нет — уборка
    expect(dir.existsSync(), isTrue);
    await snaps.restore(s);
    expect(((jsonDecode(index.readAsStringSync()) as Map)['slots']
        as Map)['Default'], {'k': 'home'});
    await snaps.delete('s');
    await build();
    expect(dir.existsSync(), isFalse);
  });

  test('API: создать, вернуть, удалить; свои имена чата заняты', () async {
    final ctx = DebugContext(
        registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026));
    Future<Map<String, Object?>> call(String route, [Object? body]) async {
      final r = await snapshotsHandler(
          DebugRequest(
            method: route.split(' ').first,
            uri: Uri.parse('http://127.0.0.1${route.split(' ').last}'),
            headers: const {'content-type': ['application/json']},
            body: Uint8List.fromList(
                body == null ? const [] : utf8.encode(jsonEncode(body))),
            receivedAt: DateTime.utc(2026),
          ),
          ctx) as JsonResponse;
      return {'status': r.status, ...(r.body as Map).cast()};
    }

    final made = await call('POST /snapshots', {'name': 'my copy'});
    expect(made['status'], 201);
    expect(((made['snapshots'] as List).single as Map)['name'], 'my copy');
    await expectLater(call('POST /snapshots', {'name': 'my copy'}),
        throwsA(isA<Conflict>()));
    await expectLater(call('POST /snapshots', {'name': 'ai_step'}),
        throwsA(isA<Conflict>()));
    await expectLater(call('POST /snapshots', {'name': '../x'}),
        throwsA(isA<BadRequest>()));
    await expectLater(
        call('POST /snapshots/nope/restore'), throwsA(isA<NotFound>()));
    await scene('after');
    expect((await call('POST /snapshots/my%20copy/restore'))['restored'],
        'my copy');
    await expectScene('before');
    await snaps.take(SnapshotService.aiStep);
    await expectLater(
        call('DELETE /snapshots/ai_step'), throwsA(isA<Conflict>()));
    expect((await call('POST /snapshots/ai_step/restore'))['ok'], true);
    await call('DELETE /snapshots/my%20copy');
    expect([for (final s in await snaps.list()) s.name], ['ai_step']);
  });
}
