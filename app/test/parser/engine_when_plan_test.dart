// §772 (волна 4) — условия `when` компилируются один раз на карту: готовый
// список условий с видом источника и проверкой значения. С трассой движок
// идёт прежним путём (условие судится по карте), без неё — по плану. Здесь —
// что оба пути дают одно и то же и что каждый вид проверки судит как прежде.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/engine/interpreter.dart';
import 'package:lxbox/services/parser/engine/section.dart';
import 'package:lxbox/services/parser/engine/section_loader.dart';
import 'package:lxbox/services/parser/engine/trace.dart';

import 'engine_test_setup.dart';

String _digest(EngineResult? r) => r == null
    ? 'null'
    : '${MapperTrace.encode(r.body)}|${MapperTrace.encode(r.extensionFields)}'
          '|${r.label}|${r.warnings.map((w) => '${w.runtimeType}${w.props}').join(';')}';

MapperSection _probe(Map<String, dynamic> a) =>
    MapperSection.fromJson('uri', 'probe', {
      'body_source': 'uri',
      'params': {
        'server': {'source': 'host', 'maps_to': 'server'},
        'server_port': {
          'source': 'port',
          'maps_to': 'server_port',
          'type': 'int',
        },
        'mode': {'source': 'query.mode', 'maps_to': 'mode'},
        'a': {'source': 'query.a', 'maps_to': 'a', ...a},
      },
    });

/// Значение `a` в теле: план (без трассы) и прежний путь (с трассой) обязаны
/// ответить одинаково.
Object? _a(
  Map<String, dynamic> when,
  String uri, {
  Map<String, dynamic> extra = const {},
}) {
  final s = _probe({'when': when, ...extra});
  final plain = runSection(s, uri);
  final traced = runSection(s, uri, trace: MapperTrace());
  expect(_digest(plain), _digest(traced), reason: '$when $uri');
  return plain?.body['a'];
}

const _u = 'x://h.example:443';

