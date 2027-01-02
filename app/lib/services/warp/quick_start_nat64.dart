// WARP quick start — servers through a public NAT64 gateway (spec
// 015-WARP/FUNCTIONS/nat64-gateways.md). A gateway answers over IPv6 only,
// which the first two WARP servers provide to any network; Cloudflare sees the
// gateway's address, so the exit country becomes the gateway's. Pure: accounts,
// kept candidates and the probe come in, results go out.

import '../../models/node_spec.dart';
import '../../models/server_list.dart';
import '../builder/nat64_mtu.dart'
    show kWarpNat64MasqueMtu, kWarpNat64WireguardMtu;
import '../probe/probe_trace.dart';
import 'masque_account.dart';
import 'nat64_gateway.dart';
import 'quick_start_candidates.dart';
import 'scan/scan_pool.dart';
import 'warp_account.dart';
import 'warp_server.dart' show WarpServerLists, takesHandshakeHttp;

/// All servers of a full set. [name] — the key in the state, the log and the
/// Debug API.
enum QuickServer {
  wireguard,
  masque,
  wireguardNat64,
  masqueNat64,
  masqueHandshake;

  static QuickServer direct(QuickTransport t) =>
      t == QuickTransport.awg ? wireguard : masque;

  static const nat64 = [wireguardNat64, masqueNat64, masqueHandshake];

  /// Taken by auto-select. A server whose whole traffic goes through a free
  /// public gateway is switched on by hand only.
  bool get inAuto => this != wireguardNat64 && this != masqueNat64;

  /// Name in the folder; [loc] — the country of the check, not of the gateway.
  String tag([String loc = '']) {
    final flag = countryFlag(loc);
    final base = switch (this) {
      wireguard => 'WARP WireGuard',
      masque || masqueHandshake => 'WARP MASQUE',
      wireguardNat64 => 'WARP NAT64',
      masqueNat64 => 'WARP MASQUE + NAT64',
    };
    if (flag.isNotEmpty) return '$base $flag';
    // Without a flag its name would be the direct server's one.
    return this == masqueHandshake ? '$base (NAT64)' : base;
  }
}

/// Why a server is not in the folder.
enum QuickNat64Miss {
  /// No account of its kind.
  noAccount,

  /// Neither direct server works: nothing gives IPv6.
  noBridge,

  /// No gateway answered.
  silent,

  /// Gateways answered, the country did not change.
  sameCountry,

  /// It opens through a gateway server, and there is none.
  noHelper,

  /// The check itself did not run.
  interrupted;

  /// English line of the Debug API; the tab translates the same lines.
  String get text => switch (this) {
        noAccount => 'There is no account for it.',
        noBridge => 'No WARP server works on this network.',
        silent => 'No NAT64 gateway answered.',
        sameCountry => 'The gateways answered, but the country did not change.',
        noHelper => 'It connects through a NAT64 server, and none works.',
        interrupted => 'The server test was interrupted.',
      };
}

/// One server through a gateway: tried gateways and the end.
class QuickNat64Result {
  const QuickNat64Result(this.server,
      {this.tried = const [],
      this.trace,
      this.gateway = '',
      this.miss,
      this.message = '',
      this.tag});

  final QuickServer server;

  /// `Amsterdam: timeout` — one line per gateway that did not fit.
  final List<String> tried;

  /// The accepted answer; null — not added.
  final ProbeTrace? trace;
  final String gateway;
  final QuickNat64Miss? miss;
  final String message;

  /// The name in the server list (set after adding).
  final String? tag;

  QuickNat64Result withTag(String? tag) => QuickNat64Result(server,
      tried: tried,
      trace: trace,
      gateway: gateway,
      miss: miss,
      message: message,
      tag: tag);

  Map<String, Object?> toJson() => {
        'name': server.name,
        'added': tag != null,
        if (tag != null) 'tag': tag,
        if (trace case final t?) ...{
          if (gateway.isNotEmpty) 'gateway': gateway,
          'loc': t.loc,
          'colo': t.colo,
          'delay_ms': t.delayMs,
        },
        if (miss != null) 'reason': miss!.text,
        if (message.isNotEmpty) 'message': message,
        if (tried.isNotEmpty) 'tried': tried,
      };
}

/// A working server of the run.
class QuickBuilt {
  const QuickBuilt(this.server, this.node, this.uriFor,
      {this.detour, this.handshake, this.trace});

  final QuickServer server;
  final NodeSpec node;
  final String Function(String tag) uriFor;
  final QuickServer? detour;
  final QuickServer? handshake;
  final ProbeTrace? trace;
}

String _tagged(String uri, String tag) {
  final hash = uri.lastIndexOf('#');
  return '${hash < 0 ? uri : uri.substring(0, hash)}#${Uri.encodeComponent(tag)}';
}

/// Plain WireGuard: it travels inside the bridge, nothing to disguise.
String nat64WireguardUri(WarpAccount acc, String address, int port, String tag) =>
    _tagged(
        acc
            .copyWith(endpoint: '[$address]:$port', clearAwg: true)
            .toWireguardUri(persistentKeepalive: QuickDefaults.keepaliveSeconds)
            .replaceFirst(RegExp(r'mtu=\d+'), 'mtu=$kWarpNat64WireguardMtu'),
        tag);

