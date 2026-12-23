// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/builder/node_link_pool.dart';
import 'package:lxbox/services/link_groups/link_group_graph.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/lx_backup_import.dart';
import 'package:lxbox/services/probe/probe_detour.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/node_budget.dart';
import 'package:lxbox/widgets/detour_target_picker.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

/// §245 — три режима «Add detour» у подписки и папки: что в конфиге, как
/// режим хранится и едет бэкапом, что видят остальные читатели политики.
VlessSpec _node(String tag, {NodeSpec? chained}) => VlessSpec(
      id: tag,
      tag: tag,
      label: tag,
      server: '${tag.toLowerCase()}.example.com',
      port: 443,
      rawSource: '',
      uuid: '00000000-0000-0000-0000-000000000000',
      chained: chained,
    );

const _mineLink = NodeLink(tag: 'Mine');

UserServer _solo(String tag,
        {bool enabled = true, NodeLink detour = NodeLink.none}) =>
    UserServer(
      id: 'srv-$tag',
      name: '',
      enabled: enabled,
      tagPrefix: '',
      detourPolicy: DetourPolicy(overrideDetour: detour),
      nodes: [_node(tag)],
    );

/// `Chained` идёт через промежуточный провайдера, `Bare` — нет.
SubscriptionServers _sub(DetourPolicy policy,
        {List<NodeSpec> extra = const []}) =>
    SubscriptionServers(
      id: 'sub-1',
      name: 'Sub',
      enabled: true,
      tagPrefix: '',
      detourPolicy: policy,
      url: 'https://example.com/sub',
      nodes: [
        _node('Chained', chained: _node('Provider')),
        _node('Bare'),
        ...extra,
      ],
    );

/// То же, и `Personal` — член, которому человек задал Detour server.
FolderServers _folder(DetourPolicy policy) => FolderServers(
      id: 'fold-1',
      name: 'Fold',
      enabled: true,
      tagPrefix: '',
      detourPolicy: policy,
      members: [
        FolderMember(raw: '', node: _node('Chained', chained: _node('Provider'))),
        FolderMember(raw: '', node: _node('Bare')),
        FolderMember(
            raw: '', node: _node('Personal'), detour: const NodeLink(tag: 'Own')),
        FolderMember(
            raw: '',
            node: _node('Both', chained: _node('Provider2')),
            detour: const NodeLink(tag: 'Own')),
      ],
    );

DetourPolicy _mode(DetourChainMode? mode, {NodeLink link = _mineLink}) =>
    mode == null
        ? DetourPolicy.defaults
        : DetourPolicy(overrideDetour: link, chainMode: mode);

final _template = WizardTemplate(
  groupTemplates: GroupTemplates(
    direction: DirectionTemplate(include: const ['direct', 'auto'], options: const {}),
    auto: AutoTemplate(options: const {'url': 'https://x', 'interval': '30s'}),
    defaultDirections: [
      DefaultDirection(tag: 'vpn-1', label: 'vpn-1', defaultEnabled: true),
    ],
  ),
  vars: const [],
  varSections: const [],
  config: const {
    'outbounds': [
      {'tag': 'direct-out', 'type': 'direct'},
    ],
    'route': {'rules': <Object>[]},
  },
  selectableRules: const [],
  dnsOptions: const {},
  pingOptions: const {},
  speedTestOptions: const {},
);

/// Путь трафика до каждого узла по собранному конфигу, от телефона.
/// Узла в конфиге нет — ключа нет.
Future<Map<String, String>> _paths(List<ServerList> lists) async {
  final r = await buildConfig(
    lists: lists,
    template: _template,
    settings: const BuildSettings(
      userVars: {'clash_api': '127.0.0.1:9090'},
      enabledGroups: {'vpn-1', kAutoOutboundTag},
    ),
  );
  expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
  final detourOf = {
    for (final o in (r.config['outbounds'] as List).cast<Map<String, dynamic>>())
      o['tag'] as String: o['detour'] as String?,
  };
  return {
    for (final tag in detourOf.keys)
      tag: () {
        final hops = <String>[];
        for (String? t = tag; t != null; t = detourOf[t]) {
          hops.insert(0, t);
          expect(hops.length, lessThan(10), reason: 'кольцо у $tag');
        }
        return hops.join(' > ');
      }(),
  };
}

