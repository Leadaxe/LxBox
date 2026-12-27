// WARP quick start — the candidate set of one transport (spec
// 015-WARP/FUNCTIONS/empty-screen-quick-start.md, P25). Pure: pool + rng in,
// list out; nodes are built from it elsewhere.

import 'dart:math';

import 'scan/scan_pool.dart';

/// A transport of the quick start.
enum QuickTransport {
  awg,
  masque;

  /// Name in the progress lines, the log and the Debug API.
  String get label => this == QuickTransport.awg ? 'AWG' : 'MASQUE';

  /// Wire name (Debug API keys).
  String get wire => name;

  static QuickTransport? fromWire(String raw) => switch (raw.toLowerCase()) {
        'awg' || 'wireguard' || 'wg' => QuickTransport.awg,
        'masque' => QuickTransport.masque,
        _ => null,
      };
}

/// One candidate: where it connects and with which domain (AWG masquerade
/// domain / MASQUE SNI). Everything else is fixed for all candidates.
class QuickCandidateSpec {
  const QuickCandidateSpec({
    required this.index,
    required this.transport,
    required this.host,
    required this.port,
    required this.domain,
  });

  /// 1-based position in the set; 1 = the defaults.
  final int index;
  final QuickTransport transport;
  final String host;
  final int port;
  final String domain;

  /// `host:port` (an IPv6 literal in brackets).
  String get endpoint => host.contains(':') ? '[$host]:$port' : '$host:$port';

  /// Identity for "no two alike": address + port + domain.
  String get key => '$host|$port|${domain.toLowerCase()}';

  Map<String, Object?> toJson() => {
        'index': index,
        'endpoint': endpoint,
        'domain': domain,
      };
}

/// Built-in candidate-1 values, used when the pool has no `quick_start` keys.
class QuickDefaults {
  static const awgHost = '162.159.192.1';
  static const awgPort = 2408;
  static const awgDomain = 'www.microsoft.com';
  static const masqueHost = '162.159.198.2';
  static const masquePort = 443;
  static const masqueSni = 'www.microsoft.com';

  /// Fixed for every candidate.
  static const awgDecoy = 'quic';
  static const awgBrowser = 'chrome';
  static const jc = 4;
  static const jmin = 40;
  static const jmax = 70;
  static const keepaliveSeconds = 25;
  static const masqueVhttp = 'auto';
}

/// Candidates per transport (P25).
const kQuickCandidateCount = 10;

/// Builds the set of [count] candidates of [transport]: candidate 1 = the
/// defaults (pool `quick_start` keys, else [QuickDefaults]), 2..count drawn
/// from [pool] with no two alike (address + port + domain). A pool too small
/// to give [count] distinct candidates yields fewer (bounded attempts).
List<QuickCandidateSpec> buildQuickCandidates(
  QuickTransport transport,
  ScanPool? pool, {
  Random? rng,
  int count = kQuickCandidateCount,
  bool allowV6 = false,
  double extraPortRatio = 0.3,
}) {
  final r = rng ?? Random.secure();
  final first = _defaults(transport, pool);
  final out = <QuickCandidateSpec>[first];
  final seen = <String>{first.key};
  if (pool == null) return out;
  var attempts = 0;
  final maxAttempts = count * 50;
  while (out.length < count && attempts++ < maxAttempts) {
    final c = transport == QuickTransport.awg
        ? _awg(pool, r, out.length + 1, allowV6, extraPortRatio)
        : _masque(pool, r, out.length + 1);
    if (c == null) break; // the pool has nothing for this transport
    if (seen.add(c.key)) out.add(c);
  }
  return out;
}

QuickCandidateSpec _defaults(QuickTransport t, ScanPool? pool) {
  if (t == QuickTransport.awg) {
    var host = QuickDefaults.awgHost;
    var port = QuickDefaults.awgPort;
    final ep = pool?.wgQuickEndpoint ?? '';
    final parsed = _splitHostPort(ep);
    if (parsed != null) {
      host = parsed.$1;
      port = parsed.$2;
    }
    final d = pool?.wgQuickDomain ?? '';
    return QuickCandidateSpec(
      index: 1,
      transport: t,
      host: host,
      port: port,
      domain: d.isEmpty ? QuickDefaults.awgDomain : d,
    );
  }
  final h = pool?.masqueQuickHost ?? '';
  final p = pool?.masqueQuickPort ?? 0;
  final quick = pool?.masqueQuickSni ?? '';
  final s = quick.isEmpty ? pool?.masqueRecommendedSni ?? '' : quick;
  return QuickCandidateSpec(
    index: 1,
    transport: t,
    host: h.isEmpty ? QuickDefaults.masqueHost : h,
    port: p > 0 ? p : QuickDefaults.masquePort,
    domain: s.isEmpty ? QuickDefaults.masqueSni : s,
  );
}

/// `host:port` / `[v6]:port` → (host, port); null when malformed.
(String, int)? _splitHostPort(String raw) {
  final s = raw.trim();
  final colon = s.lastIndexOf(':');
  if (colon <= 0) return null;
  var host = s.substring(0, colon);
  final port = int.tryParse(s.substring(colon + 1));
  if (port == null || port <= 0 || port > 65535) return null;
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  if (host.isEmpty) return null;
  return (host, port);
}

QuickCandidateSpec? _awg(
    ScanPool pool, Random r, int index, bool allowV6, double extraRatio) {
  final useV6 = allowV6 && pool.wgV6Cidr.isNotEmpty && r.nextBool();
  final blocks = useV6 ? pool.wgV6Cidr : pool.wgV4Cidr;
  if (blocks.isEmpty || pool.wgPorts.isEmpty) return null;
  final String ip;
  try {
    ip = randomIpInCidr(blocks[r.nextInt(blocks.length)], r);
  } catch (_) {
    return null;
  }
  final useExtra =
      pool.wgPortsExtra.isNotEmpty && r.nextDouble() < extraRatio;
  final ports = useExtra ? pool.wgPortsExtra : pool.wgPorts;
  final domains = pool.wgSniPool;
  return QuickCandidateSpec(
    index: index,
    transport: QuickTransport.awg,
    host: ip,
    port: ports[r.nextInt(ports.length)],
    domain: domains.isEmpty
        ? QuickDefaults.awgDomain
        : domains[r.nextInt(domains.length)],
  );
}

QuickCandidateSpec? _masque(ScanPool pool, Random r, int index) {
  final nets = <String>[
    if (pool.masqueH3Hosts.isNotEmpty && pool.masquePortsH3.isNotEmpty) 'h3',
    if (pool.masqueV4Cidr.isNotEmpty && pool.masquePortsH2.isNotEmpty) 'h2',
  ];
  if (nets.isEmpty) return null;
  final net = nets[r.nextInt(nets.length)];
  final ip = pool.randomMasqueIp(net, r);
  if (ip == null) return null;
  final ports = pool.masquePortsFor(net);
  final snis = pool.masqueSniPool;
  return QuickCandidateSpec(
    index: index,
    transport: QuickTransport.masque,
    host: ip,
    port: ports[r.nextInt(ports.length)],
    // По порядку списка: сначала имена своей страны.
    domain: snis.isEmpty
        ? QuickDefaults.masqueSni
        : snis[(index - 1) % snis.length],
  );
}
