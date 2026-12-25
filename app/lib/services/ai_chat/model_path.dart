import 'dart:math';

import '../../vpn/box_vpn_client.dart';
import '../../vpn/cc_channel.dart';
import '../../vpn/platform_channels.dart';
import '../app_log.dart';
import '../debug/debug_registry.dart';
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

  /// Сервис спрашивает сервер L×Box.
  server,

  /// Правило закрывает адрес.
  blocked,

  /// VPN включён, путь узнать не удалось.
  unknown,
}

/// Когда шёл запрос: по этому времени ядро находит его соединение. [lost] — до
/// адреса он не дошёл.
typedef AiSentTime = ({DateTime from, DateTime to, bool lost});

typedef AiFindPath = Future<AiModelPath> Function(String url, AiSentTime sent);

/// Соединения ядра, закрытые за последние минуты тоже; подмена — для тестов.
Future<List<CcConnection>> Function() aiCoreConnections = _coreConnections;

/// Первый снимок у нового подписчика бывает прошлым — берётся последний за
/// короткое время.
Future<List<CcConnection>> _coreConnections() async {
  final cc = CcChannel.instance;
  var last = const <CcConnection>[];
  await cc.acquireProfiler();
  final sub = cc.connections.listen((c) => last = c, onError: (_) {});
  try {
    await Future<void>.delayed(const Duration(milliseconds: 1500));
  } finally {
    await sub.cancel();
    await cc.releaseProfiler();
  }
  return last;
}

final class AiModelPath {
  const AiModelPath(this.kind,
      {this.direction = '',
      this.directionName = '',
      this.exit = '',
      this.pool = 0});

  final AiPathKind kind;

  /// Тег направления — для перехода на его экран.
  final String direction;
  final String directionName;

  /// Сервер, через который шёл запрос; пусто — ядро его соединения не назвало.
  final String exit;

  /// Запрос раздавала группа с пулом: сколько в нём серверов. 0 — нет или
  /// соединение не нашлось.
  final int pool;

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        if (direction.isNotEmpty) 'direction': direction,
        if (directionName.isNotEmpty) 'direction_name': directionName,
        if (exit.isNotEmpty) 'exit': exit,
        if (pool > 0) 'pool': pool,
      };

  static AiModelPath? fromJson(Object? j) {
    if (j is! Map) return null;
    String of(String k) => '${j[k] ?? ''}';
    return AiModelPath(
        AiPathKind.values.asNameMap()[j['kind']] ?? AiPathKind.unknown,
        direction: of('direction'),
        directionName: of('direction_name'),
        exit: of('exit'),
        pool: int.tryParse(of('pool')) ?? 0);
  }

  /// Проверка пути — та же, что у `/assistant/check-url`: направление берётся в
  /// момент вызова, поэтому звать её надо сразу после обрыва. Сервер — у
  /// соединения самого запроса: проверка идёт своим, и пул выбрал бы ей другой.
  static Future<AiModelPath> find(String url, AiSentTime sent) =>
      _next(url, sent, false);

  /// То же для запроса к своей модели: в режиме Proxy он идёт через свой прокси
  /// ([aiModelProxy]).
  static Future<AiModelPath> ofModel(String url, AiSentTime sent) =>
      _next(url, sent, true);

  static Future<AiModelPath> _next(String url, AiSentTime sent, bool model) {
    // Проверка в приложении одна: вторая разом получила бы «занято».
    final r = _queue.then((_) => _find(url, sent, model));
    _queue = r;
    return r;
  }

  static Future<void> _queue = Future.value();

  /// Сервер, через который запрос дошёл: соединений за это время бывает
  /// несколько (адресов у сайта больше одного), ответ пришёл по тому, где есть
  /// принятые данные. Запрос не дошёл, а сервер выбирала группа — не
  /// называется: она сама пробует следующий, в записи остаётся последний.
  static Future<({String exit, int pool})> _sentVia(
      String url, AiSentTime sent) async {
    const unknown = (exit: '', pool: 0);
    final host = Uri.parse(url).host.toLowerCase();
    final from = sent.from.millisecondsSinceEpoch;
    final to = sent.to.millisecondsSinceEpoch;
    final found = <CcConnection>[];
    final List<CcConnection> all;
    try {
      all = await aiCoreConnections();
    } catch (e) {
      AppLog.I.warning('[ai-chat] model path, server: ${e.runtimeType}');
      return unknown;
    }
    for (final c in all) {
      final own = c.packageName.isEmpty ||
          c.packageName == PlatformChannels.packageName;
      final same = c.domain.toLowerCase() == host ||
          c.destination.toLowerCase().startsWith('$host:');
      if (!own || !same || c.createdAt < from || c.createdAt > to) continue;
      found.add(c);
    }
    final most = found.map((c) => c.downlink).fold(0, max);
    final servers = {
      for (final c in found)
        if (c.downlink == most) c.outbound,
    };
    // `[сервер, Направление]`; длиннее — между ними группа.
    final group = found.any((c) => c.chains.length > 2);
    return (
      exit: servers.length != 1 || sent.lost && group ? '' : servers.single,
      pool: found.isEmpty ? 0 : _poolOf(found.last.chains),
    );
  }

  /// По скольким серверам раздаёт группа из [chain]; больше состава пул не
  /// бывает.
  static int _poolOf(List<String> chain) {
    final config = DebugRegistry.I.home?.state.activeModel;
    for (final tag in chain) {
      final raw = config?.rawOf(tag);
      if (raw?['balancer'] case final Map b) {
        final all = (raw?['outbounds'] as List?)?.length ?? 0;
        return min((b['pool'] as num?)?.toInt() ?? all, all);
      }
    }
    return 0;
  }

  static Future<AiModelPath> _find(
      String url, AiSentTime sent, bool model) async {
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
      if (tag.isEmpty) return const AiModelPath(AiPathKind.unknown);
      final d = (await SettingsStorage.getDirections())
          .where((d) => d.tag == tag)
          .firstOrNull;
      final (:exit, :pool) = await _sentVia(url, sent);
      // Правило может вести и прямо на сервер: направления тогда нет.
      return d == null
          ? AiModelPath(AiPathKind.exit, exit: exit.isEmpty ? tag : exit, pool: pool)
          : AiModelPath(AiPathKind.exit,
              direction: tag, directionName: d.displayLabel,
              exit: exit,
              pool: pool);
    } catch (e) {
      AppLog.I.warning('[ai-chat] model path: ${e.runtimeType}');
      return const AiModelPath(AiPathKind.unknown);
    }
  }
}
