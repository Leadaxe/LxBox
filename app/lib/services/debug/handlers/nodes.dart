import 'package:flutter/services.dart' show PlatformException;

import '../../../controllers/subscription_controller.dart';
import '../../../models/codec/node_link_record.dart';
import '../../../models/ui_msg.dart' 
    show CopyNameTaken, MainDirectionWithoutServers;
import '../../../models/node_link.dart';
import '../../../models/server_list.dart';
import '../../../vpn/cc_channel.dart';
import '../../node_link_address.dart';
import '../../../models/node_spec.dart';
import '../../../models/template_vars.dart';
import '../../contract/body_sanitizer.dart' show carriesPrivateKeyByRegistry;
import '../../masque_tunnel_status.dart' show kMasqueClientType;
import '../../tag_resolver.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import '_shared.dart';
import 'nodes_measure.dart';
import 'vpn_wait.dart' show kNodesTestPath;

/// `/nodes/*` — Фича 478. Узел глазами ЭМИТТЕРА, а не хранения.
///
/// Почему отдельно от `/subs/{id}`: там узел виден так, как лежит (`raw`,
/// секции, поля записи), а проверять надо ещё и обратную сторону — что
/// приложение отдаст наружу по этому узлу. Между ними стоит эмиттер, и
/// расхождение видно только когда обе стороны читаются рядом.
///
/// Routes:
/// - `GET /nodes/link?tag=<tag>` → ссылка узла (тот же emit, что у Copy link)
/// - `PATCH /nodes/{tag}[?rebuild=true]` → `{"detour": <tag | {folder_id?,
///   tag} | null>}` — §762: личный detour узла по тегу (одиночный сервер —
///   `override_detour` записи, член папки — `detour` члена)
/// - `POST /nodes/{tag}/copy[?rebuild=true]` → копия сервера, как Duplicate
/// - `POST /nodes/test?…` → замер серверов таблицей ([nodesTest])
Future<DebugResponse> nodesHandler(DebugRequest req, DebugContext ctx) async {
  final s = req.uri.pathSegments;
  // Чтения узла по тегу нет: прочие методы на `/nodes/{tag}` — 404, как
  // любой чужой путь.
  if (req.method == 'PATCH' &&
      s.length == 2 &&
      s[0] == 'nodes' &&
      s[1] != 'link' &&
      s[1].isNotEmpty) {
    return _setDetour(s[1], req, ctx);
  }
  if (req.method == 'POST' &&
      s.length == 3 &&
      s[0] == 'nodes' &&
      s[1].isNotEmpty &&
      s[2] == 'copy') {
    return _copy(s[1], req, ctx);
  }
  if (req.path == '/nodes/status' && req.method == 'GET') return _status(req);
  if (req.path == kNodesTestPath && req.method == 'POST') {
    return nodesTest(req, ctx);
  }
  if (req.path != '/nodes/link') throw NotFound('nodes path: ${req.path}');
  if (req.method != 'GET') {
    throw BadRequest('method ${req.method} not allowed on /nodes/link');
  }
  return _link(req, ctx);
}

/// `GET /nodes/status?tag=<tag>` — состояние WG/AWG-узла в работающем ядре, как в
/// секции пиров на экране узла. Спящий узел не будится. Узел `masque-client`
/// (тип — по работающему конфигу) отвечает состоянием туннеля.
Future<DebugResponse> _status(DebugRequest req) async {
  final tag = req.requiredQuery('tag');
  final running = await CcChannel.instance.getOutboundConfig(tag);
  if (running?.effective['type'] == kMasqueClientType) return _masqueStatus(tag);
  final CcWireGuardStatus s;
  try {
    s = await CcChannel.instance.getWireGuardStatus(tag);
  } on PlatformException catch (e) {
    throw Conflict(e.message ?? e.code);
  }
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return JsonResponse({
    'tag': tag,
    'state': s.endpointState,
    'idle_s': s.idleSinceSeconds,
    'peers': [
      for (final p in s.peers)
        {
          'public_key': p.publicKey,
          'endpoint': p.endpoint,
          'last_handshake_s_ago':
              p.lastHandshakeUnix == 0 ? null : now - p.lastHandshakeUnix,
          'rx': p.rxBytes,
          'tx': p.txBytes,
          'session_rx': p.sessionRxBytes,
          'session_tx': p.sessionTxBytes,
        },
    ],
  });
}