T _roundTrip<T extends ServerList>(T l) =>
    sourceFromRecord(jsonDecode(jsonEncode(sourceToRecord(l)))
            as Map<String, dynamic>)
        .value! as T;

void main() {
  setUpAll(loadEngineSections);

  group('путь трафика', () {
    // Режим → путь узла с промежуточным провайдера и узла без него.
    const table = <DetourChainMode?, (String, String)>{
      null: ('Provider > Chained', 'Bare'),
      DetourChainMode.replace: ('Mine > Chained', 'Mine > Bare'),
      DetourChainMode.append: ('Mine > Provider > Chained', 'Mine > Bare'),
      DetourChainMode.onlyMissing: ('Provider > Chained', 'Mine > Bare'),
    };
    for (final MapEntry(key: mode, value: (chained, bare)) in table.entries) {
      final name = mode?.name ?? 'use';
      test('подписка, $name', () async {
        final p = await _paths([_sub(_mode(mode)), _solo('Mine')]);
        expect(p['Chained'], chained);
        expect(p['Bare'], bare);
      });

      test('папка, $name', () async {
        final p =
            await _paths([_folder(_mode(mode)), _solo('Mine'), _solo('Own')]);
        expect(p['Chained'], chained);
        expect(p['Bare'], bare);
        // Свой Detour server уступает только Replace existing.
        final replaced = mode == DetourChainMode.replace;
        expect(p['Personal'], replaced ? 'Mine > Personal' : 'Own > Personal');
        expect(p['Both'], replaced ? 'Mine > Both' : 'Own > Provider2 > Both');
      });
    }

    test('Don\'t use: ссылка и режим не действуют', () async {
      for (final list in <ServerList>[
        _sub(const DetourPolicy(
            useDetourServers: false,
            overrideDetour: _mineLink,
            chainMode: DetourChainMode.onlyMissing)),
        _folder(const DetourPolicy(
            useDetourServers: false,
            overrideDetour: _mineLink,
            chainMode: DetourChainMode.onlyMissing)),
      ]) {
        final p = await _paths([list, _solo('Mine'), _solo('Own')]);
        expect(p['Chained'], 'Chained');
        expect(p['Bare'], 'Bare');
      }
    });
  });

  group('onlyMissing как Add to all', () {
    for (final mode in [DetourChainMode.append, DetourChainMode.onlyMissing]) {
      final chained = mode == DetourChainMode.append
          ? 'Mine > Provider > Chained'
          : 'Provider > Chained';

      test('${mode.name}: группа провайдера', () async {
        final p = await _paths([
          _sub(_mode(mode), extra: [
            AutoSelectSpec(id: 'g', tag: 'Group', label: 'Group'),
          ]),
          _solo('Mine'),
        ]);
        expect(p['Group'], 'Group');
        expect(p['Chained'], chained);
        expect(p['Bare'], 'Mine > Bare');
      });

      test('${mode.name}: выбранный сервер выключен или удалён', () async {
        for (final rest in <List<ServerList>>[
          [_solo('Mine', enabled: false)],
          [],
        ]) {
          final p = await _paths([_sub(_mode(mode)), ...rest]);
          expect(p['Chained'], 'Provider > Chained');
          expect(p['Bare'], 'Bare', reason: 'detour снят, узел остался');
        }
      });

      test('${mode.name}: выбран член этой же папки', () async {
        const target = NodeLink(folderId: 'fold-1', tag: 'Personal');
        final p = await _paths([
          _folder(_mode(mode, link: target)),
          _solo('Own'),
        ]);
        expect(p['Personal'], 'Own > Personal', reason: 'не сам через себя');
        expect(p['Bare'], 'Own > Personal > Bare');
      });

      test('${mode.name}: кольцо роняет только его участников', () async {
        // Mine идёт через Bare, а Bare — через Mine.
        final p = await _paths([
          _sub(_mode(mode)),
          _solo('Mine', detour: const NodeLink(folderId: 'sub-1', tag: 'Bare')),
        ]);
        expect(p.containsKey('Bare'), isFalse);
        expect(p.containsKey('Mine'), isFalse);
        expect(p['Chained'], 'Provider > Chained');
      });
    }
  });

  group('хранение', () {
    test('прежние режимы пишутся прежней записью', () {
      Map<String, dynamic> flags(DetourChainMode m) =>
          sourceToRecord(_sub(_mode(m, link: NodeLink.none)
              .copyWith(registerDetourServers: true)))['detour_policy']
              as Map<String, dynamic>;
      for (final m in [DetourChainMode.append, DetourChainMode.replace]) {
        expect(flags(m), {
          'register_detour_servers': true,
          'register_detour_in_auto': false,
          'use_detour_servers': true,
          'replace_detour_chain': m == DetourChainMode.replace,
        });
      }
      // Прежняя версия второго ключа не знает и видит Add to all.
      expect(flags(DetourChainMode.onlyMissing), {
        'register_detour_servers': true,
        'register_detour_in_auto': false,
        'use_detour_servers': true,
        'replace_detour_chain': false,
        'detour_only_missing': true,
      });
    });

    test('старый файл читается как раньше', () {
      DetourChainMode read(Map<String, dynamic> flags) => sourceFromRecord({
            'kind': 'subscription',
            'id': 's',
            'url': 'https://example.com/s',
            'detour': {'tag': 'Mine'},
            'detour_policy': flags,
          }).value!.detourPolicy.chainMode;
      expect(read({}), DetourChainMode.append);
      expect(read({'replace_detour_chain': false}), DetourChainMode.append);
      expect(read({'replace_detour_chain': true}), DetourChainMode.replace);
    });

    test('запись хранилища туда и обратно, без неизвестных полей', () {
      for (final m in DetourChainMode.values) {
        expect(_roundTrip(_sub(_mode(m))).detourPolicy, _mode(m));
        expect(_roundTrip(_folder(_mode(m))).detourPolicy, _mode(m));
      }
    });
  });

  group('LX Backup', () {
    Future<String> export(List<ServerList> lists) async =>
        (await buildLxBackup(lists: lists, rules: const [], vars: const {})).json;

    List<ServerList> import(String raw, [List<ServerList> local = const []]) {
      final plan = planLxBackupImport(raw, LxImportReceiver(lists: local));
      expect(plan.file.warnings, isEmpty);
      return plan.lists;
    }

    DetourChainMode modeOf<T extends ServerList>(List<ServerList> l) =>
        l.whereType<T>().single.detourPolicy.chainMode;

    for (final m in DetourChainMode.values) {
      test('${m.name}: на чистый телефон и слиянием со своим', () async {
        // Политика из одних умолчаний в файл не пишется и чужой не сбрасывает
        // (тест ниже) — поэтому с ней едет и другой включённый флаг.
        final policy = _mode(m).copyWith(registerDetourServers: true);
        final raw = await export([_sub(policy), _folder(policy), _solo('Mine')]);
        for (final local in DetourChainMode.values) {
          for (final got in [
            import(raw),
            import(raw, [_sub(_mode(local)), _folder(_mode(local)), _solo('Mine')]),
          ]) {
            expect(modeOf<SubscriptionServers>(got), m);
            expect(modeOf<FolderServers>(got), m);
          }
        }
      });
    }

    test('файл без detour_policy свой режим не сбрасывает', () async {
      final doc = jsonDecode(await export([_sub(_mode(null)), _folder(_mode(null))]))
          as Map<String, dynamic>;
      for (final s in (doc['sources'] as List).cast<Map<String, dynamic>>()) {
        s.remove('detour_policy');
      }
      final got = import(jsonEncode(doc), [
        _sub(_mode(DetourChainMode.onlyMissing)),
        _folder(_mode(DetourChainMode.onlyMissing)),
      ]);
      expect(modeOf<SubscriptionServers>(got), DetourChainMode.onlyMissing);
      expect(modeOf<FolderServers>(got), DetourChainMode.onlyMissing);
    });
  });

  group('читатели политики', () {
    const missing = DetourChainMode.onlyMissing;

    test('защита от обрезки по бюджету узлов: выбранный сервер защищён', () {
      for (final m in DetourChainMode.values) {
        final p = collectProtectedNodeTags(
          directions: const [],
          chains: const [],
          rules: const [],
          sources: [
            _sub(_mode(m, link: const NodeLink(folderId: 'other', tag: 'X'))),
          ],
        );
        expect(p.rawBySource['other'], {'X'}, reason: m.name);
      }
    });

    test('граф связей: ребро только у узлов, которые идут через выбранный', () {
      List<String> through(ServerList l) {
        final lists = [l, _solo('Mine'), _solo('Own')];
        final g = linkGroupGraph(
            lists: lists,
            groups: const <LinkGroup>[],
            pool: computeNodeLinkPool(lists));
        return [
          for (final e in g.entries)
            if (e.value.contains('Mine')) e.key,
        ];
      }

      expect(through(_sub(_mode(DetourChainMode.append))), ['Chained', 'Bare']);
      expect(
          through(_folder(_mode(DetourChainMode.append))), ['Chained', 'Bare'],
          reason: 'член со своим Detour server через выбранный не идёт');
      expect(through(_sub(_mode(missing))), ['Bare']);
      expect(through(_folder(_mode(missing))), ['Bare']);
    });

    test('Add to all в папке: «leads back here» у группы — только настоящее '
        'кольцо', () {
      final folder = _folder(_mode(DetourChainMode.append,
          link: const NodeLink(tag: 'Group')));
      final lists = [folder, _solo('Own')];
      final g = linkGroupGraph(lists: lists, pool: computeNodeLinkPool(lists));
      expect(linkLeadsBack(['Personal'], 'Group', g), isFalse);
      expect(linkLeadsBack(['Bare'], 'Group', g), isTrue);
      expect(linkLeadsBack(['Chained'], 'Group', g), isTrue);

      // Свой Detour server сам ведёт в группу — кольцо настоящее.
      final ring = [folder, _solo('Own', detour: const NodeLink(tag: 'Group'))];
      final r = linkGroupGraph(lists: ring, pool: computeNodeLinkPool(ring));
      expect(linkLeadsBack(['Personal'], 'Group', r), isTrue);
    });

    test('выбор detour: кольцо только через узлы, которые идут через выбранный',
        () {
      bool loops(DetourChainMode m, String tag, {required bool folder}) =>
          detourNodeLoopCheck(
            holder: const [_mineLink],
            lists: [
              folder ? _folder(_mode(m)) : _sub(_mode(m)),
              _solo('Mine'),
              _solo('Own'),
            ],
          )(NodeLink(folderId: folder ? 'fold-1' : 'sub-1', tag: tag));

      for (final folder in [true, false]) {
        expect(loops(DetourChainMode.append, 'Chained', folder: folder), isTrue);
        expect(loops(missing, 'Chained', folder: folder), isFalse);
        expect(loops(missing, 'Bare', folder: folder), isTrue);
      }
      expect(loops(missing, 'Personal', folder: true), isFalse);
    });

    test('тест серверов: через выбранный — только узлы без промежуточного', () {
      final mine = _solo('Mine');
      final own = _solo('Own');
      final sub = _sub(_mode(missing));
      final plan = probeDetourPlanOf(sub, [sub, mine, own]);
      expect(plan.at(0).kind, ProbeDetourKind.none);
      expect(plan.at(1).targetLabel, 'Mine');

      final folder = _folder(_mode(missing));
      final fp = probeDetourPlanOf(folder, [folder, mine, own]);
      expect(fp.at(0).kind, ProbeDetourKind.none);
      expect([for (var i = 1; i < 4; i++) fp.at(i).targetLabel],
          ['Mine', 'Own', 'Own']);

      // Цель с родной цепочкой ссылку своей папки не получает — она учтена.
      final via = _sub(DetourPolicy(
          overrideDetour: const NodeLink(folderId: 'fold-1', tag: 'Chained')));
      expect(probeDetourPlanOf(via, [via, folder, mine, own]).at(1).kind,
          ProbeDetourKind.applied);
    });

    test('копия папки сохраняет режим', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final tmp = await Directory.systemTemp.createTemp('detour_modes_');
      PathProviderPlatform.instance = _FakePathProvider(tmp.path);
      SettingsStorage.resetCacheForTesting();
      addTearDown(() async {
        SettingsStorage.resetCacheForTesting();
        await tmp.delete(recursive: true);
      });
      final c = SubscriptionController()
        ..debugSetEntries([SubscriptionEntry(list: _folder(_mode(missing)))]);
      final at = await c.duplicateFolderAt(0, 'Copy');
      expect(c.entries[at!].list.detourPolicy, _mode(missing));
    });
  });
}
