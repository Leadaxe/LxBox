import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/direction.dart' show UrltestMode;
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/record_codec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/dns/dns_backup.dart';
import 'package:lxbox/services/lx_backup.dart';

// §438 — чтение LX Backup 1.0 (`lx_backup: 2`) вместе с 0.x одним слиянием.
// Корпус `v10_*` проверяет сквозные сценарии; здесь — развилки, которых
// корпус не касается: версии, тёзки папок, preset-серверы DNS, ось правил,
// секции совпавшего узла, виды записей без дома в модели LxBox.

String _file(Map<String, dynamic> body) => jsonEncode({
      'lx_backup': 2,
      'exported_by': {'app': 'launcher', 'version': 'test'},
      'exported_at': '2026-09-14T00:00:00Z',
      ...body,
    });

Map<String, dynamic> _server(String tag, String host, {Object? sections}) => {
      'kind': 'server',
      'tag': tag,
      'enabled': true,
      'body': {'type': 'trojan', 'server': host, 'server_port': 443, 'password': 'p'},
      'sections': ?sections,
    };

({List<ServerList> lists, List<CustomRule> rules}) _apply(
  List<ServerList> lists,
  LxBackupFile file,
) {
  final subs = mergeBackupSubscriptions(lists, file.subscriptions);
  final servers = mergeBackupServers(
    subs.lists,
    file.servers,
    folders: file.folders,
    sourceIds: subs.ids,
    addedSources: subs.added,
    sourceDetours: subs.detours,
  );
  return (
    lists: servers.lists,
    rules: renumberBackupAxis(file.rules),
  );
}

