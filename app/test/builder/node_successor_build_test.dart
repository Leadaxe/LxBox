import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/models/config_node.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/node_successor.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/probe/probe_config.dart';

import '../parser/engine_test_setup.dart';

// Контракт 1.1.254 — узел WARP MASQUE под ядро 1.15 через НАСТОЯЩИЙ
// `buildConfig` и пробу: сама таблица проверяется корпусом
// (`test/contract/successor_corpus_test.dart`).
//
// `LX_SUCCESSOR_OUT=<папка>` — записать собранные конфиги для проверки
// ядрами; `LX_WARP_DEV=<dev.json>` — подставить настоящую регистрацию.

const _core114 = '1.14.10-lx.59';
const _core115 = '1.15.0-lx.1-rc.9';

final Map<String, dynamic> _dev = switch (Platform.environment['LX_WARP_DEV']) {
  final String p => jsonDecode(File(p).readAsStringSync()),
  _ => const {
      'priv': 'cHJpdmF0ZS1rZXk=',
      'server_pub': 'cHVibGljLWtleQ==',
      'v4': '172.16.0.2',
      'v6': '2606:4700:110:8::2',
    },
} as Map<String, dynamic>;

String _uri(String tag, String vhttp, {String extra = ''}) {
  String q(String k) => Uri.encodeQueryComponent(_dev[k] as String);
  return 'masque://${Uri.encodeComponent(_dev['priv'] as String)}'
      '@162.159.198.2:443?publickey=${q('server_pub')}'
      '&address=${q('v4')}%2F32%2C${q('v6')}%2F128'
      '&profile=cloudflare&vhttp=$vhttp&mtu=1280$extra#$tag';
}

NodeSpec _node(String uri) => parseUri(uri)!;

