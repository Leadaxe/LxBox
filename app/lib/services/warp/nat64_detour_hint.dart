/// Подсказка у Detour сервера WARP, который стоит за шлюзом NAT64: шлюз
/// доступен только по IPv6, и его даёт либо сеть телефона, либо сервер в
/// Detour.
library;

import '../../models/node_link.dart';
import '../../models/node_spec.dart';
import '../../models/server_list.dart';
import '../../models/template_vars.dart';
import '../node_link_address.dart' show folderMemberAddress;
import '../tag_resolver.dart';
import 'nat64_gateway.dart';
import 'warp_server.dart';

enum Nat64HintKind {
  /// Detour пуст, в сети есть IPv6.
  network,

  /// Detour пуст, IPv6 в сети нет.
  noIpv6,

  /// IPv6 даёт сервер в Detour.
  detour,

  /// У сервера в Detour нет IPv6-адреса.
  detourNoIpv6,
}

/// Сервер WARP, который можно поставить в Detour.
typedef Nat64Bridge = ({NodeLink link, String name});

class Nat64Hint {
  const Nat64Hint(this.kind, {this.server = '', this.bridge});

  final Nat64HintKind kind;

  /// Имя сервера в Detour.
  final String server;

  /// Что поставить в Detour; только у [Nat64HintKind.noIpv6].
  final Nat64Bridge? bridge;

  bool get warning =>
      kind == Nat64HintKind.noIpv6 || kind == Nat64HintKind.detourNoIpv6;

  /// Английский текст для Debug API; экран переводит те же строки.
  String get text => switch (kind) {
        Nat64HintKind.network => 'The gateway is reached over IPv6.',
        Nat64HintKind.noIpv6 =>
          'Your network has no IPv6. Set a WARP server here.',
        Nat64HintKind.detour => 'IPv6 comes from $server.',
        Nat64HintKind.detourNoIpv6 =>
          '$server has no IPv6 address, the gateway will not answer. '
              'Choose another server.',
      };
}

/// Есть ли у узла свой IPv6-адрес; `null` — по узлу не узнать (протокол без
/// адресов туннеля, группа, Направление).
bool? nodeHasIpv6(NodeSpec? node) {
  if (node == null) return null;
  final a = node.emit(TemplateVars.empty).map['address'];
  final list = a is String ? [a] : a;
  if (list is! List || list.isEmpty) return null;
  return list.any((x) => '$x'.contains(':'));
}

/// Узел по ссылке [link]; `null` — ссылка на группу, Направление или никуда.
NodeSpec? nodeByLink(NodeLink link, List<ServerList> lists) {
  if (link.isEmpty) return null;
  for (final l in lists) {
    if (link.isRoot) {
      if (l is! UserServer) continue;
      for (final n in l.nodes) {
        if (TagResolver.displayTag(l.tagPrefix, n.tag) == link.tag) return n;
      }
    } else if (l.id == link.folderId) {
      if (l is FolderServers) {
        for (var i = 0; i < l.members.length; i++) {
          if (folderMemberAddress(l, i)?.tag == link.tag) {
            return l.members[i].node;
          }
        }
      }
      return l.nodes.where((n) => n.tag == link.tag).firstOrNull;
    }
  }
  return null;
}

/// Подсказка; `null` — сервер [host] не за шлюзом. [detour] — то, что у узла
/// действует (свой detour или detour папки), [detourName] — как его назвать.
Nat64Hint? nat64HintOf({
  required String host,
  required Nat64Pool pool,
  required NodeLink detour,
  required String detourName,
  required bool? networkIpv6,
  required List<ServerList> lists,
  Nat64Bridge? Function()? bridge,
}) {
  if (pool.of(host) == null) return null;
  if (detour.isNotEmpty) {
    return Nat64Hint(
      nodeHasIpv6(nodeByLink(detour, lists)) == false
          ? Nat64HintKind.detourNoIpv6
          : Nat64HintKind.detour,
      server: detourName,
    );
  }
  return networkIpv6 != false
      ? const Nat64Hint(Nat64HintKind.network)
      : Nat64Hint(Nat64HintKind.noIpv6, bridge: bridge?.call());
}

/// Первый включённый сервер WARP с прямым адресом, своим IPv6 и без чужих
/// переходов: сначала в источнике [own] самого узла, потом в остальных.
/// [holder] — сам узел.
Nat64Bridge? nat64BridgeFor(
    NodeSpec holder, ServerList? own, List<ServerList> lists, Nat64Pool pool) {
  bool fits(NodeSpec? n) =>
      n != null &&
      !identical(n, holder) &&
      isWarpNode(n) &&
      n.chained == null &&
      pool.of(n.server) == null &&
      nodeHasIpv6(n) == true;
  for (final l in [
    ?own,
    for (final l in lists)
      if (!identical(l, own)) l,
  ]) {
    if (!l.enabled || l.detourPolicy.overrideDetour.isNotEmpty) continue;
    if (l is FolderServers) {
      for (var i = 0; i < l.members.length; i++) {
        final m = l.members[i];
        if (!m.enabled ||
            m.detour.isNotEmpty ||
            m.handshakeDetour.isNotEmpty ||
            !fits(m.node)) {
          continue;
        }
        final link = folderMemberAddress(l, i);
        if (link != null) return (link: link, name: m.node!.tag);
      }
    } else if (l is UserServer && l.handshakeDetour.isEmpty) {
      final n = l.nodes.firstOrNull;
      if (l.nodes.length == 1 && fits(n)) {
        final tag = TagResolver.displayTag(l.tagPrefix, n!.tag);
        return (link: NodeLink(tag: tag), name: tag);
      }
    }
  }
  return null;
}
