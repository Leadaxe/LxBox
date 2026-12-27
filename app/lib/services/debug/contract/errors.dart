/// Типизированные ошибки Debug API (§031).
///
/// Handlers/middleware бросают [DebugError]; `errorMapper` middleware
/// перехватывает и рендерит в тело `{"error": {"code": ..., "message": ...}}`
/// со статусом [DebugError.status]. Любой `throw` чего угодно другого
/// попадает в [InternalError] (500) с логированием stack trace — клиенту
/// stack не утекает.
///
/// Контракт не зависит от транспорта: тот же error-set можно отдавать
/// через gRPC/in-process без изменений.
sealed class DebugError implements Exception {
  const DebugError(
    this.message, {
    required this.status,
    required this.code,
  });

  final int status;
  final String code;
  final String message;

  Map<String, Object?> toJson() => {
        'error': {
          'code': code,
          'message': message,
        },
      };

  @override
  String toString() => '$runtimeType($code): $message';
}

/// 400 — невалидный ввод (missing required param, bad format).
class BadRequest extends DebugError {
  const BadRequest(super.message, {this.dropped}) : super(status: 400, code: 'bad_request');

  /// §500 — причины отбраковки одиночного ввода (`addFromInput`), если есть.
  final List<Map<String, Object?>>? dropped;

  @override
  Map<String, Object?> toJson() => {
        ...super.toJson(),
        if (dropped != null) 'dropped': dropped,
      };
}

/// 401 — отсутствует/неверный Bearer token.
class Unauthorized extends DebugError {
  const Unauthorized()
      : super(
          'valid Bearer token required',
          status: 401,
          code: 'unauthorized',
        );
}

/// 403 — Host header не `127.0.0.1`/`localhost` (anti-rebinding).
class InvalidHost extends DebugError {
  const InvalidHost()
      : super(
          'request host must be 127.0.0.1 or localhost',
          status: 403,
          code: 'invalid_host',
        );
}

/// 404 — endpoint не найден или ресурс (по id/name) отсутствует.
class NotFound extends DebugError {
  const NotFound(super.message) : super(status: 404, code: 'not_found');
}

/// 409 — pre-condition не выполнен (VPN не поднят, controller не готов,
/// config пустой и т.п.). Юзер может повторить когда state подходит.
class Conflict extends DebugError {
  const Conflict(super.message, {this.conflicts, this.suggested})
      : super(status: 409, code: 'conflict');

  /// §673 — нарушенные пары (например, `include` Направлений «вниз»), если
  /// есть; кладутся рядом с `error`, как `dropped` у [BadRequest].
  final List<Map<String, Object?>>? conflicts;

  /// Свободное имя сервера, когда отказ — «имя уже занято».
  final String? suggested;

  @override
  Map<String, Object?> toJson() => {
        ...super.toJson(),
        if (conflicts != null) 'conflicts': conflicts,
        if (suggested != null) 'suggested': suggested,
      };
}

/// 422 — ядро не принимает конфиг с этой правкой, она не сохранена. [field] —
/// поле запроса, если оно одно.
class CoreRefused extends DebugError {
  const CoreRefused(this.reason, {this.field})
      : super(
          'the core does not accept the config with this change: $reason. '
          'Nothing was changed',
          status: 422,
          code: 'core_refused',
        );

  /// Слова ядра.
  final String reason;
  final String? field;

  @override
  Map<String, Object?> toJson() => {
        ...super.toJson(),
        'field': ?field,
      };
}

/// 413 — тело запроса превысило `maxBodyBytes`.
class PayloadTooLarge extends DebugError {
  PayloadTooLarge(int limit)
      : super(
          'body exceeds $limit bytes',
          status: 413,
          code: 'payload_too_large',
        );
}

/// 502 — upstream (Clash API, native) вернул ошибку или не ответил.
class UpstreamError extends DebugError {
  const UpstreamError(super.message) : super(status: 502, code: 'upstream_error');
}

/// 501 — §762: у ядра нет нужной ручки (gRPC Unimplemented, старое ядро).
class NotImplemented extends DebugError {
  const NotImplemented(super.message)
      : super(status: 501, code: 'not_implemented');
}

/// 504 — вызов с `wait` не дождался загрузки подписок: она идёт дальше.
class StillLoading extends DebugError {
  const StillLoading(super.message)
      : super(status: 504, code: 'still_loading');
}

/// 504 — вызов с `wait` не дождался подключения VPN. Сверх обычного тела:
/// `state` — состояние VPN, `reason` — причина, если известна, `waited_ms`.
class NotConnected extends DebugError {
  const NotConnected({
    required this.state,
    required this.waitedMs,
    this.reason,
  }) : super(
          reason == null ? 'VPN did not connect' : 'VPN did not connect: $reason',
          status: 504,
          code: 'not_connected',
        );

  final String state;
  final int waitedMs;
  final String? reason;

  @override
  Map<String, Object?> toJson() => {
        ...super.toJson(),
        'state': state,
        'reason': ?reason,
        'waited_ms': waitedMs,
      };
}

/// 504 — `stop-vpn` не дождался остановки VPN; она может ещё идти.
class NotStopped extends DebugError {
  const NotStopped({required this.state, required this.waitedMs})
      : super('VPN did not stop in time, it may still be stopping',
            status: 504, code: 'not_stopped');

  final String state;
  final int waitedMs;

  @override
  Map<String, Object?> toJson() =>
      {...super.toJson(), 'state': state, 'waited_ms': waitedMs};
}

/// 504 — handler не уложился в `requestTimeout`.
class RequestTimeout extends DebugError {
  const RequestTimeout()
      : super('request timed out', status: 504, code: 'timeout');
}

/// 500 — необработанное исключение. Сообщение для клиента generic,
/// детали пишем только в AppLog.
class InternalError extends DebugError {
  const InternalError([String? detail])
      : super(
          detail ?? 'internal server error',
          status: 500,
          code: 'internal',
        );
}
