import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/mixin.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/validation.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/post_steps.dart';
import 'package:lxbox/services/builder/validator.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../parser/engine_test_setup.dart';

// §784 — правило с целью, которой нет в конфиге, не роняет сборку: оно
// снимается из конфига (хранилище не трогается), сборка отдаёт его имя и
// пропавшую цель; `route_final` на несуществующее → vpn-1; DNS-сервер с
// висячим detour выпадает (вторая линия §441, в том числе поверх финального
// графа). Валидатор после сборки `DanglingOutboundRef` не находит.

void main() {
  setUpAll(loadEngineSections);

  // DNS-шаг сборки пишет в хранение: временный каталог вместо документов.
  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_784_');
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

  final shipped = jsonDecode(
          File('assets/wizard_template.json').readAsStringSync())
      as Map<String, dynamic>;
  final bittorrent = SelectableRule.fromJson((shipped['selectable_rules']
          as List)
      .cast<Map<String, dynamic>>()
      .singleWhere((r) => r['preset_id'] == 'bittorrent'));

  WizardTemplate template({Map<String, dynamic> dnsOptions = const {}}) =>
      WizardTemplate(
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
        selectableRules: [bittorrent],
        dnsOptions: dnsOptions,
        pingOptions: const {},
        speedTestOptions: const {},
      );

  UserServer server() => UserServer(
        id: 'u',
        name: 'u',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        origin: UserSource.paste,
        nodes: [parseUri('vless://u@h.com:443?type=ws&security=tls#A')!],
      );

  Future<BuildResult> build(
      {List<CustomRule> rules = const [],
      String routeFinal = '',
      List<Mixin> mixins = const [],
      Map<String, dynamic> dnsOptions = const {}}) async {
    final r = await buildConfig(
      lists: [server()],
      template: template(dnsOptions: dnsOptions),
      settings: BuildSettings(
        directions: const [Direction(tag: 'vpn-1', label: 'Main')],
        customRules: rules,
        routeFinal: routeFinal,
        mixins: mixins,
      ),
    );
    expect(r.validation.isOk, true, reason: r.validation.issues.join('\n'));
    expect(
        validateConfig(r.config).issues.whereType<DanglingOutboundRef>(),
        isEmpty);
    return r;
  }

  List<Map<String, dynamic>> routeRules(BuildResult r) =>
      ((r.config['route'] as Map)['rules'] as List? ?? const [])
          .cast<Map<String, dynamic>>();

  test('правило из сырого JSON на несуществующее Направление снято, '
      'соседи на месте', () async {
    final r = await build(rules: [
      CustomRuleJson(
          name: 'To All',
          json: '{"domain_suffix": ["gone.example"], "outbound": "All"}'),
      CustomRuleJson(
          name: 'To Main',
          json: '{"domain_suffix": ["kept.example"], "outbound": "vpn-1"}'),
    ]);
    expect(r.droppedRuleTargets,
        [const DroppedRuleTarget(rule: 'To All', target: 'All')]);
    // Контракт 1.1.194 — код реестра на снятое правило.
    final code = r.buildCodes.singleWhere((w) => w.code == kRuleTargetMissingCode);
    expect(code.params, {'rule': 'To All', 'target': 'All'});
    expect(code.renderEn(), isNot(contains('{')));
    final rules = routeRules(r);
    expect(rules.where((x) => x['outbound'] == 'All'), isEmpty);
    expect(
        rules.where((x) =>
            x['outbound'] == 'vpn-1' &&
            (x['domain_suffix'] as List).contains('kept.example')),
        hasLength(1));
    expect(r.routeFinalMissing, isNull);
  });

  test('пресет с переменной outbound на несуществующее Направление снят',
      () async {
    final r = await build(rules: [
      CustomRulePreset(
          name: 'Torrents',
          presetId: 'bittorrent',
          varsValues: const {'outbound': 'vpn-9'}),
    ]);
    expect(r.droppedRuleTargets,
        [const DroppedRuleTarget(rule: 'Torrents', target: 'vpn-9')]);
    expect(routeRules(r).where((x) => x['outbound'] == 'vpn-9'), isEmpty);
  });

  test('route_final на несуществующее → vpn-1, отдано в результат', () async {
    final r = await build(routeFinal: 'Gone');
    expect((r.config['route'] as Map)['final'], 'vpn-1');
    expect(r.routeFinalMissing, 'Gone');
    expect(r.droppedRuleTargets, isEmpty);
  });

  test('цель, которую допишет миксин, — живая: правило не снято', () async {
    final r = await build(rules: [
      CustomRuleJson(
          name: 'To Mixin',
          json: '{"domain_suffix": ["m.example"], "outbound": "mixed-out"}'),
    ], mixins: [
      Mixin(
          name: 'Extra outbound',
          target: 'outbounds',
          op: 'append',
          value: {'type': 'direct', 'tag': 'mixed-out'}),
    ]);
    expect(r.droppedRuleTargets, isEmpty);
    expect(routeRules(r).where((x) => x['outbound'] == 'mixed-out'),
        hasLength(1));
  });

  test('последовательность сборок: вторая отдаёт только свой итог', () async {
    final first = await build(rules: [
      CustomRuleJson(
          name: 'To All',
          json: '{"domain_suffix": ["gone.example"], "outbound": "All"}'),
    ], routeFinal: 'Nope4');
    expect(first.droppedRuleTargets, hasLength(1));
    expect(first.routeFinalMissing, 'Nope4');

    final second = await build(routeFinal: 'Nope5');
    expect(second.droppedRuleTargets, isEmpty);
    expect(second.routeFinalMissing, 'Nope5');
    expect(second.buildCodes.where((w) => w.code == kRuleTargetMissingCode),
        isEmpty);
  });

  test('всё на месте — ничего не снято', () async {
    final r = await build(rules: [
      CustomRuleJson(
          name: 'To Main',
          json: '{"domain_suffix": ["kept.example"], "outbound": "vpn-1"}'),
    ]);
    expect(r.droppedRuleTargets, isEmpty);
    expect(r.routeFinalMissing, isNull);
  });

  test('DNS-сервер шаблона с висячим detour выпал и отдан в результат',
      () async {
    final r = await build(dnsOptions: {
      'servers': [
        {
          'enabled': true,
          'server': {'tag': 'local', 'type': 'udp', 'server': '1.1.1.1'},
        },
        {
          'enabled': true,
          'server': {
            'tag': 'via_ghost',
            'type': 'tls',
            'server': '8.8.8.8',
            'detour': 'vpn-ghost',
          },
        },
      ],
    });
    expect(r.droppedDnsDetours,
        [const DroppedDnsDetour(server: 'via_ghost', detour: 'vpn-ghost')]);
    final servers = ((r.config['dns'] as Map)['servers'] as List)
        .map((s) => (s as Map)['tag']);
    expect(servers, isNot(contains('via_ghost')));
  });

  test('resolveDnsServersBodies: выпавший по detour сервер — в droppedDetoursOut',
      () {
    final out = <DroppedDnsDetour>[];
    final bodies = resolveDnsServersBodies(
      resolved: [
        DnsServerInline(
            enabled: true,
            tag: 'ghost',
            body: {'type': 'udp', 'server': '8.8.8.8', 'detour': 'vpn-9'}),
        DnsServerInline(
            enabled: true,
            tag: 'alive',
            body: {'type': 'udp', 'server': '9.9.9.9', 'detour': 'vpn-1'}),
      ],
      templateByTag: const {},
      presetServersByTag: const {},
      knownOutboundTags: const {'vpn-1'},
      droppedDetoursOut: out,
    );
    expect(bodies.map((b) => b['tag']), ['alive']);
    expect(out, [const DroppedDnsDetour(server: 'ghost', detour: 'vpn-9')]);
  });

  group('dropDanglingRuleTargets', () {
    test('запись без владельца — по позиции; живые цели и правила без '
        'outbound не тронуты', () {
      final config = <String, dynamic>{
        'outbounds': [
          {'tag': 'a', 'type': 'direct'},
        ],
        'endpoints': [
          {'tag': 'wg', 'type': 'wireguard'},
        ],
        'route': <String, dynamic>{
          'rules': <dynamic>[
            {'action': 'sniff'},
            {'domain': ['x'], 'outbound': 'missing'},
            {'domain': ['y'], 'outbound': 'a'},
            {'domain': ['z'], 'outbound': 'wg'},
          ],
        },
      };
      final dropped = dropDanglingRuleTargets(config);
      expect(dropped,
          [const DroppedRuleTarget(rule: 'Route rule #1', target: 'missing')]);
      expect((config['route'] as Map)['rules'], hasLength(3));
      expect(validateConfig(config).issues.whereType<DanglingOutboundRef>(),
          isEmpty);
    });
  });

  group('healLateDanglingDnsDetours', () {
    test('сервер с висячим detour выпал, правило → reject, final → заглушка',
        () {
      final config = <String, dynamic>{
        'outbounds': [
          {'tag': 'vpn-1', 'type': 'selector', 'outbounds': ['direct-out']},
          {'tag': 'direct-out', 'type': 'direct'},
        ],
        'dns': {
          'servers': [
            {'type': 'udp', 'tag': 'local', 'server': '1.1.1.1'},
            {
              'type': 'tls',
              'tag': 'via_gone',
              'server': '8.8.8.8',
              'detour': 'gone-group',
            },
            {
              'type': 'group',
              'tag': 'only_gone',
              'servers': ['via_gone'],
            },
          ],
          'rules': [
            {'domain': ['a.example'], 'server': 'via_gone'},
          ],
          'final': 'only_gone',
        },
      };
      final out = <DroppedDnsDetour>[];
      final warnings = healLateDanglingDnsDetours(config, droppedOut: out);
      expect(warnings, isNotEmpty);
      expect(out,
          [const DroppedDnsDetour(server: 'via_gone', detour: 'gone-group')]);
      final dns = config['dns'] as Map<String, dynamic>;
      expect([for (final s in dns['servers'] as List) s['tag']], ['local']);
      final rules = (dns['rules'] as List).cast<Map<String, dynamic>>();
      expect(rules.first['action'], 'reject');
      expect(rules.first.containsKey('server'), isFalse);
      expect(rules.last, {'action': 'reject'});
      expect(dns.containsKey('final'), isFalse);
    });

    test('ничего не висит — конфиг не меняется', () {
      final config = <String, dynamic>{
        'outbounds': [
          {'tag': 'vpn-1', 'type': 'direct'},
        ],
        'dns': {
          'servers': [
            {'type': 'tls', 'tag': 's', 'server': '8.8.8.8', 'detour': 'vpn-1'},
          ],
          'final': 's',
        },
      };
      final before = jsonEncode(config);
      expect(healLateDanglingDnsDetours(config), isEmpty);
      expect(jsonEncode(config), before);
    });
  });
}
