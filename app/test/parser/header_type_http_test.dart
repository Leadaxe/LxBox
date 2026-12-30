import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';

import '../contract_paths.dart';

const _uuid = '11111111-1111-1111-1111-111111111111';

/// Контракт 1.1.289 — `headerType=http` без TLS: рабочий сервер, обратная
/// ссылка возвращает тот же узел. Разбор форм держит общий корпус, здесь —
/// круг, исходник и отсутствие предупреждений.
void main() {
  setUpAll(loadTestRegistry);

  String vmess(Map<String, String> over) =>
      'vmess://${base64.encode(utf8.encode(jsonEncode({
            'v': '2', 'ps': 't', 'add': '192.0.2.1', 'port': '80', 'id': _uuid,
            'aid': '0', 'scy': 'auto', 'net': 'tcp', 'type': 'http',
            'host': 'a.example,b.example', 'path': '/video', 'tls': '',
            ...over, //
          })))}';

  NodeSpec one(String text) {
    final dropped = <NodeWarning>[];
    final nodes = parseAll(decode(text), dropped: dropped);
    expect(dropped, isEmpty);
    return nodes.single;
  }

  Map<String, dynamic> body(NodeSpec n) => n.emit(const TemplateVars()).map;

  const query = 'headerType=http&host=a.example%2Cb.example&path=%2Fvideo'
      '&security=none';
  final links = {
    'vless': 'vless://$_uuid@192.0.2.1:80?encryption=none&type=tcp&$query#t',
    'trojan': 'trojan://secret@192.0.2.1:80?type=tcp&$query#t',
    'vmess': vmess({}),
  };

  for (final MapEntry(key: scheme, value: link) in links.entries) {
    test('$scheme: собирается, ссылка возвращает тот же узел', () {
      final n = one(link);
      expect(body(n)['transport'], {
        'type': 'http',
        'path': '/video',
        'host': ['a.example', 'b.example'],
        'method': 'GET',
      });
      expect(body(n).containsKey('tls'), isFalse);
      expect(n.warnings, isEmpty);
      expect(n.rawSource, link);

      final uri = n.toUri();
      if (scheme == 'vmess') {
        final json = jsonDecode(utf8.decode(base64.decode(uri.substring(8))))
            as Map<String, dynamic>;
        expect(json, containsPair('net', 'tcp'));
        expect(json, containsPair('type', 'http'));
        expect(json, containsPair('host', 'a.example,b.example'));
        expect(json, containsPair('path', '/video'));
        expect(json, isNot(contains('headerType')));
      } else {
        final q = Uri.parse(uri).queryParameters;
        expect(q['headerType'], 'http');
        expect(q['host'], 'a.example,b.example');
        expect(q['path'], '/video');
        expect(q, isNot(contains('type')));
      }
      expect(body(one(uri)), body(n));
    });
  }

  test('транспорт http из JSON sing-box: тело и вид ссылки прежние', () {
    Map<String, dynamic> out({String? method, bool tls = false}) => {
          'type': 'vless', 'tag': 't', 'server': '192.0.2.1',
          'server_port': 80, 'uuid': _uuid,
          'transport': {
            'type': 'http', 'host': ['a.example'], 'path': '/v',
            'method': ?method, //
          },
          if (tls) 'tls': {'enabled': true, 'server_name': 'w.example'},
        };
    for (final o in [out(), out(method: 'GET', tls: true)]) {
      final n = one(jsonEncode({'outbounds': [o]}));
      expect(body(n)['transport'], o['transport']);
      final q = Uri.parse(n.toUri()).queryParameters;
      expect(q['type'], 'http');
      expect(q, isNot(contains('headerType')));
    }
  });

  test('Xray JSON с полным шаблоном запроса: лишние заголовки молчат', () {
    final n = one(jsonEncode([
      {
        'remarks': 't',
        'outbounds': [
          {
            'tag': 'proxy',
            'protocol': 'vless',
            'settings': {
              'address': '192.0.2.1', 'port': 80, 'id': _uuid,
              'encryption': 'none', //
            },
            'streamSettings': {
              'network': 'tcp',
              'tcpSettings': {
                'header': {
                  'type': 'http',
                  'request': {
                    'version': '1.1', 'method': 'POST', 'path': ['/a', '/b'],
                    'headers': {
                      'Host': ['a.example'],
                      'User-Agent': ['x'],
                      'Pragma': 'no-cache',
                    }, //
                  },
                },
              },
            },
          },
        ],
      },
    ]));
    expect(body(n)['transport'], {
      'type': 'http',
      'path': '/a',
      'host': ['a.example'],
      'method': 'POST',
    });
    expect(n.warnings, isEmpty);
  });
}
