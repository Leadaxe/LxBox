import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_dialect.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/background_update/background_pass.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/check_payload.dart';
import 'package:lxbox/services/builder/core_chain_capability.dart';
import 'package:lxbox/services/builder/direction_pool_preview.dart';
import 'package:lxbox/services/core_reject/core_reject_state.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/box_vpn_client.dart' show CoreCheck;

import '../parser/engine_test_setup.dart';

// Узел WARP MASQUE на ядре 1.15, когда версию ядра спросить не у кого: движок
// без окна (обновление по будильнику, починка старта с плитки) на канал VPN
// окна не отвечает. Конфиг и там обязан нести `masque-client`: старый тип ядро
// отвергает, и страховка выключала каждый такой сервер. Вызовы канала в этих
// тестах остаются без ответа — как в том движке.
//
// `LX_MASQUE_OUT=<папка>` — записать конфиги для `sing-box check`.

/// Узел, вставленный как sing-box JSON (ключи выдуманы).
Map<String, dynamic> _json(String tag, [String vhttp = 'auto']) => {
      'type': 'masque',
      'tag': tag,
      'server': '162.159.198.2',
      'server_port': 443,
      'profile': 'cloudflare',
      'vhttp': vhttp,
      'private_key': 'cHJpdmF0ZS1rZXk=',
      'public_key': 'cHVibGljLWtleQ==',
      'ip': '172.16.0.2/32',
      'ipv6': '2606:4700:110:8::2/128',
      'mtu': 1280,
    };

String _uri(String tag) => 'masque://${Uri.encodeComponent('cHJpdmF0ZS1rZXk=')}'
    '@162.159.198.2:443?publickey=${Uri.encodeComponent('cHVibGljLWtleQ==')}'
    '&address=172.16.0.2%2F32&profile=cloudflare&vhttp=h2#$tag';

UserServer _own(String raw) => UserServer(
      id: 'own',
      name: '',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      origin: UserSource.paste,
      rawBody: raw,
      nodes: parseAll(decode(raw), own: true),
    );

FolderServers _folder(List<String> raws) => FolderServers(
      id: 'folder',
      name: 'WARP',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      members: [for (final r in raws) FolderMember(raw: r)],
    );

SubscriptionServers _subscription(String body) => SubscriptionServers(
      id: 'sub',
      name: 'sub',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      url: 'https://sub.example/x',
      nodes: parseAll(decode(body)),
    );

WizardTemplate _template() => WizardTemplate(
      groupTemplates: GroupTemplates(),
      vars: const [],
      varSections: const [],
      config: {
        'outbounds': [
          {'tag': kDirectOutboundTag, 'type': 'direct'},
          {'tag': kBlockOutboundTag, 'type': 'block'},
        ],
        'route': {'rules': <dynamic>[]},
      },
      selectableRules: const [],
      dnsOptions: const {},
      pingOptions: const {},
      speedTestOptions: const {},
    );

