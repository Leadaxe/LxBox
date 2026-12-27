import '../../../controllers/subscription_controller.dart'
    show SubscriptionEntry;
import '../../../models/codec/auto_group_record.dart'
    show autoSelectParamsFromStrategy, autoSelectParamsToStrategy;
import '../../../models/codec/link_group_record.dart';
import '../../../models/codec/source_replace_record.dart'
    show directionAutoToRecord;
import '../../../models/direction.dart' show Direction, deleteReplacementTags;
import '../../../models/link_group.dart';
import '../../../models/server_list.dart';
import '../../../config/consts.dart' show kBlockOutboundTag;
import '../../builder/node_link_pool.dart';
import '../../contract/group_genus.dart';
import '../../link_groups/link_group_graph.dart';
import '../../rule_target_servers.dart' show RuleTargetServer, replaceTargets;
import '../../safe_regex.dart';
import '../../settings_storage.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_auto.dart';
import '_body.dart';
import '_shared.dart';

/// `/groups/*` — группы автовыбора в корне списка серверов ([LinkGroup]): то
/// же, что экран «Auto group». Группа внутри папки — член папки, её правит
/// `PATCH /folders/{id}/members/{idx}` полем `group`.
///
/// Routes:
/// - `GET    /groups`        → список
/// - источник, заменённый группой, в списке с полем `replaces`; PATCH и
///   DELETE по нему — 409 с путём правки
/// - `POST   /groups`        → создать; `{tag?, enabled?, members?, strategy?}`
/// - `GET    /groups/{tag}`  → одна
/// - `PATCH  /groups/{tag}`  → subset тех же полей; `tag` переименовывает,
///                            ссылки на группу идут за ней
/// - `DELETE /groups/{tag}[?target=T]` → удалить
Future<DebugResponse> groupsHandler(DebugRequest req, DebugContext ctx) async {
  final res = await _route(req, ctx);
  if (req.method != 'GET') ctx.sub?.sourcesWritten();
  return res;
}

Future<DebugResponse> _route(DebugRequest req, DebugContext ctx) async {
  final s = req.uri.pathSegments;
  return switch ((req.method, s.length)) {
    ('GET', 1) => JsonResponse([
        for (final g in await SettingsStorage.getLinkGroups()) serializeGroup(g),
        for (final (r, l) in await _replaced(ctx)) _serializeReplaced(r, l),
      ]),
    ('POST', 1) => _create(req, ctx),
    ('GET', 2) => switch (await _replacedBy(s[1], ctx)) {
        (final r, final l) => JsonResponse(_serializeReplaced(r, l)),
        null => JsonResponse(serializeGroup(await _group(s[1]))),
      },
    ('PATCH', 2) => _update(s[1], req, ctx),
    ('DELETE', 2) => _delete(s[1], req, ctx),
    (_, 1 || 2) =>
      throw BadRequest('method ${req.method} not allowed on ${req.path}'),
    _ => throw NotFound('groups path: ${req.path}'),
  };
}

/// Имена полей — как у `GET /state/groups` лаунчера; `strategy` — параметры
/// автовыбора формы записи.
Map<String, Object?> serializeGroup(LinkGroup g) => {
      'tag': g.tag,
      'enabled': g.enabled,
      'group_type': kLinkGroupType,
      'members': [for (final m in g.members) groupMemberToRecord(m)],
      'strategy': autoSelectParamsToStrategy(g.params),
    };

const _fields = {'tag', 'enabled', 'members', 'strategy'};

/// 790 (27.12.2026) — папки и подписки, заменённые группой: для правил и DNS
/// они такие же цели, как группы корня. Читаются здесь, правятся полем
/// `replace` источника.
Future<List<(RuleTargetServer, ServerList)>> _replaced(DebugContext ctx) async {
  final lists = [
    for (final e in ctx.sub?.entries ?? const <SubscriptionEntry>[]) e.list,
  ];
  if (!lists.any((l) => l.replace != null)) return const [];
  final targets = replaceTargets(lists,
      groups: await SettingsStorage.getLinkGroups(),
      directions: await SettingsStorage.getDirections());
  return [
    for (final t in targets) (t, lists.firstWhere((l) => l.id == t.folderId)),
  ];
}

Future<(RuleTargetServer, ServerList)?> _replacedBy(
        String tag, DebugContext ctx) async =>
    (await _replaced(ctx)).where((x) => x.$1.tag == tag).firstOrNull;

