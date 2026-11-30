import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/stats_screen/network_merge_stats.dart';

/// Задача 774 — статистика по сетям («Wi-Fi + мобильная сеть вместе»).
void main() {
  MeterConn conn(
    String id,
    List<String> chains, {
    int up = 0,
    int down = 0,
    bool closed = false,
    int createdAt = 0,
    int closedAt = 0,
  }) => (
    id: id,
    chains: chains,
    uplink: up,
    downlink: down,
    closed: closed,
    createdAt: createdAt,
    closedAt: closedAt,
  );

  test('сеть соединения — по копии в цепочке', () {
    expect(mergeNetOf(['vpn-1', 'WARP', 'WARP@wifi']), MergeNet.wifi);
    expect(
      mergeNetOf(['vpn-1', 'WARP@cellular', 'net-merge@cellular']),
      MergeNet.cellular,
    );
    expect(mergeNetOf(['vpn-1', 'node']), isNull);
  });

  test('трафик копится приростами, скорость — по интервалу', () {
    final m = NetworkMergeMeter();
    final t0 = DateTime(2026, 11, 30, 12);
    expect(m.hasData, isFalse);

    m.updateConnections([
      conn('a', ['X@wifi'], up: 100, down: 1000),
      conn('b', ['X@cellular'], down: 500),
      conn('c', ['direct'], down: 9999), // не раздвоен — мимо счёта
    ], t0);
    expect(m.hasData, isTrue);
    var wifi = m.statsOf(MergeNet.wifi);
    expect(wifi.down, 1000);
    expect(wifi.up, 100);
    expect(wifi.active, 1);
    expect(wifi.total, 1);
    // Первый снимок засевает итог, скорости ещё нет.
    expect(wifi.rateDown, 0);

    m.updateConnections([
      conn('a', ['X@wifi'], up: 100, down: 3000, closed: true),
      conn('b', ['X@cellular'], down: 4500),
      conn('d', ['X@cellular'], down: 1000),
    ], t0.add(const Duration(seconds: 2)));
    wifi = m.statsOf(MergeNet.wifi);
    final cell = m.statsOf(MergeNet.cellular);
    expect(wifi.down, 3000);
    expect(wifi.active, 0, reason: 'закрытое не активно');
    expect(wifi.rateDown, 1000); // 2000 байт за 2 с
    expect(cell.down, 5500);
    expect(cell.total, 2);
    expect(cell.active, 2);
    expect(cell.rateDown, 2500); // (4000 + 1000) за 2 с
    expect(cell.peakDown, 2500);

    // Закрытое выпало из ленты ядра — итог не уменьшается.
    m.updateConnections([
      conn('b', ['X@cellular'], down: 4500),
    ], t0.add(const Duration(seconds: 3)));
    expect(m.statsOf(MergeNet.wifi).down, 3000);
    expect(m.statsOf(MergeNet.cellular).rateDown, 0);
    expect(m.statsOf(MergeNet.cellular).peakDown, 2500);
  });

  test(
    'пик восстанавливается по истории соединений (экран открыт после загрузки)',
    () {
      final t0 = DateTime(2026, 11, 30, 12);
      final ms = t0.millisecondsSinceEpoch;
      final m = NetworkMergeMeter()
        ..updateConnections([
          // Два потока на Wi-Fi одновременно: 10 МБ за 2 с и 6 МБ за 2 с.
          conn(
            'a',
            ['X@wifi'],
            down: 10000000,
            closed: true,
            createdAt: ms - 60000,
            closedAt: ms - 58000,
          ),
          conn(
            'b',
            ['X@wifi'],
            down: 6000000,
            closed: true,
            createdAt: ms - 60000,
            closedAt: ms - 58000,
          ),
          // Позже и отдельно — не складывается с ними.
          conn(
            'c',
            ['X@wifi'],
            down: 2000000,
            closed: true,
            createdAt: ms - 58000,
            closedAt: ms - 57000,
          ),
          // Мелкий запрос за 10 мс — считается секундным, без выброса.
          conn(
            'd',
            ['X@cellular'],
            down: 50000,
            closed: true,
            createdAt: ms - 30000,
            closedAt: ms - 29990,
          ),
        ], t0);
      expect(m.statsOf(MergeNet.wifi).peakDown, 8000000); // (10+6) МБ / 2 с
      expect(m.statsOf(MergeNet.cellular).peakDown, 50000);
    },
  );

  test('состояние сети — по проверкам копий в группах', () {
    final m = NetworkMergeMeter()
      ..updateGroups([
        (tag: 'WARP@wifi', delay: 180),
        (tag: 'WARP@cellular', delay: 0),
        (tag: 'direct-out@wifi', delay: 90),
        (tag: 'direct-out@cellular', delay: 300),
        // Та же копия в другой группе не считается дважды.
        (tag: 'WARP@wifi', delay: 180),
        (tag: 'vpn-1', delay: 50),
      ]);
    expect(m.hasData, isTrue);
    final wifi = m.statsOf(MergeNet.wifi);
    expect((wifi.alive, wifi.members, wifi.bestDelay), (2, 2, 90));
    final cell = m.statsOf(MergeNet.cellular);
    expect((cell.alive, cell.members, cell.bestDelay), (1, 2, 300));
  });

  test('веса из конфига — по членам балансировщика', () {
    expect(
      mergeWeightsOf({
        'outbounds': [
          {
            'type': 'urltest',
            'tag': 'auto',
            'outbounds': ['a', 'b'],
          },
          {
            'type': 'urltest',
            'tag': 'T',
            'outbounds': ['T@wifi', 'T@wifi+2', 'T@cellular'],
          },
        ],
      }),
      (2, 1),
    );
    expect(mergeWeightsOf({'outbounds': []}), isNull);
    expect(mergeWeightsOf('junk'), isNull);
  });
}
