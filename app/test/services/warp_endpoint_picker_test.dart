import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/warp/warp_client.dart' show WarpApi;
import 'package:lxbox/services/warp/warp_endpoint_picker.dart';
import 'package:lxbox/services/usage_region.dart';

/// §136 — рандом WARP-endpoint из asset (формат ip:port, диапазоны, SNI-пул).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // §425 — без явного региона load() спросил бы настройку (SettingsStorage →
  // path_provider) и нативный детект; в тестах регион фиксируем сами.
  setUp(() {
    WarpEndpointPicker.resetForTest();
    UsageRegion.resetForTest();
  });

  test('load: asset парсится, есть данные', () async {
    final p = await WarpEndpointPicker.load(region: '');
    expect(p.hasData, isTrue);
    expect(p.sniPool, isNotEmpty);
  });

  test('§386 endpointsPreset: непуст, recommended — явный ключ и есть в списке',
      () async {
    final p = await WarpEndpointPicker.load(region: '');
    expect(p.endpointsPreset, isNotEmpty);
    expect(p.recommendedEndpoint, 'engage.cloudflareclient.com:2408');
    expect(p.endpointsPreset, contains(p.recommendedEndpoint));
    // Каждый пункт — host:port (порт числовой).
    for (final e in p.endpointsPreset) {
      final i = e.lastIndexOf(':');
      expect(i, greaterThan(0), reason: e);
      expect(int.tryParse(e.substring(i + 1)), isNotNull, reason: e);
    }
  });

  test('§386/§420 masqueHostsPreset: recommended — явный ключ, IP обоих '
      'транспортов (его же отдаёт регистрация), без масок', () async {
    final p = await WarpEndpointPicker.load(region: '');
    expect(p.masqueHostsPreset, ['162.159.198.2', '162.159.199.2']);
    expect(p.recommendedMasqueHost, '162.159.198.2');
    expect(p.masqueHostsPreset, contains(p.recommendedMasqueHost));
    for (final h in p.masqueHostsPreset) {
      expect(h.contains('/'), isFalse, reason: h);
    }
  });

  test('§305 randomEndpoint: host:port, порт валиден, v4/v6-хост', () async {
    final p = await WarpEndpointPicker.load(region: '');
    // v4: a.b.c.d:port; v6: [....]:port (полный рандом по CIDR, не только .1-.10).
    final v4 = RegExp(r'^(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}):(\d{1,5})$');
    final v6 = RegExp(r'^\[[0-9a-f:]+\]:(\d{1,5})$');
    for (var i = 0; i < 200; i++) {
      final ep = p.randomEndpoint();
      expect(ep, isNotNull);
      final port = int.parse(ep!.substring(ep.lastIndexOf(':') + 1));
      expect(port, inInclusiveRange(1, 65535), reason: 'port $port (ep=$ep)');
      expect(v4.hasMatch(ep) || v6.hasMatch(ep), isTrue,
          reason: 'не host:port: $ep');
    }
  });

  test('§305 randomEndpoint: v4-хосты в известных Cloudflare-блоках', () async {
    final p = await WarpEndpointPicker.load(region: '');
    final seen = <String>{};
    for (var i = 0; i < 500; i++) {
      final ep = p.randomEndpoint()!;
      if (ep.startsWith('[')) continue; // v6 — пропускаем для этой проверки
      final prefix = ep.substring(0, ep.lastIndexOf('.') + 1);
      seen.add(prefix);
    }
    // твёрдые v4-блоки (162.159.*/188.114.*).
    expect(
        seen.any((p) => p.startsWith('162.159.') || p.startsWith('188.114.')),
        isTrue,
        reason: 'не видели твёрдых блоков: $seen');
  });

  test('randomSni: непустой из пула, варьируется', () async {
    final p = await WarpEndpointPicker.load(region: '');
    final seen = <String>{};
    for (var i = 0; i < 100; i++) {
      final s = p.randomSni();
      expect(s.isNotEmpty, isTrue);
      expect(p.sniPool.contains(s), isTrue);
      seen.add(s);
    }
    expect(seen.length, greaterThan(1), reason: 'SNI не варьируется');
  });

  test('§425 корень sni_pool — международные, БЕЗ .ru; loc.ru — с ними', () async {
    final p = await WarpEndpointPicker.load(region: '');
    expect(p.sniPool, contains('www.google.com'));
    expect(p.sniPool.where((s) => s.endsWith('.ru')), isEmpty);
    expect(p.masqueSniPool.where((s) => s.endsWith('.ru')), isEmpty);

    final ru = await WarpEndpointPicker.load(region: 'ru');
    expect(ru.sniPool, contains('gosuslugi.ru'));
    expect(ru.sniPool, contains('www.google.com'));
    expect(ru.masqueSniPool, contains('gosuslugi.ru'));
    // Блоки и порты те же; у адресов WireGuard другой только порядок.
    expect(ru.endpointsPreset, unorderedEquals(p.endpointsPreset));
    expect(p.endpointsPreset.first, p.recommendedEndpoint);
    expect(ru.endpointsPreset.first, ru.recommendedEndpoint);
    expect(ru.masqueHostsPreset, p.masqueHostsPreset);
    // И имя, с которого начинает MASQUE; WireGuard — без изменений.
    expect(ru.recommendedMasqueSni, '2gis.com');
    expect(ru.masqueSniPool.first, '2gis.com');
    expect(ru.sniPool, isNot(contains('2gis.com')));
    expect(p.masqueSniPool, isNot(contains('2gis.com')));
    expect(ru.recommendedMasqueHost, p.recommendedMasqueHost);
    expect(ru.masquePortsFor('h3'), p.masquePortsFor('h3'));
  });

  test('MASQUE: имя по стране — своё первым, Cloudflare последними', () async {
    final root = await WarpEndpointPicker.load(region: '');
    expect(root.recommendedMasqueSni, 'www.apple.com');
    final regions = await WarpEndpointPicker.availableRegions();
    expect(regions, containsAll(['ru', 'by', 'kz', 'cn', 'ir', 'tr']));
    for (final cc in ['', 'us', ...regions]) {
      final p = await WarpEndpointPicker.load(region: cc);
      final pool = p.masqueSniPool;
      expect(pool.first, p.recommendedMasqueSni, reason: cc);
      expect(pool.toSet(), hasLength(pool.length), reason: cc);
      final cf = [for (final s in pool) s.contains('cloudflare')];
      expect(cf.indexOf(true), pool.length - 2, reason: cc);
      // Автоматический мастер: два общих имени, два своих, Cloudflare.
      final own = regions.contains(cc);
      expect(p.scan!.masqueQuickSnis, [
        'www.apple.com',
        'www.microsoft.com',
        if (own) ...pool.take(2),
        'www.cloudflare.com',
      ], reason: cc);
      // Своё раньше международного.
      final world = [for (final s in pool) root.masqueSniPool.contains(s)];
      expect(world.lastIndexOf(false), lessThan(world.indexOf(true)),
          reason: cc);
      if (regions.contains(cc)) expect(world.first, isFalse, reason: cc);
      // Адреса и порты регион не трогает.
      expect(p.recommendedMasqueHost, root.recommendedMasqueHost);
      expect(p.masquePortsFor('h3'), root.masquePortsFor('h3'));
      if (cc != 'ru') expect(p.sniPool, root.sniPool, reason: cc);
    }
  });

  test('§425 availableRegions читает ключи loc; неизвестный регион = корень',
      () async {
    expect(await WarpEndpointPicker.availableRegions(), contains('ru'));
    final p = await WarpEndpointPicker.load(region: '');
    final zz = await WarpEndpointPicker.load(region: 'zz');
    expect(zz.sniPool, p.sniPool);
    expect(zz.masqueSniPool, p.masqueSniPool);
  });

  test('§425 кэш пикера привязан к региону', () async {
    final a = await WarpEndpointPicker.load(region: '');
    final b = await WarpEndpointPicker.load(region: 'ru');
    expect(identical(a, b), isFalse);
    expect(b.sniPool, contains('gosuslugi.ru'));
    final c = await WarpEndpointPicker.load(region: 'ru');
    expect(identical(b, c), isTrue);
  });

  test('§136 WG sni_pool НЕ содержит cloudflare-доменов (device-smoke: режутся)',
      () async {
    final p = await WarpEndpointPicker.load(region: '');
    // Iliya 2026-06-16: cloudflare-quic.com → нет соединения (DPI читает SNI
    // внутри junk-приманки §136 → cloudflare-* палевно). ТОЛЬКО для WG-пула.
    for (final s in p.sniPool) {
      expect(s.contains('cloudflare'), isFalse,
          reason: 'cloudflare-SNI палевен в WG-masquerade: $s');
    }
  });

  // §305 — asset несёт device-verified MASQUE-данные боевого теста.
  test('§305 masque-блоки asset = только живые .198/.199', () async {
    final p = await WarpEndpointPicker.load(region: '');
    expect(p.masqueV4Cidr, ['162.159.198.0/24', '162.159.199.0/24']);
    // §305/§420 — h3 живёт только на 4 хостах (device-verified 05.09.2026
    // живыми туннелями), не по всему блоку: общие .2 + h3-only .1.
    expect(p.masqueH3Hosts, [
      '162.159.198.2',
      '162.159.199.2',
      '162.159.198.1',
      '162.159.199.1',
    ]);
    expect(p.scan!.masqueH3HostsExtra, ['162.159.198.1', '162.159.199.1']);
    // §420 — по TCP 443 на .1 сидит CDN-edge: из h2-рандома исключены.
    expect(p.scan!.masqueH2Exclude, ['162.159.198.1', '162.159.199.1']);
  });

  test('§420 masqueHostsFor: h3 — общие + h3-only; h2 и auto — только общие',
      () async {
    final p = await WarpEndpointPicker.load(region: '');
    expect(p.masqueHostsFor('h3'), p.masqueH3Hosts);
    expect(p.masqueHostsFor('h2'), ['162.159.198.2', '162.159.199.2']);
    expect(p.masqueHostsFor('auto'), ['162.159.198.2', '162.159.199.2']);
  });

  test('§305 randomMasqueIp: h3 — ТОЛЬКО 4 живых хоста, h2 — весь блок',
      () async {
    final p = await WarpEndpointPicker.load(region: '');
    const h3hosts = {
      '162.159.198.1',
      '162.159.198.2',
      '162.159.199.1',
      '162.159.199.2',
    };
    final h2seen = <String>{};
    for (var i = 0; i < 100; i++) {
      // h3 — рандом по узкому списку: любой результат обязан быть живым хостом.
      final ipH3 = p.randomMasqueIp(network: 'h3');
      expect(h3hosts, contains(ipH3), reason: 'h3 IP $ipH3 вне живых хостов');
      // h2 — по всему блоку.
      final ipH2 = p.randomMasqueIp(network: 'h2');
      expect(ipH2, isNotNull);
      expect(ipH2!.startsWith('162.159.198.') ||
          ipH2.startsWith('162.159.199.'), isTrue,
          reason: 'h2 IP $ipH2 вне masque-блоков');
      // §420 — h3-only адреса (.1) из h2-рандома исключены.
      expect(ipH2, isNot(anyOf('162.159.198.1', '162.159.199.1')),
          reason: 'h2 IP $ipH2 — h3-only хост');
      h2seen.add(ipH2);
    }
    // h2 действительно варьируется по блоку, а не сидит на 4 адресах.
    expect(h2seen.length, greaterThan(h3hosts.length),
        reason: 'h2 должен разбрасываться шире, чем h3-список');
    const allPorts = [443, 500, 1701, 4500, 4443, 8443, 8095];
    expect(allPorts, contains(p.randomMasquePortFor('h3')));
    expect(allPorts, contains(p.randomMasquePortFor('h2')));
  });

  test('§418 api.hosts из asset: devices первым, legacy запасным; '
      'зашитый fallback клиента совпадает с asset', () async {
    final p = await WarpEndpointPicker.load(region: '');
    expect(p.apiHosts, [
      'https://api.devices.cloudflare.com',
      'https://api.cloudflareclient.com',
    ]);
    // Один список в двух местах намеренно (asset — боевой, const — на случай
    // битого asset); расхождение = кто-то поправил одно и забыл другое.
    expect(p.apiHosts, WarpApi.fallbackHosts);
  });
}
