import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/controllers/subscription_controller/core_reject_ops.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/background_update/background_update_bridge.dart';
import 'package:lxbox/services/builder/core_chain_capability.dart';
import 'package:lxbox/services/core_reject/core_reject_state.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/platform_channels.dart';

import '../parser/engine_test_setup.dart';

// Серверы WARP по MASQUE, которые 2.27.0 выключила по ошибке («unknown outbound
// type: masque»), и чужие с той же причиной включаются один раз при первом открытии окна; прочие
// выключенные не трогаются. Ключи и адреса выдуманы.

const _reason = 'unknown outbound type: masque';

Map<String, dynamic> _masque(String tag) => {
      'type': 'masque',
      'tag': tag,
      'server': '162.159.198.2',
      'server_port': 443,
      'profile': 'cloudflare',
      'private_key': 'cHJpdmF0ZS1rZXk=',
      'public_key': 'cHVibGljLWtleQ==',
      'ip': '172.16.0.2/32',
    };

String _vless(String tag) =>
    'vless://11111111-1111-1111-1111-111111111111@h.example:443'
    '?security=tls#$tag';

FolderMember _m(String raw, {bool enabled = false, String? reason}) =>
    FolderMember(raw: raw, enabled: enabled, warnings: [
      if (reason != null) StoredWarning.coreRejected(reason),
    ]);

FolderServers _folder(List<FolderMember> members, {bool enabled = true}) =>
    FolderServers(
      id: 'f',
      name: 'WARP',
      enabled: enabled,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      members: members,
    );

UserServer _own(String raw, {bool enabled = false, String? reason}) =>
    UserServer(
      id: 'own',
      name: '',
      enabled: enabled,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      origin: UserSource.paste,
      rawBody: raw,
      nodes: parseAll(decode(raw), own: true),
      warnings: [if (reason != null) StoredWarning.coreRejected(reason)],
    );

const _url = 'https://sub.example/s';
final _subBody = jsonEncode({
  'outbounds': [
    _masque('s1'),
    _masque('s2'),
    {'type': 'socks', 'tag': 'plain', 'server': 'h.example', 'server_port': 1},
  ],
});