String nat64MasqueUri(
        MasqueAccount acc, String host, int port, String sni, String tag,
        {required String vhttp}) =>
    _tagged(
        MasqueAccount(
          privKeyDer: acc.privKeyDer,
          serverPubDer: acc.serverPubDer,
          clientV4: acc.clientV4,
          clientV6: acc.clientV6,
          server: host,
          port: port,
          deviceId: acc.deviceId,
          token: acc.token,
          createdAt: acc.createdAt,
          sni: sni,
          idleTimeout: acc.idleTimeout,
          keepAlive: acc.keepAlive,
        )
            .toMasqueUri(vhttp: vhttp)
            .replaceFirst(RegExp(r'mtu=\d+'), 'mtu=$kWarpNat64MasqueMtu'),
        tag);

/// Tries per gateway.
const kNat64Attempts = 2;

typedef QuickTraceFn = Future<ProbeTraceReply> Function(
    List<ProbeTraceNode> nodes, List<int> targets);

/// The address of server 5: [found], the one that answered, if it can be used
/// with a handshake detour ([takesHandshakeHttp]; [udp] — over the UDP of the
/// jump server).
String handshakeHost(ScanPool pool, String? found, {bool udp = false}) =>
    found != null &&
            takesHandshakeHttp(
                WarpServerLists(pool, masque: true).httpOf(found),
                udp: udp)
        ? found
        : pool.masqueQuickHost.isEmpty
            ? QuickDefaults.masqueHost
            : pool.masqueQuickHost;

/// Finds the servers of [QuickServer.nat64] missing in [have] and returns them
/// with the reasons of the rest. [have] — working servers of the run; must
/// hold at least one direct server to get anything.
class QuickNat64Search {
  QuickNat64Search({
    required this.pool,
    required this.warp,
    required this.masque,
    required this.have,
    required this.trace,
    required this.onResult,
    this.masqueHost = QuickDefaults.masqueHost,
    this.masqueSni = QuickDefaults.masqueSni,
  });

  final ScanPool? pool;
  final WarpAccount? warp;
  final MasqueAccount? masque;
  final Map<QuickServer, QuickBuilt> have;
  final QuickTraceFn trace;
  final void Function(QuickNat64Result r) onResult;

  /// Address of the server that opens through a gateway and then goes
  /// directly: must answer HTTP/3.
  final String masqueHost;
  final String masqueSni;

