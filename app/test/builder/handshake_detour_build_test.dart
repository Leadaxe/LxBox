import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/models/dependency_graph.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/models/validation.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/core_chain_capability.dart'
    show kCoreBuildTags;
import 'package:lxbox/services/builder/handshake_detour.dart';
import 'package:lxbox/services/builder/post_steps.dart';
import 'package:lxbox/services/builder/validator.dart';
import 'package:lxbox/services/chains/chain_takeover.dart';
import 'package:lxbox/services/contract/body_sanitizer.dart';
import 'package:lxbox/services/link_groups/link_group_graph.dart';
import 'package:lxbox/services/main_direction_guard.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/detour_loops.dart';

import '../parser/engine_test_setup.dart';
import '../support/handshake_registry.dart';

// `handshake_detour` узла WARP MASQUE в сборке. Главное требование владельца
// (24.12.2026): узел, у которого помощник задан, без ключа в конфиг не
// попадает ни в одном случае — он вышел бы со своей страной.

const _core = '1.15.0-lx.1-rc.10';

String _warpUri(String tag,
        {String host = '162.159.198.2',
        String vhttp = 'h3',
        String profile = 'cloudflare'}) =>
    'masque://cHJpdmF0ZS1rZXk%3D@$host:443?publickey=cHVibGljLWtleQ%3D%3D'
    '&address=172.16.0.2%2F32&profile=$profile&vhttp=$vhttp&mtu=1280#$tag';

String _vless(String tag) =>
    'vless://11111111-1111-1111-1111-111111111111@$tag.example:443'
    '?type=ws&security=tls#$tag';

UserServer _server(
  String raw, {
  String? id,
  NodeLink helper = NodeLink.none,
  NodeLink detour = NodeLink.none,
  bool enabled = true,
}) {
  final nodes = parseAll(decode(raw), own: true);
  return UserServer(
    id: id ?? 'id-${nodes.firstOrNull?.tag ?? raw.hashCode}',
    name: '',
    enabled: enabled,
    tagPrefix: '',
    detourPolicy: DetourPolicy(overrideDetour: detour),
    handshakeDetour: helper,
    rawBody: raw,
    nodes: [...nodes],
  );
}

