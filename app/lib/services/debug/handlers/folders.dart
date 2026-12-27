import '../../../controllers/subscription_controller.dart';
import '../../../models/auto_select.dart';
import '../../../models/codec/auto_group_record.dart';
import '../../../models/codec/node_link_record.dart';
import '../../../models/node_spec.dart';
import '../../../models/ui_msg.dart'
    show MainDirectionWithoutServers, ServerNameTaken;
import '../../../models/server_list.dart';
import '../../copy_names.dart';
import '../../node_link_address.dart';
import '../../safe_regex.dart';
import '../../probe/probe_controller.dart' show ProbeController;
import '../../probe/probe_detour.dart';
import '../../probe/probe_runner.dart';
import '../../rule_target_facts.dart';
import '../../settings_storage.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../serializers/subs.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_auto.dart';
import '_body.dart';
import '_shared.dart';

/// §238 — `/folders/*` — CRUD папок серверов (§234) + headless probe (§236).
///
/// Папка — entry в общем списке `/subs` (kind=FolderServers), поэтому
/// адресация по стабильному `id` entry. Члены адресуются **позиционным
/// индексом** (у FolderMember нет id) — после remove/ungroup/reorder индексы
/// съезжают; write-ответы возвращают свежий снапшот папки, по нему строить
/// следующий вызов. Meta папки (name/enabled/tag_prefix/detour_policy)
/// правится существующим `PATCH /subs/{id}` — здесь не дублируется.
///
/// Routes:
/// - `GET    /folders`                          → list (только folder-entries)
/// - `POST   /folders`                          → create (body: `{"name":"..."}`)
/// - `GET    /folders/{id}`                     → single + members
/// - `POST   /folders/{id}/copy`                → копия папки, как Duplicate:
///                                                `{"name"?, "tag_prefix"?}`
/// - `DELETE /folders/{id}[?keep_servers=true]` → delete; keep_servers выносит
///                                                члены одиночными серверами
/// - `POST   /folders/{id}/members`             → add: `{"input":"..."}` (paste,
///                                                опц. `name_fallback`) ИЛИ
///                                                `{"url":"..."}` (URL-снапшот)
/// - `PATCH  /folders/{id}/members/{idx}`       → subset `{raw,enabled,detour,tls}`
/// - `DELETE /folders/{id}/members/{idx}`       → remove member
/// - `POST   /folders/{id}/members/reorder`     → `{"order":[старые индексы]}`
/// - `POST   /folders/{id}/members/{idx}/ungroup` → член → одиночный сервер
/// - `POST   /folders/{id}/members/{idx}/move`  → `{"to":"<folder id>"}`
/// - `POST   /folders/{id}/move-server`         → `{"server_id":"<subs id>"}` —
///                                                одиночный сервер в папку
/// - `POST   /folders/{id}/probe`               → Test servers; body опц.
///                                                `{"url":"...","timeout_ms":N}`
///
/// Все write'ы принимают `?rebuild=true`; чтения и write-ответы — `?reveal=true`
/// (raw членов несёт credentials, по умолчанию скрыт).
Future<DebugResponse> foldersHandler(DebugRequest req, DebugContext ctx) async {
  final path = req.path;

  if (path == '/folders') {
    return switch (req.method) {
      'GET' => _list(req, ctx),
      'POST' => _create(req, ctx),
      _ => throw BadRequest('method ${req.method} not allowed on /folders'),
    };
  }

  if (!path.startsWith('/folders/')) throw NotFound('folders path: $path');
  final segs = path.substring('/folders/'.length).split('/');
  final id = segs.first;
  if (id.isEmpty) throw NotFound('folders path: $path');

  // /folders/{id}
  if (segs.length == 1) {
    return switch (req.method) {
      'GET' => _single(id, req, ctx),
      'DELETE' => _deleteFolder(id, req, ctx),
      _ => throw BadRequest('method ${req.method} not allowed on /folders/{id}'),
    };
  }

  void requirePost() {
    if (req.method != 'POST') {
      throw BadRequest('${segs.last} requires POST, got ${req.method}');
    }
  }

  if (segs.length == 2) {
    switch (segs[1]) {
      case 'members':
        requirePost();
        return _addMembers(id, req, ctx);
      case 'move-server':
        requirePost();
        return _moveServerIn(id, req, ctx);
      case 'copy':
        requirePost();
        return _copyFolder(id, req, ctx);
      case 'probe':
        requirePost();
        return _probe(id, req, ctx);
    }
  }
  if (segs.length == 3 && segs[1] == 'members' && segs[2] == 'reorder') {
    requirePost();
    return _reorderMembers(id, req, ctx);
  }
  if (segs.length == 3 && segs[1] == 'members') {
    return switch (req.method) {
      'PATCH' => _updateMember(id, segs[2], req, ctx),
      'DELETE' => _removeMember(id, segs[2], req, ctx),
      _ => throw BadRequest(
          'method ${req.method} not allowed on /folders/{id}/members/{idx}'),
    };
  }
  if (segs.length == 4 && segs[1] == 'members') {
    switch (segs[3]) {
      case 'ungroup':
        requirePost();
        return _ungroupMember(id, segs[2], req, ctx);
      case 'move':
        requirePost();
        return _moveMember(id, segs[2], req, ctx);
    }
  }

  throw NotFound('folders path: $path');
}

