// ignore_for_file: depend_on_referenced_packages
@Timeout(Duration(seconds: 90))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/contract/group_genus.dart';
import 'package:lxbox/services/core_reject/core_error_parse.dart';
import 'package:lxbox/services/core_reject/core_reject_guard.dart';
import 'package:lxbox/services/core_reject/core_reject_host.dart';
import 'package:lxbox/services/core_reject/core_reject_state.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/vpn/box_vpn_client.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

/// Задача 791 ч. 5 — страховка «ядро отвергло конфиг» (фича 478), когда
/// ядро называет виновником ГРУППУ, а не узел. Сборка настоящая
/// (`generateConfig`), хост — настоящий [AppCoreRejectHost]: его
/// `rebuild` и `disableNode` идут в контроллер; подменены только реальный
/// старт (сценарий) и `checkConfig` (канал).
///
/// Итог — честная остановка: ничего не выключается, VPN не поднимается,
/// автомат отдаёт дословный текст ядра.
class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Реальный старт — по сценарию; остальное — от [AppCoreRejectHost].
class _ScriptedHost extends AppCoreRejectHost {
  _ScriptedHost({
    required super.home,
    required super.sub,
    required super.rebuildAndSave,
    required super.vpn,
    required this.starts,
  });

  /// Ответы реальных стартов по порядку; `null` — ядро приняло.
  final List<String? Function()> starts;
  var startCalls = 0;
  final disableCalls = <String>[];

  @override
  Future<CoreAttempt> realStart() async {
    final e = starts[startCalls++]();
    return e == null ? const CoreAttempt.accepted() : CoreAttempt.rejected(e);
  }

  @override
  Future<CoreRejectNodeRef?> disableNode(String tag, String reason) {
    disableCalls.add(tag);
    return super.disableNode(tag, reason);
  }
}

