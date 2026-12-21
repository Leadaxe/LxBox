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

  // Стабильная сборка на ядре 1.14: умолчание system, как в 2.26.5.
  test('выбор: go и system, умолчание system', () {
    final v = template.vars.firstWhere((v) => v.name == kTunStackVar);
    expect(v.optionValues, ['go', 'system']);
    expect(v.defaultValue, 'system');
  });

  for (final (old, want) in const [
    ('gvisor', 'go'),
    ('mixed', 'go'),
    ('go', 'go'),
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
  }

  test('запись прежнего имени (Debug API) ложится как go', () async {
    await SettingsStorage.setVar(kTunStackVar, 'mixed');
    expect(await stored(), 'go');
  });

  test('в файлы обмена go уходит как gvisor и возвращается как go', () async {
    await SettingsStorage.setVar(kTunStackVar, 'go');

    final raw = await SettingsStorage.exportRaw();
    expect((raw['vars'] as Map)[kTunStackVar], 'gvisor');
    expect(await stored(), 'go', reason: 'экспорт хранение не меняет');
    await SettingsStorage.replaceRaw(raw);
    expect(await stored(), 'go');

    final lx = await buildLxBackup(
        lists: const [], rules: const [], vars: const {kTunStackVar: 'go'});
    final text = lx.json;
    expect((jsonDecode(text)['vars'] as Map)[kTunStackVar], 'gvisor');
  });

  test('system в файлах обмена остаётся system', () async {
    await SettingsStorage.setVar(kTunStackVar, 'system');
    final raw = await SettingsStorage.exportRaw();
    expect((raw['vars'] as Map)[kTunStackVar], 'system');
  });

  // Стабильная сборка на линии 1.14: умолчание шаблона — system, как в 2.26.5;
  // выбранный go уходит ядру прежним именем gvisor.
  test('закреплённое ядро 1.14: system по умолчанию, go и прежние имена — gvisor',
      () async {
    expect(await built(pin()), 'system');
    expect(await built(pin(), vars: {kTunStackVar: 'go'}), 'gvisor');
    expect(await built(pin(), vars: {kTunStackVar: 'mixed'}), 'gvisor');
    expect(await built(pin(), vars: {kTunStackVar: 'system'}), 'system');
  });

  test('порог: линия 1.15 с первого rc и с буквой v, линия 1.14 — нет', () {
    String f(String core) =>
        tunStackForCore('go', coreVersion: core, stored: true);
    for (final core in ['1.15.0-lx.1-rc.2', 'v1.15.0-lx.1', '1.16.0-lx.1']) {
      expect(f(core), 'go', reason: core);
    }
    expect(f('1.14.9-lx.56'), 'gvisor');
  });

  test('ядро 1.14: без выбора — system, выбранный go — gvisor', () async {
    const core = '1.14.9-lx.56';
    expect(await built(core), 'system');
    expect(await built(core, vars: {kTunStackVar: 'go'}), 'gvisor');
  });

  test('ядро не назвало версию: умолчание system, выбранный go — пустое поле',
      () async {
    expect(await built(''), 'system');
    expect(await built('', vars: {kTunStackVar: 'go'}), '');
    expect(await built('', vars: {kTunStackVar: 'system'}), 'system');
  });
}
