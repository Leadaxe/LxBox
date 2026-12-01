import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/emit_context.dart';
import 'package:lxbox/models/node_warning.dart' show RegistryWarning;
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/singbox_entry.dart';
import 'package:lxbox/models/source_replace.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/builder/rule_set_registry.dart';
import 'package:lxbox/services/builder/server_list_build.dart';
import 'package:lxbox/services/contract/group_genus.dart';

import '../parser/engine_test_setup.dart';

/// §322 — узел автовыбора внутри папки: хранится членом `kind: auto`
/// (§439 N2, `codec/auto_group_record.dart`), а на билде превращается в
/// `urltest` по членам ЭТОЙ же папки.
class _FakeCtx extends EmitContext {
  final entries = <SingboxEntry>[];
  final warnings = <String>[];
  final selectorTags = <String>[];
  final autoTags = <String>[];
  final _seen = <String>{};

  @override
  TemplateVars get vars => TemplateVars.empty;

  @override
  String allocateTag(String baseTag) {
    var t = baseTag;
    var i = 1;
    while (!_seen.add(t)) {
      t = '$baseTag-${i++}';
    }
    return t;
  }

  @override
  void addEntry(SingboxEntry entry) => entries.add(entry);

  @override
  void warn(String line) => warnings.add(line);

  /// §612 — коды отчёта сборки (`group_default_dropped`).
  final codes = <RegistryWarning>[];

  @override
  void code(RegistryWarning w) => codes.add(w);

  @override
  void addToSelectorTagList(SingboxEntry entry) => selectorTags.add(entry.tag);

  @override
  void addToAutoList(SingboxEntry entry) => autoTags.add(entry.tag);

  @override
  final RuleSetRegistry ruleSets =
      RuleSetRegistry(initialRuleSets: const [], initialRules: const []);
}