  Future<Map<QuickServer, QuickBuilt>> run() async {
    final found = <QuickServer, QuickBuilt>{};
    final wanted = [
      for (final s in QuickServer.nat64)
        if (!have.containsKey(s)) s,
    ];
    final nat64 = pool?.nat64 ?? const Nat64Pool();
    if (wanted.isEmpty || nat64.gateways.isEmpty) return found;

    void miss(QuickServer s, QuickNat64Miss m,
            {String message = '', List<String> tried = const []}) =>
        onResult(QuickNat64Result(s, miss: m, message: message, tried: tried));

    final wg = have[QuickServer.wireguard];
    final mq = have[QuickServer.masque];
    final bridges = [?wg, ?mq];
    if (bridges.isEmpty) {
      for (final s in wanted) {
        miss(s, QuickNat64Miss.noBridge);
      }
      return found;
    }

    // Where the direct servers exit: the gateway has to change both.
    final base = <QuickServer, ProbeTrace>{};
    final direct = await trace([for (final b in bridges) ProbeTraceNode(b.node)],
        [for (var i = 0; i < bridges.length; i++) i]);
    direct.byIndex.forEach((i, t) {
      if (t.ok) base[bridges[i].server] = t;
    });
    bool moved(ProbeTrace t, QuickBuilt via, Nat64Gateway? g) {
      final was = base[via.server] ?? base.values.firstOrNull;
      return was == null
          ? g != null && t.loc == g.country
          : t.loc != was.loc && t.colo != was.colo;
    }

    // 3 and 4: one gateway at a time, both servers side by side.
    final open = <QuickServer>[];
    for (final s in [QuickServer.wireguardNat64, QuickServer.masqueNat64]) {
      if (!wanted.contains(s)) continue;
      final masqueKind = s == QuickServer.masqueNat64;
      if ((masqueKind ? masque : warp) == null ||
          nat64.serverFor(masque: masqueKind).isEmpty ||
          nat64.portsFor(masque: masqueKind).isEmpty) {
        miss(s, QuickNat64Miss.noAccount);
      } else {
        open.add(s);
      }
    }
    final tried = {for (final s in open) s: <String>[]};
    final answered = <QuickServer>{};
    var fatal = '';
    for (final g in nat64.gateways) {
      if (open.isEmpty || fatal.isNotEmpty) break;
      final round = <QuickBuilt>[];
      for (final s in open) {
        final b = _throughGateway(s, g, nat64, wg, mq);
        if (b == null) {
          tried[s]!.add('${g.name}: node could not be built');
        } else {
          round.add(b);
        }
      }
      if (round.isEmpty) continue;
      final nodes = [...bridges, ...round];
      int at(QuickServer? s) => nodes.indexWhere((n) => n.server == s);
      final chain = [
        for (final n in nodes)
          ProbeTraceNode(n.node, detour: n.detour == null ? null : at(n.detour)),
      ];
      // A live gateway sometimes keeps silent once: the silent ones are asked
      // again before the next gateway.
      final answers = <int, ProbeTrace>{};
      for (var i = 0; i < kNat64Attempts && fatal.isEmpty; i++) {
        final ask = [
          for (final r in round)
            if (answers[at(r.server)]?.ok != true) at(r.server),
        ];
        if (ask.isEmpty) break;
        final reply = await trace(chain, ask);
        fatal = reply.fatal;
        answers.addAll(reply.byIndex);
      }
      if (fatal.isNotEmpty) break;
      for (final r in round) {
        final t =
            answers[at(r.server)] ?? const ProbeTrace.failed('no result');
        if (!t.ok) {
          tried[r.server]!.add('${g.name}: ${t.error}');
          continue;
        }
        if (!moved(t, r.detour == QuickServer.wireguard ? wg! : mq!, g)) {
          answered.add(r.server);
          tried[r.server]!.add('${g.name}: ${t.loc} ${t.colo}');
          continue;
        }
        open.remove(r.server);
        found[r.server] = QuickBuilt(r.server, r.node, r.uriFor,
            detour: r.detour, trace: t);
        onResult(QuickNat64Result(r.server,
            trace: t, gateway: g.name, tried: tried[r.server]!));
      }
    }
    for (final s in open) {
      miss(
          s,
          fatal.isNotEmpty
              ? QuickNat64Miss.interrupted
              : answered.contains(s)
                  ? QuickNat64Miss.sameCountry
                  : QuickNat64Miss.silent,
          message: fatal,
          tried: tried[s]!);
    }

    // 5 opens through 3, or through 4 when 3 is missing or does not carry it.
    const s5 = QuickServer.masqueHandshake;
    if (!wanted.contains(s5)) return found;
    if (masque == null) {
      miss(s5, QuickNat64Miss.noAccount);
      return found;
    }
    final helpers = [
      for (final s in [QuickServer.wireguardNat64, QuickServer.masqueNat64])
        ?(found[s] ?? have[s]),
    ];
    if (helpers.isEmpty) {
      miss(s5, QuickNat64Miss.noHelper);
      return found;
    }
    String uriFor(String tag) => nat64MasqueUri(
        masque!, masqueHost, QuickDefaults.masquePort, masqueSni, tag,
        vhttp: 'h3');
    final node = FolderMember(raw: uriFor(s5.tag())).node;
    final lines = <String>[];
    var changed = true;
    for (final h in helpers) {
      final bridge = have[h.detour];
      if (node == null || bridge == null) continue;
      var t = const ProbeTrace.failed('no result');
      for (var i = 0; i < kNat64Attempts && !t.ok; i++) {
        final reply = await trace([
          ProbeTraceNode(bridge.node),
          ProbeTraceNode(h.node, detour: 0),
          ProbeTraceNode(node, handshake: 1),
        ], const [2]);
        t = reply.byIndex[2] ??
            ProbeTrace.failed(reply.fatal.isEmpty ? 'no result' : reply.fatal);
        if (reply.fatal.isNotEmpty) break;
      }
      if (t.ok && moved(t, mq ?? bridge, null) || t.ok && t.loc == h.trace?.loc) {
        found[s5] =
            QuickBuilt(s5, node, uriFor, handshake: h.server, trace: t);
        onResult(QuickNat64Result(s5, trace: t, tried: lines));
        return found;
      }
      if (t.ok) changed = false;
      lines.add('${h.server.name}: ${t.ok ? '${t.loc} ${t.colo}' : t.error}');
    }
    miss(s5, changed ? QuickNat64Miss.noHelper : QuickNat64Miss.sameCountry,
        tried: lines);
    return found;
  }

  /// 3 goes through 1, 4 through 2; a silent one is replaced by the other.
  QuickBuilt? _throughGateway(QuickServer s, Nat64Gateway g, Nat64Pool nat64,
      QuickBuilt? wg, QuickBuilt? mq) {
    final masqueKind = s == QuickServer.masqueNat64;
    final address = g.address(nat64.serverFor(masque: masqueKind));
    if (address == null) return null;
    final port = nat64.portsFor(masque: masqueKind).first;
    String uriFor(String tag) => masqueKind
        ? nat64MasqueUri(masque!, address, port, masqueSni, tag, vhttp: 'auto')
        : nat64WireguardUri(warp!, address, port, tag);
    final node = FolderMember(raw: uriFor(s.tag())).node;
    final via = masqueKind ? mq ?? wg : wg ?? mq;
    return node == null || via == null
        ? null
        : QuickBuilt(s, node, uriFor, detour: via.server);
  }
}
