import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/auto_select.dart' show kMaxPoolTolerance;
import 'package:lxbox/models/codec/source_replace_record.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/services/builder/source_replace_build.dart'
    show buildAutoGroup;
import 'package:lxbox/models/parser_config.dart';

void main() {
  group('Direction JSON round-trip', () {
    test('full direction with auto → JSON → Direction', () {
      const original = Direction(
        tag: 'vpn-2',
        label: 'Стриминг',
        enabled: false,
        includeDirect: true,
        nodeFilter: '🇩🇪|🇳🇱',
        defaultFilter: 'Premium',
        interruptExistConnections: false,
        auto: DirectionAuto(
          url: 'https://example.com/generate_204',
          interval: '3m',
          tolerance: 30,
          idleTimeout: '20m',
          interruptExistConnections: true,
        ),
      );

      final restored = Direction.fromJson(original.toJson());

      expect(restored.tag, 'vpn-2');
      expect(restored.label, 'Стриминг');
      expect(restored.enabled, false);
      expect(restored.includeDirect, true);
      expect(restored.nodeFilter, '🇩🇪|🇳🇱');
      expect(restored.defaultFilter, 'Premium');
      expect(restored.interruptExistConnections, false);
      expect(restored.auto, isNotNull);
      expect(restored.auto!.url, 'https://example.com/generate_204');
      expect(restored.auto!.interval, '3m');
      expect(restored.auto!.tolerance, 30);
      expect(restored.auto!.idleTimeout, '20m');
      expect(restored.auto!.interruptExistConnections, true);
    });

    test('§201 — includeBlock round-trip + дефолт false', () {
      const c = Direction(tag: 'vpn-2', label: 'x', includeBlock: true);
      final r = Direction.fromJson(c.toJson());
      expect(r.includeBlock, true);
      expect(c.toJson()['include_block'], true);
      // дефолт false для старых Направлений без ключа
      expect(Direction.fromJson({'tag': 'vpn-1'}).includeBlock, false);
    });

    test('§197 — nodeFilterInvert round-trip', () {
      const c = Direction(
          tag: 'vpn-2', label: 'x', nodeFilter: 'bypass', nodeFilterInvert: true);
      final r = Direction.fromJson(c.toJson());
      expect(r.nodeFilterInvert, true);
      expect(r.nodeFilter, 'bypass');
      expect(c.toJson()['node_filter_invert'], true);
    });

    test('§197 — nodeFilterInvert дефолт false для старых Направлений', () {
      final c = Direction.fromJson({'tag': 'vpn-1', 'node_filter': 'x'});
      expect(c.nodeFilterInvert, false);
    });

    test('defaults applied on missing keys', () {
      final c = Direction.fromJson({'tag': 'vpn-5'});
      expect(c.label, 'vpn-5'); // label fallback к tag
      expect(c.enabled, true);
      expect(c.includeDirect, false);
      expect(c.nodeFilter, '');
      expect(c.defaultFilter, '');
      expect(c.interruptExistConnections, true);
      expect(c.auto, isNull);
    });
  });

  group('§604 — умолчания DirectionAuto и фильтр узлов', () {
    test('filterNodeTags учитывает «Exclude matching»', () {
      const tags = ['a-DE', 'b-nl', 'c-de'];
      expect(const Direction(tag: 'vpn-2', label: 'x', nodeFilter: 'de')
          .filterNodeTags(tags), ['a-DE', 'c-de']);
      expect(
          const Direction(
                  tag: 'vpn-2',
                  label: 'x',
                  nodeFilter: 'de',
                  nodeFilterInvert: true)
              .filterNodeTags(tags),
          ['b-nl']);
      expect(
          const Direction(tag: 'vpn-2', label: 'x', nodeFilterInvert: true)
              .filterNodeTags(tags),
          tags,
          reason: 'пустой фильтр — все узлы, инверсия не действует');
      expect(const Direction(tag: 'vpn-2', label: 'x', nodeFilter: '(')
          .filterNodeTags(tags), tags,
          reason: 'битый regex — все узлы');
    });
  });

  group('§393 A3 — include[]', () {
    test('round-trip: список тегов переживает toJson/fromJson', () {
      const c = Direction(
          tag: 'vpn-3', label: 'x', include: ['vpn-1', 'vpn-2']);
      final json = c.toJson();
      expect(json['include'], ['vpn-1', 'vpn-2']);
      expect(Direction.fromJson(json).include, ['vpn-1', 'vpn-2']);
    });

    test('пустой include ключа НЕ пишет (байт-совместимость §221)', () {
      const c = Direction(tag: 'vpn-1', label: 'x');
      expect(c.toJson().containsKey('include'), false);
    });

    test('отсутствие ключа на чтении = пустой список', () {
      expect(Direction.fromJson({'tag': 'vpn-1'}).include, isEmpty);
      // Не-список тоже: мусор не должен доезжать до билдера.
      expect(Direction.fromJson({'tag': 'vpn-1', 'include': 'vpn-2'}).include,
          isEmpty);
    });

    test('чтение нормализует: trim, без пустых, без дублей, без не-строк', () {
      final c = Direction.fromJson({
        'tag': 'vpn-3',
        'include': [' vpn-1 ', '', 'vpn-1', 42, 'vpn-2'],
      });
      expect(c.include, ['vpn-1', 'vpn-2']);
    });
  });

  group('§393 A3 — nextDirectionTag', () {
    test('пусто → vpn-1', () {
      expect(nextDirectionTag(const []), 'vpn-1');
    });

    test('первый свободный, а не «максимум + 1» (дыра в нумерации)', () {
      expect(nextDirectionTag(const ['vpn-1', 'vpn-3']), 'vpn-2');
      expect(nextDirectionTag(const ['vpn-2', 'vpn-3']), 'vpn-1');
    });

    test('произвольные теги нумерацию не занимают', () {
      expect(nextDirectionTag(const ['ru-exit', 'proxy-out']), 'vpn-1');
      expect(nextDirectionTag(const ['vpn-1', 'ru-exit']), 'vpn-2');
    });

    test('потолка нет: >10 выдаётся штатно', () {
      final used = [for (var i = 1; i <= 10; i++) 'vpn-$i'];
      expect(nextDirectionTag(used), 'vpn-11');
      expect(nextDirectionTag([...used, 'vpn-11', 'vpn-12']), 'vpn-13');
    });

    test('auto-двойники нумерацию не занимают (vpn-1-auto ≠ vpn-N)', () {
      expect(nextDirectionTag(const ['vpn-1-auto']), 'vpn-1');
    });
  });

  group('§393 A3 — directionTagConflict', () {
    test('свободный тег → null', () {
      expect(directionTagConflict('ru-exit', const ['vpn-1']), isNull);
      expect(directionTagConflict('vpn-2', const ['vpn-1']), isNull);
    });

    test('пустой / только пробелы → empty', () {
      expect(directionTagConflict('', const []), 'empty');
      expect(directionTagConflict('   ', const []), 'empty');
    });

    test('служебные теги конфига и псевдо-цели правил → reserved', () {
      for (final t in ['direct-out', 'block', 'block-out', 'dns-out', 'direct',
        'reject', 'drop']) {
        expect(directionTagConflict(t, const []), 'reserved', reason: t);
      }
    });

    test('дубль существующего → duplicate', () {
      expect(directionTagConflict('vpn-1', const ['vpn-1']), 'duplicate');
      // trim применяется до сравнения.
      expect(directionTagConflict(' vpn-1 ', const ['vpn-1']), 'duplicate');
    });

    test('коллизия с auto-двойником в обе стороны → auto_twin', () {
      expect(directionTagConflict('vpn-1-auto', const ['vpn-1']), 'auto_twin');
      expect(directionTagConflict('exit', const ['exit-auto']), 'auto_twin');
      // Без родителя `vpn-9` тег `vpn-9-auto` свободен.
      expect(directionTagConflict('vpn-9-auto', const ['vpn-1']), isNull);
    });
  });

  group('§198 — defaultDirectionLabel (цифра в кружке)', () {
    test('directionNumberOf парсит vpn-N', () {
      expect(directionNumberOf('vpn-1'), 1);
      expect(directionNumberOf('vpn-7'), 7);
      expect(directionNumberOf('vpn-1-auto'), isNull);
      expect(directionNumberOf('direct-out'), isNull);
    });
  });

  group('Direction computed', () {
    test('autoTag производный, не из storage', () {
      const c = Direction(tag: 'vpn-4', label: 'x');
      expect(c.autoTag, 'vpn-4-auto');
      expect(c.toJson().containsKey('auto_tag'), false);
    });
  });

  group('DirectionAuto tolerance clamp (§161 uint16)', () {
    test('из JSON выше 65535 → clamp', () {
      final a = DirectionAuto.fromJson({'tolerance': 999999});
      expect(a.tolerance, 65535);
    });

    test('отрицательный → 0', () {
      final a = DirectionAuto.fromJson({'tolerance': -5});
      expect(a.tolerance, 0);
    });

    test('copyWith тоже clamp', () {
      const a = DirectionAuto();
      expect(a.copyWith(tolerance: 70000).tolerance, 65535);
      expect(a.copyWith(tolerance: 100).tolerance, 100);
    });

    test('toJson переклампливает на всякий случай', () {
      // конструктор не клампит (const), но toJson — да
      const a = DirectionAuto(tolerance: 80000);
      expect(a.toJson()['tolerance'], 65535);
    });
  });

  group('§208 — DirectionAuto balancer (round_robin)', () {
    test('старый JSON без mode/balancer → дефолты (обратная совместимость)', () {
      final a = DirectionAuto.fromJson({
        'url': 'https://x/204',
        'interval': '5m',
        'tolerance': 50,
        'idle_timeout': '30m',
        'interrupt_exist_connections': false,
      });
      expect(a.mode, UrltestMode.fastest);
      expect(a.pool, 3);
      expect(a.poolTolerance, 0);
      expect(a.stickyHash, kDefaultStickyHash);
    });

    test('round_robin полный round-trip через JSON', () {
      const a = DirectionAuto(
        mode: UrltestMode.balancer,
        pool: 5,
        poolTolerance: 80,
        stickyHash: [StickyHashKey.domain, StickyHashKey.destIp],
      );
      final r = DirectionAuto.fromJson(a.toJson());
      expect(r.mode, UrltestMode.balancer);
      expect(r.pool, 5);
      expect(r.poolTolerance, 80);
      expect(r.stickyHash, [StickyHashKey.domain, StickyHashKey.destIp]);
    });

    test('toJson — mode в корне, balancer вложен', () {
      const a = DirectionAuto(
        mode: UrltestMode.balancer,
        pool: 4,
        poolTolerance: 10,
        stickyHash: [StickyHashKey.process],
      );
      final j = a.toJson();
      expect(j['mode'], 'balancer'); // §773 — хранение формы 2
      final bal = j['balancer'] as Map<String, dynamic>;
      expect(bal['pool'], 4);
      expect(bal['pool_tolerance'], 10);
      expect(bal['sticky_hash'], ['process']);
    });

    test('явный sticky_hash [] → пустой список (липкость выкл)', () {
      // round-trip пустого набора: [] остаётся [], НЕ дефолтится.
      const a = DirectionAuto(
          mode: UrltestMode.balancer, stickyHash: <StickyHashKey>[]);
      final r = DirectionAuto.fromJson(a.toJson());
      expect(r.stickyHash, isEmpty);
      expect((a.toJson()['balancer'] as Map)['sticky_hash'], isEmpty);
    });

    test('pool clamp: 0/отриц → 1', () {
      expect(DirectionAuto.fromJson({
        'balancer': {'pool': 0}
      }).pool, 1);
      expect(DirectionAuto.fromJson({
        'balancer': {'pool': -3}
      }).pool, 1);
      expect(const DirectionAuto().copyWith(pool: 0).pool, 1);
    });

    test('§604: poolTolerance clamp по пределу ядра 15000, как у узла', () {
      expect(DirectionAuto.fromJson({
        'balancer': {'pool_tolerance': 999999}
      }).poolTolerance, kMaxPoolTolerance);
      expect(DirectionAuto.fromJson({
        'balancer': {'pool_tolerance': 20000}
      }).poolTolerance, 15000);
      expect(const DirectionAuto().copyWith(poolTolerance: 20000).poolTolerance,
          15000);
      expect(
          (const DirectionAuto(poolTolerance: 20000).toJson()['balancer']
              as Map)['pool_tolerance'],
          15000);
      // Свёртка: запись бэкапа/хранилища и эмиссия группы.
      expect(
          directionAutoFromRecord({'pool_tolerance': 20000}).poolTolerance,
          15000);
      expect(
          (buildAutoGroup(
            tag: 'f-auto',
            outbounds: const ['a'],
            a: const DirectionAuto(
                mode: UrltestMode.balancer, poolTolerance: 20000),
          )['balancer'] as Map)['pool_tolerance'],
          15000);
      expect(DirectionAuto.fromJson({
        'balancer': {'pool_tolerance': 15000}
      }).poolTolerance, 15000);
      expect(DirectionAuto.fromJson({
        'balancer': {'pool_tolerance': -5}
      }).poolTolerance, 0);
    });

    test('sticky-элемент без чипа хранится и уходит ядру как есть', () {
      final a = DirectionAuto.fromJson({
        'balancer': {
          'sticky_hash': ['process', 'base_domain|dest_ip', 'dest_port']
        }
      });
      expect(a.stickyHash, [StickyHashKey.process, StickyHashKey.destPort]);
      const asRead = ['process', 'base_domain|dest_ip', 'dest_port'];
      expect(a.stickyAsRead, asRead);
      // Хранилище, канон и группа ядра — список как записан, в том же порядке.
      final back = DirectionAuto.fromJson(a.toJson());
      expect(back.stickyAsRead, asRead);
      final rec = directionAutoToRecord(a.copyWith(mode: UrltestMode.balancer));
      expect(rec['sticky_hash'], asRead);
      expect(directionAutoFromRecord(rec).stickyAsRead, asRead);
      // Чип выключили и включили другой: записанный порядок держится,
      // новый — в конце.
      expect(
          stickyHashWire(
              [StickyHashKey.destPort, StickyHashKey.sourceIp], asRead),
          ['base_domain|dest_ip', 'dest_port', 'source_ip']);
      // Список из одних знакомых — как раньше, по чипам.
      expect(stickyHashAsRead(['domain', 'process']), isEmpty);
      expect(
          (buildAutoGroup(
            tag: 'f-auto',
            outbounds: const ['a'],
            a: a.copyWith(mode: UrltestMode.balancer),
          )['balancer'] as Map)['sticky_hash'],
          asRead);
    });

    test('только элементы без чипа — не выключение', () {
      final a = DirectionAuto.fromJson({
        'mode': 'balancer',
        'balancer': {
          'sticky_hash': ['process|source_ip', 'base_domain|process|dest_ip']
        }
      });
      // Цепочка чипа «domain+» — знакомый элемент, process|source_ip — нет.
      expect(a.stickyHash, [StickyHashKey.siteChain]);
      expect(
          (buildAutoGroup(tag: 'f-auto', outbounds: const ['a'], a: a)[
              'balancer'] as Map)['sticky_hash'],
          ['process|source_ip', 'base_domain|process|dest_ip']);
      expect(directionAutoFromRecord({
        'sticky_hash': ['none']
      }).stickyAsRead, isEmpty);
      expect(a.stickyAsRead,
          ['process|source_ip', 'base_domain|process|dest_ip']);
    });
  });

  group('чип «domain» и галочка «+» (21.12.2026)', () {
    test('значения чипа на проводе', () {
      expect(StickyHashKey.baseDomain.wire, 'base_domain');
      expect(StickyHashKey.siteChain.wire, 'base_domain|process|dest_ip');
      expect(StickyHashKey.fromWire('base_domain|process|dest_ip'),
          StickyHashKey.siteChain);
      expect(stickyHashAsRead(['process', 'base_domain|process|dest_ip']),
          isEmpty);
    });

    test('новая группа: process и domain+', () {
      expect(kDefaultStickyHash,
          [StickyHashKey.process, StickyHashKey.siteChain]);
      expect(
          stickyHashWire(kDefaultStickyHash, const []),
          ['process', 'base_domain|process|dest_ip']);
    });

    test('прежний domain в форме — domain без «+», пишется base_domain', () {
      final keys = stickyKeysForForm(
          [StickyHashKey.process, StickyHashKey.domain]);
      expect(keys, {StickyHashKey.process, StickyHashKey.baseDomain});
      final out = StickyHashKey.values.where(keys.contains).toList();
      expect(stickyHashWire(out, const []), ['process', 'base_domain']);
      // Рядом с элементом без чипа: прежний domain уходит, base_domain — в конец.
      expect(stickyHashWire(out, const ['domain', 'process|source_ip', 'process']),
          ['process|source_ip', 'process', 'base_domain']);
    });

    test('прежний domain без открытия формы уходит ядру как был', () {
      final a = DirectionAuto.fromJson({
        'balancer': {
          'sticky_hash': ['process', 'domain']
        }
      });
      expect(a.toJson()['balancer']['sticky_hash'], ['process', 'domain']);
    });
  });

  group('Direction.seedFromDefault (миграция §267)', () {
    test('структурные поля из default_directions + шаблона direction', () {
      final dc =
          DefaultDirection(tag: 'vpn-1', label: 'Главный', defaultEnabled: true);
      final tpl = DirectionTemplate(
        include: const ['direct'],
        options: const {'interrupt_exist_connections': true},
      );
      final c = Direction.seedFromDefault(dc, tpl, enabled: true);
      expect(c.tag, 'vpn-1');
      expect(c.label, 'Главный');
      expect(c.includeDirect, true); // include ∋ direct
      expect(c.interruptExistConnections, true);
      expect(c.nodeFilter, '');
      expect(c.defaultFilter, ''); // Решение 6
      expect(c.auto, isNull); // auto передаётся снаружи; здесь не задан
    });

    test('label fallback к tag когда пусто; include пуст → без direct', () {
      final dc = DefaultDirection(tag: 'vpn-3');
      final c = Direction.seedFromDefault(dc, DirectionTemplate(), enabled: false);
      expect(c.label, 'vpn-3');
      expect(c.includeDirect, false); // include пуст
    });
  });

  // §612 (контракт 1.1.111) — режим failover: удержание узла до отказа.
  group('§612 — UrltestMode.hold', () {
    test('wire и чтение', () {
      // §773 — хранение формы 2: `hold`; `failover` — упорядоченный режим,
      // прежний смысл — только у чтения старой формы.
      expect(UrltestMode.hold.wire, 'hold');
      expect(UrltestMode.fromWire('hold'), UrltestMode.hold);
      expect(UrltestMode.fromWire('failover'), UrltestMode.failover);
      expect(UrltestMode.fromLegacyWire('failover'), UrltestMode.hold);
      // Запись без mode — умолчание схемы, fastest.
      expect(UrltestMode.fromWire(null), UrltestMode.fastest);
    });

    test('Direction auto: круг JSON хранения и записи бэкапа', () {
      const a = DirectionAuto(mode: UrltestMode.hold, tolerance: 80);
      expect(DirectionAuto.fromJson(a.toJson()).mode, UrltestMode.hold);
      final rec = directionAutoToRecord(a);
      expect(rec['mode'], 'hold');
      expect(rec.containsKey('pool'), isFalse);
      expect(directionAutoFromRecord(rec).mode, UrltestMode.hold);
    });

    // §773 — ядро lx.40: удержание = fastest + tolerance:false.
    test('эмит двойника: fastest + tolerance:false, без balancer', () {
      final g = buildAutoGroup(
        tag: 'vpn-1-auto',
        outbounds: const ['a', 'b'],
        a: const DirectionAuto(mode: UrltestMode.hold, tolerance: 50),
      );
      expect(g['mode'], 'fastest');
      expect(g['tolerance'], false);
      expect(g.containsKey('balancer'), isFalse);
    });

    test('least_test по-прежнему без mode, с tolerance', () {
      final g = buildAutoGroup(
        tag: 'vpn-1-auto',
        outbounds: const ['a'],
        a: const DirectionAuto(tolerance: 50),
      );
      expect(g.containsKey('mode'), isFalse);
      expect(g['tolerance'], 50);
    });
  });
}