/// s1 и plain выключены дефектом, s2 — человеком, s3 — другим отказом.
SubscriptionServers _sub({bool enabled = true, bool withNodes = false}) =>
    SubscriptionServers(
      id: 'sub',
      name: 'sub',
      enabled: enabled,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      url: _url,
      nodes: withNodes ? parseAll(decode(_subBody)) : const [],
      disabledHashes: {
        for (final t in ['s1', 's2', 's3', 'plain']) t: DateTime.utc(2026, 12, 25),
      },
      nodeWarnings: {
        's1': [StoredWarning.coreRejected(_reason)],
        's3': [StoredWarning.coreRejected('bad key')],
        'plain': [StoredWarning.coreRejected(_reason)],
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadEngineSections);

  group('кого включать', () {
    List<bool> run(List<FolderMember> members) =>
        (restoreMasqueRejectsIn(_folder(members)).list as FolderServers)
            .members
            .map((m) => m.enabled)
            .toList();

    test('папка: любой тип с этой причиной', () {
      final raw = jsonEncode(_masque('w'));
      expect(
        run([
          _m(raw, reason: _reason),
          _m(raw), // выключил человек
          _m(raw, reason: 'profile cloudflare requires public_key'),
          _m(_vless('v'), reason: _reason), // ядро назвало чужой узел
          _m(raw, reason: 'unknown outbound type: masque-client'),
        ]),
        [true, false, false, true, false],
      );
    });

    test('пометка снята и в хранилище, и на узле', () {
      final member = _m(jsonEncode(_masque('w')), reason: _reason);
      stampNodeWarnings(member.node!, member.warnings);
      final r = restoreMasqueRejectsIn(_folder([member]));
      final m = (r.list as FolderServers).members.single;
      expect(m.warnings, isEmpty);
      expect(m.node!.warnings, isEmpty);
      expect(r.refs.single.sourceId, 'f');
    });

    test('свой сервер', () {
      final raw = jsonEncode(_masque('w'));
      expect(restoreMasqueRejectsIn(_own(raw, reason: _reason)).list.enabled,
          isTrue);
      expect(restoreMasqueRejectsIn(_own(raw)).list.enabled, isFalse);
      expect(
          restoreMasqueRejectsIn(_own(_vless('v'), reason: _reason))
              .list
              .enabled,
          isTrue);
    });

    test('подписка: с узлами и пока они не загружены', () {
      for (final withNodes in [true, false]) {
        final r = restoreMasqueRejectsIn(_sub(withNodes: withNodes));
        final s = r.list as SubscriptionServers;
        expect(s.disabledHashes.keys, ['s2', 's3']);
        expect(s.nodeWarnings.keys, ['s3']);
        expect(r.refs.map((x) => (x.sourceId, x.nodeKey)),
            [('sub', 's1'), ('sub', 'plain')]);
      }
    });
  });

  group('первое открытие окна', () {
    late Directory tmp;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    const bg = MethodChannel(PlatformChannels.bgUpdate);

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('lxbox_restore_');
      messenger.setMockMethodCallHandler(paths, (_) async => tmp.path);
      SettingsStorage.resetCacheForTesting();
      CoreVersionCache.resetForTest();
      CoreRejectState.I.resetForTest();
    });

    tearDown(() async {
      messenger.setMockMethodCallHandler(paths, null);
      messenger.setMockMethodCallHandler(bg, null);
      SettingsStorage.resetCacheForTesting();
      CoreVersionCache.resetForTest();
      CoreRejectState.I.resetForTest();
      await tmp.delete(recursive: true);
    });

    Future<void> store(List<ServerList> lists) async {
      await File('${tmp.path}/lxbox_settings.json').writeAsString(jsonEncode({
        'storage_version': 1,
        'directions_migrated': true,
        'sources': [for (final l in lists) sourceToRecord(l)],
      }));
      SettingsStorage.resetCacheForTesting();
    }

    Future<SubscriptionController> open() async {
      final c = SubscriptionController();
      addTearDown(c.dispose);
      await c.init();
      await c.rehydrationDone;
      return c;
    }

    List<bool> enabled(SubscriptionController c) =>
        (c.entries.first.list as FolderServers)
            .members
            .map((m) => m.enabled)
            .toList();

    test('включённые серверы — в первом же конфиге, сохранены, один раз',
        () async {
      final raw = jsonEncode(_masque('w'));
      await store([
        _folder([_m(raw, reason: _reason), _m(jsonEncode(_masque('off')))]),
      ]);
      final c = await open();
      // Открытие хранилища само (проход без окна) никого не включает.
      expect(enabled(c), [false, false]);
      c.configDirty = false;
      await c.restoreMasqueRejects();
      expect(enabled(c), [true, false]);
      expect(c.configDirty, isTrue);
      final config = jsonDecode((await c.generateConfig())!) as Map;
      final eps = (config['endpoints'] as List).cast<Map<String, dynamic>>();
      expect(eps.map((e) => (e['tag'], e['type'])), [('w', 'masque-client')]);

      SettingsStorage.resetCacheForTesting();
      final again = await open();
      expect(enabled(again), [true, false]);
      expect(await SettingsStorage.getMasqueRejectsRestored(), isTrue);

      // Отметка стоит: второй раз не включает даже с той же причиной.
      await again.replaceList(
          0, _folder([_m(raw, reason: _reason), _m(jsonEncode(_masque('off')))]));
      await again.restoreMasqueRejects();
      expect(enabled(again), [false, false]);
    });

    test('человек включил и снова выключил — не трогается', () async {
      await store([
        _folder([_m(jsonEncode(_masque('w')), reason: _reason)]),
      ]);
      final c = await open();
      await c.toggleMemberAt(0, 0);
      await c.toggleMemberAt(0, 0);
      await c.restoreMasqueRejects();
      expect(enabled(c), [false]);
    });

    test('включение через API снимает вердикт, выключение — нет', () async {
      final raw = jsonEncode(_masque('w'));
      await store([
        _folder([_m(raw, reason: 'bad key')]),
        _own(raw, reason: 'bad key'),
      ]);
      final c = await open();
      List<StoredWarning> member() =>
          (c.entries[0].list as FolderServers).members.single.warnings;
      List<StoredWarning> own() => (c.entries[1].list as UserServer).warnings;

      await c.setMembersEnabled(0, {0}, false);
      c.entries[1].enabled = false;
      expect([member().length, own().length], [1, 1]);

      await c.setMembersEnabled(0, {0}, true);
      c.entries[1].enabled = true;
      await c.persistSources();
      expect([member(), own()], [isEmpty, isEmpty]);
      expect(enabled(c), [true]);
      expect(c.entries[1].enabled, isTrue);
    });

    test('выключенная подписка сама остаётся выключенной', () async {
      await store([_sub(enabled: false)]);
      final c = await open();
      await c.restoreMasqueRejects();
      final s = c.entries.single.list as SubscriptionServers;
      expect(s.enabled, isFalse);
      expect(s.disabledHashes.keys, ['s2', 's3']);
      expect(await SettingsStorage.getMasqueRejectsRestored(), isTrue);
    });

    test('замена настроек снимком: отметка устройства остаётся и чужой не '
        'считается', () async {
      await store([_folder(const [])]);
      await SettingsStorage.markMasqueRejectsRestored();
      final raw = await SettingsStorage.exportRaw();
      expect(await SettingsStorage.replaceRaw(raw), isEmpty);
      expect(await SettingsStorage.getMasqueRejectsRestored(), isTrue);
    });

    test('плашка прошлого прохода: включённых в ней нет, отказ не показан',
        () async {
      await store([
        _folder([_m(jsonEncode(_masque('w')), reason: _reason)]),
      ]);
      final c = await open();
      await c.restoreMasqueRejects();
      Map<String, Object?> row(String tag, String source) =>
          {'tag': tag, 'reason': 'x', 'source_id': source, 'node_key': tag};
      Future<String?> shown(String refusal) async {
        messenger.setMockMethodCallHandler(
            bg,
            (call) async => call.method == 'takeNotice'
                ? {
                    'servers': null,
                    'ruleSets': false,
                    'coreReject': jsonEncode({
                      'disabled': [row('w', 'f'), row('bad', 'other')],
                      'refusal': refusal,
                    }),
                  }
                : null);
        await BackgroundUpdateBridge.restoreNotice();
        String? got;
        BackgroundUpdateBridge.applyPendingNotice(
            onRefusal: (r) => got = r, restored: c.masqueRestored);
        return got;
      }

      expect(await shown('decode config: outbounds[3]: $_reason'), isNull);
      expect(CoreRejectState.I.bannerNodes.map((d) => d.tag), ['bad']);
      expect(await shown('other error'), 'other error');
    });

    group('вставка в папку: то же правило, что у своего сервера', () {
      final client = {
        'type': 'masque-client',
        'tag': 'c',
        'server': 'h.example',
        'server_port': 443,
      };
      final other = {'type': 'some-new-type', 'tag': 'n', 'x': 1};
      final socks = {
        'type': 'socks',
        'tag': 's',
        'server': 'h.example',
        'server_port': 1080,
      };
      final cases = <String, (Object, List<String>)>{
        'masque-client': (client, ['c']),
        'другой незнакомый тип': (other, ['n']),
        'документ с одним незнакомым': (
          {'outbounds': [client, {'type': 'direct', 'tag': 'direct'}]},
          ['c'],
        ),
        'массив: знакомый и незнакомый': ([socks, client], ['s', 'c']),
        'документ: знакомый и незнакомый': (
          {'outbounds': [socks, other]},
          ['s', 'n'],
        ),
      };
      for (final MapEntry(key: name, value: (input, tags)) in cases.entries) {
        test(name, () async {
          await store([_folder(const [])]);
          final c = await open();
          expect(await c.addMembersToFolder(0, jsonEncode(input)), isNull);
          List<String?> memberTags(SubscriptionController c) =>
              (c.entries.first.list as FolderServers)
                  .members
                  .map((m) => m.node?.tag)
                  .toList();
          expect(memberTags(c), tags);
          SettingsStorage.resetCacheForTesting();
          expect(memberTags(await open()), tags, reason: 'после перезапуска');

          await c.addFromInput(jsonEncode(input));
          expect(c.lastError, isNull);
          expect([
            for (final e in c.entries.skip(1))
              for (final n in e.list.nodes) n.tag.replaceAll(' #2', ''),
          ], tags);
        });
      }

      test('не сервер по-прежнему отвергается', () async {
        await store([_folder(const [])]);
        final c = await open();
        expect(await c.addMembersToFolder(0, '{"foo": 1}'), isNotNull);
        expect(c.entries.first.list.nodes, isEmpty);
      });
    });
  });
}
