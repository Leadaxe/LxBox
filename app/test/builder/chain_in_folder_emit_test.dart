import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';

import '../parser/engine_test_setup.dart';

// Цепочка в папке на сборке: имя без префикса папки, общий detour папки её
// не касается, выключенная папка выключает и её, ссылка лаунчера парой
// `{id папки, тег}` находит её.

const _core = '1.14.0-lx.27-rc.6';

void main() {
  setUpAll(loadEngineSections);

  test('цепочка папки эмитится под своим тегом, без префикса папки', () async {
    final r = await _build(folderEnabled: true, chains: [
      const SourceChain(
          tag: 'via-de',
          folderId: 'F1',
          hops: [
            NodeLink(folderId: 'F1', tag: 'DE'),
            NodeLink(folderId: 'F1', tag: 'NL'),
          ]),
    ]);
    final chain = _byTag(r, 'via-de');
    expect(chain, isNotNull);
    expect(chain!['outbounds'], ['[W] DE', '[W] NL']);
    expect(chain.containsKey('detour'), isFalse);
  });

  test('выключенная папка — её цепочка не эмитится', () async {
    final r = await _build(folderEnabled: false, chains: [
      const SourceChain(
          tag: 'via-de',
          folderId: 'F1',
          hops: [NodeLink(tag: kDirectOutboundTag), NodeLink(tag: 'X')]),
    ], rootTags: ['X']);
    expect(_byTag(r, 'via-de'), isNull);
    // Контроль: та же цепочка во включённой папке собирается.
    final on = await _build(folderEnabled: true, chains: [
      const SourceChain(
          tag: 'via-de',
          folderId: 'F1',
          hops: [NodeLink(tag: kDirectOutboundTag), NodeLink(tag: 'X')]),
    ], rootTags: ['X']);
    expect(_byTag(on, 'via-de'), isNotNull);
  });

  test('ссылка парой {папка, тег} на цепочку папки разрешается', () async {
    final r = await _build(folderEnabled: true, chains: [
      const SourceChain(
          tag: 'inner',
          folderId: 'F1',
          hops: [
            NodeLink(folderId: 'F1', tag: 'DE'),
            NodeLink(folderId: 'F1', tag: 'NL'),
          ]),
      const SourceChain(tag: 'outer', hops: [
        NodeLink(folderId: 'F1', tag: 'inner'),
        NodeLink(tag: 'X'),
      ]),
    ], rootTags: ['X']);
    expect(_byTag(r, 'outer')?['outbounds'], ['inner', 'X']);
  });
}

Future<BuildResult> _build({
  required bool folderEnabled,
  required List<SourceChain> chains,
  List<String> rootTags = const [],
}) =>
    buildConfig(
      lists: [
        FolderServers(
          id: 'F1',
          name: 'Work',
          enabled: folderEnabled,
          tagPrefix: '[W]',
          detourPolicy: DetourPolicy.defaults,
          members: [
            for (final (i, t) in ['DE', 'NL'].indexed)
              FolderMember(raw: _uri(i, t)),
          ],
        ),
        UserServer(
          id: 'root',
          name: 'root',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          origin: UserSource.paste,
          nodes: [
            for (final (i, t) in rootTags.indexed) parseUri(_uri(10 + i, t))!,
          ],
        ),
      ],
      template: _template(),
      settings: BuildSettings(
        directions: const [Direction(tag: 'vpn-1', label: 'VPN')],
        chains: chains,
        coreVersion: _core,
      ),
    );

String _uri(int i, String tag) =>
    'vless://u$i@h$i.example:443?type=ws&security=tls#${Uri.encodeComponent(tag)}';

Map<String, dynamic>? _byTag(BuildResult r, String tag) {
  for (final o in (r.config['outbounds'] as List)) {
    final m = (o as Map).cast<String, dynamic>();
    if (m['tag'] == tag) return m;
  }
  return null;
}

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
