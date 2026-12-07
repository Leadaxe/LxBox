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
import 'package:lxbox/models/mixin.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/contract/group_genus.dart';
import 'package:lxbox/services/core_reject/core_reject_guard.dart';
import 'package:lxbox/services/core_reject/core_reject_runner.dart';
import 'package:lxbox/services/core_reject/core_reject_state.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/state.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:lxbox/services/l10n/get_local_text.dart';
import 'package:lxbox/services/l10n/plural_resolver.dart';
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

  Future<SubscriptionController> controller([FolderServers? list]) async {
    final c = SubscriptionController();
    await c.init();
    c.debugSetEntries([SubscriptionEntry(list: list ?? folder())]);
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

  /// Задача 791 ч. 7 — `GET /state` Debug API: `last_start_error`.
  Future<String?> debugLastStartError(SubscriptionController c) async {
    DebugRegistry.I
      ..home = home
      ..sub = c;
    addTearDown(() => DebugRegistry.I
      ..home = null
      ..sub = null);
    final resp = await stateHandler(
      DebugRequest.forTest(path: '/state', headers: const {}),
      DebugContext(
          registry: DebugRegistry.I, appStartedAt: DateTime.utc(2026, 12, 3)),
    );
    return ((resp as JsonResponse).body as Map)['last_start_error'] as String?;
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
      // Ч. 7 — Debug API отдаёт ошибку, которой прогон кончился, а не
      // первую.
      expect(await debugLastStartError(c), 'Stopped: $e2');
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

  // ── Задача 791 ч. 7 ─────────────────────────────────────────────────────

  const rebuildHead = "Couldn't rebuild the config after the core rejected it";

  test('пересобрать нечем, сборка текста не оставила → на экране строка '
      'без текста, она же last_start_error', () async {
    final c = await controller();
    final screen = _ScreenLike(home);
    addTearDown(screen.dispose);
    final e1 = await e1ForA(c);
    starts = [() => e1, () => fail('финального старта нет')];
    checks = [() => fail('круга checkConfig нет')];
    // Первая пересборка — теги сигнального старта; вторая (круг) упирается
    // в lock §037: `generateConfig` отдаёт null, свою ошибку не пишет.
    var builds = 0;
    final run = await runCoreRejectGuard(
      home: home,
      sub: c,
      rebuildAndSave: () async {
        if (++builds == 2) {
          await SettingsStorage.setConfigLockedForDebug(true);
        }
        return c.generateConfig();
      },
    );

    expect(run!.outcome, CoreRejectOutcome.failed);
    expect(run.rebuildFailed, isTrue);
    expect(run.error, isEmpty);
    expect(builds, 2);
    expect(startCalls, 1);
    expect(checkCalls, 0);
    expect(screen.shown, hasLength(2));
    expect(screen.shown.first, contains('bad uuid'));
    expect(screen.shown.last, rebuildHead);
    expect(await debugLastStartError(c), rebuildHead);
  });

  test('пересобрать нечем, сборка оставила ошибку → строка и текст сборки '
      'после неё', () async {
    final c = await controller();
    final screen = _ScreenLike(home);
    addTearDown(screen.dispose);
    final e1 = await e1ForA(c);
    starts = [() => e1, () => fail('финального старта нет')];
    checks = [() => fail('круга checkConfig нет')];
    // Вторая пересборка (круг) падает на fatal-валидации сборки: миксин,
    // которому не на что лечь, — сборка оставляет свою ошибку.
    var builds = 0;
    final run = await runCoreRejectGuard(
      home: home,
      sub: c,
      rebuildAndSave: () async {
        if (++builds == 2) {
          await SettingsStorage.setMixins([
            Mixin(
                name: 'Drop Ads rule',
                target: 'route.rules[rule_set=Ads]',
                op: 'remove',
                value: true),
          ]);
        }
        return c.generateConfig();
      },
    );

    expect(run!.outcome, CoreRejectOutcome.failed);
    expect(run.rebuildFailed, isTrue);
    final buildError = c.lastError!.renderEn();
    expect(buildError, contains('Drop Ads rule'));
    expect(checkCalls, 0);
    expect(screen.shown, hasLength(2));
    expect(screen.shown.first, contains('bad uuid'));
    expect(screen.shown.last, '$rebuildHead: $buildError');
    expect(home.state.lastStartError, '$rebuildHead: $buildError');
  });

  test('пересобрать нечем, в контроллере старая ошибка сборки → строка без '
      'текста, старая ошибка на экран не идёт', () async {
    final c = await controller();
    final screen = _ScreenLike(home);
    addTearDown(screen.dispose);
    final e1 = await e1ForA(c);
    starts = [() => e1, () => fail('финального старта нет')];
    checks = [() => fail('круга checkConfig нет')];
    // Первая пересборка удалась; после неё неудачная сборка (миксин, которому
    // не на что лечь) оставляет в контроллере ошибку. Вторая (круг) упирается
    // в lock §037 и выходит раньше, чем сборка чистит ошибку, — старая
    // остаётся в контроллере, но она не этой пересборки.
    var builds = 0;
    String? oldError;
    final run = await runCoreRejectGuard(
      home: home,
      sub: c,
      rebuildAndSave: () async {
        if (++builds == 1) {
          final json = await c.generateConfig();
          final mixins = await SettingsStorage.getMixins();
          await SettingsStorage.setMixins([
            Mixin(
                name: 'Drop Ads rule',
                target: 'route.rules[rule_set=Ads]',
                op: 'remove',
                value: true),
          ]);
          expect(await c.generateConfig(), isNull);
          oldError = c.lastError!.renderEn();
          await SettingsStorage.setMixins(mixins);
          return json;
        }
        await SettingsStorage.setConfigLockedForDebug(true);
        return c.generateConfig();
      },
    );

    expect(run!.outcome, CoreRejectOutcome.failed);
    expect(run.rebuildFailed, isTrue);
    expect(builds, 2);
    expect(oldError, contains('Drop Ads rule'));
    expect(c.lastError!.renderEn(), oldError);
    expect(startCalls, 1);
    expect(checkCalls, 0);
    expect(screen.shown, hasLength(2));
    expect(screen.shown.first, contains('bad uuid'));
    expect(screen.shown.last, rebuildHead);
    expect(await debugLastStartError(c), rebuildHead);
  });

  test('строка с причиной — шаблон словаря: в zh полноширинное двоеточие',
      () {
    GetLocalText load(String lang, PluralResolver plural) => GetLocalText(
        jsonDecode(File('assets/l10n/$lang/ui.json').readAsStringSync())
            as Map<String, dynamic>,
        plural);
    const reason = StopGuardRebuildFailed(RawMsg('boom'));
    expect(reason.renderEn(), '$rebuildHead: boom');
    expect(reason.messageWith(load('ru', const RuPluralResolver())),
        'Не удалось пересобрать конфиг после отказа ядра: boom');
    expect(reason.messageWith(load('zh', const ZhPluralResolver())),
        '内核拒绝配置后无法重建配置：boom');
    expect(const StopGuardRebuildFailed().messageWith(
            load('zh', const ZhPluralResolver())),
        '内核拒绝配置后无法重建配置');
  });

  group('предел кругов', () {
    /// Папка из [n] серверов, каждый отвергается ядром по очереди; плюс
    /// рабочий `OK`, чтобы сборке всегда было из чего собрать конфиг.
    FolderServers manyBad(int n) => FolderServers(
          id: 'f1',
          name: 'F',
          enabled: true,
          tagPrefix: 'F:',
          detourPolicy: const DetourPolicy(),
          members: [
            for (var i = 0; i < n; i++)
              FolderMember(raw: _vless('u$i', '10.0.0.$i', 'S$i')),
            FolderMember(raw: _vless('ok', '9.9.9.9', 'OK')),
          ],
        );

    /// Отказ ядра, называющий сервер `S<i>` по тегу последней сборки.
    String rejectS(SubscriptionController c, int i) {
      final tag = nodeTag(c, 'S$i');
      final json = c.lastGeneratedConfig!;
      final idx = ((jsonDecode(json) as Map)['outbounds'] as List)
          .indexWhere((o) => (o as Map)['tag'] == tag);
      return 'initialize outbound[$idx] vless[$tag]: bad uuid S$i';
    }

    Future<(CoreRejectRun, _ScreenLike, List<String>, SubscriptionController)>
        runToLimit(
      Future<CoreRejectPrompt> Function(int limit) askPrompt,
    ) async {
      const limit = kCoreRejectRoundLimit;
      final c = await controller(manyBad(limit + 2));
      await c.generateConfig();
      final screen = _ScreenLike(home);
      addTearDown(screen.dispose);
      final errors = <String>[];
      starts = [
        () => errors.last,
        () => null,
      ];
      errors.add(rejectS(c, 0));
      checks = [
        for (var i = 1; i <= limit + 1; i++)
          () => i == limit + 1 ? null : (errors..add(rejectS(c, i))).last,
      ];
      final run = await runCoreRejectGuard(
        home: home,
        sub: c,
        rebuildAndSave: c.generateConfig,
        askPrompt: askPrompt,
      );
      return (run!, screen, errors, c);
    }

    test('Stop → показан последний отказ ядра', () async {
      final (run, screen, errors, c) =
          await runToLimit((_) async => CoreRejectPrompt.stop);
      expect(run.outcome, CoreRejectOutcome.stoppedByUser);
      expect(run.rounds, kCoreRejectRoundLimit);
      expect(run.disabled, hasLength(kCoreRejectRoundLimit + 1));
      expect(startCalls, 1);
      expect(run.error, errors.last);
      expect(screen.shown, hasLength(2));
      expect(screen.shown.first, contains('bad uuid S0'));
      expect(screen.shown.last, contains(errors.last));
      expect(screen.shown.last, contains('bad uuid S$kCoreRejectRoundLimit'));
      expect(await debugLastStartError(c), 'Stopped: ${errors.last}');
    });

    test('Keep going → дальше без показа, VPN поднят', () async {
      final (run, screen, _, _) =
          await runToLimit((_) async => CoreRejectPrompt.keepChecking);
      expect(run.outcome, CoreRejectOutcome.startedWithDisabled);
      expect(startCalls, 2);
      expect(screen.shown, hasLength(1));
      expect(screen.shown.single, contains('bad uuid S0'));
    });

    test('отмена кнопкой, пока висит вопрос → ничего не показано', () async {
      final (run, screen, _, _) = await runToLimit((_) async {
        // Кнопка Stop во время цикла: отмена закрывает и висящий вопрос.
        final answer = CoreRejectState.I.askPrompt(kCoreRejectRoundLimit);
        expect(CoreRejectState.I.cancelRun(), isTrue);
        return answer;
      });
      expect(run.outcome, CoreRejectOutcome.stoppedByUser);
      expect(run.error, isEmpty);
      expect(startCalls, 1);
      expect(screen.shown, hasLength(1));
      expect(screen.shown.single, contains('bad uuid S0'));
    });

    test('отмена кнопкой посреди цикла → ничего не показано', () async {
      final c = await controller(manyBad(3));
      await c.generateConfig();
      final screen = _ScreenLike(home);
      addTearDown(screen.dispose);
      final e0 = rejectS(c, 0);
      starts = [() => e0];
      checks = [
        () {
          CoreRejectState.I.cancelRun();
          return rejectS(c, 1);
        },
      ];
      final run = await runCoreRejectGuard(
        home: home,
        sub: c,
        rebuildAndSave: c.generateConfig,
      );
      expect(run!.outcome, CoreRejectOutcome.stoppedByUser);
      expect(run.error, isEmpty);
      expect(screen.shown, hasLength(1));
      expect(screen.shown.single, contains('bad uuid S0'));
    });
  });
}
