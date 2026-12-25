// 802 — своя модель: «соединения не было» и «модель не ответила» — разные
// отказы, и у первого есть путь, которым шёл запрос.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/ai_chat/ai_level.dart';
import 'package:lxbox/services/ai_chat/model_path.dart';
import 'package:lxbox/services/usage_stats/usage_sender.dart' show UsagePath;
import 'package:lxbox/services/ai_chat/own_model.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/cc_channel.dart';
import 'package:lxbox/vpn/platform_channels.dart';

import '../../storage_migration/golden_harness.dart';

AiProvider _at(String url) => AiProvider(
      id: 'x',
      name: 'X',
      baseUrl: url,
      groups: const {AiLevel.low: ['m']},
      keyPage: '',
      limitsPage: '',
      keySteps: () => const [],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('было ли соединение', () {
    // Настоящий сокет: у обрывов до и после соединения вид ошибки бывает один.
    late int looked;
    late AiModelCaller caller;
    setUp(() {
      HttpOverrides.global = null;
      looked = 0;
      caller = AiModelCaller(
        retryDelays: const [Duration(milliseconds: 1), Duration(milliseconds: 1)],
        findPath: (_, _) async {
          looked++;
          return const AiModelPath(AiPathKind.vpnOff);
        },
      );
    });

    Future<Map<String, Object?>> ask(String url, {int ms = 3000}) => caller.ask(
        AiOwnModel(provider: _at(url), key: 'k' * 20),
        {'id': '1', 'path': 'chat', 'timeout_ms': ms, 'body': <String, Object?>{}});

    test('никто не слушает', () async {
      final s = await ServerSocket.bind('127.0.0.1', 0);
      final port = s.port;
      await s.close();
      expect((await ask('http://127.0.0.1:$port'))['status'], 0);
      expect(caller.lostPath, isNotNull);
      // Путь — от первого обрыва, повторы его не спрашивают заново.
      expect(looked, 1);
    });

    test('рвётся TLS', () async {
      final s = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(s.close);
      s.listen((c) => c
        ..write('not tls')
        ..close().ignore());
      expect((await ask('https://127.0.0.1:${s.port}'))['status'], 0);
      expect(caller.lostPath, isNotNull);
    });

    test('соединение не устанавливается до срока', () async {
      final s = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(s.close);
      s.listen((_) {}); // принимает и молчит: TLS не начнётся
      expect((await ask('https://127.0.0.1:${s.port}', ms: 1000))['status'], 0);
      expect(caller.lostPath, isNotNull);
    });

    test('соединились, а ответа нет или его оборвали — дело не в связи',
        () async {
      for (final cut in [false, true]) {
        final s = await ServerSocket.bind('127.0.0.1', 0);
        addTearDown(s.close);
        s.listen((c) => c.listen((_) {
              if (cut) c.destroy();
            }, onError: (_) {}));
        expect((await ask('http://127.0.0.1:${s.port}', ms: 1000))['status'], 0);
        expect(caller.lostPath, isNull, reason: 'cut $cut');
      }
      expect(looked, 0);
    });

    test('ответ поставщика, и с ошибкой, снимает прежний обрыв', () async {
      final free = await ServerSocket.bind('127.0.0.1', 0);
      final port = free.port;
      await free.close();
      await ask('http://127.0.0.1:$port');
      expect(caller.lostPath, isNotNull);

      final s = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => s.close(force: true));
      String? auth, body;
      s.listen((r) async {
        auth = r.headers.value('authorization');
        body = await r.map(String.fromCharCodes).join();
        r.response
          ..statusCode = 503
          ..write('{"error":"busy"}');
        await r.response.close();
      });
      final r = await ask('http://127.0.0.1:${s.port}');
      expect([r['status'], r['body']], [503, {'error': 'busy'}]);
      expect([auth, body], ['Bearer ${'k' * 20}', '{"model":"m"}']);
      expect(caller.lostPath, isNull);
    });
  });

  group('каким путём', () {
    const methods = MethodChannel('com.leadaxe.lxbox/methods');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late StorageSandbox box;
    late Object? Function() check;
    late String vpn;
    late List<Object?> asked;

    setUp(() async {
      box = await StorageSandbox.create();
      vpn = 'Started';
      asked = [];
      check = () => null;
      messenger.setMockMethodCallHandler(methods, (call) async {
        if (call.method == 'getVpnStatus') return {'status': vpn};
        if (call.method == 'assistantCheckUrl') {
          asked.add(call.arguments);
          return check();
        }
        return null;
      });
      await SettingsStorage.setDirections(const [
        Direction(tag: 'vpn-1', label: 'Main'),
        Direction(tag: 'vpn-4', label: 'AI NL'),
      ]);
    });
    tearDown(() async {
      messenger.setMockMethodCallHandler(methods, null);
      await box.dispose();
    });

    Map<String, Object?> route(
            {String direction = '',
            String exit = '',
            bool direct = false,
            bool blocked = false,
            List<String> findings = const []}) =>
        {
          'outcome': 'failed',
          'route': {
            'direction': direction,
            'exit': exit,
            'direct': direct,
            'blocked': blocked,
          },
          'findings': findings,
        };

    // Запрос шёл с 1000 по 2000.
    final sent = (
      from: DateTime.fromMillisecondsSinceEpoch(1000),
      to: DateTime.fromMillisecondsSinceEpoch(2000),
      lost: false,
    );
    final lost = (from: sent.from, to: sent.to, lost: true);
    late List<CcConnection> live;
    late int listed;
    setUp(() {
      live = [];
      listed = 0;
      final was = aiCoreConnections;
      addTearDown(() => aiCoreConnections = was);
      aiCoreConnections = () async {
        listed++;
        return live;
      };
    });
    CcConnection conn(String server, int at,
            {String domain = 'google.example',
            String destination = '8.8.8.8:443',
            String app = PlatformChannels.packageName,
            int down = 0,
            List<String>? groups,
            int closed = 0}) =>
        CcConnection(
            id: '$server$at',
            network: 'tcp',
            domain: domain,
            destination: destination,
            rule: '',
            uplink: 0,
            downlink: down,
            outbound: server,
            chains: [server, ...groups ?? ['vpn-4-auto', 'vpn-4']],
            packageName: app,
            createdAt: at,
            closedAt: closed);

    Future<AiModelPath> find() =>
        AiModelPath.find('https://google.example/', sent);

    test('пул: сервер — того запроса, а не проверки пути', () async {
      check = () => route(direction: 'vpn-4', exit: 'Пул выбрал другой');
      live = [
        conn('Прошлый запрос', 999),
        conn('Второй адрес', 1100, closed: 1200),
        conn('Свой', 1500, down: 900, closed: 1600), // уже закрыто
        conn('Третий адрес', 1600),
        conn('Чужое приложение', 1700, app: 'com.other'),
        conn('Другой адрес', 1800, domain: 'x.example'),
        conn('Следующий запрос', 2001),
      ];
      final p = await find();
      expect([p.kind, p.direction, p.exit], [AiPathKind.exit, 'vpn-4', 'Свой']);
      // Имя адреса бывает только в назначении.
      live = [conn('Свой', 1500, domain: '', destination: 'google.example:443')];
      expect((await find()).exit, 'Свой');
    });

    test('пул: сколько серверов, и при обрыве; без группы — нет', () async {
      final home = HomeController();
      DebugRegistry.I.home = home;
      addTearDown(() {
        DebugRegistry.I.home = null;
        home.dispose();
      });
      home.debugSetConfigRaw(jsonEncode({
        'outbounds': [
          {
            'type': 'urltest',
            'tag': 'vpn-4-auto',
            'outbounds': [for (var i = 0; i < 12; i++) 'n$i'],
            'balancer': {'pool': 10},
          },
        ],
      }));
      check = () => route(direction: 'vpn-4', exit: 'x');
      live = [conn('Свой', 1500)];
      expect((await find()).pool, 10);
      final p =
          await AiModelPath.ofModel('https://google.example/', lost);
      expect([p.exit, p.pool], ['', 10]);
      expect(AiModelPath.fromJson(p.toJson())!.pool, 10);
      live = [conn('Свой', 1500, groups: ['vpn-4'])];
      expect((await find()).pool, 0);
      live = [];
      expect((await find()).pool, 0);
    });

    test('кто принёс ответ, не понять — одно направление', () async {
      check = () => route(direction: 'vpn-4', exit: 'x');
      live = [conn('Один', 1100), conn('Другой', 1500)];
      expect((await find()).exit, '');
      live = [conn('Один', 1100), conn('Один', 1500)];
      expect((await find()).exit, 'Один');
    });

    test('обрыв: группа сама пробует следующий сервер — он не называется',
        () async {
      check = () => route(direction: 'vpn-4', exit: 'x');
      Future<AiModelPath> broken() =>
          AiModelPath.ofModel('https://google.example/', lost);
      live = [conn('Последний из пула', 1500)];
      final p = await broken();
      expect([p.kind, p.direction, p.exit], [AiPathKind.exit, 'vpn-4', '']);
      // Сервер выбран человеком — другого не было.
      live = [conn('Выбранный', 1500, groups: ['vpn-4'])];
      expect((await broken()).exit, 'Выбранный');
    });

    test('соединение не нашлось — одно направление', () async {
      check = () => route(direction: 'vpn-4', exit: 'Пул выбрал другой');
      live = [conn('Прошлый запрос', 999)];
      final p = await find();
      expect([p.kind, p.direction, p.exit], [AiPathKind.exit, 'vpn-4', '']);
      aiCoreConnections = () async => throw StateError('x');
      final q = await find();
      expect([q.kind, q.direction, q.exit], [AiPathKind.exit, 'vpn-4', '']);
    });

    test('направление и сервер в нём', () async {
      check = () => route(direction: 'vpn-4', exit: 'Нидерланды');
      live = [conn('Нидерланды', 1500)];
      final p = await find();
      expect([p.kind, p.direction, p.exit], [AiPathKind.exit, 'vpn-4', 'Нидерланды']);
      expect(p.directionName, contains('AI NL'));
      expect((asked.single as Map)['url'], 'https://google.example/');
      expect((asked.single as Map)['app'], isNotEmpty);
    });

    test('правило ведёт прямо на сервер — направления нет', () async {
      check = () => route(direction: 'Мой сервер');
      final p = await find();
      expect([p.kind, p.direction, p.exit], [AiPathKind.exit, '', 'Мой сервер']);
    });

    test('напрямую, закрыт правилом, приложение исключено, VPN выключен',
        () async {
      check = () => route(direct: true);
      expect((await find()).kind, AiPathKind.direct);
      check = () => route(blocked: true);
      expect((await find()).kind, AiPathKind.blocked);
      check = () => route(direction: 'vpn-1', findings: ['excluded_from_vpn']);
      expect((await find()).kind, AiPathKind.outside);
      asked.clear();
      vpn = 'Stopped';
      expect((await find()).kind, AiPathKind.vpnOff);
      expect(asked, isEmpty);
      expect(listed, 0);
    });

    test('режим Proxy: трафик приложения в VPN не попадает', () async {
      await SettingsStorage.setVpnMode(
          (await SettingsStorage.getVpnMode()).copyWith(mode: 'proxy'));
      expect((await find()).kind, AiPathKind.outside);
      expect(asked, isEmpty);
      // Прокси только SOCKS — и модель мимо.
      final was = aiOwnProxyPath;
      addTearDown(() => aiOwnProxyPath = was);
      Future<AiModelPath> model() =>
          AiModelPath.ofModel('https://google.example/', sent);
      aiOwnProxyPath = () async => null;
      expect((await model()).kind, AiPathKind.outside);
      // Через свой прокси — путь настоящий, список приложений ни при чём.
      aiOwnProxyPath = () async => const UsagePath.localProxy('127.0.0.1:2080');
      check = () => route(
          direction: 'vpn-4', exit: 'NL', findings: ['excluded_from_vpn']);
      // У соединения через прокси приложение не известно.
      live = [conn('NL', 1500, app: '')];
      final p = await model();
      expect([p.kind, p.direction, p.exit], [AiPathKind.exit, 'vpn-4', 'NL']);
      expect((await find()).kind, AiPathKind.outside);
    });

    test('узнать не удалось', () async {
      for (final r in <Object? Function()>[
        () => null,
        () => {'outcome': 'busy', 'route': route()['route']},
        () => {'error': {'code': 'core_error', 'message': 'x'}},
        () => throw PlatformException(code: 'x'),
      ]) {
        check = r;
        expect((await find()).kind, AiPathKind.unknown);
      }
    });
  });
}
