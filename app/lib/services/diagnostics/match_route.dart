import 'net_target.dart';
import 'route_check.dart';
import 'rule_set_search.dart';

/// Задача 822 — место для вызова ядра `MatchRoute` (правило, цепочка и наборы
/// одним ответом работающего ядра). Пока ядро его не отдаёт, обе функции
/// отвечают `null`, и работает прежний путь: тест соединения и чтение файлов
/// наборов.
abstract final class MatchRoute {
  static Future<RouteCheck?> Function(String url, {String app, bool udp}) route =
      _noRoute;
  static Future<RuleSetSearchResult?> Function(NetTarget target) ruleSets =
      _noRuleSets;

  static Future<RouteCheck?> _noRoute(String url,
          {String app = '', bool udp = false}) async =>
      null;
  static Future<RuleSetSearchResult?> _noRuleSets(NetTarget target) async =>
      null;
}
