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
import '../diagnostics/net_target.dart' show ipInCidr;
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
      {this.recommended = false, this.gateway, this.shown = '', this.http = const [], this.block = false, this.unreliable = false, this.udp = false});

  /// Что пишется в узел; у [block] — блок адресов, пишется случайный из него.
  final String host;
  final bool recommended;

  /// Шлюз NAT64; `null` — прямой адрес.
  final Nat64Gateway? gateway;

  /// Адрес для человека; пусто — [host].
  final String shown;

  /// MASQUE: версии HTTP, по которым адрес открывает туннель. От сети и страны
  /// это не зависит.
  final List<MasqueHttp> http;
  final bool block;

  /// Туннель через этот адрес работает не всегда.
  final bool unreliable;

  /// Адрес или блок IPv6: нужен IPv6 в сети или у detour.
  bool get ipv6 => host.contains(':');

  /// Handshake detour может открыть туннель по UDP jump-сервера
  /// (`handshakeOverUdp`).
  final bool udp;

  /// Временный туннель Handshake detour идёт по HTTP/2, сам туннель — по HTTP/3:
  /// адрес должен принимать обе версии. По UDP хватает HTTP/3.
  bool get handshakeDetour => http.length > 1 || handshakeUdpOnly;
  bool get handshakeUdpOnly =>
      udp && http.length == 1 && http.single == MasqueHttp.h3;

  Map<String, Object?> toJson() => {
        block ? 'block' : 'server': host,
        if (recommended) 'recommended': true,
        if (unreliable) 'unreliable': true,
        if (ipv6 && gateway == null) 'needs_ipv6': true,
        if (http.isNotEmpty) ...{
          'http': [for (final h in http) h.name],
          'handshake_detour': handshakeDetour,
          if (handshakeUdpOnly) 'handshake_detour_udp_only': true,
        },
        if (gateway case final g?) ...{
          'nat64': g.name,
          'country': g.country,
          'needs_ipv6': true,
        },
      };
}

/// Списки Server и Port узла WARP одного протокола.
class WarpServerLists {
  WarpServerLists(this._pool, {required this.masque, this.http = MasqueHttp.auto, this.handshake = false, this.udp = false});

  final ScanPool? _pool;
  final bool masque;

  /// Версия HTTP узла MASQUE: адреса, которые её не принимают, в списки не
  /// попадают; при Auto видны все.
  final MasqueHttp http;

  /// У узла выбран Handshake detour: кубик берёт адрес с обеими версиями HTTP,
  /// а с [udp] — и «только HTTP/3».
  final bool handshake;

  /// [WarpServerOption.udp] строк списка.
  final bool udp;

  static const _both = [MasqueHttp.h3, MasqueHttp.h2];

  Nat64Pool get nat64 => _pool?.nat64 ?? const Nat64Pool();

  /// Прямые адреса, ненадёжные последними.
  List<WarpServerOption> get direct {
    final p = _pool;
    if (p == null) return const [];
    if (!masque) {
      return [
        for (final h in p.wgHostsPreset)
          if (!p.wgUnreliableHosts.contains(h))
            WarpServerOption(h, recommended: h == p.wgRecommendedHost),
        for (final h in p.wgHostsPreset)
          if (p.wgUnreliableHosts.contains(h))
            WarpServerOption(h, unreliable: true),
      ];
    }
    return [
      for (final h in [
        ...p.masqueH3Hosts,
        ...p.masqueHostsV6,
        ...p.masqueH3HostsV6,
      ])
        if (httpOf(h) case final v when _fits(v))
          WarpServerOption(h,
              recommended: h == p.masqueRecommendedHost, http: v, udp: udp),
    ];
  }

  List<String> get _cidrs => masque
      ? _pool?.masqueV4Cidr ?? const []
      : [...?_pool?.wgV4Cidr, ...?_pool?.wgV6Cidr];

  /// Блоки: выбирают блок, в узел идёт [randomIn].
  List<WarpServerOption> get blocks => [
        if (!masque || _fits(const [MasqueHttp.h2]))
          for (final b in _cidrs)
            WarpServerOption(b,
                http: masque ? const [MasqueHttp.h2] : const [], block: true),
      ];

