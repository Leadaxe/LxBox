import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/codec/chain_record.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/record_codec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/tls_policy.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/json_comments.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/dns/dns_backup.dart';
import 'package:lxbox/services/json_clone.dart';
import 'package:lxbox/models/codec/link_group_record.dart';
import 'package:lxbox/models/link_group.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/lx_backup_import.dart';

import '../contract_paths.dart';
import '../parser/engine_test_setup.dart';
import 'json_schema_lite.dart';

// §438 — запись LX Backup 1.0 и круг «состояние → экспорт → импорт».
//
// Инвариант П1 (BACKUP_PRINCIPLES): `import(export(x))` в том же приложении
// = `x`, а импорт собственного экспорта в то же состояние ничего не
// добавляет. Состояние собрано из всех видов, которые LxBox умеет выразить в
// 1.0: подписка, одиночные узлы (URI и JSON), две папки-тёзки, член папки с
// секциями и личным detour, нечитаемый член, цепочки с позициями в папку,
// в подписку и в Направление, правила всех видов (включая json), DNS всех
// видов, Направление с бюджетом теста, переносимые vars, route.final.

String get _schemaPath => '$kVendorRoot/schema/backup.schema.json';

/// Состояние стороны в памяти — то, что импорт пишет в storage.
class _State {
  _State({
    this.lists = const [],
    this.chains = const [],
    this.groups = const [],
    this.rules = const [],
    this.dnsServers = const [],
    this.dnsRules = const [],
  });

  List<ServerList> lists;
  List<SourceChain> chains;
  List<LinkGroup> groups;
  List<CustomRule> rules;
  List<DnsServerRef> dnsServers;
  List<DnsRuleRef> dnsRules;
  String dnsFinal = '';
  String dnsStrategy = '';
  String dnsResolver = '';
  List<Direction> directions = const [];
  Map<String, LxDirectionPing> directionPing = const {};
  Map<String, String> vars = const {};
  String? routeFinal;
}

Future<LxBackupExport> _export(_State s) => buildLxBackup(
      lists: s.lists,
      rules: s.rules,
      vars: s.vars,
      directions: s.directions,
      directionPing: s.directionPing,
      chains: s.chains,
      groups: s.groups,
      routeFinal: s.routeFinal,
      dns: dnsToBackup(
        servers: s.dnsServers,
        rules: s.dnsRules,
        dnsFinal: s.dnsFinal,
        strategy: s.dnsStrategy,
        defaultDomainResolver: s.dnsResolver,
      ),
    );

/// Импорт тем же планом, что приложение (`LxBackupImportService`): корень
/// результата для подъёма `{tag}`, перевод ссылок файла и один список
/// известных целей после слияния.
LxBackupFile _import(_State s, String raw) {
  final plan = planLxBackupImport(
    raw,
    LxImportReceiver(
      lists: s.lists,
      directions: s.directions,
      chains: s.chains,
      groups: s.groups,
      rules: s.rules,
    ),
  );
  final file = plan.file;
  s.lists = plan.lists;
  s.chains = plan.chains;
  s.groups = plan.groups;
  s.rules = plan.rules;
  final dns = applyDnsBackup(
    incoming: file.dns!,
    servers: s.dnsServers,
    rules: s.dnsRules,
    dnsFinal: s.dnsFinal,
    strategy: s.dnsStrategy,
    defaultDomainResolver: s.dnsResolver,
    exportedByApp: file.exportedByApp,
  );
  s.dnsServers = dns.servers;
  s.dnsRules = dns.rules;
  s.dnsFinal = dns.dnsFinal;
  s.dnsStrategy = dns.strategy;
  s.dnsResolver = dns.defaultDomainResolver;
  s.directions = plan.directions;
  s.directionPing = {...s.directionPing, ...plan.directionPing};
  s.vars = {...s.vars, ...file.vars};
  s.routeFinal = file.routeFinal ?? s.routeFinal;
  return file;
}

String _compact(Map<String, dynamic> j) => jsonEncode(j);

