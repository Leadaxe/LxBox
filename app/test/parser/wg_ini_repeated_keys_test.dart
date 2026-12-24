import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_dialect.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/config_dirty_check.dart';
import 'package:lxbox/services/parser/ini_parser.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/wireguard/wg_ini_export.dart';

import 'engine_test_setup.dart';

/// Контракт 1.1.266 — повтор `Address` / `AllowedIPs` в `.conf` складывается
/// (сами правила — корпус `body/wgconf/ini_repeated_*`). Здесь — пути вокруг
/// разбора: экспорт обратно в `.conf`, правка источника, сохранённый сервер.
void main() {
  setUpAll(loadEngineSections);

  const priv = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaA=';
  const pub = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbA=';
  const v4 = '10.0.0.2/32';
  const v6 = 'fd00::2/128';

  String conf({bool awg = false, List<String> addresses = const [v4, v6]}) => [
    '[Interface]',
    'PrivateKey = $priv',
    for (final a in addresses) 'Address = $a',
    if (awg) ...['Jc = 4', 'Jmin = 40', 'Jmax = 70', 'H1 = 1234567'],
    '',
    '[Peer]',
    'PublicKey = $pub',
    'Endpoint = h.example:51820',
    'AllowedIPs = 10.1.0.0/16',
    'AllowedIPs = 10.2.0.0/16',
    '',
  ].join('\n');

  Map<String, dynamic> body(NodeSpec n) =>
      jsonDecode(jsonEncode(n.emit(TemplateVars.empty).map))
          as Map<String, dynamic>;

  Object? allowed(Map<String, dynamic> b) =>
      ((b['peers'] as List).single as Map)['allowed_ips'];

  for (final awg in [false, true]) {
    test('экспорт в .conf и обратно: адреса на месте (awg: $awg)', () {
      final b = body(parseWireguardIni(conf(awg: awg))!);
      expect(b['address'], [v4, v6]);
      expect(allowed(b), ['10.1.0.0/16', '10.2.0.0/16']);
      final out = wireguardIniOf(b)!;
      expect(out.lost, isEmpty);
      final again = body(parseWireguardIni(out.text)!);
      expect(again['address'], b['address']);
      expect(allowed(again), allowed(b));
      expect(again['jc'], awg ? 4 : null);
    });
  }

  group('хранение', () {
    late Directory tmp;
    const channel = MethodChannel('plugins.flutter.io/path_provider');

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tmp = await Directory.systemTemp.createTemp('lxbox_wgini_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => tmp.path);
      SettingsStorage.resetCacheForTesting();
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      SettingsStorage.resetCacheForTesting();
      await tmp.delete(recursive: true);
    });

    Future<SubscriptionController> boot(String raw) async {
      await File('${tmp.path}/lxbox_settings.json').writeAsString(
        jsonEncode({
          'storage_version': 1,
          'directions_migrated': true,
          'sources': [
            sourceToRecord(
              UserServer(
                id: 's',
                name: '',
                enabled: true,
                tagPrefix: '',
                detourPolicy: DetourPolicy.defaults,
                origin: UserSource.paste,
                rawBody: raw,
                nodes: [parseWireguardIni(raw)!],
              ),
            ),
          ],
        }),
      );
      SettingsStorage.resetCacheForTesting();
      final c = SubscriptionController();
      addTearDown(c.dispose);
      await c.init();
      await c.rehydrationDone;
      return c;
    }

    UserServer server(SubscriptionController c) =>
        c.entries.single.list as UserServer;

    test(
      'сервер, добавленный раньше, после запуска несёт оба адреса',
      () async {
        final c = await boot(conf());
        expect(server(c).rawBody, conf());
        expect(body(server(c).nodes.single)['address'], [v4, v6]);
      },
    );

    // Форма обращения: файл Proton, сервер в папке, две строки Address подряд.
    // Конфиг на диске свежее настроек; пересобрать его при открытии окна и
    // перед Start велит только код версии приложения (задача 768).
    for (final updated in [true, false]) {
      test('сохранённый член папки: приложение обновили — $updated', () async {
        const methods = MethodChannel('com.leadaxe.lxbox/methods');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          methods,
          (call) async => switch (call.method) {
            'isConfigFromOtherVersion' => updated,
            'getFilesDir' => tmp.path,
            _ => null,
          },
        );
        addTearDown(() {
          messenger.setMockMethodCallHandler(methods, null);
          ConfigDirtyCheck.resetForTesting();
        });
        ConfigDirtyCheck.resetForTesting();
        SettingsStorage.configDirty = false;
        const raw =
            '[Interface]\n'
            '# Bouncing = 0\n'
            'PrivateKey = $priv\n'
            'Address = $v4\n'
            'Address = $v6\n'
            '\n'
            '[Peer]\n'
            '# CH-FREE#11\n'
            'PublicKey = $pub\n'
            'AllowedIPs = 0.0.0.0/0, ::/0\n'
            'Endpoint = 194.180.34.8:51820\n';
        await File('${tmp.path}/lxbox_settings.json').writeAsString(
          jsonEncode({
            'storage_version': 1,
            'directions_migrated': true,
            'sources': [
              sourceToRecord(
                FolderServers(
                  id: 'f',
                  name: 'Proton',
                  enabled: true,
                  tagPrefix: '',
                  detourPolicy: DetourPolicy.defaults,
                  members: [FolderMember(raw: raw)],
                ),
              ),
            ],
          }),
        );
        final saved = File('${tmp.path}/singbox_config.json');
        await saved.writeAsString('{}');
        await saved.setLastModified(
          DateTime.now().add(const Duration(hours: 1)),
        );
        SettingsStorage.resetCacheForTesting();
        final c = SubscriptionController();
        addTearDown(c.dispose);
        await c.init();
        expect(c.configDirty, updated);
        await c.rehydrationDone;
        final folder = c.entries.single.list as FolderServers;
        expect(folder.members.single.raw, raw);
        final config = jsonDecode((await c.generateConfig())!) as Map;
        final wg = (config['endpoints'] as List).cast<Map>().firstWhere(
          (e) => e['type'] == 'wireguard',
        );
        expect(wg['address'], [v4, v6]);
      });
    }

    test(
      'правка источника: вторая строка Address читается, текст прежний',
      () async {
        final c = await boot(conf(addresses: [v6]));
        expect(body(server(c).nodes.single)['address'], [v6]);
        expect(
          await c.updateConnectionAt(0, [conf()], dialect: SourceDialect.wgIni),
          isNull,
        );
        expect(server(c).rawBody, conf());
        expect(body(server(c).nodes.single)['address'], [v4, v6]);
      },
    );
  });
}
