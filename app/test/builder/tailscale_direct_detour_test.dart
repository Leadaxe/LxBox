import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/core_chain_capability.dart'
    show kCoreBuildTags;
import 'package:lxbox/services/builder/tailscale_direct_detour.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/widgets/detour_path_line.dart';

import '../parser/engine_test_setup.dart';

// Прямые соединения Tailscale через detour: поле записи `direct_via_detour`
// и `wireguard_dialer.detour` в конфиге.

String _vless(String tag) =>
    'vless://11111111-1111-1111-1111-111111111111@$tag.example:443'
    '?type=ws&security=tls#$tag';

Map<String, dynamic> _vlessRecord(String tag) => {
      'kind': 'server',
      'id': 's-$tag',
      'enabled': true,
      'origin': {'kind': 'uri', 'raw': _vless(tag)},
    };

Map<String, dynamic> _ts(Map<String, dynamic> body,
        {Object? detour, bool flag = false}) =>
    {
      'kind': 'server',
      'id': 's-ts',
      'tag': 'ts',
      'enabled': true,
      'origin': {
        'kind': 'singbox',
        'raw': jsonEncode({'type': 'tailscale', 'tag': 'ts', ...body}),
      },
      'detour': ?detour,
      if (flag) kDirectViaDetourKey: true,
    };

Map<String, dynamic> _folder(List<Map<String, dynamic>> nodes,
        {Object? detour}) =>
    {
      'kind': 'folder',
      'id': 'f1',
      'name': 'F',
      'enabled': true,
      'detour': ?detour,
      'nodes': nodes,
    };

List<ServerList> _lists(List<Map<String, dynamic>> records) =>
    [for (final r in records) sourceFromRecord(r).value!];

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

Future<BuildResult> _build(List<ServerList> lists,
        {String core = '1.15.0-lx.1-rc.18'}) =>
    buildConfig(
      lists: lists,
      template: _template,
      settings: BuildSettings(
        directions: const [Direction(tag: 'vpn-1', label: 'VPN')],
        coreVersion: core,
        coreBuildTags: kCoreBuildTags,
      ),
    );