_State _source() {
  final created = DateTime.utc(2026, 9, 1);
  return _State(
    lists: [
      SubscriptionServers(
        id: 'sub-1',
        name: 'Provider',
        enabled: true,
        tagPrefix: 'PR',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://example-1.com/sub',
        updateIntervalHours: 12,
        identity: const SubscriptionIdentityOverride(
          userAgent: 'lx/1.0',
          sendHwid: true,
          hwid: 'hw-1',
          deviceOs: 'Android',
        ),
        disabledHashes: {'DE-1': DateTime.utc(2026, 9, 2)},
      ),
      UserServer(
        id: 'srv-1',
        name: 'root-jp',
        enabled: true,
        tagPrefix: '',
        // Ссылка на член папки — пара {id папки, сырой тег} (D-112).
        detourPolicy: DetourPolicy.defaults
            .copyWith(overrideDetour: const NodeLink(folderId: 'fold-a', tag: 'de-1')),
        origin: UserSource.manual,
        rawBody:
            'vless://11111111-1111-1111-1111-111111111111@example-3.com:443?type=tcp&security=tls&sni=example-3.com#root-jp',
      ),
      UserServer(
        id: 'srv-2',
        name: 'json-node',
        enabled: false,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        origin: UserSource.paste,
        rawBody: _compact({
          'type': 'trojan',
          'tag': 'json-node',
          'server': 'example-4.com',
          'server_port': 443,
          'password': 'p',
        }),
      ),
      FolderServers(
        id: 'fold-a',
        name: 'EU',
        enabled: true,
        tagPrefix: 'EU',
        detourPolicy: DetourPolicy.defaults,
        createdAt: created,
        members: [
          FolderMember(
            raw: _compact({
              'type': 'vless',
              'tag': 'de-1',
              'server': 'example-2.com',
              'server_port': 443,
              'uuid': '11111111-1111-1111-1111-111111111111',
            }),
          ),
          FolderMember(
            raw: 'trojan://secret@example-5.com:443#nl-1',
            enabled: false,
            detour: const NodeLink(tag: 'root-jp'),
          ),
          FolderMember(raw: 'not a node at all'),
        ],
      ),
      // Тёзка первой папки: импорт собственного экспорта обязан держать их
      // раздельно (BACKUP.md §9 п. 3).
      FolderServers(
        id: 'fold-b',
        name: 'EU',
        enabled: false,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        createdAt: created,
        members: [FolderMember(raw: 'trojan://secret@example-6.com:443#fr-1')],
      ),
    ],
    chains: const [
      SourceChain(
        tag: 'jp-via-eu',
        hops: [NodeLink(folderId: 'fold-a', tag: 'de-1'), NodeLink(tag: 'root-jp')],
        rewrite: {
          'vless': {'flow': null},
        },
      ),
      SourceChain(
        tag: 'sub-then-dir',
        enabled: false,
        // Узел подписки — пара {id подписки, сырой тег} (NODE_LINK §2.2).
        hops: [NodeLink(folderId: 'sub-1', tag: 'node-x'), NodeLink(tag: 'vpn-1')],
      ),
    ],
    // Фича 033 — группа из ссылок: члены всех четырёх видов, порядок
    // нормативен (priority failover).
    groups: [
      LinkGroup(tag: 'Failover', members: [
        const GroupMember.node(NodeLink(folderId: 'fold-a', tag: 'de-1')),
        GroupMember.folder('fold-b'),
        GroupMember.subscription('sub-1'),
        // Контракт 1.1.201 — фильтр имени члена-контейнера (033 P11).
        GroupMember.subscription('sub-1', filter: '🇳🇱|NL', invert: true),
        GroupMember.folder('fold-b', filter: 'de'),
        GroupMember.direction('vpn-1'),
        const GroupMember.node(NodeLink(tag: 'root-jp')),
        const GroupMember.node(NodeLink(tag: 'direct-out')),
      ]),
    ],
    rules: [
      CustomRulePreset(
        id: 'r-tp',
        name: 'Traffic processing',
        presetId: 'traffic-processing',
        orderNum: 0,
      ),
      CustomRuleTree.flat(
        id: 'r-ads',
        name: 'Ads',
        domainSuffixes: const ['.ads.example-2.com'],
        outbound: kOutboundReject,
        orderNum: 960,
      ),
      CustomRuleTree.flat(
        id: 'r-corp',
        name: 'Corp',
        domainSuffixes: const ['.corp.example-1.com'],
        outbound: 'vpn-1',
        orderNum: 1000,
      ),
      CustomRuleTree.flat(
        id: 'r-geo',
        name: 'Geo',
        srsUrls: const ['https://example-3.com/a.srs', 'https://example-3.com/b.srs'],
        outbound: 'vpn-1',
        orderNum: 1001,
      ),
      CustomRuleJson(
        id: 'r-sniff',
        name: 'Sniff',
        json: '{"action":"sniff"}',
        orderNum: 1002,
      ),
      CustomRulePreset(
        id: 'r-ru',
        name: 'Russian',
        presetId: 'ru-direct',
        varsValues: const {'outbound': 'direct-out'},
        orderNum: 1120,
      ),
    ],
    dnsServers: const [
      DnsServerInline(
        enabled: true,
        tag: 'my-doh',
        body: {'type': 'https', 'server': 'example-4.com', 'path': '/dns-query'},
      ),
      DnsServerTemplate(enabled: true, tag: 'dns-google'),
      DnsServerPreset(enabled: false, tag: 'yandex_udp', presetId: 'ru-direct'),
    ],
    dnsRules: const [
      DnsRuleInline(
        name: 'Local',
        rule: {
          'domain_suffix': ['.lan'],
          'server': 'my-doh',
        },
      ),
      DnsRulePreset(presetId: 'ru-direct'),
    ],
  )
    ..dnsFinal = 'my-doh'
    ..dnsStrategy = 'prefer_ipv4'
    ..dnsResolver = 'dns-google'
    ..directions = const [Direction(tag: 'vpn-1', label: 'Main', nodeFilter: 'DE')]
    ..directionPing = {'vpn-1': LxDirectionPing(url: 'https://example-1.com/204', timeoutMs: 2500)}
    ..vars = const {'log_level': 'debug', 'tun_mtu': '1400'}
    ..routeFinal = 'vpn-1';
}

