// 802 — «Выключить» на карточке удаления: настоящие обработчики, каждый вид.
// Выключение идёт тем же путём, что переключатель на экране, и ссылки ведут
// себя так же.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/data_kinds.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/ai_chat/secret_sources.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/direction_mutations.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';

import '../../parser/engine_test_setup.dart';
import '../../storage_migration/golden_harness.dart';

void main() {
  setUpAll(loadEngineSections);
  late StorageSandbox box;
  late AiSecretLabels labels;

  Future<void> seed() async {
    await box.settingsFile.writeAsString(jsonEncode({
      'storage_version': 3,
      'vars': {
        'dns_final': 'keep', 'dns_default_domain_resolver': 'keep',
        // Без пересборки: она сама дописывает записи пресетов.
        'config_locked_for_debug': 'true',
      },
      'directions': [
        {'tag': 'vpn-1', 'label': 'Main', 'enabled': true},
        {'tag': 'Дом 2', 'label': 'Home', 'enabled': true},
      ],
      'route_final': 'Дом 2',
      'sources': [
        {'kind': 'chain', 'tag': 'my chain', 'enabled': true, 'hops': []},
      ],
      'rules': [
        {
          'kind': 'inline', 'id': 'r1', 'name': 'To home', 'enabled': true,
          'body': {'domain_suffix': ['.a'], 'outbound': 'Дом 2'},
        },
        {
          'kind': 'inline', 'id': 'r2', 'name': 'To chain', 'enabled': true,
          'body': {'domain_suffix': ['.b'], 'outbound': 'my chain'},
        },
      ],
      'mixins': [
        {'id': 'm1', 'name': 'M', 'enabled': true, 'target': 'log.level', 'op': 'set', 'value': 'warn'},
      ],
      'dns': {
        'servers': [
          for (final t in ['keep', 'home dns', 'used'])
            {'kind': 'user', 'tag': t, 'enabled': true, 'body': {'type': 'udp', 'server': '9.9.9.9'}},
        ],
        'rules': [
          {
            'kind': 'user', 'name': 'r', 'enabled': true,
            'body': {'domain_suffix': ['.a'], 'server': 'used'},
          },
        ],
      },
    }));
    resetStorageCaches();
    DebugRegistry.I.sub?.dispose();
    DebugRegistry.I.sub = SubscriptionController();
    await DebugRegistry.I.sub!.init();
  }

  setUp(() async {
    box = await StorageSandbox.create();
    TemplateLoader.invalidate();
    labels = AiSecretLabels(delimiter: '⟦testtest⟧');
    DebugRegistry.I.home = HomeController();
    await seed();
  });
  tearDown(() async {
    DebugRegistry.I.home?.dispose();
    DebugRegistry.I.sub?.dispose();
    DebugRegistry.I.home = null;
    DebugRegistry.I.sub = null;
    await box.dispose();
  });

  AiBatchRunner runner() => AiBatchRunner(
      labels: labels, collectSecrets: AiSecretCollector(labels).collect);

  String path(String base, String tag) => '$base/${Uri.encodeComponent(tag)}';
  AiCall delete(String api) => AiCall(method: 'DELETE', api: api);

  /// Нажатие «Выключить»; ответ — настройки после него.
  Future<Map<String, dynamic>> press(String api) async {
    final call = delete(api);
    expect(await runner().canDisable(call), isTrue, reason: api);
    final r = await runner().run([call],
        consent: {...AiDataKind.values}, approved: true, disable: true);
    expect(r.single.disable?.status, 200, reason: '$api ${r.single.toJson()}');
    expect((r.single.disable!.body as Map)['enabled'], false, reason: api);
    // Второй раз выключать нечего.
    expect(await runner().canDisable(call), isFalse, reason: api);
    return SettingsStorage.exportRaw();
  }

  test('направление: ссылки уходят, как при выключении на экране', () async {
    final pressed = await press(path('/directions', 'Дом 2'));
    expect(pressed['route_final'], isNot('Дом 2'));

    await seed();
    final d = (await SettingsStorage.getDirections())
        .firstWhere((x) => x.tag == 'Дом 2');
    await DirectionMutations.update(
        d.copyWith(enabled: false), DebugRegistry.I.sub);
    final screen = await SettingsStorage.exportRaw();
    for (final k in ['directions', 'rules', 'route_final', 'sources', 'dns']) {
      expect(jsonEncode(pressed[k]), jsonEncode(screen[k]), reason: k);
    }
  });

  test('цепочка: правила на неё остаются, как при выключении в списке',
      () async {
    final pressed = await press(path('/chains', 'my chain'));

    await seed();
    final c = (await SettingsStorage.getChains()).single;
    await SettingsStorage.updateChain(c.copyWith(enabled: false));
    final screen = await SettingsStorage.exportRaw();
    for (final k in ['rules', 'sources']) {
      expect(jsonEncode(pressed[k]), jsonEncode(screen[k]), reason: k);
    }
  });

  test('правка конфига, DNS-сервер, правило DNS', () async {
    final m = await press('/mixins/m1');
    expect(((m['mixins'] as List).single as Map)['enabled'], false);

    const dns = '/settings/dns_options';
    final s = await press(path('$dns/servers', 'home dns'));
    expect([for (final x in (s['dns'] as Map)['servers'] as List) x['enabled']],
        [true, false, true]);
    // Со ссылками — только когда в удалении есть замена, и она же действует.
    final used = path('$dns/servers', 'used');
    expect(await runner().canDisable(delete(used)), isFalse);
    final t = await press('$used?target=keep');
    expect(((t['dns'] as Map)['rules'] as List).single['body']['server'], 'keep');

    final r = await press(path('$dns/rules', 'r'));
    expect(((r['dns'] as Map)['rules'] as List).single['enabled'], false);
  });

  test('главное направление не выключить', () async {
    expect((await SettingsStorage.getDirections()).first.isRequired, isTrue);
    expect(await runner().canDisable(delete('/directions/vpn-1')), isFalse);
  });
}