Future<DebugResponse> _masqueStatus(String tag) async {
  final CcMasqueStatus s;
  try {
    s = await CcChannel.instance.getMasqueStatus(tag);
  } on PlatformException catch (e) {
    throw Conflict(e.message ?? e.code);
  }
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  int? ago(int unix) => unix == 0 ? null : now - unix;
  String? text(String v) => v.isEmpty ? null : v;
  return JsonResponse({
    'tag': tag,
    'type': kMasqueClientType,
    'state': s.state,
    'transport': text(s.transport),
    'connected_s_ago': ago(s.connectedSinceUnix),
    'last_error': text(s.lastError),
    'last_error_s_ago': ago(s.lastErrorUnix),
    'http3_error': text(s.http3Error),
    'http3_error_s_ago': ago(s.http3ErrorUnix),
    'handshake_detour': text(s.handshakeDetour),
  });
}

/// `GET /nodes/link?tag=<tag>` — экспорт узла ссылкой: ровно то, что кладёт в
/// буфер `Copy link` (`NodeSpec.shareUri()`), без экрана и без буфера обмена.
///
/// [tag] принимается и «как в конфиге» (с префиксом подписки), и голым: экран
/// адресует узлы первым, хранение — вторым, и заставлять проверяющего
/// угадывать, какой из них взял этот путь, незачем.
///
/// `uri` несёт credentials → только с `?reveal=true`. Без флага ответ
/// `{error:"reveal required"}` без ссылки (как `raw` члена папки).
///
/// Диалога про приватный ключ здесь нет — спрашивать некого. Вместо него в
/// ответе едет `private_key: true`: тот же признак, по которому экран решает
/// спросить (§466), так что предупреждение не теряется, а становится данными.
///
/// `{error}` вместо `{uri}` — когда узел найден, но ссылкой не выражается
/// (группы §208 и прочие узлы, собранные приложением без текста): это не 404,
/// узел есть, и ответ обязан отличать «нет узла» от «нет ссылки».
Future<DebugResponse> _link(DebugRequest req, DebugContext ctx) async {
  final sub = ctx.requireSub();
  final tag = (req.q('tag') ?? '').trim();
  if (tag.isEmpty) throw const BadRequest('param "tag" required');

  final hit = _findByTag(tag, sub);
  if (hit == null) throw NotFound('node by tag: $tag');

  if (!req.qBool('reveal')) {
    return JsonResponse({
      'tag': hit.tag,
      'protocol': hit.protocol,
      'private_key': carriesPrivateKeyByRegistry(hit.emit(TemplateVars.empty).map),
      'error': 'reveal required',
    });
  }

  final uri = hit.shareUri();
  if (uri.isEmpty) {
    return JsonResponse({
      'tag': hit.tag,
      'protocol': hit.protocol,
      'error': 'node has no link form',
    });
  }
  return JsonResponse({
    'tag': hit.tag,
    'protocol': hit.protocol,
    'uri': uri,
    // §466 — ссылка несёт приватный ключ владельца.
    'private_key': carriesPrivateKeyByRegistry(hit.emit(TemplateVars.empty).map),
  });
}

/// Поиск узла по тегу — та же логика, что у экрана (`node_actions.dart`):
/// снимаем префикс подписки и идём по узлам, включая звенья цепочки (§404).
/// Дополнительно принимаем уже голый тег: снаружи адресуют и так.
NodeSpec? _findByTag(String tag, SubscriptionController sub) {
  for (final e in sub.entries) {
    final base = TagResolver.stripPrefix(tag, e.tagPrefix);
    for (final n in e.list.nodes) {
      for (NodeSpec? hop = n; hop != null; hop = hop.chained) {
        if (hop.tag == base || hop.tag == tag) return hop;
      }
    }
  }
  return null;
}

