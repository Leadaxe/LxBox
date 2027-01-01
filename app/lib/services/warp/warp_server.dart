/// Адрес и порт сервера WARP у узла: чтение, правка в тексте источника и
/// списки, из которых его выбирают (настройки узла, мастер, Debug API).
library;

import 'dart:convert';
import 'dart:io' show InternetAddress;
import 'dart:math';

import '../../models/codec/source_record.dart' show sourceKindOf;
import '../../models/node_spec.dart';
import '../../models/template_vars.dart';
import '../parser/body_decoder.dart' show SourceKind;
import '../parser/json_comments.dart';
import '../tailscale_network.dart' show withBodyFields;
import '../wireguard/masquerade_source.dart' show splitLink;
import 'masque_http.dart';
import 'masque_sni.dart' show isWarpMasque;
import 'nat64_gateway.dart';
import 'scan/scan_pool.dart';
import 'warp_profile.dart' show isWarpWireguard;

typedef WarpServer = ({String host, int port});

/// Узел WARP по любому из двух протоколов.
bool isWarpNode(NodeSpec node) => isWarpWireguard(node) || isWarpMasque(node);

WarpServer warpServerOf(NodeSpec node) => (host: node.server, port: node.port);

/// Только HTTP/2 у узла MASQUE: адреса, где живёт один HTTP/3, ему не годятся.
bool warpHttp2Only(NodeSpec node) => masqueHttpOf(node) == MasqueHttp.h2;

