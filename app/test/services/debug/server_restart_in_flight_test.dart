import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/debug/bootstrap.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/transport/server.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/settings_storage_keys.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/services/workspaces/workspace_controller.dart';

import '../../parser/engine_test_setup.dart';
import '../../storage_migration/golden_harness.dart';

/// 031 — перезапуск сервера посреди запроса. `POST /backup/import` пересоздаёт
/// главный экран, а тот на старте снова применяет настройки Debug API. Ответ на
/// идущий запрос обязан дойти и тогда, когда настройки сменились.
void main() {
  setUpAll(loadEngineSections);

  const token = 'test-token-abc';
  late StorageSandbox box;
  late int port;

  Future<int> freePort() async {
    for (var p = 30000 + DateTime.now().microsecondsSinceEpoch % 9000;; p++) {
      try {
        final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, p);
        await s.close();
        return p;
      } on SocketException {
        continue;
      }
    }
  }

  setUp(() async {
    box = await StorageSandbox.create();
    // Тестовая привязка подменяет HttpClient ответом 400 — нужен настоящий.
    HttpOverrides.global = null;
    await TemplateLoader.load();
    port = await freePort();
    await SettingsStorage.setDebugEnabled(true);
    await SettingsStorage.setDebugPort(port);
    await SettingsStorage.setDebugToken(token);
    await applyDebugApiSettings();
  });

  tearDown(() async {
    await DebugServer.I.stop();
    await SettingsStorage.settleSavesForTesting();
    await box.dispose();
  });

  Future<(int, Map<String, dynamic>)> call(
    String method,
    String path, {
    Object? body,
    int? onPort,
    String auth = token,
  }) async {
    final client = HttpClient();
    try {
      final req = await client.openUrl(
          method, Uri.parse('http://127.0.0.1:${onPort ?? port}$path'));
      req.headers.set('authorization', 'Bearer $auth');
      if (body != null) req.write(jsonEncode(body));
      final resp = await req.close();
      final text = await resp.transform(utf8.decoder).join();
      return (resp.statusCode, jsonDecode(text) as Map<String, dynamic>);
    } finally {
      client.close(force: true);
    }
  }

  /// Импорт, при котором пересоздание сцены делает то же, что новый
  /// `HomeScreen.initState`: публикует контроллер подписок и применяет
  /// настройки Debug API ([settings] — сменить их перед этим). С `rebuild=true`
  /// запрос ждёт новый контроллер, и перезапуск приходит до ответа.
  Future<(int, Map<String, dynamic>)> importWithRemount(
      {Future<void> Function()? settings,
      Map<String, String> vars = const {}}) async {
    final applied = Completer<void>();
    void onRemount() {
      if (applied.isCompleted) return;
      DebugRegistry.I.sub = null;
      Timer.run(() async {
        final sub = SubscriptionController();
        await sub.init();
        DebugRegistry.I.sub = sub;
      });
      applied.complete(() async {
        await settings?.call();
        await applyDebugApiSettings();
      }());
    }

    WorkspaceController.I.addListener(onRemount);
    try {
      final r = await call('POST', '/backup/import?rebuild=true', body: {
        'storage': {
          'storage_version': kStorageVersion,
          'vars': {'log_level': 'info', ...vars},
        },
      });
      await applied.future;
      return r;
    } finally {
      WorkspaceController.I.removeListener(onRemount);
      DebugRegistry.I.sub = null;
    }
  }

  void expectApplied((int, Map<String, dynamic>) r) {
    expect(r.$1, 200, reason: '${r.$2}');
    expect((r.$2['applied'] as Map)['remounted'], isTrue);
  }

  test('импорт с полной заменой — ответ доходит, сервер не перезапускается',
      () async {
    final stopped = AppLog.I.entries
        .where((e) => e.message.contains('Debug API: stopped'))
        .length;
    expectApplied(await importWithRemount());
    expect(await SettingsStorage.getVar('log_level', ''), 'info');
    expect(
        AppLog.I.entries
            .where((e) => e.message.contains('Debug API: stopped'))
            .length,
        stopped);
    expect((await call('GET', '/ping')).$1, 200);
  });

  test('сменился порт — ответ доходит, дальше отвечает новый', () async {
    final next = await freePort();
    expectApplied(await importWithRemount(
        settings: () => SettingsStorage.setDebugPort(next)));
    expect((await call('GET', '/ping', onPort: next)).$1, 200);
    await expectLater(call('GET', '/ping'), throwsA(isA<SocketException>()));
  });

  test('порт и токен принёс сам файл — ответ доходит, дальше отвечает новый',
      () async {
    final next = await freePort();
    expectApplied(await importWithRemount(vars: {
      'debug_enabled': 'true',
      'debug_port': '$next',
      'debug_token': 'from-file',
    }));
    expect(
        (await call('GET', '/state/storage', onPort: next, auth: 'from-file'))
            .$1,
        200);
    await expectLater(call('GET', '/ping'), throwsA(isA<SocketException>()));
  });

  test('сменился токен — ответ доходит, старый токен больше не годен',
      () async {
    expectApplied(await importWithRemount(
        settings: () => SettingsStorage.setDebugToken('other-token')));
    expect((await call('GET', '/state/storage')).$1, 401);
    expect((await call('GET', '/state/storage', auth: 'other-token')).$1, 200);
  });

  test('API выключен — ответ доходит, порт закрыт', () async {
    expectApplied(await importWithRemount(
        settings: () => SettingsStorage.setDebugEnabled(false)));
    expect(DebugServer.I.running, isFalse);
    await expectLater(call('GET', '/ping'), throwsA(isA<SocketException>()));
  });

  // Поток событий сам не кончается: остановка его не ждёт, а рвёт.
  test('открытый поток событий остановку не держит', () async {
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final req = await client
        .openUrl('GET', Uri.parse('http://127.0.0.1:$port/profiler/live/stream'));
    req.headers.set('authorization', 'Bearer $token');
    // Заголовки уходят с первым событием; начало потока видно по журналу.
    final ended = req
        .close()
        .then((r) => r.drain<void>())
        .then((_) => 'ended', onError: (_) => 'dropped');
    while (!AppLog.I.entries
        .any((e) => e.message.contains('GET /profiler/live/stream → 200'))) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await DebugServer.I.stop().timeout(const Duration(seconds: 5));
    await ended.timeout(const Duration(seconds: 5));
  });

  // Вторая смена настроек, пока первая ждёт идущий запрос: побеждает последняя.
  test('две смены порта подряд — слушает только последний', () async {
    final first = await freePort();
    final second = await freePort().then((p) => p == first ? p + 1 : p);
    expectApplied(await importWithRemount(settings: () async {
      await SettingsStorage.setDebugPort(first);
      final superseded = applyDebugApiSettings();
      await SettingsStorage.setDebugPort(second);
      unawaited(superseded);
    }));
    expect((await call('GET', '/ping', onPort: second)).$1, 200);
    await expectLater(
        call('GET', '/ping', onPort: first), throwsA(isA<SocketException>()));
  });
}