/// Снимок состояния для сравнения: JSON storage, без меток времени создания
/// (новая запись получает «сейчас»).
Object? _snapshot(_State s) {
  // `origin` одиночного сервера — write-only диагностика (§219: как узел
  // добавлен); импорт ставит `manual`, в 1.0 дома у поля нет и поведения оно
  // не меняет.
  Object? strip(Object? v) {
    if (v is Map) {
      return {
        for (final e in v.entries)
          if (e.key != 'created_at' && !(e.key == 'origin' && e.value is String))
            '${e.key}': strip(e.value),
      };
    }
    if (v is List) return [for (final e in v) strip(e)];
    return v;
  }

  return strip(jsonDecode(jsonEncode({
    'lists': [for (final l in s.lists) sourceToRecord(l)],
    'chains': [for (final c in s.chains) chainToRecord(c)],
    'groups': [for (final g in s.groups) linkGroupToRecord(g)],
    'rules': [for (final r in s.rules) ruleToRecord(r)],
    'dns_servers': [for (final d in s.dnsServers) dnsServerToRecord(d)],
    'dns_rules': [for (final r in s.dnsRules) dnsRuleToRecord(r)],
    'dns_final': s.dnsFinal,
    'dns_strategy': s.dnsStrategy,
    'dns_resolver': s.dnsResolver,
    'directions': [for (final d in s.directions) d.toJson()],
    'direction_ping': {
      for (final e in s.directionPing.entries) e.key: e.value.toStorage(),
    },
    'vars': s.vars,
    'route_final': s.routeFinal,
  })));
}