/// §762 — `PATCH /nodes/{tag}`: detour узла по его тегу, тем же путём, что
/// экран узла (§237): одиночный сервер — `override_detour` записи, член
/// папки — `setMemberDetour` (отказ self/цикла — 400). У узла подписки
/// своего detour нет — только общий у подписки (`PATCH /subs/{id}`
/// `override_detour`), поэтому 409 с подсказкой. Тег — как в конфиге или
/// голый, URL-encoded.
Future<DebugResponse> _setDetour(
    String tag, DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'detour'});
  if (!body.containsKey('detour')) {
    throw const BadRequest('field "detour" required (tag, {folder_id?, tag} '
        'or null)');
  }
  final link = fieldNodeLink(body, 'detour')!;
  final sub = ctx.requireSub();
  for (var idx = 0; idx < sub.entries.length; idx++) {
    final e = sub.entries[idx];
    final base = TagResolver.stripPrefix(tag, e.tagPrefix);
    bool hit(NodeSpec? n) => n != null && (n.tag == base || n.tag == tag);
    final list = e.list;
    if (list is UserServer) {
      if (!list.nodes.any(hit)) continue;
      await refuseDetourLoop(sub, list, list.nodes, link);
      // Главное Направление не должно остаться без серверов (409).
      final refusal = await sub.mainDirectionDetourCheck(
          e.withDetourPolicy(e.detourPolicy.copyWith(overrideDetour: link)),
          [link]);
      if (refusal != null) throw Conflict(refusal.renderEn());
      e.overrideDetour = link;
      await sub.persistSources();
      return _detourResponse(req, ctx, e, e.overrideDetour, tag);
    }
    if (list is FolderServers) {
      final i = list.members.indexWhere((m) => hit(m.node));
      if (i < 0) continue;
      final lifted =
          liftSiblingLink(link, list.id, containerRawTagSet(list));
      await refuseDetourLoop(sub, list, [list.members[i].node!], lifted);
      final err = await sub.setMemberDetour(idx, i, lifted);
      if (err is MainDirectionWithoutServers) throw Conflict(err.renderEn());
      if (err != null) throw BadRequest('detour rejected: ${err.renderEn()}');
      final now = (sub.entries[idx].list as FolderServers).members[i].detour;
      return _detourResponse(req, ctx, sub.entries[idx], now, tag);
    }
    if (list.nodes.any(hit)) {
      throw Conflict('node "$tag" belongs to a subscription: a subscription '
          'node has no own detour; use PATCH /subs/${e.id} '
          '{"override_detour": ...} (all its nodes)');
    }
  }
  throw NotFound('node by tag: $tag');
}

/// `POST /nodes/{tag}/copy` — пункт Duplicate меню сервера: копия следующей
/// строкой, выключена (иначе сразу встала бы во все Направления и группы), имя
/// «X #2» или `name` из тела. Узел подписки копируется одиночным сервером.
/// Ключ и ссылка узла наружу не идут.
Future<DebugResponse> _copy(
    String tag, DebugRequest req, DebugContext ctx) async {
  final asked =
      fieldString(strictBody(req, const {'name'}), 'name')?.trim();
  if (asked != null && asked.isEmpty) {
    throw const BadRequest('field "name" must be a non-empty string');
  }
  final sub = ctx.requireSub();
  for (var idx = 0; idx < sub.entries.length; idx++) {
    final e = sub.entries[idx];
    final base = TagResolver.stripPrefix(tag, e.tagPrefix);
    bool hit(NodeSpec? n) => n != null && (n.tag == base || n.tag == tag);
    final list = e.list;
    final member = list is FolderServers
        ? list.members.indexWhere((m) => hit(m.node))
        : -1;
    final node = list.nodes.where(hit).firstOrNull;
    if (list is FolderServers ? member < 0 : node == null) continue;
    final String? name;
    try {
      name = await switch (list) {
        FolderServers() => sub.duplicateMemberAt(idx, member, name: asked),
        SubscriptionServers() =>
          sub.duplicateSubscriptionNode(idx, node!, name: asked),
        _ => sub.duplicateServerAt(idx, name: asked),
      };
    } on CopyNameTaken catch (x) {
      throw Conflict(x.msg.renderEn());
    }
    if (name == null) throw Conflict('node "$tag" cannot be copied');
    final at = sub.entries.indexOf(e);
    final copy = list is FolderServers ? e : sub.entries[at + 1];
    final extras = await maybeRebuild(req, ctx);
    return JsonResponse({
      'ok': true,
      'action': 'node-copy',
      'from': tag,
      'tag': TagResolver.displayTag(copy.tagPrefix, name), // как в конфиге
      'entry_id': copy.id,
      if (list is FolderServers) 'member': member + 1,
      'kind': list is FolderServers ? 'FolderServers' : 'UserServer',
      'enabled': false,
      ...extras,
    }, status: 201);
  }
  throw NotFound('node by tag: $tag');
}

Future<DebugResponse> _detourResponse(DebugRequest req, DebugContext ctx,
    SubscriptionEntry e, NodeLink detour, String tag) async {
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'node-detour',
    'tag': tag,
    'entry_id': e.id,
    'kind': e.list is FolderServers ? 'FolderServers' : 'UserServer',
    'detour': nodeLinkToRecordOrNull(detour),
    ...extras,
  });
}
