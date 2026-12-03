// ignore_for_file: depend_on_referenced_packages
@Timeout(Duration(seconds: 90))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/home_state.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/contract/group_genus.dart';
import 'package:lxbox/services/core_reject/core_reject_guard.dart';
import 'package:lxbox/services/core_reject/core_reject_runner.dart';
import 'package:lxbox/services/core_reject/core_reject_state.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/vpn/platform_channels.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

/// Задача 791 ч. 6 — какую ошибку видит экран, когда страховка «ядро
/// отвергло конфиг» (фича 478) кончается неудачей в круге `checkConfig`.
///
/// Всё настоящее, кроме натива: прогон — [runCoreRejectGuard], хост —
/// настоящий (`startAndAwaitVerdict` контроллера, `checkConfig` через
/// [BoxVpnClient.I]), сборка — `generateConfig`. Канал `methods` отвечает
/// на `startVPN` и `checkConfig`; статус-события старта приходят через
/// `debugHandleStatusEvent`, как от натива (`errorReason` + `coreError`).
///
/// Экран (`home_screen.dart`, `_onControllerChange`) показывает каждую
/// новую `HomeState.lastError` снэкбаром и тут же зовёт `clearError()` —
/// [_ScreenLike] делает ровно это и записывает показанное.
class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// Слушатель контроллера по правилу экрана: новая ошибка → показ и сброс.
class _ScreenLike {
  _ScreenLike(this.home) {
    home.addListener(_on);
  }

  final HomeController home;
  final shown = <String>[];
  UiMsg? _prev;

  void _on() {
    final now = home.state.lastError;
    if (now != _prev && now != null) {
      shown.add(now.renderEn());
      home.clearError();
    }
    _prev = home.state.lastError;
  }

  void dispose() => home.removeListener(_on);
}

