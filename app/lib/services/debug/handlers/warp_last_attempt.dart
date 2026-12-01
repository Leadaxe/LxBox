import '../../warp/warp_reg_diagnostics.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';

/// `GET /warp/last-attempt` — последняя попытка регистрации WARP со стадиями
/// (015-WARP, быстрый старт, P23). null — путь не этот.
Future<DebugResponse>? warpDiagHandler(DebugRequest req, DebugContext ctx) {
  if (req.path != '/warp/last-attempt') return null;
  if (req.method != 'GET') {
    throw BadRequest('method ${req.method} not allowed (use GET)');
  }
  return Future.value(JsonResponse({
    'attempt': WarpRegDiagnostics.last.value?.toJson(),
  }));
}
