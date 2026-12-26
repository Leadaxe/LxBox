// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/protocol_names.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/home/node_list_presenter.dart' show protoLabel;
import 'package:lxbox/screens/subscriptions_screen/clipboard_analysis.dart';
import 'package:lxbox/screens/subscriptions_screen/widgets/proxy_hint.dart';
import 'package:lxbox/screens/subscriptions_screen/widgets/subscription_entry_tile.dart';
import 'package:lxbox/services/parser/bare_proxy_url.dart';
import 'package:lxbox/services/parser/body_decoder.dart';
import 'package:lxbox/services/parser/parse_all.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/sources.dart';
import 'package:lxbox/widgets/detour_target_picker.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

/// Задача 821 — подписка, которая не загрузилась, а на деле HTTP(S)-прокси.
class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/docs';
}

const _proxy = 'https://alice:p%40ss@proxy.example.com:8443#Office';

SubscriptionServers _sub(String id, String url,
        {String name = '',
        bool enabled = true,
        DateTime? lastUpdated,
        UpdateStatus status = UpdateStatus.failed}) =>
    SubscriptionServers(
      id: id,
      name: name,
      enabled: enabled,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      url: url,
      lastUpdated: lastUpdated,
      lastUpdateStatus: status,
      consecutiveFails: 1,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  group('адрес похож на прокси', () {
    const yes = {
      _proxy: 'proxy-https://alice:p%40ss@proxy.example.com:8443#Office',
      'https://proxy.example.com:8443/#A': 'proxy-https://proxy.example.com:8443#A',
      'https://proxy.example.com:443': 'proxy-https://proxy.example.com:443',
      'https://alice@proxy.example.com': 'proxy-https://alice@proxy.example.com',
      'https://[2001:db8::1]:8443': 'proxy-https://[2001:db8::1]:8443',
      'http://203.0.113.10:3128': 'proxy-http://203.0.113.10:3128',
      'https://a:b@203.0.113.11:443?sni=cdn.example#S':
          'proxy-https://a:b@203.0.113.11:443?sni=cdn.example#S',
      'https://203.0.113.11:443/?sni=': 'proxy-https://203.0.113.11:443',
    };
    yes.forEach((url, link) =>
        test(url, () => expect(proxyLinkOfBareUrl(url), link)));

    for (final url in [
      'https://example.com',
      'https://example.com/',
      'https://[2001:db8::1]',
      'https://example.com:8443/sub/token',
      'https://user:pass@example.com/path',
      'https://example.com:8443?token=abc',
      'https://example.com:8443/?token=abc',
      'https://example.com?sni=cdn.example',
      'https://example.com:8443?sni=a&sni=b',
      'https://example.com:8443?sni=a&padding=true',
      'https://example.com:8443/path?sni=a',
      'http://example.com:8080?sni=a',
      'proxy-https://example.com:8443',
      'file:1234',
    ]) {
      test('$url — нет', () => expect(proxyLinkOfBareUrl(url), isNull));
    }
  });

  test('список и подписка: прокси — серверы, прочие http(s) — нет', () {
    const body = '''
http://203.0.113.10:3128#Plain
https://alice:p%40ss@proxy.example.com:8443
proxy-http://203.0.113.11:8080#Own
https://t.me/example
https://example.com
https://user:pass@tt.example/path
https://user:pass@naive.example:443?padding=true#N
''';
    final nodes = parseAll(decode(body));
    expect([for (final n in nodes) (n.server, n.port)], [
      ('203.0.113.10', 3128),
      ('proxy.example.com', 8443),
      ('203.0.113.11', 8080),
    ]);
    expect([for (final n in nodes) (n as HttpSpec).tls.enabled],
        [false, true, false]);
    expect(nodes.first.tag, 'Plain');
    // Источник узла — ссылка прокси: копия узла останется сервером.
    expect(nodes.first.rawSource, startsWith('proxy-http://'));
  });

  test('список только из обычных http(s), голый и в base64', () {
    const body = 'http://203.0.113.10:3128\nhttps://a:b@203.0.113.11:8443\n';
    for (final text in [body, base64.encode(utf8.encode(body))]) {
      expect([for (final n in parseAll(decode(text))) n.server],
          ['203.0.113.10', '203.0.113.11']);
    }
  });

  group('замена записи', () {
    late Directory tmp;
    late SubscriptionController ctrl;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('proxy_hint');
      Directory('${tmp.path}/support').createSync();
      Directory('${tmp.path}/docs').createSync();
      PathProviderPlatform.instance = _FakePathProvider(tmp.path);
      SettingsStorage.resetCacheForTesting();
      ctrl = SubscriptionController();
    });
    tearDown(() {
      SettingsStorage.resetCacheForTesting();
      tmp.deleteSync(recursive: true);
    });

    Future<void> seed(List<ServerList> lists) async {
      ctrl.debugSetEntries([for (final l in lists) SubscriptionEntry(list: l)]);
      await ctrl.persistSources();
    }

    test('сервер встаёт на место подписки, и на диске тоже', () async {
      await seed([
        _sub('a', 'https://one.example/sub/1'),
        _sub('b', _proxy, enabled: false),
        _sub('c', 'https://two.example/sub/2'),
      ]);
      expect(await ctrl.replaceSubscriptionWithProxy('b'), isTrue);

      final list = ctrl.entries[1].list as UserServer;
      final node = list.nodes.single as HttpSpec;
      expect(ctrl.entries.length, 3);
      expect(list.enabled, isFalse);
      expect(node.tag, 'Office');
      expect((node.server, node.port), ('proxy.example.com', 8443));
      expect((node.username, node.password), ('alice', 'p@ss'));
      expect(node.tls.enabled, isTrue);
      expect(node.tls.insecure, isFalse);

      SettingsStorage.resetCacheForTesting();
      final keys = await SettingsStorage.getSourceKeys();
      expect(keys.indexWhere((k) => k.contains(list.id)), 1);
      expect(keys.length, 3);
    });

    test('имя подписки важнее имени из ссылки, проверка снята по выбору',
        () async {
      await seed([_sub('b', _proxy, name: 'Мой прокси')]);
      expect(
          await ctrl.replaceSubscriptionWithProxy('b', skipCertCheck: true),
          isTrue);
      final node = ctrl.entries.single.list.nodes.single as HttpSpec;
      expect(node.tag, 'Мой прокси');
      expect(node.password, 'p@ss');
      expect(node.tls.insecure, isTrue);
    });

    test('sni переносится в сервер, и вместе со снятой проверкой', () async {
      await seed([_sub('b', 'https://a:b@203.0.113.11:443?sni=cdn.example#S')]);
      expect(
          await ctrl.replaceSubscriptionWithProxy('b', skipCertCheck: true),
          isTrue);
      final node = ctrl.entries.single.list.nodes.single as HttpSpec;
      expect(node.tls.serverName, 'cdn.example');
      expect(node.tls.insecure, isTrue);
      expect(node.tag, 'S');
    });

    test('несколько прокси разом — серверы, повтор схлопнут', () async {
      const text = '# список\nhttp://203.0.113.10:3128#A\r\n\n'
          'https://a:b@203.0.113.11:8443?sni=cdn.example#B\n'
          'http://203.0.113.10:3128#A\n';
      expect(analyzeClipboard(text).type, 'direct');
      expect(analyzeClipboard(text).title, '2 nodes');
      await ctrl.addFromInput(text);
      expect(ctrl.lastError, isNull);
      final list = ctrl.entries.single.list as UserServer;
      expect([for (final n in list.nodes) n.tag], ['A', 'B']);

      // Из хранилища список читается теми же серверами.
      final again = parseAll(decode(list.rawBody));
      expect([for (final n in again) n.server],
          ['203.0.113.10', '203.0.113.11']);
    });

    test('один прокси и смесь с другими строками — прежний путь', () async {
      ctrl.httpClientForTesting =
          MockClient((_) async => http.Response('nope', 404));
      await ctrl.addFromInput('http://203.0.113.10:3128#A\n');
      await ctrl.addFromInput('http://203.0.113.10:3128#A\n'
          'https://one.example/sub/1');
      await ctrl.addFromInput('http://203.0.113.10:3128#A\n'
          'vless://u@h.example:443?security=tls#V');
      expect([for (final e in ctrl.entries) e.list is SubscriptionServers],
          [true, true, true, true, false]);
      expect(ctrl.entries.last.displayName, 'V');
    });

    test('успела загрузиться — остаётся подпиской', () async {
      await seed([_sub('b', _proxy, lastUpdated: DateTime(2026))]);
      expect(await ctrl.replaceSubscriptionWithProxy('b'), isFalse);
      expect(ctrl.entries.single.list, isA<SubscriptionServers>());
    });

    test('загрузка упала на сертификате — запись это помнит', () async {
      fetchBackoffsForTesting = const [Duration.zero, Duration.zero];
      addTearDown(() => fetchBackoffsForTesting = null);
      ctrl.httpClientForTesting = MockClient((_) async =>
          throw const HandshakeException('CERTIFICATE_VERIFY_FAILED: self '
              'signed certificate'));
      await ctrl.addFromInput(_proxy);
      final e = ctrl.entries.single;
      expect(e.certCheckFailed, isTrue);
      expect(e.lastUpdateStatus, UpdateStatus.failed);
      expect(e.proxyLink, isNotNull);

      ctrl.httpClientForTesting =
          MockClient((_) async => http.Response('nope', 407));
      await ctrl.updateAt(0);
      expect(e.certCheckFailed, isFalse);
    });
  });

  Future<int> pumpTile(WidgetTester tester, SubscriptionServers sub) async {
    var taps = 0;
    final entry = SubscriptionEntry(list: sub);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SubscriptionEntryTile(
          entry: entry,
          subController: SubscriptionController()..debugSetEntries([entry]),
          dragIndex: 0,
          onToggle: () {},
          onLaunchUrl: (_) {},
          onLongPress: (_) {},
          onTap: (_) {},
          onAddAsProxy: () => taps++,
        ),
      ),
    ));
    final link = find.byKey(const ValueKey('entry-add-as-proxy'));
    if (link.evaluate().isNotEmpty) await tester.tap(link);
    return taps;
  }

  test('подпись SOCKS — с версией, тип и фильтр прежние', () {
    final nodes = [
      for (final s in ['socks', 'socks5', 'socks4', 'socks4a'])
        parseUri('$s://h.example:1080#$s')!,
    ];
    expect([for (final n in nodes) n.shownProtocol],
        ['socks5', 'socks5', 'socks4', 'socks4a']);
    expect({for (final n in nodes) n.protocol}, {'socks'});
    expect(detourNodeSubline(nodes.last), 'SOCKS4a · h.example:1080');
    // Главный список: по телу из конфига; версии нет — пятая, как берёт ядро.
    for (final (version, label) in [
      (null, 'SOCKS5'),
      ('5', 'SOCKS5'),
      ('4', 'SOCKS4'),
      ('4a', 'SOCKS4a'),
    ]) {
      final shown = shownTypeOfBody('socks', {'version': ?version});
      expect(protoLabel(shown), label);
      expect(protocolCaps(shown), label);
      expect(protocolName(shown), label);
    }
    expect(protoLabel('socks'), 'SOCKS', reason: 'кнопка фильтра');
  });

  test('подпись HTTPS — только у прокси по TLS, тип прежний', () {
    final tls = parseUri('proxy-https://h.example:8443#A')!;
    final plain = parseUri('proxy-http://h.example:8080#B')!;
    final vless = parseUri('vless://u@h.example:443?security=tls#C')!;
    expect([for (final n in [tls, plain, vless]) n.shownProtocol],
        ['https', 'http', 'vless']);
    expect(tls.protocol, 'http');
    expect(detourNodeSubline(tls), 'HTTPS · h.example:8443');
    expect(shownTypeOfBody('http', {'type': 'http', 'tls': {'enabled': true}}),
        'https');
    expect(shownTypeOfBody('http', {'type': 'http', 'tls': {'enabled': false}}),
        'http');
    expect(shownTypeOfBody('http', null), 'http');
  });

  testWidgets('строка сервера: HTTPS server и HTTP server', (tester) async {
    for (final (uri, text) in [
      ('proxy-https://h.example:8443#A', 'HTTPS server'),
      ('proxy-http://h.example:8080#B', 'HTTP server'),
    ]) {
      final entry = SubscriptionEntry(
        list: UserServer(
          id: 'u',
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          rawBody: uri,
          nodes: [parseUri(uri)!],
        ),
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SubscriptionEntryTile(
            entry: entry,
            subController: SubscriptionController()..debugSetEntries([entry]),
            dragIndex: 0,
            onToggle: () {},
            onLaunchUrl: (_) {},
            onLongPress: (_) {},
            onTap: (_) {},
          ),
        ),
      ));
      expect(find.text(text), findsOneWidget);
    }
  });

  testWidgets('подсказка: только у незагрузившейся с адресом прокси',
      (tester) async {
    expect(await pumpTile(tester, _sub('b', _proxy)), 1);
    expect(await pumpTile(tester, _sub('b', 'https://x.example/sub/1')), 0);
    expect(
        await pumpTile(
            tester, _sub('b', _proxy, status: UpdateStatus.inProgress)),
        0);
    expect(
        await pumpTile(
            tester, _sub('b', _proxy, lastUpdated: DateTime(2026))),
        0);
  });

  Future<List<bool?>> openDialog(WidgetTester tester, String url,
      {bool certFailed = false}) async {
    final answers = <bool?>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => answers.add(await showAddAsProxyDialog(
              context,
              link: proxyLinkOfBareUrl(url)!,
              certCheckFailed: certFailed)),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return answers;
  }

  final skip = find.byKey(const ValueKey('add-as-proxy-skip-cert'));
  final failed = find.byKey(const ValueKey('add-as-proxy-cert-failed'));

  testWidgets('окно: проверка сертификата включена, снимает её пользователь',
      (tester) async {
    var answers = await openDialog(tester, _proxy, certFailed: true);
    expect(failed, findsOneWidget);
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(answers, [false]);

    answers = await openDialog(tester, _proxy);
    expect(failed, findsNothing);
    await tester.tap(skip);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(answers, [true]);

    answers = await openDialog(tester, _proxy);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(answers, [null]);
  });

  testWidgets('окно для http:// — без сертификата', (tester) async {
    await openDialog(tester, 'http://203.0.113.10:3128', certFailed: true);
    expect(failed, findsNothing);
    expect(skip, findsNothing);
  });
}
