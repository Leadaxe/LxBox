import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/nat64_mtu.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/probe/probe_config.dart';
import 'package:lxbox/services/probe/probe_detour.dart';
import 'package:lxbox/services/usage_stats/usage_features.dart'
    show kWarpPeerPublicKey;

import '../parser/engine_test_setup.dart';

// Готовый сервер WARP, которому сменили Server на шлюз NAT64 и поставили
// Detour: MTU 1280 во внешний WARP не помещается, страницы не открываются.

const _london = '[2a00:1098:2c::5:a29f:c001]';
const _core = '1.15.0-lx.1-rc.18';

String _wg(String tag, {String host = _london, String mtu = '1280', String? key}) =>
    'wireguard://AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA%3D@$host:2408'
    '?publickey=${Uri.encodeComponent(key ?? kWarpPeerPublicKey)}'
    '&address=172.16.0.2%2F32%2C2606%3A4700%3A110%3A%3A2%2F128&mtu=$mtu#$tag';

String _mq(String tag,
        {String host = _london, String profile = 'cloudflare', int mtu = 1280}) =>
    'masque://cHJpdmF0ZS1rZXk%3D@$host:443?publickey=cHVibGljLWtleQ%3D%3D'
    '&address=172.16.0.2%2F32&profile=$profile&vhttp=h3&mtu=$mtu#$tag';

UserServer _server(String raw, {String detour = ''}) => UserServer(
      id: raw.split('#').last,
      name: '',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy(
          overrideDetour:
              detour.isEmpty ? NodeLink.none : NodeLink(tag: detour)),
      rawBody: raw,
      nodes: [...parseAll(decode(raw), own: true)],
    );

final _template = WizardTemplate(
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

Object? _mtuOf(Map<String, dynamic> config, String tag) => [
      ...?config['outbounds'] as List?,
      ...?config['endpoints'] as List?,
    ].cast<Map>().singleWhere((e) => e['tag'] == tag)['mtu'];

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadEngineSections();
  });

  test('сборка: за шлюзом с Detour 1200 и 1150, запись не меняется', () async {
    final outer = _server(_wg('outer', host: '162.159.192.1'));
    for (final (name, raw, detour, want) in [
      ('WireGuard', _wg('w'), 'outer', 1200),
      ('MASQUE', _mq('w'), 'outer', 1150),
      ('свой меньше', _wg('w', mtu: '1100'), 'outer', 1100),
      ('без Detour', _wg('w'), '', 1280),
      ('прямой адрес', _wg('w', host: '162.159.193.1'), 'outer', 1280),
      ('IPv6 не за шлюзом', _wg('w', host: '[2606:4700:d0::a29f:c001]'),
          'outer', 1280),
      ('чужой WireGuard', _wg('w', key: 'cHVibGljLWtleS1vZi1hLXBlZXItMDEyMzQ1Njc4OTA='),
          'outer', 1280),
    ]) {
      final node = _server(raw, detour: detour);
      final r = await buildConfig(
        lists: [outer, node],
        template: _template,
        settings: const BuildSettings(
          directions: [Direction(tag: 'vpn-1', label: 'VPN')],
          coreVersion: _core,
        ),
      );
      expect(_mtuOf(r.config, 'w'), want, reason: name);
      expect(_mtuOf(r.config, 'outer'), 1280, reason: name);
      expect(node.rawBody, raw, reason: name);
    }
  });

  test('проба: тот же размер, что в VPN', () async {
    await loadNat64Gateways();
    final outer = _server(_wg('outer', host: '162.159.192.1')).nodes.single;
    for (final (raw, want) in [(_wg('w'), 1200), (_mq('w'), 1150)]) {
      final node = _server(raw).nodes.single;
      for (final through in [true, false]) {
        final cfg = buildProbeConfig([node],
            coreVersion: _core,
            detourPlan: through
                ? ProbeDetourPlan.single(ProbeDetourRoute.applied(
                    target: outer, replace: false, targetLabel: 'outer'))
                : null);
        expect(
            _mtuOf(jsonDecode(cfg.configJson!) as Map<String, dynamic>,
                cfg.tagByIndex[0]!),
            through ? want : 1280);
      }
    }
  });
}
