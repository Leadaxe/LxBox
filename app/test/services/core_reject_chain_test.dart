// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/core_reject_verdict.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/services/core_reject/core_error_parse.dart';
import 'package:lxbox/services/core_reject/core_reject_chain.dart';
import 'package:lxbox/services/core_reject/core_reject_guard.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// Контракт 1.1.274 — отказ ядра из-за цепочки: выключается цепочка с причиной,
/// исправный сервер остаётся.
String _config({Map<String, Object?>? rewrite, bool viaGroup = false}) =>
    jsonEncode({
      'outbounds': [
        {'type': 'vless', 'tag': 'de'},
        {'type': 'shadowsocks', 'tag': 'q-ss'},
        {'type': 'selector', 'tag': 'g', 'outbounds': ['q-ss']},
        {
          'type': 'chain',
          'tag': 'c9',
          'outbounds': ['de', viaGroup ? 'g' : 'q-ss'],
          'rewrite': ?rewrite,
        },
      ],
    });

const _bad = 'initialize outbound[1] shadowsocks[q-ss]: unknown method: zzz';
const _rewrite = {
  'shadowsocks': {'method': 'zzz'}
};

/// Ядро: [refuse] — отказ на присланный конфиг.
class _Core implements CoreRejectHost {
  _Core(this.config, this.refuse, {this.bridge = true});

  String config;
  final String? Function(Map<String, dynamic> config) refuse;
  final bool bridge;
  final off = <String, String>{};

  Map<String, dynamic> get _doc => jsonDecode(config) as Map<String, dynamic>;
  CoreAttempt _answer(Map<String, dynamic> doc) {
    final e = refuse(doc);
    return e == null ? const CoreAttempt.accepted() : CoreAttempt.rejected(e);
  }

  @override
  Future<CoreAttempt> realStart() async => _answer(_doc);
  @override
  Future<CoreAttempt> check(String configJson) async => bridge
      ? _answer(jsonDecode(configJson) as Map<String, dynamic>)
      : const CoreAttempt.unavailable();
  @override
  Future<RebuiltConfig?> rebuild() async => RebuiltConfig.withConfigTags(
        configJson: config,
        configTags:
            CoreConfigTags.fromConfigJson(config, all: const {'de', 'q-ss'}),
      );
  @override
  Future<CoreRejectNodeRef?> disableNode(String tag, String reason) async {
    off[tag] = reason;
    config = jsonEncode({
      'outbounds': [
        for (final o in _doc['outbounds'] as List)
          if ((o as Map)['tag'] != tag) o,
      ],
    });
    return CoreRejectNodeRef(sourceId: 's', nodeKey: tag);
  }

  @override
  Future<CoreRejectPrompt> askKeepChecking(int disabledCount) async =>
      CoreRejectPrompt.stop;
  @override
  void onProgress(CoreRejectPhase phase, int round,
      {List<DisabledNode> disabledNodes = const []}) {}
}

bool _hasChain(Map<String, dynamic> doc) =>
    (doc['outbounds'] as List).any((o) => (o as Map)['type'] == 'chain');

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

