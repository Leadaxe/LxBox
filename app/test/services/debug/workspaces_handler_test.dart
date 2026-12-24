// `/workspaces/*` — список, копия, переименование, удаление.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/workspaces.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/workspaces/workspace_controller.dart';
import 'package:lxbox/services/workspaces/workspace_store.dart';

import '../assistant/assistant_fixtures.dart';

void main() {
  setUp(() async {
    WorkspaceStore.I.resetForTesting();
    WorkspaceController.I.resetForTesting();
    await setUpTempStorage();
  });

  Future<Map> call(String method, String path, [String body = '']) async {
    final r = await workspacesHandler(
      DebugRequest.forTest(method: method, path: path, body: body.codeUnits),
      DebugContext(
          registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026)),
    ) as JsonResponse;
    return {'status': r.status, ...r.body as Map};
  }

  List<String> names(Map r) => [
        for (final w in r['workspaces'] as List) (w as Map)['name'] as String,
      ];

  Future<String> settingsOf(String name) async =>
      File('${(await WorkspaceStore.I.slotDirForTesting(name)).path}'
              '/lxbox_settings.json')
          .readAsString();

  test('до первой копии — одно текущее пространство', () async {
    final r = await call('GET', '/workspaces');
    expect(r['current'], 'Default');
    expect(names(r), ['Default']);
  });

  test('копия держит прежние настройки, текущее не меняется', () async {
    await SettingsStorage.setVar('probe', 'before');
    final r = await call('POST', '/workspaces', '{"name":"Before AI"}');
    expect(r['status'], 201);
    expect(r['current'], 'Default');
    expect(names(r), ['Default', 'Before AI']);
    await SettingsStorage.setVar('probe', 'after');
    await SettingsStorage.flushToDisk();
    expect(await settingsOf('Before AI'), contains('before'));
    expect(await settingsOf('Before AI'), isNot(contains('after')));
  });

  test('занятое имя, и имя текущего тоже, — 409, копия не перезаписана',
      () async {
    await SettingsStorage.setVar('probe', 'before');
    await call('POST', '/workspaces', '{"name":"A"}');
    await SettingsStorage.setVar('probe', 'after');
    for (final n in ['A', 'Default']) {
      await expectLater(call('POST', '/workspaces', '{"name":"$n"}'),
          throwsA(isA<Conflict>()));
    }
    expect(await settingsOf('A'), contains('before'));
  });

  test('переименование и удаление, имя с пробелом в пути', () async {
    await call('POST', '/workspaces', '{"name":"A b"}');
    var r = await call('PATCH', '/workspaces/A%20b', '{"name":"C"}');
    expect(names(r), ['Default', 'C']);
    r = await call('DELETE', '/workspaces/C');
    expect(names(r), ['Default']);
    expect((await WorkspaceStore.I.slotDirForTesting('C')).existsSync(),
        isFalse);
  });

  test('отказы', () async {
    await expectLater(
        call('DELETE', '/workspaces/Default'), throwsA(isA<Conflict>()));
    await expectLater(
        call('DELETE', '/workspaces/none'), throwsA(isA<NotFound>()));
    await expectLater(call('PATCH', '/workspaces/none', '{"name":"x"}'),
        throwsA(isA<NotFound>()));
    for (final body in ['{"name":"../x"}', '{"name":""}', '{}', '{"nme":"x"}']) {
      await expectLater(
          call('POST', '/workspaces', body), throwsA(isA<BadRequest>()),
          reason: body);
    }
  });
}
