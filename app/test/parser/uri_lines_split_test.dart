// §772 (волна 4) — большой список ссылок разбирается кусками на нескольких
// изолятах; результат — тот же, что у разбора в одном потоке: узлы,
// отбраковки и записи журнала в порядке строк.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/parser/parse_env_snapshot.dart';
import 'package:lxbox/services/parser/uri_lines_split.dart';

import 'engine_test_setup.dart';

String _node(NodeSpec n) {
  final w = n.warnings.map((w) => '${w.runtimeType}${w.props}').join(';');
  return '${n.tag}|${jsonEncode(n.emit(TemplateVars.empty).map)}|$w';
}

String _drop(NodeWarning w) => '${w.runtimeType}${w.props}';

/// Разбор тела: узлы, отбраковки, журнал.
({List<String> nodes, List<String> dropped, List<String> logs}) _parse(
  DecodedBody decoded, [
  PreparsedUriLines? pre,
]) {
  final logs = <String>[];
  AppLog.I.capture = (l, m, s) => logs.add('$l|$s|$m');
  try {
    final dropped = <NodeWarning>[];
    final nodes = withPreparsedUriLines(
      pre,
      () => parseAll(decoded, dropped: dropped),
    );
    return (
      nodes: nodes.map(_node).toList(),
      dropped: dropped.map(_drop).toList(),
      logs: logs,
    );
  } finally {
    AppLog.I.capture = null;
  }
}

Future<void> _same(DecodedBody decoded, {int parts = 4}) async {
  final one = _parse(decoded);
  final pre = await preparseUriLines(
    decoded,
    ParseEnvSnapshot.capture(),
    minLines: 2,
    minPart: 1,
    parts: parts,
  );
  expect(pre, isNotNull);
  final split = _parse(decoded, pre);
  expect(split.nodes, one.nodes);
  expect(split.dropped, one.dropped);
  expect(split.logs, one.logs);
}

void main() {
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  test('тела корпуса: куски = один поток', () async {
    final files =
        Directory(
            'test/fixtures/public_subscriptions/bodies',
          ).listSync().whereType<File>().toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    var bodies = 0;
    for (final f in files.take(12)) {
      final bytes = f.path.endsWith('.gz')
          ? gzip.decode(f.readAsBytesSync())
          : f.readAsBytesSync();
      final d = decode(utf8.decode(bytes, allowMalformed: true));
      if (d is! UriLines || d.lines.length < 2) continue;
      await _same(d, parts: 3);
      bodies++;
    }
    expect(bodies, greaterThan(3));
  });

  test('пустые, битые и отбракованные строки на границах кусков', () async {
    const uuid = '11111111-2222-3333-4444-555555555555';
    final lines = [
      'vless://$uuid@a.example:443?security=tls&sni=a.example#A',
      '',
      'garbage line',
      'vless://$uuid@a.example:443?security=tls&sni=a.example#A-dup',
      'vless://not-a-uuid@b.example:443#B',
      'unknownscheme://x',
      'trojan://pw@c.example:443#C',
      '   ',
      'ss://YWVzLTI1Ni1nY206cHc@d.example:8388#D',
      'vmess://!!!',
      'hysteria2://pw@e.example:443?obfs=salamander#E',
      // Негодные значения, о которых модель узла пишет в журнал.
      'vmess://${base64.encode(utf8.encode('{"v":"2","ps":"V1","add":"f.example","port":"443","id":"$uuid","scy":"weird-1"}'))}',
      'vless://$uuid@g.example:443?packetEncoding=bogus#G',
      'vmess://${base64.encode(utf8.encode('{"v":"2","ps":"V2","add":"h.example","port":"443","id":"$uuid","scy":"weird-2"}'))}',
    ];
    for (final parts in [2, 3, 4]) {
      await _same(UriLines(lines, 0), parts: parts);
    }
  });

  test('порог: короткий список и не-ссылки не делятся', () async {
    final env = ParseEnvSnapshot.capture();
    final lines = [
      'trojan://pw@c.example:443#C',
      'trojan://pw@d.example:443#D',
    ];
    expect(await preparseUriLines(UriLines(lines, 0), env), isNull);
    expect(
      await preparseUriLines(
        UriLines(lines, 0),
        env,
        minLines: 2,
        minPart: 1,
        parts: 1,
      ),
      isNull,
    );
    expect(
      await preparseUriLines(
        const IniConfig('[Interface]'),
        env,
        minLines: 0,
        minPart: 1,
        parts: 4,
      ),
      isNull,
    );
  });

  test(
    'готовое берётся только для того же списка и не своим источником',
    () async {
      final lines = [
        'trojan://pw@c.example:443#C',
        'trojan://pw@d.example:443#D',
      ];
      final pre = (await preparseUriLines(
        UriLines(lines, 0),
        ParseEnvSnapshot.capture(),
        minLines: 2,
        minPart: 1,
        parts: 2,
      ))!;
      final ids = Set<Object>.identity()..addAll(pre.nodes);
      // Другой список с теми же строками — разбор заново.
      final other = withPreparsedUriLines(
        pre,
        () => parseAll(UriLines([...lines], 0)),
      );
      expect(other.any(ids.contains), isFalse);
      // Свой источник — разбор заново.
      final own = withPreparsedUriLines(
        pre,
        () => parseAll(UriLines(lines, 0), own: true),
      );
      expect(own.any(ids.contains), isFalse);
      // Тот же список — готовое.
      final same = withPreparsedUriLines(
        pre,
        () => parseAll(UriLines(pre.lines, 0)),
      );
      expect(same, isNotEmpty);
      expect(same.every(ids.contains), isTrue);
    },
  );
}
