import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/usage_stats/usage_features.dart';
import 'package:lxbox/services/warp/warp_profile.dart';

import '../../parser/engine_test_setup.dart';

String warpLink(String tag, {String peer = kWarpPeerPublicKey}) =>
    'wireguard://${Uri.encodeComponent('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')}'
    '@162.159.192.1:2408?publickey=${Uri.encodeComponent(peer)}'
    '&address=172.16.0.2%2F32&reserved=1%2C2%2C3&mtu=1280#$tag';

Map<String, dynamic> _record(Object? profile, {String? peer}) => {
      'kind': 'server',
      'id': 's1',
      'enabled': true,
      'origin': {
        'kind': 'uri',
        'raw': peer == null ? warpLink('W') : warpLink('W', peer: peer),
      },
      'warp_profile': ?profile,
    };

void main() {
  setUpAll(loadEngineSections);

  UserServer read(Map<String, dynamic> r) =>
      sourceFromRecord(r).value! as UserServer;

  test('запись: true, false и «не выбрано» различаются и переживают круг', () {
    for (final v in [true, false, null]) {
      final u = read(_record(v));
      expect(u.warpProfile, v);
      final back = sourceToRecord(u);
      expect(back.containsKey('warp_profile'), v != null);
      expect(back['warp_profile'], v);
      expect(read(back), u);
    }
    expect(read(_record(true)) == read(_record(false)), isFalse);
    expect(read(_record(false)) == read(_record(null)), isFalse);
  });

  test('член папки: то же, снятие возвращает «не выбрано»', () {
    final folder = FolderServers(
      id: 'f',
      name: 'F',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      members: [
        FolderMember(raw: warpLink('A'), warpProfile: true),
        FolderMember(raw: warpLink('B'), warpProfile: false),
        FolderMember(raw: warpLink('C'), enabled: false, warpProfile: true),
        FolderMember(raw: warpLink('D')),
      ],
    );
    final back = sourceFromRecord(sourceToRecord(folder)).value! as FolderServers;
    expect([for (final m in back.members) m.warpProfile],
        [true, false, true, null]);
    // Выровнено с узлами: выключенный член пропущен.
    expect(back.nodeWarpProfiles, [true, false, null]);
    expect(back.members.first.copyWith(warpProfile: () => null).warpProfile,
        isNull);
    expect(back.members.first.copyWith(enabled: false).warpProfile, isTrue);
  });

  group('в конфиг', () {
    Object? built(bool? chosen,
        {String core = kWarpProfileMinCore, String? peer, bool inText = false}) {
      final u = read(_record(null, peer: peer));
      final body = u.nodes.single.emit(TemplateVars.empty).map;
      if (inText) body['profile'] = 'cloudflare';
      applyWarpProfile(body, u.nodes.single, chosen, coreVersion: core);
      return body['profile'];
    }

    test('выбор человека важнее текста, без выбора действует текст', () {
      expect(built(true), 'cloudflare');
      expect(built(false), isNull);
      expect(built(null), isNull);
      expect(built(null, inText: true), 'cloudflare');
      expect(built(false, inText: true), isNull);
    });

    test('ядру младше порога и неизвестному ключ не пишется', () {
      for (final core in ['1.15.0-lx.1-rc.14', '1.14.10-lx.62', '']) {
        expect(built(true, core: core), isNull, reason: core);
      }
      // Пробная сборка ядра называет себя с хвостом.
      expect(built(true, core: '1.15.0-lx.1-rc.15-dryrun'), 'cloudflare');
    });

    test('заголовки AmneziaWG не от WARP: ключ не пишется, мусор не мешает',
        () {
      final node = read(_record(null)).nodes.single;
      Object? withFields(Map<String, Object> fields) {
        final body = {...node.emit(TemplateVars.empty).map, ...fields};
        applyWarpProfile(body, node, true, coreVersion: kWarpProfileMinCore);
        return body['profile'];
      }

      expect(withFields({'s1': 0, 'h1': 1, 'h2': '2', 'jc': 4, 'ip': 'quic'}),
          'cloudflare');
      for (final f in [
        {'s1': 10},
        {'s4': 3},
        {'h1': 5},
        {'h3': '100-200'},
      ]) {
        expect(withFields(f), isNull, reason: '$f');
      }
    });

    test('не WARP: поле не действует', () {
      const other = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbA=';
      expect(isWarpWireguard(read(_record(null, peer: other)).nodes.single),
          isFalse);
      expect(built(true, peer: other), isNull);
    });
  });
}