void main() {
  group('§438 версии формата', () {
    test('пишем 4 (§773), читаем 4, 3, 2 и legacy 1', () async {
      expect(kLxBackupVersion, kLxBackupFormatAtomic);
      final out = await buildLxBackup(lists: const [], rules: const [], vars: const {});
      expect((jsonDecode(out.json) as Map)['lx_backup'], 4);
      expect(parseLxBackup(_file({})).version, 2);
      expect(parseLxBackup(jsonEncode({'lx_backup': 3})).version, 3);
      expect(parseLxBackup(jsonEncode({'lx_backup': 4})).version, 4);
      expect(parseLxBackup(jsonEncode({'lx_backup': 1})).version, 1);
    });

    test('выше читаемого и формат 5 без requires — отказ', () {
      expect(() => parseLxBackup(jsonEncode({'lx_backup': 6})), throwsFormatException);
      expect(() => parseLxBackup(jsonEncode({'lx_backup': 5})), throwsFormatException);
      expect(() => parseLxBackup(jsonEncode({'lx_backup': 0})), throwsFormatException);
    });

    // §773 — режим авто-группы: в файле ≤ 3 `failover` = Hold, в 4 —
    // упорядоченный режим.
    test('режим failover читается по версии файла', () {
      UrltestMode modeOf(int v) => parseLxBackup(jsonEncode({
            'lx_backup': v,
            'directions': [
              {
                'tag': 'vpn-1',
                'auto': {'mode': 'failover'},
              },
            ],
          })).directions.single.auto!.mode;
      expect(modeOf(3), UrltestMode.hold);
      expect(modeOf(4), UrltestMode.failover);
    });

    test('ключи 0.12 в файле 1.0 — неизвестные', () {
      final file = parseLxBackup(_file({
        'servers': [
          {'uri': 'vless://u@h:443'},
        ],
      }));
      expect(file.servers, isEmpty);
      expect(file.warnings.map((w) => '${w.code} ${w.detail}'),
          contains('$kWarnUnknownField servers'));
    });
  });

  group('§438 папки: id, затем имя', () {
    Map<String, dynamic> folder(String id, String name, String host) => {
          'kind': 'folder',
          'id': id,
          'name': name,
          'nodes': [_server('n-$id', host)],
        };

    test('две тёзки файла в пустое состояние — две папки; повторный импорт не растёт', () {
      final raw = _file({
        'sources': [
          folder('FA', 'Folder 1', 'example-1.com'),
          folder('FB', 'Folder 1', 'example-2.com'),
        ],
      });
      final first = _apply(const [], parseLxBackup(raw));
      final folders = first.lists.whereType<FolderServers>().toList();
      expect(folders.map((f) => f.id), ['FA', 'FB']);
      expect(folders.map((f) => f.members.length), [1, 1],
          reason: 'вторая тёзка файла не дописывается в первую');

      final second = _apply(first.lists, parseLxBackup(raw));
      final again = second.lists.whereType<FolderServers>().toList();
      expect(again.map((f) => f.id), ['FA', 'FB']);
      expect(again.map((f) => f.members.length), [1, 1],
          reason: 'собственный экспорт не растит состояние');
    });

    test('совпавшая папка берёт настройки файла и держит свой id и имя', () {
      final local = FolderServers(
        id: 'local-id',
        name: 'Proton',
        enabled: false,
        tagPrefix: 'old',
        detourPolicy: DetourPolicy.defaults,
      );
      final out = _apply([local], parseLxBackup(_file({
        'sources': [
          {'kind': 'folder', 'id': 'file-id', 'name': 'Proton', 'enabled': true,
           'tag_policy': {'prefix': 'pr', 'postfix': '-x'}},
        ],
      })));
      final got = out.lists.single as FolderServers;
      expect(got.id, 'local-id');
      expect(got.name, 'Proton');
      expect(got.enabled, isTrue);
      expect(got.tagPrefix, 'pr');
    });

    test('папка 0.x по-прежнему по имени, настройки не трогает', () {
      final local = FolderServers(
        id: 'local-id',
        name: 'DE',
        enabled: false,
        tagPrefix: 'keep',
        detourPolicy: DetourPolicy.defaults,
      );
      final file = parseLxBackup(jsonEncode({
        'lx_backup': 1,
        'exported_by': {'app': 'launcher'},
        'servers': [
          {'uri': 'vless://u@h:443#a', 'folder': 'DE'},
        ],
      }));
      final got = _apply([local], file).lists.single as FolderServers;
      expect(got.enabled, isFalse);
      expect(got.tagPrefix, 'keep');
      expect(got.members, hasLength(1));
    });

    test('хоп в папку файла — пара с id папки здесь, чужой контейнер — как есть', () {
      final raw = _file({
        'sources': [
          {
            'kind': 'folder',
            'id': 'FILE',
            'name': 'EU',
            'tag_policy': {'prefix': 'eu'},
            'nodes': [_server('de', 'example-1.com')],
          },
          _server('jp', 'example-2.com'),
          {
            'kind': 'chain',
            'tag': 'c',
            'enabled': true,
            'body': {'type': 'chain'},
            'hops': [
              {'folder_id': 'FILE', 'tag': 'de'},
              {'tag': 'jp'},
              {'folder_id': 'NOWHERE', 'tag': 'ghost'},
            ],
          },
        ],
      });
      final file = parseLxBackup(raw);
      final subs = mergeBackupSubscriptions(const [], file.subscriptions);
      final servers =
          mergeBackupServers(subs.lists, file.servers, folders: file.folders);
      final folderId = servers.lists.whereType<FolderServers>().single.id;
      expect(servers.folderIds['FILE'], folderId);
      // NODE_LINK §7.2: folder_id — по карте контейнеров, тег сырой (префикс
      // папки в ссылку не входит); контейнера нет ни в файле, ни здесь —
      // ссылка ввозится как есть, её разбирает сборка.
      final expected = [
        NodeLink(folderId: folderId, tag: 'de'),
        const NodeLink(tag: 'jp'),
        const NodeLink(folderId: 'NOWHERE', tag: 'ghost'),
      ];
      expect(
          resolveBackupChainHops(file, servers.lists, servers.folderIds)
              .single
              .hops,
          expected);
      expect(
          resolveBackupChainHops(file, servers.lists, servers.folderIds,
                  linkOf: servers.linkOf)
              .single
              .hops,
          expected,
          reason: 'путь экрана бэкапа даёт те же ссылки');
    });
  });

  group('§439 ссылки файла: S1, S3 и подъём {tag} (NODE_LINK §7.3)', () {
    Map<String, dynamic> folder(String id, String prefix, List<Object> nodes) => {
          'kind': 'folder',
          'id': id,
          'name': id,
          'enabled': true,
          'tag_policy': {'prefix': prefix},
          'nodes': nodes,
        };

    ({List<ServerList> lists, List<List<NodeLink>> hops, LxBackupFile file})
        import(Map<String, dynamic> body) {
      final file = parseLxBackup(_file(body));
      final subs = mergeBackupSubscriptions(const [], file.subscriptions);
      final servers = mergeBackupServers(subs.lists, file.servers,
          folders: file.folders,
          sourceIds: subs.ids,
          addedSources: subs.added,
          sourceDetours: subs.detours,
          rootNames: {'vpn-1'});
      return (
        lists: servers.lists,
        hops: [
          for (final c in resolveBackupChainHops(
              file, servers.lists, servers.folderIds,
              linkOf: servers.linkOf))
            c.hops,
        ],
        file: file,
      );
    }

    String idOf(List<ServerList> lists, String name) =>
        lists.whereType<FolderServers>().singleWhere((f) => f.name == name).id;

    UserServer root(List<ServerList> lists, String name) =>
        lists.whereType<UserServer>().singleWhere((u) => u.name == name);

    test('{tag} с финальным тегом члена папки файла — пара, если кандидат один',
        () {
      final got = import({
        'sources': [
          folder('EU', 'EU ', [
            _server('de-1', 'example-1.com'),
            _server('de-2', 'example-2.com'),
          ]),
          {..._server('R', 'example-3.com'), 'detour': {'tag': 'EU de-1'}},
          {
            'kind': 'chain',
            'tag': 'c',
            'enabled': true,
            'body': {'type': 'chain'},
            'hops': [
              {'tag': 'EU de-2'},
              {'tag': 'vpn-1'},
            ],
          },
        ],
      });
      expect(got.file.warnings, isEmpty);
      final eu = idOf(got.lists, 'EU');
      expect(root(got.lists, 'R').detourPolicy.overrideDetour,
          NodeLink(folderId: eu, tag: 'de-1'));
      expect(got.hops.single,
          [NodeLink(folderId: eu, tag: 'de-2'), const NodeLink(tag: 'vpn-1')]);
    });

    test('{tag}, занятый корнем результата, и неоднозначный {tag} — как есть, '
        'без предупреждения', () {
      final got = import({
        'sources': [
          folder('A', 'X ', [_server('a', 'example-1.com')]),
          folder('B', 'X ', [_server('a', 'example-2.com')]),
          folder('C', 'Y ', [_server('b', 'example-4.com')]),
          _server('Y b', 'example-5.com'),
          {..._server('R1', 'example-6.com'), 'detour': {'tag': 'X a'}},
          {..._server('R2', 'example-7.com'), 'detour': {'tag': 'Y b'}},
        ],
      });
      expect(got.file.warnings, isEmpty);
      expect(root(got.lists, 'R1').detourPolicy.overrideDetour,
          const NodeLink(tag: 'X a'), reason: 'два кандидата');
      expect(root(got.lists, 'R2').detourPolicy.overrideDetour,
          const NodeLink(tag: 'Y b'), reason: 'корневой узел сильнее члена');
    });

    test('S1: {tag} соседа внутри папки носителя — пара', () {
      final got = import({
        'sources': [
          folder('EU', 'EU ', [
            _server('de-1', 'example-1.com'),
            {..._server('de-2', 'example-2.com'), 'detour': {'tag': 'de-1'}},
          ]),
        ],
      });
      final eu = got.lists.whereType<FolderServers>().single;
      expect(eu.members[1].detour, NodeLink(folderId: eu.id, tag: 'de-1'));
    });

    test('S3: пара с финальным тегом группы папки файла — сырой тег группы', () {
      final got = import({
        'sources': [
          folder('EU', 'EU ', [
            _server('de-1', 'example-1.com'),
            {
              'kind': 'auto',
              'tag': 'G',
              'enabled': true,
              'group': {
                'group_type': 'urltest',
                'members': [
                  {'folder_id': 'EU', 'tag': 'de-1'},
                ],
              },
            },
          ]),
          {
            'kind': 'chain',
            'tag': 'c',
            'enabled': true,
            'body': {'type': 'chain'},
            'hops': [
              {'tag': 'vpn-1'},
              {'folder_id': 'EU', 'tag': 'EU G'},
            ],
          },
        ],
      });
      final eu = idOf(got.lists, 'EU');
      expect(got.hops.single,
          [const NodeLink(tag: 'vpn-1'), NodeLink(folderId: eu, tag: 'G')]);
    });
  });

  group('§438 секции узла', () {
    Map<String, dynamic> sections(String name) => {
          'rules': [
            {'kind': 'inline', 'name': name, 'enabled': true, 'num': 945,
             'body': {'ip_cidr': ['100.64.0.0/10']}},
          ],
        };

    // §575 (контракт 1.1.85) — секции узла упразднены: импорт снимает поле
    // у записи любого вида, непустое — с предупреждением.
    test('у сервера и члена папки: поле снято с not_allowed, узел на месте; пустое — молча', () {
      final file = parseLxBackup(_file({
        'sources': [
          _server('ts', 'example-1.com', sections: sections('mine')),
          _server('bare', 'example-2.com', sections: <String, dynamic>{}),
          {
            'kind': 'folder',
            'id': 'F',
            'name': 'F',
            'nodes': [
              _server('member', 'example-3.com', sections: sections('m')),
            ],
          },
        ],
      }));
      final dropped =
          file.warnings.where((w) => w.code == kWarnSectionRecordDropped).toList();
      expect([for (final w in dropped) '${w.kind}:${w.reason}:${w.detail}'], [
        'server:not_allowed:ts: sections',
        'server:not_allowed:member: sections',
      ]);
      final out = _apply(const [], file);
      final solos = out.lists.whereType<UserServer>().toList();
      expect(solos.map((u) => u.name), ['ts', 'bare']);
      final folder = out.lists.whereType<FolderServers>().single;
      expect(folder.members, hasLength(1));

      // Совпавший по телу узел: файл с секциями его не меняет (поля у модели
      // нет — секции снимаются на чтении записи).
      final again = _apply(out.lists, parseLxBackup(_file({
        'sources': [_server('ts', 'example-1.com', sections: sections('file'))],
      })));
      expect(again.lists.whereType<UserServer>().first.name, 'ts');
    });

    test('секции у подписки — not_allowed; член папки chain — цепочка папки, auto — группа; unsupported с исходником — член', () {
      final file = parseLxBackup(_file({
        'sources': [
          {'kind': 'subscription', 'url': 'https://example-1.com/s', 'name': 'S',
           'sections': sections('x')},
          {
            'kind': 'folder',
            'id': 'F',
            'name': 'F',
            'nodes': [
              {'kind': 'chain', 'tag': 'via', 'enabled': true, 'hops': [{'tag': 'a'}]},
              {'kind': 'auto', 'tag': 'grp', 'enabled': true},
              {'kind': 'unsupported', 'tag': 'odd', 'enabled': true,
               'origin': {'kind': 'uri', 'raw': 'weird://thing'}, 'reason': 'no parser'},
            ],
          },
          {'kind': 'auto', 'tag': 'root-group', 'enabled': true},
        ],
      }));
      final dropped = file.warnings.where((w) => w.code == kWarnSectionRecordDropped).single;
      expect(dropped.reason, kSectionDropReasonNotAllowed);
      expect(dropped.kind, 'subscription');
      final kinds = file.warnings
          .where((w) => w.code == kWarnSourceKindUnsupported)
          .map((w) => w.kind)
          .toList();
      // §439 N2 — auto в папке ввозится группой; в корне sources[] у LxBox
      // группы нет (BACKUP.md §2). Цепочка папки ввозится цепочкой с
      // отметкой папки, как у лаунчера.
      expect(kinds, ['auto']);
      expect(file.chains.single.tag, 'via');
      expect(file.chains.single.folderId, 'F');
      final folder = _apply(const [], file).lists.whereType<FolderServers>().single;
      expect(folder.members.map((m) => m.node?.tag), ['grp', null]);
      expect(folder.members[0].node, isA<AutoSelectSpec>());
      final odd = folder.members[1];
      expect(odd.raw, 'weird://thing');
      expect(odd.node, isNull, reason: 'нечитаемый член виден в папке');
    });
  });

  group('§438 ось правил', () {
    test('номера файла держатся, порядок сохраняется, равные остаются равными', () {
      // Раскладка шаблона: голова 0, пресеты 950–990, зона 1000–1100,
      // перехватчики 1110+. Правило из UI после импорта встаёт в конец зоны,
      // пресет из шаблона — на свой номер, и оба оказываются там же, где до
      // импорта (§438, v2.23.2 номера сохранял).
      final file = parseLxBackup(jsonEncode({
        'lx_backup': 1,
        'exported_by': {'app': 'lxbox'},
        'rules': [
          {'kind': 'preset', 'name': 'ru-inside', 'ref': 'ru-inside', 'num': 1110},
          {'kind': 'inline', 'name': 'user-b', 'num': 1001, 'outbound': 'direct', 'match': {}},
          {'kind': 'preset', 'name': 'tp', 'ref': 'traffic-processing', 'num': 0},
          {'kind': 'inline', 'name': 'user-a', 'num': 1000, 'outbound': 'direct', 'match': {}},
          {'kind': 'inline', 'name': 'dup', 'num': 1000, 'outbound': 'direct', 'match': {}},
          {'kind': 'preset', 'name': 'private', 'ref': 'private-ip', 'num': 950},
        ],
      }));
      final rules = renumberBackupAxis(file.rules);
      expect([for (final r in rules) '${r.name}=${r.orderNum}'], [
        'tp=0',
        'private=950',
        'user-a=1000',
        'dup=1000',
        'user-b=1001',
        'ru-inside=1110',
      ]);
    });
  });

  group('§438 правила 1.0', () {
    test('method: drop и самостоятельный action — вид json телом целиком', () {
      final file = parseLxBackup(_file({
        'rules': [
          {'kind': 'inline', 'name': 'drop', 'enabled': true, 'num': 1,
           'body': {'domain': ['a'], 'action': 'reject', 'method': 'drop'}},
          {'kind': 'inline', 'name': 'sniff', 'enabled': true, 'num': 2,
           'body': {'action': 'sniff'}},
        ],
      }));
      expect(file.warnings, isEmpty);
      final drop = file.rules[0] as CustomRuleJson;
      expect(jsonDecode(drop.json), {'domain': ['a'], 'action': 'reject', 'method': 'drop'});
      expect(file.rules[1], isA<CustomRuleJson>());
    });

    // §757 — `rule_set` в теле (рукописные теги) и `process_name` (ключ
    // таблицы условий) читаются деревом; отбрасывается только вид `json`.
    test('rule_set в теле и process_name у srs — дерево; вид json — отброс', () {
      final file = parseLxBackup(_file({
        'rules': [
          {'kind': 'inline', 'name': 'rs', 'enabled': true,
           'body': {'rule_set': ['geo'], 'outbound': 'direct'}},
          {'kind': 'srs', 'name': 'srs', 'enabled': true, 'refs': ['https://x/a.srs'],
           'body': {'process_name': ['a'], 'outbound': 'direct'}},
          {'kind': 'json', 'name': 'legacy', 'enabled': true},
        ],
      }));
      expect(file.rules.map((r) => r.name), ['rs', 'srs']);
      expect(file.rules[0].flatLeaf!.ruleSet, ['geo']);
      expect(file.rules[1].allRefs, ['https://x/a.srs']);
      expect(file.rules[1].flatLeaf!.conditions['process_name'], ['a']);
      expect(file.warnings.map((w) => w.code).toSet(), {kWarnUnknownField});
      expect(file.warnings, hasLength(1));
    });

    test('цель вне известных — выключено; preset без имени зовётся ссылкой', () {
      final file = parseLxBackup(
        _file({
          'rules': [
            {'kind': 'inline', 'name': 'ghost', 'enabled': true,
             'body': {'domain': ['a'], 'outbound': 'vpn-9'}},
            {'kind': 'preset', 'ref': 'block_ads', 'enabled': true},
          ],
        }),
        knownOutbounds: {'proxy'},
      );
      expect(file.rules[0].enabled, isFalse);
      expect(file.warnings.single.code, kWarnUnknownOutbound);
      expect(file.rules[1].name, 'block_ads');
    });
  });

  group('§438 DNS', () {
    test('preset-серверы по ref, правила по телу, безымянное правило получает имя', () {
      final file = parseLxBackup(_file({
        'dns': {
          'default_domain_resolver': 'local',
          'servers': [
            {'kind': 'preset', 'ref': 'yandex_udp', 'enabled': true},
            {'kind': 'preset', 'ref': 'yandex_doh', 'enabled': true},
            {'kind': 'preset', 'ref': 'yandex_dot', 'enabled': false},
          ],
          'rules': [
            {'kind': 'user', 'enabled': true,
             'body': {'domain_suffix': ['.corp'], 'server': 'yandex_doh'}},
            {'kind': 'user', 'enabled': true,
             'body': {'domain_suffix': ['.corp'], 'server': 'yandex_udp'}},
          ],
        },
      }));
      expect(file.warnings, isEmpty);
      final warnings = <LxBackupWarning>[];
      final first = applyDnsBackup(
        incoming: file.dns!,
        servers: const [],
        rules: const [],
        dnsFinal: '',
        strategy: '',
        warnings: warnings,
      );
      expect(first.servers.map((e) => e.tag), ['yandex_udp', 'yandex_doh', 'yandex_dot'],
          reason: 'preset без тега не схлопывается в одну запись');
      expect(first.rules.map((e) => (e as DnsRuleInline).name), ['.corp', '.corp-2']);
      // §681: тег вне списка сбрасывается, норма 1.1.135 — `local` нет среди
      // серверов, сцена не передана → умолчание шаблона пустое.
      expect(first.defaultDomainResolver, '');
      expect(
          [for (final x in warnings) if (x.code == kWarnDnsResolverReset) x.detail],
          ['default_domain_resolver=local']);

      final again = applyDnsBackup(
        incoming: file.dns!,
        servers: first.servers,
        rules: first.rules,
        dnsFinal: first.dnsFinal,
        strategy: first.strategy,
      );
      expect(again.servers, hasLength(3));
      expect(again.rules, hasLength(2), reason: 'правило узнаётся по телу');
      expect(again.applied, 0);
    });
  });

  group('§438 файл 1.0 лаунчера', () {
    // `test/fixtures/lx_backup/launcher_v8_export10.json` — Export10 лаунчера
    // над его `core/state/testdata/v8_roundtrip.json` (без правок руками).
    test('импорт в пустое состояние: ожидаемые потери и только они', () {
      final template = jsonDecode(File('assets/wizard_template.json').readAsStringSync())
          as Map<String, dynamic>;
      final presets = (template['selectable_rules'] as List).cast<Map<String, dynamic>>();
      final file = parseLxBackup(
        File('test/fixtures/lx_backup/launcher_v8_export10.json').readAsStringSync(),
        knownPresets: {for (final p in presets) p['preset_id'] as String},
      );
      // §439 N2 — группа «быстрые» папки ввозится autogroup'ом, потерей не
      // называется.
      // Legacy `fold`/`fold_tag` (решение владельца 26.09.2026, контракт
      // 1.1.79) не читаются: чужие ключи с предупреждением.
      expect([for (final w in file.warnings) '${w.code} ${w.detail}'], [
        '$kWarnUnknownField sources[#2].fold',
        '$kWarnUnknownField sources[#2].fold_tag',
        // §575 — секции узла упразднены, поле снято.
        '$kWarnSectionRecordDropped 🇯🇵 Tokyo: sections',
        '$kWarnDnsEntrySkipped dns.servers: russian:yandex_udp',
        '$kWarnDnsEntrySkipped dns.rules: russian',
      ]);

      final state = _apply(const [], file);
      final kinds = [for (final l in state.lists) l.runtimeType.toString()];
      expect(kinds, ['UserServer', 'FolderServers', 'SubscriptionServers'],
          reason: 'порядок файла');
      final root = state.lists[0] as UserServer;
      expect(root.name, '🇯🇵 Tokyo');
      final sub = state.lists[2] as SubscriptionServers;
      expect(root.detourPolicy.overrideDetour,
          NodeLink(folderId: sub.id, tag: 'NL-1'),
          reason: 'ссылка на узел подписки — пара с сырым тегом (NODE_LINK §2.2)');
      final folder = state.lists[1] as FolderServers;
      expect(folder.tagPrefix, '[F]');
      expect(folder.members.first.raw, 'ss://Y2hhY2hh@de.example:8388#DE-1',
          reason: 'исходник члена едет как есть (что LxBox из него разберёт — дело парсера)');
      final group = folder.members[1].node as AutoSelectSpec;
      expect(group.tag, 'быстрые');
      expect((group.membership as ExplicitMembers).members,
          [NodeLink(folderId: folder.id, tag: 'DE-1')],
          reason: 'S1: член {tag} внутри папки — пара своей папки');
      expect(sub.tagPrefix, '[P]');
      expect(sub.updateIntervalHours, 6);
      expect(sub.disabledHashes.keys, ['DE-2']);

      final subs = mergeBackupSubscriptions(const [], file.subscriptions);
      final servers = mergeBackupServers(
        subs.lists,
        file.servers,
        folders: file.folders,
        sourceIds: subs.ids,
        addedSources: subs.added,
        sourceDetours: subs.detours,
      );
      expect(resolveBackupChainHops(file, servers.lists, servers.folderIds).single.hops,
          [const NodeLink(tag: '🇯🇵 Tokyo'), NodeLink(folderId: sub.id, tag: 'NL-1')]);
      expect(
        [for (final r in state.rules) '${r.kind.name}:${r.name}:${r.orderNum}'],
        ['preset:ru-direct:960', 'inline:X:1000', 'json:blocked:1005', 'srs:three sets:1010'],
      );
      expect(state.rules[3].outbound, kOutboundReject);
      expect(file.dns!.servers.map((s) => dnsServerToRecord(s)['kind']),
          ['template', 'user']);
      expect(file.dns!.servers.last, isA<DnsServerInline>());
    });
  });

  group('§438 кодек и канон тела', () {
    test('action кроме reject — незнакомый ключ; preset-сервер пишется ref', () {
      final read = ruleFromRecord({
        'kind': 'inline',
        'name': 'x',
        'body': {'action': 'hijack-dns'},
      });
      expect(read.unknownKeys, ['action']);
      final rec = dnsServerToRecord(dnsServerFromRecord({'kind': 'preset', 'ref': 'p'}).value!);
      expect(rec['ref'], 'p');
      expect(rec.containsKey('tag'), isFalse);
    });

    test('многострочный текст не режется по #', () {
      const a = '# comment A\n[Interface]\nPrivateKey = a\n';
      const b = '# comment A\n[Interface]\nPrivateKey = b\n';
      expect(canonicalNodeBody(a), isNot(canonicalNodeBody(b)));
      expect(canonicalNodeBody('vless://u@h:443#N'), 'vless://u@h:443');
    });

  });
}
