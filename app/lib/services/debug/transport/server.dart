import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../../app_log.dart';
import '../../settings_storage.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../handlers/action.dart';
import '../handlers/assistant.dart';
import '../handlers/backup.dart';
import '../handlers/chains.dart';
import '../handlers/directions.dart';
import '../handlers/config.dart';
import '../handlers/core_reject.dart';
import '../handlers/device.dart';
import '../handlers/diag.dart';
import '../handlers/files.dart';
import '../handlers/folders.dart';
import '../handlers/logs.dart';
import '../handlers/mixins.dart';
import '../handlers/help.dart';
import '../handlers/nodes.dart';
import '../handlers/ping.dart';
import '../handlers/impair.dart';
import '../handlers/pool.dart';
import '../handlers/profiler.dart';
import '../handlers/usage.dart';
import '../handlers/nudges.dart';
import '../handlers/taildrop.dart';
import '../handlers/rules.dart';
import '../handlers/settings.dart';
import '../handlers/state.dart';
import '../handlers/subs.dart';
import '../handlers/warp.dart';
import '../handlers/warp_quick.dart';
import '../handlers/wifi_history.dart';
import '../../usage_stats/usage_events.dart';
import 'config.dart';
import 'middleware/access_log.dart';
import 'middleware/auth.dart';
import 'middleware/error_mapper.dart';
import 'middleware/host_check.dart';
import 'middleware/timeout.dart';
import 'pipeline.dart';
import 'request.dart';
import 'response.dart';
import 'router.dart';

/// Точка входа Debug API. Синглтон — один сервер на приложение.
/// Wires вместе [Router], [Middleware] pipeline и [HttpServer].
///
/// Lifecycle:
/// * `start(config, ctx)` — bind на `127.0.0.1:port`, accept connections
/// * `stop()` — force-close сервера, in-flight responses обрываются
/// * `restartFromSettings(ctx)` — читает `SettingsStorage.debug_*` и
///   запускает/останавливает/рестартит согласно состоянию
///
/// Thread-safety: внутри event loop'а Dart, весь state под одним
/// "потоком" — mutex не нужен.
class DebugServer {
  DebugServer._();
  static final DebugServer I = DebugServer._();

  HttpServer? _server;
  DebugServerConfig? _config;
  DebugContext? _context;
  Router? _router;
  List<Middleware>? _pipeline;

  /// §786 — поколение [restartFromSettings]: новый вызов или [stop] снимают
  /// ждущие повторы привязки прежнего.
  int _generation = 0;

  /// §786 — повторы привязки, пока порт держит движок прежнего окна того же
  /// процесса (Back и сразу повторное открытие: старый движок отключается
  /// после старта нового).
  static const _bindRetries = 10;
  static const _bindRetryDelay = Duration(seconds: 1);

  bool get running => _server != null;
  int get port => _config?.port ?? 0;

  /// Биндит сервер на `127.0.0.1:config.port`. При активном предыдущем
  /// инстансе сначала [stop]. Бросает [SocketException] если порт занят.
  Future<void> start(DebugServerConfig config, DebugContext context) async {
    await stop();

    if (config.token.isEmpty) {
      AppLog.I.warning('Debug API: token empty — refusing to start');
      return;
    }

    final router = buildDebugRouter();
    final pipeline = _buildPipeline(config);

    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      config.port,
    );

    _server = server;
    _config = config;
    // Handlers видят config через context.config — сервер на старте
    // инжектит его в контекст. Bootstrap создаёт context без config
    // (ещё не знает порт/токен); они подмешиваются здесь.
    _context = context.withConfig(config);
    _router = router;
    _pipeline = pipeline;

    AppLog.I.info('Debug API: listening on 127.0.0.1:${config.port}');

