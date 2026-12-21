// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Значок по умолчанию — только имени, которое придумывает приложение.
/// Имя, заданное явно (тег JSON, `#имя` ссылки, имя профиля `vpn://`, имя
/// файла, комментарий-имя под `[Peer]`), сохраняется буква в букву: на него
/// ссылаются правила и detour (решение владельца 12.12.2026).
void main() {
  setUpAll(loadEngineSections);

  late Directory tempDir;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('explicit_name_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  const uuid = '11111111-1111-1111-1111-111111111111';
  const link = 'vless://$uuid@h.example:443?security=tls';
  const vless = '"type":"vless","server":"h.example","server_port":443,'
      '"uuid":"$uuid"';

  final key = base64.encode(List<int>.filled(32, 7));
  String ini({String? peerName}) => '[Interface]\nPrivateKey = $key\n'
      'Address = 10.8.1.4/32\n\n[Peer]\n'
      '${peerName == null ? '' : '# $peerName\n'}PublicKey = $key\n'
      'AllowedIPs = 0.0.0.0/0\nEndpoint = a.example.com:666\n';
  String b64(String t) => base64Url.encode(utf8.encode(t)).replaceAll('=', '');
  String profile(Map<String, dynamic> head) => 'vpn://${b64(jsonEncode({
        ...head,
        'containers': [
          {
            'container': 'amnezia-awg',
            'awg': {
              'last_config': jsonEncode({'config': ini(peerName: 'FromPeer')}),
            },
          },
        ],
      }))}';

  Future<List<String>> tagsAfterAdd(String input, {String? nameHint}) async {
    final c = SubscriptionController();
    await c.addFromInput(input, nameHint: nameHint);
    expect(c.lastError, isNull, reason: input);
    return [
      for (final e in c.entries)
        for (final n in e.list.nodes) n.tag,
    ];
  }

  group('явное имя — буква в букву', () {
    test('ссылка #warp-v6', () async {
      expect(await tagsAfterAdd('$link#warp-v6'), ['warp-v6']);
    });

    test('JSON с tag warp-v6', () async {
      expect(await tagsAfterAdd('{"tag":"warp-v6",$vless}'), ['warp-v6']);
    });

    test('документ с outbounds[] и тегом', () async {
      expect(await tagsAfterAdd('{"outbounds":[{"tag":"doc-x",$vless}]}'),
          ['doc-x']);
    });

    test('имя файла WireGuard', () async {
      expect(await tagsAfterAdd(ini(), nameHint: 'proton-nl'), ['proton-nl']);
    });

    test('комментарий-имя под [Peer]', () async {
      expect(await tagsAfterAdd(ini(peerName: 'CH-FREE#11')), ['CH-FREE#11']);
    });

    test('vpn:// с #имя и с именем профиля', () async {
      expect((await tagsAfterAdd('${profile({})}#Mine')).first, 'Mine');
      expect((await tagsAfterAdd(profile({'description': 'Profile'}))).first,
          'Profile');
    });

    test('vpn:// без имени профиля: имя из конфига ключа', () async {
      expect((await tagsAfterAdd(profile({}))).first, 'FromPeer');
    });

    test('Tailscale из смешанной вставки с тегом', () async {
      expect(
          await tagsAfterAdd('[{"type":"tailscale","tag":"my-ts",'
              '"auth_key":"tskey-x"},{"tag":"v",$vless}]'),
          ['my-ts', 'v']);
    });
  });

  group('имя придумывает приложение — со значком', () {
    test('ссылка без имени и с пустым #', () async {
      expect(await tagsAfterAdd(link), ['⚡']);
      expect(await tagsAfterAdd('$link#'), ['⚡']);
    });

    test('JSON без tag', () async {
      expect(await tagsAfterAdd('{$vless}'), ['⚡']);
    });

    test('документ без тега: имя разбора получает значок', () async {
      expect(await tagsAfterAdd('{"outbounds":[{$vless}]}'),
          ['⚡ vless-h.example-443']);
    });

    test('список ссылок: значок только строке без имени', () async {
      expect(
          await tagsAfterAdd('trojan://pw@a.example:443#A\n'
              'trojan://pw@b.example:443'),
          ['A', '⚡']);
    });

    test('WireGuard-конфиг без имени', () async {
      expect(await tagsAfterAdd(ini()), ['🏠 WireGuard']);
    });

    test('vpn:// с одним адресом сервера в ключе', () async {
      expect(
          (await tagsAfterAdd(profile({'hostName': '203.0.113.30'}))).first,
          '🏠 203.0.113.30');
    });

    test('Tailscale из смешанной вставки без тега', () async {
      expect(
          (await tagsAfterAdd(
                  '[{"type":"tailscale","auth_key":"tskey-x"},{"tag":"v",$vless}]'))
              .first,
          '🕸️ tailscale');
    });
  });
}