ServerList _source(List<NodeSpec> nodes) => UserServer(
      id: 's1',
      name: 'src',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      origin: UserSource.paste,
      nodes: nodes,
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

/// Авто, h2, h3, узел с `detour` на masque, masque с `detour`, цепочка.
Future<BuildResult> _build(
  String coreVersion, {
  List<NodeSpec> extra = const [],
}) {
  final via = parseAll(decode(jsonEncode({
    'outbounds': [
      {
        'type': 'socks',
        'tag': 'over-masque',
        'server': '203.0.113.5',
        'server_port': 1080,
        'detour': 'hop-masque',
      },
      _node(_uri('hop-masque', 'h2')).emit(TemplateVars.empty).map,
    ],
  })));
  final behind = parseAll(decode(jsonEncode({
    'outbounds': [
      {
        ..._node(_uri('masque-over', 'h2')).emit(TemplateVars.empty).map,
        'detour': 'hop-socks',
      },
      {
        'type': 'socks',
        'tag': 'hop-socks',
        'server': '203.0.113.6',
        'server_port': 1080,
      },
    ],
  })));
  return buildConfig(
    lists: [
      _source([
        _node(_uri('w-auto', 'auto')),
        _node(_uri('w-h2', 'h2')),
        _node(_uri('w-h3', 'h3', extra: '&idle_timeout=10m')),
        _node('socks5://203.0.113.7:1080#plain'),
        ...via,
        ...behind,
        ...extra,
      ]),
    ],
    template: _template(),
    settings: BuildSettings(
      directions: const [
        Direction(tag: 'vpn-1', label: 'VPN'),
        Direction(tag: 'vpn-w', label: 'W', nodeFilter: 'w-'),
      ],
      chains: const [
        SourceChain(
          tag: 'chain',
          hops: [NodeLink(tag: 'plain'), NodeLink(tag: 'w-h2')],
        ),
      ],
      coreVersion: coreVersion,
    ),
  );
}

List<Map<String, dynamic>> _list(Map<String, dynamic> c, String key) =>
    (c[key] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();

void _dump(String name, Object config) {
  final out = Platform.environment['LX_SUCCESSOR_OUT'];
  if (out == null) return;
  File('$out/$name.json')
      .writeAsStringSync(config is String ? config : jsonEncode(config));
}

void main() {
  setUpAll(loadEngineSections);

  Set<Object?> tags(Iterable<Map<String, dynamic>> l) =>
      {for (final o in l) o['tag']};

  test('ядро 1.15: каждый узел WARP MASQUE — masque-client в endpoints',
      () async {
    final r = await _build(_core115);
    _dump('build-115', r.config);
    expect(jsonEncode(r.config), isNot(contains('"type":"masque"')));
    final moved = [
      for (final e in _list(r.config, 'endpoints'))
        if (e['type'] == 'masque-client') e,
    ];
    expect(tags(moved),
        containsAll(['w-auto', 'w-h2', 'w-h3', 'hop-masque', 'masque-over']));
    final by = {for (final e in moved) e['tag']: e};
    expect(by['w-auto']!.containsKey('version'), isFalse);
    expect(by['w-h2']!['version'], 2);
    expect(by['w-h3']!['version'], 3);
    expect(by['w-h3']!['disable_version_fallback'], isTrue);
    expect(by['w-h3']!.containsKey('idle_timeout'), isFalse);
    expect(by['masque-over']!['detour'], 'hop-socks');
    expect(by['w-auto']!['address'],
        ['${_dev['v4']}/32', '${_dev['v6']}/128']);
    // Ссылки на узел остались: группа, цепочка, detour.
    final out = {for (final o in _list(r.config, 'outbounds')) o['tag']: o};
    expect(out['vpn-w']!['outbounds'], containsAll(['w-auto', 'w-h2', 'w-h3']));
    expect(out['over-masque']!['detour'], 'hop-masque');
    expect(out['chain']!['outbounds'], ['plain', 'w-h2']);
    expect(r.emitWarnings.where((w) => w.contains('MASQUE')), isEmpty);
  });

  test('ядро 1.15, общий сон выключен: срок — наибольший из узлов', () async {
    Future<Object?> idle(List<String> uris) async {
      final r = await buildConfig(
        lists: [_source(uris.map(_node).toList())],
        template: _template(),
        settings: const BuildSettings(
          directions: [Direction(tag: 'vpn-1', label: 'VPN')],
          coreVersion: _core115,
        ),
      );
      return (r.config['lx'] as Map?)?['masque'];
    }

    expect(
      await idle([
        _uri('a', 'h2', extra: '&idle_timeout=5m'),
        _uri('b', 'h3', extra: '&idle_timeout=10m'),
      ]),
      {'idle_timeout': '10m'},
    );
    expect(
      await idle([
        _uri('a', 'h2', extra: '&idle_timeout=5m'),
        _uri('b', 'h3'),
      ]),
      isNull,
    );
  });

  test('ядро 1.14 и неизвестная версия: старая форма, как была', () async {
    for (final v in [_core114, '']) {
      final r = await _build(v);
      if (v.isNotEmpty) _dump('build-114', r.config);
      expect(jsonEncode(r.config), isNot(contains('masque-client')));
      expect(
        tags(_list(r.config, 'outbounds')
            .where((o) => o['type'] == 'masque')),
        containsAll(['w-auto', 'w-h2', 'w-h3', 'hop-masque', 'masque-over']),
      );
      final before = jsonEncode(r.config);
      promoteNodes(r.config, coreVersion: v);
      expect(jsonEncode(r.config), before);
    }
  });

  test('непереводимый узел: снят с предупреждением, остальной конфиг цел',
      () async {
    final bad = parseAll(decode(jsonEncode({
      ..._node(_uri('w-http', 'h2')).emit(TemplateVars.empty).map,
      'uri': 'http://own.example/ip',
    })));
    expect(bad, hasLength(1));
    final r = await _build(_core115, extra: bad);
    _dump('build-115-dropped', r.config);
    final text = jsonEncode(r.config);
    expect(text, isNot(contains('"w-http"')));
    expect(text, contains('"w-h2"'));
    expect(r.emitWarnings.where((w) => w.contains('w-http')), hasLength(1));
    final w = r.nodeBuildWarningsByEmittedTag['w-http']!.single
        as RegistryWarning;
    expect(w.code, 'masque_core_unsupported');
    expect(w.params['reason'], contains('uri'));
    // На 1.14 тот же узел работает.
    final old = await _build(_core114, extra: bad);
    expect(jsonEncode(old.config), contains('"w-http"'));
  });

  test('проба: на 1.15 новая форма ждёт туннель, на 1.14 — прежний конфиг',
      () {
    final nodes = [_node(_uri('w-h2', 'h2')), _node(_uri('w-auto', 'auto'))];
    final c115 = buildProbeConfig(nodes, coreVersion: _core115);
    _dump('probe-115', c115.configJson!);
    final j = jsonDecode(c115.configJson!) as Map<String, dynamic>;
    final eps = _list(j, 'endpoints');
    expect(eps.map((e) => e['type']), ['masque-client', 'masque-client']);
    expect(eps.every((e) => e['on_demand'] == true), isTrue);
    expect(eps.map((e) => e['tag']).toList(),
        [c115.tagByIndex[0], c115.tagByIndex[1]]);
    final c114 = buildProbeConfig(nodes, coreVersion: _core114);
    _dump('probe-114', c114.configJson!);
    expect(c114.configJson, isNot(contains('masque-client')));
    expect(c114.configJson, isNot(contains('on_demand')));
  });

  test('подпись узла: версия HTTP та же, что у старой формы', () async {
    for (final core in [_core114, _core115]) {
      final r = await _build(core);
      final parsed = ParsedConfig.parse(jsonEncode(r.config));
      expect(parsed['w-auto']?.transportLabel, 'auto', reason: core);
      expect(parsed['w-h2']?.transportLabel, 'h2', reason: core);
      expect(parsed['w-h3']?.transportLabel, 'h3', reason: core);
    }
  });
}
