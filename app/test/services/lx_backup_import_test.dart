import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/config/consts.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/lx_backup_import.dart';
import 'package:lxbox/services/record_vars.dart';
import 'package:lxbox/services/node_link_address.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';

import '../storage_migration/golden_harness.dart';

import '../parser/engine_test_setup.dart';

// D-117 — импорт в пустое воспроизводит файл.
//
// BACKUP.md §3: известные цели импорта — один список после слияния (цели и
// Направления файла, их `-auto`, цепочки, корневые узлы, служебные теги
// шаблона приёмника). BACKUP.md §9 п. 7: несортируемый пресет встаёт на номер
// шаблона приёмника, откуда бы номер ни приехал.

/// Файл 1.0 со всеми видами целей, которые приезжают этим же файлом.
String _fileWithOwnTargets({
  List<Map<String, dynamic>> rules = const [],
  String? routeFinal,
}) =>
    jsonEncode({
      'lx_backup': 2,
      'exported_by': {'app': 'launcher', 'version': '1.6.0'},
      'exported_at': '2026-09-15T00:00:00Z',
      'sources': [
        {
          'kind': 'server',
          'id': '01SRVD117000000000000000000',
          'tag': 'relay-root',
          'enabled': true,
          'body': {
            'type': 'trojan',
            'server': 'example-4.com',
            'server_port': 443,
            'password': 'testpass404',
          },
        },
        {
          'kind': 'chain',
          'id': '01CHND117000000000000000000',
          'tag': 'via-relay',
          'enabled': true,
          'body': {'type': 'chain', 'idle_timeout': '0s'},
          'hops': [
            {'tag': 'relay-root'},
          ],
        },
      ],
      'directions': [
        {
          'tag': 'ru-exit',
          'filter': 'ru',
          'auto': {'url': 'http://cp.example-1.com/generate_204'},
        },
        {
          'tag': 'streaming',
          'filter': 'nl',
          'include': ['ru-exit'],
        },
      ],
      'rules': rules,
      if (routeFinal != null) 'route': {'final': routeFinal},
    });

Map<String, dynamic> _rule(String name, String outbound, int num) => {
      'kind': 'inline',
      'name': name,
      'enabled': true,
      'num': num,
      'body': {
        'domain_suffix': ['$name.example-1.com'],
        'outbound': outbound,
      },
    };

final _targetRules = [
  _rule('to-direction', 'ru-exit', 1000),
  _rule('to-chain', 'via-relay', 1001),
  _rule('to-direct-out', kDirectOutboundTag, 1002),
  _rule('to-vpn-1-auto', 'vpn-1-auto', 1003),
  _rule('to-direction-auto', 'ru-exit-auto', 1004),
  _rule('to-root-node', 'relay-root', 1005),
  _rule('to-ghost', 'ghost', 1006),
];

Map<String, bool> _enabledByName(List<CustomRule> rules) =>
    {for (final r in rules) r.name: r.enabled};

const _expectedEnabled = {
  'to-direction': true,
  'to-chain': true,
  'to-direct-out': true,
  'to-vpn-1-auto': true,
  'to-direction-auto': true,
  'to-root-node': true,
  'to-ghost': false,
};

