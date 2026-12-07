// Шум Xray у WireGuard-узла → поля AmneziaWG (задача 791, часть 2; контракт
// 1.1.202, MAPPER_ENGINE §4b): запись `noises_via_dialer` реестра и сама
// конструкция `fold` на искусственной записи.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/engine/interpreter.dart';
import 'package:lxbox/services/parser/engine/section.dart';
import 'package:lxbox/services/parser/parse_all.dart';

import 'engine_test_setup.dart';

/// Тело корпуса без строк-комментариев `#` в начале.
String _corpusBody(String name) {
  final lines = File('contract/corpus/body/xray/$name.body')
      .readAsStringSync()
      .split('\n');
  var start = 0;
  while (start < lines.length && lines[start].trimLeft().startsWith('#')) {
    start++;
  }
  return lines.skip(start).join('\n');
}

Map<String, dynamic> _expectedEntry(String name) {
  final j = jsonDecode(File('contract/corpus/body/xray/$name.expected.json')
      .readAsStringSync()) as Map<String, dynamic>;
  return ((j['nodes'] as List).single as Map)['entry'] as Map<String, dynamic>;
}

const _awgKeys = ['i1', 'i2', 'i3', 'i4', 'i5', 'jc', 'jmin', 'jmax'];

void main() {
  setUpAll(loadEngineSections);

  group('generator config: noise → AmneziaWG fields', () {
    final body = _corpusBody('wireguard_noises_generator');
    final want = _expectedEntry('wireguard_noises_generator');

    void expectNoiseFields(NodeSpec n) {
      final emitted = n.emit(TemplateVars.empty).map;
      for (final k in const ['i1', 'jc', 'jmin', 'jmax']) {
        expect(emitted[k], want[k], reason: k);
      }
      expect(want['i1'], startsWith('<b 0x'));
    }

    test('root server', () {
      final n = parseAll(decode(body)).single;
      expect(n, isA<WireguardSpec>());
      expectNoiseFields(n);
    });

    test('folder member', () {
      final n = parseAll(decode(body)).single;
      final m = FolderMember(
          raw: SubscriptionController.memberRawFor(n, document: body));
      expect(m.node, isNotNull);
      expectNoiseFields(m.node!);
    });

    test('the same config without noises gives no AmneziaWG field', () {
      final doc = jsonDecode(body) as List;
      final outbounds = (doc.single as Map)['outbounds'] as List;
      ((outbounds[1] as Map)['settings'] as Map).remove('noises');
      final plain = jsonEncode(doc);
      final n = parseAll(decode(plain)).single;
      final emitted = n.emit(TemplateVars.empty).map;
      for (final k in _awgKeys) {
        expect(emitted.containsKey(k), isFalse, reason: k);
      }
      final m = FolderMember(
          raw: SubscriptionController.memberRawFor(n, document: plain));
      final memberEmitted = m.node!.emit(TemplateVars.empty).map;
      for (final k in _awgKeys) {
        expect(memberEmitted.containsKey(k), isFalse, reason: k);
      }
    });
  });

  group('fold — the construct (MAPPER_ENGINE §4b)', () {
    const lostCode = 'xray_noise_partial';
    const invalidCode = 'xray_noise_out_of_range';

    Map<String, dynamic> foldRecord({
      Map<String, dynamic>? spread,
      Map<String, dynamic>? stats,
    }) =>
        {
          'source': 'json.arr',
          'maps_to': null,
          'fold': {
            'from': 'json.arr',
            'key': 'kind',
            'item': 'v',
            'carry': ['kind', 'v'],
            'cases': {
              'Fix': {
                'spread': spread ??
                    {
                      'to': ['a1', 'a2', 'a3'],
                      'template': '[{}]',
                      'pattern': r'^[a-z]+$',
                      'max_len': 4,
                    },
              },
              'span': {
                'stats': stats ??
                    {
                      'count': 'n',
                      'min': 'lo',
                      'max': 'hi',
                      'count_min': 1,
                      'count_max': 3,
                      'max_value': 100,
                    },
              },
            },
            'on_lost': {'action': 'note', 'code': lostCode},
            'on_invalid': {'action': 'drop', 'code': invalidCode},
          },
        };

    EngineResult run(List<Object?> arr,
        {Map<String, dynamic>? record, Map<String, dynamic>? before}) {
      final section = MapperSection.fromJson('xray', 'probe', {
        'body_source': 'xray',
        'params': {
          ...?before,
          'folded': record ?? foldRecord(),
        },
      });
      return runSectionOnJson(section, {'arr': arr, 'pre': 'x'})!;
    }

    List<String> codes(EngineResult r) =>
        r.warnings.whereType<RegistryWarning>().map((w) => w.code).toList();

    test('spread: order, template, kind case-insensitive, carry', () {
      final r = run([
        {'kind': 'fix', 'v': ' ab '},
        {'kind': 'FIX', 'v': 'cd'},
      ]);
      expect(r.body['a1'], '[ab]');
      expect(r.body['a2'], '[cd]');
      expect(r.body.containsKey('a3'), isFalse);
      expect(codes(r), isEmpty);
    });

    test('a key outside carry is lost, the item is still read', () {
      final r = run([
        {'kind': 'fix', 'v': 'ab', 'delay': '1-2'},
      ]);
      expect(r.body['a1'], '[ab]');
      expect(codes(r), [lostCode]);
    });

    test('unknown kind, not an object, missing kind — lost, one code', () {
      final r = run([
        {'kind': 'str', 'v': 'ab'},
        'text',
        {'v': 'ab'},
        {'kind': 'fix', 'v': 'ab'},
      ]);
      expect(r.body['a1'], '[ab]');
      expect(codes(r), [lostCode]);
    });

    test('spread: value not matching pattern or empty — lost', () {
      final r = run([
        {'kind': 'fix', 'v': 'AB1'},
        {'kind': 'fix', 'v': ''},
        {'kind': 'fix', 'v': 'ok'},
      ]);
      expect(r.body['a1'], '[ok]');
      expect(r.body.containsKey('a2'), isFalse);
      expect(codes(r), [lostCode]);
    });

    test('spread: longer than max_len — field not written, slot kept', () {
      final r = run([
        {'kind': 'fix', 'v': 'abcde'},
        {'kind': 'fix', 'v': 'ab'},
      ]);
      expect(r.body['a1'], '[ab]');
      expect(codes(r), [invalidCode]);
    });

    test('spread: an occupied field is skipped — the next free one', () {
      final r = run(
        [
          {'kind': 'fix', 'v': 'ab'},
          {'kind': 'fix', 'v': 'cd'},
        ],
        before: {
          'pre': {'source': 'json.pre', 'maps_to': 'a1'},
        },
      );
      expect(r.body['a1'], 'x');
      expect(r.body['a2'], '[ab]');
      expect(r.body['a3'], '[cd]');
      expect(codes(r), isEmpty);
    });

    test('spread: no free field left — lost', () {
      final r = run([
        for (final v in ['a', 'b', 'c', 'd']) {'kind': 'fix', 'v': v},
      ]);
      expect([r.body['a1'], r.body['a2'], r.body['a3']], ['[a]', '[b]', '[c]']);
      expect(codes(r), [lostCode]);
    });

    test('stats: "N" and "A-B" — count, smallest low, largest high', () {
      final r = run([
        {'kind': 'span', 'v': '20-60'},
        {'kind': 'span', 'v': '10'},
        {'kind': 'span', 'v': ' 30 - 70 '},
      ]);
      expect([r.body['n'], r.body['lo'], r.body['hi']], [3, 10, 70]);
      expect(codes(r), isEmpty);
    });

    test('stats: "A-B" with A > B is read — the trio dropped whole', () {
      final r = run([
        {'kind': 'span', 'v': '90-10'},
      ]);
      for (final k in ['n', 'lo', 'hi']) {
        expect(r.body.containsKey(k), isFalse, reason: k);
      }
      expect(codes(r), [invalidCode]);
    });

    test('stats: unreadable value — lost, the rest is summed', () {
      final r = run([
        {'kind': 'span', 'v': 'x-5'},
        {'kind': 'span', 'v': '-5'},
        {'kind': 'span', 'v': '5'},
      ]);
      expect([r.body['n'], r.body['lo'], r.body['hi']], [1, 5, 5]);
      expect(codes(r), [lostCode]);
    });

    test('stats: bounds count_max and max_value — inclusive', () {
      final atBounds = run([
        for (var i = 0; i < 3; i++) {'kind': 'span', 'v': '0-100'},
      ]);
      expect([atBounds.body['n'], atBounds.body['lo'], atBounds.body['hi']],
          [3, 0, 100]);
      expect(codes(atBounds), isEmpty);

      final overCount = run([
        for (var i = 0; i < 4; i++) {'kind': 'span', 'v': '1'},
      ]);
      expect(overCount.body.containsKey('n'), isFalse);
      expect(codes(overCount), [invalidCode]);

      final overValue = run([
        {'kind': 'span', 'v': '1-101'},
      ]);
      expect(overValue.body.containsKey('hi'), isFalse);
      expect(codes(overValue), [invalidCode]);
    });

    test('stats: count_min', () {
      final r = run(
        [
          {'kind': 'span', 'v': '5'},
        ],
        record: foldRecord(stats: {
          'count': 'n',
          'min': 'lo',
          'max': 'hi',
          'count_min': 2,
        }),
      );
      expect(r.body.containsKey('n'), isFalse);
      expect(codes(r), [invalidCode]);
    });

    test('one loss code and one bounds code per node', () {
      final r = run([
        {'kind': 'str', 'v': 'x'},
        {'kind': 'other', 'v': 'x'},
        {'kind': 'fix', 'v': 'abcdef'},
        {'kind': 'fix', 'v': 'abcdefg'},
        {'kind': 'span', 'v': '500'},
      ]);
      final got = codes(r);
      expect(got.where((c) => c == lostCode), hasLength(1));
      expect(got.where((c) => c == invalidCode), hasLength(1));
    });

    test('the record source absent, the array present — fold still runs',
        () {
      // Источник записи (`query.absent`) пуст: пропуск «нет источников»
      // (§772) не должен глотать запись с `fold` — у неё свой массив `from`.
      final r = runSectionOnJson(
          MapperSection.fromJson('xray', 'probe', {
            'body_source': 'xray',
            'params': {
              'folded': {...foldRecord(), 'source': 'query.absent'},
            },
          }),
          {
            'arr': [
              {'kind': 'fix', 'v': 'ab'},
            ],
          })!;
      expect(r.body['a1'], '[ab]');
    });

    test('empty or missing array — nothing written, no code', () {
      for (final arr in <List<Object?>>[[]]) {
        final r = run(arr);
        expect(r.body.keys.where((k) => k != 'type'), isEmpty);
        expect(codes(r), isEmpty);
      }
    });
  });
}
