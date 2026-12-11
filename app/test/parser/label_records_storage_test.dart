// ignore_for_file: depend_on_referenced_packages

// Контракт 1.1.211 (MAPPER_ENGINE §2.2) — отчёт, вставленный в Add server
// или в правку источника, хранится ссылками своих записей: почты и
// Application id в хранилище нет.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/parser/source_classify.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/http_cache.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../contract_paths.dart';
import 'engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

String _body(String name) => File('$kVendorRoot/corpus/body/adguard/$name.body')
    .readAsLinesSync()
    .skipWhile((l) => l.trimLeft().startsWith('#'))
    .join('\n');

void _noPrivate(String stored) {
  expect(stored, isNot(contains('someone')));
  expect(stored, isNot(contains('0000000000000099')));
  expect(stored, isNot(contains('Tokens')));
  for (final l in stored.split('\n')) {
    expect(l, startsWith('tt://'));
  }
}

void main() {
  late Directory tempDir;

  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('label_records_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // Файлы кэша могут быть ещё открыты.
    }
  });

  test('один отчёт → сервер, источник — ссылка', () async {
    final c = SubscriptionController();
    await c.addFromInput(_body('report_basic'));
    expect(c.lastError, isNull);
    final us = c.entries.single.list as UserServer;
    _noPrivate(us.rawBody);
    expect(us.nodes.single.label, '🇬🇧 Лондон');
  });

  test('имя без флага: источник остаётся ссылкой', () async {
    final c = SubscriptionController();
    final t = _body('report_basic')
        .split('\n')
        .where((l) => !l.startsWith('Location ID'))
        .join('\n');
    await c.addFromInput(t);
    final us = c.entries.single.list as UserServer;
    expect(us.nodes, hasLength(1));
    _noPrivate(us.rawBody);
  });

  test('два отчёта → файловая подписка, тело — ссылки', () async {
    final c = SubscriptionController();
    await c.addFromInput(_body('report_two_in_one_paste'));
    expect(c.lastError, isNull);
    final sub = c.entries.single.list as SubscriptionServers;
    expect(sub.nodes, hasLength(2));
    _noPrivate((await HttpCache.loadBody(sub.url))!);
  });

  test('правка источника: элемент — ссылка', () {
    final c = classifySource(_body('report_basic'));
    _noPrivate(c.items.single.text);
  });

  test('отчёт без подключения — отказ, ничего не записано', () async {
    final c = SubscriptionController();
    await c.addFromInput(_body('report_not_connected'));
    expect(c.lastError, isNotNull);
    expect(c.entries, isEmpty);
  });
}