/// Entry по id, обязан быть папкой. Не-папка → 409 (диагностируемее, чем 404,
/// при путанице `/subs/{id}` vs `/folders/{id}`).
(int, SubscriptionEntry, FolderServers) _requireFolder(
  SubscriptionController sub,
  String id,
) {
  final idx = sub.entries.indexWhere((e) => e.id == id);
  if (idx < 0) throw NotFound('folder: $id');
  final entry = sub.entries[idx];
  final list = entry.list;
  if (list is! FolderServers) {
    throw Conflict('entry $id is ${list.type}, not a folder');
  }
  return (idx, entry, list);
}

int _memberIndex(String seg, FolderServers folder) {
  final i = int.tryParse(seg);
  if (i == null) throw NotFound('member index: $seg');
  if (i < 0 || i >= folder.members.length) {
    throw NotFound(
        'member index $i out of range (folder has ${folder.members.length} members)');
  }
  return i;
}

Future<DebugResponse> _list(DebugRequest req, DebugContext ctx) async {
  final sub = ctx.requireSub();
  final reveal = req.qBool('reveal');
  final targets =
      await RuleTargetFacts.load([for (final e in sub.entries) e.list]);
  return JsonResponse([
    for (final e in sub.entries)
      if (e.list is FolderServers)
        {
          ...serializeFolderEntry(e, reveal: reveal),
          ...targets.ofSource(e.list),
        },
  ]);
}

Future<DebugResponse> _single(String id, DebugRequest req, DebugContext ctx) async {
  final sub = ctx.requireSub();
  final (_, entry, _) = _requireFolder(sub, id);
  return JsonResponse({
    ...serializeFolderEntry(entry, reveal: req.qBool('reveal')),
    ...await sourceTargetFields(sub, entry.list),
  });
}

Future<DebugResponse> _create(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'name'});
  final name = fieldString(body, 'name') ?? '';
  if (name.trim().isEmpty) {
    throw const BadRequest('field "name" required');
  }
  final sub = ctx.requireSub();
  final before = sub.entries.map((e) => e.id).toSet();
  await sub.addFolder(name.trim());
  final entry = sub.entries.where((e) => !before.contains(e.id)).firstOrNull;
  if (entry == null) throw const InternalError('folder was not created');
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    ...serializeFolderEntry(entry, reveal: req.qBool('reveal')),
    ...extras,
  }, status: 201);
}

