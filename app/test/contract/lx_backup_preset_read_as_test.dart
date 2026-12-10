import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/services/contract/registry.dart';
import 'package:lxbox/services/lx_backup.dart';

// Контракт 1.1.204 (`registry/presets.json` `read_as`, BACKUP.md §5 строка
// `ref`): ссылка на пресет локальной сети из бэкапа лаунчера (`private-ips`,
// переменная `out`) читается как свой `private-ip` с `outbound` — правило
// приезжает включённым и с тем же выходом. Пары — из реестра, поэтому тест
// грузит настоящий реестр контракта.

const _known = {'private-ip', 'block-ads'};

String _file(List<Map<String, dynamic>> rules) => jsonEncode({
      'lx_backup': 2,
      'exported_by': {'app': 'launcher', 'version': 'test'},
      'exported_at': '2026-12-10T00:00:00Z',
      'rules': rules,
    });

CustomRulePreset _onlyPreset(LxBackupFile f) =>
    f.rules.whereType<CustomRulePreset>().single;

void main() {
  setUpAll(() async {
    await ContractRegistry.I.loadFromDirectory('contract');
  });
  tearDownAll(() => ContractRegistry.I.resetForTesting());

  test('реестр объявляет пару private-ips ↔ private-ip', () {
    final t = ContractRegistry.I.presetReadAs;
    expect(t['private-ips']?.ref, 'private-ip');
    expect(t['private-ips']?.vars, {'out': 'outbound'});
    expect(t['private-ip']?.ref, 'private-ips');
  });

  test('private-ips лаунчера → включённый private-ip с тем же выходом', () {
    final f = parseLxBackup(
      _file([
        {
          'kind': 'preset',
          'ref': 'private-ips',
          'enabled': true,
          'num': 950,
          'vars': {'out': 'my-vpn'},
        },
      ]),
      knownPresets: _known,
    );
    final r = _onlyPreset(f);
    expect(r.presetId, 'private-ip');
    expect(r.enabled, isTrue);
    expect(r.varsValues, {'outbound': 'my-vpn'});
    expect(f.warnings.map((w) => w.code),
        isNot(contains('backup_unknown_preset')));
  });

  test('без vars (умолчание) — включён, переменных нет', () {
    final r = _onlyPreset(parseLxBackup(
      _file([
        {'kind': 'preset', 'ref': 'private-ips', 'enabled': true},
      ]),
      knownPresets: _known,
    ));
    expect(r.presetId, 'private-ip');
    expect(r.enabled, isTrue);
    expect(r.varsValues, isEmpty);
  });

  test('своё имя в файле не перетирается, чужое снимается', () {
    final out = applyPresetReadAs({
      'kind': 'preset',
      'ref': 'private-ips',
      'vars': {'out': 'a', 'outbound': 'b'},
    }, _known);
    expect(out['ref'], 'private-ip');
    expect(out['vars'], {'outbound': 'b'});
  });

  test('своя ссылка L×Box не меняется', () {
    final r = _onlyPreset(parseLxBackup(
      _file([
        {
          'kind': 'preset',
          'ref': 'private-ip',
          'enabled': true,
          'vars': {'outbound': 'my-vpn'},
        },
      ]),
      knownPresets: _known,
    ));
    expect(r.presetId, 'private-ip');
    expect(r.enabled, isTrue);
    expect(r.varsValues, {'outbound': 'my-vpn'});
  });

  test('у приёмника нет ни одного из пары — как раньше, выключено', () {
    final f = parseLxBackup(
      _file([
        {'kind': 'preset', 'ref': 'private-ips', 'enabled': true},
      ]),
      knownPresets: const {'block-ads'},
    );
    final r = _onlyPreset(f);
    expect(r.presetId, 'private-ips');
    expect(r.enabled, isFalse);
    expect(f.warnings.map((w) => w.code), contains('backup_unknown_preset'));
  });

  test('шаблон приёмника неизвестен — ссылка как есть', () {
    final out = applyPresetReadAs(
        {'kind': 'preset', 'ref': 'private-ips'}, const {});
    expect(out['ref'], 'private-ips');
  });

  test('реестр без пары — ссылка как есть', () {
    final out = applyPresetReadAs(
        {'kind': 'preset', 'ref': 'private-ips'}, _known,
        table: const {});
    expect(out['ref'], 'private-ips');
  });

  test('каталог контракта на месте', () {
    expect(File('contract/registry/presets.json').existsSync(), isTrue);
  });
}