void main() {
  // §480 — круг бэкапа разбирает ссылки узлов, а разбор исполняет секции
  // реестра: без них узлов не получается вовсе (критерий 7 спеки 480).
  setUpAll(loadEngineSections);

  group('§438 запись LX Backup 1.0', () {
    test('экспорт — форма 1.0 и валиден по схеме', () async {
      final out = await _export(_source());
      expect(out.warnings, isEmpty,
          reason: 'в состоянии нет настроек без дома в 1.0');
      final doc = jsonDecode(out.json) as Map<String, dynamic>;
      expect(doc['lx_backup'], 4); // §773 — контракт 1.1.190
      expect(doc.keys, [
        'lx_backup',
        'exported_by',
        'exported_at',
        'sources',
        'directions',
        'rules',
        'dns',
        'vars',
        'route',
      ]);
      final kinds = [for (final s in doc['sources'] as List) (s as Map)['kind']];
      expect(kinds, ['subscription', 'server', 'server', 'folder', 'folder', 'chain', 'chain', 'auto']);

      final schemaFile = File(_schemaPath);
      expect(schemaFile.existsSync(), isTrue, reason: 'нет $_schemaPath');
      final schema = jsonDecode(schemaFile.readAsStringSync()) as Map<String, dynamic>;
      expect(validateJsonSchema(doc, schema), isEmpty);
    }, skip: corpusTestSkip('test/contract/lx_backup_roundtrip_test.dart',
        subpath: 'schema'));

    // §439 — экспорт пишет ссылку так, как она лежит в записи хранения
    // (NODE_LINK §7.1): член папки — пара {id папки, сырой тег}, корневой
    // узел — {tag}.
    test('ссылки: как в записи хранения, preset DNS → preset_id:tag', () async {
      final state = _source();
      final doc = jsonDecode((await _export(state)).json) as Map<String, dynamic>;
      final sources = (doc['sources'] as List).cast<Map<String, dynamic>>();
      for (final c in state.chains) {
        final entry = sources.firstWhere((s) => s['tag'] == c.tag);
        expect(entry['hops'], chainToRecord(c)['hops'], reason: c.tag);
      }
      expect(sources.firstWhere((s) => s['tag'] == 'jp-via-eu')['hops'], [
        {'folder_id': 'fold-a', 'tag': 'de-1'},
        {'tag': 'root-jp'},
      ]);
      expect(sources.firstWhere((s) => s['tag'] == 'sub-then-dir')['hops'], [
        {'folder_id': 'sub-1', 'tag': 'node-x'},
        {'tag': 'vpn-1'},
      ]);
      final root = sources.firstWhere((s) => s['tag'] == 'root-jp');
      expect(root['detour'], sourceToRecord(state.lists[1])['detour']);
      final folder = sources.firstWhere((s) => s['id'] == 'fold-a');
      final members = (folder['nodes'] as List).cast<Map<String, dynamic>>();
      expect(members.map((m) => m['kind']), ['server', 'server', 'unsupported']);
      expect(members[1]['detour'],
          (sourceToRecord(state.lists[3])['nodes'] as List)[1]['detour']);
      expect((members[2]['origin'] as Map)['raw'], 'not a node at all');

      final rules = (doc['rules'] as List).cast<Map<String, dynamic>>();
      final sniff = rules.firstWhere((r) => r['name'] == 'Sniff');
      expect(sniff['kind'], 'inline', reason: 'вида json в 1.0 нет');
      expect(sniff['body'], {'action': 'sniff'});
      final dnsServers = ((doc['dns'] as Map)['servers'] as List).cast<Map<String, dynamic>>();
      expect(dnsServers.last, {'kind': 'preset', 'ref': 'ru-direct:yandex_udp', 'enabled': false});
      expect((doc['dns'] as Map)['default_domain_resolver'], 'dns-google');
    });

    test('круг: экспорт → импорт в пустое состояние = исходное состояние', () async {
      final source = _source();
      final out = await _export(source);
      final target = _State();
      final file = _import(target, out.json);
      expect(file.warnings, isEmpty, reason: 'свой файл читается без потерь');
      final got = _snapshot(target) as Map;
      final want = _snapshot(source) as Map;
      // «Не задано» у `dns_strategy` (ключа нет) едет явной пустой строкой
      // и приезжает ею же — то же «не задано».
      want['vars'] = {'dns_strategy': '', ...(want['vars'] as Map)};
      for (final k in want.keys) {
        expect(got[k], _deepEquals(want[k]), reason: k);
      }
      expect(got.keys.toSet(), want.keys.toSet());
      // Экспорт восстановленного состояния — тот же файл (без метки времени).
      String stable(String raw) =>
          jsonEncode((jsonDecode(raw) as Map)..remove('exported_at'));
      expect(stable((await _export(target)).json), stable(out.json));
    });

    // Фича 033 (контракт 1.1.191) — корневая группа из ссылок: запись с
    // `type` у каждого члена, круг сохраняет состав, вид и порядок.
    test('группа из ссылок: запись и круг', () async {
      final source = _source();
      final out = await _export(source);
      final doc = jsonDecode(out.json) as Map<String, dynamic>;
      final rec = (doc['sources'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((s) => s['kind'] == 'auto');
      expect(rec, linkGroupToRecord(source.groups.single));
      expect(((rec['group'] as Map)['members'] as List).first,
          {'type': 'node', 'folder_id': 'fold-a', 'tag': 'de-1'});
      final target = _State();
      _import(target, out.json);
      expect(target.groups, source.groups);
      // Повторный импорт: тег занят — пропуск с backup_chain_exists.
      final again = _import(target, out.json);
      expect(again.warnings.map((w) => w.code), contains('backup_chain_exists'));
      expect(target.groups, source.groups);
    });

    // Задача 782 W2 — сборка эмитит группу, её тег — цель правила: правило
    // на группу приезжает включённым и на первом, и на повторном импорте
    // (группа уже в хранении).
    test('правило на группу приезжает включённым, и на повторе тоже', () async {
      final source = _source()
        ..rules = [
          CustomRuleTree.flat(
            id: 'r-g',
            name: 'To group',
            domainSuffixes: const ['.g.example-1.com'],
            outbound: 'Failover',
            orderNum: 1000,
          ),
        ];
      final out = await _export(source);
      final target = _State();
      _import(target, out.json);
      expect(target.rules.single.enabled, isTrue);
      _import(target, out.json);
      expect(target.groups.single.tag, 'Failover');
      expect(target.rules.single.enabled, isTrue);
    });

    test('импорт собственного экспорта в совпадающее состояние ничего не добавляет', () async {
      final source = _source();
      final out = await _export(source);
      final state = _State();
      _import(state, out.json);
      final before = _snapshot(state);

      final again = _import(state, out.json);
      // §640 — свой экспорт несёт ключ `rules`, и правила приёмника
      // замещаются: это названо `backup_rules_replaced` (BACKUP.md §9 п. 7).
      expect(again.warnings.map((w) => w.code).toSet(),
          {kWarnChainExists, kWarnDirectionExists, kWarnRulesReplaced},
          reason: 'своя цепочка и своё Направление под тем же тегом сильнее — '
              'и названы; замещение правил названо');
      expect(_snapshot(state), _deepEquals(before),
          reason: 'папки-тёзки, узлы, DNS и правила не задвоились');
      expect(state.lists.whereType<FolderServers>().map((f) => f.members.length), [3, 1]);
    });

    test('поля стороны LxBox едут, потеря без дома в 1.0 названа', () async {
      final state = _source();
      state.lists = [
        (state.lists[0] as SubscriptionServers).copyWith(
          onUpdateAction: SubscriptionOnUpdateAction.reload,
          detourPolicy: DetourPolicy.defaults
              .copyWith(
                  overrideDetour: const NodeLink(tag: 'vpn-1'),
                  registerDetourServers: true),
        ),
        (state.lists[3] as FolderServers).copyWith(pingUrl: 'https://example-1.com/204'),
      ];
      state.chains = const [
        SourceChain(
            tag: 'c',
            hops: [NodeLink(tag: 'a'), NodeLink(tag: 'b')]),
      ];
      state.rules = [CustomRuleJson(name: 'Broken', json: 'not json')];
      state.dnsRules = [
        ...state.dnsRules,
        const DnsRuleSrs(name: 'Geo', id: 's1'),
      ];
      final out = await _export(state);
      // Контракт 1.0.1 (BACKUP.md §2 «Поля стороны LxBox»): detour_policy,
      // on_update_action и ping_url едут, потерей не
      // называются; json-правило без тела — потеря.
      expect(
        out.warnings.map((w) => '${w.code} ${w.detail}').toList(),
        ['$kWarnLocalOnlyDropped Broken: json'],
      );
      final sources =
          ((jsonDecode(out.json) as Map)['sources'] as List).cast<Map>();
      final provider = sources.first;
      expect(provider['detour'], {'tag': 'vpn-1'});
      expect(provider['detour_policy'], {
        'register_detour_servers': true,
        'register_detour_in_auto': false,
        'use_detour_servers': true,
        'replace_detour_chain': false,
      });
      expect(provider['on_update_action'], 'reload');
      expect(sources.firstWhere((s) => s['id'] == 'fold-a')['ping_url'],
          'https://example-1.com/204');
      // §594 — у цепочки одно имя, тег: `label` не пишется.
      expect(sources.firstWhere((s) => s['tag'] == 'c').containsKey('label'),
          isFalse);
      final dnsWarnings = <LxBackupWarning>[];
      final dns = dnsToBackup(
        servers: state.dnsServers,
        rules: state.dnsRules,
        dnsFinal: '',
        strategy: '',
        warnings: dnsWarnings,
      );
      expect([for (final r in dns!['rules'] as List) (r as Map)['kind']],
          ['user', 'preset']);
      expect([for (final w in dnsWarnings) '${w.code} ${w.detail}'],
          ['$kWarnLocalOnlyDropped dns: Geo: srs']);
    });

    test('валидатор схемы не пропускает чужую форму', () {
      final schemaFile = File(_schemaPath);
      expect(schemaFile.existsSync(), isTrue, reason: 'нет $_schemaPath');
      final schema = jsonDecode(schemaFile.readAsStringSync()) as Map<String, dynamic>;
      final bad = {
        'lx_backup': 1,
        'exported_by': {'app': 'lxbox'},
        'exported_at': '2026-09-14T00:00:00Z',
        'sources': [
          {'kind': 'subscription'},
          {'kind': 'server', 'origin': {'kind': 'ftp', 'raw': 'x'}},
        ],
        'rules': [
          {'kind': 'json', 'enabled': true},
        ],
      };
      final errors = validateJsonSchema(bad, schema);
      expect(errors.join('\n'), allOf(contains('lx_backup'), contains('"url"'), contains('ftp'), contains('json')));
      if (hasContractCorpus) {
        for (final f
            in Directory('$kVendorRoot/corpus/backup').listSync().whereType<File>()) {
          final name = f.path.split('/').last;
          if (!name.startsWith('v10_') || !name.endsWith('.backup.json')) {
            continue;
          }
          expect(validateJsonSchema(jsonDecode(f.readAsStringSync()), schema),
              isEmpty,
              reason: '$name — файл корпуса 1.0 обязан проходить схему');
        }
      }
    }, skip: corpusTestSkip('test/contract/lx_backup_roundtrip_test.dart',
        subpath: 'schema'));
  });
  // §681 — `dns.template_catalog` (контракт 1.1.135, D-139): экспорт пишет
  // каталог, файл проходит схему, импорт снимает удалённый источником
  // шаблонный сервер и не трогает тег вне каталога.
  group('§681 template_catalog', () {
    const catalog = ['google_udp', 'opendns_udp', 'quad9_doh'];
    final receiverServers = <DnsServerRef>[
      for (final t in [...catalog, 'yandex_dot'])
        DnsServerTemplate(enabled: true, tag: t),
    ];

    test('экспорт → схема → импорт по каталогу', () async {
      final out = await buildLxBackup(
        lists: const [],
        rules: const [],
        vars: const {},
        directions: const [],
        directionPing: const {},
        chains: const [],
        dns: dnsToBackup(
          servers: const [
            DnsServerTemplate(enabled: true, tag: 'google_udp'),
            DnsServerTemplate(enabled: true, tag: 'quad9_doh'),
          ],
          rules: const [],
          dnsFinal: '',
          strategy: '',
          templateCatalog: catalog,
        ),
      );
      final json = jsonDecode(out.json) as Map<String, dynamic>;
      expect((json['dns'] as Map)['template_catalog'], catalog);
      final schemaFile = File(_schemaPath);
      if (schemaFile.existsSync()) {
        final schema =
            jsonDecode(schemaFile.readAsStringSync()) as Map<String, dynamic>;
        expect(validateJsonSchema(json, schema), isEmpty);
      }
      final plan = planLxBackupImport(
        out.json,
        LxImportReceiver(dns: LxDns(servers: receiverServers)),
      );
      expect(plan.file.dns!.templateCatalog, catalog);
      expect(plan.file.warnings.where((w) => w.code == kWarnUnknownField),
          isEmpty);
      final tags = plan.dns!.servers.map((s) => s.tag).toList();
      expect(tags, ['google_udp', 'quad9_doh', 'yandex_dot']);
    });
  });
  // §636 — TLS-политика: контракт 1.1.117 объявил поле `tls` у подписки,
  // сервера, папки и члена папки ($defs/tlsPolicy), поэтому оно едет в файл и
  // применяется на импорте; слияние держит локальную политику так же, как
  // локальную ссылку detour.
  group('§636 tls', () {
    const uriA = 'vless://11111111-1111-1111-1111-111111111111@198.51.100.1:443'
        '?type=ws&security=tls#Alpha';
    const uriB = 'vless://22222222-2222-2222-2222-222222222222@198.51.100.2:443'
        '?type=ws&security=tls#Beta';
    const local = TlsPolicy(fragment: false, fallbackDelay: '1s');

    List<ServerList> lists({required bool withTls}) {
      final tls = withTls ? local : TlsPolicy.none;
      return [
        SubscriptionServers(
          id: withTls ? 'sub-local' : 'sub-file',
          name: 'S',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          tls: tls,
          url: 'https://s.example/sub',
        ),
        UserServer(
          id: withTls ? 'srv-local' : 'srv-file',
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          tls: tls,
          rawBody: uriA,
          nodes: parseAll(decode(uriA)),
        ),
        FolderServers(
          id: withTls ? 'f-local' : 'f-file',
          name: 'F',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          tls: tls,
          members: [FolderMember(raw: uriB, tls: tls)],
        ),
      ];
    }

    test('экспорт и импорт: tls едет у подписки, сервера, папки и члена',
        () async {
      final out = await _export(_State(lists: lists(withTls: true)));
      final dropped = [
        for (final w in out.warnings)
          if (w.code == kWarnLocalOnlyDropped) w.detail,
      ];
      expect(dropped.where((d) => d.contains('tls')), isEmpty,
          reason: '$dropped');
      expect(out.json.contains('"tls"'), isTrue);
      final imported = planLxBackupImport(
        out.json,
        const LxImportReceiver(lists: [], directions: [], chains: []),
      ).lists;
      expect(imported, hasLength(3));
      for (final l in imported) {
        expect(l.tls, local, reason: l.type);
      }
      final folder = imported.whereType<FolderServers>().single;
      expect(folder.members.single.tls, local);
    });

    test('слияние: совпавшие источник и узел держат свою политику', () async {
      final out = await _export(_State(lists: lists(withTls: false)));
      final merged = planLxBackupImport(
        out.json,
        LxImportReceiver(
          lists: lists(withTls: true),
          directions: const [],
          chains: const [],
        ),
      ).lists;
      expect(merged, hasLength(3));
      for (final l in merged) {
        expect(l.tls, local, reason: l.type);
      }
      final folder = merged.whereType<FolderServers>().single;
      expect(folder.members.single.tls, local);
    });
  });

  // §741 (контракт 1.1.172) — комментарии JSON-исходника едут в `origin.raw`
  // как набраны, дубль с пометками и без них — одна запись.
  group('§741 комментарии в JSON-исходнике', () {
    const commentedRoot = '// пометка автора\n'
        '{\n'
        '  "type": "trojan", /* "блок" */\n'
        '  "tag": "c-root",\n'
        '  "server": "example-7.com",\n'
        '  "server_port": 443, # порт\n'
        '  "password": "p//not#comment/*x*/"\n'
        '}';
    const commentedMember = '{\n'
        '  # член папки\n'
        '  "type": "trojan",\n'
        '  "tag": "c-member",\n'
        '  "server": "example-8.com",\n'
        '  "server_port": 443,\n'
        '  "password": "p" // пароль\n'
        '}';

    List<ServerList> lists() => [
          UserServer(
            id: 'srv-c',
            name: '',
            enabled: true,
            tagPrefix: '',
            detourPolicy: DetourPolicy.defaults,
            origin: UserSource.paste,
            rawBody: commentedRoot,
          ),
          FolderServers(
            id: 'fold-c',
            name: 'C',
            enabled: true,
            tagPrefix: '',
            detourPolicy: DetourPolicy.defaults,
            createdAt: DateTime.utc(2026, 11, 17),
            members: [FolderMember(raw: commentedMember)],
          ),
        ];

    test('экспорт → импорт: текст байт в байт, узлы разобраны', () async {
      final out = await _export(_State(lists: lists()));
      final sources = (jsonDecode(out.json) as Map)['sources'] as List;
      final root = sources.firstWhere((s) => (s as Map)['tag'] == 'c-root') as Map;
      expect((root['origin'] as Map)['raw'], commentedRoot);
      expect((root['origin'] as Map)['kind'], 'singbox');

      final plan = planLxBackupImport(
          out.json,
          LxImportReceiver(
              lists: const [], directions: const [], chains: const []));
      expect(plan.file.warnings, isEmpty);
      final srv = plan.lists.whereType<UserServer>().single;
      expect(srv.rawBody, commentedRoot);
      expect(parseAll(decode(srv.rawBody), own: true).single.tag, 'c-root');
      final folder = plan.lists.whereType<FolderServers>().single;
      expect(folder.members.single.raw, commentedMember);
      expect(folder.members.single.node?.tag, 'c-member');
    });

    test('импорт того же узла без комментариев ничего не добавляет', () async {
      final plainState = _State(lists: [
        UserServer(
          id: 'srv-p',
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          origin: UserSource.paste,
          rawBody: jsonSourceText(commentedRoot),
        ),
      ]);
      final merged = planLxBackupImport(
          (await _export(plainState)).json,
          LxImportReceiver(
              lists: lists(), directions: const [], chains: const [])).lists;
      final servers = merged.whereType<UserServer>().toList();
      expect(servers, hasLength(1));
      expect(servers.single.rawBody, commentedRoot,
          reason: 'совпавший узел держит свой текст');
    });

    test('канон тела один с комментариями и без', () {
      expect(canonicalNodeBody(commentedRoot),
          canonicalNodeBody(jsonSourceText(commentedRoot)));
      expect(canonicalNodeBody(commentedMember),
          canonicalNodeBody(jsonEncode(jsonDecode(jsonSourceText(commentedMember)))));
    });
  });
}

Matcher _deepEquals(Object? want) =>
    predicate<Object?>((got) => deepEqualsJson(got, want), 'deep-equals $want');
