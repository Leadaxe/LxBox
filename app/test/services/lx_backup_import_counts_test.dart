import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/lx_backup_import.dart';
import 'package:lxbox/services/template_loader.dart';

import '../contract_paths.dart';
import '../parser/engine_test_setup.dart';
import '../storage_migration/golden_harness.dart';

/// 641 — счётчики итога импорта по видам: серверы, папки и подписки — не
/// «настройки».
void main() {
  setUpAll(loadEngineSections);

  late StorageSandbox box;
  setUp(() async {
    box = await StorageSandbox.create();
    await TemplateLoader.load();
  });
  tearDown(() => box.dispose());

  const service = LxBackupImportService();
  Future<LxImportResult> import(String raw) async =>
      service.apply(await service.prepare(raw));

  test('три сервера, один в папке — 3 сервера, 1 папка, 0 настроек; повтор — '
      'ничего', () async {
    final raw = File('$kVendorRoot/corpus/backup/'
            'v10_folder_targets_names.pre.backup.json')
        .readAsStringSync();
    final first = await import(raw);
    expect(first.appliedServers, 3);
    expect(first.appliedFolders, 1);
    expect(first.appliedSubscriptions, 0);
    expect(first.appliedSettings, 0);

    final again = await import(raw);
    expect(again.appliedServers, 0);
    expect(again.appliedFolders, 0);
    expect(again.appliedSettings, 0);
  });

  test('подписка, группа в папке и переменная — каждая в своём счётчике',
      () async {
    final r = await import(jsonEncode({
      'lx_backup': 2,
      'exported_by': {'app': 'launcher', 'version': 't', 'platform': 'test'},
      'exported_at': '2026-12-19T00:00:00Z',
      'vars': {'log_level': 'info'},
      'sources': [
        {
          'kind': 'subscription',
          'id': 'sub-1',
          'url': 'https://example.com/sub',
          'name': 'S',
          'enabled': true,
        },
        {
          'kind': 'folder',
          'id': 'f-1',
          'name': 'F',
          'enabled': true,
          'nodes': [
            {
              'kind': 'server',
              'tag': 'A',
              'enabled': true,
              'body': {
                'type': 'trojan',
                'server': 'a.example',
                'server_port': 443,
                'password': 'p',
              },
            },
            {
              'kind': 'auto',
              'tag': 'Best',
              'enabled': true,
              'group': {
                'group_type': 'urltest',
                'members': [
                  {'folder_id': 'f-1', 'tag': 'A'},
                ],
              },
            },
          ],
        },
      ],
    }));
    expect(r.appliedSubscriptions, 1);
    expect(r.appliedServers, 1);
    expect(r.appliedFolders, 1);
    expect(r.appliedGroups, 1);
    expect(r.appliedSettings, 1);
  });
}
