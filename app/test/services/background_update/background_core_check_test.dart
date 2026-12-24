// Задача 818, решение владельца 22.12.2026 — проба ядром перед перезапуском
// из прохода обновления при закрытом окне. Цикл выключения узлов — тот же,
// что у перезапуска из окна (`healReloadRefusal`), здесь — без окна:
// реальных стартов нет, на месте вопроса предела — Stop.
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/services/background_update/background_pass.dart';
import 'package:lxbox/services/background_update/background_update_bridge.dart';
import 'package:lxbox/services/core_reject/core_reject_guard.dart';
import 'package:lxbox/services/core_reject/core_reject_state.dart';
import 'package:lxbox/vpn/box_vpn_client.dart' show CoreCheck;
import 'package:lxbox/vpn/platform_channels.dart';

/// Теги сборки — только ключи: значения автомату не нужны.
class _Tags extends MapBase<String, NodeSpec> {
  _Tags(this.live);
  final List<String> live;
  @override
  NodeSpec? operator [](Object? key) => null;
  @override
  void operator []=(String key, NodeSpec value) {}
  @override
  void clear() {}
  @override
  Iterable<String> get keys => live;
  @override
  NodeSpec? remove(Object? key) => null;
}

/// Подписка с узлами [live]; ядро отвергает узлы из [bad].
class _Sub extends SubscriptionController {
  _Sub(List<String> tags) : live = [...tags];
  final List<String> live;
  final disabledTags = <String>[];
  var builds = 0;

  String get config => jsonEncode({
        'outbounds': [
          for (final t in live) {'type': 'vless', 'tag': t},
        ],
      });

  @override
  Future<String?> generateConfig() async {
    builds++;
    return config;
  }

  @override
  Map<String, NodeSpec> get lastEmittedTagMap => _Tags(live);

  @override
  Future<CoreRejectNodeRef?> disableNodeByCoreTag(
      String tag, String reason) async {
    if (!live.remove(tag)) return null;
    disabledTags.add(tag);
    return CoreRejectNodeRef(sourceId: 'sub', nodeKey: tag);
  }
}

/// Ядро: отказ по первому негодному живому узлу.
Future<CoreCheck?> Function(String) _core(_Sub sub, Map<String, String> bad,
        {List<String>? seen}) =>
    (config) async {
      seen?.add(config);
      for (final t in sub.live) {
        final r = bad[t];
        if (r != null) {
          return CoreCheck(
              ok: false,
              error:
                  'initialize outbound[${sub.live.indexOf(t)}] vless[$t]: $r');
        }
      }
      return const CoreCheck(ok: true);
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(CoreRejectState.I.resetForTest);

  test('ядро приняло — конфиг тот же, без пересборки', () async {
    final sub = _Sub(['A', 'B']);
    final r = await checkBeforeBackgroundReload(
        sub: sub, config: sub.config, check: _core(sub, const {}));
    expect(r.config, sub.config);
    expect(r.disabled, isEmpty);
    expect(r.refusal, isNull);
    expect(sub.builds, 0);
  });

  test('отвергнутые узлы выключены, чистый конфиг идёт в перезапуск',
      () async {
    final sub = _Sub(['A', 'B', 'C', 'D']);
    final seen = <String>[];
    final r = await checkBeforeBackgroundReload(
      sub: sub,
      config: sub.config,
      check: _core(sub, const {'B': 'bad key', 'D': 'bad sni'}, seen: seen),
    );
    expect(sub.disabledTags, ['B', 'D']);
    expect(r.refusal, isNull);
    expect(r.config, sub.config); // без B и D
    expect(jsonDecode(r.config!)['outbounds'], hasLength(2));
    expect([for (final d in r.disabled) d.tag], ['B', 'D']);
    // Последняя проба — ровно того конфига, что уйдёт в перезапуск.
    expect(seen.last, r.config);
  });

  test('отказ не про узел — конфиг не применяется, причина сохраняется',
      () async {
    final sub = _Sub(['A']);
    final r = await checkBeforeBackgroundReload(
      sub: sub,
      config: sub.config,
      check: (_) async =>
          const CoreCheck(ok: false, error: 'listen tcp :2080: in use'),
    );
    expect(r.config, isNull);
    expect(r.refusal, 'listen tcp :2080: in use');
    expect(r.disabled, isEmpty);
    expect(sub.disabledTags, isEmpty);
  });

  test('ядро не ответило — конфиг не применяется, причины нет', () async {
    final sub = _Sub(['A']);
    final r = await checkBeforeBackgroundReload(
        sub: sub, config: sub.config, check: (_) async => null);
    expect(r.config, isNull);
    expect(r.refusal, isNull);
  });

  test('предел кругов: без окна ответ Stop — не применяется, узлы выключены',
      () async {
    final tags = [for (var i = 0; i < 13; i++) 'N$i'];
    final sub = _Sub(tags);
    final r = await checkBeforeBackgroundReload(
      sub: sub,
      config: sub.config,
      check: _core(sub, {for (final t in tags) t: 'bad $t'}),
    );
    expect(r.config, isNull);
    expect(r.refusal, isNotEmpty);
    expect(r.disabled, isEmpty);
    expect(sub.disabledTags, hasLength(kCoreRejectRoundLimit + 1));
    expect(CoreRejectState.I.promptPending, isFalse);
  });

  test('итог прохода доходит до окна: плашка «N disabled» и причина',
      () async {
    final store = <String, Object?>{};
    const ch = MethodChannel(PlatformChannels.bgUpdate);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ch, (call) async {
      switch (call.method) {
        case 'setNotice':
          final a = (call.arguments as Map).cast<String, Object?>();
          store['coreReject'] = a['coreReject'];
          return null;
        case 'takeNotice':
          final m = {'servers': null, 'ruleSets': false, ...store};
          store.clear();
          return m;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(ch, null));

    await BackgroundUpdateBridge.setNotice(disabled: const [
      DisabledNode(
          tag: 'B',
          reason: 'bad key',
          ref: CoreRejectNodeRef(sourceId: 's1', nodeKey: 'k1')),
    ], refusal: 'port in use');
    await BackgroundUpdateBridge.restoreNotice();
    String? shown;
    BackgroundUpdateBridge.applyPendingNotice(onRefusal: (r) => shown = r);

    expect(shown, 'port in use');
    expect(CoreRejectState.I.bannerVisible, isTrue);
    expect(CoreRejectState.I.bannerOnRestart, isTrue);
    final node = CoreRejectState.I.bannerNodes.single;
    expect(node.tag, 'B');
    expect(node.reason, 'bad key');
    expect(node.ref, const CoreRejectNodeRef(sourceId: 's1', nodeKey: 'k1'));
  });
}
