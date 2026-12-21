import '../../usage_stats/usage_identity.dart';
import '../../usage_stats/usage_sender.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';

/// `/usage/*` — статистика использования на эмуляторе без часа ожидания.
///
/// - `GET  /usage/state` — включена ли, есть ли ID (самого ID нет), сроки,
///   последний ответ сервера, сделана ли регистрация (`registered`);
/// - `POST /usage/send`  — проверка «пора ли» без случайной задержки;
///   остальные условия (галочка, туннель, срок следующей попытки, полные
///   сутки) действуют. `?skip_wait=true` снимает и срок следующей попытки.
Future<DebugResponse> usageHandler(DebugRequest req, DebugContext ctx) async {
  return switch ((req.method, req.path)) {
    ('GET', '/usage/state') => _state(),
    ('POST', '/usage/send') => _send(req),
    _ => throw NotFound('usage: ${req.method} ${req.path}'),
  };
}

Map<String, Object?> usageStateForDebug(UsageStatsState s) {
  String? t(DateTime? d) => d?.toIso8601String();
  final due = [s.notBefore, s.delayUntil].whereType<DateTime>().fold<DateTime?>(
      null, (a, b) => a == null || b.isAfter(a) ? b : a);
  return {
    'share': s.share,
    'only_tunnel': s.onlyTunnel,
    'no_roaming': s.noRoaming,
    'has_id': s.id != null,
    'id_created': t(s.idCreated),
    're': s.re,
    'stopped': s.stopped,
    'asked': s.asked,
    'window_days': s.windowDays,
    'sent_through': s.floor,
    'last_sent': t(s.lastSent),
    'not_before': t(s.notBefore),
    'delay_until': t(s.delayUntil),
    'next_attempt': t(due),
    'last_code': s.lastCode,
    'last_result': s.lastResult,
    'last_at': t(s.lastAt),
    // Регистрация (сводка без дней): сделана ли с этим ID и нужна ли ещё.
    'registered': s.registered,
    'registration_due': usageRegistrationDue(s),
  };
}

Future<DebugResponse> _state() async =>
    JsonResponse(usageStateForDebug(await UsageSender.I.state()));

Future<DebugResponse> _send(DebugRequest req) async {
  final skipWait = (req.query['skip_wait'] ?? 'false').toLowerCase() == 'true';
  final r = await UsageSender.I.check(skipDelay: true, skipWait: skipWait);
  return JsonResponse({
    'check': r.name,
    ...usageStateForDebug(await UsageSender.I.state()),
  });
}
