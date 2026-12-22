// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/config_node.dart';
import 'package:lxbox/models/import_rule.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_dialect.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/models/ui_msg.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/chains/chain_hop_targets.dart';
import 'package:lxbox/services/folder_find_replace.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/node_identity.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/sources.dart';
import 'package:lxbox/widgets/detour_target_picker.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';
import '../services/folder_rule_helper.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

String _profile(String name) =>
    File('contract/corpus/body/ovpn/$name.body').readAsStringSync();

/// Профиль OpenVPN на всех путях, которыми источник попадает в приложение:
/// вставка и файл, папка, тело подписки; дальше — хранение, бэкап, сборка.
void main() {
  setUpAll(loadEngineSections);

  late Directory tempDir;
  late SubscriptionController c;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ovpn_import_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    c = SubscriptionController();
    await c.init();
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  UserServer only() => c.entries.single.list as UserServer;

  test('вставка: узел OpenVPN, текст профиля сохранён, имя — сервер', () async {
    final text = _profile('tls_crypt');
    await c.addFromInput(text);
    expect(c.lastError, isNull);
    final us = only();
    expect(us.nodes.single.protocol, 'openvpn-client');
    expect(us.nodes.single.tag, contains('vpn.example.com'));
    expect(us.dialect, SourceDialect.ovpn);
    expect(us.rawBody.trim(), text.trim());
  });

  test('файл: имя файла — имя узла, переживает запись и чтение', () async {
    await c.addFromInput(_profile('tls_crypt'), nameHint: 'office');
    expect(only().nodes.single.tag, 'office');
    final back = sourceFromRecord(sourceToRecord(only())).value! as UserServer;
    expect(back.dialect, SourceDialect.ovpn);
    expect(back.nodes.single.tag, 'office');
    expect(back.nodes.single.protocol, 'openvpn-client');
  });

  test('ссылка в комментарии профиля не делает его подпиской', () async {
    await c.addFromInput(
      '# https://vpn.example.com/profile\n${_profile('tls_crypt')}',
    );
    expect(c.lastError, isNull);
    expect(only().nodes.single.protocol, 'openvpn-client');
  });

  test('без логина и пароля профиль принят, предупреждение на узле', () async {
    await c.addFromInput(_profile('userpass_missing'));
    expect(c.lastError, isNull);
    expect(
      only().nodes.single.warnings.whereType<RegistryWarning>().map(
        (w) => w.code,
      ),
      contains('ovpn_credentials_missing'),
    );
  });

  for (final (file, code) in [
    ('external_file', 'ovpn_external_file'),
    ('tap', 'ovpn_tap_unsupported'),
    ('static_challenge', 'ovpn_interactive_auth_unsupported'),
    ('unclosed_block', 'ovpn_syntax_invalid'),
  ]) {
    test('негодный профиль $file — отказ с причиной, узла нет', () async {
      await c.addFromInput(_profile(file));
      expect(c.entries, isEmpty);
      final err = c.lastError! as ParseInputRejectedMsg;
      expect(err.key, ErrKey.invalidOpenVpnProfile);
      expect((err.dropped.first as RegistryWarning).code, code);
    });
  }

  test('папка: профиль — член с именем файла, негодный — отказ', () async {
    await c.addFolder('Work');
    expect(
      await c.addMembersToFolder(
        0,
        _profile('tls_crypt'),
        nameFallback: 'berlin',
      ),
      isNull,
    );
    final member = (c.entries.single.list as FolderServers).members.single;
    expect(member.dialect, SourceDialect.ovpn);
    expect(member.node!.tag, 'berlin');
    expect(await c.addMembersToFolder(0, _profile('tap')), isNotNull);
    expect((c.entries.single.list as FolderServers).members, hasLength(1));
  });

  test('папка, поиск и замена: имя меняется без правки текста профиля, '
      'адрес — заменой профиля телом узла', () async {
    await c.addFolder('Work');
    final text = _profile('tls_crypt');
    await c.addMembersToFolder(0, text, nameFallback: 'berlin');
    FolderMember member() =>
        (c.entries.single.list as FolderServers).members.single;

    await c.applyFolderEdit(
      0,
      oneRule(
        field: 'tag',
        value: 'berlin',
        action: ImportRuleAction.replace,
        find: 'berlin',
        replaceWith: 'paris',
      ),
    );
    expect(member().node!.tag, 'paris');
    expect(member().dialect, SourceDialect.ovpn);
    expect(member().raw.trim(), text.trim());

    final ca = (member().node!.emit(TemplateVars.empty).map['tls']
        as Map)['certificate'];
    await c.applyFolderEdit(
      0,
      oneRule(
        value: 'vpn.example.com',
        action: ImportRuleAction.replace,
        find: 'vpn.example.com',
        replaceWith: 'vpn.example.net',
      ),
    );
    final body = member().node!.emit(TemplateVars.empty).map;
    expect(member().node!.tag, 'paris');
    expect(member().dialect, SourceDialect.singbox);
    expect(body['server'], 'vpn.example.net');
    expect((body['tls'] as Map)['certificate'], ca);
  });

  test('несколько серверов: адрес узла — первый с портом, тело без server',
      () async {
    final nodes =
        (await parseFromSource(InlineSource(_profile('multi_remote')))).nodes;
    final node = nodes.single;
    expect((node.server, node.port), ('de.example.com', 1194));
    expect(node.isAddressless, isFalse);
    expect(detourNodeSubline(node), 'OPENVPN · de.example.com:1194');
    expect(nodeIdentityKey(node), nodeIdentityKeyRaw(node));
    expect(nodeIdentityKey(node), contains('de.example.com|1194'));

    final body = node.emit(TemplateVars.empty).map;
    expect(body, isNot(contains('server')));
    expect(body, isNot(contains('server_port')));
    expect(body['servers'], hasLength(3));

    // Окно выбора позиции цепочки берёт адрес из собранного конфига.
    final hops = collectChainHopTargets(
      config: ParsedConfig.parse(jsonEncode({
        'endpoints': [
          {...body, 'tag': 'de'},
        ],
      })),
      directions: const [],
      chains: const [],
      selfTag: '',
    );
    expect(hops.singleWhere((h) => h.tag == 'de').subline,
        'OPENVPN · de.example.com:1194');

    // Тот же узел, пришедший JSON-телом (так он хранится после правки формой).
    final json =
        (await parseFromSource(InlineSource(jsonEncode(body)))).nodes.single;
    expect((json.server, json.port), ('de.example.com', 1194));
    expect(json.emit(TemplateVars.empty).map, body);
  });

  test('один сервер — его адрес; Tailscale — без адреса', () async {
    final one = (await parseFromSource(InlineSource(_profile('tls_crypt'))))
        .nodes
        .single;
    expect((one.server, one.port), ('vpn.example.com', 1194));
    expect(one.isAddressless, isFalse);
    final ts = (await parseFromSource(
      InlineSource('{"type": "tailscale", "tag": "ts"}'),
    )).nodes.single;
    expect((ts.server, ts.port, ts.isAddressless), ('', 0, true));
    expect(nodeIdentityKey(ts), isNull);
  });

  test('несколько серверов: замена на негодный адрес отклонена', () async {
    await c.addFolder('Work');
    await c.addMembersToFolder(0, _profile('multi_remote'), nameFallback: 'de');
    final folder = c.entries.single.list as FolderServers;
    final plan = planFolderEdit(
      folder,
      oneRule(
        value: 'nl.example.com',
        action: ImportRuleAction.replace,
        find: 'nl.example.com',
        replaceWith: 'bad host!',
      ),
    );
    expect(
      plan.items.single.reason,
      'The server address is not valid after the change',
    );
  });

  test('тело подписки: узел OpenVPN; негодный профиль — причина', () async {
    final ok = await parseFromSource(InlineSource(_profile('multi_remote')));
    expect(ok.nodes.single.protocol, 'openvpn-client');
    final bad = await parseFromSource(InlineSource(_profile('tap')));
    expect(bad.nodes, isEmpty);
    expect((bad.dropped.first as RegistryWarning).code, 'ovpn_tap_unsupported');
  });

  // Короткий профиль без `:`, `=`, `<` в начале похож на фразу сервера.
  for (final (name, body, code) in [
    (
      'dev tap',
      'client\ndev tap\nproto udp\nremote vpn.example.com 1194\n',
      'ovpn_tap_unsupported',
    ),
    (
      'ca отдельным файлом',
      'client\ndev tun\nproto udp\nremote vpn.example.com 1194\nca ca.crt\n',
      'ovpn_external_file',
    ),
  ]) {
    test('подписка, короткий негодный профиль ($name): статус без текста '
        'профиля, причина в сводке', () async {
      await SettingsStorage.saveServerLists([
        SubscriptionServers(
          id: 's1',
          name: 's1',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          url: 'http://x/a',
        ),
      ]);
      final sub = SubscriptionController();
      await sub.init();
      await sub.rehydrationDone;
      sub.httpClientForTesting = MockClient(
        (req) async => http.Response(body, 200),
      );
      final entry = sub.entries.single;
      await sub.refreshEntry(entry);
      final list = entry.list as SubscriptionServers;
      expect(list.lastUpdateStatus, UpdateStatus.failed);
      expect(list.consecutiveFails, 1);
      expect([
        for (final w in list.dropped) (w as RegistryWarning).code,
      ], contains(code));
      expect(entry.status?.renderEn(), '0 nodes');
    });
  }

  test('бэкап: профиль возвращается тем же узлом и не двоится', () async {
    await c.addFromInput(_profile('tls_crypt'), nameHint: 'office');
    final export = await buildLxBackup(
      lists: [only()],
      rules: const [],
      vars: const {},
    );
    final file = parseLxBackup(export.json);
    final fresh = mergeBackupServers(const [], file.servers).lists;
    final us = fresh.single as UserServer;
    expect(us.dialect, SourceDialect.ovpn);
    expect(us.nodes.single.tag, 'office');
    expect(us.nodes.single.protocol, 'openvpn-client');
    expect(us.rawBody.trim(), _profile('tls_crypt').trim());
    expect(mergeBackupServers([only()], file.servers).lists, hasLength(1));
  });

  Future<Map<String, dynamic>> endpointOf(List<ServerList> lists) async {
    final res = await buildConfig(
      lists: lists,
      template: WizardTemplate(
        groupTemplates: GroupTemplates(),
        vars: const [],
        varSections: const [],
        config: {
          'outbounds': [
            {'tag': 'direct-out', 'type': 'direct'},
          ],
          'route': {'rules': []},
        },
        selectableRules: const [],
        dnsOptions: const {},
        pingOptions: const {},
        speedTestOptions: const {},
      ),
    );
    return ((res.config['endpoints'] as List).single as Map)
        .cast<String, dynamic>();
  }

  test('сборка: endpoint openvpn-client с телом из профиля', () async {
    await c.addFromInput(_profile('tls_crypt'), nameHint: 'office');
    final ep = await endpointOf([only()]);
    expect(ep['type'], 'openvpn-client');
    expect(ep['tag'], 'office');
    expect(
      (ep['tls'] as Map)['control_wrap'],
      containsPair('type', 'tls_crypt'),
    );
  });

  // Форма поле, спрятанное другим выбором, из тела не снимает: лишнее
  // убирает реестр на сборке.
  test('сборка: ключ без вида защиты и чужое направление не уходят', () async {
    await c.addFromInput(_profile('tls_crypt'), nameHint: 'office');
    final ep = await endpointOf([only()]);
    Future<Object?> wrapAfter(void Function(Map<String, dynamic>) edit) async {
      final body = jsonDecode(jsonEncode(ep)) as Map<String, dynamic>;
      edit((body['tls'] as Map)['control_wrap'] as Map<String, dynamic>);
      await c.updateConnectionAt(0, [jsonEncode(body)]);
      expect(only().dialect, SourceDialect.singbox);
      return ((await endpointOf([only()]))['tls'] as Map)['control_wrap'];
    }

    expect(await wrapAfter((w) => w.remove('type')), isNull);
    expect(
      await wrapAfter((w) => w['direction'] = 'client'),
      isNot(contains('direction')),
    );
  });
}
