import '../../warp/warp_reg_diagnostics.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';

/// Регистрация WARP для тестов и эмулятора (015-WARP, быстрый старт, P23/P24):
///
/// - `GET /warp/faults` — текущие неисправности хостов;
/// - `POST /warp/faults` `{"hosts":{"api.devices.cloudflare.com":"tlsSilentPlain",
///   "api.cloudflareclient.com":"dead"}}` — заменяет набор целиком;
/// - `DELETE /warp/faults` — снимает все;
/// - `GET /warp/last-attempt` — последняя попытка регистрации со стадиями.
///
/// Неисправности живут только в памяти и только отсюда ставятся.
Future<DebugResponse>? warpDiagHandler(DebugRequest req, DebugContext ctx) {
  switch (req.path) {
    case '/warp/faults':
      return _faults(req);
    case '/warp/last-attempt':
      if (req.method != 'GET') {
        throw BadRequest('method ${req.method} not allowed (use GET)');
      }
      return Future.value(JsonResponse({
        'attempt': WarpRegDiagnostics.last.value?.toJson(),
      }));
  }
  return null;
}

Future<DebugResponse> _faults(DebugRequest req) async {
  switch (req.method) {
    case 'GET':
      break;
    case 'DELETE':
      WarpFaults.clear();
    case 'POST':
      final body = req.jsonBodyAsMap();
      final hosts = body['hosts'];
      if (hosts is! Map) throw BadRequest('body.hosts: object required');
      final parsed = <String, WarpHostFault>{};
      hosts.forEach((k, v) {
        final f = v is String ? WarpHostFault.parse(v) : null;
        if (k is! String || f == null) {
          throw BadRequest('hosts.$k: expected '
              '${WarpHostFault.values.map((e) => e.name).join('|')}');
        }
        parsed[k] = f;
      });
      WarpFaults.set(parsed);
    default:
      throw BadRequest('method ${req.method} not allowed on /warp/faults');
  }
  return JsonResponse({'ok': true, 'hosts': WarpFaults.toJson()});
}
