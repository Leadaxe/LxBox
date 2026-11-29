import 'package:flutter/foundation.dart';

/// Стадии одной попытки регистрации WARP на одном хосте API (спека
/// 015-WARP, быстрый старт, P23). Порядок — порядок прохождения.
enum WarpRegStage {
  /// Имя хоста не разрешилось.
  dns('DNS'),

  /// TCP: таймаут соединения или отказ.
  tcp('TCP'),

  /// TLS: рукопожатие не завершилось (сброс, таймаут, alert).
  tls('TLS'),

  /// Сервер ответил кодом (или не ответил на запрос после TLS).
  http('HTTP'),

  /// Ответ — не годная регистрация.
  response('Response');

  const WarpRegStage(this.label);

  /// Имя стадии для строк диагностики (как в спеке).
  final String label;
}

/// Режим попытки: как есть или ClientHello двумя TLS-записями (P24).
enum WarpRegMode { plain, split }

/// Результат одной стадии: время и ошибка (null — стадия пройдена).
class WarpStageResult {
  const WarpStageResult(this.stage, this.ms, [this.error]);
  final WarpRegStage stage;
  final int ms;
  final String? error;
  bool get ok => error == null;

  Map<String, Object?> toJson() => {
        'stage': stage.label,
        'ms': ms,
        if (error != null) 'error': error,
      };
}

/// Одна попытка на одном хосте в одном режиме.
class WarpHostAttempt {
  WarpHostAttempt(this.host, this.mode);

  /// Имя хоста без схемы (`api.devices.cloudflare.com`).
  final String host;
  final WarpRegMode mode;

  /// Адрес, в который разрешилось имя (без него — DNS не прошёл).
  String? address;
  int? httpStatus;
  final List<WarpStageResult> stages = [];

  void add(WarpRegStage stage, int ms, [String? error]) =>
      stages.add(WarpStageResult(stage, ms, error));

  /// Стадия, на которой попытка упала; null — все записанные пройдены.
  WarpStageResult? get failure {
    for (final s in stages) {
      if (!s.ok) return s;
    }
    return null;
  }

  /// Хост ответил по HTTP (любым кодом) — итог перебора (P2/P24).
  bool get answered => httpStatus != null;

  /// TCP встал, TLS не прошёл — только такие хосты идут во второй круг.
  bool get failedAtTls => failure?.stage == WarpRegStage.tls;

  bool get ok => answered && failure == null;

  Map<String, Object?> toJson() => {
        'host': host,
        'mode': mode.name,
        if (address != null) 'address': address,
        if (httpStatus != null) 'http_status': httpStatus,
        'ok': ok,
        'stages': [for (final s in stages) s.toJson()],
      };

  /// Строка для экрана: способ не называется (режим не пишется).
  String userLine() {
    final f = failure;
    if (f == null) return answered ? '$host — OK' : '$host — not tried';
    return '$host — ${f.stage.label}: ${f.error}';
  }

  /// Строка для лога и дампа: со способом.
  String logLine() {
    final how = mode == WarpRegMode.split
        ? 'ClientHello split into two TLS records'
        : 'plain';
    final st = stages
        .map((s) => '${s.stage.label} ${s.ms}ms${s.ok ? '' : ' (${s.error})'}')
        .join(', ');
    return '$host [$how] ${address ?? '-'}: $st';
  }
}

/// «Последняя попытка регистрации WARP»: все хосты и круги одной
/// регистрации (POST /reg). Ключей и токенов здесь нет.
class WarpRegAttempt {
  WarpRegAttempt({DateTime? startedAt})
      : startedAt = startedAt ?? DateTime.now();

  final DateTime startedAt;
  DateTime? finishedAt;

  /// Тип сети на старте (`wifi`, `cellular`, …), null — не узнали.
  String? networkType;
  final List<WarpHostAttempt> attempts = [];

  /// Хост и режим, которые дали HTTP-ответ (обслуживают весь дальнейший
  /// поток). null — никто не ответил.
  String? finalHost;
  WarpRegMode? finalMode;

  bool get ok => attempts.isNotEmpty && attempts.last.ok;

  /// Был ли второй круг (ClientHello двумя записями).
  bool get splitUsed => attempts.any((a) => a.mode == WarpRegMode.split);

  /// Регистрация прошла только благодаря второму кругу. На экране —
  /// `Bypassed a network restriction.` без способа.
  bool get bypassed => ok && finalMode == WarpRegMode.split;

  /// Строки для экрана: одна на хост (последняя попытка этого хоста),
  /// попытка второго круга выглядит так же, как обычная.
  List<String> userLines() {
    final byHost = <String, WarpHostAttempt>{};
    for (final a in attempts) {
      byHost[a.host] = a;
    }
    return [for (final a in byHost.values) a.userLine()];
  }

  List<String> logLines() => [for (final a in attempts) a.logLine()];

  Map<String, Object?> toJson() => {
        'started_at': startedAt.toUtc().toIso8601String(),
        if (finishedAt != null)
          'finished_at': finishedAt!.toUtc().toIso8601String(),
        'network_type': networkType,
        'ok': ok,
        'final_host': finalHost,
        'final_mode': finalMode?.name,
        'split_used': splitUsed,
        if (splitUsed)
          'split_method': 'ClientHello split into two TLS records',
        'bypassed': bypassed,
        'attempts': [for (final a in attempts) a.toJson()],
      };
}

/// Хранилище последней попытки: читает UI (строки под упавшим шагом,
/// `bypassed`), дамп и Debug API `GET /warp/last-attempt`.
class WarpRegDiagnostics {
  WarpRegDiagnostics._();

  static final ValueNotifier<WarpRegAttempt?> last =
      ValueNotifier<WarpRegAttempt?>(null);

  static void publish(WarpRegAttempt attempt) => last.value = attempt;

  /// Только для тестов.
  @visibleForTesting
  static void reset() => last.value = null;
}

/// Неисправность хоста для тестов и эмулятора. Только в памяти, ставится
/// только через Debug API, не сохраняется.
enum WarpHostFault {
  /// Обычный TLS ведёт себя как «нет ответа» (таймаут стадии TLS);
  /// ClientHello двумя записями проходит как обычно.
  tlsSilentPlain,

  /// TCP не соединяется.
  dead;

  static WarpHostFault? parse(String s) {
    for (final f in values) {
      if (f.name == s) return f;
    }
    return null;
  }
}

class WarpFaults {
  WarpFaults._();

  static final Map<String, WarpHostFault> _hosts = {};

  /// Неисправность хоста (имя без схемы); null — нет.
  static WarpHostFault? of(String host) => _hosts[host.toLowerCase()];

  static void set(Map<String, WarpHostFault> hosts) {
    _hosts
      ..clear()
      ..addAll({
        for (final e in hosts.entries) e.key.toLowerCase(): e.value,
      });
  }

  static void clear() => _hosts.clear();

  static Map<String, String> toJson() =>
      {for (final e in _hosts.entries) e.key: e.value.name};
}