void main() {
  // §480 — разбор исполняет секции реестра; без них конвейера нет вовсе
  // (критерий 7 спеки 480).
  setUpAll(loadEngineSections);

  TestWidgetsFlutterBinding.ensureInitialized();

  late WizardTemplate template;
  setUpAll(() async {
    LocaleController.I.setting = 'en';
    template = await TemplateLoader.load();
  });
  tearDownAll(() {
    TemplateLoader.invalidate();
    LocaleController.I.setting = 'system';
  });

  group('D-117 известные цели: план импорта', () {
    test('служебные теги шаблона — outbound\'ы config и magic_nodes', () {
      expect(templateSystemTags(template),
          containsAll([kDirectOutboundTag, kBlockOutboundTag]));
    });

    test('пустой приёмник с шаблоном: цели, приехавшие файлом, и служебные '
        'теги не выключают правила; route.final на цель файла применён; '
        'include на Направление файла цел', () {
      // vpn-1 приёмника с автовыбором: так его сидит шаблон.
      final receiver = LxImportReceiver(
        directions: [
          Direction(
            tag: 'vpn-1',
            label: 'VPN 1',
            enabled: true,
            auto: const DirectionAuto(),
          ),
        ],
        systemTags: templateSystemTags(template),
        selectableRules: template.selectableRules,
      );
      final plan = planLxBackupImport(
        _fileWithOwnTargets(rules: _targetRules, routeFinal: 'ru-exit'),
        receiver,
      );

      expect(_enabledByName(plan.rules), _expectedEnabled);
      expect(
          [for (final w in plan.file.warnings) '${w.code} ${w.detail}'],
          ['$kWarnUnknownOutbound to-ghost → ghost'],
          reason: 'единственная неизвестная цель — ghost');
      expect(plan.file.routeFinal, 'ru-exit');
      expect(plan.knownTargets,
          containsAll(['ru-exit', 'ru-exit-auto', 'via-relay', 'relay-root',
            'vpn-1', 'vpn-1-auto', kDirectOutboundTag, kBlockOutboundTag]));
      final streaming =
          plan.directions.singleWhere((d) => d.tag == 'streaming');
      expect(streaming.include, ['ru-exit']);
      expect(plan.appliedChains, 1);
    });

    test('route.final на цель, которой нет нигде, не применяется', () {
      final plan = planLxBackupImport(
        _fileWithOwnTargets(routeFinal: 'vpn-9'),
        LxImportReceiver(systemTags: templateSystemTags(template)),
      );
      expect(plan.file.routeFinal, isNull);
      expect(plan.file.warnings.map((w) => w.code), [kWarnFinalDropped]);
    });

    test('-auto Направления без автовыбора — не цель', () {
      final plan = planLxBackupImport(
        _fileWithOwnTargets(
            rules: [_rule('to-streaming-auto', 'streaming-auto', 1000)]),
        LxImportReceiver(systemTags: templateSystemTags(template)),
      );
      expect(plan.rules.single.enabled, isFalse);
    });

    test('Направление файла, отсеянное гейтом тегов, целью не становится', () {
      final raw = jsonEncode({
        'lx_backup': 1,
        'exported_by': {'app': 'launcher', 'version': '1.5.1'},
        'exported_at': '2026-09-15T00:00:00Z',
        'directions': [
          {'tag': 'block-out', 'filter': 'x'},
        ],
        'rules': [
          {
            'kind': 'inline',
            'name': 'to-block-out',
            'outbound': 'block-out',
            'num': 1000,
            'match': {
              'domain': ['a.example-1.com'],
            },
          },
        ],
      });
      final plan = planLxBackupImport(
        raw,
        LxImportReceiver(systemTags: templateSystemTags(template)),
      );
      expect(plan.appliedDirections, 0);
      expect(plan.rules.single.enabled, isFalse,
          reason: 'block-out — служебный тег сборки, Направлению не положен');
    });

    test('приёмнику нечего сказать о целях — цели не режутся', () {
      final raw = jsonEncode({
        'lx_backup': 2,
        'exported_by': {'app': 'launcher', 'version': '1.6.0'},
        'exported_at': '2026-09-15T00:00:00Z',
        'rules': [_rule('to-ghost', 'ghost', 1000)],
        'route': {'final': 'ghost'},
      });
      final plan = planLxBackupImport(raw, const LxImportReceiver());
      expect(plan.knownTargets, isNull);
      expect(plan.rules.single.enabled, isTrue);
      expect(plan.file.routeFinal, 'ghost');
      expect(plan.file.warnings, isEmpty);
    });

    test('0.x: те же цели тем же списком', () {
      final raw = jsonEncode({
        'lx_backup': 1,
        'exported_by': {'app': 'launcher', 'version': '1.5.1'},
        'exported_at': '2026-09-15T00:00:00Z',
        'directions': [
          {
            'tag': 'ru-exit',
            'filter': 'ru',
            'auto': {'url': 'http://cp.example-1.com/generate_204'},
          },
        ],
        'servers': [
          {
            'id': '01SRVD1170X0000000000000000',
            'node_tag': 'relay-root',
            'uri': 'trojan://testpass404@example-4.com:443#relay-root',
          },
        ],
        'rules': [
          for (final (name, target) in const [
            ('to-direction-auto', 'ru-exit-auto'),
            ('to-root-node', 'relay-root'),
            ('to-direct-out', kDirectOutboundTag),
          ])
            {
              'kind': 'inline',
              'name': name,
              'outbound': target,
              'num': 1000,
              'match': {
                'domain': ['$name.example-1.com'],
              },
            },
        ],
        'route': {'final': 'ru-exit-auto'},
      });
      final plan = planLxBackupImport(
        raw,
        LxImportReceiver(systemTags: templateSystemTags(template)),
      );
      expect(plan.rules.map((r) => r.enabled), everyElement(isTrue));
      expect(plan.file.routeFinal, 'ru-exit-auto');
      expect(plan.file.warnings, isEmpty);
    });
  });

  group('D-117 известные цели: сервис в пустом хранении', () {
    test('импорт в пустое хранение не выключает правила на цели файла, '
        'direct-out и vpn-1-auto; route.final и include сохранены', () async {
      final box = await StorageSandbox.create();
      addTearDown(box.dispose);
      // Свежая установка: `main()` до первого экрана сидит Направления
      // шаблона (vpn-1 с автовыбором), других записей нет.
      await SettingsStorage.migrateDirectionsIfNeeded(
        template.groupTemplates,
        varDefaults: {for (final v in template.vars) v.name: v.defaultValue},
      );
      expect(await SettingsStorage.getCustomRules(), isEmpty);
      expect(await SettingsStorage.getServerLists(), isEmpty);

      const importer = LxBackupImportService();
      final preview = await importer.prepare(
          _fileWithOwnTargets(rules: _targetRules, routeFinal: 'via-relay'));
      expect(preview.file.warnings.map((w) => w.detail),
          ['to-ghost → ghost'],
          reason: 'превью называет ровно то, что не применится');

      final result = await importer.apply(preview);
      expect(result.appliedDirections, 2);
      expect(result.appliedChains, 1);

      final rules = await SettingsStorage.getCustomRules();
      expect(_enabledByName(rules), _expectedEnabled);
      expect(await SettingsStorage.getRouteFinal(), 'via-relay');
      final directions = await SettingsStorage.getDirections();
      expect(directions.map((d) => d.tag),
          containsAll(['vpn-1', 'ru-exit', 'streaming']));
      expect(directions.singleWhere((d) => d.tag == 'streaming').include,
          ['ru-exit']);
      expect((await SettingsStorage.getChains()).map((c) => c.tag),
          ['via-relay']);
    });
  });

  // §511 m2 — смешанный порядок `sources[]` (сервер, цепочка, сервер) после
  // импорта в пустое хранение.
  group('§511 m2 порядок sources[] при импорте', () {
    test('цепочка между серверами остаётся между ними', () async {
      final box = await StorageSandbox.create();
      addTearDown(box.dispose);
      Map<String, dynamic> server(String id, String tag, int n) => {
            'kind': 'server',
            'id': id,
            'tag': tag,
            'enabled': true,
            'body': {
              'type': 'trojan',
              'server': 'example-$n.com',
              'server_port': 443,
              'password': 'testpass$n',
            },
          };
      final raw = jsonEncode({
        'lx_backup': 2,
        'exported_by': {'app': 'launcher', 'version': '1.6.0'},
        'exported_at': '2026-09-15T00:00:00Z',
        'sources': [
          server('01SRVM2A000000000000000000', 'srv-a', 1),
          {
            'kind': 'chain',
            'id': '01CHNM2X000000000000000000',
            'tag': 'mid-chain',
            'enabled': true,
            'body': {'type': 'chain', 'idle_timeout': '0s'},
            'hops': [
              {'tag': 'srv-a'},
            ],
          },
          server('01SRVM2B000000000000000000', 'srv-b', 2),
        ],
      });

      const importer = LxBackupImportService();
      final result = await importer.apply(await importer.prepare(raw));
      expect(result.appliedChains, 1);

      final keys = await SettingsStorage.getSourceKeys();
      expect([for (final k in keys) k.startsWith('chain:') ? k : 'id'],
          ['id', 'chain:mid-chain', 'id']);
    });
  });

  group('D-117 голова оси после импорта', () {
    test('несортируемый пресет со сдвинутым номером встаёт на номер шаблона, '
        'сортируемый пресет и правило пользователя держат номер файла', () {
      int templateNum(String id) =>
          template.selectableRules.firstWhere((r) => r.presetId == id).num;
      // Ось сплошной нумерации лаунчера 1.5.3–1.5.6: голова уехала на 1000.
      final raw = jsonEncode({
        'lx_backup': 2,
        'exported_by': {'app': 'launcher', 'version': '1.5.5'},
        'exported_at': '2026-09-15T00:00:00Z',
        'rules': [
          {'kind': 'preset', 'ref': 'traffic-processing', 'enabled': true,
            'num': 1000},
          {'kind': 'preset', 'ref': 'block-ads', 'enabled': true, 'num': 1001},
          _rule('user', kDirectOutboundTag, 1002),
        ],
      });
      final plan = planLxBackupImport(
        raw,
        LxImportReceiver(
          systemTags: templateSystemTags(template),
          selectableRules: template.selectableRules,
        ),
      );
      expect(
        [for (final r in plan.rules) '${r.name}=${r.orderNum}'],
        [
          'traffic-processing=${templateNum('traffic-processing')}',
          'block-ads=1001',
          'user=1002',
        ],
      );
      expect(templateNum('traffic-processing'), isNot(1000));
    });

    // Контракт 1.1.235 — «Allow moving this rule» держит номер файла.
    for (final (move, names) in [
      ('true', ['user=0', 'traffic-processing=1']),
      ('false', ['traffic-processing=0', 'user=1']),
    ]) {
      test('move_enabled=$move: ${names.join(', ')}', () {
        final raw = jsonEncode({
          'lx_backup': 2,
          'exported_by': {'app': 'launcher', 'version': '2.4.12'},
          'exported_at': '2026-12-19T00:00:00Z',
          'rules': [
            _rule('user', kDirectOutboundTag, 0),
            {'kind': 'preset', 'ref': 'traffic-processing', 'enabled': true,
              'num': 1, 'vars': {'move_enabled': move}},
          ],
        });
        final plan = planLxBackupImport(
          raw,
          LxImportReceiver(
            systemTags: templateSystemTags(template),
            selectableRules: template.selectableRules,
            recordVars: RecordVarDecls.fromTemplate(template),
          ),
        );
        expect([for (final r in plan.rules) '${r.name}=${r.orderNum}'], names);
        final head = plan.rules.firstWhere(
            (r) => r.presetId == 'traffic-processing');
        expect(head.varsValues['move_enabled'], move == 'true' ? 'true' : null);
      });
    }

    test('без шаблона у приёмника номер головы из файла не трогается', () {
      final raw = jsonEncode({
        'lx_backup': 2,
        'exported_by': {'app': 'launcher', 'version': '1.5.5'},
        'exported_at': '2026-09-15T00:00:00Z',
        'rules': [
          {'kind': 'preset', 'ref': 'traffic-processing', 'enabled': true,
            'num': 1000},
        ],
      });
      final plan = planLxBackupImport(raw, const LxImportReceiver());
      expect(plan.rules.single.orderNum, 1000);
    });
  });

  group('цель файла — сервер папки (контракт 1.1.230)', () {
    Map<String, dynamic> folder(String id, String prefix, String password,
            {String postfix = ''}) =>
        {
          'kind': 'folder',
          'id': id,
          'name': 'Folder $id',
          'enabled': true,
          'tag_policy': {'prefix': prefix, 'postfix': postfix},
          'nodes': [
            {
              'kind': 'server',
              'tag': 'DE',
              'enabled': true,
              'body': {
                'type': 'trojan',
                'server': 'example-6.com',
                'server_port': 443,
                'password': password,
              },
            },
          ],
        };
    String file(List<Map<String, dynamic>> folders, String target,
            {String? routeFinal}) =>
        jsonEncode({
          'lx_backup': 2,
          'exported_by': {'app': 'launcher', 'version': '1.6.0'},
          'exported_at': '2026-12-19T00:00:00Z',
          'sources': folders,
          'rules': [
            {
              'kind': 'inline',
              'name': 'r',
              'enabled': true,
              'num': 1000,
              'body': {
                'domain_suffix': ['.example-1.com'],
                'outbound': target,
              },
            },
          ],
          'dns': {
            'servers': [
              {
                'kind': 'user',
                'tag': 'd',
                'enabled': true,
                'body': {'type': 'udp', 'server': '192.0.2.1', 'detour': target},
              },
            ],
          },
          'route': {'final': ?routeFinal},
        });
    void expectTarget(LxImportPlan plan, String target) {
      expect(plan.rules.single.outbound, target);
      expect(plan.rules.single.enabled, isTrue);
      final dns = plan.dns!.servers.single;
      expect((dns as DnsServerInline).body['detour'], target);
      expect(dns.enabled, isTrue);
    }

    test('префикс без пробела и постфикс лаунчера → тег, как он зовётся здесь',
        () {
      expectTarget(
          planLxBackupImport(
              file([folder('F1', 'Work', 'p1')], 'WorkDE'),
              const LxImportReceiver()),
          'Work DE');
      expectTarget(
          planLxBackupImport(
              file([folder('F1', 'Work', 'p1', postfix: '!')], 'WorkDE!'),
              const LxImportReceiver()),
          'Work DE');
    });

    test('сервер узнан по телу под другим именем — цель идёт за ним', () {
      final mine = folder('F1', 'W', 'p1');
      ((mine['nodes'] as List).single as Map)['tag'] = 'NL';
      final here =
          planLxBackupImport(file([mine], 'W NL'), const LxImportReceiver());
      final plan = planLxBackupImport(file([folder('F1', 'W', 'p1')], 'W DE'),
          LxImportReceiver(lists: here.lists));
      expectTarget(plan, 'W NL');
    });

    test('имя приёмника — последнее, корневое имя файла — первое', () {
      expectTarget(
          planLxBackupImport(
              file([folder('F1', 'Work', 'p1')], 'WorkDE'),
              const LxImportReceiver(
                  directions: [Direction(tag: 'WorkDE', label: 'x')])),
          'Work DE');
      final root = {
        ...(folder('x', '', 'p9')['nodes'] as List).single as Map<String, dynamic>,
        'tag': 'WorkDE',
      };
      expectTarget(
          planLxBackupImport(file([root, folder('F1', 'Work', 'p1')], 'WorkDE'),
              const LxImportReceiver()),
          'WorkDE');
    });

    test('корневой сервер файла: цель и detour узла идут за его именем здесь',
        () {
      Map<String, dynamic> root(String tag, String password,
              [Map<String, dynamic>? detour]) =>
          {
            ...(folder('x', '', password)['nodes'] as List).single
                as Map<String, dynamic>,
            'tag': tag,
            'detour': ?detour,
          };
      LxImportPlan onto(String here, String password, List<Map<String, dynamic>> f) =>
          planLxBackupImport(
              file(f, 'DE'),
              LxImportReceiver(
                  lists: planLxBackupImport(file([root(here, password)], here),
                          const LxImportReceiver())
                      .lists));
      UserServer last(LxImportPlan p) => p.lists.last as UserServer;

      // Имя занято здесь: файл лёг как DE #2.
      final taken = onto('DE', 'other', [
        root('DE', 'p1'),
        root('NL', 'p2', {'tag': 'DE'}),
      ]);
      expectTarget(taken, 'DE #2');
      expect(last(taken).detourPolicy.overrideDetour,
          const NodeLink(tag: 'DE #2'));
      // Узнан по телу под другим именем.
      expectTarget(onto('Home', 'p1', [root('DE', 'p1')]), 'Home');
      // Два под одним тегом — первый.
      expectTarget(
          onto('US', 'other', [root('DE', 'p1'), root('DE', 'p2')]), 'DE');
    });

    test('добавленный сервер не берёт имя ни одного узла здесь', () {
      List<String> names(LxImportPlan p) => [
            for (final l in p.lists)
              for (final n in containerNodes(l)) containerFinalForm(l, n.tag),
          ];
      final here = planLxBackupImport(
              file([folder('F1', '', 'other')], 'DE'), const LxImportReceiver())
          .lists;
      final root = {
        ...(folder('x', '', 'p1')['nodes'] as List).single
            as Map<String, dynamic>,
      };
      // Корневой сервер файла против сервера здешней папки.
      final plan = planLxBackupImport(
          file([root], 'DE'), LxImportReceiver(lists: here));
      expect(names(plan), ['DE', 'DE #2']);
      expectTarget(plan, 'DE #2');

      // Узел подписки: имена приходят отдельно, в хранении узлов нет.
      final sub = SubscriptionServers(
        id: 's',
        name: 's',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://example-1.com/sub',
      );
      expectTarget(
          planLxBackupImport(
              file([folder('F2', '', 'p1')], 'DE'),
              LxImportReceiver(lists: [sub], subscriptionTags: const {
                'https://example-1.com/sub': {'DE', 'DE #2'},
              })),
          'DE #3');

      // Между собой: корневой, включённый в папке, выключенный.
      final off = folder('F3', '', 'p3');
      ((off['nodes'] as List).single as Map)['enabled'] = false;
      final all = planLxBackupImport(
          file([off, folder('F4', '', 'p4'), root], 'DE'),
          const LxImportReceiver());
      expect(names(all), unorderedEquals(['DE', 'DE #2', 'DE #3']));
      expect((all.lists.last as UserServer).name, 'DE');
      expect(
          all.lists
              .whereType<FolderServers>()
              .singleWhere((f) => f.name == 'Folder F3')
              .members
              .single
              .node!
              .tag,
          'DE #3');
    });

    test('части json-правила: имя переводится, неясное выключает', () {
      LxImportPlan plan(List<Map<String, dynamic>> folders) {
        final f = jsonDecode(file(folders, 'WorkDE')) as Map<String, dynamic>;
        ((f['rules'] as List).single as Map)['body'] = [
          {'domain': ['a.example'], 'action': 'resolve'},
          {'domain': ['a.example'], 'outbound': 'WorkDE'},
        ];
        return planLxBackupImport(jsonEncode(f), const LxImportReceiver());
      }

      final ok = plan([folder('F1', 'Work', 'p1')]).rules.single;
      expect(ok.enabled, isTrue);
      expect((jsonDecode((ok as CustomRuleJson).json) as List).last['outbound'],
          'Work DE');
      expect(
          plan([folder('F1', 'Work', 'p1'), folder('F2', 'Work', 'p2')])
              .rules
              .single
              .enabled,
          isFalse);
    });

    test('занятое в папке имя — суффикс, цель идёт за сервером файла', () {
      final here = planLxBackupImport(
          file([folder('F1', 'W', 'other')], 'W DE'), const LxImportReceiver());
      final plan = planLxBackupImport(file([folder('F1', 'W', 'p1')], 'W DE'),
          LxImportReceiver(lists: here.lists));
      expectTarget(plan, 'W DE #2');
    });

    test('подходят два сервера файла — строка остаётся', () {
      final plan = planLxBackupImport(
          file([folder('F1', 'Work', 'p1'), folder('F2', 'Work', 'p2')],
              'WorkDE'),
          const LxImportReceiver());
      expect(plan.rules.single.outbound, 'WorkDE');
      expect(plan.rules.single.enabled, isFalse);
    });

    test('route.final на сервер папки не применяется', () {
      final plan = planLxBackupImport(
          file([folder('F1', 'W', 'p1')], 'W DE', routeFinal: 'W DE'),
          const LxImportReceiver(systemTags: {'direct-out'}));
      expectTarget(plan, 'W DE');
      expect(plan.file.routeFinal, isNull);
    });
  });
}
