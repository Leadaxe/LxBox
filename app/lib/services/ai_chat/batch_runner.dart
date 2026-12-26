import 'dart:convert';
import 'dart:typed_data';

import '../app_log.dart';
import '../debug/bootstrap.dart' show appStartedAt;
import '../debug/context.dart';
import '../debug/debug_registry.dart';
import '../debug/handlers/taildrop.dart' show kTaildropSendRequestTimeout;
import '../debug/handlers/vpn_wait.dart' show vpnWaitBudget;
import '../debug/handlers/warp_quick.dart' show kWarpQuickRequestTimeout;
import '../debug/transport/middleware/error_mapper.dart';
import '../debug/handlers/diagnostics.dart' show kDiagnosticsRequestTimeouts;
import '../debug/transport/middleware/timeout.dart';
import '../debug/transport/pipeline.dart';
import '../debug/transport/request.dart';
import '../debug/transport/response.dart';
import '../debug/transport/router.dart';
import '../debug/transport/server.dart' show buildDebugRouter;
import '../settings_storage.dart';
import 'api_call_class.dart';
import 'data_kinds.dart';
import 'secret_labels.dart';

/// Предел тела запроса — как у Debug API (`DebugServerConfig.maxBodyBytes`).
const int _kMaxRequestBytes = 1024 * 1024;

/// Предел тела одного ответа модели.
const int kAiMaxResultBytes = 1024 * 1024;

const Set<String> _kMethods = {'GET', 'POST', 'PUT', 'PATCH', 'DELETE'};

/// Поднимают ядро на сохранённом конфиге, сами его не пересобирают.
const Set<String> _kRestarts = {
  '/action/reload-vpn',
  '/action/reconnect',
  '/action/start-vpn',
  '/action/start-vpn-headless',
};

/// Вызов из пачки модели. [api] — путь с query, ключи в нём и в [body]
/// стоят метками.
final class AiCall {
  AiCall({
    required String method,
    required this.api,
    this.body,
    this.label = '',
  }) : method = method.trim().toUpperCase();

  static AiCall? fromJson(Object? j) {
    if (j is! Map) return null;
    final method = j['method'];
    final api = j['api'];
    if (method is! String || api is! String) return null;
    final label = j['label'];
    return AiCall(
      method: method,
      api: api.trim(),
      body: j['body'],
      label: label is String ? label : '',
    );
  }

  final String method;
  final String api;
  final Object? body;

  /// Подпись, которую написала модель.
  final String label;

  /// Путь без query — для класса, согласия и журнала.
  String get path => Uri.tryParse(api)?.path ?? api.split('?').first;

  AiCallClass get callClass => classifyAiCall(method, path);

  /// Почему вызов нельзя выполнить как написан; `null` — можно.
  String? get problem {
    if (!_kMethods.contains(method)) return 'unknown method: $method';
    final Uri uri;
    try {
      uri = Uri.parse(api);
      uri.queryParameters;
    } on FormatException catch (e) {
      return 'bad path: ${e.message}';
    } on ArgumentError catch (e) {
      return 'bad path: ${e.message}';
    }
    if (uri.hasScheme || uri.hasAuthority || !uri.path.startsWith('/')) {
      return 'path must start with "/", without host';
    }
    return null;
  }
}

/// Итог вызова: [body] уже с метками вместо ключей.
final class AiCallResult {
  const AiCallResult(this.status, this.body, {this.rebuild})
      : skipped = false,
        disable = null;
  const AiCallResult.skipped({this.rebuild})
      : status = 0,
        body = null,
        skipped = true,
        disable = null;

  /// Человек выбрал не удалять, а выключить: [r] — ответ выключения.
  const AiCallResult.disabled(({int status, Object? body}) r, {this.rebuild})
      : status = 0,
        body = null,
        skipped = false,
        disable = r;

  final int status;
  final Object? body;
  final bool skipped;

  /// Вместо удаления — выключение.
  final ({int status, Object? body})? disable;

  /// Пересборка конфига, которую приложение сделало рядом с этим вызовом.
  final ({int status, Object? body})? rebuild;