void main() {
  test('отказ цепочки называет цепочку, а не сервер из текста', () {
    final sent = CoreConfigTags(
      all: const {'q-ss'},
      outbounds: [
        const CoreConfigEntry('q-ss', 'shadowsocks'),
        for (final t in ['c9', 'c9: position 1', 'endpoint[q-ss]: b'])
          CoreConfigEntry(t, 'chain'),
      ],
    );
    for (final (line, tag, text) in [
      ('FATAL[0000] create service: chain c9: position 0: outbound not found: x',
          'c9', 'position 0: outbound not found: x'),
      ('start or reload service: chain c9: at least 2 outbounds required', 'c9',
          'at least 2 outbounds required'),
      // Самый длинный тег из подходящих.
      ('chain c9: position 1: q-ss: decode shadowsocks options: bad',
          'c9: position 1', 'q-ss: decode shadowsocks options: bad'),
      ('FATAL[0000] chain endpoint[q-ss]: b: bad', 'endpoint[q-ss]: b', 'bad'),
      // Не цепочка, не наша, не в начале.
      ('FATAL[0000] chain q-ss: bad', null, ''),
      ('FATAL[0000] chain ghost: position 1: c9: bad', null, ''),
      ('initialize outbound[0] shadowsocks[q-ss]: chain c9: bad', 'q-ss',
          'chain c9: bad'),
      ('FATAL[0000] http_client[x]: chain c9: bad', null, ''),
    ]) {
      final r = parseCoreRejection(line, sent);
      expect(r?.tag, tag, reason: line);
      if (tag != null) expect(r!.reason, text, reason: line);
    }
  });

  test('chainOver: не первая позиция, сам или в группе', () {
    expect(chainOver(_config(), 'q-ss'), (chain: 'c9', rewrites: false));
    expect(chainOver(_config(rewrite: _rewrite, viaGroup: true), 'q-ss'),
        (chain: 'c9', rewrites: true));
    expect(chainOver(_config(rewrite: _rewrite), 'de'), isNull);
    final clean = jsonDecode(withoutChain(_config(), 'c9')) as Map;
    expect((clean['outbounds'] as List).last, {'type': 'direct', 'tag': 'c9'});
  });

  group('страховка', () {
    for (final viaGroup in [false, true]) {
      test('негодный rewrite: выключена цепочка (в группе: $viaGroup)',
          () async {
        final core = _Core(_config(rewrite: _rewrite, viaGroup: viaGroup),
            (doc) => _hasChain(doc) ? _bad : null);
        final run = await CoreRejectGuard(core).run();
        expect(run.outcome, CoreRejectOutcome.startedWithDisabled);
        expect(core.off, {'c9': 'q-ss: unknown method: zzz'});
      });
    }

    test('сервер негоден и сам: выключен он, цепочка остаётся', () async {
      final core = _Core(
          _config(rewrite: _rewrite),
          (doc) => (doc['outbounds'] as List)
                  .any((o) => (o as Map)['tag'] == 'q-ss')
              ? _bad
              : null);
      final run = await CoreRejectGuard(core).run();
      expect(run.started, isTrue);
      expect(core.off.keys, ['q-ss']);
    });

    test('значение не того типа: отказ цепочки, выключена она', () async {
      const text = 'position 1: q-ss: decode shadowsocks options: bad';
      final core = _Core(_config(rewrite: _rewrite),
          (doc) => _hasChain(doc) ? 'create service: chain c9: $text' : null);
      await CoreRejectGuard(core).run();
      expect(core.off, {'c9': text});
    });

    test('спросить нечем: цепочка — только с rewrite для типа узла', () async {
      for (final (rewrite, tag) in [
        (_rewrite, 'c9'),
        ({'vless': <String, Object?>{}}, 'q-ss'),
      ]) {
        final core =
            _Core(_config(rewrite: rewrite), (_) => _bad, bridge: false);
        await CoreRejectGuard(core).run();
        expect(core.off.keys.first, tag);
      }
    });
  });

  test('причина хранится, пока цепочка выключена и прежняя', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tmp = await Directory.systemTemp.createTemp('chain_reject_');
    addTearDown(() => tmp.delete(recursive: true));
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    SettingsStorage.resetCacheForTesting();
    const chain = SourceChain(
        tag: 'c9', hops: [NodeLink(tag: 'de'), NodeLink(tag: 'q-ss')]);
    await SettingsStorage.createChain(chain);
    Future<SourceChain> stored() async {
      SettingsStorage.resetCacheForTesting();
      return (await SettingsStorage.getChains()).single;
    }

    expect(await SettingsStorage.rejectChain('ghost', 'x'), isFalse);
    Future<SourceChain> rejected() async {
      expect(await SettingsStorage.rejectChain('c9', 'why'), isTrue);
      final c = await stored();
      expect([c.enabled, c.warnings.single.reason], [false, 'why']);
      return c;
    }

    final off = await rejected();
    await SettingsStorage.updateChain(chain.copyWith(enabled: false));
    expect((await stored()).warnings.single.reason, 'why');
    await SettingsStorage.updateChain(off.copyWith(enabled: true));
    expect((await stored()).warnings, isEmpty);
    await rejected();
    await SettingsStorage.updateChain(
        off.copyWith(hops: const [NodeLink(tag: 'de'), NodeLink(tag: 'nl')]));
    expect((await stored()).warnings, isEmpty);
  });
}
