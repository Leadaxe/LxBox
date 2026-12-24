import '../../vpn/box_vpn_client.dart';
import '../../vpn/platform_channels.dart';
import '../app_log.dart';
import '../settings_storage.dart';
import 'own_model.dart' show aiModelProxy;

/// Каким путём приложение шло к поставщику модели, когда соединения не вышло.
enum AiPathKind {
  /// VPN выключен.
  vpnOff,

  /// Через направление.
  exit,

  /// VPN включён, но правило отправляет адрес напрямую.
  direct,

  /// Мимо VPN идёт само приложение: исключение из списка или режим Proxy, если
  /// запрос идёт не через свой прокси.
  outside,

  /// Правило закрывает адрес.
  blocked,

  /// VPN включён, путь узнать не удалось.
  unknown,
}

final class AiModelPath {
  const AiModelPath(this.kind,
      {this.direction = '', this.directionName = '', this.exit = ''});

  final AiPathKind kind;

  /// Тег направления — для перехода на его экран.
  final String direction;
  final String directionName;

  /// Сервер, выбранный в направлении.
  final String exit;

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        if (direction.isNotEmpty) 'direction': direction,
        if (directionName.isNotEmpty) 'direction_name': directionName,
        if (exit.isNotEmpty) 'exit': exit,
      };

  static AiModelPath? fromJson(Object? j) {
    if (j is! Map) return null;
    String of(String k) => '${j[k] ?? ''}';
    return AiModelPath(
        AiPathKind.values.asNameMap()[j['kind']] ?? AiPathKind.unknown,
        direction: of('direction'),
        directionName: of('direction_name'),
        exit: of('exit'));
  }

  /// Проверка пути — та же, что у `/assistant/check-url`: сервер и направление
  /// берутся в момент вызова, поэтому звать её надо сразу после обрыва.
  static Future<AiModelPath> find(String url) => _next(url, false);

  /// То же для запроса к своей модели: в режиме Proxy он идёт через свой прокси
  /// ([aiModelProxy]).
  static Future<AiModelPath> ofModel(String url) => _next(url, true);

  static Future<AiModelPath> _next(String url, bool model) {
    // Проверка в приложении одна: вторая разом получила бы «занято».
    final r = _queue.then((_) => _find(url, model));
    _queue = r;
    return r;
  }

  static Future<void> _queue = Future.value();

  static Future<AiModelPath> _find(String url, bool model) async {
    try {
      final client = BoxVpnClient.I;
      if (!(await client.getVpnStatus()).isUp) {
        return const AiModelPath(AiPathKind.vpnOff);
      }
      final proxied =
          model && await aiModelProxy(Uri.parse(url)) != null;
      // В этом режиме VPN не забирает трафик приложений, и сам чат тоже.
      if (!proxied && (await SettingsStorage.getVpnMode()).mode == 'proxy') {
        return const AiModelPath(AiPathKind.outside);
      }
      final r = await client.assistantCheckUrl(url,
          app: PlatformChannels.packageName);
      if (r is! Map) return const AiModelPath(AiPathKind.unknown);
      if (r['outcome'] == 'vpn_off') {
        return const AiModelPath(AiPathKind.vpnOff);
      }
      final findings = r['findings'];
      // Список приложений — о туннеле, через прокси он не действует.
      if (!proxied &&
          findings is List &&
          findings.contains('excluded_from_vpn')) {
        return const AiModelPath(AiPathKind.outside);
      }
      final route = r['route'];
      if (route is! Map) return const AiModelPath(AiPathKind.unknown);
      if (route['blocked'] == true) {
        return const AiModelPath(AiPathKind.blocked);
      }
      if (route['direct'] == true) return const AiModelPath(AiPathKind.direct);
      final tag = '${route['direction'] ?? ''}';
      final exit = '${route['exit'] ?? ''}';
      if (tag.isEmpty) return const AiModelPath(AiPathKind.unknown);
      final d = (await SettingsStorage.getDirections())
          .where((d) => d.tag == tag)
          .firstOrNull;
      // Правило может вести и прямо на сервер: направления тогда нет.
      return d == null
          ? AiModelPath(AiPathKind.exit, exit: exit.isEmpty ? tag : exit)
          : AiModelPath(AiPathKind.exit,
              direction: tag, directionName: d.displayLabel, exit: exit);
    } catch (e) {
      AppLog.I.warning('[ai-chat] model path: ${e.runtimeType}');
      return const AiModelPath(AiPathKind.unknown);
    }
  }
}
