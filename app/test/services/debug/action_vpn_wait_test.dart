// ignore_for_file: depend_on_referenced_packages

// 802 — `wait` у вызовов, которые поднимают VPN: ответ после подключения,
// ошибка — сразу, прежнее соединение за новое не принимается.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/models/home_state.dart';
import 'package:lxbox/services/ai_chat/step_guard.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/action.dart';
import 'package:lxbox/services/debug/handlers/vpn_wait.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempRoot);
  final String tempRoot;
  @override
  Future<String?> getApplicationDocumentsPath() async => tempRoot;
  @override
  Future<String?> getApplicationSupportPath() async => tempRoot;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const ccStatus = MethodChannel('lxbox/cc/status');
  const ccGroups = MethodChannel('lxbox/cc/groups');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempDir;
  late HomeController home;
  late List<String> called;
  late Map<String, Object? Function()> native;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('action_vpn_wait_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    HapticService.I.enabled = false;
    called = [];
    native = {
      'startVPN': () => true,
      'stopVPN': () => true,
      'reloadVPN': () => true,
    };
    messenger.setMockMethodCallHandler(methods, (call) async {
      called.add(call.method);
      return native[call.method]?.call();
    });
    for (final ch in [ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
    home = HomeController();
    DebugRegistry.I.home = home;
  });

  Future<void> settle([int ms = 50]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  tearDown(() async {
    DebugRegistry.I.home = null;
    home.dispose();
    await settle();
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  void event(String raw, {String? reason}) =>
      home.debugHandleStatusEvent(TunnelStatusEvent(
          status: TunnelStatus.fromNative(raw), raw: raw, errorReason: reason));

  DebugRequest request(String api) => DebugRequest(
        method: 'POST',
        uri: Uri.parse('http://127.0.0.1:9269/action/$api'),
        headers: const {},
        body: Uint8List(0),
        receivedAt: DateTime.utc(2026),
      );

  Future<Map<String, Object?>> post(String api) async {
    final r = await actionHandler(
        request(api),
        DebugContext(
            registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026)));
    return ((r as JsonResponse).body as Map).cast<String, Object?>();
  }

  /// Ответ 504 вызова, который не дождался подключения.
  Future<Map<String, Object?>> refused(Future<Object?> call) async {
    try {
      await call;
    } on NotConnected catch (e) {
      expect(e.status, 504);
      final j = e.toJson();
      expect((j['error'] as Map)['code'], 'not_connected');
      return j;
    }
    fail('expected 504');
  }

  test('неверное число — 400, команда не ушла', () async {
    for (final path in [
      'start-vpn', 'start-vpn-headless', 'reconnect', 'reload-vpn', //
    ]) {
      for (final v in ['0', '61', '-1', 'x', '']) {
        await expectLater(
            post('$path?wait=$v'), throwsA(isA<BadRequest>()));
      }
    }
    expect(called, isNot(contains('startVPN')));
    expect(called, isNot(contains('startVpnHeadless')));
  });

  test('без wait ответ прежний и сразу', () async {
    expect(await post('start-vpn'),
        {'ok': true, 'action': 'start-vpn', 'already_running': false});
    expect(await post('reload-vpn'),
        {'ok': true, 'action': 'reload-vpn', 'applied': false});
  });

  group('остановка', () {
    /// Служба отвечает на `stopVPN`, когда закрыла ядро; до тех пор проба
    /// узлов отказывает «VPN is running».
    late Completer<bool> stopped;
    late String status;
    setUp(() {
      stopped = Completer();
      status = 'Started';
      native['getVpnStatus'] = () => {'status': status};
      native['stopVPN'] = () => stopped.future;
      event('Started');
    });

    void finish() {
      status = 'Stopped';
      stopped.complete(true);
      event('Stopped');
    }

    test('ответ после остановки, а не раньше', () async {
      var answered = false;
      final f = post('stop-vpn').whenComplete(() => answered = true);
      await settle(20);
      status = 'Stopping';
      event('Stopping');
      await settle(200);
      expect(answered, isFalse);
      finish();
      final r = await f;
      expect([r['ok'], r['action'], r['already_stopped'], r['waited_ms'] is int],
          [true, 'stop-vpn', false, true]);
      expect(home.state.tunnel, TunnelStatus.disconnected);
    });

    test('срок вышел — 504 not_stopped', () async {
      event('Stopping');
      try {
        await post('stop-vpn?wait=1');
        fail('expected 504');
      } on NotStopped catch (e) {
        final j = e.toJson();
        expect([e.status, (j['error'] as Map)['code'], j['state']],
            [504, 'not_stopped', 'stopping']);
        expect(j['waited_ms'], greaterThanOrEqualTo(900));
      }
      finish();
    });

    test('экран отстал, остановка не удалась — не «остановлен»', () async {
      event('Stopped'); // экран думает, что выключен; служба — нет
      stopped.complete(false);
      await expectLater(
          post('stop-vpn?wait=1'), throwsA(isA<NotStopped>()));
    });

    test('уже выключен — сразу, already_stopped', () async {
      event('Stopped');
      status = 'Stopped';
      stopped.complete(true);
      final r = await post('stop-vpn');
      expect(r['already_stopped'], isTrue);
      expect(r['waited_ms'], lessThan(500));
    });

    test('выключить → проба → включить: проба видит остановленное ядро',
        () async {
      native['startVpnHeadless'] =
          () => {'started': true, 'needs_consent': false};
      for (var i = 0; i < 3; i++) {
        stopped = Completer();
        status = 'Started';
        event('Started');
        final f = post('stop-vpn');
        await settle(30);
        finish();
        await f;
        // Условие отказа пробы: служба не «остановлена».
        expect([status, stopped.isCompleted, home.state.tunnelUp],
            ['Stopped', true, false]);
        final up = post('start-vpn-headless?wait=5');
        await settle(20);
        event('Starting');
        event('Started');
        expect((await up)['connected'], isTrue);
      }
    });

    test('неверное число — 400, VPN не тронут', () async {
      for (final v in ['0', '61', 'x', '']) {
        await expectLater(
            post('stop-vpn?wait=$v'), throwsA(isA<BadRequest>()));
      }
      expect(called, isNot(contains('stopVPN')));
      stopped.complete(true);
    });
  });

  test('остался ли VPN выключенным: человек включал, чужой VPN, остановка идёт',
      () async {
    const system = AiStepSystem();
    var status = 'Stopped';
    var foreign = false;
    native['getVpnStatus'] = () => {'status': status};
    native['isForeignVpnActive'] = () => foreign;
    event('Started');
    event('Stopped');
    final mark = system.vpnStarts();
    expect(await system.vpnLeftOff(mark), isTrue);
    expect(await system.vpnLeftOff(null), isFalse);
    foreign = true;
    expect(await system.vpnLeftOff(mark), isFalse);
    foreign = false;
    status = 'Stopping';
    final f = system.vpnLeftOff(mark);
    await settle(300);
    status = 'Stopped';
    expect(await f, isTrue);
    status = 'Starting'; // человек как раз включает
    expect(await system.vpnLeftOff(mark), isFalse);
    status = 'Stopped'; // включил и снова выключил
    event('Starting');
    event('Started');
    event('Stopped');
    expect(await system.vpnLeftOff(mark), isFalse);
  });

  test('старт говорит, был ли VPN уже включён или подключается', () async {
    native['startVpnHeadless'] =
        () => {'started': true, 'needs_consent': false};
    for (final (status, running, connecting) in [
      ('Started', true, null),
      ('Starting', false, true),
      ('Stopping', false, null),
      ('Stopped', false, null),
    ]) {
      native['getVpnStatus'] = () => {'status': status};
      for (final path in ['start-vpn', 'start-vpn-headless']) {
        for (final wait in ['', '?wait=5']) {
          if (status == 'Started') event('Started');
          final f = post('$path$wait');
          if (wait.isNotEmpty && status != 'Started') {
            await settle(20);
            event('Starting');
            event('Started');
          }
          final r = await f;
          expect([r['already_running'], r['already_connecting']],
              [running, connecting], reason: '$path$wait $status');
          event('Stopped');
        }
      }
    }
  });

  test('предел запроса растёт на wait только у этих вызовов', () {
    expect(vpnWaitBudget(request('start-vpn?wait=60')).inSeconds, 60);
    expect(vpnWaitBudget(request('start-vpn')), Duration.zero);
    expect(vpnWaitBudget(request('start-vpn?wait=600')), Duration.zero);
    expect(vpnWaitBudget(request('stop-vpn?wait=60')),
        const Duration(seconds: 60));
    expect(vpnWaitBudget(request('stop-vpn')), const Duration(seconds: 10));
  });

  group('start-vpn', () {
    test('отвечает после подключения', () async {
      var done = false;
      final f = post('start-vpn?wait=5')..then((_) => done = true).ignore();
      await settle();
      event('Starting');
      await settle();
      expect(done, isFalse);
      event('Started');
      final r = await f;
      expect([r['ok'], r['action'], r['connected']], [true, 'start-vpn', true]);
      expect(r['waited_ms'], greaterThanOrEqualTo(90));
    });

    test('VPN уже поднят — ждать нечего', () async {
      event('Started');
      expect((await post('start-vpn?wait=5'))['connected'], true);
    });

    test('ошибка старта — сразу, с причиной', () async {
      final f = refused(post('start-vpn?wait=30'));
      await settle();
      event('Starting');
      event('Stopped', reason: 'Failed to start service: bad outbound');
      final r = await f.timeout(const Duration(seconds: 2));
      expect(r['state'], 'disconnected');
      expect('${r['reason']}', contains('bad outbound'));
      expect(r['waited_ms'], isA<int>());
    });

    test('служба не приняла старт — сразу, хотя экран погасил ошибку',
        () async {
      native['startVPN'] = () => false;
      home.addListener(home.clearError);
      final r = await refused(post('start-vpn?wait=30'))
          .timeout(const Duration(seconds: 2));
      expect('${r['reason']}', isNotEmpty);
      expect(r['reason'], isNotNull);
    });

    test('не дождались — 504 без причины', () async {
      final f = refused(post('start-vpn?wait=1'));
      await settle();
      event('Starting');
      final r = await f;
      expect([r['state'], r.containsKey('reason')], ['connecting', false]);
      expect(r['waited_ms'], greaterThanOrEqualTo(990));
    });
  });

  group('start-vpn-headless', () {
    test('нет разрешения — сразу', () async {
      native['startVpnHeadless'] =
          () => {'started': false, 'needs_consent': true};
      final r = await refused(post('start-vpn-headless?wait=30'))
          .timeout(const Duration(seconds: 2));
      expect(r['reason'], 'VPN permission is not granted');
    });

    test('подключился', () async {
      native['startVpnHeadless'] =
          () => {'started': true, 'needs_consent': false};
      final f = post('start-vpn-headless?wait=5');
      await settle();
      event('Starting');
      event('Started');
      final r = await f;
      expect([r['started'], r['needs_consent'], r['guard'], r['connected']],
          [true, false, false, true]);
    });
  });

  group('reconnect', () {
    test('прежнее соединение не считается новым', () async {
      event('Started');
      await settle();
      var done = false;
      final f = post('reconnect?wait=5')..then((_) => done = true).ignore();
      event('Started'); // повтор прежнего статуса
      await settle();
      expect(done, isFalse);
      // Остановка могла прийти позже, чем служба ответила на неё.
      event('Stopped');
      await settle();
      expect(done, isFalse);
      event('Starting');
      event('Started');
      expect((await f)['connected'], true);
    });

    test('новый старт не удался — сразу, с причиной', () async {
      event('Started');
      await settle();
      final f = refused(post('reconnect?wait=30'));
      await settle();
      event('Stopped');
      event('Starting');
      event('Stopped', reason: 'Failed to start service: no route');
      final r = await f.timeout(const Duration(seconds: 2));
      expect('${r['reason']}', contains('no route'));
    });
  });

  group('reload-vpn', () {
    test('ждёт конца перезапуска, а не прежнего connected', () async {
      event('Started');
      await settle();
      var count = 3;
      native['getReloadsDone'] = () => count;
      var done = false;
      final f = post('reload-vpn?wait=5')..then((_) => done = true).ignore();
      await settle(450);
      event('Started');
      expect(called, contains('reloadVPN'));
      expect(done, isFalse);
      count = 4;
      final r = await f;
      expect([r['applied'], r['connected']], [true, true]);
    });

    test('ядро не поднялось после перезапуска — сразу', () async {
      event('Started');
      await settle();
      native['getReloadsDone'] = () => 0;
      final f = refused(post('reload-vpn?wait=30'));
      await settle(250);
      event('Stopped', reason: 'Failed to start service: boom');
      final r = await f.timeout(const Duration(seconds: 2));
      expect('${r['reason']}', contains('boom'));
    });

    test('VPN выключен — сразу', () async {
      final r = await refused(post('reload-vpn?wait=30'))
          .timeout(const Duration(seconds: 2));
      expect([r['state'], r['reason']],
          ['disconnected', 'VPN is off, there is nothing to restart']);
      expect(called, isNot(contains('reloadVPN')));
    });
  });
}
