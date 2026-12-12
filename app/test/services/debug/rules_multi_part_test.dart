// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/rules.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/rule_set_downloader.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../../support/multi_part_rule.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

// Правило из нескольких частей (решение владельца 12.12.2026, контракт
// 1.1.215): живое хранение и Debug API держат массив одним правилом — одна
// запись с массивом в `body`, один `id`; проверка тела та же, что в
// редакторе.

void main() {
  late Directory tempDir;
  late DebugContext ctx;

  File mainFile() => File('${tempDir.path}/docs/lxbox_settings.json');
  List<Map<String, dynamic>> recordsOnDisk() =>
      ((jsonDecode(mainFile().readAsStringSync()) as Map)['rules'] as List)
          .cast<Map<String, dynamic>>();

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('lxbox-rules-multi-part');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    RuleSetDownloader.resetCacheForTesting();
    ctx = DebugContext(
      registry: DebugRegistry.I,
      appStartedAt: DateTime.utc(2026, 12, 12),
    );
  });

  tearDown(() async {
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  Future<Object?> call(String method, String path,
      [Map<String, dynamic>? body]) async {
    final res = await rulesHandler(
      DebugRequest.forTest(
        method: method,
        path: path,
        query: const {},
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      ),
      ctx,
    );
    return (res as JsonResponse).body;
  }

  test('хранение: сохранить и загрузить заново — одно правило, не семь',
      () async {
    final rule =
        CustomRuleJson(id: 'tg', name: 'Telegram v6', json: kOwnerTelegramV6);
    await SettingsStorage.saveCustomRules([rule]);
    final record = recordsOnDisk().single;
    expect(record['id'], 'tg');
    expect(record['body'], jsonDecode(kOwnerTelegramV6));
    SettingsStorage.resetCacheForTesting();
    final back = await SettingsStorage.getCustomRules();
    expect(back, [rule]);
  });

  test('POST массива — одно правило с одним id; GET отдаёт текст массива',
      () async {
    final created = await call('POST', '/rules', {
      'kind': 'json',
      'name': 'Telegram v6',
      'json': kOwnerTelegramV6,
    }) as Map<String, dynamic>;
    final id = created['id'] as String;
    final records = recordsOnDisk();
    expect(records, hasLength(1));
    expect(records.single['id'], id);
    expect(records.single['body'], hasLength(7));
    SettingsStorage.resetCacheForTesting();
    final listed = await call('GET', '/rules') as List;
    expect(listed, hasLength(1));
    final one = listed.single as Map<String, dynamic>;
    expect(one['id'], id);
    expect(jsonDecode(one['json'] as String), jsonDecode(kOwnerTelegramV6));
    // PATCH выключателя — та же одна запись, тот же id, части целы.
    await call('PATCH', '/rules/$id', {'enabled': false});
    final patched = recordsOnDisk().single;
    expect(patched['id'], id);
    expect(patched['enabled'], isFalse);
    expect(patched['body'], jsonDecode(kOwnerTelegramV6));
  });

  // Контракт 1.1.216 — `outbound` json-правила: Направление частей с `@outbound`.
  test('POST с @outbound и outbound: выбор в vars.out; GET отдаёт outbound; PATCH '
      'меняет и снимает выбор', () async {
    final created = await call('POST', '/rules', {
      'kind': 'json',
      'name': 'Telegram',
      'json': kOwnerTelegramViaOut,
      'outbound': 'vpn-1',
    }) as Map<String, dynamic>;
    final id = created['id'] as String;
    expect(created['outbound'], 'vpn-1');
    expect(recordsOnDisk().single['vars'], {'outbound': 'vpn-1'});
    await call('PATCH', '/rules/$id', {'outbound': 'vpn-2'});
    expect(recordsOnDisk().single['vars'], {'outbound': 'vpn-2'});
    final cleared =
        await call('PATCH', '/rules/$id', {'outbound': ''}) as Map;
    expect(cleared['outbound'], '');
    expect(recordsOnDisk().single.containsKey('vars'), isFalse);
    expect(recordsOnDisk().single['body'], hasLength(7));
  });

  test('outbound у json-правила без @outbound → 400', () async {
    Future<Object?> reject(Future<Object?> Function() f) async {
      try {
        await f();
      } on BadRequest catch (e) {
        return e.message;
      }
      return null;
    }

    expect(
        await reject(() => call('POST', '/rules', {
              'kind': 'json',
              'name': 'Plain',
              'json': kOwnerTelegramV6,
              'outbound': 'vpn-1',
            })),
        contains('@outbound'));
    // Reject — не Направление: на месте `@outbound` он стал бы висячей целью.
    expect(
        await reject(() => call('POST', '/rules', {
              'kind': 'json',
              'name': 'Telegram',
              'json': kOwnerTelegramViaOut,
              'outbound': 'reject',
            })),
        contains('reject'));
    expect(
        await reject(() => call('POST', '/rules', {
              'kind': 'json',
              'name': 'Telegram',
              'json': kOwnerTelegramViaOut,
              'outbound': 'drop',
            })),
        contains('drop'));
    expect(mainFile().existsSync() ? recordsOnDisk() : const [], isEmpty);
  });

  test('POST: пустой массив, не-объект и refs в части → 400 с текстом '
      'редактора', () async {
    Future<String> reason(String json) async {
      try {
        await call(
            'POST', '/rules', {'kind': 'json', 'name': 'x', 'json': json});
      } on BadRequest catch (e) {
        return e.message;
      }
      fail('ожидался 400 на $json');
    }

    expect(await reason('[]'), 'Enter at least one rule object.');
    expect(await reason('[{"action":"sniff"}, 7]'),
        'Element 2 is not a JSON object.');
    expect(
        await reason(
            '[{"refs":["https://x/a.srs"],"outbound":"direct-out"}]'),
        'Element 1: "refs" works only in a single-rule body.');
    expect(await SettingsStorage.getCustomRules(), isEmpty);
  });
}