  /// Чтение ждёт согласия на вид данных: это не ошибка вызова.
  bool get needsConsent =>
      status == 403 &&
      switch (body) {
        {'error': 'consent_required'} => true,
        _ => false,
      };

  bool get ok => !skipped && (disable?.status ?? status) < 400;

  AiCallResult withRebuild(({int status, Object? body}) r) =>
      switch (disable) {
        final d? => AiCallResult.disabled(d, rebuild: r),
        _ when skipped => AiCallResult.skipped(rebuild: r),
        _ => AiCallResult(status, body, rebuild: r),
      };

  Map<String, Object?> toJson() => {
        'status': status,
        if (disable case final d?) ...{
          'skipped': true,
          'user_choice': 'disable',
          'deleted': false,
          'disable': {'status': d.status, 'body': d.body},
        } else if (skipped)
          'skipped': true
        else
          'body': body,
        if (rebuild case final r?)
          'rebuild': {'status': r.status, 'body': r.body},
      };
}

/// К созданному ключу: без этой строки помощница отвечает, что показать его не
/// может, — она видит только метку.
const kAiNewKeyNote =
    'Put the label into your answer exactly as it is: the app shows the person '
    'the real key in its place, with a Copy button. The key stays in this '
    'conversation on the phone until the person deletes it; it is not in the '
    'settings. The same label can be used in a server.';

/// Исполняет пачки вызовов Debug API теми же обработчиками, что и сервер,
/// без HTTP. Один экземпляр на разговор.
class AiBatchRunner {
  AiBatchRunner({
    required this.labels,
    required this.collectSecrets,
    DebugRegistry? registry,
    Router? router,
    this.maxResultBytes = kAiMaxResultBytes,
  })  : _registry = registry ?? DebugRegistry.I,
        _router = router ?? buildDebugRouter();

  final AiSecretLabels labels;

  /// Перед отправкой ответов в таблицу меток попадают ключи, которые
  /// появились после прошлой отправки.
  final Future<void> Function() collectSecrets;
  final int maxResultBytes;
  final DebugRegistry _registry;
  final Router _router;

  /// Модель записала конфиг целиком: пересборка его сотрёт, поэтому перед
  /// перезапуском она делается, только если после записи что-то меняли.
  bool _configWritten = false;

  /// Есть ли в пачке изменение: тогда вся она ждёт карточки.
  static bool needsCard(List<AiCall> calls) =>
      calls.any((c) => c.callClass != AiCallClass.read);

  static bool isDangerous(List<AiCall> calls) =>
      calls.any((c) => c.callClass == AiCallClass.dangerous);

  /// Отказ до исполнения и до карточки; `null` — пачку можно выполнять.
  /// Пачка чтений отказывается по вызовам — внутри [run].
  List<AiCallResult>? refuse(List<AiCall> calls, Set<AiDataKind> consent) {
    if (!needsCard(calls)) return null;
    for (var i = 0; i < calls.length; i++) {
      final r = _refusal(calls[i], consent, approved: true);
      if (r == null) continue;
      return [
        for (var k = 0; k < calls.length; k++)
          k == i ? r : const AiCallResult.skipped(),
      ];
    }
    return null;
  }

  /// Что можно выключить вместо удаления: подписка, свой сервер, сервер в
  /// папке, правило, направление, цепочка, группа, правка конфига, DNS-сервер, правило
  /// DNS. Ответ — где прочесть, включено ли оно.
  static final _switchable = RegExp(
      r'^/(?:(subs|rules)/([^/]+)|folders/([^/]+)/members/(\d+)|'
      r'(settings/dns_options/(?:servers|rules)|directions|chains|groups|mixins)/'
      r'([^/]+))$');

