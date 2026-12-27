// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_replace.dart';
import 'package:lxbox/services/rule_target_servers.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/folders.dart';
import 'package:lxbox/services/debug/handlers/groups.dart';
import 'package:lxbox/services/debug/handlers/rules.dart';
import 'package:lxbox/services/debug/handlers/subs.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// 790 (27.12.2026) — папка, заменённая группой, как цель правила: ставится и
/// снимается через API, ссылки и Направления идут за ней.
void main() {
  setUpAll(loadEngineSections);

  late Directory tempDir;
  late SubscriptionController controller;

  DebugContext ctx() => DebugContext(
        registry: DebugRegistry.I,
        appStartedAt: DateTime.utc(2026, 7, 4),
      );

  DebugRequest req(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String> query = const {},
  }) =>
      DebugRequest.forTest(
        method: method,
        path: path,
        query: query,
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      );

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('folders_handler_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    controller = SubscriptionController();
    await controller.init();
    DebugRegistry.I.sub = controller;
  });

  tearDown(() async {
    DebugRegistry.I.sub = null;
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  FolderMember member(String name) => FolderMember(
      raw: 'vless://u-$name@h.example:443?type=ws&security=tls#$name');

  Future<void> boot({SourceReplace? replace, bool enabled = true}) async {
    controller.debugSetEntries([
      SubscriptionEntry(
        list: FolderServers(
          id: 'F',
          name: 'WARP',
          enabled: enabled,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          members: [member('de-1'), member('de-2')],
          replace: replace,
        ),
      ),
    ]);
    await controller.persistSources();
    // ignore: invalid_use_of_visible_for_testing_member
    await SettingsStorage.setDirections(const [
      Direction(tag: 'vpn-1', label: 'Main'),
      Direction(tag: 'vpn-2', label: 'Germany', nodeFilter: '^de-'),
      Direction(tag: 'vpn-3', label: 'France', nodeFilter: '^fr-'),
    ]);
  }

  Future<void> rule(String outbound) => SettingsStorage.saveCustomRules([
        CustomRuleTree.flat(
            name: 'YouTube', domains: const ['a.test'], outbound: outbound),
      ]);
  Future<String> ruleOut() async =>
      (await SettingsStorage.getCustomRules()).single.outbound;
  Future<Map<String, List<String>>> includes() async => {
        for (final d in await SettingsStorage.getDirections()) d.tag: d.include,
      };
  Future<List<dynamic>> groups() async =>
      ((await groupsHandler(req('GET', '/groups'), ctx())) as JsonResponse)
          .body as List;
  Future<DebugResponse> patch(Object? replace,
          {Map<String, String> query = const {}}) =>
      subsHandler(
          req('PATCH', '/subs/F', body: {'replace': replace}, query: query),
          ctx());

  const auto = SourceReplace(mode: ReplaceMode.auto, tag: 'WARP');

  test('цели: все режимы; выключенная папка и занятое имя — нет', () async {
    for (final m in ReplaceMode.values) {
      await boot(replace: SourceReplace(mode: m, tag: 'WARP'));
      final t = replaceTargets([controller.entries.single.list]).single;
      expect((t.tag, t.count, t.replaceMode), ('WARP', 2, m));
    }
    await boot(replace: auto, enabled: false);
    expect(replaceTargets([controller.entries.single.list]), isEmpty);
    await boot(replace: const SourceReplace(mode: ReplaceMode.auto, tag: 'vpn-1'));
    expect(
        replaceTargets([controller.entries.single.list],
            directions: await SettingsStorage.getDirections()),
        isEmpty);
  });

  test('включить через API: группа видна и стоит там, где были серверы',
      () async {
    await boot();
    expect(await groups(), isEmpty);
    await patch({'mode': 'auto'});
    final g = (await groups()).single as Map;
    expect(g['tag'], 'WARP');
    expect((g['replaces'] as Map)['folder_id'], 'F');
    expect(await includes(),
        {'vpn-1': <String>[], 'vpn-2': ['WARP'], 'vpn-3': <String>[]});
  });

  test('снять, пока ведёт правило: 409 без правок, с target — перевод',
      () async {
    await boot();
    await patch({'mode': 'auto'});
    await rule('WARP');
    await expectLater(patch(null), throwsA(isA<Conflict>()));
    expect(controller.entries.single.replace, isNotNull);
    expect(await ruleOut(), 'WARP');
    controller.entries.single.overrideDetour = const NodeLink(tag: 'WARP');
    await controller.persistSources();
    final done = await patch(null, query: {'target': 'vpn-1'}) as JsonResponse;
    expect((done.body as Map)['lost_detours'], ['WARP']);
    expect(controller.entries.single.replace, isNull);
    expect(await ruleOut(), 'vpn-1');
    expect((await includes())['vpn-2'], isEmpty);
  });

  test('смена режима правило не трогает', () async {
    await boot(replace: auto);
    await rule('WARP');
    await patch({'mode': 'both'});
    expect(await ruleOut(), 'WARP');
  });

  for (final keep in [true, false]) {
    test('удаление папки (серверы остаются: $keep) переводит правило',
        () async {
      await boot(replace: auto);
      await rule('WARP');
      Future<DebugResponse> del(Map<String, String> q) => foldersHandler(
          req('DELETE', '/folders/F', query: {'keep_servers': '$keep', ...q}),
          ctx());
      await expectLater(del(const {}), throwsA(isA<Conflict>()));
      expect(controller.entries, hasLength(1));
      await del({'target': 'vpn-1'});
      expect(await ruleOut(), 'vpn-1');
      expect(controller.entries, hasLength(keep ? 2 : 0));
    });
  }

  test('вторая группа из тех же серверов создаётся, заметка называет готовую',
      () async {
    await boot(replace: auto);
    Future<JsonResponse> create(String tag, List<String> tags) async =>
        await groupsHandler(
            req('POST', '/groups', body: {
              'tag': tag,
              'members': [
                for (final t in tags)
                  {'type': 'node', 'folder_id': 'F', 'tag': t},
              ],
            }),
            ctx()) as JsonResponse;
    final whole = await create('g', ['de-1', 'de-2']);
    expect(whole.status, 201);
    expect((whole.body as Map)['note'], contains('"WARP"'));
    expect((await create('h', ['de-1'])).body, isNot(contains('note')));
    await expectLater(groupsHandler(req('DELETE', '/groups/WARP'), ctx()),
        throwsA(isA<Conflict>()));
  });

  // 28.12.2026 — владелец: «А чё создает через направление? Могла бы и через
  // папку делать».
  test('папка сама говорит, как стать целью; правило — той же пачкой', () async {
    await boot();
    Future<Map> folder() async =>
        ((await foldersHandler(req('GET', '/folders/F'), ctx()))
            as JsonResponse)
            .body as Map;
    // Имя папки занято Направлением: в запросе — свободное.
    // ignore: invalid_use_of_visible_for_testing_member
    await SettingsStorage.setDirections(const [
      Direction(tag: 'vpn-1', label: 'Main'),
      Direction(tag: 'WARP', label: 'Other'),
    ]);
    final before = await folder();
    expect(before['rule_target'], isNull);
    final make = before['make_group'] as Map;
    final name = ((make['body'] as Map)['replace'] as Map)['tag'];
    expect(name, 'WARP #2');
    // Запрос — рабочий как есть, имя цели — ровно обещанное.
    final made = await subsHandler(
        req(make['method'] as String, make['path'] as String,
            body: (make['body'] as Map).cast<String, dynamic>()),
        ctx()) as JsonResponse;
    expect((made.body as Map)['rule_target'], name);
    expect(made.body, isNot(contains('make_group')));
    final added = await rulesHandler(
        req('POST', '/rules', body: {
          'name': 'YouTube',
          'domain_suffixes': ['youtube.com'],
          'outbound': name,
        }),
        ctx()) as JsonResponse;
    expect(added.status, 201);
    expect(await ruleOut(), name);
    // Прочитанная папка принимается обратно.
    await subsHandler(
        req('PATCH', '/subs/F',
            body: (jsonDecode(jsonEncode(await folder())) as Map)
                .cast<String, dynamic>()),
        ctx());
    expect((await folder())['rule_target'], name);
  });
}
