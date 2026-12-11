// ignore_for_file: depend_on_referenced_packages

// Контракт 1.1.211 (MAPPER_ENGINE §2.2) — отчёт, вставленный в Add server
// или в правку источника, хранится ссылками своих записей: почты и
// Application id в хранилище нет.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/ui_msg.dart';
import 'package:lxbox/screens/subscriptions_screen/clipboard_analysis.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/source_classify.dart';
import 'package:lxbox/services/settings_storage.dart';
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

  test('отчёт без строк-заголовков (1.1.214) → сервер', () async {
    final c = SubscriptionController();
    await c.addFromInput(_body('report_no_headers'));
    expect(c.lastError, isNull);
    _noPrivate((c.entries.single.list as UserServer).rawBody);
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

  test('два отчёта → свой сервер из двух ссылок, имя — первого узла',
      () async {
    final c = SubscriptionController();
    await c.addFromInput(_body('report_two_in_one_paste'));
    expect(c.lastError, isNull);
    final e = c.entries.single;
    final us = e.list as UserServer;
    expect(us.nodes.map((n) => n.label), ['🇬🇧 Лондон', '🇮🇹 Милан']);
    expect(us.rawBody.split('\n'), hasLength(2));
    _noPrivate(us.rawBody);
    expect(e.displayName, '🇬🇧 Лондон');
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
    // Вставлен текст, а не JSON: заголовок отказа общий.
    final err = c.lastError! as ParseInputRejectedMsg;
    expect(err.key, ErrKey.noServersFoundInInput);
    // 1.1.214 — фраза отказа — текст кода из реестра.
    expect(err.render(), startsWith('AdGuard VPN was not connected'));
  });

  group('несколько ссылок одной вставкой — одна запись', () {
    const v1 = 'vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443'
        '?security=none#A';
    const v2 = 'vless://11111111-1111-1111-1111-111111111111@1.2.3.5:443'
        '?security=none#B';
    List<String> tt() =>
        (decode(_body('report_two_in_one_paste')) as UriLines).lines;

    Future<UserServer> add(String text) async {
      final c = SubscriptionController();
      await c.addFromInput(text);
      expect(c.lastError, isNull);
      return c.entries.single.list as UserServer;
    }

    test('две tt://', () async {
      final us = await add(tt().join('\n'));
      expect(us.nodes.map((n) => n.label), ['🇬🇧 Лондон', '🇮🇹 Милан']);
    });

    test('две vless:// — значок у каждого узла', () async {
      final us = await add('$v1\n$v2');
      expect(us.nodes.map((n) => n.label), ['⚡ A', '⚡ B']);
      final again = await add(us.rawBody);
      expect(again.nodes.map((n) => n.label), ['⚡ A', '⚡ B']);
    });

    test('vless + tt вперемешку', () async {
      final us = await add('$v1\n${tt().first}\n$v2');
      expect(us.nodes.map((n) => n.protocol),
          ['vless', 'trusttunnel', 'vless']);
    });

    test('одна ссылка — как прежде', () async {
      final us = await add(v1);
      expect(us.nodes, hasLength(1));
      expect(us.rawBody, startsWith('vless://'));
      expect(us.rawBody, isNot(contains('\n')));
    });
  });

  group('превью кнопки буфера', () {
    test('отчёт — как ссылка tt://, с именем и адресом', () {
      final a = analyzeClipboard(_body('report_basic'));
      expect(a.type, 'direct');
      expect(a.title, 'TT link');
      expect(a.subtitle, '🇬🇧 Лондон\n203.0.113.10:443');
      expect(a.dropped, isEmpty);
    });

    test('два отчёта — × 2', () {
      final a = analyzeClipboard(_body('report_two_in_one_paste'));
      expect(a.subtitle, endsWith(' × 2'));
    });

    test('отчёт без подключения — узнан, отказ в отбраковках', () {
      final a = analyzeClipboard(_body('report_not_connected'));
      expect(a.type, 'direct');
      expect(a.dropped, hasLength(1));
    });

    test('объект подписки TrustTunnel — как ссылка tt://', () {
      final a = analyzeClipboard('{"version":1,"hostname":"vpn.example.com",'
          '"address":"1.2.3.4:443","username":"alice","password":"s3cr3t",'
          '"name":"Example VPN"}');
      expect(a.type, 'direct');
      expect(a.title, 'TT link');
      expect(a.subtitle, 'Example VPN\n1.2.3.4:443');
    });
  });
}
