import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/screens/home/source_lookup.dart';
import 'package:lxbox/screens/node_settings/exit_node_store.dart';

import '../../parser/engine_test_setup.dart';

/// §091/§235 — Unit tests для prefix-based `sourcesOfTag` (бывш.
/// `subscriptionsOfTag`; §235 — источник = подписка ИЛИ папка §234).
/// Принадлежность ноды источнику = `tag.startsWith('$prefix ')`; пустой
/// префикс не участвует; suffix после префикса игнорируется (никакого
/// reverse-парсинга / collision-эвристики — класс багов §077/§079/§080 ушёл).

NodeSpec _node(String tag) => VlessSpec(
      id: 'id-$tag',
      tag: tag,
      label: tag,
      server: '1.2.3.4',
      port: 443,
      rawSource: 'vless://stub',
      uuid: '00000000-0000-0000-0000-000000000000',
    );

SubscriptionEntry _sub({
  required String id,
  String name = '',
  String tagPrefix = '',
  bool enabled = true,
  List<String> nodes = const ['M1'],
}) {
  final list = SubscriptionServers(
    id: id,
    name: name.isEmpty ? id : name,
    enabled: enabled,
    tagPrefix: tagPrefix,
    detourPolicy: DetourPolicy.defaults,
    url: 'https://example.com/$id',
    nodes: nodes.map(_node).toList(),
  );
  return SubscriptionEntry(list: list);
}

SubscriptionEntry _user({
  required String id,
  String tagPrefix = '',
  List<String> nodes = const ['M1'],
}) {
  final list = UserServer(
    id: id,
    name: id,
    enabled: true,
    tagPrefix: tagPrefix,
    detourPolicy: DetourPolicy.defaults,
    rawBody: '',
    origin: UserSource.manual,
    nodes: nodes.map(_node).toList(),
  );
  return SubscriptionEntry(list: list);
}

SubscriptionEntry _folder({
  required String id,
  String tagPrefix = '',
  bool enabled = true,
}) {
  final list = FolderServers(
    id: id,
    name: id,
    enabled: enabled,
    tagPrefix: tagPrefix,
    detourPolicy: DetourPolicy.defaults,
    members: [
      FolderMember(raw: 'vless://u1@h1.example:443?type=ws&security=tls#M1'),
    ],
  );
  return SubscriptionEntry(list: list);
}

