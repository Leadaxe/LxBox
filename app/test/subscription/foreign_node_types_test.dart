import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/node_warning.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/contract/registry.dart';
import 'package:lxbox/services/lx_backup.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';

import '../parser/engine_test_setup.dart';

/// Задача 824 — подписка приносит только типы, у которых в `sources` реестра
/// есть `singbox`; свой сервер — как раньше.
void main() {
  setUpAll(loadEngineSections);

  const chain = {
    'type': 'chain',
    'tag': 'hop',
    'outbounds': ['a', 'b'],
    'rewrite': {
      'b': {'server': 'c.example.com'},
    },
  };
  const server = {
    'type': 'socks',
    'tag': 'a',
    'server': 'a.example.com',
    'server_port': 1080,
  };
  const unknown = {'type': 'no-such-type', 'tag': 'hop'};

  (List<String>, List<(String, Object?)>) parse(Object? doc,
      {bool own = false}) {
    final dropped = <NodeWarning>[];
    final nodes = parseAll(decode(jsonEncode(doc)), dropped: dropped, own: own);
    return (
      [for (final NodeSpec n in nodes) n.protocol],
      [
        for (final w in dropped.whereType<RegistryWarning>())
          (w.code, w.params['scheme']),
      ],
    );
  }

  Map<String, dynamic> doc(Object node) => {
        'outbounds': [server, node],
      };

  test('a chain from a subscription is dropped like an unknown type', () {
    expect(parse(doc(chain)).$1, ['socks']);
    expect(parse(doc(chain)).$2, [('protocol_unsupported', 'chain')]);
    expect(parse(doc(unknown)).$2, [('protocol_unsupported', 'no-such-type')]);
    expect(parse([chain]).$1, isEmpty);
  });

  test('an own chain is accepted as before', () {
    expect(parse(doc(chain), own: true).$1, ['socks', 'chain']);
    expect(FolderMember(raw: jsonEncode(chain)).node!.protocol, 'chain');
  });

  test('settings copy: a chain is dropped only from a subscription node', () {
    LxBackupFile read(String? subUrl) => parseLxBackup(jsonEncode({
          'lx_backup': 2,
          'exported_by': {'app': 'launcher', 'version': 'test'},
          'exported_at': '2026-12-30T00:00:00Z',
          'sources': [
            for (final b in [server, chain])
              {
                'kind': 'server',
                'id': b['tag'],
                'tag': b['tag'],
                'enabled': true,
                'body': {...b}..remove('tag'),
                'origin': {
                  'kind': 'singbox',
                  'raw': jsonEncode(b),
                  'sub_url': ?subUrl,
                },
              },
          ],
        }));
    final foreign = read('https://example.com/sub');
    expect([for (final s in foreign.servers) s.name], ['a']);
    expect([for (final w in foreign.warnings) (w.code, w.kind)],
        contains((kWarnSourceKindUnsupported, 'chain')));
    expect([for (final s in read(null).servers) s.name], ['a', 'hop']);
  });

  test('every registry type with the singbox source is still accepted', () {
    final accepted = <String>{};
    final refused = <String>{};
    for (final f in Directory('assets/contract/registry/protocols')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))) {
      final p = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      if (p['kind'] == 'group') continue;
      final type = p['singbox_type'] as String;
      final has = (p['sources'] as List? ?? const []).contains('singbox');
      expect(ContractRegistry.I.acceptsSingboxNode(type), has, reason: type);
      (has ? accepted : refused).add(type);
    }
    expect(accepted, containsAll(['openvpn-client', 'openconnect',
        'masque-client', 'wireguard', 'tailscale', 'masque', 'trusttunnel']));
    expect(refused, {'chain'});
  });
}
