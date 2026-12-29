import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/services/backup_service.dart';
import 'package:lxbox/services/builder/post_steps.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/services/usage_region.dart';

/// Merge на новой установке: маршрутизация получателя заводская — категория
/// Routing берётся из файла целиком. Изменено хоть что-то — обычное слияние.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;

  void region(String cc) {
    UsageRegion.resetForTest();
    UsageRegion.detectorOverride = () async => cc;
  }

  setUp(() {
    region('ru');
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (c) async => tmp.path);
    messenger.setMockMethodCallHandler(
        const MethodChannel('com.leadaxe.lxbox/methods'), (c) async {
      final n = c.method;
      if (n == 'getMemoryLimit') return 'auto';
      if (n == 'getBackgroundMode') return 'never';
      if (n == 'getKeepOnExit') return true;
      if (n.startsWith('getNotification')) return true;
      if (n.startsWith('getA') && n != 'getAppLanguageState') return false;
      if (n.startsWith('getCore')) return false;
      return null;
    });
  });

  tearDown(() async {
    UsageRegion.resetForTest();
    UsageRegion.detectorOverride = null;
    SettingsStorage.resetCacheForTesting();
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  /// Новая установка: шаги запуска из `main.dart`. [dnsSeeded] — список
  /// DNS-серверов уже создан (было подключение или открыт экран DNS).
  Future<void> freshInstall({bool dnsSeeded = false}) async {
    tmp = await Directory.systemTemp.createTemp('merge_factory_');
    SettingsStorage.resetCacheForTesting();
    await SettingsStorage.bootstrapAndSyncNativePrefs();
    final t = await TemplateLoader.load();
    await SettingsStorage.migrateDirectionsIfNeeded(t.groupTemplates,
        varDefaults: {for (final v in t.vars) v.name: v.defaultValue});
    await SettingsStorage.seedDefaultPresets(t);
    await SettingsStorage.migrateUrltestModeIfNeeded();
    await SettingsStorage.migrateInterruptOnSwitchIfNeeded();
    await SettingsStorage.migrateRuleSetTagRefsIfNeeded(t);
    await SettingsStorage.migrateFolderAllAutoNodesIfNeeded();
    if (dnsSeeded) {
      final servers = ((t.dnsOptions['servers'] as List?) ?? const [])
          .cast<Map<String, dynamic>>();
      await resolveDnsServersList(
          templateServers: servers, presetServersByTag: const {});
    }
  }

  File settingsFile() => File('${tmp.path}/lxbox_settings.json');

  Future<Map<String, dynamic>> disk() async =>
      jsonDecode(await settingsFile().readAsString()) as Map<String, dynamic>;

  Future<void> writeDisk(Map<String, dynamic> doc) async {
    await settingsFile().writeAsString(jsonEncode(doc));
    SettingsStorage.resetCacheForTesting();
  }

  List<Map> dirsOf(Map d) => (d['directions'] as List).cast<Map>();
  Map? preset(Map d, String ref) => (d['rules'] as List)
      .cast<Map>()
      .where((r) => r['ref'] == ref)
      .firstOrNull;

  const svc = BackupService();

  /// Файл со «старого телефона»: VPN ① с фильтром, VPN ② удалён, своё
  /// Направление Telegram, пресет BitTorrent удалён, VoWiFi выключен, у
  /// Ru internet segment выход Telegram, свой DNS-сервер.
  Future<String> oldPhoneExport() async {
    await freshInstall(dnsSeeded: true);
    final old = await disk();
    final d = old['directions'] as List;
    d.removeWhere((x) => x['tag'] == 'vpn-2');
    final v1 = d.first as Map;
    v1['node_filter'] = 'MySub';
    v1['default_filter'] = 'fav';
    v1['label'] = 'VPN';
    v1['include_direct'] = false;
    (v1['auto'] as Map)['interval'] = '3m';
    d.add({
      ...v1,
      'tag': 'telegram',
      'label': 'Telegram',
      'node_filter': 'MASQUE',
    });
    final rules = old['rules'] as List;
    rules.removeWhere((r) => r['ref'] == 'bittorrent');
    (rules.firstWhere((r) => r['ref'] == 'vowifi') as Map)['enabled'] = false;
    (rules.firstWhere((r) => r['ref'] == 'ru-direct') as Map)['vars'] = {
      'outbound': 'telegram',
    };
    ((old['dns'] as Map)['servers'] as List).add({
      'kind': 'inline',
      'tag': 'mydns',
      'enabled': true,
      'body': {'type': 'udp', 'server': '192.0.2.1'},
    });
    await writeDisk(old);
    final file =
        await svc.buildExport(include: BackupCategory.values.toSet());
    SettingsStorage.resetCacheForTesting();
    await tmp.delete(recursive: true);
    return file;
  }

  Future<(Map<BackupCategory, dynamic>, Map<String, dynamic>)> mergeImport(
    String file, {
    Set<BackupCategory>? include,
  }) async {
    final c = await svc.parseImport(file);
    final preview = await svc.previewMerge(c);
    await svc.applyImport(c,
        merge: true, include: include ?? c.availableCategories());
    await SettingsStorage.seedDefaultPresets();
    return (preview, await disk());
  }

  for (final merge in [true, false]) {
    test('RU file on a new phone in China (${merge ? 'Merge' : 'Replace'}): '
        'presets as in the file, the region adds nothing', () async {
      final file = await oldPhoneExport();
      region('cn');
      await freshInstall();
      expect(preset(await disk(), 'cn-direct'), isNotNull);
      final c = await svc.parseImport(file);
      await svc.applyImport(c,
          merge: merge, include: c.availableCategories());
      await SettingsStorage.seedDefaultPresets();
      await SettingsStorage.seedLateDefaultPresets();
      final got = await disk();
      expect(preset(got, 'ru-direct')!['vars'], {'outbound': 'telegram'});
      expect(preset(got, 'cn-direct'), isNull);
      expect(preset(got, 'bittorrent'), isNull);
    });
  }

  for (final dnsSeeded in [false, true]) {
    test('new install (DNS list ${dnsSeeded ? 'created' : 'not created'}): '
        'Routing comes from the file whole', () async {
      final file = await oldPhoneExport();
      await freshInstall(dnsSeeded: dnsSeeded);
      final (preview, got) = await mergeImport(file);

      expect(preview[BackupCategory.routing]!.takenFromFile, isTrue);
      final dirs = dirsOf(got);
      expect(dirs.map((d) => d['tag']), ['vpn-1', 'telegram']);
      expect(dirs.first['node_filter'], 'MySub');
      expect(dirs.first['default_filter'], 'fav');
      expect(dirs.first['label'], 'VPN');
      expect(dirs.first['include_direct'], isFalse);
      expect((dirs.first['auto'] as Map)['interval'], '3m');
      expect(dirs[1]['node_filter'], 'MASQUE');
      expect(preset(got, 'bittorrent'), isNull);
      expect(preset(got, 'vowifi')!['enabled'], isFalse);
      expect(preset(got, 'ru-direct')!['vars'], {'outbound': 'telegram'});
      final dns = (got['dns'] as Map)['servers'] as List;
      expect(dns.any((s) => s['tag'] == 'mydns'), isTrue);
    });
  }

  // DNS-блок новой установки с эмулятора (2.27.0-rc.4-dev.124, 21.12) после
  // первой сборки конфига: серверы и DNS-правила пресетов уже созданы.
  final deviceDns = {
    'servers': [
      for (final r in ['yandex_udp', 'yandex_dot', 'yandex_doh', 'dns_ru'])
        {'kind': 'preset', 'ref': 'ru-direct:$r', 'enabled': true},
      for (final (tag, on) in [
        ('local_dns_resolver', true), ('google_udp', true),
        ('google_dot', true), ('google_doh', true), ('cloudflare_udp', true),
        ('cloudflare_dot', true), ('safe_dns_dot', false),
        ('opendns_udp', true), ('opendns_doh', true), ('quad9_doh', true),
        ('yandex_dot', true), ('dns_shield', true),
      ])
        {'kind': 'template', 'tag': tag, 'enabled': on},
    ],
    'rules': [
      for (final ref in [
        'tunnel-ingress', 'tunnel-routes', 'tailscale', 'vowifi', 'ru-direct',
      ])
        {'kind': 'preset', 'ref': ref, 'enabled': true},
    ],
  };

  test('new install after the first config build (DNS rules of presets '
      'created): Routing comes from the file whole', () async {
    final file = await oldPhoneExport();
    await freshInstall();
    final mine = await disk();
    mine['dns'] = deviceDns;
    await writeDisk(mine);
    final (preview, got) = await mergeImport(file);

    expect(preview[BackupCategory.routing]!.takenFromFile, isTrue);
    expect(dirsOf(got).map((d) => d['tag']), ['vpn-1', 'telegram']);
    expect(dirsOf(got).first['node_filter'], 'MySub');
  });

  test('own DNS rule on this phone: ordinary merge', () async {
    final file = await oldPhoneExport();
    await freshInstall();
    final mine = await disk();
    mine['dns'] = {
      ...deviceDns,
      'rules': [
        ...deviceDns['rules']!,
        {'kind': 'preset', 'ref': 'bittorrent', 'enabled': false},
      ],
    };
    await writeDisk(mine);
    final (preview, got) = await mergeImport(file);

    expect(preview[BackupCategory.routing]!.takenFromFile, isFalse);
    expect(dirsOf(got).first['node_filter'], '');
  });

  test('one change in Routing on this phone: ordinary merge', () async {
    final file = await oldPhoneExport();
    await freshInstall();
    final mine = await disk();
    (preset(mine, 'traffic-processing')!)['enabled'] = false;
    await writeDisk(mine);
    final (preview, got) = await mergeImport(file);

    expect(preview[BackupCategory.routing]!.takenFromFile, isFalse);
    final dirs = dirsOf(got);
    expect(dirs.map((d) => d['tag']), ['vpn-1', 'vpn-2', 'telegram']);
    expect(dirs.first['node_filter'], '');
    expect(preset(got, 'bittorrent'), isNotNull);
    expect(
      preset(got, 'traffic-processing')!['enabled'],
      isFalse,
      reason: 'turned off on this phone, on in the file: stays off',
    );
    expect(
      preset(got, 'vowifi')!['enabled'],
      isTrue,
      reason: 'on on this phone, off in the file: stays on',
    );
  });

  test('renamed VPN ① on this phone: ordinary merge', () async {
    final file = await oldPhoneExport();
    await freshInstall(dnsSeeded: true);
    final mine = await disk();
    dirsOf(mine).first['label'] = 'Home';
    await writeDisk(mine);
    final (preview, got) = await mergeImport(file);

    expect(preview[BackupCategory.routing]!.takenFromFile, isFalse);
    expect(dirsOf(got).first['label'], 'Home');
    expect(dirsOf(got).first['node_filter'], '');
  });

  test('own DNS server on this phone: ordinary merge', () async {
    final file = await oldPhoneExport();
    await freshInstall(dnsSeeded: true);
    final mine = await disk();
    ((mine['dns'] as Map)['servers'] as List).add({
      'kind': 'inline',
      'tag': 'home',
      'enabled': true,
      'body': {'type': 'udp', 'server': '192.0.2.53'},
    });
    await writeDisk(mine);
    final (preview, got) = await mergeImport(file);

    expect(preview[BackupCategory.routing]!.takenFromFile, isFalse);
    expect(dirsOf(got).first['node_filter'], '');
  });

  test('Routing unchecked: routing of this phone untouched', () async {
    final file = await oldPhoneExport();
    await freshInstall();
    final before = await disk();
    final (_, got) = await mergeImport(file, include: {
      BackupCategory.serverLists,
      BackupCategory.appSettings,
    });

    expect(jsonEncode(got['directions']), jsonEncode(before['directions']));
    expect(preset(got, 'bittorrent'), isNotNull);
  });

  test('file direction whose tag is a chain of this phone is skipped',
      () async {
    final file = await oldPhoneExport();
    await freshInstall();
    final mine = await disk();
    mine['sources'] = [
      {'kind': 'chain', 'tag': 'telegram', 'hops': []},
    ];
    await writeDisk(mine);
    final c = await svc.parseImport(file);
    await svc.applyImport(c,
        merge: true, include: {BackupCategory.routing});
    final got = await disk();

    expect(dirsOf(got).map((d) => d['tag']), ['vpn-1']);
    expect(dirsOf(got).first['node_filter'], 'MySub');
  });
}
