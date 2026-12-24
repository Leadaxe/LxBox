import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import 'help.dart' show helpParamsOf;

/// Тело у этого вызова — сам конфиг, а не параметры.
const _kOwnBody = {'/action/check-config'};

/// Параметры `/action/*` читаются из адреса; помощник и скрипты пишут их и в
/// JSON-тело, и там они молча пропадали. Здесь известный параметр (какой
/// известен — говорит справка) переносится из тела в адрес: сами вызовы об
/// этом не знают. В адресе он уже есть — главнее адрес. [ignored] — что в теле
/// не понято.
({DebugRequest req, List<String> ignored}) actionParams(DebugRequest req) {
  if (!req.path.startsWith('/action/') ||
      req.body.isEmpty ||
      _kOwnBody.contains(req.path)) {
    return (req: req, ignored: const []);
  }
  final known = helpParamsOf(req.method, req.path);
  final (:body, :ignored) = looseBody(req, known);
  final plain = <String, String>{}, odd = <String>[];
  body.forEach((k, v) {
    if (v is String || v is num || v is bool) {
      plain[k] = '$v';
    } else if (v != null) {
      odd.add(k);
    }
  });
  return (
    req: plain.isEmpty ? req : req.withQuery({...plain, ...req.query}),
    ignored: [...ignored, ...odd],
  );
}

/// Ответ, в котором названо непонятое.
DebugResponse withIgnored(DebugResponse r, List<String> ignored) =>
    ignored.isEmpty || r is! JsonResponse || r.body is! Map
        ? r
        : JsonResponse({...r.body! as Map, 'ignored': ignored},
            status: r.status, pretty: r.pretty);