  /// Предложить ли «Выключить» вместо [c]: вещь есть, её можно выключить, и
  /// она включена. Не узнали — нет.
  Future<bool> canDisable(AiCall c) async {
    final m = _switchable.firstMatch(c.path);
    if (c.method != 'DELETE' || m == null) return false;
    try {
      final folder = m[3];
      final body = await read(folder == null ? c.path : '/folders/$folder');
      if (body is! Map) return false;
      if (m[5] != null) {
        // Запись пресета держит сам пресет, главное направление не выключить.
        return body['enabled'] == true &&
            !(m[5] == 'directions' && m[6] == 'vpn-1') &&
            body['kind'] != 'preset' &&
            (body['turn_off_needs_target'] != true ||
                Uri.parse(c.api).queryParameters.containsKey('target'));
      }
      if (folder == null) {
        final preset = body['preset'];
        if (preset is Map && preset['locked'] == true) return false;
        return body['enabled'] == true &&
            (m[1] == 'rules' ||
                const {'SubscriptionServers', 'UserServer'}
                    .contains(body['kind']));
      }
      final members = body['members'];
      final i = int.parse(m[4]!);
      return members is List &&
          i < members.length &&
          members[i] is Map &&
          (members[i] as Map)['enabled'] == true;
    } catch (_) {
      return false;
    }
  }

  AiCallResult? _refusal(
    AiCall c,
    Set<AiDataKind> consent, {
    required bool approved,
  }) {
    final problem = c.problem;
    if (problem != null) return AiCallResult(400, {'error': problem});
    for (final k in aiDataKindsOf(c.method, c.path)) {
      if (!consent.contains(k)) {
        return AiCallResult(
            403, {'error': 'consent_required', 'what': k.name});
      }
    }
    if (!approved) {
      // Место ключа, который раскроет [_withOwnPrivateKey], — не нарушение.
      final body = c.path == '/diagnostics/keys' && c.body is Map
          ? ({...c.body as Map}..remove('private_key'))
          : c.body;
      return labels.hasLabel(c.api, body)
          ? const AiCallResult(400, {'error': 'secret label in a read'})
          : null;
    }
    try {
      labels.usesOf(c.api, c.body);
    } on AiUnknownLabel catch (e) {
      return AiCallResult(400, {'error': '$e'});
    }
    return null;
  }

  /// Выполнить пачку по порядку. Изменения выполняются только с [approved]
  /// — человек нажал кнопку на карточке; такая пачка останавливается на
  /// первой ошибке. [disable] — единственное удаление пачки заменить
  /// выключением. [onResult] — для статусов на карточке. [asBuilt] — старт VPN
  /// на готовом конфиге, даже если изменения в него не вошли.
  Future<List<AiCallResult>> run(
    List<AiCall> calls, {
    required Set<AiDataKind> consent,
    required bool approved,
    bool disable = false,
    bool asBuilt = false,
    bool Function()? stop,
    void Function(int index, AiCallResult result)? onResult,
  }) async {
    if (needsCard(calls) && !approved) {
      throw StateError('a batch with changes needs the approval');
    }
    final out = <AiCallResult>[];
    void put(AiCallResult r) {
      out.add(r);
      onResult?.call(out.length - 1, r);
    }

    void attach(({int status, Object? body}) r) {
      // К последнему выполненному: пропущенные ничего не меняли.
      var i = out.lastIndexWhere((x) => !x.skipped);
      if (i < 0) i = out.length - 1;
      out[i] = out[i].withRebuild(r);
      onResult?.call(i, out[i]);
    }

    var stopped = false;
    var rebuildDue = false;
    for (final c in calls) {
      if (stopped || (stop?.call() ?? false)) {
        put(const AiCallResult.skipped());
        continue;
      }
      final refusal = _refusal(c, consent, approved: approved);
      if (refusal != null) {
        put(refusal);
        if (approved) stopped = true;
        continue;
      }

      if (!asBuilt &&
          _kRestarts.contains(c.path) &&
          (rebuildDue || await _staleConfig())) {
        final r = await _rebuild();
        rebuildDue = false;
        if (r.status >= 400) {
          // Ядро поднялось бы на прежнем конфиге, а человек видел бы успех.
          if (out.isEmpty) {
            put(AiCallResult.skipped(rebuild: r));
          } else {
            attach(r);
            put(const AiCallResult.skipped());
          }
          stopped = true;
          continue;
        }
        if (stop?.call() ?? false) {
          // Остановили, пока собирался конфиг: перезапуск не начинать.
          if (out.isEmpty) {
            put(AiCallResult.skipped(rebuild: r));
          } else {
            attach(r);
            put(const AiCallResult.skipped());
          }
          continue;
        }
        if (out.isEmpty) {
          put((await _execute(c, approved: approved)).withRebuild(r));
        } else {
          attach(r);
          put(await _execute(c, approved: approved));
        }
        stopped = !out.last.ok;
        continue;
      }

      final generation = SettingsStorage.configDirtyGeneration;
      final AiCallResult result;
      if (disable && c.method == 'DELETE') {
        final r = await _execute(
            AiCall(
                method: 'PATCH',
                // Замена (`target`) нужна DNS-серверу и при выключении.
                api: c.path.startsWith('/settings/dns_options/')
                    ? c.api
                    : c.path,
                body: const {'enabled': false}),
            approved: approved);
        result = AiCallResult.disabled((status: r.status, body: r.body));
      } else {
        result = await _execute(c, approved: approved);
      }
      put(result);
      switch ('${c.method} ${c.path}') {
        // Пересобрали сами или записали конфиг целиком: ещё одна пересборка
        // не нужна, а записанный конфиг она бы стёрла.
        case 'PUT /config' when result.ok:
          rebuildDue = false;
          _configWritten = true;
        case 'POST /action/rebuild-config' ||
              'POST /settings/rebuild-config' ||
              'POST /backup/import'
            when result.ok:
          rebuildDue = false;
          _configWritten = false;
        default:
          if (SettingsStorage.configDirtyGeneration != generation ||
              (result.ok && _asksRebuild(c.api))) {
            rebuildDue = true;
          }
      }
      if (approved && !result.ok) stopped = true;
    }
    if (rebuildDue) {
      attach(await _rebuild());
    }
    return out;
  }