String _vless(String uuid, String host, String name) =>
    'vless://$uuid@$host:443?type=tcp&security=none#$name';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel(PlatformChannels.methods);
  const ccStatus = MethodChannel('lxbox/cc/status');
  const ccGroups = MethodChannel('lxbox/cc/groups');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempDir;
  late HomeController home;

  /// Исходы реальных стартов по порядку: текст ядра — отказ, `null` — поднялся.
  var starts = <String? Function()>[];
  var startCalls = 0;

  /// Ответы `checkConfig` по порядку; `null` — ядро приняло.
  var checks = <String? Function()>[];
  var checkCalls = 0;

  TunnelStatusEvent stopped(String core) => TunnelStatusEvent(
        status: TunnelStatus.disconnected,
        raw: 'Stopped',
        errorReason: 'Failed to start service: $core',
        coreError: core,
      );

  setUpAll(() async {
    await loadEngineSections();
    await TemplateLoader.load();
  });
  tearDownAll(unloadEngineSections);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('lxbox_791_6_screen_');
    await Directory('${tempDir.path}/docs').create(recursive: true);
    await Directory('${tempDir.path}/support').create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    HapticService.I.enabled = false;
    resetCoreRejectRunnerForTesting();
    for (final ch in [ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
    starts = [];
    startCalls = 0;
    checks = [];
    checkCalls = 0;
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'startVPN':
          final e = starts[startCalls++]();
          // Натив отвечает «запущено», вердикт ядра приходит событием.
          Timer.run(() {
            home.debugHandleStatusEvent(const TunnelStatusEvent(
              status: TunnelStatus.connecting,
              raw: 'Starting',
            ));
            home.debugHandleStatusEvent(e == null
                ? const TunnelStatusEvent(
                    status: TunnelStatus.connected, raw: 'Started')
                : stopped(e));
          });
          return true;
        case 'checkConfig':
          final e = checks[checkCalls++]();
          return {'ok': e == null, 'error': e ?? ''};
      }
      return null;
    });
    home = HomeController();
  });

  tearDown(() async {
    home.dispose();
    CoreRejectState.I.resetForTest();
    resetCoreRejectRunnerForTesting();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    SettingsStorage.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  FolderServers folder() => FolderServers(
        id: 'f1',
        name: 'F',
        enabled: true,
        tagPrefix: 'F:',
        detourPolicy: const DetourPolicy(),
        members: [
          FolderMember(raw: _vless('u1', '1.1.1.1', 'A')),
          FolderMember(raw: _vless('u2', '2.2.2.2', 'B')),
          FolderMember.auto(AutoSelectSpec(
            id: 'grp',
            tag: 'Grp',
            label: 'Grp',
            genus: GroupGenus.manual,
            membership: const ExplicitMembers([
              NodeLink(folderId: 'f1', tag: 'A'),
              NodeLink(folderId: 'f1', tag: 'B'),
            ]),
            manualDefault: 'A',
          )),
        ],
      );

  Future<SubscriptionController> controller() async {
    final c = SubscriptionController();
    await c.init();
    c.debugSetEntries([SubscriptionEntry(list: folder())]);
    return c;
  }

  String nodeTag(SubscriptionController c, String raw) => c
      .lastEmittedTagMap.entries
      .singleWhere((e) => e.value.tag == raw)
      .key;

  String groupTag(SubscriptionController c) => c.lastEmittedGroupMap.entries
      .singleWhere((e) => e.value.tag == 'Grp')
      .key;

  /// E1 — первый старт назвал сервер A.
  Future<String> e1ForA(SubscriptionController c) async {
    final json = (await c.generateConfig())!;
    final a = nodeTag(c, 'A');
    final i = ((jsonDecode(json) as Map)['outbounds'] as List)
        .indexWhere((o) => (o as Map)['tag'] == a);
    return 'start or reload service: '
        'initialize outbound[$i] vless[$a]: bad uuid';
  }

  for (final (name, e2Of) in <(String, String Function(SubscriptionController))>[
    ('без тега', (_) => 'start or reload service: something else broke'),
    (
      'про группу',
      (c) => 'initialize outbound[0] selector[${groupTag(c)}]: missing tags',
    ),
  ]) {
    test('круг checkConfig кончился ошибкой $name → экран показывает её, '
        'а не ошибку первого старта', () async {
      final c = await controller();
      final screen = _ScreenLike(home);
      addTearDown(screen.dispose);
      final e1 = await e1ForA(c);
      final a = nodeTag(c, 'A');
      late String e2;
      starts = [() => e1, () => fail('финального старта нет')];
      checks = [() => e2 = e2Of(c)];

      final run = await runCoreRejectGuard(
        home: home,
        sub: c,
        rebuildAndSave: c.generateConfig,
      );

      // Цикл дошёл до ветки «check отверг, разобрать нечем».
      expect(run!.outcome, CoreRejectOutcome.failed);
      expect(run.rounds, 1);
      expect(run.disabled.map((d) => d.tag), [a]);
      expect(run.error, e2);
      expect(CoreRejectState.I.lastError, e2);
      expect(startCalls, 1);
      expect(checkCalls, 1);

      // Последнее, что показал экран, — ошибка, которой цикл кончился.
      expect(screen.shown, isNotEmpty);
      expect(screen.shown.last, contains(e2));
      expect(screen.shown.last, isNot(contains('bad uuid')));
      // Плашки страховки нет: VPN не поднят.
      expect(CoreRejectState.I.bannerVisible, isFalse);
    });
  }

  test('после выключения A конфиг принят, VPN поднят → ошибок на экране как '
      'прежде, только плашка страховки', () async {
    final c = await controller();
    final screen = _ScreenLike(home);
    addTearDown(screen.dispose);
    final e1 = await e1ForA(c);
    final a = nodeTag(c, 'A');
    starts = [() => e1, () => null];
    checks = [() => null];

    final run = await runCoreRejectGuard(
      home: home,
      sub: c,
      rebuildAndSave: c.generateConfig,
    );

    expect(run!.outcome, CoreRejectOutcome.startedWithDisabled);
    expect(run.error, isEmpty);
    expect(startCalls, 2);
    expect(checkCalls, 1);
    expect(home.state.tunnel, TunnelStatus.connected);
    // Как и до задачи: отказ первого старта уже вспыхнул снэкбаром (он
    // приходит обычным путём, раньше, чем цикл начнётся), больше ничего.
    expect(screen.shown, hasLength(1));
    expect(screen.shown.single, contains('bad uuid'));
    expect(CoreRejectState.I.bannerVisible, isTrue);
    expect(CoreRejectState.I.bannerNodes.map((d) => d.tag), [a]);
  });

  test('первый старт с ошибкой без тега → цикла нет, ошибка показана один '
      'раз', () async {
    final c = await controller();
    final screen = _ScreenLike(home);
    addTearDown(screen.dispose);
    const e1 = 'start or reload service: something else broke';
    starts = [() => e1];

    final run = await runCoreRejectGuard(
      home: home,
      sub: c,
      rebuildAndSave: c.generateConfig,
    );

    expect(run!.outcome, CoreRejectOutcome.failed);
    expect(run.error, e1);
    expect(run.rounds, 0);
    expect(checkCalls, 0);
    expect(screen.shown, hasLength(1));
    expect(screen.shown.single, contains(e1));
  });

  test('финальный старт отвергнут → его ошибка показана один раз, после '
      'первой', () async {
    final c = await controller();
    final screen = _ScreenLike(home);
    addTearDown(screen.dispose);
    final e1 = await e1ForA(c);
    const e3 = 'start or reload service: something else broke';
    starts = [() => e1, () => e3];
    checks = [() => null];

    final run = await runCoreRejectGuard(
      home: home,
      sub: c,
      rebuildAndSave: c.generateConfig,
    );

    expect(run!.outcome, CoreRejectOutcome.failed);
    expect(run.error, e3);
    expect(startCalls, 2);
    expect(checkCalls, 1);
    expect(screen.shown, hasLength(2));
    expect(screen.shown.first, contains('bad uuid'));
    expect(screen.shown.last, contains(e3));
  });
}
