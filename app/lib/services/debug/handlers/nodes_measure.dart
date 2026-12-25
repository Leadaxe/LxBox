import '../../../controllers/home_controller.dart';
import '../../../controllers/subscription_controller.dart';
import '../../../models/config_node.dart';
import '../../../models/node_spec.dart';
import '../../settings_storage.dart';
import '../../tag_resolver.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import 'vpn_wait.dart';

const int _kDefaultWaitSeconds = 25;
const int _kShown = 50;
const int _kNames = 20;

/// Как протокол зовут люди → `type` конфига.
const Map<String, String> _kProtocolAliases = {
  'ss': 'shadowsocks',
  'hy2': 'hysteria2',
  'wg': 'wireguard',
  'awg': 'wireguard',
  'socks5': 'socks',
};

/// `POST /nodes/test` — замерить серверы, дождаться и отдать короткую таблицу.
/// Меряет [HomeController.testNodes]; VPN и выбор серверов не трогает.
Future<DebugResponse> nodesTest(DebugRequest req, DebugContext ctx) async {
  final home = ctx.requireHome();
  final wait = vpnWaitOf(req) ?? const Duration(seconds: _kDefaultWaitSeconds);
  final fastest = req.qInt('fastest');
  if (fastest != null && fastest < 1) {
    throw const BadRequest('query param "fastest" must be 1 or more');
  }
  if (!home.state.tunnelUp) {
    throw const Conflict('VPN is off — start it first');
  }
  final tags = await _matching(req, home, ctx);
  final got = await home.testNodes(tags, limit: wait);
  if (got == null) {
    throw const Conflict('a server test is already running — wait for it to end');
  }

  final answered = [
    for (final e in got.entries)
      if (e.value >= 0) e,
  ]..sort((a, b) => a.value.compareTo(b.value));
  final silent = [for (final t in tags) if ((got[t] ?? 0) < 0) t];
  final left = [for (final t in tags) if (!got.containsKey(t)) t];
  return JsonResponse({
    'ok': true,
    'complete': left.isEmpty,
    'summary': {
      'total': tags.length,
      'answered': answered.length,
      'no_answer': silent.length,
      'not_measured': left.length,
    },
    'delays_ms': {
      for (final e in answered.take(fastest ?? _kShown)) e.key: e.value,
    },
    'no_answer': silent.take(_kNames).toList(),
    'not_measured': left.take(_kNames).toList(),
  });
}

List<String> _all(DebugRequest req, String name) => [
      for (final v in req.uri.queryParametersAll[name] ?? const <String>[])
        if (v.trim().isNotEmpty) v.trim(),
    ];

/// Серверы работающего ядра, прошедшие все отборы запроса.
Future<List<String>> _matching(
    DebugRequest req, HomeController home, DebugContext ctx) async {
  final model = home.state.activeModel;
  final directions = _all(req, 'direction');
  final sources = _all(req, 'source');
  final protocols = {
    for (final v in _all(req, 'protocol'))
      for (final p in v.toLowerCase().split(','))
        if (p.trim().isNotEmpty) _kProtocolAliases[p.trim()] ?? p.trim(),
  };
  final names = [for (final m in _all(req, 'name')) _mask(m)];
  final inDirections =
      directions.isEmpty ? null : await tagsOfDirections(directions, model);
  final inSources =
      sources.isEmpty ? null : _tagsOfSources(sources, ctx.requireSub(), model);
  return [
    for (final n in model.nodes)
      if (!n.isControl &&
          !model.hasNoInternetRoute(n.tag) &&
          (protocols.isEmpty || protocols.contains(n.type)) &&
          (names.isEmpty || names.any((re) => re.hasMatch(n.tag))) &&
          (inDirections?.contains(n.tag) ?? true) &&
          (inSources?.contains(n.tag) ?? true))
        n.tag,
  ];
}

RegExp _mask(String mask) => RegExp(
    '^${mask.split('*').map(RegExp.escape).join('.*')}\$',
    caseSensitive: false,
    unicode: true,
    dotAll: true);

/// Серверы Направлений [wanted] (тег или имя) вместе с серверами их групп.
Future<Set<String>> tagsOfDirections(
    List<String> wanted, ParsedConfig model) async {
  final known = await SettingsStorage.getDirections();
  final out = <String>{};
  // В Направление входят и группы: автовыбор, свёртка подписки.
  void add(String tag, Set<String> seen) {
    if (!seen.add(tag)) return;
    final members = model[tag]?.raw['outbounds'];
    if (members is! List) {
      out.add(tag);
      return;
    }
    for (final m in members.whereType<String>()) {
      add(m, seen);
    }
  }

  for (final w in wanted) {
    final lower = w.toLowerCase();
    final d = known
            .where((d) => d.tag == w)
            .firstOrNull ??
        known
            .where((d) => d.displayLabel.toLowerCase() == lower)
            .firstOrNull;
    if (d == null) throw NotFound('direction: $w');
    if (model[d.tag] != null) add(d.tag, {});
  }
  return out;
}

Set<String> _tagsOfSources(
    List<String> wanted, SubscriptionController sub, ParsedConfig model) {
  final own = Set<NodeSpec>.identity();
  final byName = <String>{};
  for (final w in wanted) {
    final lower = w.toLowerCase();
    final found = [
      for (final e in sub.entries)
        if (e.id == w || e.displayName.toLowerCase() == lower) e,
    ];
    if (found.isEmpty) throw NotFound('source: $w');
    for (final e in found) {
      for (final n in e.list.nodes) {
        for (NodeSpec? hop = n; hop != null; hop = hop.chained) {
          own.add(hop);
        }
        byName.add(TagResolver.displayTag(e.tagPrefix, n.tag));
      }
    }
  }
  // Карта сборки знает узел точно; без неё — по имени.
  final built = sub.lastEmittedTagMap;
  bool isOwn(String tag) => switch (built[tag]) {
        final spec? => own.contains(spec),
        null => byName.contains(tag),
      };
  return {
    for (final n in model.nodes)
      if (isOwn(n.tag)) n.tag,
  };
}
