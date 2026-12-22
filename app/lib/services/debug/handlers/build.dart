import '../../chains/chain_trouble_state.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../serializers/subs.dart' show serializeNodeWarning;
import '../transport/request.dart';
import '../transport/response.dart';

/// `GET /build` — что последняя сборка конфига не взяла и почему: то, что
/// экраны показывают плашками, снеками и значками у узлов.
Future<DebugResponse> buildHandler(DebugRequest req, DebugContext ctx) async {
  if (req.path != '/build' || req.method != 'GET') {
    throw NotFound('build: ${req.method} ${req.path}');
  }
  final sub = ctx.requireSub();
  return JsonResponse({
    'built': sub.lastEmittedTagMap.isNotEmpty,
    if (sub.lastError case final e?) 'error': e.renderEn(),
    'nodes': {
      for (final e in sub.lastBuildWarningsByTag.entries)
        if (e.value.isNotEmpty)
          e.key: [for (final w in e.value) serializeNodeWarning(w)],
    },
    'sources': {
      for (final e in sub.lastSourceBuildCodes.entries)
        if (e.value.isNotEmpty)
          e.key: [for (final w in e.value) serializeNodeWarning(w)],
    },
    'chains': [
      for (final t in ChainTroubleState.I.all)
        {'chain': t.chain.tag, 'message': t.message},
    ],
    'rules_missing_target': [
      for (final d in sub.droppedRuleTargets)
        {'rule': d.rule, 'target': d.target},
    ],
    'route_final_missing': sub.routeFinalMissing,
    'dns_servers_missing_detour': [
      for (final d in sub.droppedDnsDetours)
        {'server': d.server, 'detour': d.detour},
    ],
    'directions_without_nodes': sub.directionsWithoutNodes,
    'template': [
      for (final w in sub.templateWarnings)
        {'code': w.code, if (w.params.isNotEmpty) 'params': w.params},
    ],
  });
}
