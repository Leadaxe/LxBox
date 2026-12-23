import 'dart:async';

import '../../contract/errors.dart';
import '../pipeline.dart';
import '../request.dart';

/// Ограничивает время выполнения handler'а. По истечении —
/// [RequestTimeout] (504). Защита от зависшего Clash API / native
/// plugin'а: handler не блокирует сервер навсегда.
///
/// Сам sing-box может зависнуть на `/group/<tag>/delay` при отсутствии
/// сети — без этого middleware curl повис бы на минуты.
///
/// [perPath] — свой предел для отдельных путей (точное совпадение): §707
/// итер. 5 `POST /taildrop/send` ждёт итога передачи до 60 с. [extra] —
/// прибавка к пределу, которую просит сам запрос (`wait` у старта VPN).
Middleware timeoutMiddleware(
  Duration limit, {
  Map<String, Duration> perPath = const {},
  Duration Function(DebugRequest req)? extra,
}) {
  return (req, ctx, next) async {
    try {
      return await next()
          .timeout((perPath[req.path] ?? limit) + (extra?.call(req) ?? Duration.zero));
    } on TimeoutException {
      throw const RequestTimeout();
    }
  };
}
