import '../models/server_list.dart';
import 'copy_names.dart' show nextCopyLabel;
import 'rule_target_servers.dart';
import 'server_names.dart';
import 'settings_storage.dart';

/// Папка и подписка как цель правила и DNS — для API и сводки AI-чата (790,
/// 28.12.2026): имя её группы либо готовый запрос, которым она станет одной
/// группой. Стоит в тех же ответах, где помощница видит Направления: имя,
/// которое надо искать отдельно, она обходила через Направление.
class RuleTargetFacts {
  RuleTargetFacts._(this._groupOf, this._taken, this._titles);

  /// [titles] — имя источника на экране по его id (у подписки без имени —
  /// адрес): так зовётся и группа, которую предлагает редактор.
  static Future<RuleTargetFacts> load(
    List<ServerList> lists, {
    Map<String, String> titles = const {},
  }) async {
    final directions = await SettingsStorage.getDirections();
    final groups = await SettingsStorage.getLinkGroups();
    return RuleTargetFacts._(
      {
        for (final t
            in replaceTargets(lists, groups: groups, directions: directions))
          t.folderId: t.tag,
      },
      ServerNames.of(
        lists,
        rootNames: ServerNames.rootNamesOf(
          directions: directions,
          tags: [
            for (final g in groups) g.tag,
            for (final c in await SettingsStorage.getChains()) c.tag,
          ],
          lists: lists,
        ),
      ).all,
      titles,
    );
  }

  final Map<String, String> _groupOf;
  final Set<String> _taken;
  final Map<String, String> _titles;

  /// `rule_target` — имя цели, `null` — папка целиком сейчас не цель; тогда
  /// `make_group`, если группой её можно сделать: имя в нём свободно, и
  /// правило на него ставится в той же пачке. Одиночный сервер — пусто.
  Map<String, Object?> ofSource(ServerList l) {
    if (l is UserServer) return const {};
    final can = l.replace == null && l.enabled && l.nodes.any((n) => !n.isGroup);
    return {
      'rule_target': _groupOf[l.id],
      if (can)
        'make_group': {
          'method': 'PATCH',
          'path': '/subs/${l.id}',
          'body': {
            'replace': {'mode': 'auto', 'tag': _freeName(l)},
          },
        },
    };
  }

  String _freeName(ServerList l) {
    final title = (_titles[l.id] ?? l.name).trim();
    final name = title.isEmpty ? 'Group' : title;
    return _taken.contains(name) ? nextCopyLabel(name, _taken.contains) : name;
  }
}