/// Имя сервера или IP-адрес без порта и скобок.
bool isValidWarpHost(String s) =>
    InternetAddress.tryParse(s) != null ||
    (!RegExp(r'^[0-9.]+$').hasMatch(s) &&
        RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$').hasMatch(s));

bool isValidPort(int? p) => p != null && p >= 1 && p <= 65535;

/// `host:port`, IPv6 — в скобках.
String hostPort(String host, int port) =>
    host.contains(':') ? '[$host]:$port' : '$host:$port';

/// Источник [raw] узла [node] с адресом [host] и портом [port] одной правкой.
/// Прочее в ссылке и INI дословно, у JSON — отступ 2. Другой вид источника
/// становится телом узла.
String withWarpServer(String raw, NodeSpec node, String host, int port) {
  final t = raw.trim();
  final sep = t.indexOf('://');
  if (!t.contains('\n') && sep > 0) {
    final p = splitLink(t);
    final at = p.head.lastIndexOf('@');
    final m = at < 0
        ? null
        : RegExp(r'^(\[[^\]]*\]|[^:/]*)(:\d+)?').firstMatch(p.head.substring(at + 1));
    if (m != null) {
      final tail = p.head.substring(at + 1 + m.end);
      return '${p.head.substring(0, at + 1)}${hostPort(host, port)}$tail'
          '${p.query == null ? '' : '?${p.query}'}${p.fragment}';
    }
  }
  final ini = RegExp(r'^([ \t]*endpoint[ \t]*=[ \t]*)[^\r\n]*',
      caseSensitive: false, multiLine: true);
  if (t.contains('\n') && !t.startsWith('{') && ini.hasMatch(raw)) {
    return raw.replaceFirstMapped(
        ini, (m) => '${m[1]}${hostPort(host, port)}');
  }
  final text = sourceKindOf(t) == SourceKind.singboxOutbound
      ? t
      : jsonEncode(node.emit(TemplateVars.empty).map);
  final peers = (jsonDecode(jsonSourceText(text)) as Map)['peers'];
  return withBodyFields(
      text,
      peers is List && peers.isNotEmpty && peers.first is Map
          ? {
              'peers': [
                {...peers.first as Map, 'address': host, 'port': port},
                ...peers.skip(1),
              ],
            }
          : {'server': host, 'server_port': port});
}

/// Строка списка Server.
class WarpServerOption {
  const WarpServerOption(this.host,
      {this.recommended = false, this.gateway, this.shown = '', this.http});

  /// Что пишется в узел.
  final String host;
  final bool recommended;

  /// Шлюз NAT64; `null` — прямой адрес.
  final Nat64Gateway? gateway;

  /// Адрес для человека; пусто — [host].
  final String shown;

  /// MASQUE: какие версии HTTP отвечают на адресе; `null` — WireGuard.
  final WarpHttp? http;

  Map<String, Object?> toJson() => {
        'server': host,
        if (recommended) 'recommended': true,
        if (http != null)
          'http': http == WarpHttp.h3 ? const ['h3'] : const ['h3', 'h2'],
        if (gateway case final g?) ...{
          'nat64': g.name,
          'country': g.country,
          'needs_ipv6': true,
          if (g.slow) 'slower': true,
        },
      };
}

enum WarpHttp { h3, both }

/// Списки Server и Port узла WARP одного протокола.
class WarpServerLists {
  WarpServerLists(this._pool, {required this.masque, this.http2Only = false});

  final ScanPool? _pool;
  final bool masque;
  final bool http2Only;

  Nat64Pool get nat64 => _pool?.nat64 ?? const Nat64Pool();

  List<WarpServerOption> get direct {
    final p = _pool;
    if (p == null) return const [];
    if (!masque) {
      return [
        for (final h in p.wgHostsPreset)
          WarpServerOption(h, recommended: h == p.wgRecommendedHost),
      ];
    }
    return [
      for (final h in http2Only ? p.masqueHostsPreset : p.masqueH3Hosts)
        WarpServerOption(
          h,
          recommended: h == p.masqueRecommendedHost,
          http: p.masqueHostsPreset.contains(h) ? WarpHttp.both : WarpHttp.h3,
        ),
    ];
  }

  List<WarpServerOption> get gateways {
    final v4 = nat64.serverFor(masque: masque);
    if (v4.isEmpty) return const [];
    return [
      for (final g in nat64.gateways)
        if (g.address(v4) case final a?)
          WarpServerOption(a, gateway: g, shown: g.shown(v4)),
    ];
  }

  /// Основные порты; за шлюзом — только проверенные через шлюзы.
  List<int> portsFor(String host) {
    if (nat64.of(host) != null) return nat64.portsFor(masque: masque);
    final p = _pool;
    if (p == null) return const [];
    if (!masque) return p.wgPorts;
    return http2Only ? p.masquePortsH2 : p.masquePortsH3;
  }

  /// Запасные порты WireGuard, прямые адреса.
  List<int> extraPortsFor(String host) =>
      masque || nat64.of(host) != null ? const [] : _pool?.wgPortsExtra ?? const [];

  /// Что попробовать вместо адреса и порта [now], если по HTTP/2 не
  /// подключится: они из списка HTTP/3, а в списке HTTP/2 их нет. `null` —
  /// предложить нечего.
  WarpServer? http2Server(WarpServer now) {
    final p = _pool;
    if (!masque || p == null) return null;
    final h3Host = p.masqueH3Hosts.contains(now.host) &&
        !p.masqueHostsPreset.contains(now.host);
    final h3Port = nat64.of(now.host) == null &&
        p.masquePortsH3.contains(now.port) &&
        !p.masquePortsH2.contains(now.port);
    if (h3Host && p.masqueHostsPreset.isEmpty ||
        h3Port && p.masquePortsH2.isEmpty ||
        !h3Host && !h3Port) {
      return null;
    }
    return (
      host: !h3Host
          ? now.host
          : p.masqueHostsPreset.contains(p.masqueRecommendedHost)
              ? p.masqueRecommendedHost
              : p.masqueHostsPreset.first,
      port: h3Port ? p.masquePortsH2.first : now.port,
    );
  }

  /// Кубик: у прямого сервера — адрес и порт, у шлюза — только порт. `null` —
  /// выбирать не из чего.
  WarpServer? random(WarpServer now, Random rng) {
    int port(String host) {
      final all = [...portsFor(host), ...extraPortsFor(host)];
      final other = [for (final p in all) if (p != now.port) p];
      final from = other.isEmpty ? all : other;
      return from.isEmpty ? now.port : from[rng.nextInt(from.length)];
    }

    if (nat64.of(now.host) != null) {
      final p = port(now.host);
      return p == now.port ? null : (host: now.host, port: p);
    }
    final p = _pool;
    if (p == null) return null;
    String? host;
    try {
      host = masque
          ? p.randomMasqueIp(http2Only ? 'h2' : 'h3', rng)
          : p.wgV4Cidr.isEmpty
              ? null
              : randomIpInCidr(p.wgV4Cidr[rng.nextInt(p.wgV4Cidr.length)], rng);
    } catch (_) {
      host = null;
    }
    return host == null ? null : (host: host, port: port(host));
  }
}
