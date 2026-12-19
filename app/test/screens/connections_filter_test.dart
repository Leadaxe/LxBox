import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/connections_screen.dart';
import 'package:lxbox/services/dns_feed.dart';
import 'package:lxbox/vpn/cc_channel.dart';
import 'package:lxbox/vpn/platform_channels.dart';

/// §816 — чипы Connections / DNS на вкладке Conns.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  CcDnsQuery query(String domain, {bool failed = false, String app = 'a.b'}) =>
      CcDnsQuery(
        domain: domain,
        queryType: 1,
        rcode: failed ? -1 : 0,
        failed: failed,
        error: failed ? 'timeout' : '',
        packageName: app,
      );

  group('DnsFeed', () {
    final t0 = DateTime(2026, 12, 19, 12);

    test('same app, name, type and outcome fold into one row', () {
      final feed = DnsFeed()
        ..add([query('x.com'), query('x.com')], t0)
        ..add([query('x.com')], t0.add(const Duration(seconds: 5)))
        ..add([query('x.com', failed: true), query('x.com', app: 'c.d')], t0);
      expect(feed.rows.length, 3);
      final first = feed.rows.first;
      expect(first.count, 3);
      expect(first.lastAt, t0.add(const Duration(seconds: 5)));
    });

    test('a repeat keeps the row, silence past the window drops it', () {
      final feed = DnsFeed()
        ..add([query('old.com'), query('live.com')], t0)
        ..add([query('live.com')], t0.add(const Duration(seconds: 20)));
      feed.prune(
          t0.add(const Duration(seconds: 31)), const Duration(seconds: 30));
      expect(feed.rows.map((r) => r.query.domain), ['live.com']);
    });

    test('over the limit the longest silent row goes first', () {
      final feed = DnsFeed()..add([query('a0.com'), query('a1.com')], t0);
      feed.add([query('a0.com')], t0);
      feed.add([
        for (var i = 2; i <= DnsFeed.maxRows; i++) query('a$i.com'),
      ], t0);
      final names = feed.rows.map((r) => r.query.domain).toSet();
      expect(names.length, DnsFeed.maxRows);
      expect(names.contains('a1.com'), isFalse);
      expect(names.contains('a0.com'), isTrue);
    });
  });

  group('Conns tab', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const methods = MethodChannel(PlatformChannels.methods);
    late List<String> calls;
    // CcChannel — один на процесс и подписывается один раз, поэтому события
    // шлём прямо в канал (и DNS проверяем в одном тесте), а не через MockStreamHandler (живёт один тест).
    void send(String channel, Object event) {
      messenger.handlePlatformMessage(channel,
          const StandardMethodCodec().encodeSuccessEnvelope(event), (_) {});
    }

    setUp(() {
      calls = [];
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call.method);
        return null;
      });
    });

    tearDown(() => messenger.setMockMethodCallHandler(methods, null));

    List<String> dnsCalls() =>
        calls.where((c) => c.endsWith('ScreenDns')).toList();

    Map<String, Object> dnsMap(String domain) => {
          'domain': domain,
          'queryType': 1,
          'rcode': -1,
          'failed': true,
          'error': 'timeout',
          'dnsServer': 'google_udp',
        };

    Finder chip(String id) => find.byKey(ValueKey('conns-filter-$id'));

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: ConnectionsView())));
      await tester.pump();
      send(PlatformChannels.ccConnections, [
        {
          'id': '1',
          'network': 'tcp',
          'domain': 'site.com',
          'destination': 'site.com:443',
          'createdAt': DateTime.now().millisecondsSinceEpoch,
          'closedAt': 0,
        }
      ]);
      await tester.pump();
      await tester.pump();
    }

    testWidgets('opens with connections and no DNS subscription',
        (tester) async {
      await open(tester);
      expect(find.text('site.com:443'), findsOneWidget);
      expect(dnsCalls(), isEmpty);
      await tester.pumpWidget(const SizedBox());
      expect(dnsCalls(), isEmpty);
    });

    testWidgets('DNS joins the list, can be left alone, stops with the chip',
        (tester) async {
      await open(tester);
      await tester.tap(chip('dns'));
      await tester.pump();
      expect(dnsCalls(), ['ccConnectScreenDns']);

      send(PlatformChannels.ccDns, [dnsMap('bad.com'), dnsMap('bad.com')]);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('bad.com'), findsOneWidget);
      expect(find.text('×2'), findsOneWidget);
      expect(find.textContaining('failed: timeout', findRichText: true),
          findsOneWidget);
      expect(find.text('site.com:443'), findsOneWidget);

      // Отрицательный ответ сервера — код вместо адреса, отдельной строкой.
      send(PlatformChannels.ccDns, [
        for (final rcode in [0, 3])
          {...dnsMap('none.com'), 'rcode': rcode, 'failed': false, 'error': ''},
      ]);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('none.com'), findsNWidgets(2));
      expect(find.textContaining('NXDOMAIN · google_udp', findRichText: true),
          findsOneWidget);
      // Счётчик считает только соединения.
      expect(find.text('1 active / 1 total'), findsOneWidget);

      // Тап по строке — карточка запроса.
      await tester.tap(find.text('bad.com'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Copy JSON'), findsOneWidget);
      Navigator.of(tester.element(find.text('Copy JSON'))).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(chip('connections'));
      await tester.pump();
      expect(find.text('site.com:443'), findsNothing);
      expect(find.text('bad.com'), findsOneWidget);

      await tester.tap(chip('dns'));
      await tester.pump();
      expect(dnsCalls(), ['ccConnectScreenDns', 'ccDisconnectScreenDns']);
      expect(find.text('Nothing to show'), findsOneWidget);

      // Прошлые запросы не возвращаются под видом свежих.
      await tester.tap(chip('dns'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('No recent DNS queries'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(dnsCalls().last, 'ccDisconnectScreenDns');
    });

    test('a VPN restart brings the DNS subscription back only while held',
        () async {
      final cc = CcChannel.instance;
      await cc.restartScreenDns();
      expect(dnsCalls(), isEmpty);
      await cc.acquireScreenDns();
      calls.clear();
      await cc.restartScreenDns();
      expect(dnsCalls(), ['ccConnectScreenDns']);
      await cc.releaseScreenDns();
    });
  });
}
