import 'dart:math';

import 'package:flutter/services.dart' show PlatformException;

import '../../../controllers/subscription_controller.dart';
import '../../../models/codec/node_link_record.dart';
import '../../../models/ui_msg.dart' 
    show CopyNameTaken, MainDirectionWithoutServers, UiMsg;
import '../../../models/node_link.dart';
import '../../../models/server_list.dart';
import '../../../vpn/cc_channel.dart';
import '../../node_link_address.dart';
import '../../../models/node_spec.dart';
import '../../../models/template_vars.dart';
import '../../builder/handshake_detour.dart'
    show
        HandshakeMode,
        HandshakeWarmup,
        handshakeBlockOn,
        kHandshakeBlockMinCore,
        kHandshakeModeKey,
        kHandshakeWarmupKey;
import '../../contract/body_sanitizer.dart' show carriesPrivateKeyByRegistry;
import '../../direction_facts.dart' show directSelectedNow, directionHasNoServers;
import '../../masque_tunnel_status.dart' show kMasqueClientType;
import '../../settings_storage.dart';
import '../../builder/core_chain_capability.dart' show CoreVersionCache;
import '../../builder/tailscale_direct_detour.dart';
import '../../warp/masque_http.dart';
import '../../warp/masque_sni.dart' show isWarpMasque;
import '../../warp/warp_endpoint_picker.dart';
import '../../warp/warp_profile.dart';
import '../../warp/warp_server.dart';
import '../../wireguard/masquerade_source.dart' show masqueradeDomainError;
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
///   Вместо `detour` — `handshake_detour`: помощник узла WARP MASQUE, или
///   `handshake_detour_warmup`: "auto" | true | false, или
///   `handshake_detour_mode`: "auto" | "h3" | "h2", или `vhttp`: "auto" |
///   "h3" | "h2", или `sni`: имя | null, или
///   `warp_profile`: true | false | null (WARP по WireGuard), или `server` и
///   `port` (вместе или по одному): адрес сервера WARP, или
///   `direct_via_detour`: true | false (Tailscale).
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
  if (req.path == '/nodes/status' && req.method == 'GET') return _status(req, ctx);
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
Future<DebugResponse> _status(DebugRequest req, DebugContext ctx) async {
  final tag = coreTag(ctx, req.requiredQuery('tag'));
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
    'handshake_detour_udp': text(s.handshakeUdp),
    'handshake_detour_tunnel': text(s.handshakeTunnel),
    'handshake_detour_moved': s.handshakeMoved,
    'handshake_detour_failure': text(s.handshakeFailure),
    'handshake_detour_stage': text(s.handshakeStage),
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
///
/// `handshake_detour` вместо `detour` — помощник WARP MASQUE, через который
/// открывается туннель; отказы — [refuseHandshakeDetour]. За запрос — одно
/// поле: вместе они у узла не живут.
Future<DebugResponse> _setDetour(
    String tag, DebugRequest req, DebugContext ctx) async {
  final body = strictBody(
      req, const {
    'detour', 'handshake_detour', kHandshakeWarmupKey, 'sni', //
    kWarpProfileRecordKey, 'server', 'port', kMasqueHttpKey,
    kDirectViaDetourKey, kHandshakeModeKey,
  });
  if (body.isNotEmpty &&
      body.keys.every((k) => k == 'server' || k == 'port')) {
    final host = fieldString(body, 'server')
        ?.trim()
        .replaceAll(RegExp(r'^\[|\]$'), '');
    final port = fieldInt(body, 'port');
    final pool = (await WarpEndpointPicker.load()).scan;
    final lists = [
      for (final m in [true, false]) WarpServerLists(pool, masque: m),
    ];
    bool isBlock(String s) => lists.any((l) => l.isBlock(s));
    if (body.containsKey('server') &&
        (host == null || !isValidWarpHost(host) && !isBlock(host))) {
      throw const BadRequest('field "server" must be an IP address, a host '
          'name without a port or a block of GET /warp/servers');
    }
    if (body.containsKey('port') && !isValidPort(port)) {
      throw const BadRequest('field "port" must be from 1 to 65535');
    }
    return _editWarp(tag, 'server', host, req, ctx,
        (sub, i, member, node) {
      var to = host ?? node.server;
      if (isBlock(to)) {
        final own = lists.firstWhere((l) => l.masque == isWarpMasque(node));
        if (!own.isBlock(to)) {
          throw BadRequest('block $to is for Cloudflare WARP over '
              '${own.masque ? 'WireGuard' : 'MASQUE'}, this server is over '
              '${own.masque ? 'MASQUE' : 'WireGuard'}');
        }
        to = own.randomIn(to, Random.secure()) ?? node.server;
      }
      return sub.setWarpServer(i, member, to, port ?? node.port);
    });
  }
  if (body.length != 1) {
    throw const BadRequest('exactly one of "detour", "handshake_detour" '
        '(tag, {folder_id?, tag} or null), "$kHandshakeWarmupKey" ("auto", true '
        'or false), "$kHandshakeModeKey" ("auto", "h3" or "h2"), '
        '"$kMasqueHttpKey" ("auto", "h3" or "h2"), '
        '"sni" (name or null), "$kWarpProfileRecordKey" (true, false '
        'or null), "$kDirectViaDetourKey" (true or false) required; "server" '
        'and "port" may go together');
  }
  if (body.containsKey(kDirectViaDetourKey)) {
    final on = fieldBool(body, kDirectViaDetourKey);
    if (on == null) {
      throw const BadRequest(
          'field "$kDirectViaDetourKey" must be true or false');
    }
    return _editWarp(tag, kDirectViaDetourKey, on, req, ctx,
        (sub, i, member, node) {
      final block = on && node is TailscaleSpec
          ? directViaDetourBlockOf(node.body)
          : null;
      if (block != null) {
        throw BadRequest('Not saved: ${switch (block) {
          DirectViaDetourBlock.listenPort =>
            'Not available with a listening port ("listen_port" or '
                '"relay_server_port" in the server JSON)',
          DirectViaDetourBlock.inJson =>
            'Set in JSON ("wireguard_dialer.detour" in the server JSON)',
        }}');
      }
      return sub.setNodeRecordFlag(
          i, member, NodeRecordFlag.directViaDetour, on);
    });
  }
  if (body.containsKey(kHandshakeWarmupKey)) {
    final v = body[kHandshakeWarmupKey];
    final to = v == null ? null : HandshakeWarmup.of(v);
    if (to == null) {
      throw const BadRequest(
          'field "$kHandshakeWarmupKey" must be "auto" (with and without '
          'the warm-up in turn), true (on every connect) or false (never)');
    }
    return _editWarp(tag, kHandshakeWarmupKey, to.api, req, ctx,
        (sub, i, member, _) => sub.setHandshakeWarmup(i, member, to));
  }
  if (body.containsKey(kHandshakeModeKey)) {
    final v = body[kHandshakeModeKey];
    final to = v == null ? null : HandshakeMode.of(v);
    if (to == null) {
      throw const BadRequest('field "$kHandshakeModeKey" must be "auto" (UDP '
          'first, then a temporary HTTP/2 tunnel), "h3" (UDP only) or "h2" '
          '(the HTTP/2 tunnel at once)');
    }
    return _editWarp(tag, kHandshakeModeKey, to.name, req, ctx,
        (sub, i, member, _) => sub.setHandshakeMode(i, member, to));
  }
  if (body.containsKey(kMasqueHttpKey)) {
    final v = body[kMasqueHttpKey];
    final to = v == null ? MasqueHttp.auto : MasqueHttp.of(v);
    if (to == null) {
      throw const BadRequest('field "$kMasqueHttpKey" must be "auto" (HTTP/3 '
          'first, HTTP/2 if it does not connect; null is the same), "h3" '
          'or "h2"');
    }
    return _editWarp(tag, kMasqueHttpKey, to.name, req, ctx,
        (sub, i, member, node) {
      final list = sub.entries[i].list;
      final helper = switch (list) {
        FolderServers() => list.members[member!].handshakeDetour,
        UserServer() => list.handshakeDetour,
        _ => NodeLink.none,
      };
      if (to == MasqueHttp.h2 && helper.isNotEmpty) {
        throw BadRequest('Not saved: "${node.tag}" has a handshake detour '
            '("${helper.tag}"), and it works only over HTTP/3. Remove it '
            'first: PATCH /nodes/{tag} {"handshake_detour": null}.');
      }
      return sub.setMasqueHttp(i, member, to);
    });
  }
  if (body.containsKey(kWarpProfileRecordKey)) {
    final on = body[kWarpProfileRecordKey] == null
        ? null
        : fieldBool(body, kWarpProfileRecordKey);
    return _editWarp(tag, kWarpProfileRecordKey, on, req, ctx,
        (sub, i, member, _) => sub.setWarpProfile(i, member, on));
  }
  if (body.containsKey('sni')) {
    final sni =
        body['sni'] == null ? '' : fieldString(body, 'sni')!.trim();
    if (masqueradeDomainError('dns', sni) != null) {
      throw const BadRequest('field "sni" must be a domain name or null');
    }
    return _editWarp(tag, 'sni', sni.isEmpty ? null : sni, req, ctx,
        (sub, i, member, _) => sub.setMasqueSni(i, member, sni));
  }
  final handshake = body.containsKey('handshake_detour');
  final field = handshake ? 'handshake_detour' : 'detour';
  final link = fieldNodeLink(body, field)!;
  final sub = ctx.requireSub();
  for (var idx = 0; idx < sub.entries.length; idx++) {
    final e = sub.entries[idx];
    final base = TagResolver.stripPrefix(tag, e.tagPrefix);
    bool hit(NodeSpec? n) => n != null && (n.tag == base || n.tag == tag);
    final list = e.list;
    if (list is UserServer) {
      if (!list.nodes.any(hit)) continue;
      if (handshake) {
        await refuseHandshakeDetour(
            sub, list, list.nodes.firstWhere(hit), link);
        final err = await sub.setServerHandshakeDetour(
            sub.entries.indexOf(e), link);
        if (err is MainDirectionWithoutServers) throw Conflict(err.renderEn());
        if (err != null) throw BadRequest('$field rejected: ${err.renderEn()}');
        return _detourResponse(req, ctx, e, field,
            (e.list as UserServer).handshakeDetour, tag);
      }
      await refuseDetourLoop(sub, list, list.nodes, link);
      // Главное Направление не должно остаться без серверов (409).
      final refusal = await sub.mainDirectionDetourCheck(
          e.withDetourPolicy(e.detourPolicy.copyWith(overrideDetour: link)),
          [link]);
      if (refusal != null) throw Conflict(refusal.renderEn());
      e.overrideDetour = link;
      await sub.persistSources();
      return _detourResponse(req, ctx, e, field, e.overrideDetour, tag);
    }
    if (list is FolderServers) {
      final i = list.members.indexWhere((m) => hit(m.node));
      if (i < 0) continue;
      final lifted =
          liftSiblingLink(link, list.id, containerRawTagSet(list));
      final node = list.members[i].node!;
      if (handshake) {
        await refuseHandshakeDetour(sub, list, node, lifted);
      } else {
        await refuseDetourLoop(sub, list, [node], lifted);
      }
      // Члены адресуются местом: папку изменили за время проверок — не писать.
      final at = sub.entries.indexOf(e);
      if (at < 0 || !identical(e.list, list)) {
        throw const Conflict('the folder changed during the request; '
            'read it again and retry');
      }
      final err = handshake
          ? await sub.setMemberHandshakeDetour(at, i, lifted)
          : await sub.setMemberDetour(at, i, lifted);
      if (err is MainDirectionWithoutServers) throw Conflict(err.renderEn());
      if (err != null) throw BadRequest('$field rejected: ${err.renderEn()}');
      final now = (e.list as FolderServers).members[i];
      return _detourResponse(req, ctx, e, field,
          handshake ? now.handshakeDetour : now.detour, tag);
    }
    if (list.nodes.any(hit)) {
      if (handshake) {
        throw Conflict('node "$tag" belongs to a subscription, which has no '
            'handshake detour; copy it first (POST /nodes/{tag}/copy) and set '
            'the detour on the copy');
      }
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

/// Поле [field] в тексте узла WARP MASQUE: `handshake_detour_warmup` и
/// `handshake_detour_mode` (`auto` ключ снимает), `vhttp` или `sni` (`null` снимает). Тем же путём — поля
/// записи: `warp_profile` и `direct_via_detour` (Tailscale).
Future<DebugResponse> _editWarp(
    String tag,
    String field,
    Object? value,
    DebugRequest req,
    DebugContext ctx,
    Future<UiMsg?> Function(SubscriptionController sub, int index, int? member,
            NodeSpec node)
        edit) async {
  final sub = ctx.requireSub();
  for (var idx = 0; idx < sub.entries.length; idx++) {
    final e = sub.entries[idx];
    final base = TagResolver.stripPrefix(tag, e.tagPrefix);
    bool hit(NodeSpec? n) => n != null && (n.tag == base || n.tag == tag);
    final list = e.list;
    final member = list is FolderServers
        ? list.members.indexWhere((m) => hit(m.node))
        : null;
    final node = member == null
        ? list.nodes.where(hit).firstOrNull
        : member < 0
            ? null
            : (list as FolderServers).members[member].node;
    if (node == null) continue;
    if (list is! UserServer && list is! FolderServers) {
      throw Conflict('node "$tag" belongs to a subscription; copy it first '
          '(POST /nodes/{tag}/copy) and change the copy');
    }
    if (field == kDirectViaDetourKey) {
      if (node is! TailscaleSpec) {
        throw BadRequest('"$field" works only for Tailscale');
      }
    } else if (field == kWarpProfileRecordKey) {
      if (!isWarpWireguard(node)) {
        throw BadRequest('"$field" works only for Cloudflare WARP over '
            'WireGuard');
      }
    } else if (field == 'server') {
      if (!isWarpNode(node)) {
        throw const BadRequest(
            '"server" and "port" work only for Cloudflare WARP');
      }
    } else if (!isWarpMasque(node)) {
      throw BadRequest('"$field" works only for Cloudflare WARP over MASQUE');
    }
    // Поле записи, а не текста: число узлов в тексте не важно.
    if (field != kWarpProfileRecordKey &&
        field != kDirectViaDetourKey &&
        (node.chained != null ||
            list is UserServer && list.nodes.length > 1)) {
      throw Conflict('the source of "$tag" holds several nodes: change the '
          'key in its text');
    }
    final err = await edit(sub, idx, member, node);
    if (err is MainDirectionWithoutServers) throw Conflict(err.renderEn());
    if (err != null) throw BadRequest(err.renderEn());
    final now = switch (sub.entries[idx].list) {
      final FolderServers f when member != null => f.members[member].node,
      final l => l.nodes.firstOrNull,
    };
    final hint = field == 'server' || field == kMasqueHttpKey
        ? await warpServerFix(now)
        : null;
    final extras = await maybeRebuild(req, ctx);
    return JsonResponse({
      'ok': true,
      'action': 'node-edit',
      'tag': tag,
      'entry_id': e.id,
      'kind': member == null ? 'UserServer' : 'FolderServers',
      if (field == 'server') ..._serverOf(now) else field: value,
      'http_hint': ?hint,
      if (field == kDirectViaDetourKey &&
          value == true &&
          !hasEffectiveDetour(list, node))
        'warning': 'saved, but has no effect: the server has no detour',
      if (field == kHandshakeModeKey &&
          value != HandshakeMode.auto.name &&
          handshakeBlockOn(CoreVersionCache.known) == false)
        'warning': 'saved, but has no effect: needs VPN core '
            '$kHandshakeBlockMinCore or newer',
      if (field == kWarpProfileRecordKey && value == true)
        'warning': ?switch (warpProfileBlockOf(node,
            coreVersion: CoreVersionCache.known)) {
          null => null,
          WarpProfileBlock.headers =>
            'saved, but has no effect: the server has AmneziaWG headers '
                '(S1–S4, H1–H4) that WARP does not understand',
          WarpProfileBlock.core => 'saved, but has no effect: needs VPN core '
              '$kWarpProfileMinCore or newer',
        },
      ...extras,
    });
  }
  throw NotFound('node by tag: $tag');
}

/// Адрес узла [node] не принимает его версию HTTP, или порта нет в списке
/// HTTP/2: чем заменить. `null` — менять нечего.
Future<Map<String, Object?>?> warpServerFix(NodeSpec? node) async {
  if (node == null || !isWarpMasque(node)) return null;
  final now = warpServerOf(node);
  final http = masqueHttpOf(node);
  final fix = WarpServerLists((await WarpEndpointPicker.load()).scan,
          masque: true, http: http)
      .serverFix(now);
  return fix == null
      ? null
      : {
          'text': fix.host == now.host
              ? 'If it does not connect over HTTP/2, try another port.'
              : 'This address works only over '
                  '${http == MasqueHttp.h2 ? 'HTTP/3' : 'HTTP/2'}.',
          'use': {'server': fix.host, 'port': fix.port},
        };
}

Map<String, Object?> _serverOf(NodeSpec? n) =>
    n == null ? const {} : {'server': n.server, 'port': n.port};

Future<DebugResponse> _detourResponse(DebugRequest req, DebugContext ctx,
    SubscriptionEntry e, String field, NodeLink detour, String tag) async {
  final extras = await maybeRebuild(req, ctx);
  // Направление помощника стоит на Direct: WARP выйдет в своей стране, когда
  // откроется в следующий раз.
  final direct = field == 'handshake_detour' && detour.isRoot
      ? directSelectedNow(ctx.home?.state, detour.tag)
      : null;
  final empty = field == 'handshake_detour' &&
      detour.isRoot &&
      await directionHasNoServers(
          detour.tag,
          await SettingsStorage.getDirections(),
          [for (final x in ctx.requireSub().entries) x.list]);
  return JsonResponse({
    'ok': true,
    'action': 'node-detour',
    'tag': tag,
    'entry_id': e.id,
    'kind': e.list is FolderServers ? 'FolderServers' : 'UserServer',
    field: nodeLinkToRecordOrNull(detour),
    'direct_selected': ?direct,
    if (empty)
      'warning': 'no server fits "${detour.tag}" now, so the build leaves '
          'this WARP server out of the VPN until one does',
    if (direct == true)
      'note': 'Direct is selected in "${detour.tag}": the next time WARP opens, '
          'it exits in the country of the phone. A new choice there also acts '
          'from the next opening',
    ...extras,
  });
}
