import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/subscription/sources.dart';
import 'package:lxbox/services/subscription/subscription_identity.dart';
import 'package:lxbox/vpn/platform_channels.dart';

/// Запасная попытка скачать подписку через собственный прокси приложения
/// (режим Proxy). Сеть — живые серверы на loopback, состояние подключения и
/// конфиг ядра — ответы нативного канала, как в приложении.
void main() {
  const channel = MethodChannel(PlatformChannels.methods);
  const body = 'vless://u@h.example:443#A';

  late HttpServer proxy;
  late List<({String uri, String? auth, String? ua, String? hwid})> viaProxy;
  late String status;
  late List<Map<String, Object?>> inbounds;
  var proxyCode = 200;

  Map<String, Object?> mixedIn({String type = 'mixed'}) => {
        'type': type,
        'tag': 'mixed-in',
        'listen': '127.0.0.1',
        'listen_port': proxy.port,
        'users': [
          {'username': 'user', 'password': 'p@s%s:x'}
        ],
      };

  /// Адрес, на котором никто не слушает.
  Future<String> deadUrl({String scheme = 'http'}) async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    return '$scheme://127.0.0.1:$port/sub/token';
  }

  UrlSource src(String url) =>
      UrlSource(url, timeout: const Duration(seconds: 2));

  /// Строки журнала приложения, старые первыми.
  List<String> log() =>
      [for (final e in AppLog.I.entries.reversed) e.message];

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null; // нужна настоящая сеть, не заглушка биндинга
    AppLog.I.resetForTesting();
    fetchBackoffsForTesting = const [Duration.zero, Duration.zero];
    proxyCode = 200;
    viaProxy = [];
    proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    proxy.listen((req) async {
      final auth = req.headers.value('proxy-authorization');
      viaProxy.add((
        uri: '${req.method} ${req.uri}',
        auth: auth == null
            ? null
            : utf8.decode(base64.decode(auth.split(' ').last)),
        ua: req.headers.value('user-agent'),
        hwid: req.headers.value('x-hwid'),
      ));
      req.response
        ..statusCode = proxyCode
        ..headers.set('subscription-userinfo',
            'upload=1; download=2; total=10; expire=1893456000')
        ..write(body);
      await req.response.close();
    });
    status = 'Started';
    inbounds = [mixedIn()];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getVpnStatus' => {'status': status, 'revoked': false},
        'ccGetRunningConfig' => jsonEncode({'inbounds': inbounds}),
        _ => null,
      };
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    fetchBackoffsForTesting = null;
    SubscriptionIdentity.sendHwid = false;
    SubscriptionIdentity.hwid = '';
    await proxy.close(force: true);
  });

  test('direct works: the proxy is not touched, nothing in the log', () async {
    final direct = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => direct.close(force: true));
    direct.listen((req) async {
      req.response.write(body);
      await req.response.close();
    });
    final r = await fetchRaw(src('http://127.0.0.1:${direct.port}/sub'));
    expect(r.body, body);
    expect(viaProxy, isEmpty);
    expect(log(), isEmpty);
  });

  test('direct fails, the proxy delivers: one attempt, same headers, '
      'login and password of the proxy', () async {
    SubscriptionIdentity.sendHwid = true;
    SubscriptionIdentity.hwid = 'hwid-1';
    SubscriptionIdentity.userAgentOverride = 'UA/1';
    addTearDown(() => SubscriptionIdentity.userAgentOverride = '');
    final url = await deadUrl();
    final r = await fetchRaw(src(url));
    expect(r.body, body);
    // Остаток трафика и срок — как при прямом скачивании.
    expect(r.meta?.downloadBytes, 2);
    expect(r.meta?.totalBytes, 10);
    expect(r.meta?.expireTimestamp, 1893456000);
    expect(viaProxy, [
      (uri: 'GET $url', auth: 'user:p@s%s:x', ua: 'UA/1', hwid: 'hwid-1')
    ]);
    final lines = log();
    expect(lines, hasLength(2));
    expect(lines.first, startsWith('Direct fetch failed for http://127.0.0.1/***: '));
    expect(lines.first,
        endsWith(" — trying through the app's own proxy (127.0.0.1:${proxy.port})"));
    expect(lines.last,
        "Fetch through the app's own proxy succeeded for http://127.0.0.1/***");
    expect(lines.join(), isNot(contains('token')));
  });

  test('a direct attempt that hangs until the timeout also falls back',
      () async {
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(silent.close);
    final held = <Socket>[];
    silent.listen(held.add);
    addTearDown(() {
      for (final s in held) {
        s.destroy();
      }
    });
    final r = await fetchRaw(UrlSource('http://127.0.0.1:${silent.port}/sub',
        timeout: const Duration(milliseconds: 300)));
    expect(r.body, body);
    expect(viaProxy, hasLength(1));
  });

  test('both fail: the direct error comes out, the log has both', () async {
    proxyCode = 502;
    await expectLater(fetchRaw(src(await deadUrl())),
        throwsA(isA<SocketException>()));
    expect(viaProxy, hasLength(1));
    final lines = log();
    expect(lines, hasLength(2));
    expect(lines.first, startsWith('Direct fetch failed for '));
    expect(
        lines.last,
        "Fetch through the app's own proxy failed for "
        'http://127.0.0.1/***: HttpException: HTTP 502');
  });

  test('https goes through the proxy as CONNECT to the subscription host',
      () async {
    final raw = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(raw.close);
    final head = Completer<String>();
    raw.listen((s) => s.listen((d) {
          if (!head.isCompleted) head.complete(latin1.decode(d));
          s.destroy(); // туннель не поднимаем: важен сам запрос
        }, onError: (_) {}));
    inbounds = [
      {...mixedIn(), 'listen_port': raw.port}
    ];
    final url = await deadUrl(scheme: 'https');
    await expectLater(fetchRaw(src(url)), throwsA(isA<SocketException>()));
    final h = await head.future;
    expect(h, startsWith('CONNECT 127.0.0.1:${Uri.parse(url).port} '));
    expect(h.toLowerCase(), contains('proxy-authorization: basic '));
    expect(h, isNot(contains('/sub/token')));
  });

  test('no fallback: disconnected, a tunnel mode, a SOCKS-only proxy',
      () async {
    Future<void> directOnly(String why) async {
      await expectLater(fetchRaw(src(await deadUrl())),
          throwsA(isA<SocketException>()), reason: why);
      expect(viaProxy, isEmpty, reason: why);
      expect(log(), isEmpty, reason: why);
    }

    status = 'Stopped';
    await directOnly('disconnected');
    status = 'Starting';
    await directOnly('connecting');
    status = 'Started';
    inbounds = [
      {'type': 'tun', 'tag': 'tun-in'}
    ];
    await directOnly('VPN');
    inbounds = [
      {'type': 'tun', 'tag': 'tun-in'},
      mixedIn()
    ];
    await directOnly('VPN + Proxy');
    inbounds = [mixedIn(type: 'socks')];
    await directOnly('SOCKS only');
  });

  test('an HTTP answer means the direct path works: no fallback', () async {
    var code = 404;
    final direct = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => direct.close(force: true));
    var asked = 0;
    direct.listen((req) async {
      asked++;
      req.response.statusCode = code;
      if (code == 302) {
        req.response.headers.set('location', '${req.uri}');
      }
      await req.response.close();
    });
    final url = 'http://127.0.0.1:${direct.port}/sub';
    await expectLater(fetchRaw(src(url)), throwsA(isA<HttpException>()));
    expect(asked, 1);
    code = 503;
    await expectLater(fetchRaw(src(url)), throwsA(isA<HttpException>()));
    expect(asked, 4);
    code = 302; // петля перенаправлений — тоже ответ сервера
    await expectLater(fetchRaw(src(url)), throwsA(anything));
    expect(viaProxy, isEmpty);
    expect(log(), isEmpty);
  });
}
