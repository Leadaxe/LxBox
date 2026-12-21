import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/screens/backup_screen/lx_import_summary.dart';
import 'package:lxbox/services/lx_backup_import.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';

import '../parser/engine_test_setup.dart';
import '../storage_migration/golden_harness.dart';

/// 641 — файл с компьютера со значением не из списка настройки: оно не
/// применяется, остаётся действующее или умолчание, в итоге — «Not applied».
void main() {
  setUpAll(loadEngineSections);

  late StorageSandbox box;
  setUp(() async {
    box = await StorageSandbox.create();
    await TemplateLoader.load();
  });
  tearDown(() => box.dispose());

  const service = LxBackupImportService();

  String file({
    Map<String, Object?> vars = const {},
    Map<String, String>? preset,
    Map<String, String>? dnsVars,
    String? strategy,
  }) =>
      jsonEncode({
        'lx_backup': 2,
        'exported_by': {'app': 'launcher', 'version': 't', 'platform': 'test'},
        'exported_at': '2026-12-19T00:00:00Z',
        'vars': vars,
        if (preset != null)
          'rules': [
            {
              'kind': 'preset',
              'ref': 'ru-direct',
              'enabled': true,
              'num': 950,
              'vars': preset,
            },
          ],
        if (dnsVars != null || strategy != null)
          'dns': {
            if (dnsVars != null)
              'servers': [
                {
                  'kind': 'template',
                  'tag': 'google_udp',
                  'enabled': true,
                  'vars': dnsVars,
                },
              ],
            'strategy': ?strategy,
          },
      });

  Future<LxImportResult> import(String raw) async =>
      service.apply(await service.prepare(raw));

  List<String> refused(LxImportResult r) => [
        for (final w in r.file.warnings)
          if (w.code == 'backup_var_skipped') w.detail,
      ];

  Future<Map<String, String>> vars() => SettingsStorage.getAllVars();
  Future<Map<String, String>> presetVars() async =>
      (await SettingsStorage.getCustomRules())
          .whereType<CustomRulePreset>()
          .firstWhere((r) => r.presetId == 'ru-direct')
          .varsValues;
  Future<Map<String, String>> dnsVars() async =>
      (await SettingsStorage.getDnsServers())
          .whereType<DnsServerTemplate>()
          .firstWhere((s) => s.tag == 'google_udp')
          .varValues;

  final foreign = file(
    vars: {'tun_stack': 'lwip', 'log_level': 'loud', 'urltest_interval': '7m'},
    preset: {'dns_ip': '9.9.9.9', 'dns_dot_ip': 'off'},
    dnsVars: {'dns_ip': '1.2.3.4', 'outbound': 'direct-out'},
    strategy: 'fastest',
  );
  const names = [
    'tun_stack',
    'log_level',
    'preset:ru-direct.vars.dns_ip',
    'dns:google_udp.vars.dns_ip',
    'dns_strategy',
  ];

  test('своего значения нет — умолчание, остальное из файла применено',
      () async {
    final r = await import(foreign);
    expect(refused(r), unorderedEquals(names));
    expect(await vars(), isNot(contains('tun_stack')));
    expect(await vars(), isNot(contains('log_level')));
    expect((await vars())['urltest_interval'], '7m');
    expect((await vars())['dns_strategy'] ?? '', '');
    expect(await presetVars(), {'dns_dot_ip': 'off'});
    expect(await dnsVars(), {'outbound': 'direct-out'});
    expect(lxImportSnackText(r), endsWith('Not applied: 5'));
  });

  test('своё значение остаётся', () async {
    final mine = await import(file(
      vars: {'tun_stack': 'system', 'log_level': 'info'},
      preset: {'dns_ip': '77.88.8.1'},
      dnsVars: {'dns_ip': '8.8.4.4'},
      strategy: 'prefer_ipv6',
    ));
    expect(refused(mine), isEmpty);
    expect(refused(await import(foreign)), unorderedEquals(names));
    expect((await vars())['tun_stack'], 'system');
    expect((await vars())['log_level'], 'info');
    expect((await vars())['dns_strategy'], 'prefer_ipv6');
    expect(
        await presetVars(), {'dns_ip': '77.88.8.1', 'dns_dot_ip': 'off'});
    expect(await dnsVars(), {'dns_ip': '8.8.4.4', 'outbound': 'direct-out'});
  });

  test('gvisor и mixed из файла — как есть, без предупреждения', () async {
    for (final name in ['gvisor', 'mixed']) {
      await SettingsStorage.setVar('tun_stack', 'system');
      final r = await import(file(vars: {'tun_stack': name}));
      expect(refused(r), isEmpty, reason: name);
      expect((await vars())['tun_stack'], name, reason: name);
    }
  });

  test('превью называет настройку, значение до импорта не меняется', () async {
    final plan = await service.prepare(file(vars: {'tun_stack': 'lwip'}));
    expect(lxImportPreviewLines(plan.file), contains('• tun_stack'));
    expect(await vars(), isNot(contains('tun_stack')));
  });
}
