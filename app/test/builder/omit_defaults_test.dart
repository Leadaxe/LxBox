import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/builder/omit_defaults.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/preset_nodes_view.dart';
import 'package:lxbox/services/probe/probe_config.dart';

import '../parser/engine_test_setup.dart';

// Контракт 1.1.268 — `allowed_ips` со всеми адресами ядру 1.15 не пишется.
// Сборку целиком проверяет корпус `node_build/allowed_ips_*`.

const _wg = 'wireguard://cHJpdmF0ZS1rZXktcHJpdmF0ZS1rZXktMDEyMzQ1Njc%3D'
    '@192.0.2.1:51820?publickey=cHVibGljLWtleS1wdWJsaWMta2V5LTAxMjM0NTY3OAA%3D'
    '&address=10.0.0.2%2F32#wg';

void main() {
  setUpAll(loadEngineSections);

  Map<String, dynamic> config(List<Map<String, dynamic>> peers) => {
        'endpoints': [
          {'type': 'wireguard', 'tag': 'wg', 'peers': peers},
        ],
      };
  Map<dynamic, dynamic> peerOf(Map<String, dynamic> c) =>
      ((c['endpoints'] as List).first['peers'] as List).first as Map;

  test('снимается с копии: тело узла прежнее', () {
    final peers = [
      {'address': '192.0.2.1', 'allowed_ips': ['::/0', '0.0.0.0/0']},
    ];
    final c = config(peers);
    omitDefaults(c, coreVersion: '1.15.0-lx.1-rc.13');
    expect(peerOf(c), {'address': '192.0.2.1'});
    expect(peers.first.containsKey('allowed_ips'), isTrue);
  });

  test('ядру rc.11 и неизвестной версии пишется', () {
    for (final core in ['1.15.0-lx.1-rc.11', '1.14.11-lx.61', '', 'unknown']) {
      final c = config([
        {'allowed_ips': ['0.0.0.0/0', '::/0']},
      ]);
      omitDefaults(c, coreVersion: core);
      expect(peerOf(c).containsKey('allowed_ips'), isTrue, reason: core);
    }
  });

  test('проба — той же формой', () {
    for (final (core, kept) in [
      ('1.15.0-lx.1-rc.13', false),
      ('1.15.0-lx.1-rc.11', true),
    ]) {
      final p = buildProbeConfig([parseUri(_wg)!], coreVersion: core);
      final c = jsonDecode(p.configJson!) as Map<String, dynamic>;
      expect(peerOf(c).containsKey('allowed_ips'), kept, reason: core);
    }
  });

  test('узел без ключа — с маршрутом в интернет', () {
    final body = {
      'type': 'wireguard',
      'peers': [
        {'address': '192.0.2.1'},
      ],
    };
    expect(nodeHasNoInternetRoute(body, ownRoutes: false), isFalse);
    expect(wireguardAnnouncesDefaultRoute(body), isTrue);
  });
}