/// Пункт Duplicate… папки с теми же умолчаниями: имя и префикс «X #2», копия
/// под оригиналом, выключена; серверы сохраняют имена.
Future<DebugResponse> _copyFolder(
    String id, DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'name', 'tag_prefix'});
  final name = fieldString(body, 'name')?.trim() ?? '';
  final prefix = fieldString(body, 'tag_prefix');
  final sub = ctx.requireSub();
  final (idx, entry, folder) = _requireFolder(sub, id);
  final at = await sub.duplicateFolderAt(
      idx,
      name.isNotEmpty
          ? name
          : nextCopyLabel(entry.name.trim(),
              sub.entries.map((e) => e.name.trim()).toSet().contains),
      tagPrefix: prefix ??
          nextFolderCopyPrefix(
              folder.tagPrefix, sub.entries.map((e) => e.list.tagPrefix)));
  if (at == null) throw const InternalError('folder was not copied');
  final copy = sub.entries[at];
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    ...serializeFolderEntry(copy, reveal: req.qBool('reveal')),
    'from': id,
    ...extras,
  }, status: 201);
}

Future<DebugResponse> _deleteFolder(String id, DebugRequest req, DebugContext ctx) async {
  final sub = ctx.requireSub();
  final (idx, _, folder) = _requireFolder(sub, id);
  final keepServers = req.qBool('keep_servers');
  final retargeted =
      keepServers
          ? await sub.replaceTagsAt(idx)
          : await sub.serverTargetTagsAt(idx);
  final target = await deleteTarget(req, retargeted);
  await sub.deleteFolderAt(idx, keepServers: keepServers, to: target);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'folder-delete',
    'id': id,
    'keep_servers': keepServers,
    'members_count': folder.members.length,
    if (retargeted.isNotEmpty)
      'healed': {'target': target, 'tags': retargeted},
    ...extras,
  });
}

Future<DebugResponse> _addMembers(String id, DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'input', 'url', 'name_fallback'});
  final input = fieldString(body, 'input');
  final url = fieldString(body, 'url');
  if ((input == null) == (url == null)) {
    throw const BadRequest(
        'body must contain exactly one of "input" (paste) or "url" (one-shot snapshot)');
  }
  if (url != null && body.containsKey('name_fallback')) {
    throw const BadRequest('field "name_fallback" applies only with "input"');
  }
  final sub = ctx.requireSub();
  final (idx, entry, folder) = _requireFolder(sub, id);
  final before = folder.members.length;

  if (input != null) {
    if (input.trim().isEmpty) throw const BadRequest('field "input" is empty');
    final err = await sub.addMembersToFolder(idx, input,
        nameFallback: fieldString(body, 'name_fallback'));
    if (err != null) {
      throw BadRequest('add members rejected: ${err.renderEn()}');
    }
  } else {
    if (url!.trim().isEmpty) throw const BadRequest('field "url" is empty');
    final err = await sub.addUrlSnapshotToFolder(idx, url);
    if (err != null) {
      throw UpstreamError('url snapshot failed: ${err.renderEn()}');
    }
  }

  final after = (entry.list as FolderServers).members.length;
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'folder-members-add',
    'added': after - before,
    'folder': serializeFolderEntry(entry, reveal: req.qBool('reveal')),
    if (input != null) ...removedLinksField(sub),
    ...extras,
  }, status: 201);
}

const _memberFields = {'raw', 'force', 'enabled', 'detour', 'tls'};

/// Только у узла автовыбора: имя и состав с параметрами.
const _groupMemberFields = {'tag', 'group'};

