// Фича 478 — старт, который ядро отвергло, без страховки окна (плитка, загрузка
// телефона, автоматизация): пересборка, выключение названных ядром узлов,
// запись конфига только после согласия ядра.
import 'dart:collection';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/services/background_update/start_repair.dart';
import 'package:lxbox/services/core_reject/core_reject_state.dart';
import 'package:lxbox/vpn/box_vpn_client.dart' show CoreCheck;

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

  const refused = 'initialize outbound[1] vless[B]: bad key';

  /// Починка; [disk] — конфиг, с которым был старт, сюда же идёт запись.
  Future<StartRepairResult> repair(
    _Sub sub,
    List<String> disk, {
    String error = refused,
    Future<CoreCheck?> Function(String)? check,
    bool saves = true,
    bool Function()? halted,
  }) =>
      repairRefusedStart(
        sub: sub,
        error: error,
        check: check ?? _core(sub, const {'B': 'bad key'}),
        matchesFile: (c) async => c == disk.last,
        save: (c) async {
          if (saves) disk.add(c);
          return saves;
        },
        halted: halted ?? () => false,
      );

  test('узел, названный ядром, выключен; записан принятый конфиг', () async {
    final sub = _Sub(['A', 'B', 'C']);
    final disk = [sub.config];
    final r = await repair(sub, disk);
    expect(r.ok, isTrue);
    expect(sub.disabledTags, ['B']);
    expect(r.disabled.map((d) => d.tag), ['B']);
    expect(disk, hasLength(2));
    expect(disk.last, sub.config);
  });

  test('на диске старый конфиг, пересобранный чист — выключать нечего',
      () async {
    final sub = _Sub(['A', 'C']);
    final disk = ['old'];
    final r = await repair(sub, disk);
    expect(r.ok, isTrue);
    expect(sub.disabledTags, isEmpty);
    expect(disk.last, sub.config);
  });

  test('отказ не про узел — ничего не выключено, диск прежний', () async {
    // `checkConfig` занятый порт пропускает: вердикт того же текста — отказ
    // самого старта, а не «принято».
    final sub = _Sub(['A', 'C']);
    final disk = [sub.config];
    const busy = 'start inbound/mixed[in]: listen tcp: address already in use';
    final r = await repair(sub, disk, error: busy);
    expect(r.ok, isFalse);
    expect(r.error, contains('address already in use'));
    expect(sub.disabledTags, isEmpty);
    expect(disk, hasLength(1));
  });

  test('ядро не ответило — диск прежний', () async {
    final sub = _Sub(['A', 'C']);
    final disk = ['old'];
    final r = await repair(sub, disk, check: (_) async => null);
    expect(r.ok, isFalse);
    expect(disk, ['old']);
  });

  test('конфиг не записался — старт не повторяется', () async {
    final sub = _Sub(['A', 'B']);
    final r = await repair(sub, [sub.config], saves: false);
    expect(r.ok, isFalse);
  });

  test('Stop во время проверки — конфиг не пишется', () async {
    final sub = _Sub(['A', 'C']);
    final disk = ['old'];
    var stopped = false;
    final r = await repair(sub, disk, halted: () => stopped,
        check: (_) async {
      stopped = true;
      return const CoreCheck(ok: true);
    });
    expect(r.ok, isFalse);
    expect(disk, ['old']);
  });
}
