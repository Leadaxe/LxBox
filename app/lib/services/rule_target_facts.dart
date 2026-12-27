import '../config/consts.dart' show kBlockOutboundTag, kDirectOutboundTag;
import '../models/custom_rule.dart' show kOutboundReject;
import '../models/direction.dart';
import '../models/link_group.dart';
import '../models/server_list.dart';
import '../models/source_chain.dart';
import 'rule_target_servers.dart';
import 'settings_storage.dart';

/// Имена, которые ставятся в `outbound` правила и `detour` DNS-сервера, — для
/// API и сводки AI-чата (790, 28.12.2026): то же, что окно выбора цели, и у
/// папки, ещё не ставшей группой, готовый запрос, которым она ею станет.
class RuleTargetFacts {
  RuleTargetFacts._(this._directions, this._targets);

  static Future<RuleTargetFacts> load(List<ServerList> lists) async {
    final directions = await SettingsStorage.getDirections();
    final List<LinkGroup> groups = await SettingsStorage.getLinkGroups();
    final List<SourceChain> chains = await SettingsStorage.getChains();
    return RuleTargetFacts._(
      directions,
      collectRuleTargetServers(
        lists: lists,
        chains: chains,
        groups: groups,
        directions: directions,
      ),
    );
  }

  final List<Direction> _directions;
  final List<RuleTargetServer> _targets;

  /// Поля папки или подписки: `rule_target` — имя её группы, `make_group` —
  /// как её включить. Источник выключен, пуст или его имя занято — пусто.
  Map<String, Object?> ofSource(ServerList l) {
    if (l is UserServer) return const {};
    if (l.replace != null) {
      final group = _targets
          .where((t) => t.kind == RuleTargetKind.replace && t.folderId == l.id)
          .firstOrNull;
      return {'rule_target': ?group?.tag};
    }
    if (!l.enabled || !l.nodes.any((n) => !n.isGroup)) return const {};
    return {
      'make_group': {
        'method': 'PATCH',
        'path': '/subs/${l.id}',
        'body': {
          'replace': {'mode': 'auto'},
        },
      },
    };
  }

  /// Весь список целей: Направления, папки и подписки (группой или с тем, как
  /// ею стать), автогруппы, цепочки, серверы, служебные. [titleOf] — имя
  /// источника на экране.
  List<Map<String, Object?>> all(
    List<ServerList> lists, {
    required String Function(ServerList list) titleOf,
  }) {
    Map<String, Object?> target(RuleTargetServer t) => {
          'name': t.tag,
          'kind': switch (t.kind) {
            RuleTargetKind.group => 'auto_group',
            final k => k.name,
          },
          if (t.protocol.isNotEmpty) 'protocol': t.protocol,
          if (t.mode case final m?) 'mode': m.name,
          if (t.count > 0) 'members_count': t.count,
          if (t.folderName.isNotEmpty) 'folder': t.folderName,
        };
    bool isServer(RuleTargetServer t) =>
        t.kind == RuleTargetKind.server || t.kind == RuleTargetKind.tailscale;
    return [
      for (final d in _directions)
        if (d.enabled || d.isRequired)
          {'name': d.tag, 'kind': 'direction', 'title': d.displayLabel},
      for (final l in lists)
        if (ofSource(l) case final f when f.isNotEmpty)
          {
            'name': ?f['rule_target'],
            'kind': l is SubscriptionServers ? 'subscription' : 'folder',
            'title': titleOf(l),
            if (l.replace case final r?) 'mode': r.mode.name,
            'members_count': ?_targets
                .where((t) =>
                    t.kind == RuleTargetKind.replace && t.folderId == l.id)
                .firstOrNull
                ?.count,
            'make_group': ?f['make_group'],
          },
      for (final t in _targets)
        if (!isServer(t) && t.kind != RuleTargetKind.replace) target(t),
      for (final t in _targets)
        if (isServer(t)) target(t),
      {'name': kDirectOutboundTag, 'kind': 'system'},
      {'name': kBlockOutboundTag, 'kind': 'system'},
      {'name': kOutboundReject, 'kind': 'system', 'only': 'rules'},
    ];
  }
}