Future<DebugResponse> _updateMember(
  String id,
  String idxSeg,
  DebugRequest req,
  DebugContext ctx,
) async {
  final sub = ctx.requireSub();
  final (_, entry, folder) = _requireFolder(sub, id);
  final i = _memberIndex(idxSeg, folder);
  final shown = [
    for (final reveal in const [false, true])
      serializeFolderMember(folder.members[i], i,
          folderId: folder.id, reveal: reveal),
  ];
  final auto = folder.members[i].node;
  final body = strictBody(
      req,
      {
        ..._memberFields,
        ...auto is AutoSelectSpec ? _groupMemberFields : kNodeFlagFields.keys,
      },
      shown: shown,
      notes: const {
        'handshake_detour': kHandshakeFieldNote,
        'group': 'field "group" applies only to an auto node',
      });
  dropShownRaw(body, shown);

  final rawField = fieldString(body, 'raw');
  final force = fieldBool(body, 'force') ?? false;
  final enabled = fieldBool(body, 'enabled');
  // §439 (D-112) — ссылка `{folder_id?, tag}`; строка читается терпимо:
  // сырой тег соседа по папке — парой (S1), иначе корневой ссылкой.
  final detourField = fieldNodeLink(body, 'detour');
  // §636 — узловая TLS-политика члена; проверка до любых записей.
  final tlsField = fieldTlsPatch(body, folder.members[i].tls);
  final group = auto is AutoSelectSpec ? _groupField(body, folder, i, auto) : null;
  final hasFlags = body.keys.any(kNodeFlagFields.containsKey);
  if (rawField == null &&
      enabled == null &&
      detourField == null &&
      group == null &&
      !hasFlags &&
      tlsField == null) {
    throw const BadRequest('body must contain at least one of "raw", '
        '"enabled", "detour", "tls" or a switch of the server');
  }

  // Узел автовыбора — группа со своим составом: текст сервера её бы стёр.
  final member = folder.members[i];
  if (rawField != null && member.node?.isGroup == true) {
    throw Conflict('member $i is an auto node: "raw" would replace the group '
        'with a server. To change the group, send "group". To replace it, DELETE the member and POST the server to '
        '/folders/{id}/members');
  }

  // 031F — всё проверяется до первой записи: отказ не оставляет применённой
  // половину запроса. Detour — по папке, какой она станет после правки текста.
  final raw = rawField == null
      ? null
      : await checkNodeRaw(
          rawField,
          currentRaw: member.raw,
          current: member.node,
          force: force,
        );
  final edited = sub.folderWithMemberEdit(
    folder,
    i,
    raw: raw?.text,
    enabled: enabled,
  );
  if (edited == null) {
    throw const BadRequest('raw rejected: no node could be parsed, '
        'the current one is kept');
  }
  final flags = fieldNodeFlags(body, edited.members[i].node);
  final detour = detourField == null
      ? null
      : liftSiblingLink(detourField, folder.id, containerRawTagSet(edited));
  if (detour != null) {
    // §239 — self и петля внутри папки — 400.
    if (edited.members[i].node case final n?) {
      await refuseDetourLoop(sub, edited, [n], detour);
    }
    final err = await sub.memberDetourRefusal(edited, i, detour);
    // Главное Направление осталось бы без серверов — 409, как в UI отказ.
    if (err is MainDirectionWithoutServers) throw Conflict(err.renderEn());
    if (err != null) throw BadRequest('detour rejected: ${err.renderEn()}');
  }
  // Члены адресуются местом: папку изменили за время проверок — не писать.
  final idx = sub.entries.indexOf(entry);
  if (idx < 0 || !identical(entry.list, folder)) {
    throw const Conflict('the folder changed during the request; '
        'read it again and retry');
  }

  if (raw != null) {
    final err = await sub.updateMemberAt(idx, i, raw.text,
        dialect: raw.dialect);
    if (err is ServerNameTaken) {
      throw Conflict('raw rejected: ${err.renderEn()} Free name: '
          '"${err.suggested}"', suggested: err.suggested);
    }
    if (err != null) throw BadRequest('raw rejected: ${err.renderEn()}');
  }
  if (group != null) {
    final err = await sub.updateAutoMemberAt(idx, i, group);
    if (err != null) throw BadRequest('group rejected: ${err.renderEn()}');
  }
  if (enabled != null) {
    await sub.setMembersEnabled(idx, {i}, enabled);
  }
  if (detour != null) {
    final err = await sub.setMemberDetour(idx, i, detour);
    if (err != null) throw BadRequest('detour rejected: ${err.renderEn()}');
  }
  if (tlsField != null) {
    final err = await sub.setMemberTls(idx, i, tlsField);
    if (err != null) throw BadRequest('tls rejected: ${err.renderEn()}');
  }

  for (final MapEntry(:key, :value) in flags.entries) {
    final err = await sub.setNodeRecordFlag(idx, i, key, value);
    if (err != null) throw BadRequest('${key.name} rejected: ${err.renderEn()}');
  }

  final reveal = req.qBool('reveal');
  final current = (entry.list as FolderServers).members[i];
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'folder-member-update',
    'member': serializeFolderMember(current, i,
        folderId: folder.id, reveal: reveal),
    'folder': serializeFolderEntry(entry, reveal: reveal),
    if (raw != null && raw.extrasDropped) 'raw_extras_dropped': true,
    ...extras,
  });
}

