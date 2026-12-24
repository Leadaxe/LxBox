import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart'
    show SubscriptionEntry;
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_warning.dart' show RegistryWarning;
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/validation.dart';
import 'package:lxbox/screens/subscription_detail_screen/widgets/node_notifications_view.dart'
    show mergeGroupSubstitutions;
import 'package:lxbox/screens/subscriptions_screen/entry_warnings.dart';
import 'package:lxbox/services/l10n/get_local_text.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/main_direction_guard.dart';
import 'package:lxbox/services/contract/registry_warning.dart';
import 'package:lxbox/models/source_replace.dart';

import '../parser/engine_test_setup.dart';

/// §248/§274 — detour-Направления в билдере. §274 сменил семантику isDetour с
/// «роли» на «разрешение»: block-опция совместима с detour, route_final и
/// custom-rule могут целиться в detour-Направление, fallback пустого Направления един
/// для всех — [block, direct-out] c default=block (§201/§274). Остались:
/// autoTag-алиас, AWG→WG advisory.
/// §254 — detour-циклы рвал не билдер, а детектор в validateConfig: fatal
/// DetourCycle с минимальным набором виновников. §393 A4 сменил политику на
/// лаунчерную: финальный граф-санитайзер (`sanitizeOutboundGraph`) ЧИНИТ граф
/// ДО валидатора — деградирует один элемент с warning, §254-fatal остаётся
/// последним рубежом на неразруленное (группа тестов «§254/§393 A4»).
/// Harness — как в direction_groups_test.dart (настоящий buildConfig,
/// directions из settings).
void main() {
  // §480 — разбор исполняет секции реестра; без них конвейера нет вовсе
  // (критерий 7 спеки 480).
  setUpAll(loadEngineSections);

  // Служебные outbound'ы — ОБА, как в боевом `wizard_template.json`
  // (`magic_nodes.direct`/`magic_nodes.block`): `includeBlock` и пустой
  // block-fallback кладут в состав селектора тег `block`, и без его записи
  // фикстура описывала бы конфиг, которого билдер не собирает. Граф-санитайзер
  // (§393 A4) считает живость по ФАКТУ записи — как `validator.dart`.
  WizardTemplate template() => WizardTemplate(
        groupTemplates: GroupTemplates(),
        vars: const [],
        varSections: const [],
        config: {
          'outbounds': [
            {'tag': 'direct-out', 'type': 'direct'},
            {'tag': 'block', 'type': 'block'},
          ],
          'route': {'rules': []},
        },
        selectableRules: const [],
        dnsOptions: const {},
        pingOptions: const {},
        speedTestOptions: const {},
      );

  // Одиночный UserServer с VLESS-нодами [names] и общей detour-политикой.
  UserServer vlessServer({
    required String id,
    required List<String> names,
    DetourPolicy policy = DetourPolicy.defaults,
  }) =>
      UserServer(
        id: id,
        name: id,
        enabled: true,
        tagPrefix: '',
        detourPolicy: policy,
        origin: UserSource.paste,
        nodes: [
          for (final n in names)
            parseUri('vless://u-$id@h-$id.com:443?type=ws&security=tls#$n')!,
        ],
      );

  Future<BuildResult> build(List<ServerList> lists, List<Direction> directions,
      {String routeFinal = ''}) async {
    final r = await buildConfig(
      lists: lists,
      template: template(),
      settings: BuildSettings(directions: directions, routeFinal: routeFinal),
    );
    expect(r.validation.isOk, true, reason: r.validation.issues.join('\n'));
    return r;
  }

  List<Map<String, dynamic>> outs(BuildResult r) =>
      (r.config['outbounds'] as List).cast<Map<String, dynamic>>();

  Map<String, dynamic> byTag(BuildResult r, String tag) =>
      outs(r).firstWhere((o) => o['tag'] == tag);

  group('§274 — block-опция и пустой fallback', () {
    test('block эмитится у detour-Направления при includeBlock=true', () async {
      // §274 — запрет detour×includeBlock снят (isDetour = разрешение, не
      // роль): block-опция эмитится в селектор detour-Направления как у обычного.
      final r = await build([
        vlessServer(id: 'u', names: ['A']),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2', label: 'Relay', isDetour: true, includeBlock: true),
      ]);
      expect(byTag(r, 'vpn-2')['outbounds'], contains('block'));
      // У всех Направлений есть ноды → список пустых Направлений пуст.
      expect(r.directionsWithoutNodes, isEmpty);
    });

    test('пустое detour-Направление → [block, direct-out] c default=block + warning',
        () async {
      // §274 — detour-исключение §248 Q1 ([direct-out], «нет хопа») снято:
      // fallback пустого Направления единый для всех — блокировать по умолчанию,
      // direct остаётся доступной опцией.
      final r = await build([
        vlessServer(id: 'u', names: ['A']),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2',
            label: 'Relay',
            isDetour: true,
            nodeFilter: 'no-such-node'),
      ]);
      final vpn2 = byTag(r, 'vpn-2');
      expect(vpn2['outbounds'], ['block', 'direct-out']);
      expect(vpn2['default'], 'block');
      // Единый текст warning'а; displayLabel detour-Направления — с ⚙-префиксом.
      expect(
          r.emitWarnings,
          contains(contains(
              'Direction "⚙ Relay" (vpn-2): node filter matched no nodes')));
      // §274 — display-имя попадает в directionsWithoutNodes (SnackBar на
      // Home); Направление с нодами (Main) в список не попадает.
      expect(r.directionsWithoutNodes, ['⚙ Relay']);
    });

    test('пустой ОБЫЧНЫЙ Направление — прежний §201 [block, direct-out]', () async {
      final r = await build([
        vlessServer(id: 'u', names: ['A']),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(tag: 'vpn-2', label: 'X', nodeFilter: 'no-such-node'),
      ]);
      final vpn2 = byTag(r, 'vpn-2');
      expect(vpn2['outbounds'], ['block', 'direct-out']);
      expect(vpn2['default'], 'block');
      // §274 — display-имя пустого Направления в directionsWithoutNodes.
      expect(r.directionsWithoutNodes, ['X']);
      // Warning говорит правду: emptyFallback → default=block.
      expect(r.emitWarnings,
          contains(contains('traffic is blocked (default)')));
    });

    test(
        'include_direct × 0 нод: первая опция direct-out, warning честен '
        '(«goes direct», НЕ «blocked»)', () async {
      // Адверсарное ревью §274: [direct-out] непуст → emptyFallback НЕ
      // срабатывает, default не ставится, ядро берёт первую опцию =
      // direct-out. Текст warning обязан отражать фактический исход.
      final r = await build([
        vlessServer(id: 'u', names: ['A']),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2',
            label: 'X',
            includeDirect: true,
            nodeFilter: 'no-such-node'),
      ]);
      final vpn2 = byTag(r, 'vpn-2');
      expect(vpn2['outbounds'], ['direct-out']);
      expect(vpn2.containsKey('default'), isFalse);
      expect(r.emitWarnings,
          contains(contains('traffic goes direct (no VPN hop)')));
      expect(r.emitWarnings,
          isNot(contains(contains('traffic is blocked'))));
      expect(r.directionsWithoutNodes, ['X']);
    });

    test('негативные кейсы directionsWithoutNodes: не вина фильтра — не варним',
        () async {
      // (а) Пустой фильтр + есть ноды подписки → Направление берёт все ноды.
      final withNodes = await build([
        vlessServer(id: 'u', names: ['A']),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
      ]);
      expect(withNodes.directionsWithoutNodes, isEmpty);
      // (б) Непустой фильтр, но подписок нет вовсе (selectorTags пуст) —
      // 0 нод не вина фильтра, SnackBar не показываем.
      final noSubs = await build(<ServerList>[], [
        const Direction(tag: 'vpn-1', label: 'Main', nodeFilter: 'anything'),
      ]);
      expect(noSubs.directionsWithoutNodes, isEmpty);
      // (в) Пустой фильтр и нет подписок — тоже тишина.
      final emptyAll = await build(<ServerList>[], [
        const Direction(tag: 'vpn-1', label: 'Main'),
      ]);
      expect(emptyAll.directionsWithoutNodes, isEmpty);
    });
  });

  group('§254/§393 A4 — detour-циклы: разрывает санитайзер, не валидатор', () {
    // §254 ввёл fatal DetourCycle с минимальным набором виновников: билдер
    // цикл НЕ рвал, конфиг не собирался, юзер устранял причину сам.
    // §393 A4 привёл политику к лаунчеру (`outbound_graph_sanitize.go`):
    // финальный граф-санитайзер ЧИНИТ граф ДО валидатора — деградирует один
    // элемент с warning, а не отдаёт ядру конфиг, который оно отвергнет.
    // §254-fatal остался ПОСЛЕДНИМ рубежом на неразруленное: в сценариях ниже
    // он уже не срабатывает, `validation.isOk` — true.
    //
    // Что сохранилось от §254 — МИНИМАЛЬНОСТЬ: рвётся ровно то ребро, что
    // развязывает кольцо, невиновные соседи не страдают. «Минимальный набор
    // виновников» превратился в минимальность разорванных рёбер.
    //
    // Разделение труда внутри санитайзера:
    //   • правило 4 (`detour_group_cycle.go`) — узел, чей detour ведёт в
    //     группу, в состав которой он сам входит: ВОН ИЗ СОСТАВА, detour
    //     сохранён (fail-open);
    //   • правило 5 (`breakDependencyCycle`) — всё прочее кольцо: снимается
    //     detour у ноды с максимальным «весом» ребра.

    Future<BuildResult> buildRaw(
            List<ServerList> lists, List<Direction> directions) =>
        buildConfig(
          lists: lists,
          template: template(),
          settings: BuildSettings(directions: directions),
        );

    List<DetourCycle> cyclesOf(BuildResult r) =>
        r.validation.fatal.whereType<DetourCycle>().toList();

    test('прямой цикл: member.detour=C → член вон из состава, detour цел',
        () async {
      // §254 показывал fatal с culprit=[Relay Berlin]. Теперь тот же виновник
      // деградирует правилом 4: он выпадает из состава vpn-2, а detour —
      // осознанное решение пользователя — остаётся.
      final r = await buildRaw([
        vlessServer(
            id: 'u',
            names: ['Relay Berlin'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2'))),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2', label: 'Relay', isDetour: true, nodeFilter: 'Relay'),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(cyclesOf(r), isEmpty, reason: '§254-fatal больше не нужен');
      expect(byTag(r, 'Relay Berlin')['detour'], 'vpn-2',
          reason: 'fail-open: detour пользователя сохранён');
      // Контракт 1.1.221 — Направление опустело и ушло в block: вместо
      // `node_detour_through_group` — код заблокированного Направления,
      // Направление названо подписью, как в списке.
      expect(
          r.emitWarnings,
          contains('Direction ⚙ Relay is blocked: 1 node(s) blocked too: '
              'Relay Berlin [node_detour_through_blocked_direction]'));
      expect(r.emitWarnings,
          isNot(contains(contains('[node_detour_through_group]'))));
      // Единственный член ушёл → Направление в block-fallback (§201/§274).
      expect(byTag(r, 'vpn-2')['outbounds'], ['block', 'direct-out']);
      expect(byTag(r, 'vpn-2')['default'], 'block');
    });

    test('§615: кольцо узел→группа даёт запись у подписки (бейдж строки)',
        () async {
      final sub = SubscriptionServers(
        id: 'sub-1',
        name: 'Main',
        enabled: true,
        tagPrefix: '',
        detourPolicy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2')),
        url: 'https://example.com/sub',
        lastNodeCount: 2,
        nodes: [
          parseUri('vless://u-a@h-a.com:443?type=ws&security=tls#Relay A')!,
          parseUri('vless://u-b@h-b.com:443?type=ws&security=tls#Relay B')!,
        ],
      );
      final r = await buildRaw([
        sub,
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2', label: 'Relay', isDetour: true, nodeFilter: 'Relay'),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      final codes = r.sourceBuildCodes['sub-1'];
      expect(codes, hasLength(1), reason: 'одна запись на пару источник × группа');
      // Контракт 1.1.221 — vpn-2 опустел и заблокирован: код Направления в
      // блоке; `direction` — название, как его видит человек.
      expect(codes!.single.code, kNodeDetourThroughBlockedDirectionCode);
      expect(codes.single.params, {
        'direction': '⚙ Relay',
        'count': '2',
        'tags': 'Relay A, Relay B',
      });
      expect(codes.single.ownerTag, 'Main');
      expect(codes.single.renderEn(),
          'Direction ⚙ Relay is blocked: 2 node(s) blocked too');
      for (final tag in ['Relay A', 'Relay B']) {
        final mine = r.nodeBuildWarningsByEmittedTag[tag]!
            .whereType<RegistryWarning>()
            .map((w) => w.code)
            .toList();
        expect(mine, contains(kNodeDetourThroughBlockedDirectionCode));
        expect(mine, isNot(contains(kNodeDetourThroughGroupCode)));
      }

      final entry = SubscriptionEntry(list: sub);
      expect(entryWarningSummary(entry), isNull,
          reason: 'без кодов сборки у подписки нет уведомлений');
      final summary =
          entryWarningSummary(entry, sourceBuildCodes: r.sourceBuildCodes);
      expect(summary, isNotNull);
      expect(summary!.actionableCount, 1);
    });

    test('цикл через auto-двойник (detour=<tag>-auto) — тот же разрыв',
        () async {
      // Двойник держит те же ноды, что и селектор: узел выпадает из состава
      // двойника, тот пустеет и дропается, а висячий detour снимается
      // правилом 1 на следующей итерации фикспойнта — каскад, а не fatal.
      final r = await buildRaw([
        vlessServer(
            id: 'u',
            names: ['Relay Berlin'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2-auto'))),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2',
            label: 'Relay',
            isDetour: true,
            nodeFilter: 'Relay',
            auto: DirectionAuto()),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(cyclesOf(r), isEmpty);
      expect(outs(r).any((o) => o['tag'] == 'vpn-2-auto'), isFalse,
          reason: 'опустевший двойник дропнут');
      expect(byTag(r, 'Relay Berlin').containsKey('detour'), isFalse,
          reason: 'detour на дропнутый двойник снят каскадом');
      // §739 — снятый detour говорит кодом реестра, а не безадресной строкой.
      expect(r.emitWarnings, contains(contains('[detour_unavailable]')));
      // detour снят, узел идёт напрямую: «по-прежнему ходят через группу»
      // (`node_detour_through_group`) про него было бы ложью — записи нет.
      final mine = r.nodeBuildWarningsByEmittedTag['Relay Berlin']!
          .whereType<RegistryWarning>()
          .map((w) => w.code)
          .toList();
      expect(mine, contains(kDetourUnavailableCode));
      expect(mine, isNot(contains(kNodeDetourThroughGroupCode)));
      expect(r.buildCodes.map((w) => w.code),
          isNot(contains(kNodeDetourThroughGroupCode)));
      expect(r.emitWarnings, isNot(contains(contains('Detour removed'))));
      // Сам узел уцелел и остался опцией Направления.
      expect(byTag(r, 'vpn-2')['outbounds'], ['Relay Berlin']);
    });

    test(
        '§739 — detour источника на ВЫКЛЮЧЕННОЕ Направление: узлы остаются, '
        'detour снят, код detour_unavailable источнику', () async {
      final sub = vlessServer(
          id: 'u',
          names: ['Node A', 'Node B'],
          policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2')));
      final r = await buildRaw([
        sub,
        vlessServer(id: 'j', names: ['Jump']),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2',
            label: 'Relay',
            isDetour: true,
            nodeFilter: 'Jump',
            enabled: false),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(outs(r).any((o) => o['tag'] == 'vpn-2'), isFalse,
          reason: 'выключенного Направления в конфиге нет');
      for (final tag in ['Node A', 'Node B']) {
        expect(byTag(r, tag).containsKey('detour'), isFalse,
            reason: '$tag: detour снят, узел остался');
      }
      expect(r.emitWarnings, isNot(contains(contains('Detour removed'))));
      final lines =
          r.emitWarnings.where((w) => w.contains('[detour_unavailable]'));
      expect(lines, hasLength(1), reason: 'одна запись на пару источник × цель');
      expect(lines.single, contains('Node A, Node B'));

      final codes = r.sourceBuildCodes['u'];
      expect(codes, hasLength(1));
      expect(codes!.single.code, kDetourUnavailableCode);
      expect(codes.single.params['target'], 'vpn-2');
      expect(codes.single.params['count'], '2');
      expect(r.sourceBuildCodes.containsKey('j'), isFalse);

      // Бейдж строки источника в списке — по кодам сборки (§615).
      final summary = entryWarningSummary(SubscriptionEntry(list: sub),
          sourceBuildCodes: r.sourceBuildCodes);
      expect(summary, isNotNull);
      expect(summary!.actionableCount, 1);
    });

    test('транзитивный цикл через промежуточный узел — рвётся ОДНО ребро',
        () async {
      // Client ∈ vpn-2; Client→Mid→vpn-2. Кольцо идёт через detour ЧУЖОГО
      // узла (Mid), поэтому правило 4 сюда не лезет — работает правило 5.
      // Оба ребра развязывают цикл (равный score), тай-брейк
      // лексикографический даёт Client.
      final r = await buildRaw([
        vlessServer(
            id: 'c',
            names: ['Client'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'Mid'))),
        vlessServer(
            id: 'm',
            names: ['Mid'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2'))),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2',
            label: 'Relay',
            isDetour: true,
            nodeFilter: 'Client'),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(cyclesOf(r), isEmpty);
      expect(
          r.emitWarnings,
          contains(contains(
              'Dependency cycle through detour "Client" → "Mid"')));
      expect(byTag(r, 'Client').containsKey('detour'), isFalse);
      // Минимальность: второе ребро (Mid→vpn-2) не тронуто, состав цел.
      expect(byTag(r, 'Mid')['detour'], 'vpn-2');
      expect(byTag(r, 'vpn-2')['outbounds'], ['Client']);
    });

    test('цикл между Направлениями: A∈C1→C2, B∈C2→C1 — одно разорванное ребро',
        () async {
      final r = await buildRaw([
        vlessServer(
            id: 'a',
            names: ['Node A'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-3'))),
        vlessServer(
            id: 'b',
            names: ['Node B'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2'))),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2', label: 'C1', isDetour: true, nodeFilter: 'Node A'),
        const Direction(
            tag: 'vpn-3', label: 'C2', isDetour: true, nodeFilter: 'Node B'),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(cyclesOf(r), isEmpty);
      // Кольцо одно (A→C2→B→C1→A): рвётся РОВНО одно ребро (какое — тай-брейк,
      // оба симметричны), состав обоих Направлений уцелел.
      final broken = r.emitWarnings
          .where((w) => w.contains('Dependency cycle'))
          .toList();
      expect(broken, hasLength(1));
      expect(byTag(r, 'vpn-2')['outbounds'], ['Node A']);
      expect(byTag(r, 'vpn-3')['outbounds'], ['Node B']);
    });

    test('ссылка на ОБЫЧНОЕ Направление (Debug API-сценарий) — тот же разрыв',
        () async {
      final r = await buildRaw([
        vlessServer(
            id: 'u',
            names: ['Node X'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2'))),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(tag: 'vpn-2', label: 'Plain', nodeFilter: 'Node X'),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(cyclesOf(r), isEmpty);
      expect(
          r.emitWarnings,
          contains(contains(
              'Direction Plain is blocked: 1 node(s) blocked too: Node X '
              '[node_detour_through_blocked_direction]')));
      expect(byTag(r, 'Node X')['detour'], 'vpn-2');
    });

    test('флагман §248: relay в той же подписке под overrideDetour=C — '
        'вон из состава relay, клиенты невиновны', () async {
      // §254 отдавал это fatal'ом с culprit=relay; §393 A4 вернул
      // автоматическое выпутывание, но БЕЗ старого edge-strip'а: relay
      // выпадает из состава (и из auto-двойника), detour у всех троих цел.
      final r = await buildRaw([
        vlessServer(
            id: 'u',
            names: ['Relay Berlin', 'Client A', 'Client B'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2'))),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2',
            label: 'Relay',
            isDetour: true,
            nodeFilter: 'Relay',
            auto: DirectionAuto()),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(cyclesOf(r), isEmpty);
      // Виновник — только relay (единственный ЧЛЕН Направления); клиенты в
      // состав не входили и ничего не потеряли.
      // §612 (контракт 1.1.113) — `node_detour_through_group`: одна запись
      // на пару (источник, группа). Relay выброшен и из селектора
      // Направления, и из его auto-двойника — запись двойника слита с
      // записью Направления (одна строка, подпись Направления, без «…» в
      // шторке источника); узлы клиентов не названы.
      // Контракт 1.1.221 — Направление опустело целиком (и селектор, и
      // двойник): одна запись кода заблокированного Направления, на
      // Направление, а не на двойник; старого кода нет.
      // Контракт 1.1.222 — запись называет и клиентов: в состав они не
      // входили, но ходят через заблокированное Направление.
      final cyclicLines = r.emitWarnings
          .where((w) => w.contains('[node_detour_'))
          .toList();
      expect(cyclicLines, [
        'Direction ⚙ Relay is blocked: 3 node(s) blocked too: Relay Berlin, '
            'Client A, Client B [node_detour_through_blocked_direction]',
      ]);
      // Служебная строка санитайзера о том же событии снята.
      expect(r.emitWarnings, isNot(contains(contains('which is now blocked'))));
      expect(r.emitWarnings,
          isNot(contains(contains('no members left after graph sanitation'))));
      for (final tag in ['Relay Berlin', 'Client A', 'Client B']) {
        expect(
            r.nodeBuildWarningsByEmittedTag[tag]
                ?.whereType<RegistryWarning>()
                .where(
                    (w) => w.code == kNodeDetourThroughBlockedDirectionCode),
            hasLength(1),
            reason: '$tag: запись ложится в предупреждения узла (карточка)');
      }
      for (final tag in ['Relay Berlin', 'Client A', 'Client B']) {
        expect(byTag(r, tag)['detour'], 'vpn-2', reason: '$tag: detour цел');
      }
      expect(byTag(r, 'vpn-2')['outbounds'], ['block', 'direct-out'],
          reason: 'состав опустел → block-fallback (§201/§274)');
    });

    test('реальный кейс §254: флот∈C1→C2, одна нода∈C2→C1 — рвётся ребро '
        'ровно у неё, флот цел', () async {
      // Миниатюра device-кейса: 3 «BL»-ноды в vpn-2 детурят в vpn-3
      // (WARP IN); внутри vpn-3 одна AWG-нода по ошибке детурит обратно в
      // vpn-2, две MASQUE-ноды чисты. Это МЕРА МИНИМАЛЬНОСТИ, ради которой
      // §254 вообще появился: наивный «первое замыкающее ребро из DFS»
      // эталона отобрал бы detour у двух чистых BL-нод вместо одной виноватой
      // AWG, а транзитивное правило 4 выбросило бы весь флот из состава vpn-2
      // и увело бы Направление в block. Верный исход — один снятый detour.
      // §301 — фильтры case-insensitive: `BL Helsinki` содержал "in" и попал
      // бы и в vpn-3 (nodeFilter 'IN'), потому берём `BL Varna`.
      final r = await buildRaw([
        vlessServer(
            id: 'bl',
            names: ['BL Sofia', 'BL Zagreb', 'BL Varna'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-3'))),
        vlessServer(id: 'in1', names: ['IN Masque A']),
        vlessServer(id: 'in2', names: ['IN Masque B']),
        vlessServer(
            id: 'awg',
            names: ['IN Awg'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2'))),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2', label: 'BL', isDetour: true, nodeFilter: 'BL'),
        const Direction(
            tag: 'vpn-3', label: 'WARP IN', isDetour: true, nodeFilter: 'IN'),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(cyclesOf(r), isEmpty);
      // Ровно одна деградация, и та — у виноватой ноды.
      final degraded =
          r.emitWarnings.where((w) => w.contains('Dependency cycle')).toList();
      expect(degraded, hasLength(1));
      expect(degraded.single, contains('"IN Awg"'));
      expect(byTag(r, 'IN Awg').containsKey('detour'), isFalse);
      // Флот не тронут: ни detour'ы, ни состав vpn-2, ни упоминание в логе.
      for (final tag in ['BL Sofia', 'BL Zagreb', 'BL Varna']) {
        expect(byTag(r, tag)['detour'], 'vpn-3', reason: '$tag невиновен');
      }
      expect(byTag(r, 'vpn-2')['outbounds'],
          ['BL Sofia', 'BL Zagreb', 'BL Varna']);
      expect(degraded.single, isNot(contains('BL Sofia')));
    });

    test('линейная цепочка Направлений C1→C2→C3 без замыкания → ok', () async {
      // Регрессия device-кейса ПОСЛЕ устранения виновника: [BL]→WARP IN→
      // наружу, WARP OUT→[BL] — ацикличная цепочка, санитайзер молчит.
      final r = await build([
        vlessServer(
            id: 'out',
            names: ['OUT Warp'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-3'))),
        vlessServer(
            id: 'bl',
            names: ['BL Sofia', 'BL Zagreb'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-4'))),
        vlessServer(id: 'in1', names: ['IN Masque'])
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2', label: 'OUT', isDetour: true, nodeFilter: 'OUT'),
        const Direction(
            tag: 'vpn-3', label: 'BL', isDetour: true, nodeFilter: 'BL'),
        const Direction(
            tag: 'vpn-4', label: 'WARP IN', isDetour: true, nodeFilter: 'IN'),
      ]);
      expect(byTag(r, 'BL Sofia')['detour'], 'vpn-4');
      expect(byTag(r, 'OUT Warp')['detour'], 'vpn-3');
      expect(r.emitWarnings, isNot(contains(contains('Dependency cycle'))));
      expect(r.emitWarnings,
          isNot(contains(contains('[node_detour_through_group]'))));
    });

    test('два независимых кольца → два разрыва, по одному на кольцо', () async {
      // Смысл сценария §254 («два issue, по culprit на каждое») сохранён:
      // независимые кольца обрабатываются независимо, ни одно не глотает
      // другое — просто мера теперь в разорванных рёбрах, а не в issue.
      final r = await buildRaw([
        vlessServer(
            id: 'x',
            names: ['Node X'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2'))),
        vlessServer(
            id: 'y',
            names: ['Node Y'],
            policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-3'))),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2', label: 'C1', isDetour: true, nodeFilter: 'Node X'),
        const Direction(
            tag: 'vpn-3', label: 'C2', isDetour: true, nodeFilter: 'Node Y'),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(cyclesOf(r), isEmpty);
      // По одному разрыву на кольцо — оба узла названы, ни один не пропущен.
      // §612 — запись на пару (источник, группа): узел каждого кольца назван
      // только в записях своей группы.
      final degraded = r.emitWarnings
          .where((w) => w.contains('[node_detour_through_blocked_direction]'))
          .toList();
      expect(degraded.where((w) => w.contains(': Node X [')), isNotEmpty);
      expect(degraded.where((w) => w.contains(': Node Y [')), isNotEmpty);
      expect(degraded.where((w) => w.contains('Node X') && w.contains('Node Y')),
          isEmpty);
      // Оба Направления опустели → block-fallback, оба уцелели как цели правил.
      for (final tag in ['vpn-2', 'vpn-3']) {
        expect(byTag(r, tag)['outbounds'], ['block', 'direct-out']);
        expect(byTag(r, tag)['default'], 'block');
      }
    });
  });

  group('§274/§248 — custom-rule на detour-Направление и омонимия', () {
    test('custom-rule на detour-Направление → конфиг валиден (штатно, §274)',
        () async {
      // §274 — isDetour это разрешение, не роль: detour-Направление остаётся
      // валидной целью custom-rule outbound. Селектор vpn-2 в конфиге
      // существует, валидатор доволен, ссылку никто не «чинит».
      final r = await buildConfig(
        lists: [vlessServer(id: 'u', names: ['A'])],
        template: template(),
        settings: BuildSettings(
          directions: const [
            Direction(tag: 'vpn-1', label: 'Main'),
            Direction(tag: 'vpn-2', label: 'Relay', isDetour: true),
          ],
          customRules: [
            CustomRuleTree.flat(
                name: 'Pin', domains: const ['x.com'], outbound: 'vpn-2'),
          ],
        ),
      );
      expect(r.validation.isOk, true,
          reason: r.validation.issues.join('\n'));
    });

    test('омоним: member.detour=тёзка Направления → интра-ребро на члена', () async {
      // Член папки носит сырой тег 'vpn-2' — тёзка detour-Направления. Ссылка
      // member B на него — пара {f1, vpn-2} (D-112): резолв в финальный тег
      // 'hm- vpn-2', Направление ни при чём — edge-strip рёбер не трогает.
      final folder = FolderServers(
        id: 'f1',
        name: 'Homonym',
        enabled: true,
        tagPrefix: 'hm-',
        detourPolicy: DetourPolicy.defaults,
        members: [
          FolderMember(raw: 'vless://u@h.com:443?type=ws&security=tls#vpn-2'),
          FolderMember(
              raw: 'vless://u2@h2.com:443?type=ws&security=tls#node-b',
              detour: const NodeLink(folderId: 'f1', tag: 'vpn-2')),
        ],
      );
      final r = await build([
        folder,
        vlessServer(id: 'x', names: ['Exit Node']),
      ], [
        const Direction(tag: 'vpn-1', label: 'Main'),
        const Direction(
            tag: 'vpn-2', label: 'Relay', isDetour: true, nodeFilter: 'Exit'),
      ]);
      expect(byTag(r, 'hm- node-b')['detour'], 'hm- vpn-2');
      expect(r.emitWarnings, isNot(contains(contains('removed detour'))));
      expect(r.emitWarnings, isNot(contains(contains('routing loop'))));
    });
  });

  group('§274 — route_final может быть detour-Направлением', () {
    test('route_final=detour-Направление остаётся, warning отсутствует', () async {
      // §274 — вычитание detour-тегов из validFinals снято: detour-Направление —
      // валидная rules-мишень, route.final не переключается на vpn-1.
      final r = await build(
        [vlessServer(id: 'u', names: ['A'])],
        [
          const Direction(tag: 'vpn-1', label: 'Main'),
          const Direction(tag: 'vpn-2', label: 'Relay', isDetour: true),
        ],
        routeFinal: 'vpn-2',
      );
      expect((r.config['route'] as Map)['final'], 'vpn-2');
      expect(
          r.emitWarnings, isNot(contains(contains('is a detour direction'))));
      expect(
          r.emitWarnings, isNot(contains(contains('switched to vpn-1'))));
    });

    test('route_final=auto-двойник detour-Направления остаётся (двойник эмитится)',
        () async {
      // auto включён и ноды есть → 'vpn-2-auto' реально эмитится (§219) и
      // потому валидная мишень.
      final r = await build(
        [vlessServer(id: 'u', names: ['A'])],
        [
          const Direction(tag: 'vpn-1', label: 'Main'),
          const Direction(
              tag: 'vpn-2',
              label: 'Relay',
              isDetour: true,
              auto: DirectionAuto()),
        ],
        routeFinal: 'vpn-2-auto',
      );
      expect((r.config['route'] as Map)['final'], 'vpn-2-auto');
      expect(
          r.emitWarnings, isNot(contains(contains('is a detour direction'))));
    });

    test('route_final=НЕэмитящийся auto-двойник (0 нод) → vpn-1 + warning',
        () async {
      // §219 — auto-двойник без нод не эмитится, ссылка на него висячая:
      // деградация «no longer exists — switched to vpn-1» осталась (§274
      // снял только detour-запрет, не гейт по фактическим outbounds).
      final r = await build(
        [vlessServer(id: 'u', names: ['A'])],
        [
          const Direction(tag: 'vpn-1', label: 'Main'),
          const Direction(
              tag: 'vpn-2',
              label: 'Relay',
              isDetour: true,
              nodeFilter: 'no-such-node',
              auto: DirectionAuto()),
        ],
        routeFinal: 'vpn-2-auto',
      );
      expect((r.config['route'] as Map)['final'], 'vpn-1');
      expect(
          r.emitWarnings,
          contains(contains(
              'Route final "vpn-2-auto" no longer exists — switched to '
              'vpn-1')));
    });

    test('route_final=обычное Направление остаётся как есть', () async {
      final r = await build(
        [vlessServer(id: 'u', names: ['A'])],
        [
          const Direction(tag: 'vpn-1', label: 'Main'),
          const Direction(tag: 'vpn-2', label: 'Plain'),
        ],
        routeFinal: 'vpn-2',
      );
      expect((r.config['route'] as Map)['final'], 'vpn-2');
    });
  });

  // Контракт 1.1.221 — Направление, из которого правило 4 вынуло все
  // серверы: узлам через него — код исхода (block / direct) вместо
  // `node_detour_through_group`; `direction` — название Направления.
  group('опустевшее Направление — код исхода', () {
    Future<BuildResult> buildRaw(
            List<ServerList> lists, List<Direction> directions) =>
        buildConfig(
          lists: lists,
          template: template(),
          settings: BuildSettings(directions: directions),
        );

    List<RegistryWarning> codesOf(BuildResult r, String node) =>
        (r.nodeBuildWarningsByEmittedTag[node] ?? const [])
            .whereType<RegistryWarning>()
            .where((w) => w.code.startsWith('node_detour_'))
            .toList();

    UserServer fa(List<String> names) => vlessServer(
        id: 'FA',
        names: names,
        policy: const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2')));

    test('Include direct-out выключен → Направление в block, код блокировки',
        () async {
      final r = await buildRaw([
        fa(['⚡ FA1', '⚡ FA2']),
      ], [
        const Direction(tag: 'vpn-1', label: 'VPN ①'),
        const Direction(
            tag: 'vpn-2', label: 'VPN ②', isDetour: true, nodeFilter: 'FA'),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(byTag(r, 'vpn-2')['outbounds'], ['block', 'direct-out']);
      final w = r.sourceBuildCodes['FA']!.single;
      expect(w.code, kNodeDetourThroughBlockedDirectionCode);
      expect(w.params, {
        'direction': '⚙ VPN ②',
        'count': '2',
        'tags': '⚡ FA1, ⚡ FA2',
      });
      for (final n in ['⚡ FA1', '⚡ FA2']) {
        expect(codesOf(r, n).map((w) => w.code),
            [kNodeDetourThroughBlockedDirectionCode]);
      }
      expect(r.buildCodes.where((w) => w.code == kNodeDetourThroughGroupCode),
          isEmpty);
      expect(
          r.emitWarnings,
          contains('Direction ⚙ VPN ② is blocked: 2 node(s) blocked too: '
              '⚡ FA1, ⚡ FA2 [node_detour_through_blocked_direction]'));
    });

    test('Include direct-out включён → остался только direct, код «напрямую»',
        () async {
      final r = await buildRaw([
        fa(['⚡ FA1']),
      ], [
        const Direction(tag: 'vpn-1', label: 'VPN ①'),
        const Direction(
            tag: 'vpn-2',
            label: 'VPN ②',
            isDetour: true,
            nodeFilter: 'FA',
            includeDirect: true),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(byTag(r, 'vpn-2')['outbounds'], ['direct-out']);
      final w = r.sourceBuildCodes['FA']!.single;
      expect(w.code, kNodeDetourDirectionNowDirectCode);
      expect(w.params,
          {'direction': '⚙ VPN ②', 'count': '1', 'tags': '⚡ FA1'});
      expect(codesOf(r, '⚡ FA1').map((w) => w.code),
          [kNodeDetourDirectionNowDirectCode]);
      expect(
          r.emitWarnings,
          contains('Direction ⚙ VPN ② has no servers: 1 node(s) go directly: '
              '⚡ FA1 [node_detour_direction_now_direct]'));
    });

    test('в Направлении остался другой сервер → прежний код, group = тег',
        () async {
      final r = await buildRaw([
        fa(['⚡ FA1']),
        vlessServer(id: 'free', names: ['FA free']),
      ], [
        const Direction(tag: 'vpn-1', label: 'VPN ①'),
        const Direction(
            tag: 'vpn-2', label: 'VPN ②', isDetour: true, nodeFilter: 'FA'),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(byTag(r, 'vpn-2')['outbounds'], ['FA free']);
      final w = r.sourceBuildCodes['FA']!.single;
      expect(w.code, kNodeDetourThroughGroupCode);
      expect(w.params['group'], 'vpn-2');
      expect(codesOf(r, '⚡ FA1').map((w) => w.code),
          [kNodeDetourThroughGroupCode]);
    });

    test('двойник -auto при живом Направлении → прежний код по двойнику',
        () async {
      // Узел ходит через двойник и вынут только из него; в селекторе
      // Направления он остаётся, Направление живо.
      final r = await buildRaw([
        vlessServer(
            id: 'FA',
            names: ['⚡ FA1'],
            policy:
                const DetourPolicy(overrideDetour: NodeLink(tag: 'vpn-2-auto'))),
        vlessServer(id: 'free', names: ['FA free']),
      ], [
        const Direction(tag: 'vpn-1', label: 'VPN ①'),
        const Direction(
            tag: 'vpn-2',
            label: 'VPN ②',
            isDetour: true,
            nodeFilter: 'FA',
            auto: DirectionAuto()),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      final w = r.sourceBuildCodes['FA']!.single;
      expect(w.code, kNodeDetourThroughGroupCode);
      expect(w.params['group'], 'vpn-2-auto');
      // detour остался — старый код на месте.
      expect(byTag(r, '⚡ FA1')['detour'], 'vpn-2-auto');
      expect(
          r.nodeBuildWarningsByEmittedTag['⚡ FA1']!
              .whereType<RegistryWarning>()
              .map((w) => w.code),
          contains(kNodeDetourThroughGroupCode));
    });

    test('Направление с автовыбором опустело целиком → одна запись нового кода',
        () async {
      final r = await buildRaw([
        fa(['⚡ FA1', '⚡ FA2']),
      ], [
        const Direction(tag: 'vpn-1', label: 'VPN ①'),
        const Direction(
            tag: 'vpn-2',
            label: 'VPN ②',
            isDetour: true,
            nodeFilter: 'FA',
            auto: DirectionAuto()),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(byTag(r, 'vpn-2')['outbounds'], ['block', 'direct-out']);
      final codes = r.sourceBuildCodes['FA']!;
      expect(codes, hasLength(1));
      expect(codes.single.code, kNodeDetourThroughBlockedDirectionCode);
      expect(codes.single.params,
          {'direction': '⚙ VPN ②', 'count': '2', 'tags': '⚡ FA1, ⚡ FA2'});
      expect(
          r.buildCodes.where((w) => w.code.startsWith('node_detour_')),
          hasLength(1));
      for (final n in ['⚡ FA1', '⚡ FA2']) {
        expect(codesOf(r, n), hasLength(1));
      }
    });

    test('свёртка папки при живом Направлении → прежний код', () async {
      // Член папки ходит через свёртку своей же папки: вынут из её состава,
      // свёртка жива вторым членом.
      final folder = FolderServers(
        id: 'f1',
        name: 'F',
        enabled: true,
        tagPrefix: '',
        detourPolicy: const DetourPolicy(),
        replace: const SourceReplace(mode: ReplaceMode.manual, tag: 'X'),
        members: [
          FolderMember(
              raw: 'vless://u-a@h-a.com:443?type=ws&security=tls#FA one',
              detour: const NodeLink(tag: 'X')),
          FolderMember(
              raw: 'vless://u-b@h-b.com:443?type=ws&security=tls#FA two'),
        ],
      );
      final r = await buildRaw([
        folder,
      ], [
        const Direction(tag: 'vpn-1', label: 'VPN ①'),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      final w = r.sourceBuildCodes['f1']!.single;
      expect(w.code, kNodeDetourThroughGroupCode);
      expect(w.params['group'], 'X');
    });
  });

  // Контракт 1.1.222 — адресат кодов опустевшего Направления: все узлы,
  // чей detour ведёт в него (сама цель или группа, где кроме опустевших
  // Направлений ничего живого нет), а не только вынутые из состава.
  group('опустевшее Направление — адресат все узлы через него', () {
    UserServer via(String id, List<String> names, String target) =>
        vlessServer(
            id: id,
            names: names,
            policy: DetourPolicy(overrideDetour: NodeLink(tag: target)));

    Future<BuildResult> buildWith(List<ServerList> lists,
        {Direction? vpn2, List<Map<String, dynamic>> extra = const []}) {
      final t = template();
      t.config['outbounds'] = <dynamic>[
        ...t.config['outbounds'] as List,
        ...extra,
      ];
      return buildConfig(
        lists: lists,
        template: t,
        settings: BuildSettings(directions: [
          const Direction(tag: 'vpn-1', label: 'VPN ①', nodeFilter: 'Live'),
          vpn2 ??
              const Direction(
                  tag: 'vpn-2',
                  label: 'VPN ②',
                  isDetour: true,
                  nodeFilter: 'FA1'),
          // Группа только с vpn-2.
          const Direction(
              tag: 'vpn-3',
              label: 'Only',
              isDetour: true,
              nodeFilter: 'zzz-none',
              include: ['vpn-2']),
          // Смешанная группа: vpn-2 и живой сервер.
          const Direction(
              tag: 'vpn-4',
              label: 'Mixed',
              isDetour: true,
              nodeFilter: 'Live',
              include: ['vpn-2']),
          // Пустое по фильтру.
          const Direction(
              tag: 'vpn-5', label: 'Empty', isDetour: true, nodeFilter: 'qqq'),
        ]),
      );
    }

    List<ServerList> lists() => [
          // FA1 вынут из vpn-2 (фильтр), FA2 в vpn-2 не входит.
          via('FA', ['⚡ FA1', '⚡ FA2'], 'vpn-2'),
          via('OT', ['Other1'], 'vpn-2'),
          via('VI', ['Via1'], 'vpn-3'),
          via('MX', ['Mix1'], 'vpn-4'),
          via('GO', ['Gone1'], 'vpn-9'),
          via('EM', ['Empty1'], 'vpn-5'),
          vlessServer(id: 'LV', names: ['Live1']),
        ];

    test('узлы не из состава, через группу; смешанная группа, снятый detour '
        'и пустое по фильтру — без записи', () async {
      final r = await buildWith(lists(), extra: [
        {
          'tag': 'Tpl',
          'type': 'socks',
          'server': '10.0.0.1',
          'server_port': 1080,
          'detour': 'vpn-2',
        },
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(byTag(r, 'vpn-2')['outbounds'], ['block', 'direct-out']);
      RegistryWarning? of(String src) => r.sourceBuildCodes[src]
          ?.where((w) => w.code.startsWith('node_detour_'))
          .singleOrNull;
      // Тот же источник: вынутый и не входивший — одна запись, count 2.
      final fa = of('FA')!;
      expect(fa.code, kNodeDetourThroughBlockedDirectionCode);
      expect(fa.params,
          {'direction': '⚙ VPN ②', 'count': '2', 'tags': '⚡ FA1, ⚡ FA2'});
      expect(fa.renderEn(),
          'Direction ⚙ VPN ② is blocked: 2 node(s) blocked too');
      expect(
          registryText(fa.code, RegistryLang.en, params: fa.params),
          '⚡ FA1, ⚡ FA2: through direction "⚙ VPN ②", which is now blocked '
          '— the traffic is blocked too.');
      expect(registryTitle(fa.code, RegistryLang.ru, params: fa.params),
          'Направление ⚙ VPN ② заблокировано, узлов без связи — 2');
      expect(
          registryText(fa.code, RegistryLang.ru, params: fa.params),
          '⚡ FA1, ⚡ FA2: через Направление «⚙ VPN ②», которое теперь '
          'заблокировано, — трафик тоже блокируется.');
      // Другой источник — своя запись; через группу только с vpn-2 — есть.
      expect(of('OT')!.params,
          {'direction': '⚙ VPN ②', 'count': '1', 'tags': 'Other1'});
      expect(of('VI')!.params,
          {'direction': '⚙ VPN ②', 'count': '1', 'tags': 'Via1'});
      // Смешанная группа и снятый detour — нет.
      for (final src in ['MX', 'GO', 'LV']) {
        expect(of(src), isNull, reason: src);
      }
      // Контракт 1.1.224 — пустое по фильтру vpn-5, через которое ходит
      // Empty1: запись о vpn-5 (раньше — без записи).
      expect(of('EM')!.params,
          {'direction': '⚙ Empty', 'count': '1', 'tags': 'Empty1'});
      expect(
          r.buildCodes.where((w) =>
              w.code.startsWith('node_detour_') &&
              !{'⚙ VPN ②', '⚙ Empty'}
                  .contains(w.params['direction'] ?? w.params['group'])),
          isEmpty);
      // Узел без источника — запись без адреса, но на карточке узла.
      final tpl = r.buildCodes.where((w) =>
          w.code == kNodeDetourThroughBlockedDirectionCode &&
          w.params['tags'] == 'Tpl');
      expect(tpl, hasLength(1));
      expect(tpl.single.ownerTag, '');
      // Пустое по фильтру: служебная строка сборки на месте.
      expect(r.emitWarnings,
          contains(contains('Direction "⚙ Empty" (vpn-5): node filter')));
      // Журнал: о блокировке vpn-2 — только строки реестра.
      expect(r.emitWarnings, isNot(contains(contains('which is now blocked'))));
      expect(r.emitWarnings,
          isNot(contains(contains('no members left after graph sanitation'))));
      expect(
          r.emitWarnings
              .where((w) => w.contains('[node_detour_through_blocked_direction]')),
          hasLength(5),
          reason: 'по строке на источник: FA, OT, VI, узел без источника и EM');
    });

    test('без записи реестра служебная строка санитайзера остаётся', () async {
      // Узел ходит через смешанную группу и вынут из vpn-2 (фильтр «Mix»):
      // записи нового кода нет — о блокировке говорит строка санитайзера.
      final r = await buildWith([
        via('MX', ['Mix1'], 'vpn-4'),
        vlessServer(id: 'LV', names: ['Live1']),
      ],
          vpn2: const Direction(
              tag: 'vpn-2', label: 'VPN ②', isDetour: true, nodeFilter: 'Mix'));
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(byTag(r, 'vpn-2')['outbounds'], ['block', 'direct-out']);
      expect(
          r.buildCodes.where((w) => w.code != kNodeDetourThroughGroupCode &&
              w.code.startsWith('node_detour_')),
          isEmpty);
      expect(r.emitWarnings,
          contains(contains('Direction "vpn-2": no members left')));
    });

    // Контракт 1.1.224 — Направление, пустое по фильтру: коды ставятся,
    // если через него кто-то ходит; строка сборки про фильтр остаётся.
    test('пусто по фильтру: узлы через него — blocked, по источнику; '
        'причина из реестра', () async {
      final r = await buildWith([
        via('EM', ['Empty1', 'Empty2'], 'vpn-5'),
        via('E2', ['Empty3'], 'vpn-5'),
        vlessServer(id: 'LV', names: ['Live1']),
      ]);
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(byTag(r, 'vpn-5')['outbounds'], ['block', 'direct-out']);
      final em = r.sourceBuildCodes['EM']!.single;
      expect(em.code, kNodeDetourThroughBlockedDirectionCode);
      expect(em.params,
          {'direction': '⚙ Empty', 'count': '2', 'tags': 'Empty1, Empty2'});
      final e2 = r.sourceBuildCodes['E2']!.single;
      expect(e2.params,
          {'direction': '⚙ Empty', 'count': '1', 'tags': 'Empty3'});
      for (final n in ['Empty1', 'Empty2', 'Empty3']) {
        expect(
            r.nodeBuildWarningsByEmittedTag[n]!
                .whereType<RegistryWarning>()
                .map((w) => w.code),
            contains(kNodeDetourThroughBlockedDirectionCode));
      }
      expect(registryCause(em.code, RegistryLang.en, params: em.params),
          'No server is left in ⚙ Empty: its filter selects none, or the '
          'servers it selects dial through it by detour and so cannot be its '
          'members. A direction without servers blocks its traffic, and the '
          'traffic of every node that goes through it.');
      expect(registryCause(em.code, RegistryLang.ru, params: em.params),
          'В ⚙ Empty не осталось серверов: фильтр никого не отобрал, либо '
          'отобранные серверы сами ходят через него своим detour и войти в '
          'его состав не могут. Направление без серверов блокирует свой '
          'трафик и трафик всех узлов, которые идут через него.');
      // Журнал о vpn-5: строка сборки про фильтр и строки реестра, третьей
      // нет.
      final about = r.emitWarnings
          .where((l) => l.contains('vpn-5') || l.contains('⚙ Empty'))
          .toList();
      expect(about, hasLength(3), reason: about.join('\n'));
      expect(about.where((l) => l.contains('node filter matched no nodes — '
          'traffic is blocked (default)')), hasLength(1));
      expect(
          about.where(
              (l) => l.contains('[node_detour_through_blocked_direction]')),
          hasLength(2));
    });

    test('пусто по фильтру с Include direct-out — direct; никто не ходит — '
        'нет записей', () async {
      final r = await buildWith([
        via('EM', ['Empty1'], 'vpn-2'),
        vlessServer(id: 'LV', names: ['Live1']),
      ],
          vpn2: const Direction(
              tag: 'vpn-2',
              label: 'VPN ②',
              isDetour: true,
              nodeFilter: 'qqq',
              includeDirect: true));
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(byTag(r, 'vpn-2')['outbounds'], ['direct-out']);
      final em = r.sourceBuildCodes['EM']!.single;
      expect(em.code, kNodeDetourDirectionNowDirectCode);
      expect(em.params,
          {'direction': '⚙ VPN ②', 'count': '1', 'tags': 'Empty1'});
      expect(registryCause(em.code, RegistryLang.en, params: em.params),
          'No server is left in ⚙ VPN ②: its filter selects none, or the '
          'servers it selects dial through it by detour and so cannot be its '
          'members. ⚙ VPN ② now sends traffic directly: its traffic and the '
          'traffic of every node that goes through it connect directly, '
          'without VPN.');
      expect(r.emitWarnings,
          contains(contains('Direction "⚙ VPN ②" (vpn-2): node filter matched '
              'no nodes — traffic goes direct')));
      // vpn-5 пусто по фильтру, через него никто не ходит: записей нет,
      // строка про фильтр есть.
      expect(
          r.buildCodes.where((w) => w.params['direction'] == '⚙ Empty'),
          isEmpty);
      expect(r.emitWarnings,
          contains(contains('Direction "⚙ Empty" (vpn-5): node filter')));
    });

    test('группа только с пустым Направлением: запись называет Направление',
        () async {
      // vpn-3 = [vpn-2], vpn-2 пусто по фильтру: vpn-3 не пусто (в нём
      // Направление), трафик через vpn-3 уходит в block vpn-2 — запись о
      // ⚙ VPN ②, не о группе.
      final r = await buildWith([
        via('VI', ['Via1'], 'vpn-3'),
        vlessServer(id: 'LV', names: ['Live1']),
      ],
          vpn2: const Direction(
              tag: 'vpn-2', label: 'VPN ②', isDetour: true, nodeFilter: 'qqq'));
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      expect(byTag(r, 'vpn-3')['outbounds'], ['vpn-2']);
      final w = r.sourceBuildCodes['VI']!.single;
      expect(w.code, kNodeDetourThroughBlockedDirectionCode);
      expect(w.params['direction'], '⚙ VPN ②');
    });

    test('главное Направление пусто по фильтру: отказа нет, предупреждение '
        'есть', () async {
      final lists = <ServerList>[
        via('EX', ['Exit1'], 'vpn-1'),
        vlessServer(id: 'LV', names: ['Live1']),
      ];
      const directions = [
        Direction(
            tag: 'vpn-1', label: 'VPN ①', isDetour: true, nodeFilter: 'qqq'),
      ];
      expect(
          mainDirectionDetourRefusal(
              targets: const [NodeLink(tag: 'vpn-1')],
              lists: lists,
              directions: directions),
          isNull,
          reason: 'Направление пусто и до сохранения — отказа нет (спека)');
      final r = await buildConfig(
        lists: lists,
        template: template(),
        settings: BuildSettings(directions: directions),
      );
      expect(r.validation.isOk, isTrue, reason: r.validation.issues.join('\n'));
      final w = r.sourceBuildCodes['EX']!.single;
      expect(w.code, kNodeDetourThroughBlockedDirectionCode);
      expect(w.params,
          {'direction': '⚙ VPN ①', 'count': '1', 'tags': 'Exit1'});
    });

    for (final (name, include, code) in [
      ('[direct-out, block] без default → напрямую', (true, true),
          kNodeDetourDirectionNowDirectCode),
      ('[block] без default → блокировка', (false, true),
          kNodeDetourThroughBlockedDirectionCode),
    ]) {
      test(name, () async {
        final r = await buildWith([
          via('FA', ['⚡ FA1', '⚡ FA2'], 'vpn-2'),
          vlessServer(id: 'LV', names: ['Live1']),
        ],
            vpn2: Direction(
                tag: 'vpn-2',
                label: 'VPN ②',
                isDetour: true,
                nodeFilter: 'FA1',
                includeDirect: include.$1,
                includeBlock: include.$2));
        expect(r.validation.isOk, isTrue,
            reason: r.validation.issues.join('\n'));
        expect(byTag(r, 'vpn-2')['outbounds'],
            [if (include.$1) 'direct-out', 'block']);
        expect(byTag(r, 'vpn-2').containsKey('default'), isFalse);
        final w = r.sourceBuildCodes['FA']!.single;
        expect(w.code, code);
        expect(w.params['tags'], '⚡ FA1, ⚡ FA2');
        expect(r.emitWarnings.where((l) => l.contains('[$code]')),
            hasLength(1));
      });
    }
  });

  test('emptiedDirectionCodes / detourLeadsTo', () {
    const dirs = [
      Direction(tag: 'vpn-1', label: 'VPN ①'),
      Direction(tag: 'vpn-2', label: 'VPN ②', isDetour: true),
    ];
    Map<String, dynamic> cfg(List<String> members, {String? def}) => {
          'outbounds': [
            {'tag': 'vpn-1', 'type': 'selector', 'outbounds': ['S']},
            {
              'tag': 'vpn-2',
              'type': 'selector',
              'outbounds': members,
              'default': ?def,
            },
            {'tag': 'S', 'type': 'vless'},
            {'tag': 'N', 'type': 'vless', 'detour': 'G'},
            {'tag': 'M', 'type': 'vless'},
            {'tag': 'G', 'type': 'urltest', 'outbounds': ['vpn-2']},
          ],
        };
    expect(emptiedDirectionCodes(
        cfg(['block', 'direct-out'], def: 'block'), dirs), {
      'vpn-2': kNodeDetourThroughBlockedDirectionCode,
    });
    expect(emptiedDirectionCodes(cfg(['direct-out']), dirs),
        {'vpn-2': kNodeDetourDirectionNowDirectCode});
    expect(emptiedDirectionCodes(cfg(['block']), dirs),
        {'vpn-2': kNodeDetourThroughBlockedDirectionCode});
    // Обе галки: трафик идёт по первой опции (default нет) — direct.
    expect(emptiedDirectionCodes(cfg(['direct-out', 'block']), dirs),
        {'vpn-2': kNodeDetourDirectionNowDirectCode});
    expect(emptiedDirectionCodes(cfg(['direct-out', 'S']), dirs), isEmpty);
    expect(emptiedDirectionCodes(cfg(['vpn-1']), dirs), isEmpty);

    final byTag = configEntriesByTag(cfg(['block', 'direct-out']));
    expect(detourLeadsTo(byTag, 'N', 'vpn-2'), isTrue,
        reason: 'через группу, в составе которой Направление');
    expect(detourLeadsTo(byTag, 'M', 'vpn-2'), isFalse,
        reason: 'detour снят — узел идёт напрямую');
    expect(detourLeadsTo(byTag, 'S', 'vpn-2'), isFalse);
  });

  // Тексты новых кодов — из реестра дословно (название «⚙ VPN ②», узел
  // «⚡ FA1»).
  test('тексты кодов опустевшего Направления — из реестра', () {
    const p = {'direction': '⚙ VPN ②', 'count': '1', 'tags': '⚡ FA1'};
    for (final code in [
      kNodeDetourThroughBlockedDirectionCode,
      kNodeDetourDirectionNowDirectCode,
    ]) {
      for (final lang in RegistryLang.values) {
        final title = registryTitle(code, lang, params: p);
        final text = registryText(code, lang, params: p);
        final cause = registryCause(code, lang, params: p);
        final fix = registryFix(code, lang, params: p);
        expect(title, isNot(code));
        expect(title, contains('⚙ VPN ②'));
        expect(text, contains('⚡ FA1'));
        expect(cause, isNotNull);
        expect(fix, hasLength(2));
        expect([title, text, cause!, ...fix].join('\n'),
            isNot(contains('{')));
      }
    }
  });

  // Подсказка у источника: запись по двойнику `-auto` слита с Направлением
  // (параметр — тег), подпись — только для показа; двойник без Направления —
  // подпись с `(auto)`, прочие группы — тегом и без подписи.
  test('mergeDirectionTwinGroups / withDirectionGroupLabel', () {
    const directions = [
      Direction(tag: 'vpn-2', label: 'VPN ②', isDetour: true),
    ];
    expect(
        mergeDirectionTwinGroups(const [
          ('A', 'vpn-2'),
          ('A', 'vpn-2-auto'),
          ('B', 'vpn-2-auto'),
          ('C', 'group-1'),
        ], directions),
        const [
          ('A', 'vpn-2'),
          ('A', 'vpn-2'),
          ('B', 'vpn-2-auto'),
          ('C', 'group-1'),
        ]);
    RegistryWarning w(String group) => withDirectionGroupLabel(
        RegistryWarning(
            code: kNodeDetourThroughGroupCode,
            params: {'group': group, 'count': '1', 'tags': 'A'}),
        directions);
    expect(w('vpn-2').params['group'], 'vpn-2');
    expect(w('vpn-2').renderEn(), '1 node(s) left out of ⚙ VPN ②');
    expect(w('vpn-2-auto').params['group'], 'vpn-2-auto');
    expect(w('vpn-2-auto').renderEn(), '1 node(s) left out of ⚙ VPN ② (auto)');
    // Узел WARP, который открывается через Направление.
    final warp = withDirectionGroupLabel(
        const RegistryWarning(
            code: 'handshake_detour_unavailable',
            params: {'tag': 'WARP', 'target': 'vpn-2'}),
        directions);
    expect(warp.params['target'], 'vpn-2');
    expect(warp.renderEn(),
        'Node WARP left out: it cannot be opened through ⚙ VPN ②');
    expect(w('group-1').displayParams, isEmpty);
    expect(w('group-1').renderEn(), '1 node(s) left out of group-1');
    // Подсказка источника (текст и шторка, две записи одной группы): подпись,
    // а не «…» и не тег.
    expect(w('vpn-2').detailWith(GetLocalText.en),
        startsWith('Group ⚙ VPN ② did not take 1 node(s)'));
    final merged = mergeGroupSubstitutions([w('vpn-2'), w('vpn-2')])!;
    expect(merged.params['group'], 'vpn-2');
    expect(merged.shownParams['group'], '⚙ VPN ②');
  });
}
