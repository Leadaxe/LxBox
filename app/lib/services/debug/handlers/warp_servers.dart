import '../../../models/node_link.dart';
import '../../../models/node_spec.dart';
import '../../../models/server_list.dart';
import '../../builder/core_chain_capability.dart' show CoreVersionCache;
import '../../builder/handshake_detour.dart'
    show HandshakeMode, handshakeModeOf, handshakeOverUdp;
import '../../tag_resolver.dart';
import '../../warp/device_ipv6.dart';
import '../../warp/masque_http.dart';
import '../../warp/masque_sni.dart' show isWarpMasque;
import '../../warp/nat64_detour_hint.dart';
import '../../warp/warp_endpoint_picker.dart';
import '../../warp/warp_server.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import 'nodes.dart' show warpServerFix;

/// `GET /warp/servers[?tag=<tag>]` — списки Server и Port настроек сервера
/// WARP: прямые адреса, шлюзы NAT64, порты. С `tag` — списки этого сервера,
/// его адрес сейчас и подсказка у Detour. `null` — путь не этот.
Future<DebugResponse>? warpServersHandler(DebugRequest req, DebugContext ctx) {
  if (req.path != '/warp/servers') return null;
  if (req.method != 'GET') {
    throw BadRequest('method ${req.method} not allowed (use GET)');
  }
  return _servers(req, ctx);
}

Future<DebugResponse> _servers(DebugRequest req, DebugContext ctx) async {
  final pool = (await WarpEndpointPicker.load()).scan;
  final ipv6 = await DeviceIpv6.onCurrentNetwork();
  Map<String, Object?> lists(WarpServerLists l) => {
        'direct': [for (final o in l.direct) o.toJson()],
        if (l.blocks.isNotEmpty) 'blocks': [for (final o in l.blocks) o.toJson()],
        'nat64_list': [for (final o in l.gateways) o.toJson()],
        'ports': l.portsFor(''),
        if (l.reliablePortsFor('').isNotEmpty)
          'reliable_ports': l.reliablePortsFor(''),
        if (l.extraPortsFor('').isNotEmpty) 'fallback_ports': l.extraPortsFor(''),
        'nat64_ports': l.nat64.portsFor(masque: l.masque),
      };
  final tag = (req.q('tag') ?? '').trim();
  if (tag.isEmpty) {
    return JsonResponse({
      'network_ipv6': ipv6,
      'wireguard': lists(WarpServerLists(pool, masque: false)),
      'masque': lists(WarpServerLists(pool,
          masque: true,
          udp: handshakeOverUdp(CoreVersionCache.known, HandshakeMode.auto))),
    });
  }

  final all = [for (final e in ctx.requireSub().entries) e.list];
  for (final list in all) {
    final hit = _find(list, tag);
    if (hit == null) continue;
    final (node, own, helper) = hit;
    final handshake = helper.isNotEmpty;
    if (!isWarpNode(node)) {
      throw BadRequest('node "$tag" is not a Cloudflare WARP server');
    }
    final l = WarpServerLists(pool,
        masque: isWarpMasque(node),
        http: masqueHttpOf(node),
        udp: handshakeOverUdp(CoreVersionCache.known, handshakeModeOf(node)));
    final policy = list.detourPolicy;
    final detour = list is FolderServers && own.isEmpty && policy.useDetourServers
        ? policy.overrideDetour
        : own;
    final hint = nat64HintOf(
      host: node.server,
      pool: l.nat64,
      detour: detour,
      detourName: detour.tag,
      networkIpv6: ipv6,
      lists: all,
      bridge: () => nat64BridgeFor(node, list, all, l.nat64),
    );
    return JsonResponse({
      'tag': tag,
      'network_ipv6': ipv6,
      'server': node.server,
      'port': node.port,
      if (l.masque) kMasqueHttpKey: masqueHttpOf(node).name,
      'http_hint': ?await warpServerFix(node),
      'nat64': l.nat64.of(node.server)?.name,
      if (WarpServerLists.needsIpv6(node.server) &&
          ipv6 == false &&
          detour.isEmpty)
        'ipv6_warning': handshake
            ? 'No IPv6 on your network. This address will not open with a '
                'handshake detour.'
            : 'No IPv6 on your network. Add an IPv4 WARP server in Detour '
                'to connect to this IPv6 server.',
      // Совет поставить Detour: с Handshake detour он недоступен.
      if (hint != null &&
          !(handshake && hint.kind == Nat64HintKind.noIpv6))
        'detour_hint': {
          'kind': hint.kind.name,
          'text': hint.text,
          'warning': hint.warning,
          if (hint.bridge case final b?)
            'use_as_detour': {
              if (b.link.folderId.isNotEmpty) 'folder_id': b.link.folderId,
              'tag': b.link.tag,
            },
        },
      ...lists(l),
    });
  }
  throw NotFound('node by tag: $tag');
}

/// Узел, его detour и Handshake detour.
(NodeSpec, NodeLink, NodeLink)? _find(ServerList list, String tag) {
  final base = TagResolver.stripPrefix(tag, list.tagPrefix);
  bool hit(NodeSpec? n) => n != null && (n.tag == base || n.tag == tag);
  if (list is FolderServers) {
    final m = list.members.where((m) => hit(m.node)).firstOrNull;
    return m == null ? null : (m.node!, m.detour, m.handshakeDetour);
  }
  final n = list.nodes.where(hit).firstOrNull;
  return n == null
      ? null
      : (
          n,
          list.detourPolicy.overrideDetour,
          list is UserServer ? list.handshakeDetour : NodeLink.none,
        );
}