/// Узел автовыбора [auto] с `tag` и `group` из тела поверх нынешних; `null` —
/// их в теле нет. Состав явный (`members`) или правилом (`members_rule`):
/// присланное снимает другое.
AutoSelectSpec? _groupField(Map<String, dynamic> body, FolderServers folder,
    int i, AutoSelectSpec auto) {
  if (!body.containsKey('tag') && !body.containsKey('group')) return null;
  final m = folder.members[i];
  final record = autoGroupMemberToRecord(m, auto, folder.id);
  final now = (record['group'] as Map).cast<String, dynamic>();
  final tag = fieldString(body, 'tag')?.trim() ?? auto.tag;
  if (tag.isEmpty) throw const BadRequest('field "tag" must not be empty');
  if (tag != auto.tag && containerRawTagSet(folder).contains(tag)) {
    throw Conflict('the name "$tag" is already taken in this folder');
  }
  final raw = body['group'] ?? const <String, dynamic>{};
  if (raw is! Map) {
    throw BadRequest('field "group" must be object, got ${raw.runtimeType}');
  }
  final patch = raw.cast<String, dynamic>();
  if (patch.containsKey('members') && patch.containsKey('members_rule')) {
    throw const BadRequest('"group.members" and "group.members_rule" cannot '
        'be sent together');
  }
  final next = {
    for (final e in now.entries)
      if (!(e.key == 'members' && patch.containsKey('members_rule')) &&
          !(e.key == 'members_rule' && patch.containsKey('members')))
        e.key: e.value,
    ...patch,
    if (patch.containsKey('strategy'))
      'strategy': strategyPatch(
          patch['strategy'],
          (now['strategy'] as Map?)?.cast<String, dynamic>() ?? const {},
          'group.strategy'),
  };
  final unknown = <String>[], notes = <String>[];
  final read = autoGroupMemberFromRecord(
      {...record, 'tag': tag, 'group': next},
      folderId: folder.id, where: 'group', unknown: unknown, notes: notes);
  if (unknown.isNotEmpty) {
    throw BadRequest('unknown field(s) ${unknown.join(', ')}');
  }
  if (notes.isNotEmpty) throw BadRequest(notes.join('; '));
  final node = read.member.node;
  if (node is! AutoSelectSpec) throw const BadRequest('"group" is not a group');
  if (node.membership case ExplicitMembers(:final members)
      when patch.containsKey('members')) {
    final names = containerRawTagSet(folder);
    for (final l in members) {
      if (l.folderId == folder.id && names.contains(l.tag) && l.tag != auto.tag) {
        continue;
      }
      throw BadRequest('Not saved: "${l.tag}" is not a server of this folder');
    }
  }
  if (node.membership case RuleMembers(:final include, :final exclude)) {
    for (final r in [include, exclude]) {
      if (r.isNotEmpty && tryCompileRegex(r, caseSensitive: false) == null) {
        throw BadRequest('"$r" is not a valid regex');
      }
    }
  }
  return auto.copyWith(
    tag: node.tag,
    label: node.label,
    membership: node.membership,
    params: node.params,
    poolBadge: node.poolBadge,
    manualDefault: node.manualDefault,
    genus: node.genus,
  );
}