void main() {
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  group('виды проверки значения', () {
    test('скаляр — без регистра и пробелов по краям', () {
      expect(_a({'query.m': 'WS'}, '$_u?a=1&m=%20ws'), '1');
      expect(_a({'query.m': 'ws'}, '$_u?a=1&m=grpc'), isNull);
      expect(_a({'query.m': 'ws'}, '$_u?a=1'), isNull);
    });

    test('bool и null — точное равенство', () {
      expect(_a({'query.m': null}, '$_u?a=1'), '1');
      expect(_a({'query.m': null}, '$_u?a=1&m=x'), isNull);
      expect(_a({'query.m': true}, '$_u?a=1&m=true'), isNull);
    });

    test('in и not_in; not_in по отсутствующему адресу истинен', () {
      expect(
        _a({
          'query.m': {
            'in': ['WS', 'grpc'],
          },
        }, '$_u?a=1&m=ws'),
        '1',
      );
      expect(
        _a({
          'query.m': {
            'in': ['ws'],
          },
        }, '$_u?a=1'),
        isNull,
      );
      expect(
        _a({
          'query.m': {
            'not_in': ['ws'],
          },
        }, '$_u?a=1'),
        '1',
      );
      expect(
        _a({
          'query.m': {
            'not_in': ['ws'],
          },
        }, '$_u?a=1&m=WS'),
        isNull,
      );
    });

    test('in сильнее not при обоих ключах', () {
      expect(
        _a({
          'query.m': {
            'in': ['ws'],
            'not': 'ws',
          },
        }, '$_u?a=1&m=ws'),
        '1',
      );
    });

    test('not, present, absent, type_of', () {
      expect(
        _a({
          'query.m': {'not': 'ws'},
        }, '$_u?a=1&m=grpc'),
        '1',
      );
      expect(
        _a({
          'query.m': {'present': true},
        }, '$_u?a=1&m=x'),
        '1',
      );
      expect(
        _a({
          'query.m': {'present': false},
        }, '$_u?a=1&m=x'),
        isNull,
      );
      expect(
        _a({
          'query.m': {'absent': true},
        }, '$_u?a=1'),
        '1',
      );
      expect(
        _a({
          'query.m': {'type_of': 'string'},
        }, '$_u?a=1&m=x'),
        '1',
      );
      expect(
        _a({
          'query.m': {'type_of': 'string'},
        }, '$_u?a=1'),
        isNull,
      );
    });

    test('matches, not_matches, lt/gt, неизвестный ключ — ложь', () {
      expect(
        _a({
          'query.m': {'matches': r'^\d+$'},
        }, '$_u?a=1&m=12'),
        '1',
      );
      expect(
        _a({
          'query.m': {'not_matches': r'^\d+$'},
        }, '$_u?a=1&m=12'),
        isNull,
      );
      expect(
        _a({
          'query.m': {'lt': 0},
        }, '$_u?a=1&m=-5'),
        '1',
      );
      expect(
        _a({
          'query.m': {'gt': 10, 'lt': 20},
        }, '$_u?a=1&m=15'),
        '1',
      );
      expect(
        _a({
          'query.m': {'gt': 10},
        }, '$_u?a=1&m=x'),
        isNull,
      );
      expect(
        _a({
          'query.m': {'zz': 1},
        }, '$_u?a=1&m=x'),
        isNull,
      );
    });
  });

  group('ключи карты', () {
    test(r'$type, $form и проза с $ — пропуск', () {
      expect(_a({r'$type': 'probe', r'$impl': 'проза'}, '$_u?a=1'), '1');
      expect(_a({r'$type': 'vless'}, '$_u?a=1'), isNull);
    });

    test('лексический источник и путь тела', () {
      expect(_a({'host': 'H.example'}, '$_u?a=1'), '1');
      expect(_a({'mode': 'ws'}, '$_u?a=1&mode=ws'), '1');
      expect(_a({'mode': 'ws'}, '$_u?a=1'), isNull);
    });

    test('any_set — дизъюнкция по источникам', () {
      expect(
        _a({
          'any_set': ['query.x', 'query.y'],
        }, '$_u?a=1&y=2'),
        '1',
      );
      expect(
        _a({
          'any_set': ['query.x', 'query.y'],
        }, '$_u?a=1'),
        isNull,
      );
    });

    test(
      'первое ложное условие обрывает проверку: негодное дальше не судится',
      () {
        // `any_set` не списком бросил бы при проверке — до него очередь не
        // доходит, потому что первое условие ложно.
        expect(_a({'query.m': 'ws', 'any_set': 5}, '$_u?a=1&m=grpc'), isNull);
        expect(
          () => runSection(
            _probe({
              'when': {'any_set': 5},
            }),
            '$_u?a=1',
          ),
          throwsA(anything),
        );
      },
    );

    test(r'$value — селектор записи, без on_when_false', () {
      final extra = {
        'on_when_false': {'code': 'param_ignored'},
      };
      expect(
        _a(
          {
            r'$value': {
              'in': ['1'],
            },
          },
          '$_u?a=1',
          extra: extra,
        ),
        '1',
      );
      final s = _probe({
        'when': {
          r'$value': {
            'in': ['1'],
          },
        },
        ...extra,
      });
      final r = runSection(s, '$_u?a=2')!;
      expect(r.body['a'], isNull);
      expect(r.warnings, isEmpty);
    });

    test('on_when_false: код, только когда значение было', () {
      final s = _probe({
        'when': {'query.m': 'ws'},
        'on_when_false': {'code': 'param_ignored'},
      });
      final hit = runSection(s, '$_u?a=1&m=grpc')!;
      final miss = runSection(s, '$_u?m=grpc')!;
      expect(hit.body['a'], isNull);
      expect(hit.warnings, isNotEmpty);
      expect(miss.warnings, isEmpty);
      expect(
        _digest(hit),
        _digest(runSection(s, '$_u?a=1&m=grpc', trace: MapperTrace())),
      );
    });
  });

  // Весь реестр: ссылки корпуса и элементы JSON-тел контракта — план и
  // прежний путь дают то же тело, имя и коды.
  test('реестр на корпусе: план условий = прежний путь', () {
    final uri = <MapperSection>[
      for (final t in MapperSections.I.typesFor('uri'))
        ?MapperSections.I.sectionFor('uri', t),
    ];
    final lines = <String>[];
    final jsons = <JsonConfig>[];
    final inis = <String>[];
    final files = [
      ...Directory(
        'test/fixtures/public_subscriptions/bodies',
      ).listSync().whereType<File>(),
      ...Directory('contract/corpus/body')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.body')),
    ]..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      final bytes = f.path.endsWith('.gz')
          ? gzip.decode(f.readAsBytesSync())
          : f.readAsBytesSync();
      final d = decode(utf8.decode(bytes, allowMalformed: true));
      if (d is UriLines) lines.addAll(d.lines.take(60));
      if (d is JsonConfig) jsons.add(d);
      if (d is IniConfig) inis.add(d.text);
      if (d is AmneziaConfig) inis.addAll(d.iniTexts);
    }
    for (final f
        in Directory('contract/corpus/uri')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.uri'))) {
      lines.add(f.readAsStringSync().trim());
    }
    var compared = 0;
    for (final line in lines) {
      for (final s in uri) {
        final plain = runSection(s, line);
        final traced = runSection(s, line, trace: MapperTrace());
        expect(
          _digest(plain),
          _digest(traced),
          reason: '${s.singboxType}: $line',
        );
        if (plain != null) compared++;
      }
    }
    for (final j in jsons) {
      final kind = j.source.mapper;
      if (kind == null) continue;
      final v = j.value;
      for (final d in v is List ? v : [v]) {
        if (d is! Map) continue;
        final els = d['outbounds'];
        if (els is! List) continue;
        for (final e in els.whereType<Map<String, dynamic>>()) {
          final s = MapperSections.I.matchJson(kind, e);
          if (s == null) continue;
          final plain = runSectionOnJson(s, e, document: els);
          final traced = runSectionOnJson(
            s,
            e,
            document: els,
            trace: MapperTrace(),
          );
          expect(_digest(plain), _digest(traced), reason: jsonEncode(e));
          if (plain != null) compared++;
        }
      }
    }
    for (final text in inis) {
      for (final t in MapperSections.I.typesFor('conf')) {
        final s = MapperSections.I.sectionFor('conf', t);
        if (s == null) continue;
        final plain = runSectionOnIni(s, text);
        final traced = runSectionOnIni(s, text, trace: MapperTrace());
        expect(_digest(plain), _digest(traced), reason: text);
        if (plain != null) compared++;
      }
    }
    expect(inis, isNotEmpty);
    expect(compared, greaterThan(1000));
  });
}