  /// Настройки меняли до пачки, и сохранённый конфиг от них отстал. При
  /// закрытом конфиге человек сам выбрал его не трогать.
  Future<bool> _staleConfig() async =>
      SettingsStorage.configDirty &&
      !_configWritten &&
      !await SettingsStorage.getConfigLockedForDebug();

  static bool _asksRebuild(String api) {
    final v = Uri.parse(api).queryParameters['rebuild']?.toLowerCase();
    return v == 'true' || v == '1' || v == 'yes';
  }

  /// Без `rebuild` в query: пересборка одна на пачку. Режется текст — метка
  /// в другом параметре должна остаться нетронутой.
  static String _withoutRebuild(String api) {
    final q = api.indexOf('?');
    if (q < 0) return api;
    final rest = [
      for (final p in api.substring(q + 1).split('&'))
        if (p.split('=').first != 'rebuild') p,
    ];
    final path = api.substring(0, q);
    return rest.isEmpty ? path : '$path?${rest.join('&')}';
  }

  Future<({int status, Object? body})> _rebuild() async {
    final r = await _execute(
      AiCall(method: 'POST', api: '/action/rebuild-config'),
      approved: true,
    );
    if (r.ok) _configWritten = false;
    return (status: r.status, body: r.body);
  }

  Future<AiCallResult> _execute(AiCall c, {required bool approved}) async {
    final ({int status, Object? body}) r;
    try {
      r = await _call(c, approved: approved);
    } catch (e, st) {
      AppLog.I.error('[ai-chat] ${c.method} ${c.path} → 500: $e\n$st');
      await collectSecrets();
      return AiCallResult(
          500, {'error': labels.maskText('internal error: $e')});
    }
    AppLog.I.info('[ai-chat] ${c.method} ${c.path} → ${r.status}');
    var newKeys = false;
    if (c.path == '/diagnostics/keys' && r.status < 400) {
      if (r.body case final Map keys) {
        for (final k in const ['private_key', 'uuid']) {
          if (keys[k] case final String value) {
            labels.addCreated(value);
            newKeys = true;
          }
        }
      }
    }
    await collectSecrets();
    // Журнал уходит как есть (решение владельца): чистым его держит тот, кто
    // пишет. Имена и адреса сетей Wi-Fi прячутся и в нём.
    var body = aiIsLog(c.path) ? labels.maskWifi(r.body) : _maskBody(r.body);
    if (newKeys && body is Map) body = {...body, 'note': kAiNewKeyNote};
    final size = utf8.encode(jsonEncode(body)).length;
    if (size > maxResultBytes) {
      // Изменение уже выполнено — его статус не меняется.
      return AiCallResult(r.status < 400 && c.callClass == AiCallClass.read
          ? 413
          : r.status, {
        'error': 'response too large: narrow the request',
        'size': size,
        'limit': maxResultBytes,
      });
    }
    return AiCallResult(r.status, body);
  }

