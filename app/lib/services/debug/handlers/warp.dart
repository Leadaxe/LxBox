import 'dart:async';

import '../../warp/masquerade_params.dart';
import '../../warp/warp_reg_diagnostics.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import '_shared.dart';
import 'warp_last_attempt.dart';
import 'warp_servers.dart';

/// `POST /warp` — регистрирует Cloudflare WARP узел тем же путём, что кнопка
/// «Get WARP» в визарде (`SubscriptionController.addWarp`). Узел добавляется в
/// подписки автоматически (`addWarp` сам зовёт `_addWarpObfuscated/_Plain`).
///
/// Нужен для device-тестов обфускации без UI: приватник генерится на
/// устройстве, регистрация идёт в Cloudflare (как обычно). Доступен только
/// через Debug API (§031), не влияет на прод-поток.
///
/// Body (все поля опциональны, дефолты = как в визарде):
/// ```jsonc
/// {
///   "licenseKey": "...",        // null/пусто → free WARP
///   "endpoint": "IP:port",      // дефолт engage.cloudflareclient.com:2408
///   "obfuscate": true,          // §126 AmneziaWG обфускация
///   "forceNew": false,          // игнорировать кеш, регать заново
///   "quicParams": {             // §143 masquerade (при obfuscate)
///     "sni": "www.google.com",  // пусто → рандом из пула
///     "ip": "quic",             // quic|dns|stun|sip
///     "ib": "chrome",           // chrome|firefox|curl (только quic)
///     "jc": 4, "jmin": 40, "jmax": 70
///   }
/// }
/// ```
///
/// `?rebuild=true` — после успеха регенерит config + reload ядра (узел в
/// рантайме без отдельного rebuild-config).
Future<DebugResponse> warpHandler(DebugRequest req, DebugContext ctx) async {
  final diag = warpDiagHandler(req, ctx); // /warp/last-attempt
  if (diag != null) return diag;
  final servers = warpServersHandler(req, ctx); // /warp/servers
  if (servers != null) return servers;
  if (req.path != '/warp') throw NotFound('warp path: ${req.path}');
  if (req.method != 'POST') {
    throw BadRequest('method ${req.method} not allowed on /warp (use POST)');
  }

  final body = strictBody(req, const {
    'licenseKey',
    'obfuscate',
    'forceNew',
    'endpoint',
    'quicParams',
  });
  final sub = ctx.requireSub();

  final licenseKey = fieldString(body, 'licenseKey');
  final obfuscate = fieldBool(body, 'obfuscate') ?? false;
  final forceNew = fieldBool(body, 'forceNew') ?? false;
  final endpoint = fieldString(body, 'endpoint');
  if (!obfuscate && body.containsKey('quicParams')) {
    throw const BadRequest(
        'field "quicParams" applies only with "obfuscate": true');
  }
  final quicParams = _parseQuicParams(body);
  final startedAt = DateTime.now();

  final account = await sub.addWarp(
    licenseKey: (licenseKey == null || licenseKey.trim().isEmpty)
        ? null
        : licenseKey,
    // §386 (01.11) — пусто = не выбран; заданный, включая дефолт, — как есть.
    endpoint: (endpoint == null || endpoint.trim().isEmpty)
        ? null
        : endpoint.trim(),
    forceNew: forceNew,
    obfuscate: obfuscate,
    quicParams: quicParams,
  );

  // Попытка регистрации этого вызова (P23); null — взят кэш аккаунта.
  final attempt = WarpRegDiagnostics.last.value;
  final reg = (attempt != null && !attempt.startedAt.isBefore(startedAt))
      ? attempt
      : null;
  if (account == null) {
    final stages = reg == null ? '' : ' [${reg.logLines().join('; ')}]';
    throw BadRequest(
        'addWarp failed: ${sub.lastError?.renderEn() ?? ''}$stages');
  }

  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'warp-add',
    'warp_plus': account.warpPlus,
    // Ключ прислали, а WARP+ нет: сервер добавлен бесплатный.
    if (licenseKey != null && licenseKey.trim().isNotEmpty && !account.warpPlus)
      'warning': 'Cloudflare did not accept the license key: the server works '
          'without WARP+',
    'obfuscated': account.awg != null,
    'endpoint': account.endpoint,
    'address': account.clientV4,
    'registration': reg?.toJson(),
    ...extras,
  }, status: 201);
}

/// Собирает [QuicParams] из вложенного объекта `quicParams` (если есть).
/// Отсутствующие поля → дефолты [QuicParams]. Неверный тип → [BadRequest]
/// (через `fieldString/fieldInt`).
QuicParams _parseQuicParams(Map<String, dynamic> body) {
  if (!body.containsKey('quicParams')) return const QuicParams();
  final v = body['quicParams'];
  if (v is! Map) {
    throw BadRequest('field "quicParams" must be object, got ${v.runtimeType}');
  }
  final q = v.cast<String, dynamic>();
  checkFields(q, const {'sni', 'ip', 'ib', 'jc', 'jmin', 'jmax'},
      at: 'quicParams');
  const def = QuicParams();
  return QuicParams(
    sni: fieldString(q, 'sni') ?? def.sni,
    ip: fieldString(q, 'ip') ?? def.ip,
    ib: fieldString(q, 'ib') ?? def.ib,
    jc: fieldInt(q, 'jc') ?? def.jc,
    jmin: fieldInt(q, 'jmin') ?? def.jmin,
    jmax: fieldInt(q, 'jmax') ?? def.jmax,
  );
}