List<Map<String, dynamic>> _list(Map<String, dynamic> c, String key) =>
    (c[key] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();

void _dump(String name, String config) {
  final out = Platform.environment['LX_MASQUE_OUT'];
  if (out != null) File('$out/$name.json').writeAsStringSync(config);
}

/// Ядро с rc.9: типа `masque` нет, `masque-client` живёт только в `endpoints`.
Future<CoreCheck?> _core(String config) async {
  final outs = _list(jsonDecode(config) as Map<String, dynamic>, 'outbounds');
  for (final (i, o) in outs.indexed) {
    final type = o['type'];
    if (type == 'masque' || type == 'masque-client') {
      return CoreCheck(
          ok: false,
          error: 'decode config: outbounds[$i]: unknown outbound type: $type');
    }
  }
  return const CoreCheck(ok: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadEngineSections);

  late Directory tmp;
  const paths = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('lxbox_masque_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => tmp.path);
    SettingsStorage.resetCacheForTesting();
    CoreVersionCache.resetForTest();
    CoreRejectState.I.resetForTest();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, null);
    SettingsStorage.resetCacheForTesting();
    CoreVersionCache.resetForTest();
    CoreRejectState.I.resetForTest();
    await tmp.delete(recursive: true);
  });

  group('движок без окна: узел уходит ядру новой формой', () {
    final sources = <String, ServerList Function()>{
      'свой сервер, ссылка (как из мастера)': () => _own(_uri('w')),
      'свой сервер, JSON': () => _own(jsonEncode(_json('w'))),
      'свой сервер, документ с outbounds': () => _own(jsonEncode({
            'outbounds': [_json('w')],
          })),
      'член папки, ссылка': () => _folder([_uri('w')]),
      'член папки, JSON': () => _folder([jsonEncode(_json('w'))]),
      'подписка, JSON': () => _subscription(jsonEncode({
            'outbounds': [_json('w')],
          })),
    };
    var n = 0;
    for (final MapEntry(key: name, value: source) in sources.entries) {
      final file = 'windowless-${n++}';
      test(name, () async {
        final stored = await readStoredBuildSettings();
        final r = await buildConfig(
          lists: [source()],
          template: _template(),
          settings: BuildSettings(
            directions: const [Direction(tag: 'vpn-1', label: 'VPN')],
            coreVersion: stored.coreVersion,
          ),
        );
        final text = jsonEncode(r.config);
        _dump(file, text);
        expect(text, isNot(contains('"type":"masque"')));
        final e = _list(r.config, 'endpoints').single;
        expect(e['type'], 'masque-client');
        expect(e['tag'], 'w');
        expect(e['address'], contains('172.16.0.2/32'));
      });
    }
  });

  group('поля ядра 1.14 на ядре 1.15 (контракт 1.1.269)', () {
    Future<BuildResult> build(ServerList source, String core) => buildConfig(
          lists: [source],
          template: _template(),
          settings: BuildSettings(
            directions: const [Direction(tag: 'vpn-1', label: 'VPN')],
            coreVersion: core,
          ),
        );
    const core = '1.15.0-lx.1-rc.11';
    final sources = <String, ServerList Function(Map<String, dynamic>)>{
      'свой сервер': (b) => _own(jsonEncode(b)),
      'член папки': (b) => _folder([jsonEncode(b)]),
      'подписка': (b) => _subscription(jsonEncode({
            'outbounds': [b],
          })),
    };
    for (final MapEntry(key: name, value: source) in sources.entries) {
      test('$name: sni и skip_cert_verify — в блок tls, без ложных кодов',
          () async {
        final body = {
          ..._json('w'),
          'sni': 'cover.example',
          'skip_cert_verify': true,
        };
        final r = await build(source(body), core);
        expect(_list(r.config, 'endpoints').single['tls'],
            {'server_name': 'cover.example', 'insecure': true});
        final codes = [
          for (final n in source(body).nodes)
            for (final w in n.warnings.whereType<RegistryWarning>()) w.code,
        ];
        expect(codes, ['tls_insecure']);
        // Ядру 1.14 — как написано.
        final old = await build(source(body), '1.14.11-lx.61');
        final o = _list(old.config, 'outbounds')
            .singleWhere((o) => o['type'] == 'masque');
        expect((o['sni'], o['skip_cert_verify']), ('cover.example', true));
      });

      test('$name: поле без замены снято с предупреждением, сервер в конфиге',
          () async {
        final r = await build(
            source({..._json('w'), 'network_list': 'tcp'}), core);
        final e = _list(r.config, 'endpoints').single;
        expect(e.containsKey('network_list'), isFalse);
        final w = r.nodeBuildWarningsByEmittedTag['w']!
            .whereType<RegistryWarning>()
            .single;
        expect((w.code, w.path), ('masque_field_not_carried', 'network_list'));
        expect(w.message(), contains('network_list'));
      });
    }
  });

  test('папка из 26 серверов JSON: проход без окна не выключает ни одного, '
      'запись на диске дословная', () async {
    final raws = [
      for (var i = 0; i < 26; i++)
        const JsonEncoder.withIndent('  ').convert(_json('w$i')),
    ];
    await File('${tmp.path}/lxbox_settings.json').writeAsString(jsonEncode({
      'storage_version': 1,
      'directions_migrated': true,
      'sources': [sourceToRecord(_folder(raws))],
    }));
    SettingsStorage.resetCacheForTesting();
    final sub = SubscriptionController();
    addTearDown(sub.dispose);
    await sub.init();
    await sub.rehydrationDone;

    final config = await sub.generateConfig();
    final r = await checkBeforeBackgroundReload(
        sub: sub, config: config!, check: _core);
    final members = (sub.entries.single.list as FolderServers).members;
    expect(members.where((m) => !m.enabled), isEmpty);
    expect(r.refusal, isNull);
    expect(r.disabled, isEmpty);
    expect([for (final m in members) m.raw], raws);
  });

  group('узел, вписанный сразу как masque-client', () {
    final raw = jsonEncode({
      'type': 'masque-client',
      'tag': 'w',
      'server': '162.159.198.2',
      'server_port': 443,
      'profile': 'cloudflare',
      'private_key': 'cHJpdmF0ZS1rZXk=',
      'public_key': 'cHVibGljLWtleQ==',
      'address': ['172.16.0.2/32'],
    });

    test('Save: ядру на проверку уходит endpoint', () {
      final p = jsonDecode(checkPayloadFor(raw, SourceDialect.singbox)!) as Map;
      expect(p.containsKey('outbounds'), isFalse);
      expect((p['endpoints'] as List).single, jsonDecode(raw));
    });

    for (final (name, source) in [
      ('свой сервер', () => _own(raw)),
      ('член папки', () => _folder([raw])),
    ]) {
      test('сборка, $name: тело дословное в endpoints', () async {
        final r = await buildConfig(
          lists: [source()],
          template: _template(),
          settings: const BuildSettings(
            directions: [Direction(tag: 'vpn-1', label: 'VPN')],
            coreVersion: '1.15.0-lx.1-rc.11',
          ),
        );
        _dump('native-$name', jsonEncode(r.config));
        expect(_list(r.config, 'endpoints').single, jsonDecode(raw));
        expect(
            _list(r.config, 'outbounds')
                .where((o) => o['type'] == 'masque-client'),
            isEmpty);
      });
    }

    test('тип знаком, модель и текст не меняются', () {
      for (final own in [true, false]) {
        final n = parseAll(decode(raw), own: own).single;
        expect(n, isA<UnknownTypeSpec>());
        expect(n.emit(TemplateVars.empty).map, jsonDecode(raw));
        expect(n.warnings, isEmpty, reason: 'own=$own');
      }
    });

    test('целый конфиг и подписка: узел из endpoints[] рядом с прочими', () {
      final config = jsonEncode({
        'outbounds': [
          {
            'type': 'trojan',
            'tag': 'de',
            'server': '192.0.2.1',
            'server_port': 443,
            'password': 'p',
          },
          {'type': 'direct', 'tag': 'direct'},
        ],
        'endpoints': [jsonDecode(raw)],
      });
      for (final own in [true, false]) {
        final nodes = parseAll(decode(config), own: own);
        expect({for (final n in nodes) n.tag}, {'de', 'w'});
        final w = nodes.firstWhere((n) => n.tag == 'w');
        expect(w.emit(TemplateVars.empty).map, jsonDecode(raw));
        expect(w.warnings, isEmpty);
      }
    });

    for (final version in ['1.14.11-lx.61', '1.15.0-lx.1-rc.5', '']) {
      test('ядро "$version": узла нет, остальное собрано, причина названа',
          () async {
        final r = await buildConfig(
          lists: [
            _folder([
              raw,
              jsonEncode({
                'type': 'trojan',
                'tag': 'de',
                'server': '192.0.2.1',
                'server_port': 443,
                'password': 'p',
              }),
            ]),
          ],
          template: _template(),
          settings: BuildSettings(
            directions: const [Direction(tag: 'vpn-1', label: 'VPN')],
            coreVersion: version,
          ),
        );
        final text = jsonEncode(r.config);
        expect(text, isNot(contains('masque')));
        expect([for (final o in _list(r.config, 'outbounds')) o['tag']],
            contains('de'));
        expect(r.emitWarnings.join('\n'),
            contains('w: MASQUE node cannot run on this core'));
      });
    }
  });
}
