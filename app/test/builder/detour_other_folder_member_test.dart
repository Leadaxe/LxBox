import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';

import '../parser/engine_test_setup.dart';

// Задача 239 (update 11.12.2026) — detour на члена ДРУГОЙ папки (пара
// «id папки + сырой тег») собирается в финальный тег цели: у одиночного
// сервера, у члена папки и у общего detour папки. Выключенная папка-цель —
// detour снят, носитель остаётся (`detour_unavailable`).

const _core = '1.14.0-lx.27-rc.6';

void main() {
  setUpAll(loadEngineSections);

  test('одиночный сервер ходит через члена папки', () async {
    final r = await _build(
      soloDetour: const NodeLink(folderId: 'F2', tag: 'DE'),
    );
    expect(_byTag(r, 'S')?['detour'], '[W] DE');
  });

  test('член одной папки ходит через члена другой', () async {
    final r = await _build(
      memberDetour: const NodeLink(folderId: 'F2', tag: 'NL'),
    );
    expect(_byTag(r, 'A')?['detour'], '[W] NL');
    expect(_byTag(r, 'B')?.containsKey('detour'), isFalse);
  });

  test('общий detour папки — член другой папки', () async {
    final r = await _build(
      folderOverride: const NodeLink(folderId: 'F2', tag: 'DE'),
    );
    expect(_byTag(r, 'A')?['detour'], '[W] DE');
    expect(_byTag(r, 'B')?['detour'], '[W] DE');
  });

  test('папка-цель выключена — detour снят, носитель в конфиге', () async {
    final r = await _build(
      soloDetour: const NodeLink(folderId: 'F2', tag: 'DE'),
      targetEnabled: false,
    );
    final s = _byTag(r, 'S');
    expect(s, isNotNull);
    expect(s!.containsKey('detour'), isFalse);
    expect(_byTag(r, '[W] DE'), isNull);
  });

  test(
    'кольцо между одиночкой и папкой — циклического detour в конфиге нет',
    () async {
      // S → Work/DE, а общий detour Work → S: S → DE → S.
      final r = await _build(
        soloDetour: const NodeLink(folderId: 'F2', tag: 'DE'),
        targetOverride: const NodeLink(tag: 'S'),
      );
      final byTag = <String, Map<String, dynamic>>{
        for (final o in (r.config['outbounds'] as List))
          ((o as Map)['tag'] as String): o.cast<String, dynamic>(),
      };
      for (final start in byTag.keys) {
        final seen = <String>{};
        String? cur = start;
        while (cur != null && byTag.containsKey(cur)) {
          expect(seen.add(cur), isTrue, reason: 'кольцо detour через $cur');
          cur = byTag[cur]!['detour'] as String?;
        }
      }
    },
  );
}

Future<BuildResult> _build({
  NodeLink soloDetour = NodeLink.none,
  NodeLink memberDetour = NodeLink.none,
  NodeLink folderOverride = NodeLink.none,
  bool targetEnabled = true,
  NodeLink targetOverride = NodeLink.none,
}) => buildConfig(
  lists: [
    UserServer(
      id: 'root',
      name: 'root',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy(overrideDetour: soloDetour),
      origin: UserSource.paste,
      nodes: [parseUri(_uri(10, 'S'))!],
    ),
    FolderServers(
      id: 'F1',
      name: 'Home',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy(overrideDetour: folderOverride),
      members: [
        FolderMember(raw: _uri(20, 'A'), detour: memberDetour),
        FolderMember(raw: _uri(21, 'B')),
      ],
    ),
    FolderServers(
      id: 'F2',
      name: 'Work',
      enabled: targetEnabled,
      tagPrefix: '[W]',
      detourPolicy: DetourPolicy.defaults,
      members: [
        for (final (i, t) in ['DE', 'NL'].indexed)
          FolderMember(raw: _uri(i, t)),
      ],
    ),
  ],
  template: _template(),
  settings: BuildSettings(
    directions: const [Direction(tag: 'vpn-1', label: 'VPN')],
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