void main() {
  // §480 — разбор исполняет секции реестра; без них конвейера нет вовсе
  // (критерий 7 спеки 480).
  setUpAll(loadEngineSections);

  String vless(String uuid, String ip, String name) =>
      'vless://$uuid@$ip:443?type=tcp&security=none#$name';

  /// Члены папки: строка — текст узла, [AutoSelectSpec] — член `kind: auto`.
  FolderServers folder(List<Object> members, {bool enabled = true}) =>
      FolderServers(
        id: 'f1',
        name: 'F',
        enabled: enabled,
        tagPrefix: 'F:',
        detourPolicy: const DetourPolicy(),
        members: [
          for (final m in members)
            m is AutoSelectSpec
                ? FolderMember.auto(m)
                : FolderMember(raw: m as String),
        ],
      );

  List<Map<String, dynamic>> urltests(_FakeCtx c) => [
        for (final e in c.entries)
          if (e.map['type'] == 'urltest') e.map,
      ];

  group('эмиссия из папки', () {
    test('правило отбирает членов той же папки', () {
      final auto = AutoSelectSpec(
        id: 'a',
        tag: 'Мой авто',
        label: 'Мой авто',
        membership: const RuleMembers(include: 'DE|NL'),
      );
      final f = folder([
        vless('u1', '1.1.1.1', 'DE-1'),
        vless('u2', '2.2.2.2', 'NL-1'),
        vless('u3', '3.3.3.3', 'US-1'),
        auto,
      ]);
      final ctx = _FakeCtx();
      f.build(ctx);

      final ut = urltests(ctx);
      expect(ut, hasLength(1));
      // Теги — ИТОГОВЫЕ, с префиксом папки.
      expect(ut.single['outbounds'], ['F: DE-1', 'F: NL-1']);
      expect(ut.single['tag'], 'F: Мой авто');
    });

    test('exclude вычитает из include', () {
      final auto = AutoSelectSpec(
        id: 'a',
        tag: 'Grp',
        label: 'Grp',
        membership: const RuleMembers(include: 'EU', exclude: 'slow'),
      );
      final ctx = _FakeCtx();
      folder([
        vless('u1', '1.1.1.1', 'EU-fast'),
        vless('u2', '2.2.2.2', 'EU-slow'),
        auto,
      ]).build(ctx);
      expect(urltests(ctx).single['outbounds'], ['F: EU-fast']);
    });

    test('пустое правило = все члены папки', () {
      final ctx = _FakeCtx();
      folder([
        vless('u1', '1.1.1.1', 'A'),
        vless('u2', '2.2.2.2', 'B'),
        AutoSelectSpec(id: 'a', tag: 'All', label: 'All'),
      ]).build(ctx);
      expect(urltests(ctx).single['outbounds'], ['F: A', 'F: B']);
    });

    test('явный список — пары на сырые теги членов, итог — финальные теги',
        () {
      final auto = AutoSelectSpec(
        id: 'a',
        tag: 'Grp',
        label: 'Grp',
        membership: const ExplicitMembers([
          NodeLink(folderId: 'f1', tag: 'B'),
          // член без folder_id внутри папки — свой контейнер (NODE_LINK §5.1 № 8)
          NodeLink(tag: 'A'),
        ]),
      );
      final ctx = _FakeCtx();
      folder([
        vless('u1', '1.1.1.1', 'A'),
        vless('u2', '2.2.2.2', 'B'),
        auto,
      ]).build(ctx);
      // Порядок — списка, а не папки.
      expect(urltests(ctx).single['outbounds'], ['F: B', 'F: A']);
      expect(ctx.warnings, isEmpty);
    });

    test('отсутствующий член отсекается с warning, группа живёт', () {
      final auto = AutoSelectSpec(
        id: 'a',
        tag: 'Grp',
        label: 'Grp',
        membership: const ExplicitMembers([
          NodeLink(folderId: 'f1', tag: 'gone'),
          NodeLink(folderId: 'f1', tag: 'B'),
          NodeLink(folderId: 'other-folder', tag: 'A'),
        ]),
      );
      final ctx = _FakeCtx();
      folder([
        vless('u1', '1.1.1.1', 'A'),
        vless('u2', '2.2.2.2', 'B'),
        auto,
      ]).build(ctx);
      expect(urltests(ctx).single['outbounds'], ['F: B']);
      // Контракт 1.1.67 (§63) — запись отчёта сборки с кодом
      // group_member_dropped {tag, member}, одна на выбывшего члена.
      expect(ctx.warnings, [
        'Group F: Grp: gone left the group [group_member_dropped]',
        'Group F: Grp: A left the group [group_member_dropped]',
      ]);
    });

    test('явный состав без единого члена — группа не эмитится, с warning', () {
      final auto = AutoSelectSpec(
        id: 'a',
        tag: 'Grp',
        label: 'Grp',
        membership: const ExplicitMembers([NodeLink(folderId: 'f1', tag: 'gone')]),
      );
      final ctx = _FakeCtx();
      folder([vless('u1', '1.1.1.1', 'A'), auto]).build(ctx);
      expect(urltests(ctx), isEmpty);
      expect(ctx.entries, hasLength(1));
      expect(ctx.warnings.last,
          contains('was skipped: none of its members resolved'));
    });

    test('выключенный член отсекается, как отсутствующий', () {
      final auto = AutoSelectSpec(
        id: 'a',
        tag: 'Grp',
        label: 'Grp',
        membership: const ExplicitMembers([
          NodeLink(folderId: 'f1', tag: 'A'),
          NodeLink(folderId: 'f1', tag: 'B'),
        ]),
      );
      final f = folder([
        vless('u1', '1.1.1.1', 'A'),
        vless('u2', '2.2.2.2', 'B'),
        auto,
      ]);
      final off = f.copyWith(members: [
        f.members[0].copyWith(enabled: false),
        f.members[1],
        f.members[2],
      ]);
      final ctx = _FakeCtx();
      off.build(ctx);
      expect(urltests(ctx).single['outbounds'], ['F: B']);
      expect(ctx.warnings.single,
          'Group F: Grp: A left the group [group_member_dropped]');
    });

    test('пустой пул → группа НЕ эмитится (пустой urltest роняет ядро)', () {
      final auto = AutoSelectSpec(
        id: 'a',
        tag: 'Grp',
        label: 'Grp',
        membership: const RuleMembers(include: 'НЕТ-ТАКИХ'),
      );
      final ctx = _FakeCtx();
      folder([vless('u1', '1.1.1.1', 'A'), auto]).build(ctx);
      expect(urltests(ctx), isEmpty);
      // Сами серверы при этом на месте.
      expect(ctx.entries, hasLength(1));
      // §675 — снятие названо и у правила, не только у явного состава.
      expect(ctx.warnings, [
        'Auto node "F: Grp" was skipped: it has no members, an empty group '
            'would stop the VPN core',
      ]);
    });

    test('§675 — пустая папка: группа снята с тем же warning', () {
      final auto = AutoSelectSpec(
        id: 'a',
        tag: 'Grp',
        label: 'Grp',
        membership: const RuleMembers(),
      );
      final ctx = _FakeCtx();
      folder([auto]).build(ctx);
      expect(urltests(ctx), isEmpty);
      expect(ctx.warnings.single, contains('it has no members'));
    });

    test('группа попадает в selector, но не в ✨auto', () {
      final ctx = _FakeCtx();
      folder([
        vless('u1', '1.1.1.1', 'A'),
        AutoSelectSpec(id: 'a', tag: 'G', label: 'G'),
      ]).build(ctx);
      expect(ctx.selectorTags, contains('F: G'));
      // urltest внутри urltest — вложенность без пользы.
      expect(ctx.autoTags, isNot(contains('F: G')));
    });

    test('группа не берёт в пул другую группу', () {
      final ctx = _FakeCtx();
      folder([
        vless('u1', '1.1.1.1', 'A'),
        AutoSelectSpec(id: 'g1', tag: 'G1', label: 'G1'),
        AutoSelectSpec(id: 'g2', tag: 'G2', label: 'G2'),
      ]).build(ctx);
      for (final u in urltests(ctx)) {
        expect(u['outbounds'], ['F: A']);
      }
    });

    test('§611 — passive_check не эмитится (ядро lx.12 удалило ключ)', () {
      final ctx = _FakeCtx();
      folder([
        vless('u1', '1.1.1.1', 'A'),
        AutoSelectSpec(id: 'a', tag: 'G', label: 'G'),
      ]).build(ctx);
      expect(urltests(ctx).single.containsKey('passive_check'), isFalse);
    });

    test('выключенная папка не эмитит ничего', () {
      final ctx = _FakeCtx();
      folder([
        vless('u1', '1.1.1.1', 'A'),
        AutoSelectSpec(id: 'a', tag: 'G', label: 'G'),
      ], enabled: false)
          .build(ctx);
      expect(ctx.entries, isEmpty);
    });
  });

  group('хранение', () {
    test('переживает запись kind: auto в sources[] (правило)', () {
      final auto = AutoSelectSpec(
        id: 'a',
        tag: 'Мой авто',
        label: 'Мой авто',
        membership: const RuleMembers(include: '🇩🇪|🇳🇱'),
      );
      final folder = FolderServers(
        id: 'f1',
        name: 'F',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [FolderMember.auto(auto)],
      );
      final back =
          (sourceFromRecord(sourceToRecord(folder)).value! as FolderServers)
              .members
              .single;
      final n = back.node;
      expect(n, isA<AutoSelectSpec>());
      // Подпись группы — её тег: запись kind: auto отдельной подписи не несёт.
      expect(n!.tag, 'Мой авто');
      expect(n.label, 'Мой авто');
      expect((n as AutoSelectSpec).membership,
          isA<RuleMembers>().having((r) => r.include, 'include', '🇩🇪|🇳🇱'));
    });

    test('явный состав переживает запись парами, корневой член — парой папки',
        () {
      final auto = AutoSelectSpec(
        id: 'a',
        tag: 'auto',
        label: 'auto',
        membership: const ExplicitMembers([
          NodeLink(folderId: 'f1', tag: 'pa,ss%word'),
          NodeLink(tag: 'Б'),
        ]),
      );
      final folder = FolderServers(
        id: 'f1',
        name: 'F',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [FolderMember.auto(auto)],
      );
      final record = sourceToRecord(folder);
      expect(((record['nodes'] as List).single as Map)['group']['members'], [
        // Контракт 1.1.191 — член группы пишется с видом (`type: node`).
        {'type': 'node', 'folder_id': 'f1', 'tag': 'pa,ss%word'},
        {'type': 'node', 'folder_id': 'f1', 'tag': 'Б'},
      ]);
      final back = (sourceFromRecord(record).value! as FolderServers)
          .members
          .single
          .node as AutoSelectSpec;
      expect((back.membership as ExplicitMembers).members, const [
        NodeLink(folderId: 'f1', tag: 'pa,ss%word'),
        NodeLink(folderId: 'f1', tag: 'Б'),
      ]);
    });
  });

  group('§565 — род selector', () {
    AutoSelectSpec manual({String def = 'B'}) => AutoSelectSpec(
          id: 's',
          tag: 'Pick',
          label: 'Pick',
          genus: GroupGenus.manual,
          membership: const ExplicitMembers([
            NodeLink(folderId: 'f1', tag: 'A'),
            NodeLink(folderId: 'f1', tag: 'B'),
          ]),
          manualDefault: def,
        );

    Map<String, dynamic> selectorOf(_FakeCtx c) => c.entries
        .map((e) => e.map)
        .singleWhere((m) => m['tag'] == 'F: Pick');

    test('тело ядра: type selector, состав и default итоговыми тегами', () {
      final ctx = _FakeCtx();
      folder([
        vless('u1', '1.1.1.1', 'A'),
        vless('u2', '2.2.2.2', 'B'),
        manual(),
      ]).build(ctx);
      final m = selectorOf(ctx);
      expect(m['type'], GroupGenus.manual);
      expect(m['outbounds'], ['F: A', 'F: B']);
      expect(m['default'], 'F: B');
      expect(m.containsKey('url'), isFalse);
      expect(m.containsKey('passive_check'), isFalse,
          reason: 'у ручного рода пробы нет, ядро отвергло бы поле');
      expect(ctx.selectorTags, contains('F: Pick'));
      expect(ctx.warnings, isEmpty);
    });

    test('выпавший default снят, ядро возьмёт первого; код один', () {
      final ctx = _FakeCtx();
      folder([
        vless('u1', '1.1.1.1', 'A'),
        manual(),
      ]).build(ctx);
      final m = selectorOf(ctx);
      expect(m['outbounds'], ['F: A']);
      expect(m.containsKey('default'), isFalse);
      expect(ctx.warnings.where((w) => w.contains('group_member_dropped')),
          hasLength(1));
      // §612 (контракт 1.1.112) — снятие умолчания называет свой код.
      expect(ctx.codes.map((w) => w.code), ['group_default_dropped']);
    });

    test('default вне состава назван кодом', () {
      final ctx = _FakeCtx();
      folder([
        vless('u1', '1.1.1.1', 'A'),
        vless('u2', '2.2.2.2', 'B'),
        manual(def: 'Z'),
      ]).build(ctx);
      expect(selectorOf(ctx).containsKey('default'), isFalse);
      // §612 (контракт 1.1.112) — `group_default_dropped {tag, default}`,
      // адресат — группа.
      expect(ctx.warnings, isEmpty);
      final w = ctx.codes.single;
      expect(w.code, 'group_default_dropped');
      expect(w.params, {'tag': selectorOf(ctx)['tag'], 'default': 'Z'});
      expect(w.ownerTag, selectorOf(ctx)['tag']);
    });

    test('urltest из источника: тело разбора — объявленное, ядру — полное',
        () {
      final g = AutoSelectSpec(
        id: 'u',
        tag: 'U',
        label: 'U',
        params: const AutoSelectParams(url: 'http://x.example'),
        sourceParamKeys: const {'url'},
      );
      final raw = g.emit(TemplateVars.empty).map;
      expect(raw.keys, ['tag', 'type', 'outbounds', 'url']);
      final core = g.coreEntry(g.emit(TemplateVars.empty)).map;
      expect(core.keys.toList(), [
        'tag', 'type', 'outbounds', ...const AutoSelectParams().toJson().keys,
      ]);
      expect(core['url'], 'http://x.example');
    });
  });
  group('§675 — свёртка Auto и гейты пула', () {
    AutoSelectSpec all() => AutoSelectSpec(
          id: 'a',
          tag: 'Grp',
          label: 'Grp',
          membership: const RuleMembers(),
        );

    test('свёртка Auto: группа собрана, но недостижима — warning один', () {
      final f = FolderServers(
        id: 'f1',
        name: 'F',
        enabled: true,
        tagPrefix: 'F:',
        detourPolicy: const DetourPolicy(),
        replace: const SourceReplace(mode: ReplaceMode.auto, tag: 'X'),
        members: [
          FolderMember(raw: vless('u1', '1.1.1.1', 'A')),
          FolderMember.auto(all()),
        ],
      );
      final ctx = _FakeCtx();
      f.build(ctx);
      expect(urltests(ctx), hasLength(1));
      expect(ctx.warnings, [
        'Auto node "F: Grp" is unreachable: its source is replaced with an '
            'Auto group, which does not include auto nodes',
      ]);
    });

    test('свёртка с селектором — warning нет', () {
      final f = FolderServers(
        id: 'f1',
        name: 'F',
        enabled: true,
        tagPrefix: 'F:',
        detourPolicy: const DetourPolicy(),
        replace: const SourceReplace(mode: ReplaceMode.both, tag: 'X'),
        members: [
          FolderMember(raw: vless('u1', '1.1.1.1', 'A')),
          FolderMember.auto(all()),
        ],
      );
      final ctx = _FakeCtx();
      f.build(ctx);
      expect(ctx.warnings, isEmpty);
    });

    // `hop` — цель личного detour члена `exit` той же папки (isChainLink);
    // `ts` — Tailscale без exit node.
    FolderServers gated(DetourPolicy policy) => FolderServers(
          id: 'f1',
          name: 'F',
          enabled: true,
          tagPrefix: '',
          detourPolicy: policy,
          members: [
            FolderMember(raw: vless('u1', '1.1.1.1', 'hop')),
            FolderMember(
                raw: vless('u2', '2.2.2.2', 'exit'),
                detour: const NodeLink(folderId: 'f1', tag: 'hop')),
            FolderMember(
              raw: '',
              node: TailscaleSpec(
                  id: 'ts', tag: 'ts', label: 'ts', body: {'auth_key': 'k'}),
            ),
            FolderMember.auto(all()),
          ],
        );

    test('политика off: звена и Tailscale без exit в пуле нет', () {
      final ctx = _FakeCtx();
      gated(const DetourPolicy()).build(ctx);
      // Оба эмитированы — законные цели detour, но не члены пула.
      expect(ctx.entries.map((e) => e.tag), containsAll(['hop', 'ts']));
      expect(urltests(ctx).single['outbounds'], ['exit']);
    });

    test('Register detour servers on: звено в пуле, Tailscale — нет', () {
      final ctx = _FakeCtx();
      gated(const DetourPolicy(registerDetourServers: true)).build(ctx);
      expect(urltests(ctx).single['outbounds'], ['hop', 'exit']);
    });
  });
}
