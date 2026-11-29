import '../../warp/quick_start.dart';
import '../../warp/quick_start_host.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_shared.dart';

/// Request limit of `POST /warp/quick` (two registrations plus up to 10 test
/// rounds of [kQuickProbeTimeoutMs]).
const kWarpQuickRequestTimeout = Duration(seconds: 180);

/// `POST /warp/quick` — the WARP quick start headless (the `Auto` tab of the
/// Get WARP wizard): registrations (cache first), 10 candidates per
/// transport tested in order, kept nodes into the folder `WARP`. Does not
/// start the VPN. Synchronous: answers with the final state.
///
/// Body (all optional):
/// ```jsonc
/// {
///   "silentCandidates": {"awg": [1, 2], "masque": []}, // counted silent, not tested
///   "retry": "awg",          // Try again for one transport (new flow instance:
///                            //   registers if needed, new set, same WARP folder)
///   "url": "https://1.1.1.1/cdn-cgi/trace",
///   "timeout_ms": 8000       // per candidate
/// }
/// ```
/// VPN on → 409 with the state (outcome `vpn_running`).
Future<DebugResponse> warpQuickHandler(
    DebugRequest req, DebugContext ctx) async {
  if (req.path != '/warp/quick') throw NotFound('warp path: ${req.path}');
  if (req.method != 'POST') {
    throw BadRequest('method ${req.method} not allowed on /warp/quick (use POST)');
  }
  final body = req.jsonBodyAsMap();
  final sub = ctx.requireSub();
  final silent = _parseSilent(body);
  final timeoutMs = fieldInt(body, 'timeout_ms') ?? kQuickProbeTimeoutMs;
  if (timeoutMs <= 0) throw const BadRequest('field "timeout_ms" must be > 0');
  final url = fieldString(body, 'url')?.trim();
  final retryRaw = fieldString(body, 'retry');
  QuickTransport? retry;
  if (retryRaw != null && retryRaw.trim().isNotEmpty) {
    retry = QuickTransport.fromWire(retryRaw.trim());
    if (retry == null) {
      throw BadRequest('field "retry" must be "awg" or "masque", got "$retryRaw"');
    }
  }

  final flow = WarpQuickStart(DefaultWarpQuickStartHost(
    sub,
    probeUrl: (url == null || url.isEmpty) ? kQuickProbeUrl : url,
    probeTimeoutMs: timeoutMs,
  ));
  final state = retry == null
      ? await flow.run(forcedSilent: silent)
      : await flow.retry(retry, forcedSilent: silent);
  final json = {'ok': state.outcome != QuickOutcomeKind.vpnRunning, ...state.toJson()};
  if (state.outcome == QuickOutcomeKind.vpnRunning) {
    return JsonResponse(json, status: 409);
  }
  return JsonResponse(json);
}

Map<QuickTransport, Set<int>> _parseSilent(Map<String, dynamic> body) {
  final v = body['silentCandidates'];
  if (v == null) return const {};
  if (v is! Map) {
    throw BadRequest(
        'field "silentCandidates" must be object, got ${v.runtimeType}');
  }
  final out = <QuickTransport, Set<int>>{};
  for (final e in v.entries) {
    final t = QuickTransport.fromWire(e.key.toString());
    if (t == null) {
      throw BadRequest('silentCandidates: unknown transport "${e.key}"');
    }
    final list = e.value;
    if (list is! List || list.any((x) => x is! int)) {
      throw BadRequest('silentCandidates.${e.key} must be a list of integers');
    }
    out[t] = list.cast<int>().toSet();
  }
  return out;
}