Map<String, dynamic> _node(BuildResult r) =>
    (r.config['endpoints'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere((e) => e['tag'] == 'ts');

List<String> _codes(BuildResult r) => [
      for (final w in r.nodeBuildWarningsByEmittedTag['ts'] ?? const <NodeWarning>[])
        if (w is RegistryWarning) w.code,
    ];

const _jump = {'tag': 'jump'};
const _conflict = kTailscaleDirectDetourListenConflictCode;

void main() {
  setUpAll(loadEngineSections);

  test('включено: тег detour повторён, поля записи в конфиге нет, тело и '
      'прочее в конфиге прежние', () async {
    final body = {'auth_key': 'k', 'hostname': 'h'};
    final off = await _build(
        _lists([_ts(body, detour: _jump), _vlessRecord('jump')]));
    final lists =
        _lists([_ts(body, detour: _jump, flag: true), _vlessRecord('jump')]);
    final on = await _build(lists);
    expect(_node(off).containsKey('wireguard_dialer'), isFalse);
    expect(_node(on)['detour'], 'jump');
    expect(_node(on)['wireguard_dialer'], {'detour': 'jump'});
    expect(jsonEncode(on.config), isNot(contains(kDirectViaDetourKey)));
    expect(
        (lists.first as UserServer).rawBody, isNot(contains('wireguard_dialer')));
    expect(on.validation.issues, isEmpty);
    expect(_codes(on), _codes(off));
    _node(on).remove('wireguard_dialer');
    expect(jsonEncode(on.config), jsonEncode(off.config));
  });

  test('detour сменили — тег новый; сняли или он недоступен — ничего не '
      'пишется, поле остаётся', () async {
    final lists = _lists([
      _ts(const {}, detour: _jump, flag: true),
      _vlessRecord('jump'),
      _vlessRecord('other'),
    ]);
    final ts = lists.first as UserServer;
    UserServer through(NodeLink l) => ts.copyWith(
        detourPolicy: ts.detourPolicy.copyWith(overrideDetour: l));
    Future<Map<String, dynamic>> built(NodeLink l) async =>
        _node(await _build([through(l), ...lists.skip(1)]));
    expect((await built(const NodeLink(tag: 'other')))['wireguard_dialer'],
        {'detour': 'other'});
    for (final l in const [NodeLink.none, NodeLink(tag: 'gone')]) {
      final n = await built(l);
      expect(n.containsKey('detour'), isFalse);
      expect(n.containsKey('wireguard_dialer'), isFalse);
      expect(through(l).directViaDetour, isTrue);
    }
  });

  test('папка: действует и её detour, и личный; поле — у каждого своё',
      () async {
    for (final (folder, own, want) in [
      (_jump, null, 'jump'),
      (null, {'tag': 'other'}, 'other'),
      (_jump, {'tag': 'other'}, 'other'),
      (null, null, null),
    ]) {
      final lists = _lists([
        _folder([_ts(const {}, detour: own, flag: true)], detour: folder),
        _vlessRecord('jump'),
        _vlessRecord('other'),
      ]);
      final n = _node(await _build(lists));
      expect(n['detour'], want);
      expect(n['wireguard_dialer'], want == null ? null : {'detour': want});
      final f = lists.first as FolderServers;
      expect(hasEffectiveDetour(f, f.nodes.single), want != null);
    }
  });

  test('порт в теле: ключ не пишется, на узле код', () async {
    for (final body in [
      {'listen_port': 41641},
      {'relay_server_port': 40000},
      {'relay_server_port': 0},
    ]) {
      final r = await _build(_lists(
          [_ts(body, detour: _jump, flag: true), _vlessRecord('jump')]));
      expect(_node(r).containsKey('wireguard_dialer'), isFalse);
      expect(_codes(r), contains(_conflict));
      expect(r.buildCodes.single.params,
          {'tag': 'ts', 'with': body.keys.single});
      // Без поля и без detour говорить не о чем.
      for (final quiet in [
        _ts(body, detour: _jump),
        _ts(body, flag: true),
      ]) {
        expect(_codes(await _build(_lists([quiet, _vlessRecord('jump')]))),
            isNot(contains(_conflict)));
      }
    }
    // Ноль у `listen_port` ядро читает как «не задан».
    final zero = await _build(_lists([
      _ts({'listen_port': 0}, detour: _jump, flag: true),
      _vlessRecord('jump'),
    ]));
    expect(_node(zero)['wireguard_dialer'], {'detour': 'jump'});
  });

  test('свой wireguard_dialer: detour из тела — как есть; без него прочие '
      'ключи остаются', () async {
    for (final flag in [true, false]) {
      final own = await _build(_lists([
        _ts({
          'wireguard_dialer': {'detour': 'other', 'udp_fragment': true},
        }, detour: _jump, flag: flag),
        _vlessRecord('jump'),
        _vlessRecord('other'),
      ]));
      expect(_node(own)['wireguard_dialer'],
          {'detour': 'other', 'udp_fragment': true});
      expect(_codes(own), isNot(contains(_conflict)));
    }
    final lists = _lists([
      _ts({
        'wireguard_dialer': {'udp_fragment': true},
      }, detour: _jump, flag: true),
      _vlessRecord('jump'),
    ]);
    for (var i = 0; i < 2; i++) {
      expect(_node(await _build(lists))['wireguard_dialer'],
          {'udp_fragment': true, 'detour': 'jump'});
    }
    expect((lists.first as UserServer).rawBody, isNot(contains('jump')));
  });

  test('ядро старше порога реестра ключа не получает', () async {
    final lists =
        _lists([_ts(const {}, detour: _jump, flag: true), _vlessRecord('jump')]);
    for (final (core, want) in [
      ('1.15.0-lx.1-rc.11', null),
      ('1.15.0-lx.1-rc.12', {'detour': 'jump'}),
    ]) {
      expect(_node(await _build(lists, core: core))['wireguard_dialer'], want);
    }
  });

  test('свой ключ рядом с портом снят, код один; с нулём у '
      'relay_server_port тоже', () async {
    for (final port in [
      {'listen_port': 41641},
      {'relay_server_port': 0},
    ]) {
      final r = await _build(_lists([
        _ts({
          ...port,
          'wireguard_dialer': {'detour': 'jump'},
        }, detour: _jump, flag: true),
        _vlessRecord('jump'),
      ]));
      expect(_node(r).containsKey('wireguard_dialer'), isFalse,
          reason: '$port');
      expect(_codes(r), isNot(contains('type_invalid')));
      expect(_codes(r).where((c) => c == _conflict), hasLength(1));
    }
  });

  test('сервера из своего dialer нет в конфиге: ключ снят с кодом, detour '
      'узла и прочие ключи целы', () async {
    final lists = _lists([
      _ts({
        'derp_region': 1,
        'derp_dialer': {'detour': 'gone', 'connect_timeout': '5s'},
        'wireguard_dialer': {'detour': 'gone'},
      }, detour: _jump),
      _vlessRecord('jump'),
    ]);
    final r = await _build(lists);
    final n = _node(r);
    expect(n['detour'], 'jump');
    expect(n['derp_dialer'], {'connect_timeout': '5s'});
    expect(n.containsKey('wireguard_dialer'), isFalse);
    expect(r.validation.issues, isEmpty);
    final w = r.buildCodes.single;
    expect((w.code, w.params['target']), ('detour_unavailable', 'gone'));
    expect(_codes(r), contains('detour_unavailable'));
    // Путь самого узла при этом не перечёркнут.
    final shown = r.nodeBuildWarningsByEmittedTag['ts']!;
    expect(detourRemovedWarning(shown, inner: {'gone'}), isNull);
    expect(detourRemovedWarning(shown), isNotNull);
    expect((lists.first as UserServer).rawBody, contains('gone'));
  });

  test('свой dialer ведёт обратно к узлу: снят он, остальные целы', () async {
    final r = await _build(_lists([
      _ts({
        'wireguard_dialer': {'detour': 'jump'},
      }),
      {..._vlessRecord('jump'), 'detour': {'tag': 'ts'}},
    ]));
    expect(_node(r).containsKey('wireguard_dialer'), isFalse);
    expect(
        (r.config['outbounds'] as List)
            .cast<Map<String, dynamic>>()
            .singleWhere((e) => e['tag'] == 'jump')['detour'],
        'ts');
    expect(r.validation.issues, isEmpty);
  });

  test('свой dialer ведёт в Направление, где стоит сам узел: узел вынут из '
      'него, ключ цел', () async {
    final r = await _build(_lists([
      _ts({
        'exit_node': 'x',
        'wireguard_dialer': {'detour': 'vpn-1'},
      }),
      _vlessRecord('jump'),
    ]));
    expect(_node(r)['wireguard_dialer'], {'detour': 'vpn-1'});
    final dir = (r.config['outbounds'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere((e) => e['tag'] == 'vpn-1');
    expect(dir['outbounds'], isNot(contains('ts')));
    expect(dir['outbounds'], contains('jump'));
    expect(r.validation.issues, isEmpty);
  });

  test('derp_dialer.detour без derp_region и derp_servers снят с кодом',
      () async {
    final bare = _ts({
      'derp_dialer': {'detour': 'jump', 'connect_timeout': '5s'},
    });
    // Документ: тело не авторское, неописанный `derp_region` снят раньше.
    final document = {
      ...bare,
      'origin': {
        'kind': 'singbox',
        'raw': jsonEncode({
          'endpoints': [
            {
              'type': 'tailscale',
              'tag': 'ts',
              'derp_region': 1,
              'derp_dialer': {'detour': 'jump', 'connect_timeout': '5s'},
            },
          ],
        }),
      },
    };
    for (final ts in [bare, document]) {
      final r = await _build(_lists([ts, _vlessRecord('jump')]));
      final n = _node(r);
      if (!n.containsKey('derp_region')) {
        expect(n['derp_dialer'], {'connect_timeout': '5s'});
        expect(
            _codes(r).where((c) => c == 'tailscale_derp_detour_region_missing'),
            hasLength(1));
      }
      expect(r.validation.issues, isEmpty);
    }
  });

  test('derp_dialer из тела доходит как есть', () async {
    final body = {
      'derp_dialer': {'detour': 'other'},
      'derp_region': 1,
    };
    final n = _node(await _build(_lists([
      _ts(body, detour: _jump, flag: true),
      _vlessRecord('jump'),
      _vlessRecord('other'),
    ])));
    expect(n['derp_dialer'], {'detour': 'other'});
    expect(n['derp_region'], 1);
    expect(n['detour'], 'jump');
  });

  test('запись: пишется только true; резервная копия туда и обратно',
      () async {
    final lists = _lists([
      _ts(const {}, detour: _jump, flag: true),
      _folder([_ts(const {'hostname': 'm'}, flag: true)]),
      _vlessRecord('jump'),
    ]);
    expect(sourceToRecord(lists.first)[kDirectViaDetourKey], isTrue);
    expect(
        sourceToRecord((lists.first as UserServer)
                .copyWith(directViaDetour: false))
            .containsKey(kDirectViaDetourKey),
        isFalse);

    final export = await buildLxBackup(
        lists: lists, rules: const [], vars: const {});
    final file = parseLxBackup(export.json);
    expect(file.warnings.where((w) => w.detail.contains(kDirectViaDetourKey)),
        isEmpty);
    List<bool> flags(List<ServerList> l) => [
          l.whereType<UserServer>().first.directViaDetour,
          l.whereType<FolderServers>().single.members.single.directViaDetour,
        ];
    List<ServerList> merge(List<ServerList> into) =>
        mergeBackupServers(into, file.servers, folders: file.folders).lists;
    expect(flags(merge(const [])), [true, true]);
    // Совпавший узел: true из файла ставится.
    final plain = _lists([
      _ts(const {}, detour: _jump),
      _folder([_ts(const {'hostname': 'm'})]),
      _vlessRecord('jump'),
    ]);
    expect(flags(merge(plain)), [true, true]);
  });
}