void main() {
  // §480 — разбор исполняет секции реестра; без них конвейера нет вовсе
  // (критерий 7 спеки 480).
  setUpAll(loadEngineSections);

  group('prefix match', () {
    test('tag начинается с "\$prefix " → {entry.id}', () {
      final entries = [_sub(id: 's1', tagPrefix: '🇷🇺 RU')];
      expect(sourcesOfTag('🇷🇺 RU M1', entries), {'s1'});
    });

    test('пустой префикс → НЕ участвует (нет поиска), даже для своей ноды', () {
      final entries = [_sub(id: 's1', tagPrefix: '', nodes: ['M1'])];
      expect(sourcesOfTag('M1', entries), isEmpty);
    });

    test('tag не начинается с префикса → empty', () {
      final entries = [_sub(id: 's1', tagPrefix: '🇷🇺')];
      expect(sourcesOfTag('Other', entries), isEmpty);
    });

    test('префикс без последующего пробела → НЕ матчит', () {
      final entries = [_sub(id: 's1', tagPrefix: '🇷🇺')];
      expect(sourcesOfTag('🇷🇺M1', entries), isEmpty);
    });
  });

  group('suffix-agnostic (§091 — больше нет collision-эвристики)', () {
    final entries = [_sub(id: 's1', tagPrefix: '🇷🇺')];

    test('любой суффикс после "\$prefix " матчит', () {
      // Раньше (reverse-map) различал digit-only collision-suffix; теперь
      // принадлежность определяется ровно префиксом.
      expect(sourcesOfTag('🇷🇺 M1', entries), {'s1'});
      expect(sourcesOfTag('🇷🇺 M1 #2', entries), {'s1'}); // collision
      expect(sourcesOfTag('🇷🇺 M1-X', entries), {'s1'}); // non-digit
      expect(sourcesOfTag('🇷🇺 M1 extra', entries), {'s1'});
      expect(sourcesOfTag('🇷🇺 что угодно', entries), {'s1'});
    });
  });

  group('ambiguity / разные префиксы', () {
    test('две подписки с одинаковым префиксом → tag матчит ОБЕ', () {
      final entries = [
        _sub(id: 'A', tagPrefix: '🇷🇺'),
        _sub(id: 'B', tagPrefix: '🇷🇺'),
      ];
      expect(sourcesOfTag('🇷🇺 M1', entries), {'A', 'B'});
    });

    test('префикс A — префикс другого B (prefix-of-prefix) разводится пробелом', () {
      // 'RU' и 'RU2': tag 'RU2 M1' начинается с 'RU2 ', но НЕ с 'RU '
      // (после 'RU' идёт '2', не пробел) → только B.
      final entries = [
        _sub(id: 'A', tagPrefix: 'RU'),
        _sub(id: 'B', tagPrefix: 'RU2'),
      ];
      expect(sourcesOfTag('RU2 M1', entries), {'B'});
      expect(sourcesOfTag('RU M1', entries), {'A'});
    });
  });

  group('§235 — папки как источники', () {
    test('папка с префиксом участвует наравне с подпиской', () {
      final entries = [_folder(id: 'f1', tagPrefix: 'pr')];
      expect(sourcesOfTag('pr M1', entries), {'f1'});
    });

    test('disabled папка пропущена', () {
      final entries = [_folder(id: 'f1', tagPrefix: 'pr', enabled: false)];
      expect(sourcesOfTag('pr M1', entries), isEmpty);
    });

    test('подписка и папка с одним префиксом → tag матчит обе', () {
      final entries = [
        _sub(id: 's1', tagPrefix: 'X'),
        _folder(id: 'f1', tagPrefix: 'X'),
      ];
      expect(sourcesOfTag('X M1', entries), {'s1', 'f1'});
    });
  });

  group('UserServer / disabled / empty', () {
    test('UserServer (одиночный) → empty (→ custom)', () {
      final entries = [_user(id: 'u1', tagPrefix: 'X')];
      expect(sourcesOfTag('X M1', entries), isEmpty);
    });

    test('disabled SubscriptionServers пропущена', () {
      final entries = [
        _sub(id: 'A', tagPrefix: '🇷🇺', enabled: true),
        _sub(id: 'B', tagPrefix: '🇷🇺', enabled: false),
      ];
      expect(sourcesOfTag('🇷🇺 M1', entries), {'A'});
    });
  });

  // §255 — ownerOfTag: суперсет sourcesOfTag для навигации к владельцу
  // culprit-ноды (ловит и UserServer без префикса, и члена папки).
  // Возвращает TagOwner(entryIndex, memberIndex?).
  group('ownerOfTag', () {
    test('prefixed subscription node → entryIndex, memberIndex null', () {
      final entries = [_sub(id: 's1', tagPrefix: '🇷🇺', nodes: ['Node A'])];
      final o = ownerOfTag('🇷🇺 Node A', entries)!;
      expect(o.entryIndex, 0);
      expect(o.memberIndex, isNull);
    });

    test('bare UserServer node (без префикса) → entryIndex', () {
      // sourcesOfTag сюда бы вернул empty (UserServer не участвует); ownerOfTag
      // — суперсет, ловит по bare-тегу.
      final entries = [_user(id: 'u1', nodes: ['MyServer'])];
      expect(ownerOfTag('MyServer', entries)?.entryIndex, 0);
    });

    test('folder member → entryIndex + memberIndex', () {
      // Папка _folder имеет члена с raw #M1 → node.tag == 'M1' (member 0).
      final entries = [
        _sub(id: 's0', tagPrefix: 'x', nodes: ['zzz']),
        _folder(id: 'f1', tagPrefix: 'pr'),
      ];
      final o = ownerOfTag('pr M1', entries)!;
      expect(o.entryIndex, 1);
      expect(o.memberIndex, 0);
    });

    test('номер дедупа: culprit "… #2", bare-нода без номера → owner', () {
      final entries = [_sub(id: 's1', tagPrefix: '🇷🇺', nodes: ['Node A'])];
      expect(ownerOfTag('🇷🇺 Node A #2', entries)?.entryIndex, 0);
    });

    test('bare-тег легитимно кончается на " #2" → кандидат без снятия выигрывает',
        () {
      final entries = [_user(id: 'u1', nodes: ['WARP #2'])];
      expect(ownerOfTag('WARP #2', entries)?.entryIndex, 0);
    });

    test('нет владельца (custom-тег) → null', () {
      final entries = [_sub(id: 's1', tagPrefix: '🇷🇺', nodes: ['M1'])];
      expect(ownerOfTag('Unknown Tag', entries), isNull);
    });

    test('первый матч выигрывает при коллизии', () {
      final entries = [
        _sub(id: 'A', tagPrefix: '🇷🇺', nodes: ['M1']),
        _sub(id: 'B', tagPrefix: '🇷🇺', nodes: ['M1']),
      ];
      expect(ownerOfTag('🇷🇺 M1', entries)?.entryIndex, 0);
    });
  });

  // Задача 772 — пакетный поиск на проход строк главной: тот же владелец и
  // тот же хранимый узел, что у одиночных функций, на любом теге.
  group('EmittedTagLookup == ownerOfTag / storedNodeOfEmittedTag', () {
    NodeSpec chain(String tag, String hop) => VlessSpec(
          id: 'id-$tag',
          tag: tag,
          label: tag,
          server: '1.2.3.4',
          port: 443,
          rawSource: 'vless://stub',
          uuid: '00000000-0000-0000-0000-000000000000',
          chained: _node(hop),
        );

    test('совпадает на своих, дедуп-, звеньевых и чужих тегах', () {
      final subA = SubscriptionServers(
        id: 'A',
        name: 'A',
        enabled: true,
        tagPrefix: 'P',
        detourPolicy: DetourPolicy.defaults,
        url: 'https://example.com/A',
        nodes: [
          _node('M1'),
          _node('M1'),
          _node('X #2'),
          chain('C1', 'HOP'),
          _node('HOP'),
          _node('Z'),
        ],
        nodeWarnings: const {
          'M1': [StoredWarning(code: 'w1')],
          'HOP': [StoredWarning(code: 'w2')],
        },
      );
      final entries = [
        SubscriptionEntry(list: subA),
        _sub(id: 'B', tagPrefix: 'P', nodes: ['Z', 'Y']),
        _sub(id: 'C', tagPrefix: '', nodes: ['M1', 'Q #3']),
        _folder(id: 'F', tagPrefix: 'F'),
        _user(id: 'U', nodes: ['UU']),
        _user(id: 'U0', nodes: const []),
      ];
      final lookup = EmittedTagLookup(entries);
      final tags = <String>[
        for (final e in entries)
          for (final n in e.list.nodes) ...[
            '${e.list.tagPrefix} ${n.tag}',
            '${e.list.tagPrefix} ${n.tag} #2',
            n.tag,
            '${n.tag} #7',
          ],
        'P X #2', 'P X', 'P X #3', 'P X #2 #2', 'P HOP', 'HOP', 'Q', 'Q #3',
        'F M1', 'nobody', 'nobody #2', '', '#2', ' #2', 'P ',
        // Старая форма `-N` (до 21.12.2026) номером дедупа больше не снимается.
        'P X-2', 'P M1-1', 'nobody-1', '-1',
      ];
      for (final t in tags) {
        final a = ownerOfTag(t, entries);
        final b = lookup.ownerOf(t);
        expect((b?.entryIndex, b?.memberIndex),
            (a?.entryIndex, a?.memberIndex),
            reason: 'owner of "$t"');
        final sa = storedNodeOfEmittedTag(t, entries);
        final sb = lookup.storedNodeOf(t);
        expect(identical(sb?.node, sa?.node), isTrue,
            reason: 'stored node of "$t"');
        expect(sb?.stored.map((w) => w.code).toList(),
            sa?.stored.map((w) => w.code).toList(),
            reason: 'stored warnings of "$t"');
      }

      // Задача 791 ч. 4 — то же с картой сборки: узлы, звено цепочки и
      // узел, которого в записях уже нет.
      final hop = subA.nodes[3].chained!;
      final map = <String, NodeSpec>{
        for (final (ei, e) in entries.indexed)
          for (final (k, n) in e.list.nodes.indexed) 'm$ei-$k': n,
        'P HOP #9': hop,
        'nobody': _node('nobody'),
        'P M1': subA.nodes[1],
      };
      final mapped = EmittedTagLookup(entries, emittedTagMap: map);
      for (final t in [...tags, ...map.keys]) {
        final a = ownerOfTag(t, entries, emittedTagMap: map);
        final b = mapped.ownerOf(t);
        expect((b?.entryIndex, b?.memberIndex),
            (a?.entryIndex, a?.memberIndex),
            reason: 'owner of "$t" (map)');
        final sa = storedNodeOfEmittedTag(t, entries, emittedTagMap: map);
        final sb = mapped.storedNodeOf(t);
        expect(identical(sb?.node, sa?.node), isTrue,
            reason: 'stored node of "$t" (map)');
        expect(sb?.stored.map((w) => w.code).toList(),
            sa?.stored.map((w) => w.code).toList(),
            reason: 'stored warnings of "$t" (map)');
      }
      expect(identical(mapped.storedNodeOf('P HOP #9')?.node, subA.nodes[3]),
          isTrue);
      expect(identical(mapped.storedNodeOf('P M1')?.node, subA.nodes[1]),
          isTrue);
    });
  });

  // Задача 791 ч. 4 — одно имя у корневого сервера и у члена папки (сервер
  // перенесли в папку, копия осталась в корне). Сборка различает их тегом
  // (второй — с номером дедупа « #2»), и с её картой каждый тег ведёт к своей
  // записи; без карты — прежнее поведение: первая запись с этим именем.
  group('Задача 791 ч. 4 — запись тега по карте сборки', () {
    const memberRaw = 'vless://u1@h1.example:443?type=ws&security=tls#Srv';

    ({
      List<SubscriptionEntry> entries,
      NodeSpec root,
      NodeSpec member,
      int rootIndex,
      int folderIndex,
    }) pair({required bool folderFirst}) {
      final root = _node('Srv');
      final rootEntry = SubscriptionEntry(
        list: UserServer(
          id: 'root',
          name: 'root',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          rawBody: '',
          origin: UserSource.manual,
          nodes: [root],
          warnings: const [StoredWarning(code: 'root_w')],
        ),
      );
      final folderEntry = SubscriptionEntry(
        list: FolderServers(
          id: 'F',
          name: 'F',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          members: [
            FolderMember(
              raw: memberRaw,
              warnings: const [StoredWarning(code: 'member_w')],
            ),
          ],
        ),
      );
      final member = (folderEntry.list as FolderServers).members.first.node!;
      expect(member.tag, 'Srv');
      return (
        entries: folderFirst
            ? [folderEntry, rootEntry]
            : [rootEntry, folderEntry],
        root: root,
        member: member,
        rootIndex: folderFirst ? 1 : 0,
        folderIndex: folderFirst ? 0 : 1,
      );
    }

    for (final folderFirst in [false, true]) {
      final order = folderFirst ? 'папка выше корня' : 'корень выше папки';

      test('$order: каждый тег сборки — своя запись', () {
        final p = pair(folderFirst: folderFirst);
        // Сборка идёт по порядку записей: первая получает тег как есть.
        final first = folderFirst ? p.member : p.root;
        final second = folderFirst ? p.root : p.member;
        final map = <String, NodeSpec>{'Srv': first, 'Srv #2': second};

        TagOwner? owner(String t) =>
            ownerOfTag(t, p.entries, emittedTagMap: map);
        final rootTag = folderFirst ? 'Srv #2' : 'Srv';
        final memberTag = folderFirst ? 'Srv' : 'Srv #2';
        expect((owner(rootTag)?.entryIndex, owner(rootTag)?.memberIndex),
            (p.rootIndex, null));
        expect((owner(memberTag)?.entryIndex, owner(memberTag)?.memberIndex),
            (p.folderIndex, 0));

        final lookup = EmittedTagLookup(p.entries, emittedTagMap: map);
        for (final (tag, node, code) in [
          (rootTag, p.root, 'root_w'),
          (memberTag, p.member, 'member_w'),
        ]) {
          final single =
              storedNodeOfEmittedTag(tag, p.entries, emittedTagMap: map);
          final batch = lookup.storedNodeOf(tag);
          for (final s in [single, batch]) {
            expect(identical(s?.node, node), isTrue, reason: tag);
            expect(s?.stored.map((w) => w.code), [code], reason: tag);
          }
          final o = lookup.ownerOf(tag);
          final a = owner(tag);
          expect((o?.entryIndex, o?.memberIndex),
              (a?.entryIndex, a?.memberIndex),
              reason: tag);
        }
      });

      test('$order: без карты — первая запись с этим именем', () {
        final p = pair(folderFirst: folderFirst);
        final firstIndex = folderFirst ? p.folderIndex : p.rootIndex;
        for (final t in ['Srv', 'Srv #2']) {
          expect(ownerOfTag(t, p.entries)?.entryIndex, firstIndex);
          expect(EmittedTagLookup(p.entries).ownerOf(t)?.entryIndex,
              firstIndex);
        }
      });
    }

    test('узел карты ушёл из записей (запись заменена) — поиск по имени', () {
      final p = pair(folderFirst: false);
      final gone = _node('Srv');
      final map = <String, NodeSpec>{'Srv #2': gone};
      expect(ownerOfTag('Srv #2', p.entries, emittedTagMap: map)?.entryIndex,
          p.rootIndex);
      expect(
          EmittedTagLookup(p.entries, emittedTagMap: map)
              .ownerOf('Srv #2')
              ?.entryIndex,
          p.rootIndex);
      expect(
          identical(
              storedNodeOfEmittedTag('Srv #2', p.entries, emittedTagMap: map)
                  ?.node,
              p.root),
          isTrue);
    });

    test('два узла одного имени в подписке: хранимый узел — из карты', () {
      final a = _node('M1');
      final b = _node('M1');
      final entries = [
        SubscriptionEntry(
          list: SubscriptionServers(
            id: 'S',
            name: 'S',
            enabled: true,
            tagPrefix: 'P',
            detourPolicy: DetourPolicy.defaults,
            url: 'https://example.com/S',
            nodes: [a, b],
          ),
        ),
      ];
      final map = <String, NodeSpec>{'P M1': a, 'P M1 #2': b};
      expect(
          identical(
              storedNodeOfEmittedTag('P M1 #2', entries, emittedTagMap: map)
                  ?.node,
              b),
          isTrue);
      expect(
          identical(
              EmittedTagLookup(entries, emittedTagMap: map)
                  .storedNodeOf('P M1 #2')
                  ?.node,
              b),
          isTrue);
    });

    // Вкладка Network экрана исходящего: запись, куда пишется `exit_node`.
    for (final folderFirst in [false, true]) {
      final order = folderFirst ? 'папка выше корня' : 'корень выше папки';
      test('$order: exitNodeTargetForTag — своя запись Tailscale', () {
        TailscaleSpec ts() => TailscaleSpec(id: 'ts', tag: 'ts', label: 'ts');
        final root = ts();
        final member = ts();
        final rootEntry = SubscriptionEntry(
          list: UserServer(
            id: 'root',
            name: 'root',
            enabled: true,
            tagPrefix: '',
            detourPolicy: DetourPolicy.defaults,
            rawBody: '',
            origin: UserSource.manual,
            nodes: [root],
          ),
        );
        final folderEntry = SubscriptionEntry(
          list: FolderServers(
            id: 'F',
            name: 'F',
            enabled: true,
            tagPrefix: '',
            detourPolicy: DetourPolicy.defaults,
            members: [FolderMember(raw: '{"type":"tailscale"}', node: member)],
          ),
        );
        final entries =
            folderFirst ? [folderEntry, rootEntry] : [rootEntry, folderEntry];
        final map = <String, NodeSpec>{
          'ts': folderFirst ? member : root,
          'ts #2': folderFirst ? root : member,
        };
        final rootTag = folderFirst ? 'ts #2' : 'ts';
        final memberTag = folderFirst ? 'ts' : 'ts #2';
        final r = exitNodeTargetForTag(rootTag, entries, emittedTagMap: map)!;
        expect((r.entryIndex, r.memberIndex), (folderFirst ? 1 : 0, null));
        expect(identical(r.node, root), isTrue);
        final m =
            exitNodeTargetForTag(memberTag, entries, emittedTagMap: map)!;
        expect((m.entryIndex, m.memberIndex), (folderFirst ? 0 : 1, 0));
        expect(identical(m.node, member), isTrue);
      });
    }
  });
}
