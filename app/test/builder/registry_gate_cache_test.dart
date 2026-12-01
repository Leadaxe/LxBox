// §772 (волна 3) — кэш чистого вердикта гарда и копия вложенных карт emit.
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/singbox_entry.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/models/tls_spec.dart';
import 'package:lxbox/services/builder/registry_gate.dart';

import '../parser/engine_test_setup.dart';

Map<String, dynamic> _vless(String tag, {Object? flow}) => {
      'type': 'vless',
      'tag': tag,
      'server': 'h.example',
      'server_port': 443,
      'uuid': '11111111-2222-3333-4444-555555555555',
      'flow': ?flow,
      'tls': {'enabled': true, 'server_name': 'h.example'},
    };

/// Тело с полем, которому нужна версия ядра новее 1.10.0 (`min_core`).
Map<String, dynamic> _tuicBody() => {
      'type': 'tuic',
      'tag': 't',
      'server': 'h.example',
      'server_port': 443,
      'uuid': '11111111-2222-3333-4444-555555555555',
      'password': 'p',
      'tls': {'enabled': true, 'server_name': 'h.example', 'alpn': ['h3']},
    };

RegistryGateReport _gate(List<Map<String, dynamic>> bodies, String core,
        RegistryGateCache? cache) =>
    applyRegistryGate([for (final b in bodies) Outbound(b)],
        coreVersion: core, cache: cache);

void main() {
  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  test('чистое тело попадает в кэш, грязное — нет', () {
    final cache = RegistryGateCache();
    _gate([_vless('a'), _vless('b', flow: 'junk-flow')], '', cache);
    expect(cache.length, 1);
  });

  test('с кэшем и без — тот же отчёт и те же тела, на первой и второй сборке',
      () {
    final cache = RegistryGateCache();
    for (final core in ['', '1.10.0', '', '1.14.6-lx.41']) {
      for (var round = 0; round < 2; round++) {
        final a = [_vless('a'), _vless('b', flow: 'junk-flow'), _tuicBody()];
        final b = [_vless('a'), _vless('b', flow: 'junk-flow'), _tuicBody()];
        final ra = _gate(a, core, cache);
        final rb = _gate(b, core, null);
        expect(ra.warnings, rb.warnings, reason: 'core=$core round=$round');
        expect(ra.dropped.map((e) => e.tag), rb.dropped.map((e) => e.tag));
        expect(a, b, reason: 'core=$core round=$round');
      }
    }
  });

  test('ключ — окружение: тело, чистое при одной версии ядра, судится заново '
      'при другой', () {
    final cache = RegistryGateCache();
    _gate([_tuicBody()], '', cache);
    final withCache = _gate([_tuicBody()], '1.10.0', cache);
    final plain = _gate([_tuicBody()], '1.10.0', null);
    expect(withCache.warnings, plain.warnings);
    expect(withCache.dropped.length, plain.dropped.length);
  });

  test('правка узла меняет ключ', () {
    final cache = RegistryGateCache();
    _gate([_vless('a')], '', cache);
    final edited = _vless('a', flow: 'junk-flow');
    final withCache = _gate([edited], '', cache);
    final plain = _gate([_vless('a', flow: 'junk-flow')], '', null);
    expect(withCache.warnings, plain.warnings);
    expect(withCache.warnings, isNotEmpty);
  });

  test('вытеснение: остаются только ключи последнего вызова', () {
    final cache = RegistryGateCache();
    _gate([_vless('a'), _vless('b')], '', cache);
    expect(cache.length, 2);
    _gate([_vless('a')], '', cache);
    expect(cache.length, 1);
  });

  test('sameJsonOrdered различает порядок ключей и тип числа', () {
    expect(sameJsonOrdered({'a': 1, 'b': 2}, {'a': 1, 'b': 2}), isTrue);
    expect(sameJsonOrdered({'a': 1, 'b': 2}, {'b': 2, 'a': 1}), isFalse);
    expect(sameJsonOrdered({'a': 1}, {'a': 1.0}), isFalse);
    expect(sameJsonOrdered([1, 'x', null], [1, 'x', null]), isTrue);
    expect(sameJsonOrdered({'a': [1]}, {'a': [1, 2]}), isFalse);
  });

  test('emit: Map-значения passthrough TLS не общие с моделью', () {
    final ech = <String, dynamic>{
      'enabled': true,
      'config': ['x'],
    };
    final tls = TlsSpec(enabled: true, passthrough: {'ech': ech});
    final a = tls.toSingbox();
    final b = tls.toSingbox();
    expect(identical(a['ech'], ech), isFalse);
    expect(identical(a['ech'], b['ech']), isFalse);
    expect(identical((a['ech'] as Map)['config'], ech['config']), isFalse);
    (a['ech'] as Map)['enabled'] = false;
    expect(ech['enabled'], isTrue);
  });

  test('emit: Map-значения tlsExtra masque не общие с моделью', () {
    final extra = <String, Object>{
      'utls': {'enabled': true},
    };
    final s = MasqueSpec(
      id: 'm',
      tag: 'm',
      label: 'm',
      server: 'h.example',
      port: 443,
      rawSource: '',
      privateKeyDer: '',
      publicKeyDer: '',
      localAddresses: const ['172.16.0.2/32'],
      tlsExtra: extra,
    );
    final m = s.emit(TemplateVars.empty).map;
    final tls = m['tls'] as Map;
    expect(identical(tls['utls'], extra['utls']), isFalse);
  });
}