FolderServers _folder(List<FolderMember> members,
        {String id = 'f1',
        bool enabled = true,
        NodeLink detour = NodeLink.none}) =>
    FolderServers(
      id: id,
      name: id.toUpperCase(),
      enabled: enabled,
      tagPrefix: '',
      detourPolicy: DetourPolicy(overrideDetour: detour),
      members: members,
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

const _de = NodeLink(tag: 'de');

// Геттеры: разбор требует загруженного реестра.
UserServer get warp => _server(_warpUri('warp'), helper: _de);
UserServer get helperServer => _server(_vless('de'));

const _main = [Direction(tag: 'vpn-1', label: 'VPN')];

Future<BuildResult> _build(
  List<ServerList> lists, {
  String core = _core,
  List<Direction> directions = _main,
  List<SourceChain> chains = const [],
  List<LinkGroup> groups = const [],
  Set<String> tags = kCoreBuildTags,
}) =>
    buildConfig(
      lists: lists,
      template: _template,
      settings: BuildSettings(
        directions: directions,
        chains: chains,
        linkGroups: groups,
        coreVersion: core,
        coreBuildTags: tags,
      ),
    );

List<Map<String, dynamic>> _entries(BuildResult r) => [
      for (final k in const ['outbounds', 'endpoints'])
        ...(r.config[k] as List<dynamic>? ?? const [])
            .cast<Map<String, dynamic>>(),
    ];

Map<String, dynamic>? _tag(BuildResult r, String tag) =>
    _entries(r).where((e) => e['tag'] == tag).firstOrNull;

/// Ни одной записи WARP без ключа.
void _noBareWarp(BuildResult r, String reason) {
  for (final e in _entries(r)) {
    if (!isMasqueBody(e)) continue;
    expect(handshakeDetourOf(e), isNotNull, reason: '$reason: $e');
  }
}

/// Свой адрес IPv6 узла в туннеле.
String _withOwnIpv6(String uri) =>
    uri.replaceFirst('%2F32', '%2F32%2C2001%3Adb8%3A1%3A%3A2%2F128');

void main() {
  setUp(() async {
    unloadEngineSections();
    await loadEngineSections();
    await loadHandshakeRegistry();
  });

  group('помощник есть', () {
    test('ключ доходит до ядра в новой форме, порядок источников не важен',
        () async {
      for (final lists in [
        [_server(_vless('de')), _server(_warpUri('warp'), helper: _de)],
        [_server(_warpUri('warp'), helper: _de), _server(_vless('de'))],
      ]) {
        final r = await _build(lists);
        final warp = _tag(r, 'warp')!;
        expect(warp['type'], 'masque-client');
        expect(warp['profile'], 'cloudflare');
        expect(warp['handshake_detour'], 'de');
        expect(warp.containsKey('detour'), isFalse);
        expect(_tag(r, 'de'), isNotNull);
        expect(r.validation.issues, isEmpty);
        expect(r.buildCodes, isEmpty);
      }
    });

    test('прогрев в конфиге: Auto без ключа, Always true, Never false',
        () async {
      for (final to in HandshakeWarmup.values) {
        // Так запись хранит приложение: JSON узла вместо ссылки.
        final body = {
          ...parseAll(decode(_warpUri('warp')), own: true)
              .single
              .emit(TemplateVars.empty)
              .map,
          'handshake_detour_warmup': ?to.body,
        };
        for (final own in [
          _server(jsonEncode(body), helper: _de),
          _folder([FolderMember(raw: jsonEncode(body), handshakeDetour: _de)]),
        ]) {
          final r =
              await _build([helperServer, own], core: '1.15.0-lx.1-rc.18');
          final warp = _tag(r, 'warp')!;
          expect(warp['handshake_detour'], 'de');
          expect(warp['handshake_detour_warmup'], to.body, reason: to.name);
          expect(warp.containsKey('handshake_detour_warmup'),
              to != HandshakeWarmup.auto);
          expect(r.buildCodes, isEmpty);
        }
      }
    });

    test('прогрев: ядру младше rc.18 и неизвестному true не пишется, auto — '
        'никакому', () async {
      final text = parseAll(decode(_warpUri('warp')), own: true)
          .single
          .emit(TemplateVars.empty)
          .map;
      for (final (value, core, want) in [
        (true, '1.15.0-lx.1-rc.17', null),
        (true, '', null),
        (false, '1.15.0-lx.1-rc.17', false),
        ('auto', '1.15.0-lx.1-rc.17', null),
        ('auto', '1.15.0-lx.1-rc.18', null),
      ]) {
        final body = jsonEncode({...text, 'handshake_detour_warmup': value});
        final r = await _build([_server(body)], core: core);
        final warp = _tag(r, 'warp')!;
        expect(warp['handshake_detour_warmup'], want, reason: '$value $core');
      }
    });

    Map<String, dynamic> text() => parseAll(decode(_warpUri('warp')), own: true)
        .single
        .emit(TemplateVars.empty)
        .map;
    const rc19 = '1.15.0-lx.1-rc.19';

    test('rc.19: ключи блоком handshake, пустого блока и auto нет', () async {
      for (final (own, block) in [
        ({'handshake_detour_mode': 'h3'}, {'mode': 'h3'}),
        (
          {'handshake_detour_mode': 'h2', 'handshake_detour_warmup': true},
          {'warmup': true, 'mode': 'h2'}
        ),
        (
          {'handshake_detour_mode': 'auto', 'handshake_detour_warmup': 'auto'},
          <String, Object>{}
        ),
        (const <String, Object>{}, <String, Object>{}),
      ]) {
        for (final helper in [_de, NodeLink.none]) {
          final r = await _build([
            helperServer,
            _server(jsonEncode({...text(), ...own}), helper: helper),
          ], core: rc19);
          final warp = _tag(r, 'warp')!;
          final want = {if (helper.isNotEmpty) 'detour': 'de', ...block};
          expect(warp['handshake'], want.isEmpty ? null : want);
          expect(warp.keys.where((k) => k.startsWith('handshake_')), isEmpty);
          expect(r.validation.issues, isEmpty);
          expect(r.buildCodes, isEmpty);
          // Собранный конфиг читают и после сборки.
          expect(
              DependencyGraph.fromConfig(r.configJson)
                  .directDependents('de')
                  .any((d) => d.handshake),
              helper.isNotEmpty);
        }
      }
    });

    test('rc.18: ключи плоские, режим снят с кодом, узел остаётся', () async {
      final own = jsonEncode({...text(), 'handshake_detour_mode': 'h3'});
      final r = await _build([helperServer, _server(own, helper: _de)],
          core: '1.15.0-lx.1-rc.18');
      final warp = _tag(r, 'warp')!;
      expect(warp['handshake_detour'], 'de');
      expect(warp.keys, isNot(contains('handshake')));
      expect(warp.keys, isNot(contains('handshake_detour_mode')));
      final code = r.buildCodes.single;
      expect(code.code, 'handshake_detour_mode_core_unsupported');
      expect(code.params, {'tag': 'warp', 'target': 'de'});
      expect(r.nodeBuildWarningsByEmittedTag['warp'], contains(code));
      // Без помощника режим ничего не значил: молча.
      final bare = await _build([_server(own)], core: '1.15.0-lx.1-rc.18');
      expect(bare.buildCodes, isEmpty);
      expect(_tag(bare, 'warp')!.keys, isNot(contains('handshake_detour_mode')));
    });

    test('блок в JSON узла — те же правила, что у плоских ключей', () async {
      final own = jsonEncode({
        ...text(),
        'handshake_detour_mode': 'h3',
        'handshake': {'warmup': false, 'mode': 'h2'},
      });
      final r = await _build([helperServer, _server(own, helper: _de)],
          core: rc19);
      expect(_tag(r, 'warp')!['handshake'],
          {'detour': 'de', 'warmup': false, 'mode': 'h2'});
      final old = await _build([helperServer, _server(own, helper: _de)],
          core: '1.15.0-lx.1-rc.18');
      expect(_tag(old, 'warp')!['handshake_detour_warmup'], false);
      expect(_tag(old, 'warp')!.keys, isNot(contains('handshake')));
    });

    test('член папки: помощник — сосед, член другой папки, Направление',
        () async {
      final warp = FolderMember(
          raw: _warpUri('warp'),
          handshakeDetour: const NodeLink(folderId: 'f2', tag: 'de'));
      var r = await _build([
        _folder([warp]),
        _folder([FolderMember(raw: _vless('de'))], id: 'f2'),
      ]);
      expect(_tag(r, 'warp')!['handshake_detour'], 'de');

      r = await _build([
        _folder([
          warp.copyWith(
              handshakeDetour: const NodeLink(folderId: 'f1', tag: 'de')),
          FolderMember(raw: _vless('de')),
        ]),
      ]);
      expect(_tag(r, 'warp')!['handshake_detour'], 'de');
      // Помощник — обычный узел: из Направления его не прячем.
      expect(_tag(r, 'vpn-1')!['outbounds'], containsAll(['de', 'warp']));

      r = await _build([
        _server(_vless('de')),
        _server(_warpUri('warp'), helper: const NodeLink(tag: 'vpn-2')),
      ], directions: const [
        Direction(tag: 'vpn-1', label: 'VPN'),
        Direction(tag: 'vpn-2', label: 'H', nodeFilter: 'de'),
      ]);
      expect(_tag(r, 'warp')!['handshake_detour'], 'vpn-2');
    });

    test('помощник — группа, где состоит сам WARP: из группы вон, ключ цел',
        () async {
      final r = await _build([
        _server(_vless('de')),
        _server(_warpUri('warp'), helper: const NodeLink(tag: 'vpn-1')),
      ]);
      expect(_tag(r, 'warp')!['handshake_detour'], 'vpn-1');
      expect(_tag(r, 'vpn-1')!['outbounds'], ['de']);
      expect(r.buildCodes.map((w) => w.code), ['node_detour_through_group']);
      expect(r.validation.issues, isEmpty);
    });

    test('Направление, через которое ходит помощник, не берёт в состав WARP',
        () async {
      final r = await _build([
        _server(_vless('de'), detour: const NodeLink(tag: 'vpn-2')),
        _server(_warpUri('warp'), helper: _de),
        _server(_vless('us')),
      ], directions: const [
        Direction(tag: 'vpn-1', label: 'VPN', nodeFilter: 'us'),
        Direction(tag: 'vpn-2', label: 'W'),
      ]);
      expect(_tag(r, 'warp')!['handshake_detour'], 'de');
      expect(_tag(r, 'de')!['detour'], 'vpn-2');
      expect(_tag(r, 'vpn-2')!['outbounds'], ['us']);
      expect(r.validation.issues, isEmpty);
    });

    test('цепочка: на первой позиции можно', () async {
      final r = await _build([
        _server(_vless('de')),
        _server(_vless('us')),
        _server(_warpUri('warp'), helper: _de),
      ], chains: const [
        SourceChain(
            tag: 'chain', hops: [NodeLink(tag: 'warp'), NodeLink(tag: 'us')]),
      ]);
      expect(_tag(r, 'chain')!['outbounds'], ['warp', 'us']);
      expect(_tag(r, 'warp')!['handshake_detour'], 'de');
    });

  });

  test('без ключа конфиг тот же: WARP и обычный detour', () async {
    final r = await _build([
      _server(_vless('de')),
      _server(_vless('us'), detour: _de),
      _server(_warpUri('warp')),
      _server(_warpUri('warp-de'), detour: _de),
      _server(_vless('lost'), detour: const NodeLink(tag: 'gone')),
    ]);
    expect(_tag(r, 'warp')!['type'], 'masque-client');
    expect(_tag(r, 'warp-de')!['detour'], 'de');
    expect(_tag(r, 'us')!['detour'], 'de');
    expect(_tag(r, 'lost')!.containsKey('detour'), isFalse);
    expect(jsonEncode(r.config), isNot(contains('handshake_detour')));
    expect(r.buildCodes.map((w) => w.code), ['detour_unavailable']);
  });

  // Главный сторож. Каждый случай: узла `warp` в конфиге нет, WARP без ключа
  // нет ни одного, причина названа своим кодом.
  const unavailable = kHandshakeDetourUnavailableCode;
  const conflict = kHandshakeDetourConflictCode;
  final cases = <String, (Future<BuildResult> Function(), String)>{
    'помощника нет': (() => _build([warp]), unavailable),
    'помощник выключен': (
      () => _build([warp, _server(_vless('de'), enabled: false)]),
      unavailable
    ),
    'член-помощник выключен': (
      () => _build([
            _folder([FolderMember(raw: _vless('de'), enabled: false)]),
            _server(_warpUri('warp'),
                helper: const NodeLink(folderId: 'f1', tag: 'de')),
          ]),
      unavailable
    ),
    'папка помощника удалена': (
      () => _build([
            helperServer,
            _server(_warpUri('warp'),
                helper: const NodeLink(folderId: 'gone', tag: 'de')),
          ]),
      unavailable
    ),
    'помощник пропал из подписки': (
      () => _build([
            SubscriptionServers(
              id: 's1',
              name: 'S',
              enabled: true,
              tagPrefix: '',
              detourPolicy: DetourPolicy.defaults,
              url: 'https://s.example',
              nodes: parseAll(decode(_vless('us'))),
            ),
            _server(_warpUri('warp'),
                helper: const NodeLink(folderId: 's1', tag: 'de')),
          ]),
      unavailable
    ),
    'сам на себя': (
      () => _build([_server(_warpUri('warp'), helper: const NodeLink(tag: 'warp'))]),
      unavailable
    ),
    'кольцо двух видов': (
      () => _build([
            warp,
            _server(_vless('de'), detour: const NodeLink(tag: 'warp')),
          ]),
      unavailable
    ),
    'кольцо двух помощников': (
      () => _build([
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'warp2')),
            _server(_warpUri('warp2'), helper: const NodeLink(tag: 'warp')),
          ]),
      unavailable
    ),
    'помощник — WARP, выпавший следом': (
      () => _build([
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'warp2')),
            _server(_warpUri('warp2'), helper: const NodeLink(tag: 'gone')),
          ]),
      unavailable
    ),
    'помощник — цепочка через сам WARP': (
      () => _build([
            _server(_vless('de')),
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'chain')),
          ], chains: const [
            SourceChain(
                tag: 'chain',
                hops: [NodeLink(tag: 'warp'), NodeLink(tag: 'de')]),
          ]),
      unavailable
    ),
    'Направление выключено': (
      () => _build([
            helperServer,
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'vpn-2')),
          ], directions: const [
            Direction(tag: 'vpn-1', label: 'VPN'),
            Direction(tag: 'vpn-2', label: 'H', enabled: false),
          ]),
      unavailable
    ),
    'Направление без серверов': (
      () => _build([
            helperServer,
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'vpn-2')),
          ], directions: const [
            Direction(tag: 'vpn-1', label: 'VPN'),
            Direction(tag: 'vpn-2', label: 'H', nodeFilter: 'nothing'),
          ]),
      unavailable
    ),
    'Направление опустело из-за самого WARP': (
      () => _build([
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'vpn-1')),
          ]),
      unavailable
    ),
    'помощник — direct': (
      () => _build([
            _server(_warpUri('warp'),
                helper: const NodeLink(tag: kDirectOutboundTag)),
          ]),
      unavailable
    ),
    'группа из ссылок выключена': (
      () => _build([
            helperServer,
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'grp')),
          ], groups: [
            LinkGroup(
                tag: 'grp', enabled: false, members: [GroupMember.node(_de)]),
          ]),
      unavailable
    ),
    'группа из ссылок пуста': (
      () => _build([
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'grp')),
          ], groups: [
            LinkGroup(tag: 'grp', members: [
              GroupMember.node(const NodeLink(tag: 'gone')),
            ]),
          ]),
      unavailable
    ),
    'помощника снял гард реестра': (
      () => _build([
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'bad')),
            _server(jsonEncode({'type': 'tailscale', 'tag': 'bad'})),
          ], tags: {...kCoreBuildTags}..remove('with_tailscale')),
      unavailable
    ),
    'свой detour': (
      () => _build([
            helperServer,
            _server(_vless('us')),
            _server(_warpUri('warp'),
                helper: _de, detour: const NodeLink(tag: 'us')),
          ]),
      conflict
    ),
    'свой detour, и тот висячий': (
      () => _build([
            helperServer,
            _server(_warpUri('warp'),
                helper: _de, detour: const NodeLink(tag: 'gone')),
          ]),
      conflict
    ),
    'detour у папки': (
      () => _build([
            helperServer,
            _server(_vless('us')),
            _folder([
              FolderMember(raw: _warpUri('warp'), handshakeDetour: _de),
            ], detour: const NodeLink(tag: 'us')),
          ]),
      conflict
    ),
    'HTTP/2': (
      () => _build([
            helperServer,
            _server(_warpUri('warp', vhttp: 'h2'), helper: _de),
          ]),
      conflict
    ),
    'адрес IPv6': (
      () => _build([
            helperServer,
            _server(_warpUri('warp', host: '[2606:4700:103::2]'), helper: _de),
          ]),
      conflict
    ),
    'помощник — block': (
      () => _build([
            _server(_warpUri('warp'),
                helper: const NodeLink(tag: kBlockOutboundTag)),
          ]),
      unavailable
    ),
    'Направление с direct, где серверов не осталось': (
      () => _build([
            _server(_vless('de')),
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'vpn-2')),
          ], directions: const [
            Direction(tag: 'vpn-1', label: 'VPN'),
            Direction(
                tag: 'vpn-2',
                label: 'A',
                nodeFilter: 'nothing',
                includeDirect: true),
          ]),
      unavailable
    ),
    'группа, где остались одни заглушки': (
      () => _build([
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'vpn-3')),
          ], directions: const [
            Direction(tag: 'vpn-1', label: 'VPN'),
            Direction(tag: 'vpn-2', label: 'A', nodeFilter: 'nothing'),
            Direction(
                tag: 'vpn-3',
                label: 'B',
                nodeFilter: 'nothing',
                include: ['vpn-2']),
          ]),
      unavailable
    ),
    'узел другого протокола': (
      () => _build([
            helperServer,
            _server(_vless('warp'), helper: _de),
          ]),
      conflict
    ),
    'профиль не cloudflare': (
      () => _build([
            helperServer,
            _server(_warpUri('warp', profile: 'standard'), helper: _de),
          ]),
      conflict
    ),
  };
  cases.forEach((name, c) {
    test('сторож: $name — узла нет', () async {
      final r = await c.$1();
      _noBareWarp(r, name);
      expect(_tag(r, 'warp'), isNull);
      final code = r.buildCodes
          .where((w) => w.ownerTag == 'warp' && w.code == c.$2)
          .toList();
      expect(code, hasLength(1), reason: '${r.buildCodes}');
      expect(code.single.params['reason'], isNotEmpty);
      expect(r.nodeBuildWarningsByEmittedTag['warp'], contains(code.single));
      expect(
          r.emitWarnings.where((l) =>
              l.startsWith('WARP server "warp"') && l.endsWith('[${c.$2}]')),
          hasLength(1));
      expect(r.sourceBuildCodes.values.expand((l) => l), contains(code.single));
      // Ссылок на узел не осталось, конфиг ядро примет.
      expect(r.validation.issues, isEmpty);
      for (final e in _entries(r)) {
        expect(e['outbounds'] ?? const [], isNot(contains('warp')));
      }
    });
  });

  group('сторож: ядро и реестр', () {
    test('сервер IPv6: с rc.13 в конфиге, без своего IPv6 и раньше — нет',
        () async {
      final v6 = _warpUri('warp', host: '[2001:db8::2]');
      final lists = [
        helperServer,
        _server(_withOwnIpv6(v6), helper: _de),
      ];
      for (final core in ['1.15.0-lx.1-rc.13', '1.15.0-lx.1']) {
        final r = await _build(lists, core: core);
        final warp = _tag(r, 'warp')!;
        expect(handshakeDetourOf(warp), 'de', reason: core);
        expect(warp['server'], '2001:db8::2');
        expect(warp['address'], contains('2001:db8:1::2/128'));
        expect(r.buildCodes, isEmpty);
      }
      for (final (l, core, reason) in [
        (lists, '1.15.0-lx.1-rc.12', HandshakeConflict.ipv6),
        (
          [helperServer, _server(v6, helper: _de)],
          '1.15.0-lx.1-rc.13',
          HandshakeConflict.ownIpv6
        ),
      ]) {
        final r = await _build(l, core: core);
        expect(_tag(r, 'warp'), isNull, reason: core);
        expect(r.buildCodes.single.code, kHandshakeDetourConflictCode);
        expect(r.buildCodes.single.params['reason'], reason.reason);
      }
    });

    test('старое ядро любой линии и неизвестная версия — узла нет', () async {
      for (final core in [
        '1.14.10-lx.59',
        '1.15.0-lx.1-rc.6',
        '1.15.0-lx.1-rc.9',
        '1.15.0-lx.1-rc.9-55-g3b33ace3b',
        '',
      ]) {
        final r = await _build([helperServer, warp], core: core);
        expect(_tag(r, 'warp'), isNull, reason: core);
        _noBareWarp(r, core);
        expect(jsonEncode(r.config), isNot(contains('handshake_detour')));
        expect(r.buildCodes.map((w) => w.code), [kHandshakeDetourCoreUnsupportedCode],
            reason: core);
        expect(r.emitWarnings.join('\n'), contains('warp'));
        expect(r.nodeBuildWarningsByEmittedTag['warp'], isNotEmpty);
      }
    });

    test('rc.11 новее rc.9 и rc.10 числом, релиз новее своих rc', () {
      expect(coreAtLeast('1.15.0-lx.1-rc.11', '1.15.0-lx.1-rc.9'), isTrue);
      expect(coreAtLeast('1.15.0-lx.1-rc.11', '1.15.0-lx.1-rc.10'), isTrue);
      expect(coreAtLeast('1.15.0-lx.1-rc.11', '1.15.0-lx.1-rc.11'), isTrue);
      expect(coreAtLeast('1.15.0-lx.1-rc.9', '1.15.0-lx.1-rc.11'), isFalse);
      expect(coreAtLeast('1.15.0-lx.1-rc.10', '1.15.0-lx.1-rc.11'), isFalse);
      expect(coreAtLeast('1.15.0-lx.1', '1.15.0-lx.1-rc.11'), isTrue);
      expect(coreAtLeast('1.15.0-lx.1-rc.9-55-g3b33ace3b', '1.15.0-lx.1-rc.9'),
          isTrue);
      expect(coreAtLeast('1.15.0-lx.1-rc.9-55-g3b33ace3b', '1.15.0-lx.1-rc.10'),
          isFalse);
    });

    test('реестр ключа не знает — узла нет, а не узел без ключа', () async {
      unloadEngineSections();
      await loadEngineSections();
      final r = await _build([helperServer, warp]);
      _noBareWarp(r, 'реестр зеркала');
      if (_tag(r, 'warp') == null) {
        // До синка узел снимает уже гард: новой формы у ключа ещё нет.
        expect(r.nodeBuildWarningsByEmittedTag['warp'], isNotEmpty);
      }
    });
  });

  group('ключ в чужом JSON', () {
    Map<String, dynamic> body(String type, {bool block = false}) => {
          'type': type,
          'tag': 'warp',
          'server': '162.159.198.2',
          'server_port': 443,
          'profile': 'cloudflare',
          'private_key': 'cHJpdmF0ZS1rZXk=',
          if (type == 'masque') ...{
            'public_key': 'cHVibGljLWtleQ==',
            'ip': '172.16.0.2/32',
          } else
            'address': ['172.16.0.2/32'],
          if (block)
            'handshake': {'detour': 'de'}
          else
            'handshake_detour': 'de',
        };

    test('без ссылки в записи узел не собирается ни из какого источника',
        () async {
      for (final (type, block) in [
        ('masque', false),
        ('masque-client', false),
        ('masque-client', true),
      ]) {
        final text = jsonEncode(body(type, block: block));
        final doc = jsonEncode({
          'outbounds': [body(type, block: block)],
        });
        for (final (where, list) in [
          ('сервер', _server(text)),
          ('член папки', _folder([FolderMember(raw: text)])),
          (
            'подписка',
            SubscriptionServers(
              id: 's1',
              name: 'S',
              enabled: true,
              tagPrefix: '',
              detourPolicy: DetourPolicy.defaults,
              url: 'https://s.example',
              nodes: parseAll(decode(doc)),
            )
          ),
        ]) {
          final r = await _build([helperServer, list]);
          expect(_tag(r, 'warp'), isNull, reason: '$type, $where');
          _noBareWarp(r, '$type, $where');
          if (list.nodes.isEmpty) continue; // разбор узла не дал
          expect(r.buildCodes.map((w) => w.code), [unavailable],
              reason: '$type, $where');
        }
      }
    });
  });

  group('цепочки', () {
    Future<BuildResult> chain(List<NodeLink> hops) => _build([
          helperServer,
          _server(_vless('us')),
          warp,
        ], directions: const [
          Direction(tag: 'vpn-1', label: 'VPN', nodeFilter: 'us'),
          Direction(tag: 'vpn-2', label: 'W', nodeFilter: 'warp'),
        ], chains: [
          SourceChain(tag: 'chain', hops: hops),
        ]);

    test('WARP с помощником не первым — цепочки нет, узел сам остаётся',
        () async {
      for (final second in ['warp', 'vpn-2']) {
        final r = await chain([const NodeLink(tag: 'us'), NodeLink(tag: second)]);
        expect(_tag(r, 'chain'), isNull, reason: second);
        expect(_tag(r, 'warp')!['handshake_detour'], 'de');
        expect(
            r.emitWarnings.where((l) =>
                l.startsWith('Hop chain "chain" was dropped') &&
                l.contains('handshake detour')),
            hasLength(1));
        final code = r.buildCodes
            .singleWhere((w) => w.code == kChainHopHandshakeDetourCode);
        expect(code.params,
            {'chain': 'chain', 'node': 'warp', 'position': '2'});
      }
    });

    test('помощник входа стоит в той же цепочке выше — кольцо', () {
      final config = <String, dynamic>{
        'outbounds': [
          {'type': 'vless', 'tag': 'de'},
          {'type': 'chain', 'tag': 'c', 'outbounds': ['warp', 'de']},
        ],
        'endpoints': [
          {'type': 'masque-client', 'tag': 'warp', 'handshake_detour': 'de'},
        ],
      };
      final f = checkChainTakeover(chainBodiesOf(config), ['c']).single;
      expect(f.fault, ChainTakeoverFault.detourRing);
    });
  });

  group('санитайзер: прямой или блокирующий выход у помощника', () {
    const direct = kDirectOutboundTag;
    const block = kBlockOutboundTag;
    // Состав помощника `h` и вложенной `in` → остаётся ли узел.
    final cases = <String, (List<String>, List<String>, bool)>{
      // Direct рядом с серверами выбирает человек (решение 26.12.2026).
      'direct первым': ([direct, 'de'], const [], true),
      'direct вторым': (['de', direct], const [], true),
      'direct во вложенной группе': (['de', 'in'], ['us', direct], true),
      'один direct': ([direct], const [], false),
      'один direct во вложенной': (['de', 'in'], [direct], false),
      'direct и block': (['de', direct, block], const [], false),
      'block в составе': (['de', block], const [], false),
      // Выход узнаётся по типу: тег у него может быть любым.
      'свой direct с другим тегом': (['de', 'home'], const [], true),
      'один свой direct': (['home'], const [], false),
      'цепочка кончается direct': (['de', 'c'], const [], false),
      'только серверы': (['de', 'us'], const [], true),
      'только серверы, с вложенной': (['de', 'in'], ['us', 'de'], true),
    };
    cases.forEach((name, c) {
      test(name, () {
        final (own, inner, stays) = c;
        final config = <String, dynamic>{
          'outbounds': [
            {'type': 'direct', 'tag': direct},
            {'type': 'block', 'tag': block},
            {'type': 'vless', 'tag': 'de'},
            {'type': 'vless', 'tag': 'us'},
            {'type': 'direct', 'tag': 'home'},
            {'type': 'chain', 'tag': 'c', 'outbounds': ['us', 'home']},
            if (inner.isNotEmpty)
              {'type': 'selector', 'tag': 'in', 'outbounds': inner},
            {'type': 'selector', 'tag': 'h', 'outbounds': own},
          ],
          'endpoints': [
            {'type': 'masque-client', 'tag': 'warp', 'handshake_detour': 'h'},
          ],
        };
        final drops = <String>[];
        sanitizeOutboundGraph(config,
            onHandshakeUnavailable: (node, target, _) =>
                drops.add('$node $target'));
        final left = config['endpoints'] as List;
        if (stays) {
          expect(left.single['handshake_detour'], 'h');
          expect(drops, isEmpty);
        } else {
          expect(left, isEmpty);
          expect(drops, ['warp h']);
        }
      });
    });
  });

  test('санитайзер: direct у автовыбора — помощник не годится', () {
    final config = <String, dynamic>{
      'outbounds': [
        {'type': 'direct', 'tag': kDirectOutboundTag},
        {'type': 'vless', 'tag': 'de'},
        {'type': 'urltest', 'tag': 'g', 'outbounds': ['de', kDirectOutboundTag]},
        {'type': 'selector', 'tag': 'h', 'outbounds': ['de', 'g']},
      ],
      'endpoints': [
        {'type': 'masque-client', 'tag': 'warp', 'handshake_detour': 'h'},
      ],
    };
    sanitizeOutboundGraph(config);
    expect(config['endpoints'], isEmpty);
  });

  test('Направление с сервером и Direct: WARP остаётся в VPN', () async {
    final r = await _build([
      _server(_vless('de')),
      _server(_warpUri('warp'), helper: const NodeLink(tag: 'vpn-2')),
    ], directions: const [
      Direction(tag: 'vpn-1', label: 'VPN'),
      Direction(
          tag: 'vpn-2', label: 'A', nodeFilter: 'de', includeDirect: true),
    ]);
    expect(_tag(r, 'warp')!['handshake_detour'], 'vpn-2');
    expect(r.validation.issues, isEmpty);
  });

  test('санитайзер: цепочка помощником не бывает, сама она остаётся', () {
    final config = <String, dynamic>{
      'outbounds': [
        {'type': 'vless', 'tag': 'de'},
        {'type': 'vless', 'tag': 'us'},
        {'type': 'chain', 'tag': 'c', 'outbounds': ['de', 'us']},
      ],
      'endpoints': [
        {'type': 'masque-client', 'tag': 'warp', 'handshake_detour': 'c'},
      ],
    };
    sanitizeOutboundGraph(config);
    expect(config['endpoints'], isEmpty);
    expect(config['outbounds'], hasLength(3));
  });

  test('двойник -auto Направления из одних серверов — законный помощник',
      () async {
    final r = await _build([
      _server(_vless('de')),
      _server(_vless('us')),
      _server(_warpUri('warp'), helper: const NodeLink(tag: 'vpn-2-auto')),
    ], directions: const [
      Direction(tag: 'vpn-1', label: 'VPN'),
      Direction(
          tag: 'vpn-2',
          label: 'A',
          nodeFilter: 'de|us',
          includeDirect: true,
          auto: DirectionAuto()),
    ]);
    expect(_tag(r, 'warp')!['handshake_detour'], 'vpn-2-auto');
    expect(r.validation.issues, isEmpty);
  });

  test('экран: Direct в Направлении годится, Block и цепочка — нет', () {
    bool missing(String tag, List<Direction> directions) =>
        handshakeHelperFault(NodeLink(tag: tag),
            holder: const [NodeLink(tag: 'warp')],
            lists: [
              _server(_vless('de')),
              _server(_warpUri('warp'), helper: NodeLink(tag: tag)),
            ],
            directions: directions,
            chains: const [SourceChain(tag: 'chain', hops: [])]) !=
        null;
    const plain = Direction(tag: 'vpn-2', label: 'A', nodeFilter: 'de');
    const direct = Direction(
        tag: 'vpn-2', label: 'A', nodeFilter: 'de', includeDirect: true);
    const block = Direction(
        tag: 'vpn-2', label: 'A', nodeFilter: 'de', includeBlock: true);
    const over = Direction(
        tag: 'vpn-3', label: 'B', nodeFilter: 'de', include: ['vpn-2']);
    expect(missing('vpn-2', const [plain]), isFalse);
    expect(missing('vpn-2', const [direct]), isFalse);
    expect(missing('vpn-2', const [block]), isTrue);
    expect(missing('vpn-3', const [plain, over]), isFalse);
    expect(missing('vpn-3', const [direct, over]), isFalse);
    expect(missing('vpn-3', const [block, over]), isTrue);
    expect(missing('de', const [direct]), isFalse);
    expect(missing('chain', const [plain]), isTrue);
  });

  test('санитайзер: WARP выходит из группы, через которую ходит помощник', () {
    // de идёт через группу, в которой WARP; у WARP помощник de.
    final config = <String, dynamic>{
      'outbounds': [
        {'type': 'vless', 'tag': 'a-de', 'detour': 'grp'},
        {'type': 'selector', 'tag': 'grp', 'outbounds': ['warp', 'us']},
        {'type': 'vless', 'tag': 'us'},
      ],
      'endpoints': [
        {'type': 'masque-client', 'tag': 'warp', 'handshake_detour': 'a-de'},
      ],
    };
    final lines = sanitizeOutboundGraph(config);
    expect((config['endpoints'] as List).single['handshake_detour'], 'a-de');
    final out = (config['outbounds'] as List).cast<Map<String, dynamic>>();
    expect(out[0]['detour'], 'grp');
    expect(out[1]['outbounds'], ['us']);
    expect(lines.where((l) => l.contains('"warp"')), hasLength(1));
  });

  test('валидатор — последний рубеж: висячая ссылка и кольцо', () {
    Map<String, dynamic> config(String helper, [String? back]) => {
          'outbounds': [
            {'type': 'vless', 'tag': 'de', 'detour': ?back},
          ],
          'endpoints': [
            {
              'type': 'masque-client',
              'tag': 'warp',
              'handshake_detour': helper,
            },
          ],
        };
    expect(validateConfig(config('de')).issues, isEmpty);
    expect(validateConfig(config('gone')).issues.single,
        isA<DanglingDetourRef>());
    expect(validateConfig(config('de', 'warp')).issues.single,
        isA<DetourCycle>());
  });

  test('Dependents: WARP у помощника есть, пострадавшим не считается', () {
    final g = DependencyGraph.fromConfig(jsonEncode({
      'outbounds': [
        {'type': 'vless', 'tag': 'de'},
        {'type': 'vless', 'tag': 'us', 'detour': 'de'},
      ],
      'endpoints': [
        {'type': 'masque-client', 'tag': 'warp', 'handshake_detour': 'de'},
      ],
    }));
    expect(g.directDependents('de'), const [
      DependentRef(kind: 'node', tag: 'us'),
      DependentRef(kind: 'node', tag: 'warp', handshake: true),
    ]);
    final sick = g.computeSick(selections: const {}, delays: const {
      'vpn-1': {'de': -1},
    });
    expect(sick['de'], const [DependentRef(kind: 'node', tag: 'us')]);
  });

  group('проверки при выборе', () {
    test('кольцо через узлы и через группы видно по помощнику', () {
      final lists = [helperServer, warp];
      expect(
          detourNodeLoopCheck(holder: const [_de], lists: lists)(
              const NodeLink(tag: 'warp')),
          isTrue);
      final folder = _folder([
        FolderMember(raw: _warpUri('fw'), handshakeDetour: _de),
      ]);
      expect(
          detourNodeLoopCheck(holder: const [_de], lists: [helperServer, folder])(
              const NodeLink(folderId: 'f1', tag: 'fw')),
          isTrue);
      expect(linkGroupGraph(lists: [...lists, folder]), {
        'warp': ['de'],
        'fw': ['de'],
      });
    });

    test('главное Направление без серверов: ключ учтён', () {
      bool empty(List<ServerList> lists) => mainDirectionLeftWithoutServers(
          mainDirectionGraph(lists: lists, directions: _main), _main);
      final toMain =
          _server(_warpUri('warp'), helper: const NodeLink(tag: 'vpn-1'));
      expect(empty([toMain]), isTrue);
      expect(empty([toMain, _server(_vless('de'))]), isFalse);
      // Узел, которого в конфиге не будет, сервером не считается.
      final viaMain =
          _server(_vless('us'), detour: const NodeLink(tag: 'vpn-1'));
      expect(empty([viaMain, _server(_warpUri('warp'))]), isFalse);
      expect(
          empty([
            viaMain,
            _server(_warpUri('warp'), helper: const NodeLink(tag: 'gone')),
          ]),
          isTrue);
    });
  });
}
