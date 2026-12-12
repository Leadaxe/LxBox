import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../parser/engine_test_setup.dart';

/// Пресет «Tg => ipv6» (`tg-ipv6`) в сборке на боевом шаблоне: 12 подмен
/// IPv4 → IPv6 (`route-options` + `override_address`) подряд и в заданном
/// порядке, последним — `route` IPv6-сетей Telegram в выбранное направление.
void main() {
  setUpAll(loadEngineSections);

  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_tg_ipv6_');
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
  final presetJson = (shipped['selectable_rules'] as List)
      .cast<Map<String, dynamic>>()
      .singleWhere((r) => r['preset_id'] == 'tg-ipv6');
  final preset = SelectableRule.fromJson(presetJson);

  // Текст владельца от 12.12.2026, буква в букву.
  const overrides = [
    (['149.154.175.100/32'], '2001:b28:f23d:f003::a'),
    (['149.154.175.55/32', '149.154.175.50/32', '149.154.175.54/32'],
        '2001:b28:f23d:f001::a'),
    (['149.154.167.151/32', '149.154.167.222/32'], '2001:67c:4e8:f002::b'),
    (['149.154.167.91/32', '149.154.167.92/32'], '2001:67c:4e8:f004::a'),
    (['149.154.166.120/32'], '2001:67c:4e8:f004::b'),
    (['149.154.167.41/32', '149.154.167.51/32', '95.161.76.100/32'],
        '2001:67c:4e8:f002::a'),
    (['91.108.56.185/32', '149.154.171.5/32'], '2001:b28:f23f:f005::a'),
    // Сайты Telegram (web.telegram.org, telegram.org, t.me) — на свой
    // IPv6, выше широких диапазонов (решение владельца 12.12.2026).
    (['149.154.167.99/32'], '2001:67c:4e8:f004::9'),
    (['149.154.172.0/22', '91.108.12.0/22'], '2001:b28:f23d:f001::a'),
    (['149.154.164.0/23', '149.154.166.0/24'], '2001:67c:4e8:f004::a'),
    (
      [
        '149.154.160.0/22',
        '149.154.167.0/24',
        '91.108.4.0/22',
        '91.108.8.0/22',
        '95.161.64.0/20',
      ],
      '2001:67c:4e8:f002::a'
    ),
    (['149.154.168.0/22', '91.108.16.0/22', '91.108.56.0/22'],
        '2001:b28:f23f:f005::a'),
  ];
  const v6Nets = [
    '2001:b28:f23d::/48',
    '2001:67c:4e8::/48',
    '2001:b28:f23f::/48',
    '2001:b28:f23c::/48',
    '2a0a:f280::/32',
  ];

  WizardTemplate template() => WizardTemplate(
        groupTemplates: GroupTemplates(),
        vars: const [],
        varSections: const [],
        config: {
          'outbounds': [
            {'tag': 'direct-out', 'type': 'direct'},
          ],
          'route': {'rules': []},
        },
        selectableRules: [preset],
        dnsOptions: const {},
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

  Future<List<Map<String, dynamic>>> build(
      {Map<String, String> vars = const {}}) async {
    final r = await buildConfig(
      lists: [server()],
      template: template(),
      settings: BuildSettings(
        directions: const [Direction(tag: 'vpn-1', label: 'Main')],
        customRules: [
          CustomRulePreset(
            name: 'Tg => ipv6',
            presetId: 'tg-ipv6',
            enabled: true,
            varsValues: vars,
            orderNum: 965,
          ),
        ],
      ),
    );
    expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
    return ((r.config['route'] as Map)['rules'] as List)
        .cast<Map<String, dynamic>>();
  }

  List<Map<String, dynamic>> presetRules(List<Map<String, dynamic>> all) {
    final start = all.indexWhere((r) => r.containsKey('override_address'));
    expect(start, isNonNegative);
    expect(all.length, greaterThanOrEqualTo(start + 13));
    return all.sublist(start, start + 13);
  }

  void expectShape(List<Map<String, dynamic>> rules, String out) {
    for (var i = 0; i < overrides.length; i++) {
      final (cidr, addr) = overrides[i];
      expect(rules[i], {
        'ip_cidr': cidr,
        'action': 'route-options',
        'override_address': addr,
      }, reason: 'подмена №${i + 1}');
    }
    expect(rules[12]['ip_cidr'], v6Nets);
    expect(rules[12]['outbound'], out);
    expect(rules[12].containsKey('override_address'), isFalse);
  }

  test('шаблон: пресет выключен по умолчанию, место 965 на оси', () {
    final ui = presetJson['ui'] as Map<String, dynamic>;
    expect(ui['label'], 'Tg => ipv6');
    expect(ui['default'], isFalse);
    expect(preset.num, 965);
    expect(preset.isSortable, isTrue);
  });

  test('без выбора: 13 правил подряд, последнее — в направление по умолчанию',
      () async {
    expectShape(presetRules(await build()), 'vpn-1');
  });

  test('выбранное направление встаёт на место переменной последнего правила',
      () async {
    expectShape(
        presetRules(await build(vars: {'outbound': 'direct-out'})),
        'direct-out');
  });

  test('каждый адрес подмены лежит в одной из IPv6-сетей последнего правила',
      () {
    bool inNet(String addr, String net) {
      final [base, bits] = net.split('/');
      final a = InternetAddress(addr).rawAddress;
      final b = InternetAddress(base).rawAddress;
      var n = int.parse(bits);
      for (var i = 0; n > 0; i++, n -= 8) {
        final mask = n >= 8 ? 0xff : (0xff << (8 - n)) & 0xff;
        if ((a[i] & mask) != (b[i] & mask)) return false;
      }
      return true;
    }

    for (final (_, addr) in overrides) {
      expect(v6Nets.any((n) => inNet(addr, n)), isTrue, reason: addr);
    }
  });
}