  /// Открытый ключ по закрытому считает сам телефон, и в ответе только он:
  /// метка в `private_key` раскрывается и без карточки. Незнакомая остаётся —
  /// маршрут ответит, что это не ключ.
  Object? _withOwnPrivateKey(Object? body) {
    if (body case {'private_key': final String key}) {
      try {
        return {...body as Map, 'private_key': labels.restoreBody(key)};
      } on AiUnknownLabel {
        return body;
      }
    }
    return body;
  }

  /// Чтение для снимка данных: ответ как есть, с ключами — метки ставит
  /// снимок.
  Future<Object?> read(String api) async =>
      (await _call(AiCall(method: 'GET', api: api), approved: false)).body;

  Future<({int status, Object? body})> _call(
    AiCall c, {
    required bool approved,
  }) async {
    if (!_registry.ready) return (status: 503, body: {'error': 'not_ready'});
    // Восстановление бэкапа пересоздаёт главный экран: пересобрать может
    // только сам обработчик, он ждёт новый контроллер.
    final isImport = c.path == '/backup/import';
    var api = _withoutRebuild(c.api);
    if (isImport) api = '$api${api.contains('?') ? '&' : '?'}rebuild=true';
    var body = c.body;
    if (approved) {
      api = labels.restoreApi(api);
      body = labels.restoreBody(body);
    } else if (c.path == '/diagnostics/keys') {
      body = _withOwnPrivateKey(body);
    }
    final bytes = switch (body) {
      null => Uint8List(0),
      final String s => utf8.encode(s),
      _ => utf8.encode(jsonEncode(body)),
    };
    if (bytes.length > _kMaxRequestBytes) {
      return (status: 413, body: {'error': 'request body too large'});
    }
    final ctx = DebugContext(registry: _registry, appStartedAt: appStartedAt);
    final req = DebugRequest(
      method: c.method,
      uri: Uri.parse(api),
      headers: const {
        'content-type': ['application/json'],
      },
      body: bytes,
      receivedAt: DateTime.now(),
    );
    final resp = await runPipeline(
      req,
      ctx,
      [
        errorMapper,
        timeoutMiddleware(ctx.config.requestTimeout,
            extra: vpnWaitBudget,
            perPath: const {
              ...kDiagnosticsRequestTimeouts,
              '/taildrop/send': kTaildropSendRequestTimeout,
              '/warp/quick': kWarpQuickRequestTimeout,
            }),
      ],
      _router.handle,
    );
    return switch (resp) {
      ErrorResponse(:final error) => (
          status: resp.status,
          body: _plain(error.toJson()),
        ),
      JsonResponse(:final body) => (status: resp.status, body: _plain(body)),
      RawJsonResponse(:final raw) => (status: resp.status, body: _parsed(raw)),
      BytesResponse(:final bytes) => (status: resp.status, body: _text(bytes)),
      SseResponse() => (
          status: 415,
          body: {'error': 'a stream cannot be read here'},
        ),
    };
  }

  static Object? _plain(Object? body) => jsonDecode(jsonEncode(body));

  static Object? _parsed(String s) {
    final t = s.trimLeft();
    if (!t.startsWith('{') && !t.startsWith('[')) return s;
    try {
      return jsonDecode(s);
    } on FormatException {
      return s;
    }
  }

  /// Файл: текст уходит текстом, двоичный — только размером, искать в нём
  /// ключи нечем.
  static Object? _text(List<int> bytes) {
    try {
      final s = utf8.decode(bytes);
      if (!s.contains('\u0000')) return _parsed(s);
    } on FormatException {
      // Не текст.
    }
    return {'binary': true, 'size': bytes.length};
  }

  Object? _maskBody(Object? body) => body is String
      ? labels.maskText(body)
      : labels.mask(body);
}