Map<String, Object?> _serializeReplaced(RuleTargetServer t, ServerList l) {
  final r = l.replace!;
  return {
    'tag': t.tag,
    'enabled': true,
    'group_type': r.hasSelector ? GroupGenus.manual : GroupGenus.auto,
    'replaces': {
      'folder_id': l.id,
      'kind': _kindOf(l),
      'name': t.folderName,
      'mode': r.mode.name,
    },
    'members': [
      {'type': _kindOf(l), 'folder_id': l.id},
    ],
    'members_count': t.count,
    if (r.hasAuto) 'strategy': directionAutoToRecord(r.autoOrDefault),
  };
}

String _kindOf(ServerList l) =>
    l is SubscriptionServers ? 'subscription' : 'folder';

/// Правка группы, которой заменён источник, — в самом источнике.
Future<void> _refuseReplaced(String tag, DebugContext ctx) async {
  if (await _replacedBy(tag, ctx) case (final t, final l)) {
    throw Conflict('"$tag" is the ${_kindOf(l)} "${t.folderName}" replaced '
        'with a group; change it with PATCH /subs/${l.id} {"replace": '
        '{"mode"?, "tag"?, "auto"?}}, null = its servers again');
  }
}

/// Новая группа ровно из всех серверов источника, который уже заменён
/// группой, — вторая такая же: называется готовая.
Future<void> _refuseTwin(LinkGroup g, DebugContext ctx) async {
  final ids = {for (final m in g.members) m.link.folderId};
  if (ids.length != 1 || g.members.any((m) => m.hasFilter)) return;
  for (final (t, l) in await _replaced(ctx)) {
    if (l.id != ids.single) continue;
    final picked = {for (final m in g.members) m.link.tag};
    final whole = g.members.any((m) => m.type.isContainer) ||
        picked.length >= t.count;
    if (!whole) return;
    throw Conflict('nothing created: all servers of the ${_kindOf(l)} '
        '"${t.folderName}" are already one group, "${t.tag}" (mode '
        '${l.replace!.mode.name}). Use "${t.tag}" as "outbound" of a rule or '
        '"detour" of a DNS server; its settings: PATCH /subs/${l.id} '
        '{"replace": {...}}. A second group all the same: "force": true');
  }
}

Future<LinkGroup> _group(String tag) async =>
    (await SettingsStorage.getLinkGroups())
        .where((g) => g.tag == tag)
        .firstOrNull ??
    (throw NotFound('group: $tag'));

Future<DebugResponse> _create(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {..._fields, 'force'});
  final next = await _applied(
      LinkGroup(tag: fieldString(body, 'tag')?.trim() ?? ''), body, ctx);
  if (!(fieldBool(body, 'force') ?? false)) await _refuseTwin(next, ctx);
  final LinkGroup saved;
  try {
    saved = await SettingsStorage.addLinkGroup(next);
  } on StateError catch (e) {
    throw Conflict(e.message);
  }
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({...serializeGroup(saved), ...extras}, status: 201);
}

Future<DebugResponse> _update(
    String tag, DebugRequest req, DebugContext ctx) async {
  await _refuseReplaced(tag, ctx);
  final was = await _group(tag);
  final body = strictBody(req, _fields,
      ignored: kRebuildReplyFields, shown: [serializeGroup(was)]);
  final renamed = fieldString(body, 'tag')?.trim();
  if (renamed != null && renamed.isEmpty) {
    throw const BadRequest('field "tag" must not be empty');
  }
  final next = await _applied(was.copyWith(tag: renamed), body, ctx, was: was);
  final LinkGroup saved;
  try {
    saved = await SettingsStorage.renameLinkGroup(tag, next);
  } on StateError catch (e) {
    throw Conflict(e.message);
  }
  // Переименование переписало detour в хранении — контроллер зеркалит.
  if (saved.tag != tag) ctx.sub?.syncDetourRefsRetargeted({tag: saved.tag});
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({...serializeGroup(saved), ...extras});
}

Future<DebugResponse> _delete(
    String tag, DebugRequest req, DebugContext ctx) async {
  await _refuseReplaced(tag, ctx);
  await _group(tag);
  final target = req.q('target') ?? 'vpn-1';
  final allowed =
      deleteReplacementTags(await SettingsStorage.getDirections(), tag);
  if (!allowed.contains(target)) {
    throw BadRequest('target "$target" is not a replacement target; '
        'allowed: ${allowed.join(', ')}');
  }
  final healed = await SettingsStorage.removeLinkGroup(tag, to: target);
  // Зеркало контроллера: иначе следующая его запись вернула бы detour.
  if (healed.detours > 0) ctx.sub?.syncDetourDirectionRefsCleared(tag);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'groups-delete',
    'tag': tag,
    'healed': {
      'target': target,
      'rules': healed.rules,
      'dns_servers': healed.dnsServers,
      'detours': healed.detours,
      'chain_positions': healed.positions,
      'groups': healed.groups,
    },
    ...extras,
  });
}

