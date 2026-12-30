import '../../warp/quick_start.dart';
import '../../warp/quick_start_host.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import '_shared.dart';

/// Request limit of `POST /warp/quick` (two registrations, up to 15 test
/// rounds of [kQuickProbeTimeoutMs] and up to 13 gateway checks of
/// [kQuickTraceTimeoutMs]).
const kWarpQuickRequestTimeout = Duration(seconds: 420);

/// The last `POST /warp/quick` run (in memory) — `retry` adds to its folder.
WarpQuickStart? _last;

/// `POST /warp/quick` — the WARP quick start headless (the `Auto` tab of the
/// Get WARP wizard): registrations (cache first), 15 candidates per
/// transport tested in order, kept nodes into a new folder `WARP`. Does not
/// start the VPN. Synchronous: answers with the final state.
///
/// Body (all optional):
/// ```jsonc
/// {
///   "retry": "awg",          // Try again for one transport (new flow instance:
///                            //   registers if needed, new set, last run's folder)
///   "url": "https://1.1.1.1/cdn-cgi/trace",
///   "timeout_ms": 8000       // per candidate
/// }
/// ```
/// VPN on → 409 with the state (outcome `vpn_running`).
///
/// A run without `retry` creates a new folder `WARP` (` 2`, ` 3`… if taken);
/// `retry` adds to the folder of the last run of this process (a new folder
/// if that run added nothing or the folder is gone).
Future<DebugResponse> warpQuickHandler(
    DebugRequest req, DebugContext ctx) async {
  if (req.path != '/warp/quick') throw NotFound('warp path: ${req.path}');
  if (req.method != 'POST') {
    throw BadRequest('method ${req.method} not allowed on /warp/quick (use POST)');
  }
  final body = strictBody(req, const {'timeout_ms', 'url', 'retry'});
  final sub = ctx.requireSub();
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

  final flow = WarpQuickStart(
    DefaultWarpQuickStartHost(
      sub,
      probeUrl: (url == null || url.isEmpty) ? kQuickProbeUrl : url,
      probeTimeoutMs: timeoutMs,
    ),
    previous: retry == null ? null : _last,
  );
  final state = retry == null
      ? await flow.run()
      : await flow.retry(retry);
  _last = flow;
  final blocked = state.outcome == QuickOutcomeKind.vpnRunning ||
      state.outcome == QuickOutcomeKind.otherVpn;
  // Направление видит папку по имени группы, а не её серверы.
  final folder = sub.entries.where((e) => e.id == flow.folderId).firstOrNull;
  final group = folder?.list.replace?.tag;
  final json = {
    'ok': !blocked,
    ...state.toJson(),
    if (folder != null) 'folder_id': folder.id,
    if (folder != null && group != null) ...{
      'shown_as_group': group,
      'note': 'Directions see this folder as one server, the group "$group": '
          'use that name in node_filter, and as "outbound" of a rule. To choose its servers one by one: '
          'PATCH /subs/${folder.id} {"replace": null}',
    },
  };
  if (blocked) {
    return JsonResponse(json, status: 409);
  }
  return JsonResponse(json);
}
