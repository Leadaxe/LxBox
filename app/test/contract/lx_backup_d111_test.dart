import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/record_codec.dart';
import 'package:lxbox/services/lx_backup.dart';

/// Правило из нескольких частей (BACKUP.md §2, контракт 1.1.215; решение
/// владельца 12.12.2026 заменяет D-111) на обоих входах LX Backup: запись 1.0
/// с массивом тел в `body` и правило `kind: json` 0.x с массивом в `match` —
/// ОДНО правило вида json, тело — массив частей как есть. Элемент не объект —
/// `backup_unknown_field`, прочие части идут; без объектов — запись
/// отброшена; один объект — объект.

String _file10(List<Map<String, dynamic>> rules) => jsonEncode({
      'lx_backup': 2,
      'exported_by': {'app': 'launcher', 'version': 'test'},
      'exported_at': '2026-09-15T00:00:00Z',
      'rules': rules,
    });

String _file0x(List<Map<String, dynamic>> rules) => jsonEncode({
      'lx_backup': 1,
      'exported_by': {'app': 'lxbox', 'version': '2.23.2'},
      'exported_at': '2026-09-15T00:00:00Z',
      'rules': rules,
    });

const _first = {
  'domain_suffix': ['first.example-1.com'],
  'outbound': 'proxy',
};
const _second = {
  'ip_cidr': ['203.0.113.0/24'],
  'action': 'reject',
};
const _sniff = {'action': 'sniff', 'inbound': ['tun-in']};

/// Тело правила так, как оно уйдёт в конфиг: у json — его текст, у прочих —
/// `body` записи хранения.
Object? _body(CustomRule r) =>
    r is CustomRuleJson ? jsonDecode(r.json) : ruleToRecord(r)['body'];

List<String> _codes(LxBackupFile f) => [for (final w in f.warnings) w.code];

void main() {
  group('вход 1.0: массив тел в body', () {
    test('одно правило: имя, enabled, num и id записи, тело — части по '
        'порядку, не-объект назван', () {
      final file = parseLxBackup(
        _file10([
          {
            'kind': 'inline',
            'id': 'r-arr',
            'name': 'Raw array',
            'enabled': false,
            'num': 1001,
            'body': [_first, _second, 'not a rule', _sniff],
          },
        ]),
        knownOutbounds: const {'proxy'},
      );
      final r = file.rules.single;
      expect(r, isA<CustomRuleJson>());
      expect(r.name, 'Raw array');
      expect(r.enabled, isFalse);
      expect(r.orderNum, 1001);
      expect(r.id, 'r-arr');
      expect(_body(r), [_first, _second, _sniff]);
      expect(_codes(file), [kWarnUnknownField]);
      expect(file.warnings.single.detail, contains('[2]'));
    });

    test('безымянная запись остаётся одной безымянной', () {
      final file = parseLxBackup(_file10([
        {
          'kind': 'inline',
          'enabled': true,
          'body': [_first, _second],
        },
      ]));
      expect(file.rules.map((r) => r.name), ['']);
      expect(_body(file.rules.single), [_first, _second]);
    });

    test('цели частей при импорте не проверяются (висячую ловит сборка)', () {
      final file = parseLxBackup(
        _file10([
          {
            'kind': 'inline',
            'name': 'Mixed',
            'enabled': true,
            'body': [
              _first,
              {'domain': ['x.example-2.com'], 'outbound': 'nowhere'},
            ],
          },
        ]),
        knownOutbounds: const {'proxy'},
      );
      expect(file.rules.map((r) => r.enabled), [true]);
      expect(file.warnings, isEmpty);
    });

    test('пустой массив и массив без объектов — запись отброшена с '
        'названием', () {
      final file = parseLxBackup(_file10([
        {'kind': 'inline', 'name': 'Empty', 'enabled': true, 'body': <Object>[]},
        {'kind': 'inline', 'name': 'Junk', 'enabled': true, 'body': ['x', 1]},
      ]));
      expect(file.rules, isEmpty);
      expect(_codes(file), everyElement(kWarnUnknownField));
      expect(file.warnings.map((w) => w.detail).join(' '),
          allOf(contains('Empty'), contains('Junk')));
    });

    test('массив из одного объекта — правило с этим объектом', () {
      final file = parseLxBackup(_file10([
        {'kind': 'inline', 'name': 'One', 'enabled': true, 'body': [_sniff]},
      ]));
      expect(file.rules.map((r) => r.name), ['One']);
      expect(_body(file.rules.single), _sniff);
      expect(file.warnings, isEmpty);
    });

    test('тело-объект — одна запись', () {
      final file = parseLxBackup(_file10([
        {'kind': 'inline', 'name': 'One', 'enabled': true, 'body': _sniff},
      ]));
      expect(file.rules.map((r) => r.name), ['One']);
      expect(file.rules.map(_body), [_sniff]);
      expect(file.warnings, isEmpty);
    });

    test('экспорт → импорт: правило из частей едет одной записью', () {
      final rule = CustomRuleJson(
        id: 'r-tg',
        name: 'Telegram v6',
        orderNum: 1001,
        json: jsonEncode([_first, _second, _sniff]),
      );
      final record = ruleToRecord(rule);
      expect(record['body'], [_first, _second, _sniff]);
      final file = parseLxBackup(_file10([record]));
      expect(file.rules.single, rule);
    });
  });

  group('вход 0.x: kind json с массивом в match', () {
    test('одно правило вида json с частями, enabled и num записи', () {
      final file = parseLxBackup(
        _file0x([
          {
            'kind': 'json',
            'name': 'Raw array',
            'enabled': false,
            'num': 1001,
            'match': [_first, _second, 'not a rule'],
          },
        ]),
        knownOutbounds: const {'proxy'},
      );
      final r = file.rules.single;
      expect(r, isA<CustomRuleJson>(),
          reason: 'json 0.x — сырое тело, без переписи в типизированное');
      expect(r.name, 'Raw array');
      expect(r.enabled, isFalse);
      expect(r.orderNum, 1001);
      expect(_body(r), [_first, _second]);
      expect(_codes(file), [kWarnUnknownField]);
    });

    test('match-объект — одно сырое правило; не объект и не массив — отброс', () {
      final file = parseLxBackup(_file0x([
        {'kind': 'json', 'name': 'Object', 'enabled': true, 'match': _first},
        {'kind': 'json', 'name': 'Broken', 'enabled': true, 'match': 'text'},
      ]));
      expect(file.rules.map((r) => r.name), ['Object']);
      expect(file.rules.single, isA<CustomRuleJson>());
      expect(_body(file.rules.single), _first);
      expect(_codes(file), [kWarnUnknownField]);
      expect(file.warnings.single.detail, contains('Broken'));
    });

    test('json 0.x и 1.0 одного массива дают одно и то же правило', () {
      final v0 = parseLxBackup(_file0x([
        {'kind': 'json', 'name': 'A', 'enabled': true, 'match': [_first, _sniff]},
      ]));
      final v1 = parseLxBackup(_file10([
        {
          'kind': 'inline',
          'name': 'A',
          'enabled': true,
          'body': [_first, _sniff],
        },
      ]));
      expect(v0.rules.map((r) => r.name), ['A']);
      expect(v1.rules.map((r) => r.name), ['A']);
      expect(v0.rules.map(_body), v1.rules.map(_body));
    });
  });
}
