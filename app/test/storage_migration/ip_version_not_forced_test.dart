import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/parser_config.dart' show SelectableRule;
import 'package:lxbox/services/builder/preset_expand.dart' show expandPreset;
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/storage_migration/migrate_storage.dart';

import '../parser/engine_test_setup.dart';
import 'golden_harness.dart';

/// Версию IP по умолчанию никто не навязывает: настоящий шаблон, хранение на
/// диске → сборка конфига (образец — `TestIPVersionNotForcedByDefault`
/// лаунчера).
void main() {
  setUpAll(loadEngineSections);

  const ipPresets = ['ru-direct', 'ru-inside', 'vowifi', 'fcm-push'];

  Map<String, dynamic> dnsOf(Map<String, dynamic> c) =>
      c['dns'] as Map<String, dynamic>;
  List<Map<String, dynamic>> routeRules(Map<String, dynamic> c) =>
      ((c['route'] as Map)['rules'] as List).cast<Map<String, dynamic>>();
  List<Map<String, dynamic>> dnsRules(Map<String, dynamic> c) =>
      (dnsOf(c)['rules'] as List).cast<Map<String, dynamic>>();
  List<Object?> tunAddresses(Map<String, dynamic> c) =>
      ((c['inbounds'] as List).cast<Map<String, dynamic>>().singleWhere(
              (i) => i['type'] == 'tun')['address'] as List)
          .toList();
  Map<String, dynamic> commonResolve(Map<String, dynamic> c) =>
      routeRules(c).singleWhere((r) =>
          r['action'] == 'resolve' &&
          (r['inbound'] as List?)?.contains('tun-in') == true);
  List<Map<String, dynamic>> v6Blocks(Map<String, dynamic> c) => [
        for (final r in dnsRules(c))
          if (r['ip_version'] == 6 && r['action'] == 'predefined') r,
      ];
  List<Map<String, dynamic>> v4Resolves(Map<String, dynamic> c) => [
        for (final r in routeRules(c))
          if (r['action'] == 'resolve' && r['strategy'] == 'ipv4_only') r,
      ];
  bool mentions(Map<String, dynamic> r, String presetId) =>
      jsonEncode(r).contains('$presetId:') ||
      (presetId == 'fcm-push' && jsonEncode(r).contains('mtalk.google.com'));

  Future<StorageSandbox> sandbox() async {
    final box = await StorageSandbox.create();
    addTearDown(box.dispose);
    // Хранение формы 2.23.2 с машины, где галка IPv6 стояла выключенной:
    // dns_strategy / resolve_strategy = ipv4_only, ipv6_enabled = false.
    await box.seed('avd_v0');
    return box;
  }

  Future<void> addPresets({Map<String, String> vars = const {}}) async {
    final rules = await SettingsStorage.getCustomRules();
    await SettingsStorage.saveCustomRules([
      ...rules,
      for (final (i, id) in ipPresets.indexed)
        CustomRulePreset(
            name: id, presetId: id, orderNum: 1000 + i, varsValues: vars),
    ]);
  }

  Future<void> setTrafficVar(String? value) async {
    final rules = await SettingsStorage.getCustomRules();
    await SettingsStorage.saveCustomRules([
      for (final r in rules)
        if (r is CustomRulePreset && r.presetId == 'traffic-processing')
          CustomRulePreset(
            id: r.id,
            name: r.name,
            enabled: r.enabled,
            orderNum: r.orderNum,
            presetId: r.presetId,
            varsValues: {
              ...r.varsValues..remove('resolve_strategy'),
              'resolve_strategy': ?value,
            },
          )
        else
          r,
    ]);
  }

  test('(а) умолчания: два адреса TUN, нет dns.strategy, общий resolve без '
      'strategy, пара «только IPv4» у пресетов', () async {
    final box = await sandbox();
    await addPresets();
    final c = (await buildGoldenConfig(box)).config;

    expect(tunAddresses(c), hasLength(2));
    expect(tunAddresses(c)[1], contains(':'));
    expect(dnsOf(c).containsKey('strategy'), isFalse);
    expect(commonResolve(c).containsKey('strategy'), isFalse);
    // ru-inside — удалённый набор без файла в песочнице: в сборку не идёт,
    // его пара проверяется раскрытием пресета ниже.
    for (final id in ipPresets.where((id) => id != 'ru-inside')) {
      expect(v6Blocks(c).where((r) => mentions(r, id)), hasLength(1),
          reason: 'пустой IPv6-ответ у $id');
      expect(v4Resolves(c).where((r) => mentions(r, id)), hasLength(1),
          reason: 'resolve ipv4_only у $id');
    }
    // Пустой IPv6-ответ fcm-push — по доменам, без портов и приложения.
    final fcm = v6Blocks(c).singleWhere((r) => mentions(r, 'fcm-push'));
    expect(fcm.containsKey('port_range'), isFalse);
    expect(fcm.containsKey('package_name'), isFalse);
    // resolve пресета стоит перед его правилом маршрута.
    final rr = routeRules(c);
    final vwResolve = rr.indexWhere(
        (r) => r['action'] == 'resolve' && mentions(r, 'vowifi'));
    final vwRoute = rr.indexWhere(
        (r) => r['outbound'] != null && mentions(r, 'vowifi'));
    expect(vwResolve, lessThan(vwRoute));
    // ru-inside: пресет раскрыт по настоящему шаблону.
    final shipped = jsonDecode(
        File('assets/wizard_template.json').readAsStringSync()) as Map;
    final inside = SelectableRule.fromJson((shipped['selectable_rules'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere((r) => r['preset_id'] == 'ru-inside'));
    const paths = {'ru-inside': '/cache/preset__ru-inside__ru-inside.srs'};
    final f = expandPreset(
        CustomRulePreset(name: 'ru-inside', presetId: 'ru-inside'), inside,
        srsPaths: paths);
    expect(f.routingRules.first, {
      'rule_set': 'ru-inside:ru-inside',
      'action': 'resolve',
      'strategy': 'ipv4_only',
    });
    expect(f.dnsRules.single['ip_version'], 6);
    final off = expandPreset(
        CustomRulePreset(
            name: 'ru-inside',
            presetId: 'ru-inside',
            varsValues: const {'force_ipv4': 'false'}),
        inside,
        srsPaths: paths);
    expect(off.routingRules, hasLength(1));
    expect(off.dnsRules, isEmpty);
    // Хранение переведено и снова не переводится.
    final doc = jsonDecode(box.settingsFile.readAsStringSync()) as Map;
    expect(doc['storage_version'], 3);
    expect((doc['vars'] as Map).containsKey('dns_strategy'), isFalse);
    expect((doc['vars'] as Map).containsKey('resolve_strategy'), isFalse);
    expect((doc['vars'] as Map).containsKey('ipv6_enabled'), isFalse);
  });

  test('(б) галка IPv4 only выключена → обоих правил пресета нет', () async {
    final box = await sandbox();
    await addPresets(vars: {'force_ipv4': 'false'});
    final c = (await buildGoldenConfig(box)).config;
    expect(v6Blocks(c), isEmpty);
    expect(v4Resolves(c), isEmpty);
    // resolve ru-direct к своему DNS остаётся — без strategy.
    final ru = routeRules(c).where(
        (r) => r['action'] == 'resolve' && mentions(r, 'ru-direct'));
    expect(ru.single.containsKey('strategy'), isFalse);
  });

  test('(в, г) явная стратегия в конфиге, «не задано» снимает ключ; '
      'Enable IPv6 стратегий не меняет', () async {
    final box = await sandbox();
    await SettingsStorage.setVar('dns_strategy', 'ipv6_only');
    await setTrafficVar('prefer_ipv6');
    var c = (await buildGoldenConfig(box)).config;
    expect(dnsOf(c)['strategy'], 'ipv6_only');
    expect(commonResolve(c)['strategy'], 'prefer_ipv6');

    await SettingsStorage.setVar('ipv6_enabled', 'false');
    c = (await buildGoldenConfig(box)).config;
    expect(tunAddresses(c), hasLength(1));
    expect(dnsOf(c)['strategy'], 'ipv6_only');
    expect(commonResolve(c)['strategy'], 'prefer_ipv6');

    await SettingsStorage.setVar('ipv6_enabled', 'true');
    await SettingsStorage.setVar('dns_strategy', '');
    await setTrafficVar(null);
    c = (await buildGoldenConfig(box)).config;
    expect(tunAddresses(c), hasLength(2));
    expect(dnsOf(c).containsKey('strategy'), isFalse);
    expect(commonResolve(c).containsKey('strategy'), isFalse);
  });

  group('(д) перевод хранения', () {
    Map<String, dynamic> doc(Map<String, dynamic> vars,
            {Map<String, String>? tpVars, bool tp = true}) =>
        {
          'storage_version': 2,
          'vars': vars,
          'rules': [
            if (tp)
              {
                'kind': 'preset',
                'id': 'tp',
                'name': 'Traffic Processing',
                'enabled': true,
                'ref': 'traffic-processing',
                'vars': ?tpVars,
              },
          ],
        };
    Map<String, dynamic> varsOf(StorageMigrationResult r) =>
        r.doc['vars'] as Map<String, dynamic>;
    Object? tpVar(StorageMigrationResult r) =>
        (((r.doc['rules'] as List).single as Map)['vars']
            as Map?)?['resolve_strategy'];

    for (final (dns, ipv6, kept) in [
      ('ipv4_only', null, false),
      ('ipv4_only', 'false', false),
      ('prefer_ipv4', 'true', false),
      ('prefer_ipv4', null, false),
      ('ipv4_only', 'true', true),
      ('prefer_ipv6', 'false', true),
      ('ipv6_only', null, true),
    ]) {
      test('$dns при ipv6_enabled=$ipv6 → ${kept ? 'остаётся' : 'не задано'}',
          () {
        final r = migrateStorageDoc(doc({
          'dns_strategy': dns,
          'resolve_strategy': dns,
          'ipv6_enabled': ?ipv6,
        }));
        expect(r.doc['storage_version'], 3);
        expect(varsOf(r)['dns_strategy'], kept ? dns : isNull);
        expect(varsOf(r).containsKey('resolve_strategy'), isFalse);
        expect(tpVar(r), kept ? dns : isNull);
        expect(varsOf(r)['ipv6_enabled'], ipv6 == 'true' ? 'true' : isNull);
        // Повторный прогон ничего не меняет.
        final again = migrateStorageDoc(r.doc);
        expect(again.migrated, isFalse);
        expect(identical(again.doc, r.doc), isTrue);
      });
    }

    test('своё значение записи пресета сильнее корневого; записи нет — '
        'корневое снимается', () {
      final own = migrateStorageDoc(doc(
          {'resolve_strategy': 'ipv6_only', 'ipv6_enabled': 'true'},
          tpVars: {'resolve_strategy': 'prefer_ipv6'}));
      expect(tpVar(own), 'prefer_ipv6');
      final none = migrateStorageDoc(
          doc({'resolve_strategy': 'ipv6_only'}, tp: false));
      expect(varsOf(none).containsKey('resolve_strategy'), isFalse);
      expect(none.info.join(), contains('dropped'));
    });

    test('документ формы 3 не трогается', () {
      final d = {
        'storage_version': 3,
        'vars': {'dns_strategy': 'ipv4_only'},
      };
      final r = migrateStorageDoc(d);
      expect(r.migrated, isFalse);
      expect(identical(r.doc, d), isTrue);
    });

    test('слот Workspaces формы 2 при чтении переводится', () async {
      // Слот читается тем же путём, что и документ на диске (_load →
      // migrateStorageDoc): метка — его собственный storage_version.
      final box = await StorageSandbox.create();
      addTearDown(box.dispose);
      await box.settingsFile.writeAsString(jsonEncode(doc(
          {'dns_strategy': 'ipv4_only', 'resolve_strategy': 'ipv6_only',
            'ipv6_enabled': 'true'})));
      resetStorageCaches();
      expect(await SettingsStorage.getVar('dns_strategy', ''), 'ipv4_only');
      final rules = await SettingsStorage.getCustomRules();
      final tp = rules.whereType<CustomRulePreset>().single;
      expect(tp.varsValues['resolve_strategy'], 'ipv6_only');
      final onDisk =
          jsonDecode(File(box.settingsFile.path).readAsStringSync()) as Map;
      expect(onDisk['storage_version'], 3);
    });
  });

  group('(е) своё правило', () {
    Future<Map<String, dynamic>> buildWith(CustomRule rule) async {
      final box = await sandbox();
      final rules = await SettingsStorage.getCustomRules();
      await SettingsStorage.saveCustomRules([...rules, rule]);
      return (await buildGoldenConfig(box)).config;
    }

    CustomRuleTree rule({String strategy = '', bool force = false}) =>
        CustomRuleTree.flat(
          name: 'Mine',
          domainSuffixes: const ['example.com'],
          outbound: 'direct-out',
          dns: force ? const RuleDns(forceIpv4: true) : null,
          resolve:
              strategy.isEmpty ? null : RuleResolve(strategy: strategy),
        );
    List<Map<String, dynamic>> mineDns(Map<String, dynamic> c) => [
          for (final r in dnsRules(c))
            if (jsonEncode(r).contains('example.com') ||
                jsonEncode(r).contains('Mine'))
              r,
        ];
    List<Map<String, dynamic>> mineResolve(Map<String, dynamic> c) => [
          for (final r in routeRules(c))
            if (r['action'] == 'resolve' &&
                (jsonEncode(r).contains('example.com') ||
                    jsonEncode(r).contains('Mine')))
              r,
        ];

    for (final (s, version) in [
      ('ipv4_only', 6),
      ('ipv6_only', 4),
      ('prefer_ipv4', null),
      ('prefer_ipv6', null),
    ]) {
      test('$s → resolve${version == null ? '' : ' + пустой ответ на '
          'IPv$version-запрос... ip_version $version'}', () async {
        final c = await buildWith(rule(strategy: s));
        expect(mineResolve(c).single['strategy'], s);
        final d = mineDns(c);
        if (version == null) {
          expect(d, isEmpty);
        } else {
          expect(d.single['ip_version'], version);
          expect(d.single['action'], 'predefined');
        }
      });
    }

    test('сохранённая галка forceIpv4 = ipv4_only: resolve + одна глушилка',
        () async {
      final c = await buildWith(rule(force: true));
      expect(mineResolve(c).single['strategy'], 'ipv4_only');
      expect(mineDns(c).single['ip_version'], 6);
    });

    test('запись лаунчера ipv4_only + forceIpv4 → одно правило DNS и один '
        'resolve', () async {
      final c = await buildWith(rule(strategy: 'ipv4_only', force: true));
      expect(mineResolve(c), hasLength(1));
      expect(mineDns(c), hasLength(1));
    });

    test('не задано → ни resolve, ни DNS-правила', () async {
      final c = await buildWith(rule());
      expect(mineResolve(c), isEmpty);
      expect(mineDns(c), isEmpty);
    });
  });

  group('(ж) бэкап', () {
    String launcherFile(Map<String, String> vars) => jsonEncode({
          'lx_backup': 4,
          'exported_by': {'app': 'singbox-launcher'},
          'vars': vars,
          'rules': [
            {
              'kind': 'preset',
              'id': 'tp',
              'name': 'Traffic Processing',
              'enabled': true,
              'ref': 'traffic-processing',
            },
          ],
        });
    String? tpVar(LxBackupFile f) => f.rules
        .whereType<CustomRulePreset>()
        .single
        .varsValues['resolve_strategy'];

    test('корневая resolve_strategy файла лаунчера → в запись пресета; '
        'prefer_ipv4 и ipv4_only без IPv6 — «не задано»', () {
      expect(
          tpVar(decodeLxBackup(launcherFile(
              {'resolve_strategy': 'ipv6_only', 'ipv6_enabled': 'true'}))),
          'ipv6_only');
      expect(
          tpVar(decodeLxBackup(launcherFile(
              {'resolve_strategy': 'prefer_ipv4', 'ipv6_enabled': 'true'}))),
          isNull);
      expect(
          tpVar(decodeLxBackup(
              launcherFile({'resolve_strategy': 'ipv4_only'}))),
          isNull);
      final f = decodeLxBackup(launcherFile(
          {'resolve_strategy': 'ipv6_only', 'dns_strategy': ''}));
      expect(f.vars.containsKey('resolve_strategy'), isFalse);
      expect(f.vars['dns_strategy'], '');
    });

    test('«не задано» выживает туда и обратно и перезаписывает сохранённое',
        () async {
      await sandbox();
      final out = await exportGoldenLxBackup();
      final file = jsonDecode(out.json) as Map<String, dynamic>;
      expect((file['vars'] as Map)['dns_strategy'], '');
      expect((file['vars'] as Map).containsKey('resolve_strategy'), isFalse);
      expect((file['dns'] as Map).containsKey('strategy'), isFalse);

      // Приёмник с явным ipv4_only: файл с «не задано» его снимает.
      final box2 = await StorageSandbox.create();
      addTearDown(box2.dispose);
      await box2.seed('avd_v0');
      await SettingsStorage.setVar('dns_strategy', 'ipv4_only');
      await importGoldenLxBackup(out.json);
      expect(await SettingsStorage.getVar('dns_strategy', 'x'), '');
      final c = (await buildGoldenConfig(box2)).config;
      expect(dnsOf(c).containsKey('strategy'), isFalse);
    });
  });
}
