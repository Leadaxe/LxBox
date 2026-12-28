import '../config/consts.dart' show kDirectOutboundTag;
import '../models/direction.dart';
import '../models/home_state.dart';
import '../models/server_list.dart';
import 'builder/direction_pool_preview.dart';
import 'safe_regex.dart';
import 'settings_storage.dart';
import 'tag_resolver.dart';

/// Поля [directionFacts]: правкой не меняются.
const kDirectionFacts = {
  'exit_count', 'exits_from', 'exits', 'config_stale', 'auto_selected',
};

/// Поля [directionMatch]: есть только в ответе на запись.
const kDirectionMatch = {'servers_match', 'warning'};

/// Сколько серверов подходит Направлению [d] по нынешним настройкам — до
/// сборки, тем же расчётом, что счётчик на его экране. Ни одного — `warning` с
/// причиной: серверы папки, показанной одной группой, видны под её именем.
Future<Map<String, Object?>> directionMatch(
    Direction d, List<ServerList> lists) async {
  final pool = await directionPoolPreview(lists);
  final fit = d.filterNodeTags(pool);
  if (fit.isNotEmpty || d.nodeFilter.isEmpty) {
    // Сервер по умолчанию берётся из подошедших; не нашёлся — первый в списке.
    final re = tryCompileRegex(d.defaultFilter, caseSensitive: false);
    return {
      'servers_match': fit.length,
      if (d.defaultFilter.isNotEmpty &&
          fit.isNotEmpty &&
          !fit.any((t) => re?.hasMatch(t) ?? false))
        'warning': 'default_filter fits none of these servers, so the first '
            'one is used instead',
    };
  }
  // 790 — группа папки, стоящая здесь опцией: выход у Направления есть.
  final groups = [
    for (final l in lists)
      if (l.enabled && d.include.contains(l.replace?.tag.trim()))
        l.replace!.tag.trim(),
  ];
  if (groups.isNotEmpty) {
    return {
      'servers_match': 0,
      'warning': 'no server fits node_filter by itself; the traffic goes '
          'through what is in "include", with the group of a folder or a '
          'subscription there: ${groups.map((g) => '"$g"').join(', ')}',
    };
  }
  final hidden = [
    for (final l in lists)
      if (l.enabled && l.replace != null)
        for (final n in l.nodes)
          if (d.filterNodeTags(
              [TagResolver.displayTag(l.tagPrefix, n.tag)]).isNotEmpty)
            '"${n.tag}" is inside "${l.name}", which Directions see as one '
                'group "${l.replace!.tag}": filter by that name, or show its '
                'servers with PATCH /subs/${l.id} {"replace": null}',
  ];
  return {
    'servers_match': 0,
    'warning': 'no server fits node_filter, so this Direction has no servers: '
        '${d.include.isNotEmpty ? 'only the Directions in "include" are left' : d.includeDirect ? 'its traffic goes DIRECTLY, past the VPN, because include_direct is on' : 'its traffic is blocked'}. '
        '${hidden.isEmpty ? 'Names it can take, for example: ${pool.take(10).join(', ')}' : hidden.take(3).join('; ')}',
  };
}

/// Что о Направлении известно сверх настроек: какие у него выходы и выбран ли
/// автоузел. Имена полей — общие с лаунчером.
///
/// Выходы не считаются заново: они из конфига работающего ядра (`core`), а без
/// него — из последнего собранного (`config`). Направления там нет (выключено,
/// конфига ещё не собирали) — `exit_count: null`, а не ноль.
Map<String, Object?> directionFacts(Direction d, HomeState? home,
    {int names = 50}) {
  final running = home != null && home.tunnelUp && home.runningModel != null;
  final raw = home?.activeModel.rawOf(d.tag);
  final exits = raw == null
      ? null
      : [...(raw['outbounds'] as List? ?? const []).whereType<String>()];
  // Ядро групп ещё не прислало — выбор не известен.
  final selected = home == null || !home.tunnelUp
      ? ''
      : home.ccGroups.where((g) => g.tag == d.tag).firstOrNull?.selected ?? '';
  return {
    'exit_count': exits?.length,
    'exits_from': exits == null
        ? ''
        : running
            ? 'core'
            : 'config',
    'exits': exits?.take(names).toList(),
    // Настройки новее: список — о прежнем конфиге.
    if (exits != null &&
        (SettingsStorage.configDirty ||
            running && home.configChangedNeedRestart))
      'config_stale': true,
    if (selected.isNotEmpty) 'auto_selected': selected == d.autoTag,
  };
}

/// Направление [tag], под отбор которого не подходит ни один сервер и которое
/// никуда больше не ведёт: помощником WARP оно быть не может, сборка оставит
/// узел вне VPN. Не Направление — `false`.
Future<bool> directionHasNoServers(
    String tag, List<Direction> directions, List<ServerList> lists) async {
  final d = directions.where((d) => d.tag == tag).firstOrNull;
  if (d == null || d.include.isNotEmpty) return false;
  return d.filterNodeTags(await directionPoolPreview(lists)).isEmpty;
}

/// Выбран ли сейчас в группе [tag] прямой выход, вглубь вложенных групп; `null`
/// — это не группа или выбор неизвестен (VPN выключен).
bool? directSelectedNow(HomeState? home, String tag) {
  if (home == null || !home.tunnelUp || home.groupOf(tag) == null) return null;
  final seen = <String>{};
  var at = tag;
  while (seen.add(at)) {
    final group = home.groupOf(at);
    if (group == null) {
      return at == kDirectOutboundTag ||
          home.activeModel.rawOf(at)?['type'] == 'direct';
    }
    if (group.selected.isEmpty) return null;
    at = group.selected;
  }
  return null;
}