/// [g] с полями тела. Проверяются только члены, которых в [was] не было:
/// группу с выключенным сервером можно править дальше, как на экране.
Future<LinkGroup> _applied(
    LinkGroup g, Map<String, dynamic> body, DebugContext ctx,
    {LinkGroup? was}) async {
  var next = g.copyWith(
    enabled: fieldBool(body, 'enabled'),
    params: body.containsKey('strategy')
        ? autoSelectParamsFromStrategy(strategyPatch(
            body['strategy'], autoSelectParamsToStrategy(g.params), 'strategy',
            newMode: kLinkGroupDefaultParams.mode))
        : null,
  );
  if (!body.containsKey('members')) return next;
  final raw = body['members'];
  if (raw is! List) {
    throw BadRequest('field "members" must be array, got ${raw.runtimeType}');
  }
  final directions = await SettingsStorage.getDirections();
  final names = {for (final d in directions) d.tag};
  final members = <GroupMember>{};
  for (final (i, m) in raw.indexed) {
    final at = 'members[$i]';
    // Строка — корневое имя: сервер, цепочка, группа или Направление.
    final j = m is String ? {'tag': m} : m;
    if (j is Map) checkFields(j, kGroupMemberKeys, at: at);
    final why = <String>[];
    final read = groupMemberReadFromRecord(j, why: why);
    if (read == null) throw BadRequest('$at: ${why.join(', ')}');
    members.add(groupMemberOf(read, names));
  }
  next = next.copyWith(members: members.toList());
  await _requireUsable(next, ctx, directions,
      known: was?.members.toSet() ?? const {}, oldTag: was?.tag);
  return next;
}

Future<void> _requireUsable(
  LinkGroup g,
  DebugContext ctx,
  List<Direction> directions, {
  required Set<GroupMember> known,
  String? oldTag,
}) async {
  final sub = ctx.requireSub();
  final lists = [for (final e in sub.entries) e.list];
  final chains = await SettingsStorage.getChains();
  final groups = await SettingsStorage.getLinkGroups();
  final pool = computeNodeLinkPool(lists,
      directions: directions, linkGroupTags: [for (final x in groups) x.tag]);
  final own = oldTag ?? g.tag;
  final graph = linkGroupGraph(
    lists: lists,
    groups: [
      for (final x in groups)
        if (x.tag != own) x,
      g,
    ],
    chains: chains,
    pool: pool,
  );
  for (final m in g.members) {
    if (known.contains(m)) continue;
    final name = m.type.isContainer ? m.link.folderId : m.link.tag;
    final fault = switch (m.type) {
      GroupMemberType.folder
          when !lists.any((l) => l is FolderServers && l.id == name) =>
        'no such folder id',
      GroupMemberType.subscription
          when !lists.any((l) => l is SubscriptionServers && l.id == name) =>
        'no such subscription id',
      GroupMemberType.direction
          when !directions.any((d) =>
              d.tag == name || d.auto != null && d.autoTag == name) =>
        'no such Direction',
      GroupMemberType.node when name == kBlockOutboundTag =>
        'a group picks servers, not a block',
      GroupMemberType.node
          when !chains.any((c) =>
              c.tag == name && c.folderId == m.link.folderId) =>
        pool.resolve(m.link).ok ? null : pool.resolve(m.link).reason,
      _ => null,
    };
    if (fault != null) {
      throw BadRequest('Not saved: member "$name": $fault. A server of a '
          'folder or a subscription is {"type": "node", "folder_id": '
          '"<its id>", "tag": "<its tag there>"}, all of them is {"type": '
          '"folder"|"subscription", "folder_id": "<its id>"}.');
    }
    if (m.hasFilter && tryCompileRegex(m.filter, caseSensitive: false) == null) {
      throw BadRequest('Not saved: member "$name": "filter" is not a valid '
          'regex');
    }
    if (g.tag.isNotEmpty &&
        linkLeadsBack(linkGroupMemberTargets(m, pool), own, graph)) {
      throw BadRequest('Not saved: this would make a loop: "$name" leads back '
          'to the group "$own".');
    }
  }
}
