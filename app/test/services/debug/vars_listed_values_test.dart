import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/settings.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';

import '../../storage_migration/golden_harness.dart';

/// 031 — `PUT /settings/vars/{key}`: у переменной с закрытым списком чужое
/// значение — 400 со списком, хранилище не меняется.
void main() {
  late StorageSandbox box;
  setUp(() async => box = await StorageSandbox.create());
  tearDown(() => box.dispose());

  Future<Map<String, dynamic>> put(String key, String value) async {
    final r = await settingsHandler(
      DebugRequest.forTest(
        method: 'PUT',
        path: '/settings/vars/$key',
        body: utf8.encode(jsonEncode({'value': value})),
      ),
      DebugContext(
          registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026, 12, 19)),
    );
    return (r as JsonResponse).body as Map<String, dynamic>;
  }

  Future<String?> stored(String key) async =>
      (await SettingsStorage.getAllVars())[key];

  test('tun_stack: go и system — как есть, прежние имена — go', () async {
    for (final (sent, want) in [
      ('system', 'system'),
      ('go', 'go'),
      ('gvisor', 'go'),
      ('system', 'system'),
      ('mixed', 'go'),
    ]) {
      expect((await put('tun_stack', sent))['value'], want, reason: sent);
      expect(await stored('tun_stack'), want, reason: sent);
    }
  });

  test('каждая переменная с закрытым списком: чужое — 400, своё — пишется',
      () async {
    // Кэш шаблона холодный: проверка обязана загрузить его сама.
    TemplateLoader.invalidate();
    await expectLater(put('tun_stack', 'lwip'), throwsA(isA<BadRequest>()));

    final listed = (await TemplateLoader.load())
        .vars
        .where((v) => !v.isRef && v.options.isNotEmpty && !v.optionsOpen)
        .toList();
    expect(listed.map((v) => v.name), contains('tun_stack'));
    for (final v in listed) {
      final good = v.optionValues.last;
      await put(v.name, good);
      final before = await SettingsStorage.exportRaw();
      await expectLater(
        put(v.name, 'lwip'),
        throwsA(isA<BadRequest>().having((e) => e.message, 'message',
            allOf([for (final o in v.optionValues) contains('"$o"')]))),
        reason: v.name,
      );
      expect(await SettingsStorage.exportRaw(), before, reason: v.name);
      expect(await stored(v.name), good, reason: v.name);
    }
  });

  test('открытый список и переменная без списка — любое значение', () async {
    await put('urltest_interval', '7m');
    expect(await stored('urltest_interval'), '7m');
    await put('subscription_user_agent', 'lwip');
    expect(await stored('subscription_user_agent'), 'lwip');
  });
}
