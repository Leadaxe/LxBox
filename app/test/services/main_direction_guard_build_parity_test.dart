import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/source_replace.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/main_direction_guard.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';

import '../parser/engine_test_setup.dart';

/// Сверка проверки «главное Направление без серверов» с НАСТОЯЩЕЙ сборкой
/// (`buildConfig`, тот же путь, что тесты билдера): на каждом случае
/// `mainDirectionLeftWithoutServers(mainDirectionGraph(...))` истинно ⇔ в
/// собранном конфиге у `vpn-1` единственная живая опция — `block`
/// (block-fallback: `[block, direct-out]`, `default: block`), КРОМЕ
/// «уже пусто» (фильтр не отбирает ни одного кандидата): сборка и там даёт
/// block, а проверка по спецификации молчит — хуже не становится.
///
/// Мутации, под которые тест обязан упасть: граф проверки расходится со
/// сборкой — не видит свёртку, группу автовыбора, цепочку, префикс
/// источника; считает пустым Направление, у которого остался сервер.
void main() {
  setUpAll(loadEngineSections);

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

  const vpn1 = NodeLink(tag: 'vpn-1');
  const throughMain = DetourPolicy(overrideDetour: vpn1);

  String vless(String id, String name) =>
      'vless://u-$id@h-$id.example:443?type=ws&security=tls#$name';

  UserServer solo(String id, String name,
          {DetourPolicy policy = DetourPolicy.defaults}) =>
      UserServer(
        id: id,
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: policy,
        origin: UserSource.paste,
        nodes: [parseUri(vless(id, name))!],
      );

  /// Сборка и проверка на одном входе; возвращает (guard, block-fallback).
  Future<(bool, bool)> both(
    List<ServerList> lists,
    List<Direction> directions, {
    List<SourceChain> chains = const [],
  }) async {
    final r = await buildConfig(
      lists: lists,
      template: template(),
      settings: BuildSettings(
        directions: directions,
        chains: chains,
        coreVersion: '1.14.4-lx.52',
      ),
    );
    final outs = (r.config['outbounds'] as List).cast<Map<String, dynamic>>();
    final main = outs.firstWhere((o) => o['tag'] == 'vpn-1');
    final members = (main['outbounds'] as List).cast<String>();
    final blocked = main['default'] == 'block' &&
        members.every((t) => t == 'block' || t == 'direct-out');
    final guard = mainDirectionLeftWithoutServers(
      mainDirectionGraph(
          lists: lists, directions: directions, chains: chains),
      directions,
    );
    return (guard, blocked);
  }

  Future<void> expectParity(
    List<ServerList> lists,
    List<Direction> directions, {
    List<SourceChain> chains = const [],
    required bool emptied,
  }) async {
    final (guard, blocked) = await both(lists, directions, chains: chains);
    expect(blocked, emptied, reason: 'сборка: vpn-1 → block');
    expect(guard, blocked, reason: 'проверка ⇔ сборка');
  }

  /// «Уже пусто»: сборка даёт block, проверка не отказывает.
  Future<void> expectAlreadyEmpty(
      List<ServerList> lists, List<Direction> directions) async {
    final (guard, blocked) = await both(lists, directions);
    expect(blocked, isTrue, reason: 'сборка: пустой vpn-1 → block');
    expect(guard, isFalse, reason: 'уже пусто — отказа нет');
  }

  const main = Direction(tag: 'vpn-1', label: 'VPN ①', isDetour: true);

  test('напрямую: единственный сервер через vpn-1', () async {
    await expectParity([solo('a', 'A', policy: throughMain)], const [main],
        emptied: true);
  });

  test('остаётся один сервер без detour', () async {
    await expectParity(
        [solo('a', 'A', policy: throughMain), solo('b', 'B')], const [main],
        emptied: false);
  });

  test('уже пусто: фильтр vpn-1 ничего не отбирает', () async {
    const filtered = Direction(
        tag: 'vpn-1', label: 'VPN ①', nodeFilter: '^nope', isDetour: true);
    await expectAlreadyEmpty([solo('a', 'A', policy: throughMain)],
        const [filtered]);
  });

  test('уже пусто: серверов нет', () async {
    await expectAlreadyEmpty(const [], const [main]);
  });

  test('префикс источника и фильтр по финальному тегу', () async {
    const filtered = Direction(
        tag: 'vpn-1', label: 'VPN ①', nodeFilter: '^F ', isDetour: true);
    final f = FolderServers(
      id: 'f1',
      name: 'F',
      enabled: true,
      tagPrefix: 'F',
      detourPolicy: throughMain,
      members: [FolderMember(raw: vless('a', 'A'))],
    );
    await expectParity([f, solo('b', 'B')], const [filtered], emptied: true);
  });

  test('через группу автовыбора папки: все члены через vpn-1', () async {
    // vpn-1 отбирает только группу; её члены идут через vpn-1.
    const onlyGroup = Direction(
        tag: 'vpn-1', label: 'VPN ①', nodeFilter: 'Grp\$', isDetour: true);
    FolderServers folder(List<FolderMember> extra) => FolderServers(
          id: 'f1',
          name: 'F',
          enabled: true,
          tagPrefix: '',
          detourPolicy: throughMain,
          members: [
            FolderMember(raw: vless('a', 'DE-1')),
            FolderMember(raw: vless('b', 'NL-1')),
            FolderMember.auto(AutoSelectSpec(
              id: 'g',
              tag: 'Grp',
              label: 'Grp',
              membership: const RuleMembers(include: 'DE|NL'),
            )),
            ...extra,
          ],
        );
    await expectParity([folder(const [])], const [onlyGroup], emptied: true);
  });

  test('через свёртку источника: все её члены через vpn-1', () async {
    final s = SubscriptionServers(
      id: 's1',
      name: 'Provider',
      enabled: true,
      tagPrefix: '',
      detourPolicy: throughMain,
      url: 'https://example-1.com/sub',
      replace: const SourceReplace(mode: ReplaceMode.manual, tag: 'Pick'),
      nodes: [parseUri(vless('a', 'A'))!, parseUri(vless('b', 'B'))!],
    );
    await expectParity([s], const [main], emptied: true);
    // Свёртка через vpn-1, но рядом свободный сервер — vpn-1 жив.
    await expectParity([s, solo('c', 'C')], const [main], emptied: false);
  });

  test('через цепочку с позицией vpn-1', () async {
    const onlyChain = Direction(
        tag: 'vpn-1', label: 'VPN ①', nodeFilter: '^ch\$', isDetour: true);
    final lists = [solo('x', 'EXIT')];
    await expectParity(lists, const [onlyChain],
        chains: const [
          SourceChain(tag: 'ch', hops: [vpn1, NodeLink(tag: 'EXIT')]),
        ],
        emptied: true);
    // Цепочка не через vpn-1 — остаётся.
    await expectParity(lists, const [onlyChain],
        chains: const [
          SourceChain(
              tag: 'ch',
              hops: [NodeLink(tag: 'direct-out'), NodeLink(tag: 'EXIT')]),
        ],
        emptied: false);
  });
}
