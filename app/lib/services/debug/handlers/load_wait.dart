import '../contract/errors.dart';
import '../transport/request.dart';
import '_body.dart';

/// `wait` у вызовов, которые загружают подписки: ответ приходит, когда
/// загрузка и разбор кончились, а не когда они начались.
const int kLoadWaitSeconds = 45;
const int kMaxLoadWaitSeconds = 60;

const String kRefreshSubsPath = '/action/refresh-subs';
final RegExp _refreshOne = RegExp(r'^/subs/[^/]+/refresh$');

/// Значение `wait`: `true` — ждать [kLoadWaitSeconds], число — столько секунд;
/// `null` — ответ сразу, как раньше.
Duration? loadWaitOf(Object? v) {
  switch ('${v ?? false}'.toLowerCase()) {
    case 'true':
      return const Duration(seconds: kLoadWaitSeconds);
    case 'false':
      return null;
    case final s:
      final n = int.tryParse(s);
      if (n == null || n < 1 || n > kMaxLoadWaitSeconds) {
        throw const BadRequest(
            '"wait" must be true, false or 1..$kMaxLoadWaitSeconds seconds');
      }
      return Duration(seconds: n);
  }
}

/// `force` прохода по всем подпискам.
bool loadForceOf(DebugRequest req) =>
    switch ((req.query['force'] ?? 'false').toLowerCase()) {
      'true' || '1' || 'yes' => true,
      'false' || '0' || 'no' => false,
      final s => throw BadRequest('"force" must be true or false, got "$s"'),
    };

/// Прибавка к пределу времени запроса. Неверное тело и число ответит
/// обработчик.
Duration loadWaitBudget(DebugRequest req) {
  if (req.path != kRefreshSubsPath && !_refreshOne.hasMatch(req.path)) {
    return Duration.zero;
  }
  try {
    return loadWaitOf(
            req.query['wait'] ?? looseBody(req, const {'wait'}).body['wait']) ??
        Duration.zero;
  } on DebugError {
    return Duration.zero;
  }
}

