// §772 (волна 3) — план реестра: запись маппера и поле санитайзера, у
// которых источника нет и правила на отсутствие нет, пропускаются. Здесь —
// что пропуск ничего не меняет и что правила на отсутствие по-прежнему
// срабатывают.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/services/contract/body_sanitizer.dart';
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

List<String> _corpusLines({int perFile = 120}) {
  final out = <String>[];
  final dir = Directory('test/fixtures/public_subscriptions/bodies');
  final files = dir.listSync().whereType<File>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final f in files) {
    final bytes = f.path.endsWith('.gz')
        ? gzip.decode(f.readAsBytesSync())
        : f.readAsBytesSync();
    final d = decode(utf8.decode(bytes, allowMalformed: true));
    if (d is UriLines) out.addAll(d.lines.take(perFile));
  }
  return out;
}

void main() {
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  // С трассой пропуск выключен — это и есть прежний путь. Без трассы —
  // путь с пропуском. Тело, поля расширения, имя и коды обязаны совпасть.
  test('маппер: пропуск записей без источников не меняет результат', () {
    final sections = <MapperSection>[
      for (final t in MapperSections.I.typesFor('uri'))
        ?MapperSections.I.sectionFor('uri', t),
    ];
    expect(sections, isNotEmpty);
    final lines = [
      ..._corpusLines(),
      // Краевые: пустые значения, регистр имён, алиасы, ложный `when` при
      // заданном значении (on_when_false), `$value`.
      'vless://11111111-2222-3333-4444-555555555555@h.example:443'
          '?type=tcp&security=none&sni=x.example&fp=chrome#n',
      'vless://11111111-2222-3333-4444-555555555555@h.example:443'
          '?TYPE=WS&Security=TLS&SNI=&path=%2Fa&host=#n',
      'trojan://pw@h.example:443?security=reality&pbk=&sid=&type=grpc'
          '&serviceName=&mode=multi#n',
      'ss://YWVzLTI1Ni1nY206cHc@h.example:8388?plugin=#n',
      'hysteria2://pw@h.example:443?obfs=salamander&obfs-password=&insecure=1#n',
      'hysteria://h.example:443?protocol=udp&auth=a&upmbps=&downmbps=10#n',
      'tuic://u:p@h.example:443?congestion_control=&alpn=h3#n',
      'vmess://${base64.encode(utf8.encode('{"v":"2","add":"h.example","port":"443","id":"11111111-2222-3333-4444-555555555555","net":"ws","tls":"","path":"","host":""}'))}',
    ];
    var compared = 0;
    for (final line in lines) {
      for (final s in sections) {
        final plain = runSection(s, line);
        final traced = runSection(s, line, trace: MapperTrace());
        expect(_digest(plain), _digest(traced), reason: '${s.singboxType}: $line');
        if (plain != null) compared++;
      }
    }
    expect(compared, greaterThan(1000));
  });

  test('санитайзер: default_when на отсутствующем поле срабатывает', () {
    final res = RegistrySanitizer.sanitize(
      {
        'type': 'hysteria',
        'tag': 'h',
        'server': 'h.example',
        'server_port': 443,
        'auth_str': 'a',
        'down_mbps': 10,
        'tls': {'enabled': true, 'server_name': 'h.example'},
      },
      scheme: 'hysteria',
      coreVersion: '',
    );
    expect(res.body, isNotNull);
    expect(res.body!['up_mbps'], 100);
  });

  test('санитайзер: required на отсутствующем поле снимает узел', () {
    final res = RegistrySanitizer.sanitize(
      {
        'type': 'vless',
        'tag': 'v',
        'server': 'h.example',
        'server_port': 443,
      },
      scheme: 'vless',
      coreVersion: '',
    );
    expect(res.body, isNull);
    expect(
        res.warnings.whereType<RegistryWarning>().map((w) => w.code),
        contains('field_missing'));
  });

  test('санитайзер: min_when.absent_is_zero судит отсутствующий паддинг', () {
    final res = RegistrySanitizer.sanitize(
      {
        'type': 'wireguard',
        'tag': 'w',
        'address': ['10.0.0.2/32'],
        'private_key': 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=',
        'peers': [
          {
            'address': 'h.example',
            'port': 51820,
            'public_key': 'xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=',
            'allowed_ips': ['0.0.0.0/0'],
          },
        ],
        's1': 20,
        'header_protection_key': 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=',
      },
      scheme: 'wireguard',
      coreVersion: '',
    );
    final codes =
        res.warnings.whereType<RegistryWarning>().map((w) => w.code).toList();
    // `s2` не задан, а ключ защиты заголовков есть: правило на отсутствие
    // обязано сработать (корпус `awg3_padding_absent_with_header_key`).
    expect(codes, contains('awg3_padding_too_short'), reason: '$codes');
  });
}
