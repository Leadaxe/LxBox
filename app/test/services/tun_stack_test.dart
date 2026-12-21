import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/lx_backup_import.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/settings_storage_keys.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/services/tun_stack.dart';

import '../parser/engine_test_setup.dart';

/// 815 — в выборе Stack два значения, `go` и `system`. Прежние `gvisor` и
/// `mixed` читаются как `go`; файл обмена и ядро линии 1.14 слова `go` не видят.
void main() {
  setUpAll(loadEngineSections);

  late Directory tmp;
  late WizardTemplate template;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_tun_stack_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => tmp.path);
    SettingsStorage.resetCacheForTesting();
    template = await TemplateLoader.load();
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Map<String, dynamic> doc(String stack) => {
        kStorageVersionKey: kStorageVersion,
        'vars': {kTunStackVar: stack},
      };

  Future<String?> stored() async =>
      (await SettingsStorage.getAllVars())[kTunStackVar];

  String pin() =>
      File('android/libbox.version').readAsStringSync().trim().substring(1);

  Future<Object?> built(String core,
      {Map<String, String> vars = const {}}) async {
    final r = await buildConfig(
      lists: const [],
      template: template,
      settings: BuildSettings(
        directions: const [Direction(tag: 'vpn-1', label: 'VPN ①')],
        userVars: vars,
        coreVersion: core,
      ),
    );
    final tun = (r.config['inbounds'] as List)
        .cast<Map>()
        .firstWhere((i) => i['type'] == 'tun');
    return tun['stack'];
  }

  // Стабильная сборка на ядре 1.14: список и умолчание как в 2.26.5.
  test('выбор: system, gvisor, mixed, умолчание system', () {
    final v = template.vars.firstWhere((v) => v.name == kTunStackVar);
    expect(v.optionValues, ['system', 'gvisor', 'mixed']);
    expect(v.defaultValue, 'system');
  });

  // Выбор из 2.26.5 остаётся как был; go (бэкап сборки на 1.15) — gvisor.
  for (final (old, want) in const [
    ('gvisor', 'gvisor'),
    ('mixed', 'mixed'),
    ('go', 'gvisor'),
    ('system', 'system'),
  ]) {
    test('сохранённое $old читается как $want', () async {
      File('${tmp.path}/lxbox_settings.json')
          .writeAsStringSync(jsonEncode(doc(old)));
      expect(await stored(), want);
      expect(await SettingsStorage.getVar(kTunStackVar, ''), want);
    });

    test('полный бэкап с $old: замена и слияние дают $want', () async {
      await SettingsStorage.replaceRaw(doc(old));
      expect(await stored(), want);
      await SettingsStorage.removeVar(kTunStackVar);
      await SettingsStorage.replaceRaw(doc(old), merge: true);
      expect(await stored(), want);
    });

    test('файл переноса с $old даёт $want', () async {
      const service = LxBackupImportService();
      final plan = await service.prepare(jsonEncode({
        'lx_backup': 3,
        'exported_by': {'app': 'launcher', 'version': '1'},
        'exported_at': '2026-12-19T00:00:00Z',
        'vars': {kTunStackVar: old},
      }));
      await service.apply(plan);
      expect(await stored(), want);
    });

    test('в файлы обмена $want уходит как есть', () async {
      await SettingsStorage.setVar(kTunStackVar, old);
      final raw = await SettingsStorage.exportRaw();
      expect((raw['vars'] as Map)[kTunStackVar], want);
      final lx = await buildLxBackup(
          lists: const [], rules: const [], vars: {kTunStackVar: want});
      expect((jsonDecode(lx.json)['vars'] as Map)[kTunStackVar], want);
    });
  }

  test('запись mixed (Debug API) ложится как mixed, go — как gvisor', () async {
    await SettingsStorage.setVar(kTunStackVar, 'mixed');
    expect(await stored(), 'mixed');
    await SettingsStorage.setVar(kTunStackVar, 'go');
    expect(await stored(), 'gvisor');
  });

  // Ядро 1.14 знает все три имени: выбор уходит в конфиг как есть.
  for (final core in [pin(), '1.14.9-lx.56', '']) {
    test('ядро «$core»: выбор уходит в конфиг как есть, умолчание system',
        () async {
      expect(await built(core), 'system');
      for (final v in ['system', 'gvisor', 'mixed']) {
        expect(await built(core, vars: {kTunStackVar: v}), v, reason: v);
      }
      expect(await built(core, vars: {kTunStackVar: 'go'}), 'gvisor');
    });
  }
}
