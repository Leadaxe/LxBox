import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/models/codec/link_group_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/lx_backup.dart';

import '../contract_paths.dart';
import '../parser/engine_test_setup.dart';

// Корпус `node_build` (контракт 1.1.262): записи `sources[]` → узлы конфига под
// ядро цели и коды отчёта сборки. Тот же корпус гоняет лаунчер
// (`core/contract_node_build_test.go`).

/// Исходы, о которых сборка L×Box говорит строкой отчёта, а не кодом.
const _linesOnly = {
  'source_detour_cycle',
  'chain_detour_ring_detour',
  'masque_core_unsupported',
};

/// Кейсы, к L×Box неприменимые: сервер типа `direct` / `block` он не заводит
/// (разбор такого узла не даёт), а выход, приехавший иначе, граф узнаёт по типу.
const _notApplicable = {
  'handshake_target_direction_own_direct': 'своих узлов типа direct нет',
  'handshake_target_direction_own_block': 'своих узлов типа block нет',
  // Своя группа у L×Box всегда автовыбор: Direct в ней взял бы автомат, узел
  // выпадает. Direct в Направлении — `handshake_detour_build_test`.
  'handshake_target_direction_direct_default':
      'ручной группы из ссылок нет, она автовыбор',
  'handshake_target_direction_direct_nested':
      'ручной группы из ссылок нет, она автовыбор',
};

void main() {
  setUpAll(loadEngineSections);

  final dir = Directory('$kVendorRoot/corpus/node_build');
  if (!dir.existsSync()) {
    test('корпус node_build', () {}, skip: 'нет в app/contract');
    return;
  }
  final cases = [
    for (final f in dir.listSync().whereType<File>())
      if (f.path.endsWith('.sources.json'))
        f.path.substring(0, f.path.length - '.sources.json'.length),
  ]..sort();
  test('корпус не пуст', () => expect(cases, isNotEmpty));

  for (final path in cases) {
    final name = path.split('/').last;
    test(name, skip: _notApplicable[name], () async {
      Map<String, dynamic> read(String suffix) =>
          jsonDecode(File('$path$suffix').readAsStringSync())
              as Map<String, dynamic>;
      final input = read('.sources.json');
      final want = read('.expected.json');
      final file = parseLxBackup(
          jsonEncode({
        'lx_backup': 4,
        'sources': input['sources'],
        'directions': input['directions'] ?? const [],
      }));
      expect(file.warnings, isEmpty);
      final servers = mergeBackupServers(const [], file.servers,
          folders: file.folders);
      final r = await buildConfig(
        lists: servers.lists,
        template: _template,
        settings: BuildSettings(
          directions: [
            const Direction(tag: 'vpn-1', label: 'VPN'),
            ...file.directions,
          ],
          chains: resolveBackupChainHops(
              file, servers.lists, servers.folderIds),
          linkGroups: [
            for (final s in input['sources'] as List)
              if (s is Map && s['kind'] == 'auto')
                linkGroupFromRecord(s.cast<String, dynamic>()).value!,
          ],
          coreVersion: input['core'] as String,
        ),
      );
      final nodes = {
        for (final k in const ['outbounds', 'endpoints'])
          for (final e in r.config[k] as List? ?? const [])
            (e as Map)['tag'] as String: e,
      };
      (want['nodes'] as Map).forEach((tag, keys) {
        final got = nodes[tag];
        expect(got, isNotNull, reason: 'нет узла $tag');
        for (final link in const ['detour', 'handshake_detour']) {
          if (!(keys as Map).containsKey(link)) {
            expect(got!.containsKey(link), isFalse, reason: '$tag: $link');
          }
        }
        (keys as Map).forEach((k, v) {
          // Группу из ссылок L×Box пишет своим видом — состав тот же.
          if (k == 'type' && v == 'selector') return;
          // `default` есть только у селектора, а она у L×Box автовыбор.
          if (k == 'default' && got!['type'] == 'urltest') return;
          expect(got![k], v, reason: '$tag: $k');
        });
      });
      for (final tag in want['left_out'] as List) {
        expect(nodes.containsKey(tag), isFalse, reason: '$tag в конфиге');
      }
      final report = [
        for (final c in want['report'] as List)
          if (!_linesOnly.contains((c as Map)['code'])) c,
      ];
      expect(r.buildCodes.map((w) => w.code).toList()..sort(),
          [for (final c in report) c['code'] as String]..sort());
      for (final c in report) {
        final params = (c['params'] as Map?) ?? const {};
        expect(
            r.buildCodes.where((w) =>
                w.code == c['code'] &&
                params.entries.every((p) => w.params[p.key] == p.value)),
            isNotEmpty,
            reason: '$c в ${r.buildCodes}');
      }
    });
  }
}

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
