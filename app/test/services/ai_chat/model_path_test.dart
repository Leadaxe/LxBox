// 802 — своя модель: «соединения не было» и «модель не ответила» — разные
// отказы, и у первого есть путь, которым шёл запрос.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/services/ai_chat/ai_level.dart';
import 'package:lxbox/services/ai_chat/model_path.dart';
import 'package:lxbox/services/usage_stats/usage_sender.dart' show UsagePath;
import 'package:lxbox/services/ai_chat/own_model.dart';
import 'package:lxbox/services/settings_storage.dart';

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
        findPath: (_) async {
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

    Future<AiModelPath> find() => AiModelPath.find('https://google.example/');

    test('направление и сервер в нём', () async {
      check = () => route(direction: 'vpn-4', exit: 'Нидерланды');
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
          AiModelPath.ofModel('https://google.example/');
      aiOwnProxyPath = () async => null;
      expect((await model()).kind, AiPathKind.outside);
      // Через свой прокси — путь настоящий, список приложений ни при чём.
      aiOwnProxyPath = () async => const UsagePath.localProxy('127.0.0.1:2080');
      check = () => route(
          direction: 'vpn-4', exit: 'NL', findings: ['excluded_from_vpn']);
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
