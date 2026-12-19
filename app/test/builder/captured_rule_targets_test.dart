import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../parser/engine_test_setup.dart';

// Задача 790 — перехват тега: правило и DNS-сервер выбраны на одиночный
// сервер «NL», а источник выше по списку (папка) выпустил узел с тем же
// тегом. Узел папки забирает «NL», сервер становится «NL-1», правило ушло бы
// на чужой узел. Узлы подписок под запретом (владелец, 03.12.2026): сборка
// снимает правило, DNS-сервер выпадает, Home называет правило и тег;
// хранилище не трогается.

void main() {
  setUpAll(loadEngineSections);

  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_790_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => tmp.path);
    SettingsStorage.resetCacheForTesting();
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } catch (_) {}
  });

  WizardTemplate template() => WizardTemplate(
        groupTemplates: GroupTemplates(),
        vars: const [],
        varSections: const [],
        config: {
          'outbounds': [
            {'tag': 'direct-out', 'type': 'direct'},
            {'tag': 'block', 'type': 'block'},
          ],
          'route': {'rules': []},
        },
        selectableRules: const [],
        dnsOptions: const {},
        pingOptions: const {},
        speedTestOptions: const {},
      );

  const uriNL = 'vless://u@h1.example:443?type=ws&security=tls#NL';

  UserServer server() => UserServer(
        id: 'u',
        name: 'u',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        origin: UserSource.paste,
        nodes: [parseUri(uriNL)!],
      );

  FolderServers folder() => FolderServers(
        id: 'F1',
        name: 'Work',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [
          FolderMember(
              raw: 'vless://u@h2.example:443?type=ws&security=tls#NL'),
        ],
      );

  Future<BuildResult> build(List<ServerList> lists) async {
    await SettingsStorage.saveDnsServers([
      DnsServerInline(
        enabled: true,
        tag: 'doh',
        body: const {
          'type': 'https',
          'server': '1.1.1.1',
          'detour': 'NL',
        },
      ),
    ]);
    final r = await buildConfig(
      lists: lists,
      template: template(),
      settings: BuildSettings(
        directions: const [Direction(tag: 'vpn-1', label: 'Main')],
        customRules: [
          CustomRuleTree.flat(
              name: 'To NL', domains: const ['a.example'], outbound: 'NL'),
        ],
      ),
    );
    expect(r.validation.isOk, true, reason: r.validation.issues.join('\n'));
    return r;
  }

  test('сервер выше папки — тег его, предупреждения нет', () async {
    final r = await build([server(), folder()]);
    expect(r.capturedTargets, isEmpty);
    final rules = ((r.config['route'] as Map)['rules'] as List)
        .cast<Map<String, dynamic>>();
    expect(rules.where((x) => x['outbound'] == 'NL'), isNotEmpty);
  });

  test('цель — сервер папки: правило и DNS-сервер в конфиге', () async {
    final r = await build([folder()]);
    expect(r.capturedTargets, isEmpty);
    final rules = ((r.config['route'] as Map)['rules'] as List)
        .cast<Map<String, dynamic>>();
    expect(rules.where((x) => x['outbound'] == 'NL'), isNotEmpty);
    final servers = ((r.config['dns'] as Map)['servers'] as List)
        .cast<Map<String, dynamic>>();
    expect(servers.singleWhere((x) => x['tag'] == 'doh')['detour'], 'NL');
  });

  test('цель — узел подписки: правило снято', () async {
    final r = await build([
      SubscriptionServers(
        id: 's',
        name: 'Sub',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://provider.example/s',
        nodes: [parseUri(uriNL)!],
      ),
    ]);
    expect(r.capturedTargets, contains(
        const CapturedTarget(owner: 'To NL', target: 'NL', source: 'Sub')));
  });

  test('папка выше сервера забрала тег — правило и DNS-сервер сняты, '
      'код rule_target_not_root', () async {
    final r = await build([folder(), server()]);
    expect(r.capturedTargets, contains(
        const CapturedTarget(owner: 'To NL', target: 'NL', source: 'Work')));
    expect(
        r.capturedTargets.where((c) => c.dns && c.target == 'NL'), isNotEmpty);
    final rules = ((r.config['route'] as Map)['rules'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    expect(rules.where((x) => x['outbound'] == 'NL'), isEmpty);
    final servers =
        ((r.config['dns'] as Map?)?['servers'] as List? ?? const [])
            .cast<Map<String, dynamic>>();
    expect(servers.where((x) => x['tag'] == 'doh'), isEmpty);
    // Контракт 1.1.198 — код реестра на правило и на DNS-сервер.
    final rule =
        r.buildCodes.singleWhere((w) => w.code == kRuleTargetNotRootCode);
    expect(rule.params, {'rule': 'To NL', 'target': 'NL'});
    expect(rule.renderEn(), isNot(contains('{')));
    // Контракт 1.1.200 — у DNS-сервера свой код.
    final dns =
        r.buildCodes.singleWhere((w) => w.code == kDnsDetourNotRootCode);
    expect(dns.params, {'server': 'doh', 'target': 'NL'});
    expect(dns.renderEn(), isNot(contains('{')));
  });
}
