import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/http_reply.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/widgets/http_reply_view.dart';

// §769 — ответ сервера в диагностике: правило «бинарное», путь запроса,
// сам запрос (редиректы не следуют, обрезка тела), вид блока.
void main() {
  group('binary rule', () {
    test('text types with UTF-8 body are text', () {
      expect(isBinaryBody('text/plain; charset=utf-8', 'ip=1.2.3.4'.codeUnits),
          isFalse);
      expect(isBinaryBody('application/json', '{"a":1}'.codeUnits), isFalse);
      expect(isBinaryBody('', 'hello'.codeUnits), isFalse);
    });
    test('non-text type, NUL or broken UTF-8 is binary', () {
      expect(isBinaryBody('image/png', 'x'.codeUnits), isTrue);
      expect(isBinaryBody('text/plain', [104, 0, 105]), isTrue);
      expect(isBinaryBody('text/plain', [0xff, 0xfe, 0x41]), isTrue);
      expect(isBinaryText('application/octet-stream', 'abc'), isTrue);
      expect(isBinaryText('text/html', 'a�b'), isTrue);
      expect(isBinaryText('text/html', '<p>ok</p>'), isFalse);
    });
  });

  group('route', () {
    const own = 'com.leadaxe.lxbox';
    ReplyRoute r(String mode, {String proto = 'mixed', TunAppsConfig? apps}) =>
        replyRouteFor(
          mode: const VpnModeConfig.defaults()
              .copyWith(mode: mode, proxyProtocol: proto),
          tunApps: apps ?? const TunAppsConfig(mode: 'off', packages: []),
          ownPackage: own,
        );
    test('tun modes go through the tunnel', () {
      expect(r('vpn'), ReplyRoute.tunnel);
      expect(r('vpn_proxy'), ReplyRoute.tunnel);
      expect(r('vpn', apps: const TunAppsConfig(mode: 'allow', packages: [])),
          ReplyRoute.tunnel);
    });
    test('deny list with L×Box goes around', () {
      expect(
          r('vpn',
              apps: const TunAppsConfig(mode: 'deny', packages: [own])),
          ReplyRoute.bypass);
    });
    test('proxy mode: local proxy unless SOCKS only', () {
      expect(r('proxy'), ReplyRoute.localProxy);
      expect(r('proxy', proto: 'http'), ReplyRoute.localProxy);
      expect(r('proxy', proto: 'socks'), ReplyRoute.socksOnly);
    });
  });

  group('fetch', () {
    late HttpServer server;
    setUp(() async {
      // Тестовый биндинг подменяет HttpClient заглушкой с 400 — здесь нужен
      // настоящий обмен с локальным сервером.
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final res = req.response;
        switch (req.uri.path) {
          case '/redirect':
            res.statusCode = 302;
            res.headers.set('Location', '/target');
          case '/big':
            res.headers.contentType = ContentType.text;
            res.write('a' * (HttpReplyFetch.maxBytes + 100));
          default:
            res.headers.set('X-Test', 'yes');
            res.headers.contentType = ContentType.text;
            res.write('hello');
        }
        await res.close();
      });
    });
    tearDown(() => server.close(force: true));

    String url(String p) => 'http://127.0.0.1:${server.port}$p';

    test('status, headers and body', () async {
      final r = (await HttpReplyFetch().run(url('/')))!;
      expect(r.ok, isTrue);
      expect(r.status, 200);
      expect(r.headers, contains(('x-test', 'yes')));
      expect(r.body, 'hello');
      expect(r.binary, isFalse);
    });
    test('redirect is not followed', () async {
      final r = (await HttpReplyFetch().run(url('/redirect')))!;
      expect(r.status, 302);
      expect(r.headers, contains(('location', '/target')));
    });
    test('body is cut at the limit', () async {
      final r = (await HttpReplyFetch().run(url('/big')))!;
      expect(r.truncated, isTrue);
      expect(r.bodyBytes, HttpReplyFetch.maxBytes);
    });
    test('connection error is a result with error text', () async {
      final port = server.port;
      await server.close(force: true);
      final r = (await HttpReplyFetch().run('http://127.0.0.1:$port/'))!;
      expect(r.ok, isFalse);
      expect(r.error, isNotEmpty);
    });
  });

  testWidgets('binary body is not drawn, headers collapsed until tapped',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: HttpReplyView(
          reply: HttpReply(
            status: 200,
            headers: [('content-type', 'image/png'), ('server', 'x')],
            contentType: 'image/png',
            bodyBytes: 1234,
            binary: true,
          ),
        ),
      ),
    ));
    expect(find.text('Headers (2)'), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-headers')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('reply-headers-toggle')));
    await tester.pump();
    expect(find.byKey(const ValueKey('reply-headers')), findsOneWidget);
    expect(find.textContaining('server: x'), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-binary')), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-body')), findsNothing);
  });

  testWidgets('node reply without headers shows Content-Type line',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: HttpReplyView(
          reply: HttpReply(
            status: 200,
            contentType: 'text/plain',
            body: 'ip=1.2.3.4',
          ),
        ),
      ),
    ));
    expect(find.text('Content-Type: text/plain'), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-headers-toggle')), findsNothing);
    expect(find.text('ip=1.2.3.4'), findsOneWidget);
  });
}
