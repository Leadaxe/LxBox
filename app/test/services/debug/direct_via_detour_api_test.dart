import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/contract/errors.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/folders.dart';
import 'package:lxbox/services/debug/handlers/nodes.dart';
import 'package:lxbox/services/debug/handlers/subs.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../../parser/engine_test_setup.dart';

Map<String, dynamic> _ts(String tag,
        {Map<String, dynamic> body = const {}, bool detour = true}) =>
    {
      'kind': 'server',
      'id': 's-$tag',
      'tag': tag,
      'enabled': true,
      'origin': {
        'kind': 'singbox',
        'raw': jsonEncode({'type': 'tailscale', 'tag': tag, ...body}),
      },
      if (detour) 'detour': {'tag': 'jump'},
    };

/// `PATCH /nodes/{tag}` `{"direct_via_detour": ...}`.
void main() {
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const native = MethodChannel('com.leadaxe.lxbox/methods');
  late Directory tmp;
  late SubscriptionController sub;

  setUpAll(loadEngineSections);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_direct_api_');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => tmp.path);
    messenger.setMockMethodCallHandler(native, (_) async => null);
    await File('${tmp.path}/lxbox_settings.json').writeAsString(jsonEncode({
      'storage_version': 4,
      'directions_migrated': true,
      'directions': [const Direction(tag: 'vpn-1', label: 'Main').toJson()],
      'sources': [
        _ts('ts'),
        _ts('ts-port', body: {'listen_port': 41641}),
        _ts('ts-relay', body: {'relay_server_port': 40000}),
        _ts('ts-relay-zero', body: {'relay_server_port': 0}),
        _ts('ts-port-zero', body: {'listen_port': 0}),
        _ts('ts-json', body: {
          'wireguard_dialer': {'detour': 'jump'},
        }),
        _ts('ts-plain', detour: false),
        {
          'kind': 'server',
          'id': 's-jump',
          'enabled': true,
          'origin': {
            'kind': 'uri',
            'raw': 'vless://11111111-1111-1111-1111-111111111111@j.example:443'
                '?type=ws&security=tls#jump',
          },
        },
        {
          'kind': 'folder',
          'id': 'f1',
          'name': 'F',
          'enabled': true,
          'detour': {'tag': 'jump'},
          'nodes': [_ts('m-ts', detour: false)],
        },
      ],
    }));
    SettingsStorage.resetCacheForTesting();
    sub = SubscriptionController();
    await sub.init();
    await sub.rehydrationDone;
    DebugRegistry.I.sub = sub;
  });

  tearDown(() async {
    DebugRegistry.I.sub = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(native, null);
    try {
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    } catch (_) {}
  });

  Future<Map<String, dynamic>> call(String method, String path,
      [Object? body]) async {
    final ctx = DebugContext(
        registry: DebugRegistry.I, appStartedAt: DateTime.utc(2027, 1, 2));
    final req = DebugRequest.forTest(
        method: method,
        path: path,
        body: body == null ? const [] : utf8.encode(jsonEncode(body)));
    final handler = switch (path.split('/')[1]) {
      'subs' => subsHandler,
      'folders' => foldersHandler,
      _ => nodesHandler,
    };
    return ((await handler(req, ctx)) as JsonResponse).body
        as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> patch(String tag, Object? on) =>
      call('PATCH', '/nodes/$tag', {kDirectViaDetourKey: on});

  Future<String> refused(String tag, Object? on) async {
    try {
      await patch(tag, on);
    } on DebugError catch (e) {
      return '${e.status} ${e.message}';
    }
    fail('$tag → $on was saved');
  }

  Future<Object?> read(String tag) async {
    if (tag == 'm-ts') {
      final f = await call('GET', '/folders/f1');
      return ((f['members'] as List).single as Map)[kDirectViaDetourKey];
    }
    return (await call('GET', '/subs/s-$tag'))[kDirectViaDetourKey];
  }

  for (final tag in ['ts', 'm-ts']) {
    test('$tag: поставить, прочитать, снять; на диске только true', () async {
      Future<bool> onDisk() async =>
          (await File('${tmp.path}/lxbox_settings.json').readAsString())
              .contains(kDirectViaDetourKey);
      expect(await read(tag), isFalse);
      final set = await patch(tag, true);
      expect(set[kDirectViaDetourKey], isTrue);
      expect(set.containsKey('warning'), isFalse);
      expect(await read(tag), isTrue);
      expect(await onDisk(), isTrue);
      await patch(tag, false);
      expect(await read(tag), isFalse);
      expect(await onDisk(), isFalse);
    });
  }

  test('отказ — с причиной экрана; снять можно и тогда', () async {
    for (final tag in ['ts-port', 'ts-relay', 'ts-relay-zero']) {
      expect(await refused(tag, true),
          allOf(startsWith('400'), contains('Not available with a listening port')));
      expect((await patch(tag, false))[kDirectViaDetourKey], isFalse);
    }
    expect((await patch('ts-port-zero', true))[kDirectViaDetourKey], isTrue);
    expect(await refused('ts-json', true),
        allOf(startsWith('400'), contains('Set in JSON')));
    expect(await refused('jump', true),
        allOf(startsWith('400'), contains('only for Tailscale')));
    expect(await refused('ts', 'yes'), startsWith('400'));
    expect(await refused('ts', null), startsWith('400'));
    expect(await refused('nope', true), startsWith('404'));
    expect((await call('GET', '/subs/s-jump')).containsKey(kDirectViaDetourKey),
        isFalse);
  });

  test('без detour сохраняется с предупреждением', () async {
    expect((await patch('ts-plain', true))['warning'], contains('no detour'));
    expect(await read('ts-plain'), isTrue);
  });
}