    server.listen(
      _onRequest,
      onError: (Object e, StackTrace st) {
        AppLog.I.error('Debug API listen: $e');
      },
      cancelOnError: false,
    );
  }

  Future<void> stop() async {
    _generation++;
    final s = _server;
    if (s == null) return;
    _server = null;
    _config = null;
    _context = null;
    _router = null;
    _pipeline = null;
    try {
      await s.close(force: true);
      AppLog.I.info('Debug API: stopped');
    } catch (e) {
      AppLog.I.warning('Debug API: stop error: $e');
    }
  }

  /// Перечитывает `debug_enabled/port/token` из [SettingsStorage] и
  /// приводит сервер в соответствие: start/stop/rebind. Вызывается
  /// из `main.dart` на старте и из App Settings toggle/port-change.
  Future<void> restartFromSettings(DebugContext context) async {
    final enabled = await SettingsStorage.getDebugEnabled();
    if (!enabled) {
      await stop();
      return;
    }
    final port = await SettingsStorage.getDebugPort();
    final token = await SettingsStorage.getDebugToken();
    await startRetrying(DebugServerConfig(port: port, token: token), context);
  }

  /// [start] с повторами, пока порт занят (§786): до [retries] повторов через
  /// [retryDelay]. Новый вызов или [stop] за время ожидания снимают повторы.
  /// Ошибки пишет в журнал, не бросает.
  Future<void> startRetrying(
    DebugServerConfig config,
    DebugContext context, {
    int retries = _bindRetries,
    Duration retryDelay = _bindRetryDelay,
  }) async {
    final port = config.port;
    for (var attempt = 0;; attempt++) {
      try {
        await start(config, context);
        return;
      } on SocketException catch (e) {
        if (attempt >= retries) {
          AppLog.I.error('Debug API: bind failed on :$port — ${e.message}');
          return;
        }
        if (attempt == 0) {
          AppLog.I.warning(
              'Debug API: port $port busy — retrying (${e.message})');
        }
        // `start` уже снял прежний сервер (`stop` поднял поколение): ждём и
        // повторяем, если за это время не было нового вызова или остановки.
        final gen = _generation;
        await Future<void>.delayed(retryDelay);
        if (gen != _generation) return;
      } catch (e) {
        AppLog.I.error('Debug API: start failed — $e');
        return;
      }
    }
  }

  /// 32-hex token через [Random.secure] (128 bits).
  static String generateToken() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  List<Middleware> _buildPipeline(DebugServerConfig config) {
    // Порядок: внешний → внутренний.
    // errorMapper — самый внешний, ловит всё включая accessLog crash'и.
    // accessLog — после errorMapper чтобы видеть финальный статус.
    // hostCheck — дёшево, рано отрезаем rebind.
    // auth — после hostCheck (не мучаем auth если запрос уже отклонён).
    // timeout — обёртывает handler, не должен мешать 401/403 ответам.
    return [
      errorMapper,
      accessLog(),
      hostCheck,
      auth(
        token: config.token,
        unauthenticatedPaths: config.unauthenticatedPaths,
      ),
      // Статистика использования: запрос, прошедший проверку (856) — только
      // счёт, без пути и содержимого.
      (req, ctx, next) {
        usageEvent(856);
        return next();
      },
      timeoutMiddleware(config.requestTimeout, perPath: {
        '/taildrop/send': config.requestTimeout > kTaildropSendRequestTimeout
            ? config.requestTimeout
            : kTaildropSendRequestTimeout,
        '/warp/quick': config.requestTimeout > kWarpQuickRequestTimeout
            ? config.requestTimeout
            : kWarpQuickRequestTimeout,
      }),
    ];
  }

  Future<void> _onRequest(HttpRequest raw) async {
    final cfg = _config;
    final ctx = _context;
    final router = _router;
    final pipeline = _pipeline;
    if (cfg == null || ctx == null || router == null || pipeline == null) {
      // Сервер остановлен между accept'ом и обработкой — закрываем соединение.
      await raw.response.close().catchError((_) {});
      return;
    }

    DebugResponse resp;
    try {
      final req = await DebugRequest.from(raw, maxBodyBytes: cfg.maxBodyBytes);
      resp = await runPipeline(req, ctx, pipeline, router.handle);
    } on DebugError catch (e) {
      // Ошибки из DebugRequest.from (PayloadTooLarge и т.п.) — pipeline
      // ещё не начался, errorMapper не сработал. Логируем вручную чтобы
      // line matched access_log middleware formatu — иначе эти ошибки
      // были бы невидимы в AppLog.
      AppLog.I.warning(
        '[debug-api] ${raw.method} ${raw.uri.path} → ${e.status} (pre-pipeline)',
      );
      resp = ErrorResponse(e);
    } catch (e, st) {
      AppLog.I.error(
        '[debug-api] ${raw.method} ${raw.uri.path} → 500 (pre-pipeline): $e\n$st',
      );
      resp = ErrorResponse(InternalError('$e'));
    }

    try {
      await resp.writeTo(raw.response);
    } catch (e) {
      // Клиент отвалился мид-запись — ничего не делаем, connection закрыт.
      AppLog.I.debug('Debug API: write failed — $e');
    }
  }
}

/// Таблица префиксов Debug API. `DebugServer` и `/help`-тест читают одну.
Router buildDebugRouter() {
  return Router()
    ..mount('/ping', pingHandler)
    ..mount('/help', helpHandler)
    ..mount('/state', stateHandler)
    ..mount('/device', deviceHandler)
    ..mount('/config', configHandler)
    ..mount('/pool', poolHandler) // §208 — снапшот пула round_robin
    ..mount('/impair', impairHandler) // §762 — линия outbound impair
    ..mount('/logs', logsHandler)
    ..mount('/action', actionHandler)
    ..mount('/files', filesHandler)
    ..mount('/diag', diagHandler)
    ..mount('/backup', backupHandler)
    ..mount('/rules', rulesHandler)
    ..mount('/subs', subsHandler)
    // Фича 478 — узел глазами эмиттера: ссылка, как у Copy link.
    ..mount('/nodes', nodesHandler)
    ..mount('/directions', directionsHandler) // §238 — Направления роутинга §125
    ..mount('/chains', chainsHandler) // §393 C — источники-цепочки SPEC 110
    ..mount('/mixins', mixinsHandler) // §704 — миксины итогового конфига
    ..mount('/folders', foldersHandler) // §238 — папки серверов §234
    // Фича 478 — страховка «отказ ядра выключает узел»: фаза автомата,
    // вердикты, плашка и диалог предела наблюдаемы и управляемы снаружи.
    ..mount('/core_reject', coreRejectHandler)
    ..mount('/warp', warpHandler)
    // WARP quick start headless (`Auto` tab of Get WARP); longest prefix wins.
    ..mount('/warp/quick', warpQuickHandler)
    ..mount('/settings', settingsHandler)
    ..mount('/wifi_history', wifiHistoryHandler)
    ..mount('/profiler', profilerHandler)
    ..mount('/nudges', nudgesHandler) // §357 — тест nudges-ленты
    ..mount('/usage', usageHandler) // статистика использования
    ..mount('/taildrop', taildropHandler) // §707 итер. 5 — Taildrop узлов
    // §750 — функции ИИ-ассистента: проверка адреса, выходы, подключения.
    ..mount('/assistant', assistantHandler);
}

