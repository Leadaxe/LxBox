import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/models/ui_msg.dart';
import 'package:lxbox/services/main_direction_guard.dart';

/// Главное Направление как цель detour: сохранение, после которого каждый
/// отобранный фильтром vpn-1 сервер шёл бы через него самого, отклоняется.
///
/// Мутации, под которые тест обязан упасть: проверка смотрит только на
/// прямой detour (группа/двойник не учтены); отказ при хотя бы одном
/// сервере без detour на vpn-1; отказ при пустом vpn-1; отказ для цели —
/// не главного Направления; цепочка через vpn-1 не считается вынутой.
const _main = Direction(tag: 'vpn-1', label: 'VPN ①', isDetour: true);
const _second = Direction(tag: 'vpn-2', label: 'Second', isDetour: true);
const _vpn1 = NodeLink(tag: 'vpn-1');

SocksSpec _socks(String tag) => SocksSpec(
      id: 'id-$tag',
      tag: tag,
      label: tag,
      server: 'h.example',
      port: 1080,
      rawSource: '',
    );

UserServer _solo(String tag, {NodeLink detour = NodeLink.none}) => UserServer(
      id: 'solo-$tag',
      name: '',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy(overrideDetour: detour),
      nodes: [_socks(tag)],
    );

void main() {
  group('mainDirectionLeftWithoutServers — граф', () {
    test('каждый сервер через vpn-1 → true', () {
      const g = MainDirectionGraph(
        candidates: ['a', 'b'],
        detourOf: {'a': 'vpn-1', 'b': 'vpn-1'},
      );
      expect(mainDirectionLeftWithoutServers(g, const [_main]), isTrue);
    });

    test('хотя бы один сервер не через vpn-1 → false', () {
      const g = MainDirectionGraph(
        candidates: ['a', 'b'],
        detourOf: {'a': 'vpn-1'},
      );
      expect(mainDirectionLeftWithoutServers(g, const [_main]), isFalse);
    });

    test('vpn-1 уже пуст: серверов нет или фильтр ничего не отбирает → false',
        () {
      expect(
          mainDirectionLeftWithoutServers(
              const MainDirectionGraph(candidates: []), const [_main]),
          isFalse);
      const filtered = Direction(
          tag: 'vpn-1', label: 'VPN ①', nodeFilter: '^nothing\$');
      const g = MainDirectionGraph(
        candidates: ['a'],
        detourOf: {'a': 'vpn-1'},
      );
      expect(mainDirectionLeftWithoutServers(g, const [filtered]), isFalse);
    });

    test('фильтр vpn-1 отбирает только узлы через него → true, прочие не в счёт',
        () {
      const filtered =
          Direction(tag: 'vpn-1', label: 'VPN ①', nodeFilter: '^de');
      const g = MainDirectionGraph(
        candidates: ['de-1', 'nl-1'],
        detourOf: {'de-1': 'vpn-1'},
      );
      expect(mainDirectionLeftWithoutServers(g, const [filtered]), isTrue);
    });

    test('detour через группу, в составе которой vpn-1, — тоже через него',
        () {
      // lg → vpn-1 (группа из ссылок держит главное Направление).
      const g = MainDirectionGraph(
        candidates: ['a'],
        detourOf: {'a': 'lg'},
        membersOf: {
          'lg': ['vpn-1'],
        },
      );
      expect(mainDirectionLeftWithoutServers(g, const [_main]), isTrue);
    });

    test('detour на другое Направление, включающее vpn-1 (include) → true',
        () {
      const including = Direction(
          tag: 'vpn-2', label: 'Second', include: ['vpn-1'], isDetour: true);
      const g = MainDirectionGraph(
        candidates: ['a'],
        detourOf: {'a': 'vpn-2'},
      );
      expect(mainDirectionLeftWithoutServers(g, const [_main, including]),
          isTrue);
      // Без include — vpn-2 не ведёт в vpn-1.
      expect(mainDirectionLeftWithoutServers(g, const [_main, _second]),
          isFalse);
    });

    test('группа автовыбора, все члены которой через vpn-1, опустеет → true',
        () {
      const g = MainDirectionGraph(
        candidates: ['grp'],
        detourOf: {'x': 'vpn-1', 'y': 'vpn-1'},
        membersOf: {
          'grp': ['x', 'y'],
        },
      );
      expect(mainDirectionLeftWithoutServers(g, const [_main]), isTrue);
      const partly = MainDirectionGraph(
        candidates: ['grp'],
        detourOf: {'x': 'vpn-1'},
        membersOf: {
          'grp': ['x', 'y'],
        },
      );
      expect(mainDirectionLeftWithoutServers(partly, const [_main]), isFalse);
    });

    test('detour на двойник vpn-1-auto — не цель vpn-1, сервер остаётся', () {
      const withAuto = Direction(
          tag: 'vpn-1', label: 'VPN ①', auto: DirectionAuto());
      const g = MainDirectionGraph(
        candidates: ['a'],
        detourOf: {'a': 'vpn-1-auto'},
      );
      expect(mainDirectionLeftWithoutServers(g, const [withAuto]), isFalse);
    });

    test('цепочка с позицией vpn-1 вынута (T9) → true', () {
      const g = MainDirectionGraph(
        candidates: ['chain-1'],
        hopsOf: {
          'chain-1': ['vpn-1', 'exit'],
        },
      );
      expect(mainDirectionLeftWithoutServers(g, const [_main]), isTrue);
    });
  });

  group('mainDirectionDetourRefusal — источники', () {
    test('единственный сервер через vpn-1 → отказ с названием Направления', () {
      final err = mainDirectionDetourRefusal(
        targets: const [_vpn1],
        lists: [_solo('exit-de', detour: _vpn1)],
        directions: const [_main],
      );
      expect(err, isA<MainDirectionWithoutServers>());
      expect(
          err!.renderEn(),
          'This would leave ⚙ VPN ① without servers: every server in it '
          'would go through it. Keep at least one server in ⚙ VPN ① that '
          'does not use it as detour.');
    });

    test('остался сервер без detour → можно', () {
      expect(
          mainDirectionDetourRefusal(
            targets: const [_vpn1],
            lists: [_solo('exit-de', detour: _vpn1), _solo('entry')],
            directions: const [_main],
          ),
          isNull);
    });

    test('цель — не главное Направление → не проверяется', () {
      const vpn2 = NodeLink(tag: 'vpn-2');
      const only2 =
          Direction(tag: 'vpn-2', label: 'Second', isDetour: true);
      expect(
          mainDirectionDetourRefusal(
            targets: const [vpn2],
            lists: [_solo('exit-de', detour: vpn2)],
            directions: const [_main, only2],
          ),
          isNull);
    });

    test('подписочный detour выключен политикой (None) → не через vpn-1', () {
      final none = UserServer(
        id: 'solo-x',
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy:
            const DetourPolicy(overrideDetour: _vpn1, useDetourServers: false),
        nodes: [_socks('x')],
      );
      expect(
          mainDirectionDetourRefusal(
            targets: const [_vpn1],
            lists: [none],
            directions: const [_main],
          ),
          isNull);
    });

    test('позиция цепочки на vpn-1, vpn-1 отбирает только цепочку → отказ', () {
      const filtered = Direction(
          tag: 'vpn-1', label: 'VPN ①', nodeFilter: '^chain', isDetour: true);
      final chain = SourceChain(
          tag: 'chain-1', hops: const [_vpn1, NodeLink(tag: 'exit')]);
      expect(
          mainDirectionDetourRefusal(
            targets: chain.hops,
            lists: [_solo('exit')],
            directions: const [filtered],
            chains: [chain],
          ),
          isA<MainDirectionWithoutServers>());
    });
  });
}
