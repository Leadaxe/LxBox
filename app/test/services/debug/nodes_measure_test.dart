// `POST /nodes/test` — замер серверов с ответом таблицей: отборы, срок, отказы.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/nodes.dart';
import 'package:lxbox/services/debug/handlers/vpn_wait.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../../contract_paths.dart';
import '../assistant/assistant_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late HomeController home;
  late SubscriptionController sub;
  late List<String> tested;
  late List<String> other;
  late FutureOr<int> Function(String tag) delay;

  setUpAll(loadTestRegistry);
  setUp(() async {
    await setUpTempStorage();
    HapticService.I.enabled = false;
    tested = [];
    other = [];
    delay = (tag) => const {'Germany 1': 48, 'Germany 2': 210, 'NL': 95}[tag] ?? -1;
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'ccUrlTestOutbound') {
        final tag = (call.arguments as Map)['tag'] as String;
        tested.add(tag);
        // Отмена (`ccCancelPing`) рвёт только помеченные замеры.
        expect((call.arguments as Map)['massRun'], isTrue);
        final ms = await delay(tag);
        return ms < 0 ? {'delay': 0, 'error': 'timeout'} : {'delay': ms};
      }
      other.add(call.method);
      return null;
    });
    home = HomeController();
    sub = SubscriptionController();
    DebugRegistry.I
      ..home = home
      ..sub = sub;
    home
      ..debugSeedNodeState(group: 'vpn-1', activeNode: 'NL')
      ..debugSetConfigRaw(jsonEncode({
        'outbounds': [
          for (final (tag, type) in [
            ('Germany 1', 'vless'),
            ('Germany 2', 'trojan'),
            ('Germany 3', 'vless'),
            ('NL', 'shadowsocks'),
          ])
            {'type': type, 'tag': tag, 'server': 'x.example', 'server_port': 1},
          {'type': 'direct', 'tag': 'direct-out'},
          {'type': 'block', 'tag': 'block'},
          {'type': 'selector', 'tag': 'vpn-1', 'outbounds': ['NL', 'direct-out']},
          {
            'type': 'selector',
            'tag': 'vpn-2',
            'outbounds': ['vpn-2-auto', 'Germany 1'],
          },
          {
            'type': 'urltest',
            'tag': 'vpn-2-auto',
            'outbounds': ['Germany 1', 'Germany 2'],
          },
        ],
      }));
  });
  tearDown(() async {
    home.cancelMassPing();
    DebugRegistry.I
      ..home = null
      ..sub = null;
    home.dispose();
    sub.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    messenger.setMockMethodCallHandler(methods, null);
  });

  Future<Map<String, Object?>> call([String query = '']) async {
    final r = await nodesHandler(
        DebugRequest(
          method: 'POST',
          uri: Uri.parse('http://127.0.0.1/nodes/test$query'),
          headers: const {},
          body: Uint8List(0),
          receivedAt: DateTime.utc(2026),
        ),
        DebugContext(
            registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026)));
    return (r as JsonResponse).body as Map<String, Object?>;
  }

  test('без отбора: все серверы ядра, быстрые сверху, группы не тронуты',
      () async {
    final r = await call();
    expect(r['summary'],
        {'total': 4, 'answered': 3, 'no_answer': 1, 'not_measured': 0});
    expect(jsonEncode(r['delays_ms']),
        '{"Germany 1":48,"NL":95,"Germany 2":210}');
    expect([r['ok'], r['complete'], r['no_answer'], r['not_measured']],
        [true, true, ['Germany 3'], isEmpty]);
    expect(tested.toSet(), {'Germany 1', 'Germany 2', 'Germany 3', 'NL'});
    expect(other, isNot(contains('ccUrlTestGroup')));
    expect(home.massPingRunning, isFalse);
    expect(home.state.pingBusy, isEmpty);
  });

  test('протокол списком, маска, их вместе; ничего не подошло', () async {
    Future<Object?> total(String q) async =>
        ((await call(q))['summary'] as Map)['total'];
    expect(await total('?protocol=vless,trojan'), 3);
    expect(await total('?protocol=SS'), 1);
    expect(await total('?name=*germany*'), 3);
    expect(await total('?name=nl&name=*%201'), 2);
    expect(await total('?name=Germany'), 0);
    tested.clear();
    expect(await total('?protocol=vless&name=*1'), 1);
    expect(tested, ['Germany 1']);
    tested.clear();
    final none = await call('?name=Japan*');
    expect([none['complete'], none['delays_ms'], tested], [true, isEmpty, isEmpty]);
  });

  test('fastest: меряются все, показаны самые быстрые', () async {
    final r = await call('?fastest=2');
    expect((r['delays_ms'] as Map).keys, ['Germany 1', 'NL']);
    expect((r['summary'] as Map)['answered'], 3);
    expect(tested, hasLength(4));
    await expectLater(call('?fastest=0'), throwsA(isA<BadRequest>()));
  });

  test('Направление: по тегу и имени, вместе с автовыбором внутри', () async {
    await SettingsStorage.setDirections([
      const Direction(tag: 'vpn-1', label: 'Main'),
      const Direction(tag: 'vpn-2', label: 'AI DE'),
    ]);
    for (final q in ['vpn-2', 'ai%20de']) {
      tested.clear();
      await call('?direction=$q');
      expect(tested.toSet(), {'Germany 1', 'Germany 2'}, reason: q);
    }
    tested.clear();
    await call('?direction=vpn-1&direction=vpn-2');
    expect(tested.toSet(), {'Germany 1', 'Germany 2', 'NL'});
    await expectLater(call('?direction=nope'), throwsA(isA<NotFound>()));
  });

  test('источник: по имени и id, по карте сборки и без неё', () async {
    final a = parseUri('trojan://pw@a.example:443#Germany 2')!;
    final b = parseUri('trojan://pw@b.example:443#NL')!;
    SubscriptionEntry entry(String id, String name, NodeSpec n) =>
        SubscriptionEntry(
            list: SubscriptionServers(
                id: id,
                name: name,
                enabled: true,
                tagPrefix: '',
                detourPolicy: const DetourPolicy(),
                url: 'https://x.example/$id',
                nodes: [n]));
    sub.debugSetEntries([entry('s1', 'Liberty VPN', a), entry('s2', 'Other', b)]);
    Future<Set<String>> of(String q) async {
      tested.clear();
      await call('?source=$q');
      return tested.toSet();
    }

    expect(await of('liberty%20vpn'), {'Germany 2'});
    expect(await of('s2'), {'NL'});
    // В собранном конфиге узел мог получить другое имя.
    sub.debugSetLastEmittedTagMap({'Germany 3': a, 'NL': b, 'Germany 2': b});
    expect(await of('s1'), {'Germany 3'});
    await expectLater(call('?source=nope'), throwsA(isA<NotFound>()));
  });

  test('не успели за срок: что измерено, есть; остальное названо', () async {
    final never = Completer<int>();
    delay = (tag) => tag == 'NL' ? never.future : 10;
    final r = await call('?wait=1');
    expect(r['complete'], isFalse);
    expect(r['not_measured'], ['NL']);
    expect((r['summary'] as Map)['answered'], 3);
    expect(home.massPingRunning, isFalse);
    expect(other, contains('ccCancelPing'));
    never.complete(5);
    await expectLater(call('?wait=0'), throwsA(isA<BadRequest>()));
  });

  test('VPN выключен — 409; второй замер не мешает первому', () async {
    final gate = Completer<int>();
    delay = (_) => gate.future;
    final first = call();
    await pumpEventQueue();
    await expectLater(call(), throwsA(isA<Conflict>()));
    gate.complete(7);
    expect(((await first)['summary'] as Map)['answered'], 4);

    // Замер запустил человек.
    final byHand = Completer<int>();
    delay = (_) => byHand.future;
    unawaited(home.runMassUrltest(order: ['NL']));
    await pumpEventQueue();
    await expectLater(call(), throwsA(isA<Conflict>()));
    expect(home.massPingRunning, isTrue);
    byHand.complete(7);
    await pumpEventQueue();

    home.debugSeedNodeState(group: 'vpn-1', activeNode: 'NL', tunnelUp: false);
    tested.clear();
    await expectLater(call(), throwsA(isA<Conflict>()));
    expect(tested, isEmpty);
  });

  test('большой список: 50 в таблице, 20 имён, ответ короткий', () async {
    home.debugSetConfigRaw(jsonEncode({
      'outbounds': [
        for (var i = 0; i < 300; i++)
          {'type': 'vless', 'tag': 'Server number $i', 'server': 'x', 'server_port': 1},
      ],
    }));
    delay = (tag) => tag.endsWith('7') ? -1 : 100 + tag.length;
    final r = await call();
    expect((r['summary'] as Map), {
      'total': 300, 'answered': 270, 'no_answer': 30, 'not_measured': 0, //
    });
    expect([(r['delays_ms'] as Map).length, (r['no_answer'] as List).length],
        [50, 20]);
    expect(jsonEncode(r).length, lessThan(2300));
  });

  test('срок запроса растёт вместе с wait', () {
    Duration of(String q) => vpnWaitBudget(DebugRequest(
          method: 'POST',
          uri: Uri.parse('http://127.0.0.1/nodes/test$q'),
          headers: const {},
          body: Uint8List(0),
          receivedAt: DateTime.utc(2026),
        ));
    expect(of('?wait=60').inSeconds, 60);
    expect(of(''), Duration.zero);
  });
}
