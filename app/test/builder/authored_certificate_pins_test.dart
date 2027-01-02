import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/codec/source_record.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/builder/build_config.dart';
import 'package:lxbox/services/lx_backup.dart';

import '../parser/engine_test_setup.dart';

// Контракт 1.1.309: ядро с rc.19 отвергает весь конфиг из-за отпечатка
// сертификата у naive и отпечатка рядом с самим сертификатом. Узел, который
// человек вписал и сохранил раньше, обязан доехать без отпечатка сам.

const _pin = 'MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE=';
const _pins = ['certificate_sha256', 'certificate_public_key_sha256'];

Map<String, Object?> _body(String type, String pin) => {
      'type': type,
      'tag': '$type-$pin',
      'server': 'example.com',
      'server_port': 443,
      if (type == 'naive') 'username': 'u',
      'password': 'p',
      'tls': {
        'enabled': true,
        'server_name': 'example.com',
        if (type != 'naive') 'certificate_path': '/ca.pem',
        pin: [_pin],
      },
    };

final _raws = [
  for (final type in ['naive', 'trojan'])
    for (final pin in _pins) jsonEncode(_body(type, pin)),
];

Map<String, dynamic> _server(int i) => {
      'kind': 'server',
      'id': 's$i',
      'enabled': true,
      'origin': {'kind': 'singbox', 'raw': _raws[i]},
    };

Future<void> _expectClean(List<ServerList> lists, String where) async {
  final r = await buildConfig(
    lists: lists,
    template: WizardTemplate(
      groupTemplates: GroupTemplates(),
      vars: const [],
      varSections: const [],
      config: {
        'outbounds': [
          {'tag': 'direct-out', 'type': 'direct'},
        ],
        'route': {'rules': <dynamic>[]},
      },
      selectableRules: const [],
      dnsOptions: const {},
      pingOptions: const {},
      speedTestOptions: const {},
    ),
    settings: const BuildSettings(coreVersion: '1.15.0-lx.1-rc.19'),
  );
  final nodes = [
    for (final o in r.config['outbounds'] as List)
      if (o is Map && o['tls'] is Map) o,
  ];
  expect(nodes, hasLength(_raws.length), reason: where);
  for (final n in nodes) {
    final tls = n['tls'] as Map;
    expect(tls.keys.toSet().intersection(_pins.toSet()), isEmpty,
        reason: '$where: ${n['tag']}');
    if (n['type'] != 'naive') expect(tls['certificate_path'], '/ca.pem');
  }
}

void main() {
  setUp(() async {
    unloadEngineSections();
    await loadEngineSections();
  });

  test('сохранённый сервер и член папки', () async {
    final servers = [
      for (var i = 0; i < _raws.length; i++)
        sourceFromRecord(_server(i)).value!,
    ];
    await _expectClean(servers, 'серверы');
    final folder = FolderServers(
      id: 'f',
      name: 'F',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      members: [for (final raw in _raws) FolderMember(raw: raw)],
    );
    // Как с диска: запись и обратно.
    await _expectClean([
      sourceFromRecord(
              jsonDecode(jsonEncode(sourceToRecord(folder))) as Map<String, dynamic>)
          .value!,
    ], 'папка');
  });

  test('после восстановления из бэкапа', () async {
    final file = parseLxBackup(jsonEncode({
      'lx_backup': 4,
      'sources': [
        for (final raw in _raws)
          {
            'kind': 'server',
            'tag': (jsonDecode(raw) as Map)['tag'],
            'enabled': true,
            'body': jsonDecode(raw),
          },
      ],
    }));
    final merged =
        mergeBackupServers(const [], file.servers, folders: file.folders);
    await _expectClean(merged.lists, 'бэкап');
  });
}
