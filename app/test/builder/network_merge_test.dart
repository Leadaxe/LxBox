import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/post_steps.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/services/warp/masque_account.dart';
import 'package:lxbox/services/warp/warp_account.dart';

import '../parser/engine_test_setup.dart';
import '../parser/parse_link_as.dart';

/// Wi-Fi + мобильная сеть одновременно (var `network_merge`): узел
/// раздваивается на копии `@wifi` / `@cellular` под `urltest` balancer с
/// прежним тегом.
void main() {
  Map<String, dynamic> cfg(
    List<Map<String, dynamic>> outbounds, {
    List<Map<String, dynamic>> endpoints = const [],
    bool autoDetect = true,
  }) => {
    'outbounds': outbounds,
    'endpoints': endpoints,
    'route': {'auto_detect_interface': autoDetect},
  };

  Map<String, dynamic> byTag(Map<String, dynamic> c, String tag) =>
      (c['outbounds'] as List).cast<Map<String, dynamic>>().firstWhere(
        (o) => o['tag'] == tag,
      );

  List<String> tags(Map<String, dynamic> c) => [
    for (final o in (c['outbounds'] as List).cast<Map<String, dynamic>>())
      o['tag'] as String,
  ];

  const on = {'network_merge': 'true'};

  group('applyNetworkMerge', () {
    test('выключено — конфиг не меняется', () {
      final c = cfg([
        {'type': 'vless', 'tag': 'a', 'server': 'x'},
      ]);
      expect(applyNetworkMerge(c, const {}), isEmpty);
      expect(tags(c), ['a']);
    });

    test('узел → две копии по сетям + balancer под прежним тегом', () {
      final c = cfg([
        {'type': 'vless', 'tag': 'a', 'server': 'x', 'server_port': 443},
        {
          'type': 'selector',
          'tag': 'vpn-1',
          'outbounds': ['a'],
        },
      ]);
      final w = applyNetworkMerge(c, on);
      expect(w, isEmpty);
      expect(tags(c), ['a@wifi', 'a@cellular', 'a', 'vpn-1']);

      final wifi = byTag(c, 'a@wifi');
      expect(wifi['network_type'], ['wifi']);
      expect(wifi['server'], 'x');
      expect(wifi['server_port'], 443);
      expect(byTag(c, 'a@cellular')['network_type'], ['cellular']);

      final g = byTag(c, 'a');
      expect(g['type'], 'urltest');
      expect(g['outbounds'], ['a@wifi', 'a@cellular']);
      expect(g['mode'], 'balancer');
      expect(g['balancer'], {
        'pool': 2,
        'pool_tolerance': 0,
        'sticky_hash': ['none'],
      });
      // Селектор ссылается на прежний тег — теперь это балансировщик.
      expect(byTag(c, 'vpn-1')['outbounds'], ['a']);
    });

    test('direct тоже раздваивается', () {
      final c = cfg([
        {'type': 'direct', 'tag': 'direct-out', 'connect_timeout': '15s'},
        {'type': 'block', 'tag': 'block'},
      ]);
      applyNetworkMerge(c, on);
      expect(tags(c), [
        'direct-out@wifi',
        'direct-out@cellular',
        'direct-out',
        'block',
      ]);
      expect(byTag(c, 'direct-out@wifi')['connect_timeout'], '15s');
    });

    test('не трогает: detour, свой выбор сети, группы, туннели', () {
      final c = cfg(
        [
          {'type': 'vless', 'tag': 'via', 'server': 'x', 'detour': 'b'},
          {'type': 'trojan', 'tag': 'b', 'server': 'y'},
          {
            'type': 'vless',
            'tag': 'pinned',
            'server': 'z',
            'network_type': ['wifi'],
          },
          {
            'type': 'vless',
            'tag': 'bound',
            'server': 'z',
            'bind_interface': 'wlan0',
          },
          {'type': 'masque', 'tag': 'm', 'server': 'w'},
          {
            'type': 'urltest',
            'tag': 'auto',
            'outbounds': ['b'],
          },
        ],
        endpoints: [
          {'type': 'wireguard', 'tag': 'warp'},
        ],
      );
      final w = applyNetworkMerge(c, on);
      expect(tags(c), [
        'via',
        'b@wifi',
        'b@cellular',
        'b',
        'pinned',
        'bound',
        'm',
        'auto',
      ]);
      // detour на `b` теперь ведёт в балансировщик — копии без detour.
      expect(byTag(c, 'via')['detour'], 'b');
      expect(byTag(c, 'b@wifi').containsKey('detour'), isFalse);
      expect(w.single, contains('2 tunnel node(s)'));
    });

    test('копия, чей тег занят, — узел остаётся как есть', () {
      final c = cfg([
        {'type': 'vless', 'tag': 'a', 'server': 'x'},
        {
          'type': 'vless',
          'tag': 'a@wifi',
          'server': 'y',
          'network_type': 'wifi',
        },
      ]);
      applyNetworkMerge(c, on);
      expect(tags(c), ['a', 'a@wifi']);
      expect(byTag(c, 'a')['type'], 'vless');
    });

    group('WARP со вторым аккаунтом', () {
      const cloudflarePeer = 'peer-pub-cloudflare';
      const second = WarpAccount(
        privKey: 'priv-second',
        peerPub: cloudflarePeer,
        clientV4: '172.16.0.9',
        clientV6: '2606:4700:110:aaaa::9',
        clientId: 'AAAA',
        accountId: 'acc2',
        deviceId: 'dev2',
        token: 'tok2',
        endpoint: 'engage.cloudflareclient.com:2408',
        createdAt: '2026-11-30T00:00:00Z',
      );

      Map<String, dynamic> warpEndpoint(
        String tag, {
        String peer = cloudflarePeer,
        String priv = 'priv-first',
      }) => {
        'type': 'wireguard',
        'tag': tag,
        'mtu': 1280,
        'address': ['172.16.0.2/32', '2606:4700:110:1111::2/128'],
        'private_key': priv,
        'listen_port': 51820,
        'jc': 4,
        'peers': [
          {
            'address': '162.159.192.1',
            'port': 2408,
            'public_key': peer,
            'reserved': [1, 2, 3],
            'allowed_ips': ['0.0.0.0/0', '::/0'],
          },
        ],
      };

      Map<String, dynamic> endpointByTag(Map<String, dynamic> c, String tag) =>
          (c['endpoints'] as List).cast<Map<String, dynamic>>().firstWhere(
            (e) => e['tag'] == tag,
          );

      test('узел WARP → копии по сетям, у сотовой — второй аккаунт', () {
        final c = cfg(
          [
            {
              'type': 'selector',
              'tag': 'vpn-1',
              'outbounds': ['warp'],
            },
          ],
          endpoints: [warpEndpoint('warp')],
        );
        final w = applyNetworkMerge(c, on, cellularWarp: second);
        expect(w, isEmpty);

        final eps = [for (final e in c['endpoints'] as List) e['tag']];
        expect(eps, ['warp@wifi', 'warp@cellular']);

        // Сеть — через detour на служебный direct: WireGuard без detour
        // игнорирует network_type узла (сокет без привязки к интерфейсу).
        final wifi = endpointByTag(c, 'warp@wifi');
        expect(wifi['detour'], kNetworkMergeLinkWifi);
        expect(wifi.containsKey('network_type'), isFalse);
        expect(wifi['private_key'], 'priv-first');
        expect(wifi.containsKey('listen_port'), isFalse);

        final cell = endpointByTag(c, 'warp@cellular');
        expect(cell['detour'], kNetworkMergeLinkCellular);
        expect(cell.containsKey('network_type'), isFalse);
        expect(cell['private_key'], 'priv-second');
        expect(cell['address'], ['172.16.0.9/32', '2606:4700:110:aaaa::9/128']);
        expect(cell.containsKey('listen_port'), isFalse);
        expect(cell['jc'], 4);
        final peer = (cell['peers'] as List).single as Map;
        expect(peer.containsKey('reserved'), isFalse);
        expect(peer['address'], '162.159.192.1');
        // Исходный узел не задет копированием.
        expect(((wifi['peers'] as List).single as Map)['reserved'], [1, 2, 3]);

        final g = byTag(c, 'warp');
        expect(g['type'], 'urltest');
        expect(g['outbounds'], ['warp@wifi', 'warp@cellular']);
        expect(byTag(c, 'vpn-1')['outbounds'], ['warp']);
        expect(byTag(c, kNetworkMergeLinkWifi), {
          'type': 'direct',
          'tag': kNetworkMergeLinkWifi,
          'network_type': ['wifi'],
        });
        expect(byTag(c, kNetworkMergeLinkCellular)['network_type'], [
          'cellular',
        ]);
      });

      test('без второго аккаунта WARP остаётся в одной сети', () {
        final c = cfg([], endpoints: [warpEndpoint('warp')]);
        final w = applyNetworkMerge(c, on);
        expect([for (final e in c['endpoints'] as List) e['tag']], ['warp']);
        expect(w, contains(contains('1 tunnel node(s)')));
      });

      test('не WARP и узел на ключе второго аккаунта — не трогаем', () {
        final c = cfg(
          [],
          endpoints: [
            warpEndpoint('wg', peer: 'other-server'),
            warpEndpoint('own', priv: 'priv-second'),
          ],
        );
        final w = applyNetworkMerge(c, on, cellularWarp: second);
        expect(
          [for (final e in c['endpoints'] as List) e['tag']],
          ['wg', 'own'],
        );
        expect(tags(c), isNot(contains(kNetworkMergeLinkWifi)));
        expect(w, contains(contains('2 tunnel node(s)')));
      });
    });

    group('MASQUE со вторым аккаунтом', () {
      const second = MasqueAccount(
        privKeyDer: 'priv-der-second',
        serverPubDer: 'server-pub-second',
        clientV4: '172.16.0.9',
        clientV6: '2606:4700:110:bbbb::9',
        server: '162.159.198.1',
        port: 443,
        deviceId: 'dev2',
        token: 'tok2',
        createdAt: '2026-11-30T00:00:00Z',
      );

      Map<String, dynamic> masque(
        String tag, {
        String profile = 'cloudflare',
        String priv = 'priv-der-first',
      }) => {
        'type': 'masque',
        'tag': tag,
        'server': '162.159.198.2',
        'server_port': 443,
        'profile': profile,
        'vhttp': 'h2',
        'private_key': priv,
        'public_key': 'server-pub-first',
        'ip': '172.16.0.2/32',
        'ipv6': '2606:4700:110:1111::2/128',
        'tls': {'server_name': 'example.org'},
        'mtu': 1280,
      };

      test('узел MASQUE → копии по сетям, у сотовой — второй аккаунт', () {
        final c = cfg([masque('m')]);
        final w = applyNetworkMerge(c, on, cellularMasque: second);
        expect(w, isEmpty);
        expect(tags(c), ['m@wifi', 'm@cellular', 'm']);

        final wifi = byTag(c, 'm@wifi');
        expect(wifi['private_key'], 'priv-der-first');
        expect(wifi['network_type'], ['wifi']);

        final cell = byTag(c, 'm@cellular');
        expect(cell['network_type'], ['cellular']);
        expect(cell['private_key'], 'priv-der-second');
        expect(cell['public_key'], 'server-pub-second');
        expect(cell['ip'], '172.16.0.9/32');
        expect(cell['ipv6'], '2606:4700:110:bbbb::9/128');
        expect(cell['server'], '162.159.198.2');
        expect(cell['vhttp'], 'h2');
        expect(cell['tls'], {'server_name': 'example.org'});

        expect(byTag(c, 'm')['outbounds'], ['m@wifi', 'm@cellular']);
      });

      test('без второго аккаунта, свой сервер, ключ второго — не трогаем', () {
        final c = cfg([
          masque('own', profile: 'generic'),
          masque('same', priv: 'priv-der-second'),
        ]);
        final w = applyNetworkMerge(c, on, cellularMasque: second);
        expect(tags(c), ['own', 'same']);
        expect(w, contains(contains('2 tunnel node(s)')));

        final c2 = cfg([masque('m')]);
        applyNetworkMerge(c2, on);
        expect(tags(c2), ['m']);
      });
    });

    group('веса и прямой трафик', () {
      test('вес 2:1 — повтор копии Wi-Fi через selector, пул по членам', () {
        final c = cfg([
          {'type': 'vless', 'tag': 'a', 'server': 'x'},
        ]);
        applyNetworkMerge(c, {...on, 'network_merge_weight': '2:1'});
        final g = byTag(c, 'a');
        expect(g['outbounds'], ['a@wifi', 'a@wifi+2', 'a@cellular']);
        expect((g['balancer'] as Map)['pool'], 3);
        expect(byTag(c, 'a@wifi+2'), {
          'type': 'selector',
          'tag': 'a@wifi+2',
          'outbounds': ['a@wifi'],
        });
      });

      test('вес 1:3 и для WARP — без новых копий туннеля', () {
        const second = WarpAccount(
          privKey: 'p2',
          peerPub: 'cf',
          clientV4: '172.16.0.9',
          clientV6: '',
          clientId: '',
          accountId: '',
          deviceId: '',
          token: '',
          endpoint: 'e:2408',
          createdAt: '',
        );
        final c = cfg(
          [],
          endpoints: [
            {
              'type': 'wireguard',
              'tag': 'w',
              'address': ['172.16.0.2/32'],
              'private_key': 'p1',
              'peers': [
                {'address': '1.2.3.4', 'port': 2408, 'public_key': 'cf'},
              ],
            },
          ],
        );
        applyNetworkMerge(c, {
          ...on,
          'network_merge_weight': '1:3',
        }, cellularWarp: second);
        expect(byTag(c, 'w')['outbounds'], [
          'w@wifi',
          'w@cellular',
          'w@cellular+2',
          'w@cellular+3',
        ]);
        expect((c['endpoints'] as List).length, 2);
      });

      test('неверный вес — поровну', () {
        expect(networkMergeWeights('5:1'), (1, 1));
        expect(networkMergeWeights('x'), (1, 1));
        expect(networkMergeWeights(null), (1, 1));
        expect(networkMergeWeights('3:2'), (3, 2));
      });

      test('прямой трафик «сначала мобильная» — direct не раздваивается', () {
        final c = cfg([
          {'type': 'direct', 'tag': 'direct-out'},
          {'type': 'vless', 'tag': 'a', 'server': 'x'},
        ]);
        applyNetworkMerge(c, {...on, 'network_merge_direct': 'cellular'});
        expect(tags(c), ['direct-out', 'a@wifi', 'a@cellular', 'a']);
        final d = byTag(c, 'direct-out');
        expect(d['network_strategy'], 'fallback');
        expect(d['network_type'], ['cellular']);
        expect(d['fallback_network_type'], ['wifi']);
      });
    });

    test('без auto_detect_interface — предупреждение, конфиг не меняется', () {
      final c = cfg([
        {'type': 'vless', 'tag': 'a', 'server': 'x'},
      ], autoDetect: false);
      final w = applyNetworkMerge(c, on);
      expect(w.single, contains('Auto-detect interface'));
      expect(tags(c), ['a']);
    });
  });

  group('сборка из шаблона', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late WizardTemplate template;

    setUpAll(() async {
      final tmp = await Directory.systemTemp.createTemp('lxbox_netmerge_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tmp.path,
          );
      await loadEngineSections();
      TemplateLoader.invalidate();
      template = await TemplateLoader.load();
    });

    test('var по умолчанию выключена', () async {
      final res = await buildConfig(
        lists: const [],
        template: template,
        settings: BuildSettings(userVars: const {}),
      );
      expect(byTag(res.config, 'direct-out')['type'], 'direct');
    });

    test(
      'включена — direct-out становится балансировщиком, конфиг валиден',
      () async {
        final res = await buildConfig(
          lists: const [],
          template: template,
          settings: BuildSettings(userVars: on),
        );
        expect(byTag(res.config, 'direct-out')['type'], 'urltest');
        expect(byTag(res.config, 'direct-out@cellular')['network_type'], [
          'cellular',
        ]);
        expect(res.validation.fatal, isEmpty);
      },
    );

    test('вес 2:1 и прямой через Wi-Fi — конфиг валиден', () async {
      final res = await buildConfig(
        lists: const [],
        template: template,
        settings: BuildSettings(
          userVars: {
            ...on,
            'network_merge_weight': '2:1',
            'network_merge_direct': 'wifi',
          },
        ),
      );
      final d = byTag(res.config, 'direct-out');
      expect(d['type'], 'direct');
      expect(d['network_type'], ['wifi']);
      expect(res.validation.fatal, isEmpty);
    });

    test(
      'узел WARP со вторым аккаунтом — балансировщик над endpoints валиден',
      () async {
        const peer = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbA=';
        final wg = parseLinkAs<WireguardSpec>(
          'wireguard://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaA=@162.159.192.1:2408'
          '?publickey=${Uri.encodeQueryComponent(peer)}'
          '&address=172.16.0.2%2F32&mtu=1280#WARP',
        )!;
        final list = UserServer(
          id: 'u-warp',
          name: 'WARP',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          origin: UserSource.paste,
          nodes: [wg],
        );
        final res = await buildConfig(
          lists: [list],
          template: template,
          settings: BuildSettings(
            userVars: on,
            cellularWarp: const WarpAccount(
              privKey: 'cccccccccccccccccccccccccccccccccccccccccccA=',
              peerPub: peer,
              clientV4: '172.16.0.9',
              clientV6: '',
              clientId: '',
              accountId: '',
              deviceId: '',
              token: '',
              endpoint: '162.159.192.1:2408',
              createdAt: '',
            ),
          ),
        );
        final eps = [
          for (final e in res.config['endpoints'] as List) (e as Map)['tag'],
        ];
        expect(eps, containsAll(['WARP@wifi', 'WARP@cellular']));
        expect(byTag(res.config, 'WARP')['outbounds'], [
          'WARP@wifi',
          'WARP@cellular',
        ]);
        expect(res.validation.fatal, isEmpty);
      },
    );
  });
}
