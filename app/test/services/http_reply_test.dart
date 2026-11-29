import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/connection_test.dart';
import 'package:lxbox/services/diagnostics/http_reply.dart';
import 'package:lxbox/vpn/cc_channel.dart';
import 'package:lxbox/widgets/http_reply_view.dart';

// §769 — ответ сервера в диагностике: правило «бинарное», ответ из ядра
// (запрос через узел и тест соединения), вид блока.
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

  group('from core', () {
    test('connection test reply: body bytes decoded, headers kept', () {
      final r = HttpReply.fromConnectionTest(TestResult(
        httpStatus: 302,
        contentType: 'text/html',
        body: Uint8List.fromList(utf8.encode('moved')),
        headers: const [('Location', '/target'), ('Server', 'x')],
        headersTruncated: true,
        elapsedMs: 12,
      ))!;
      expect(r.status, 302);
      expect(r.body, 'moved');
      expect(r.bodyBytes, 5);
      expect(r.binary, isFalse);
      expect(r.headers, contains(('Location', '/target')));
      expect(r.headersTruncated, isTrue);
    });
    test('connection test without an HTTP exchange gives no reply', () {
      expect(HttpReply.fromConnectionTest(const TestResult()), isNull);
      expect(
          HttpReply.fromConnectionTest(
              const TestResult(httpStatus: 200, error: 'busy')),
          isNull);
    });
    test('cut body: split multibyte tail does not make it binary', () {
      final bytes = utf8.encode('привет');
      final r = HttpReply.fromConnectionTest(TestResult(
        httpStatus: 200,
        contentType: 'text/plain',
        body: Uint8List.fromList(bytes.sublist(0, bytes.length - 1)),
        truncated: true,
      ))!;
      expect(r.binary, isFalse);
    });
    test('history copy drops body and headers', () {
      final t = TestResult(
        httpStatus: 200,
        body: Uint8List.fromList([1, 2]),
        headers: const [('A', 'b')],
      ).withoutReply();
      expect(t.body, isNull);
      expect(t.headers, isEmpty);
      expect(t.httpStatus, 200);
    });
    test('node reply carries headers and the redirect chain', () {
      final r = HttpReply.fromGetUrl(CcGetUrlResult.fromMap({
        'status': 200,
        'content': 'ok',
        'contentType': 'text/plain',
        'elapsedMs': 5,
        'error': '',
        'headers': [
          ['Server', 'cloudflare'],
          ['Set-Cookie', 'a=1'],
          ['Set-Cookie', 'b=2'],
        ],
        'redirects': [
          {
            'link': 'http://a/',
            'status': 301,
            'location': 'https://a/',
            'headers': [
              ['Location', 'https://a/'],
            ],
          },
        ],
      }));
      expect(r.headers, hasLength(3));
      expect(r.redirects.single.status, 301);
      expect(r.redirects.single.location, 'https://a/');
      expect(r.redirects.single.headers, [('Location', 'https://a/')]);
    });
    test('node reply from a native side without headers keeps null', () {
      final r = HttpReply.fromGetUrl(CcGetUrlResult.fromMap(
          {'status': 200, 'content': '', 'error': ''}));
      expect(r.headers, isNull);
      expect(r.redirects, isEmpty);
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
    expect(find.text('Headers (2) · HTTP 200'), findsOneWidget);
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

  testWidgets('redirect chain collapsed until tapped; cut headers noted',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: HttpReplyView(
          reply: HttpReply(
            status: 200,
            headers: [('Server', 'x')],
            headersTruncated: true,
            redirects: [
              CcRedirectHop(
                  link: 'http://a/', status: 301, location: 'https://a/'),
            ],
            body: 'ok',
          ),
        ),
      ),
    ));
    expect(find.text('Redirects (1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-redirects')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('reply-redirects-toggle')));
    await tester.pump();
    expect(find.byKey(const ValueKey('reply-redirects')), findsOneWidget);
    expect(find.textContaining('301 http://a/'), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-headers-truncated')),
        findsOneWidget);
  });

  testWidgets('URL Check: body collapsed behind a size row', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: HttpReplyView(
          collapseBody: true,
          reply: HttpReply(status: 200, body: 'hello', bodyBytes: 5),
        ),
      ),
    ));
    expect(find.byKey(const ValueKey('reply-body')), findsNothing);
    expect(find.textContaining('Body ·'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reply-body-toggle')));
    await tester.pump();
    expect(find.text('hello'), findsOneWidget);
  });

  testWidgets('URL Check: empty body is one line without a toggle',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: HttpReplyView(
          collapseBody: true,
          reply: HttpReply(status: 204),
        ),
      ),
    ));
    expect(find.byKey(const ValueKey('reply-body-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-body-toggle')), findsNothing);
  });
}
