import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/fast_fail.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../parser/engine_test_setup.dart';

/// 814 — пара ключей `lx.fast_fail` + `tcp_lookahead`: кому пишется, на какую
/// строку, и что ядро без этих ключей их не получает.
void main() {
  setUpAll(loadEngineSections);

  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_fast_fail_');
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

  // Порог в тестах вымышленный: настоящий появится с выпуском ядра.
  const minCore = '1.15.0-lx.900';

  Map<String, dynamic> sniff({List<String> inbound = const ['tun-in']}) =>
      {'action': 'sniff', 'inbound': inbound, 'timeout': '300ms'};

  Map<String, dynamic> config(List<Map<String, dynamic>> rules,
          {Map<String, dynamic>? lx}) =>
      {
        'lx': ?lx,
        'route': {'rules': rules, 'final': 'vpn-1'},
      };

  void apply(Map<String, dynamic> c, String core, {String? min = minCore}) =>
      applyFastFail(c, coreVersion: core, minCore: min);

  String shape(Object? v) => jsonEncode(v);

  test('ядро с ключами: пара ключей, прочее в lx и правилах не меняется', () {
    final head = sniff(inbound: ['tun-in', 'mixed-in']);
    final reject = {'ip_cidr': ['192.0.2.0/24'], 'action': 'reject'};
    final c = config([head, reject], lx: {
      'wg': {
        'buffers': {'read_datagram_count': 8},
      },
    });
    apply(c, minCore);
    expect(c['lx'], {
      'wg': {
        'buffers': {'read_datagram_count': 8},
      },
      'fast_fail': true,
    });
    expect((c['route'] as Map)['rules'], [
      {
        'action': 'sniff',
        'inbound': ['tun-in', 'mixed-in'],
        'timeout': '300ms',
        'tcp_lookahead': {
          'ip_version': [6],
        },
      },
      {'ip_cidr': ['192.0.2.0/24'], 'action': 'reject'},
    ]);
    expect(identical(((c['route'] as Map)['rules'] as List).first, head), isTrue,
        reason: 'метка владельца правила висит на объекте записи');
  });

  test('блока lx нет — заводится с одним ключом', () {
    final c = config([sniff()]);
    apply(c, '1.15.0-lx.901');
    expect(c['lx'], {'fast_fail': true});
  });

  for (final (name, core, min) in [
    ('ядро ниже порога', '1.15.0-lx.899', minCore),
    ('пререлиз порога', '1.15.0-lx.900-rc.1', minCore),
    ('линия 1.14 при пороге 1.15', '1.14.9-lx.999', minCore),
    ('версия ядра неизвестна', '', minCore),
    ('порог не задан', '9.9.9-lx.999', null),
  ]) {
    test('$name — конфиг не меняется', () {
      final c = config([sniff()], lx: {
        'detour': {'mtu_align': 'off'},
      });
      final before = shape(c);
      apply(c, core, min: min);
      expect(shape(c), before);
    });
  }

  test('сниффинг выключен: только lx.fast_fail, чужая строка sniff цела', () {
    final own = {'domain_suffix': ['example.com'], 'outbound': 'direct-out'};
    final userSniff = sniff();
    final c = config([own, userSniff]);
    apply(c, minCore);
    expect(c['lx'], {'fast_fail': true});
    expect(userSniff.containsKey('tcp_lookahead'), isFalse);
  });

  test('режим прокси без tun: на строке sniff ключа нет', () {
    final c = config([
      sniff(inbound: ['mixed-in']),
    ]);
    apply(c, minCore);
    expect(shape(c['route']).contains('tcp_lookahead'), isFalse);
  });

  Future<Map<String, dynamic>> build(String core) async {
    final template = WizardTemplate.fromJson(
        jsonDecode(File('assets/wizard_template.json').readAsStringSync())
            as Map<String, dynamic>);
    final r = await buildConfig(
      lists: [
        UserServer(
          id: 'a',
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          origin: UserSource.paste,
          nodes: [
            parseUri('vless://u-a@h-a.example:443?type=ws&security=tls#A')!,
          ],
        ),
      ],
      template: template,
      settings: BuildSettings(
        directions: const [Direction(tag: 'vpn-1', label: 'VPN ①')],
        coreVersion: core,
      ),
    );
    return r.config;
  }

  // Красный при бампе ядра без заполненного порога не будет — и не должен:
  // тест держит обратное, выдачу ключей ядру, которое их не знает.
  test('закреплённое ядро: сборка даёт ключи, только если порог их разрешает',
      () async {
    final pin =
        File('android/libbox.version').readAsStringSync().trim().substring(1);
    final c = await build(pin);
    final text = shape(c);
    if (kFastFailMinCore == null) {
      expect(text.contains('fast_fail'), isFalse);
      expect(text.contains('tcp_lookahead'), isFalse);
    } else {
      expect((c['lx'] as Map)['fast_fail'], isTrue);
      expect(text.contains('tcp_lookahead'), isTrue);
    }
  });

  test('боевой шаблон: первая строка правил — sniff с tun-in, ключ ложится',
      () async {
    final c = await build('');
    final rules = (c['route'] as Map)['rules'] as List;
    expect((rules.first as Map)['action'], 'sniff');
    apply(c, minCore);
    expect((rules.first as Map)['tcp_lookahead'], {
      'ip_version': [6],
    });
    expect('tcp_lookahead'.allMatches(shape(c)).length, 1);
    expect((c['lx'] as Map)['fast_fail'], isTrue);
  });
}
