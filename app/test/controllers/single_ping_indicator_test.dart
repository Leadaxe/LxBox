// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

/// «PING…» одиночного пинга держится до его ответа: стоп, конец и начало
/// пинга списка снимают и ставят надпись только своим узлам.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const others = [
    MethodChannel('lxbox/cc/status'),
    MethodChannel('lxbox/cc/groups'),
  ];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempDir;
  late HomeController home;

  /// Ответы одиночных замеров (по порядку) и замеров прогона (по узлу).
  late List<Completer<int>> single;
  late Map<String, Completer<int>> run;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('single_ping_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    HapticService.I.enabled = false;
    single = [];
    run = {};
    messenger.setMockMethodCallHandler(methods, (c) async {
      if (c.method != 'ccUrlTestOutbound') return null;
      final args = c.arguments as Map;
      final reply = Completer<int>();
      if (args['massRun'] == true) {
        run['${args['tag']}'] = reply;
      } else {
        single.add(reply);
      }
      return {'delay': await reply.future};
    });
    for (final ch in others) {
      messenger.setMockMethodCallHandler(ch, (_) async => null);
    }
    home = HomeController()
      ..debugSeedNodeState(group: 'vpn-1', activeNode: 'a')
      ..debugSetRunningConfigRaw(jsonEncode({
        'outbounds': [
          for (final t in ['a', 'b', 'mine'])
            {'type': 'vless', 'tag': t, 'server': 'x', 'server_port': 1},
        ],
      }));
  });

  Future<void> until(bool Function() cond) async {
    final sw = Stopwatch()..start();
    while (!cond() && sw.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(cond(), isTrue);
  }

  tearDown(() async {
    home.cancelMassPing();
    for (final c in [...single, ...run.values]) {
      if (!c.isCompleted) c.complete(1);
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    home.dispose();
    await SettingsStorage.settleSavesForTesting();
    for (final ch in [methods, ...others]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  bool busy(String tag) => home.state.pingBusy[tag] == '…';
  int? delay(String tag) => home.state.delayByDirection['vpn-1']?[tag];

  for (final (where, order) in [
    ('узел не в прогоне', ['a', 'b']),
    ('узел и в прогоне', ['a', 'b', 'mine']),
  ]) {
    test('стоп пинга списка: надпись остаётся до ответа, $where', () async {
      final ping = home.runNodeUrltest('mine');
      await until(() => single.length == 1);
      unawaited(home.runMassUrltest(order: order));
      await until(() => run.length == order.length);
      expect([for (final t in ['a', 'b', 'mine']) busy(t)], [true, true, true]);

      home.cancelMassPing();
      expect([for (final t in ['a', 'b', 'mine']) busy(t)],
          [false, false, true]);

      single.single.complete(77);
      await ping;
      expect(busy('mine'), isFalse);
      expect(delay('mine'), 77);
    });
  }

  test('конец пинга списка и POST /nodes/test: надпись остаётся до ответа',
      () async {
    final ping = home.runNodeUrltest('mine');
    await until(() => single.length == 1);

    final list = home.runMassUrltest(order: ['a', 'mine']);
    await until(() => run.length == 2);
    for (final c in run.values) {
      c.complete(10);
    }
    await list;
    expect([busy('a'), busy('mine')], [false, true]);

    run.clear();
    final api =
        home.testNodes(['b', 'mine'], limit: const Duration(seconds: 5));
    await until(() => run.length == 2);
    expect(busy('mine'), isTrue);
    for (final c in run.values) {
      c.complete(20);
    }
    await api;
    expect([busy('b'), busy('mine')], [false, true]);

    single.single.complete(77);
    await ping;
    expect(busy('mine'), isFalse);
  });

  test('два одиночных пинга узла: надпись снимает последний ответ', () async {
    final first = home.runNodeUrltest('mine');
    final second = home.runNodeUrltest('mine');
    await until(() => single.length == 2);
    single.first.complete(1);
    await first;
    expect(busy('mine'), isTrue);
    single.last.complete(2);
    await second;
    expect(busy('mine'), isFalse);
  });
}