Future<DebugResponse> _removeMember(
  String id,
  String idxSeg,
  DebugRequest req,
  DebugContext ctx,
) async {
  final sub = ctx.requireSub();
  final (idx, entry, folder) = _requireFolder(sub, id);
  final i = _memberIndex(idxSeg, folder);
  final retargeted = await sub.serverTargetTagsAt(idx, members: {i});
  final target = await deleteTarget(req, retargeted);
  await sub.removeMemberAt(idx, i, to: target);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'folder-member-delete',
    'index': i,
    if (retargeted.isNotEmpty)
      'healed': {'target': target, 'tags': retargeted},
    'folder': serializeFolderEntry(entry, reveal: req.qBool('reveal')),
    ...extras,
  });
}

Future<DebugResponse> _reorderMembers(String id, DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'order'});
  final order = fieldIntList(body, 'order');
  if (order == null) {
    throw const BadRequest(
        'body must contain "order": [old member indexes in new order]');
  }
  final sub = ctx.requireSub();
  final (idx, entry, folder) = _requireFolder(sub, id);
  final n = folder.members.length;
  if (order.length != n ||
      order.toSet().length != n ||
      order.any((i) => i < 0 || i >= n)) {
    throw BadRequest(
        'order must be a full permutation of member indexes 0..${n - 1}');
  }
  await sub.applyMembersOrder(idx, order);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'folder-members-reorder',
    'count': n,
    'folder': serializeFolderEntry(entry, reveal: req.qBool('reveal')),
    ...extras,
  });
}

Future<DebugResponse> _ungroupMember(
  String id,
  String idxSeg,
  DebugRequest req,
  DebugContext ctx,
) async {
  final sub = ctx.requireSub();
  final (idx, entry, folder) = _requireFolder(sub, id);
  final i = _memberIndex(idxSeg, folder);
  if (folder.members[i].node?.isGroup == true) {
    throw Conflict('member $i is an auto node: it cannot leave its folder');
  }
  final before = sub.entries.map((e) => e.id).toSet();
  await sub.ungroupMemberAt(idx, i);
  // Одиночный сервер вставляется сразу после папки — но id надёжнее диффом.
  final created = sub.entries.where((e) => !before.contains(e.id)).firstOrNull;
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'folder-member-ungroup',
    'index': i,
    'server_id': created?.id,
    'folder': serializeFolderEntry(entry, reveal: req.qBool('reveal')),
    ...extras,
  });
}

Future<DebugResponse> _moveMember(
  String id,
  String idxSeg,
  DebugRequest req,
  DebugContext ctx,
) async {
  final body = strictBody(req, const {'to'});
  final to = fieldString(body, 'to') ?? '';
  if (to.isEmpty) {
    throw const BadRequest('field "to" required (target folder id)');
  }
  final sub = ctx.requireSub();
  final (fromIdx, _, folder) = _requireFolder(sub, id);
  final i = _memberIndex(idxSeg, folder);
  final (toIdx, toEntry, _) = _requireFolder(sub, to);
  final err = await sub.moveMemberToFolder(fromIdx, i, toIdx);
  if (err != null) throw Conflict('move rejected: ${err.renderEn()}');
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'folder-member-move',
    'index': i,
    'to': to,
    'folder': serializeFolderEntry(toEntry, reveal: req.qBool('reveal')),
    ...extras,
  });
}

Future<DebugResponse> _moveServerIn(String id, DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'server_id'});
  final serverId = fieldString(body, 'server_id') ?? '';
  if (serverId.isEmpty) {
    throw const BadRequest('field "server_id" required (single-server subs entry id)');
  }
  final sub = ctx.requireSub();
  final (folderIdx, entry, _) = _requireFolder(sub, id);
  final serverIdx = sub.entries.indexWhere((e) => e.id == serverId);
  if (serverIdx < 0) throw NotFound('server: $serverId');
  final err = await sub.moveServerToFolder(serverIdx, folderIdx);
  // Пред-проверки сняли not-found ветки; остаток — «не одиночный сервер».
  if (err != null) throw Conflict('move rejected: ${err.renderEn()}');
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'folder-move-server',
    'server_id': serverId,
    'folder': serializeFolderEntry(entry, reveal: req.qBool('reveal')),
    ...extras,
  });
}