  /// Строки списка Server без шлюзов: IPv4, IPv6, ненадёжные.
  List<WarpServerOption> get rows {
    final all = [...direct, ...blocks];
    return [
      ...all.where((o) => !o.unreliable && !o.ipv6),
      ...all.where((o) => !o.unreliable && o.ipv6),
      ...all.where((o) => o.unreliable),
    ];
  }

  bool isBlock(String s) => _cidrs.contains(s);

  String? randomIn(String block, Random rng) =>
      _pool?.randomInBlock(block, rng);

  /// Блок, к которому относится адрес без своего пункта в списке.
  String? blockOf(String host) {
    final p = _pool;
    final ip = InternetAddress.tryParse(host);
    final own = masque ? p?.masqueH3Hosts : p?.wgHostsPreset;
    if (ip == null || own == null || own.contains(host)) return null;
    return _cidrs.where((b) => ipInCidr(ip, b)).firstOrNull;
  }

  /// Версии HTTP адреса MASQUE; пусто — адрес нам не знаком.
  List<MasqueHttp> httpOf(String host) {
    final p = _pool;
    if (!masque || p == null) return const [];
    if (p.masqueHostsPreset.contains(host) || p.masqueHostsV6.contains(host)) {
      return _both;
    }
    if (p.masqueH3HostsExtra.contains(host) ||
        p.masqueH3HostsV6.contains(host)) {
      return const [MasqueHttp.h3];
    }
    return blockOf(host) == null ? const [] : const [MasqueHttp.h2];
  }

  bool _fits(List<MasqueHttp> v) =>
      http == MasqueHttp.auto || v.isEmpty || v.contains(http);

  /// Принимает ли адрес выбранную версию HTTP; незнакомый — да.
  bool fits(String host) => _fits(httpOf(host));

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
    return http == MasqueHttp.h2 ? p.masquePortsH2 : p.masquePortsH3;
  }

  /// Самые надёжные порты MASQUE. Через шлюзы их не сравнивали.
  List<int> reliablePortsFor(String host) => !masque || nat64.of(host) != null
      ? const []
      : _pool?.masqueReliablePorts ?? const [];

  /// Порт MASQUE, который по HTTP/3 открывается не в каждой сети.
  bool h3NotEverywhere(String host, int port) =>
      http != MasqueHttp.h2 &&
      portsFor(host).contains(port) &&
      reliablePortsFor(host).isNotEmpty &&
      !reliablePortsFor(host).contains(port);

  /// Запасные порты WireGuard, прямые адреса.
  List<int> extraPortsFor(String host) =>
      masque || nat64.of(host) != null ? const [] : _pool?.wgPortsExtra ?? const [];

  /// Чем заменить адрес, который не принимает выбранную версию HTTP, и порт,
  /// которого нет в списке HTTP/2. `null` — замена не нужна или её нет.
  WarpServer? serverFix(WarpServer now) {
    final p = _pool;
    if (!masque || p == null) return null;
    final badHost = !fits(now.host);
    final h3Port = http == MasqueHttp.h2 &&
        nat64.of(now.host) == null &&
        p.masquePortsH3.contains(now.port) &&
        !p.masquePortsH2.contains(now.port);
    if (badHost && p.masqueHostsPreset.isEmpty ||
        h3Port && p.masquePortsH2.isEmpty ||
        !badHost && !h3Port) {
      return null;
    }
    return (
      host: !badHost
          ? now.host
          : now.host.contains(':') && p.masqueHostsV6.isNotEmpty
          ? p.masqueHostsV6.first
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
      final ports = [...portsFor(host), ...extraPortsFor(host)];
      final all = masque
          ? _pool?.masqueDicePorts(http.name, ports) ?? ports
          : ports;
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
      final jump = udp ? p.masqueH3Hosts : p.masqueHostsPreset;
      host = masque && handshake && jump.isNotEmpty
          ? jump[rng.nextInt(jump.length)]
          : masque
          ? p.randomMasqueIp(http == MasqueHttp.h2 ? 'h2' : 'h3', rng)
          : p.wgV4Cidr.isEmpty
              ? null
              : randomIpInCidr(p.wgV4Cidr[rng.nextInt(p.wgV4Cidr.length)], rng);
    } catch (_) {
      host = null;
    }
    return host == null ? null : (host: host, port: port(host));
  }
}
