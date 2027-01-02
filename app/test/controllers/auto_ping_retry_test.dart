// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/cc_channel.dart';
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

/// Повтор автопинга: один раз и только узлам, у которых туннель поднимает само
/// ядро и которые к автопингу не успели.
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
  late List<String> tested;
  late List<Object?> massRun;
  late List<String> groupTests;
  late Future<bool> Function(String tag) answers;

  const slow = ['warp', 'ovpn', 'oc', 'ike', 'sstp'];
  final config = jsonEncode({
    'endpoints': [
      {'type': 'masque-client', 'tag': 'warp'},
      {'type': 'masque-client', 'tag': 'warp-ok'},
      {'type': 'openvpn-client', 'tag': 'ovpn'},
      {'type': 'openconnect', 'tag': 'oc'},
      {'type': 'ikev2-client', 'tag': 'ike'},
      {'type': 'sstp-client', 'tag': 'sstp'},
      {
        'type': 'wireguard',
        'tag': 'wg',
        'peers': [
          {
            'allowed_ips': ['0.0.0.0/0'],
          },
        ],
      },
    ],
    'outbounds': [
      {'type': 'vless', 'tag': 'vless', 'server': 'x', 'server_port': 1},
      {
        'type': 'urltest',
        'tag': 'fast',
        'outbounds': ['vless'],
      },
    ],
  });
  const all = ['warp', 'warp-ok', 'ovpn', 'oc', 'ike', 'sstp', 'wg', 'vless'];

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('auto_ping_retry_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    HapticService.I.enabled = false;
    tested = [];
    massRun = [];
    groupTests = [];
    answers = (tag) async => tag == 'warp-ok';
    messenger.setMockMethodCallHandler(methods, (c) async {
      final tag = c.arguments is Map ? '${(c.arguments as Map)['tag']}' : '';
      switch (c.method) {
        case 'reloadVPN':
          return true;
        case 'ccUrlTestGroup':
          groupTests.add(tag);
          return true;
        case 'ccUrlTestOutbound':
          tested.add(tag);
          massRun.add((c.arguments as Map)['massRun']);
          return await answers(tag)
              ? {'delay': 100}
              : {'delay': 0, 'error': 'any text'};
      }
      return null;
    });
    for (final ch in others) {
      messenger.setMockMethodCallHandler(ch, (_) async => null);
    }
    home = HomeController()
      ..autoPingRetryDelay = const Duration(milliseconds: 60)
      ..debugSeedNodeState(group: 'vpn-1', activeNode: 'vless')
      ..debugSetRunningConfigRaw(config)
      ..debugSetCcGroups([
        const CcGroup(
          tag: 'fast',
          type: 'URLTest',
          selectable: false,
          selected: '',
          isExpand: false,
          items: [],
        ),
      ]);
  });

  tearDown(() async {
    home.cancelMassPing();
    home.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await SettingsStorage.settleSavesForTesting();
    for (final ch in [methods, ...others]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> until(bool Function() cond) async {
    final sw = Stopwatch()..start();
    while (!cond() && sw.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(cond(), isTrue);
  }

  /// Дольше паузы перед повтором: отменённый за это время выстрелил бы.
  Future<void> pastRetry() =>
      Future<void>.delayed(const Duration(milliseconds: 200));

  Future<void> autoPing() async {
    await home.runMassUrltest(order: all, auto: true);
    expect(tested, unorderedEquals(all));
    tested.clear();
  }

  int? delay(String tag) => home.state.delayByDirection['vpn-1']?[tag];

  test('повтор — только не ответившим своих типов, один раз; без мигания',
      () async {
    await autoPing();
    final gate = Completer<bool>();
    answers = (tag) => tag == 'warp' ? gate.future : Future.value(false);
    final seen = <Object?>{};
    home.addListener(() => seen.add((delay('warp'), home.state.pingBusy['warp'])));
    await until(() => tested.length == slow.length);
    expect(tested, unorderedEquals(slow));
    expect(delay('warp'), -1);
    gate.complete(true);
    await until(() => delay('warp') == 100);
    // Либо прежний ERR, либо новое число — индикатора и пустоты не было.
    expect(seen.difference({(-1, ''), (100, '')}), isEmpty);
    expect(delay('ovpn'), -1, reason: 'вторая неудача оставляет ERR');

    await pastRetry();
    expect(tested, hasLength(slow.length), reason: 'повтор ровно один');
    expect(home.autoPingRetryScheduledForTesting, isFalse);
    expect(groupTests, ['fast'], reason: 'группы второй раз не проверяются');
  });

  test('пинг человека повтора не заводит, а заведённый отменяет', () async {
    await home.runMassUrltest(order: all);
    expect(home.autoPingRetryScheduledForTesting, isFalse);
    tested.clear();

    await autoPing();
    expect(home.autoPingRetryScheduledForTesting, isTrue);
    await home.runMassUrltest(order: ['vless']);
    await pastRetry();
    expect(tested, ['vless']);
  });

  test('узел, который человек измерил сам, повтор не трогает', () async {
    await autoPing();
    await home.runNodeUrltest('warp');
    await until(() => tested.length == slow.length);
    await pastRetry();
    expect(tested.where((t) => t == 'warp'), hasLength(1));
  });

  // `cancelPing` рвёт в ядре только замеры с `massRun`: одиночный пинг,
  // попавший на конец прогона, показывал «Canceled».
  test('прогон и повтор помечены как массовые, одиночный пинг — нет', () async {
    await autoPing();
    expect(massRun, List.filled(all.length, true));
    massRun.clear();

    await home.runNodeUrltest('vless');
    expect(massRun, [false]);
    massRun.clear();

    await until(() => massRun.length == slow.length);
    expect(massRun, everyElement(isTrue));
  });

  test('VPN выключили — повтора нет, поздний ответ отброшен', () async {
    await autoPing();
    home.haltAllProbing();
    await pastRetry();
    expect(tested, isEmpty);

    await autoPing();
    final gate = Completer<bool>();
    answers = (_) => gate.future;
    await until(() => tested.isNotEmpty);
    home.haltAllProbing();
    gate.complete(true);
    await pastRetry();
    expect(delay('warp'), -1);
  });

  test('сменили конфиг — повтор отменён', () async {
    await autoPing();
    await home.reloadVpn();
    expect(home.autoPingRetryScheduledForTesting, isFalse);
    await pastRetry();
    expect(tested, isEmpty);
  });
}