String _vless(String uuid, String host, String name) =>
    'vless://$uuid@$host:443?type=tcp&security=none#$name';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const ccStatus = MethodChannel('lxbox/cc/status');
  const ccGroups = MethodChannel('lxbox/cc/groups');
  const checkChannel = MethodChannel('test/core_reject_group/check');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempDir;
  late HomeController home;

  /// Ответы `checkConfig` по порядку; `null` — ядро приняло.
  var checks = <String? Function()>[];
  var checkCalls = 0;

  setUpAll(() async {
    await loadEngineSections();
    await TemplateLoader.load();
  });
  tearDownAll(unloadEngineSections);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lxbox_791_5_reject_');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    HapticService.I.enabled = false;
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
    checks = [];
    checkCalls = 0;
    messenger.setMockMethodCallHandler(checkChannel, (call) async {
      expect(call.method, 'checkConfig');
      final e = checks[checkCalls++]();
      return {'ok': e == null, 'error': e ?? ''};
    });
    home = HomeController();
  });

  tearDown(() async {
    home.dispose();
    CoreRejectState.I.resetForTest();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final ch in [methods, ccStatus, ccGroups, checkChannel]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    SettingsStorage.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  AutoSelectSpec spec(String genus) => AutoSelectSpec(
        id: 'grp',
        tag: 'Grp',
        label: 'Grp',
        genus: genus,
        membership: const ExplicitMembers([
          NodeLink(folderId: 'f1', tag: 'A'),
          NodeLink(folderId: 'f1', tag: 'B'),
        ]),
        manualDefault: genus == GroupGenus.manual ? 'A' : '',
      );

  FolderServers folder(String genus) => FolderServers(
        id: 'f1',
        name: 'F',
        enabled: true,
        tagPrefix: 'F:',
        detourPolicy: const DetourPolicy(),
        members: [
          FolderMember(raw: _vless('u1', '1.1.1.1', 'A')),
          FolderMember(raw: _vless('u2', '2.2.2.2', 'B')),
          FolderMember.auto(spec(genus)),
        ],
      );

  List<Map<String, dynamic>> outbounds(String json) =>
      ((jsonDecode(json) as Map)['outbounds'] as List)
          .cast<Map<String, dynamic>>();

  String groupTag(SubscriptionController c) => c.lastEmittedGroupMap.entries
      .singleWhere((e) => e.value.tag == 'Grp')
      .key;

  String nodeTag(SubscriptionController c, String raw) => c
      .lastEmittedTagMap.entries
      .singleWhere((e) => e.value.tag == raw)
      .key;

  Future<SubscriptionController> controller(String genus) async {
    final c = SubscriptionController();
    await c.init();
    c.debugSetEntries([SubscriptionEntry(list: folder(genus))]);
    return c;
  }

  _ScriptedHost host(
    SubscriptionController c,
    List<String? Function()> starts,
  ) =>
      _ScriptedHost(
        home: home,
        sub: c,
        rebuildAndSave: c.generateConfig,
        vpn: BoxVpnClient.forTest(methods: checkChannel),
        starts: starts,
      );

  for (final (genus, type) in [
    (GroupGenus.manual, 'selector'),
    (GroupGenus.auto, 'urltest'),
  ]) {
    group('$type: ядро назвало группу', () {
      test('форма initialize на сигнальном старте → ошибка, ничего не '
          'выключено, VPN не поднят', () async {
        final c = await controller(genus);
        final json = (await c.generateConfig())!;
        final g = groupTag(c);
        final i = outbounds(json).indexWhere((o) => o['tag'] == g);
        expect(outbounds(json)[i]['type'], type);
        // Группы в карте узлов нет — её тег разбор не сопоставит.
        expect(c.lastEmittedTagMap.containsKey(g), isFalse);

        final err = 'Failed to start service: start or reload service: '
            'initialize outbound[$i] $type[$g]: missing tags';
        final h = host(c, [() => err]);
        final run = await CoreRejectGuard(h).run();

        expect(run.outcome, CoreRejectOutcome.failed);
        expect(run.started, isFalse);
        expect(run.error, err);
        expect(run.disabled, isEmpty);
        expect(run.rounds, 0);
        expect(h.startCalls, 1);
        expect(checkCalls, 0);
        // Разбор не назвал узла — до выключения дело не дошло.
        expect(h.disableCalls, isEmpty);
        expect(c.coreRejectedNodes, isEmpty);
        final again = (await c.generateConfig())!;
        expect(again.contains(nodeTag(c, 'A')), isTrue);
        expect(again.contains(nodeTag(c, 'B')), isTrue);
      });

      test('форма декодирования: индекс → тег группы, выключить нечем → '
          'ошибка', () async {
        final c = await controller(genus);
        final json = (await c.generateConfig())!;
        final g = groupTag(c);
        final i = outbounds(json).indexWhere((o) => o['tag'] == g);

        final err = 'decode config: outbounds[$i].x: json: unknown field "x"';
        // Индекс группы превращается в тег группы.
        final parsed = parseCoreRejection(
          err,
          CoreConfigTags.fromConfigJson(json,
              all: c.lastEmittedTagMap.keys.toSet()),
        );
        expect(parsed, isNotNull);
        expect(parsed!.tag, g);
        expect(parsed.type, type);
        // Группы в карте узлов нет — выключение возвращает null.
        expect(await c.disableNodeByCoreTag(g, 'x: json: unknown field "x"'),
            isNull);
        expect(c.coreRejectedNodes, isEmpty);

        final h = host(c, [() => err]);
        final run = await CoreRejectGuard(h).run();
        expect(run.outcome, CoreRejectOutcome.failed);
        expect(run.started, isFalse);
        expect(run.error, err);
        expect(run.disabled, isEmpty);
        expect(h.startCalls, 1);
        expect(checkCalls, 0);
        expect(h.disableCalls, [g]);
        expect(c.coreRejectedNodes, isEmpty);
      });

      test('сначала узел, потом группа в цикле check → узел выключен, '
          'группа — ошибка, финального старта нет', () async {
        final c = await controller(genus);
        final json = (await c.generateConfig())!;
        final a = nodeTag(c, 'A');
        final ia = outbounds(json).indexWhere((o) => o['tag'] == a);
        final first = 'start or reload service: '
            'initialize outbound[$ia] vless[$a]: bad uuid';

        late String groupErr;
        checks = [
          () {
            final g = groupTag(c);
            groupErr = 'initialize outbound[0] $type[$g]: missing tags';
            return groupErr;
          },
        ];
        final h = host(c, [() => first, () => fail('нет финального старта')]);
        final run = await CoreRejectGuard(h).run();

        expect(run.outcome, CoreRejectOutcome.failed);
        expect(run.started, isFalse);
        expect(run.error, groupErr);
        expect(run.disabled.map((d) => d.tag), [a]);
        expect(run.rounds, 1);
        expect(h.startCalls, 1);
        expect(checkCalls, 1);
        expect(h.disableCalls, [a]);
        expect(c.coreRejectedNodes.map((n) => n.reason), ['bad uuid']);
      });
    });
  }

  /// Группа сборки по сырому тегу; `null` — группы в конфиге нет.
  Map<String, dynamic>? groupOut(
    SubscriptionController c,
    String json,
    String raw,
  ) {
    final hit = c.lastEmittedGroupMap.entries.where((e) => e.value.tag == raw);
    if (hit.isEmpty) return null;
    return outbounds(json).singleWhere((o) => o['tag'] == hit.single.key);
  }

  for (final genus in [GroupGenus.manual, GroupGenus.auto]) {
    test('на практике: выключен один член папки ($genus) — группа без него',
        () async {
      final c = await controller(genus);
      await c.generateConfig();
      final a = nodeTag(c, 'A');
      final b = nodeTag(c, 'B');
      expect(await c.disableNodeByCoreTag(a, 'bad uuid'), isNotNull);
      final json = (await c.generateConfig())!;
      final g = groupOut(c, json, 'Grp')!;
      // Стоило бы ссылке на выключенный узел остаться — `outbound N not
      // found` / `default outbound not found` на старте, мимо checkConfig.
      expect(g['outbounds'], [b]);
      expect(g['default'], isNot(a));
    });
  }

  test('на практике: выключен default селектора подписки — группа без него',
      () async {
    const body = '{"outbounds":['
        '{"type":"vless","tag":"s-a","server":"sa.example","server_port":443,'
        '"uuid":"11111111-1111-1111-1111-111111111111"},'
        '{"type":"vless","tag":"s-b","server":"sb.example","server_port":443,'
        '"uuid":"22222222-2222-2222-2222-222222222222"},'
        '{"type":"selector","tag":"sgrp","outbounds":["s-a","s-b"],'
        '"default":"s-a"}]}';
    final c = SubscriptionController();
    await c.init();
    c.debugSetEntries([
      SubscriptionEntry(
        list: SubscriptionServers(
          id: 's1',
          name: 'sub',
          enabled: true,
          tagPrefix: 'S:',
          detourPolicy: DetourPolicy.defaults,
          url: 'https://example.com/sub',
          nodes: parseAll(decode(body)),
        ),
      ),
    ]);
    await c.generateConfig();
    final a = nodeTag(c, 's-a');
    final b = nodeTag(c, 's-b');
    expect(await c.disableNodeByCoreTag(a, 'bad uuid'), isNotNull);
    final json = (await c.generateConfig())!;
    final g = groupOut(c, json, 'sgrp')!;
    expect(g['outbounds'], [b]);
    expect(g['default'], isNot(a));
  });

  test('на практике: оба члена выключены — что сборка делает с группой',
      () async {
    final c = await controller(GroupGenus.manual);
    await c.generateConfig();
    final a = nodeTag(c, 'A');
    final b = nodeTag(c, 'B');
    expect(await c.disableNodeByCoreTag(a, 'bad uuid'), isNotNull);
    await c.generateConfig();
    expect(await c.disableNodeByCoreTag(b, 'bad uuid'), isNotNull);
    final json = (await c.generateConfig())!;
    // Пустую группу или ссылку на исключённый узел ядро бы отвергло
    // (`missing tags` / `not found`) — сборка группу без членов не пишет
    // вовсе, и ни одна группа конфига не ссылается на выключенные узлы.
    expect(c.lastEmittedGroupMap.values.where((s) => s.tag == 'Grp'),
        isEmpty);
    for (final o in outbounds(json)) {
      final members = o['outbounds'];
      if (members is! List) continue;
      expect(members, isNotEmpty, reason: '${o['tag']}');
      expect(members.contains(a) || members.contains(b), isFalse,
          reason: '${o['tag']}');
    }
  });
}