/// §236 — headless «Test servers»: probe-сессия рядом с (или через) боевое
/// ядро, результаты по каждому члену в ответе. Хендлер async — HTTP-сервер
/// (HttpServer.listen конкурентен) остаётся отзывчивым во время теста
/// (device-verified: /ping 17мс при идущем probe). Синхронный ПО ОТВЕТУ:
/// worst-case ~members/6 × timeout_ms; при больших папках снижать
/// timeout_ms, чтобы уложиться в request-timeout сервера (30с).
Future<DebugResponse> _probe(String id, DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'url', 'timeout_ms'});
  final sub = ctx.requireSub();
  final (_, _, folder) = _requireFolder(sub, id);

  var url = fieldString(body, 'url');
  var timeoutMs = fieldInt(body, 'timeout_ms');
  if (url == null || timeoutMs == null) {
    // Дефолты — глобальные ping_options, как у кнопки Test servers в UI.
    final ping = await SettingsStorage.getPingOptions();
    url ??= (ping['url'] as String?)?.trim() ?? '';
    timeoutMs ??= (ping['timeout_ms'] as num?)?.toInt() ?? 3000;
  }
  if (timeoutMs <= 0) throw const BadRequest('field "timeout_ms" must be > 0');

  final results = <int, ProbeResult>{};
  // §730 — detour папки и личные detour членов, как у кнопки в UI.
  final detourPlan = probeDetourPlanOf(
      folder, [for (final e in sub.entries) e.list]);
  // §296 — probe над списком нод; порядок членов = index результата (ниже
  // ответ строится по тем же folder.members[i]).
  final err = await ProbeRunner().run(
    [for (final m in folder.members) m.node],
    tlsByIndex: ProbeController.probeTlsOf(folder), // §636
    detourPlan: detourPlan, // §730
    url: url,
    timeoutMs: timeoutMs,
    onResult: (i, r) => results[i] = r,
  );
  // §349 — kProbeVpnRunning: внутренний маркер (UI мапит его в свой текст,
  // probe_runner.dart:12 «наружу как сообщение не идёт») — Debug API обязан
  // отдать внятный 409, а не '__vpn_running__'.
  if (err == kProbeVpnRunning) {
    throw const Conflict('VPN is running — stop it before probing');
  }
  if (err.isNotEmpty) throw UpstreamError('probe failed to start: $err');

  final summary = <String, int>{};
  final out = <Map<String, Object?>>[];
  for (var i = 0; i < folder.members.length; i++) {
    final r = results[i] ?? const ProbeResult(ProbeStatus.pending);
    final status = _probeStatusWire(r.status);
    summary[status] = (summary[status] ?? 0) + 1;
    out.add({
      'index': i,
      'tag': folder.members[i].node?.tag,
      'status': status,
      if (r.status == ProbeStatus.ok) 'delay_ms': r.delayMs,
      if (r.message.isNotEmpty) 'message': r.message,
      ..._probeDetourWire(detourPlan.at(i)),
    });
  }
  return JsonResponse({
    'ok': true,
    'action': 'folder-probe',
    'id': id,
    'url': url,
    'timeout_ms': timeoutMs,
    'results': out,
    'summary': summary,
  });
}

/// §730 — `detour`: `applied` (с `detour_via` — тегом цели) | `unapplied`;
/// у члена без detour полей нет.
Map<String, Object?> _probeDetourWire(ProbeDetourRoute r) => switch (r.kind) {
      ProbeDetourKind.none => const {},
      ProbeDetourKind.applied => {
          'detour': 'applied',
          'detour_via': r.targetLabel,
        },
      ProbeDetourKind.unapplied => const {'detour': 'unapplied'},
      ProbeDetourKind.needsVpn => const {},
    };

String _probeStatusWire(ProbeStatus s) => switch (s) {
      ProbeStatus.pending => 'pending',
      ProbeStatus.ok => 'ok',
      ProbeStatus.failed => 'failed',
      ProbeStatus.broken => 'broken',
      ProbeStatus.invalid => 'invalid',
      ProbeStatus.group => 'group', // §336
      ProbeStatus.needsVpn => 'needs_vpn',
    };
