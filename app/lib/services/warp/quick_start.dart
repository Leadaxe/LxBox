// WARP quick start (spec 015-WARP/FUNCTIONS/empty-screen-quick-start.md,
// P19–P25): two registrations (cache first), 10 candidates per transport
// tested one after another, the first that answers is kept, the kept nodes go
// into the folder `WARP` with the auto-select view. UI-agnostic: the state is
// an immutable snapshot published through [WarpQuickStart] (ChangeNotifier);
// the `Auto` tab of the Get WARP wizard and the Debug API render it.
//
// Platform access (accounts, registration, probe, the server list) goes
// through [WarpQuickStartHost]; the production host is in
// `quick_start_host.dart`.

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../models/node_spec.dart';
import '../../models/server_list.dart';
import '../app_log.dart';
import '../parser/ini_parser.dart';
import '../probe/probe_runner.dart';
import 'masque_account.dart';
import 'masquerade_params.dart';
import 'quick_start_candidates.dart';
import 'scan/scan_pool.dart';
import 'warp_account.dart';
import 'warp_client.dart';
import 'warp_reg_diagnostics.dart';

export 'quick_start_candidates.dart' show QuickTransport, QuickCandidateSpec;

// ───────────────────────────── progress model ─────────────────────────────

/// The steps of the flow, in order (P21).
enum QuickStepId {
  registerWireguard,
  registerMasque,
  testCandidates,
  addServers;

  /// The step's line on the tab.
  String get label => switch (this) {
        QuickStepId.registerWireguard => 'Registering WireGuard account',
        QuickStepId.registerMasque => 'Registering MASQUE account',
        QuickStepId.testCandidates => 'Testing candidates',
        QuickStepId.addServers => 'Adding servers',
      };

  static QuickStepId registerOf(QuickTransport t) => t == QuickTransport.awg
      ? QuickStepId.registerWireguard
      : QuickStepId.registerMasque;
}

enum QuickStepState { pending, running, done, failed, skipped }

/// One step's state. [diagnostics] — the per-host registration diagnosis of
/// a failed (or bypassed) registration (helper a); its type belongs to the
/// registration client, the UI renders it line by line.
@immutable
class QuickStep {
  const QuickStep(
    this.id, {
    this.state = QuickStepState.pending,
    this.fromCache = false,
    this.bypassed = false,
    this.error = '',
    this.diagnostics,
  });

  final QuickStepId id;
  final QuickStepState state;

  /// A registration served from the device cache: `(saved account)`.
  final bool fromCache;

  /// The registration went through only thanks to the network-restriction
  /// bypass: `Bypassed a network restriction.` (no method named).
  final bool bypassed;

  /// Plain-words reason of a failed step; '' otherwise.
  final String error;

  /// The registration attempt with its per-host stages (P23): the UI shows
  /// `diagnostics.userLines()` under a failed step. null — none.
  final WarpRegAttempt? diagnostics;

  QuickStep copyWith({
    QuickStepState? state,
    bool? fromCache,
    bool? bypassed,
    String? error,
    WarpRegAttempt? diagnostics,
    bool clearDiagnostics = false,
  }) =>
      QuickStep(
        id,
        state: state ?? this.state,
        fromCache: fromCache ?? this.fromCache,
        bypassed: bypassed ?? this.bypassed,
        error: error ?? this.error,
        diagnostics: clearDiagnostics ? null : (diagnostics ?? this.diagnostics),
      );

  Map<String, Object?> toJson() => {
        'id': id.name,
        'label': id.label,
        'state': state.name,
        if (fromCache) 'from_cache': true,
        if (bypassed) 'bypassed': true,
        if (error.isNotEmpty) 'error': error,
        if (diagnostics != null && state == QuickStepState.failed)
          'diagnosis': diagnostics!.userLines(),
        if (diagnostics != null) 'attempt': diagnostics!.toJson(),
      };
}

/// Verdict of one tested candidate.
enum QuickVerdict { answered, silent, error }

@immutable
class QuickCandidateResult {
  const QuickCandidateResult(
    this.spec,
    this.verdict, {
    this.delayMs = 0,
    this.message = '',
  });

  final QuickCandidateSpec spec;
  final QuickVerdict verdict;
  final int delayMs;
  final String message;

  Map<String, Object?> toJson() => {
        ...spec.toJson(),
        'result': verdict.name,
        if (verdict == QuickVerdict.answered) 'delay_ms': delayMs,
        if (message.isNotEmpty) 'message': message,
      };
}

/// One transport: its candidate set, the results so far and the kept node.
@immutable
class QuickTransportState {
  const QuickTransportState(
    this.transport, {
    this.registered = false,
    this.candidates = const [],
    this.results = const [],
    this.keptIndex,
    this.keptTag,
  });

  final QuickTransport transport;

  /// An account (cached or fresh) is available.
  final bool registered;
  final List<QuickCandidateSpec> candidates;
  final List<QuickCandidateResult> results;

  /// 1-based index of the kept candidate; null — none.
  final int? keptIndex;

  /// The tag the kept node got in the server list (set after adding).
  final String? keptTag;

  QuickCandidateResult? get kept => keptIndex == null
      ? null
      : results.where((r) => r.spec.index == keptIndex).firstOrNull;

  QuickTransportState copyWith({
    bool? registered,
    List<QuickCandidateSpec>? candidates,
    List<QuickCandidateResult>? results,
    int? keptIndex,
    String? keptTag,
    bool clearKept = false,
  }) =>
      QuickTransportState(
        transport,
        registered: registered ?? this.registered,
        candidates: candidates ?? this.candidates,
        results: results ?? this.results,
        keptIndex: clearKept ? null : (keptIndex ?? this.keptIndex),
        keptTag: clearKept ? null : (keptTag ?? this.keptTag),
      );

  /// The transport's line after the test, e.g.
  /// `AWG: #3 answered (120 ms), #1–#2 silent` / `MASQUE: none of 10 answered`.
  /// '' while nothing was tested.
  String get summary {
    if (results.isEmpty) return '';
    final k = kept;
    final parts = <String>[];
    if (k != null) parts.add('#${k.spec.index} answered (${k.delayMs} ms)');
    final silent = [
      for (final r in results)
        if (r.verdict == QuickVerdict.silent) r.spec.index
    ];
    final errors = [
      for (final r in results)
        if (r.verdict == QuickVerdict.error) r.spec.index
    ];
    if (k == null) {
      return '${transport.label}: none of ${results.length} answered';
    }
    if (silent.isNotEmpty) parts.add('${_ranges(silent)} silent');
    if (errors.isNotEmpty) parts.add('${_ranges(errors)} failed');
    return '${transport.label}: ${parts.join(', ')}';
  }

  static String _ranges(List<int> xs) {
    final s = [...xs]..sort();
    final out = <String>[];
    var a = s.first, b = s.first;
    void flush() => out.add(a == b ? '#$a' : '#$a–#$b');
    for (final x in s.skip(1)) {
      if (x == b + 1) {
        b = x;
      } else {
        flush();
        a = b = x;
      }
    }
    flush();
    return out.join(', ');
  }

  Map<String, Object?> toJson() => {
        'name': transport.wire,
        'registered': registered,
        'tested': [for (final r in results) r.toJson()],
        'kept': keptIndex,
        if (keptTag != null) 'kept_tag': keptTag,
        if (summary.isNotEmpty) 'summary': summary,
      };
}

/// The end of the flow (spec "What the user sees", the outcomes table).
enum QuickOutcomeKind {
  /// A candidate answered on both transports.
  ready,

  /// A candidate answered on one transport only.
  partlyReady,

  /// Registered, but no candidate answered on any registered transport.
  noWorkingServer,

  /// Both registrations failed.
  couldNotRegister,

  /// The VPN is on: the server test needs it off (spec P18 exception). The
  /// flow stops before registering; nothing is added.
  vpnRunning,

  /// Our VPN is off, yet the phone's network goes through a VPN — another
  /// app's or one of ours left behind. The test would go into that tunnel and
  /// report every candidate silent, so the flow stops before registering;
  /// nothing is added. `Try again` runs the whole flow.
  otherVpn,

  /// The test or the adding of nodes failed for a reason other than the
  /// candidates (probe session did not start, storage write failed). The
  /// failed step carries the reason.
  failed;

  /// The outcome line on the tab.
  String get title => switch (this) {
        QuickOutcomeKind.ready => 'Ready',
        QuickOutcomeKind.partlyReady => 'Partly ready',
        QuickOutcomeKind.noWorkingServer =>
          'Not ready: no working WARP server on this network',
        QuickOutcomeKind.couldNotRegister =>
          "Not ready: couldn't register with Cloudflare",
        QuickOutcomeKind.vpnRunning =>
          'Not ready: turn the VPN off to test servers',
        QuickOutcomeKind.otherVpn =>
          "Not ready: another VPN is using this phone's network. "
              'Turn it off, then try again.',
        QuickOutcomeKind.failed => 'Not ready',
      };

  String get wire => switch (this) {
        QuickOutcomeKind.ready => 'ready',
        QuickOutcomeKind.partlyReady => 'partly_ready',
        QuickOutcomeKind.noWorkingServer => 'no_working_server',
        QuickOutcomeKind.couldNotRegister => 'could_not_register',
        QuickOutcomeKind.vpnRunning => 'vpn_running',
        QuickOutcomeKind.otherVpn => 'other_vpn',
        QuickOutcomeKind.failed => 'failed',
      };
}

/// The whole progress snapshot.
@immutable
class QuickStartState {
  const QuickStartState({
    required this.steps,
    required this.transports,
    this.running = false,
    this.outcome,
    this.folderName,
  });

  factory QuickStartState.initial() => QuickStartState(
        steps: {for (final id in QuickStepId.values) id: QuickStep(id)},
        transports: {
          for (final t in QuickTransport.values) t: QuickTransportState(t)
        },
      );

  final Map<QuickStepId, QuickStep> steps;
  final Map<QuickTransport, QuickTransportState> transports;
  final bool running;

  /// null while running / before the first run.
  final QuickOutcomeKind? outcome;

  /// The folder the kept nodes went into; null — nothing added.
  final String? folderName;

  /// Any registration went through only thanks to the bypass.
  bool get bypassed => steps.values.any((s) => s.bypassed);

  /// Transports offered `Try again`: a failed registration or no kept node,
  /// once the flow has ended (not for [QuickOutcomeKind.vpnRunning]).
  List<QuickTransport> get retryable => outcome == null ||
          outcome == QuickOutcomeKind.vpnRunning ||
          outcome == QuickOutcomeKind.ready
      ? const []
      : [
          for (final t in QuickTransport.values)
            if (transports[t]!.keptIndex == null) t
        ];

  QuickStartState copyWith({
    Map<QuickStepId, QuickStep>? steps,
    Map<QuickTransport, QuickTransportState>? transports,
    bool? running,
    QuickOutcomeKind? outcome,
    bool clearOutcome = false,
    String? folderName,
  }) =>
      QuickStartState(
        steps: steps ?? this.steps,
        transports: transports ?? this.transports,
        running: running ?? this.running,
        outcome: clearOutcome ? null : (outcome ?? this.outcome),
        folderName: folderName ?? this.folderName,
      );

  Map<String, Object?> toJson() => {
        'running': running,
        'steps': [for (final id in QuickStepId.values) steps[id]!.toJson()],
        'transports': [
          for (final t in QuickTransport.values) transports[t]!.toJson()
        ],
        'outcome': outcome?.wire,
        if (outcome != null) 'outcome_text': outcome!.title,
        if (folderName != null) 'folder': folderName,
        if (bypassed) 'bypassed': true,
      };
}

// ─────────────────────────────── seams ───────────────────────────────────

/// Answer of one probe round: per-index results, or why the round did not run.
class QuickProbeReply {
  const QuickProbeReply(this.byIndex, {this.fatal = '', this.vpnRunning = false});

  const QuickProbeReply.vpnRunning()
      : byIndex = const {},
        fatal = '',
        vpnRunning = true;

  const QuickProbeReply.fatal(this.fatal)
      : byIndex = const {},
        vpnRunning = false;

  final Map<int, ProbeResult> byIndex;
  final String fatal;
  final bool vpnRunning;
}

/// A node the flow wants added: [uriFor] renders it with the final tag.
class QuickKeptNode {
  const QuickKeptNode(this.transport, this.baseTag, this.uriFor);

  final QuickTransport transport;
  final String baseTag;
  final String Function(String tag) uriFor;
}

/// Where the kept nodes went.
class QuickAddResult {
  const QuickAddResult({
    required this.folderId,
    required this.folderName,
    required this.tags,
  });

  final String folderId;
  final String folderName;

  /// Final tags, aligned with the nodes passed in.
  final List<String> tags;
}

/// Registration outcome with the client's diagnosis.
class QuickRegistration<T> {
  const QuickRegistration.ok(T this.account, {this.bypassed = false, this.diagnostics})
      : error = '';
  const QuickRegistration.failed(this.error, {this.diagnostics})
      : account = null,
        bypassed = false;

  final T? account;
  final String error;
  final bool bypassed;
  final WarpRegAttempt? diagnostics;
}

/// Everything the flow needs from the platform.
abstract class WarpQuickStartHost {
  Future<bool> vpnRunning();

  /// Our VPN is off, yet the app's network goes through a VPN (another app's
  /// or ours left behind); never throws.
  Future<bool> otherVpnOnNetwork();
  Future<ScanPool?> loadPool();
  Future<bool> allowV6();
  Future<WarpAccount?> cachedWarp();
  Future<MasqueAccount?> cachedMasque();

  /// Registers and caches (P20); never throws.
  Future<QuickRegistration<WarpAccount>> registerWarp();
  Future<QuickRegistration<MasqueAccount>> registerMasque();

  /// One probe call over [nodes] (VPN off, nothing persisted).
  Future<QuickProbeReply> probe(List<NodeSpec> nodes);

  /// Adds the kept nodes in one write; [folderId] — the folder of an earlier
  /// add of the same run (Try again), if any; null — a new folder. Throws on
  /// failure.
  Future<QuickAddResult> addNodes(List<QuickKeptNode> nodes, {String? folderId});
}

// ───────────────────────────── node building ─────────────────────────────

/// A candidate with its unsaved node.
class QuickCandidate {
  const QuickCandidate(this.spec, this.node, this.uriFor);

  final QuickCandidateSpec spec;

  /// null — the node could not be built (counts as an error).
  final NodeSpec? node;
  final String Function(String tag) uriFor;
}

/// Spec tags of the kept nodes (suffix added by the server list).
String quickBaseTag(QuickTransport t) => t == QuickTransport.awg
    ? WarpAccount.nodeTag(warpPlus: false, hasAwg: true)
    : MasqueAccount.nodeTag();

/// AWG node URI: the account with the candidate's endpoint, QUIC masquerade
/// with the candidate's domain, Chrome, 4/40/70, keepalive 25 s, no reserved.
String? quickAwgUri(WarpAccount acc, QuickCandidateSpec c, String tag) {
  final awg = WarpClient.buildAmneziaAwg(QuicParams(
    sni: c.domain,
    ip: QuickDefaults.awgDecoy,
    ib: QuickDefaults.awgBrowser,
    jc: QuickDefaults.jc,
    jmin: QuickDefaults.jmin,
    jmax: QuickDefaults.jmax,
  ));
  final tuned = acc.copyWith(endpoint: c.endpoint, awg: awg);
  final spec = parseWireguardIni(
    tuned.toWireguardConf(persistentKeepalive: QuickDefaults.keepaliveSeconds),
    nameHint: tag,
  );
  return spec?.toUri();
}

/// MASQUE node URI: the account's keys, the candidate's address, port and
/// SNI, transport Auto (h3 → h2).
String quickMasqueUri(MasqueAccount acc, QuickCandidateSpec c, String tag) {
  final tuned = MasqueAccount(
    privKeyDer: acc.privKeyDer,
    serverPubDer: acc.serverPubDer,
    clientV4: acc.clientV4,
    clientV6: acc.clientV6,
    server: c.host,
    port: c.port,
    deviceId: acc.deviceId,
    token: acc.token,
    createdAt: acc.createdAt,
    sni: c.domain,
    idleTimeout: acc.idleTimeout,
    keepAlive: acc.keepAlive,
  );
  final uri = tuned.toMasqueUri(vhttp: QuickDefaults.masqueVhttp);
  final hash = uri.lastIndexOf('#');
  final base = hash < 0 ? uri : uri.substring(0, hash);
  return '$base#${Uri.encodeComponent(tag)}';
}

// ───────────────────────────── selection ─────────────────────────────────

/// Result of [runQuickRounds].
class QuickRoundsResult {
  const QuickRoundsResult({
    required this.kept,
    this.fatal = '',
    this.vpnRunning = false,
  });

  /// Transport → kept candidate (absent — none answered).
  final Map<QuickTransport, QuickCandidate> kept;
  final String fatal;
  final bool vpnRunning;
}

/// P25 selection: per round at most ONE candidate of each transport is probed
/// (all candidates of a transport share one account key — testing two at once
/// gives false timeouts), the transports side by side in the same round (one
/// probe session per process: two parallel runs would evict each other). A
/// transport stops at its first answering candidate.
Future<QuickRoundsResult> runQuickRounds({
  required Map<QuickTransport, List<QuickCandidate>> sets,
  required Future<QuickProbeReply> Function(
          Map<QuickTransport, QuickCandidate> round)
      probe,
  required void Function(QuickTransport t, QuickCandidateResult r) onResult,
}) async {
  final next = {for (final t in sets.keys) t: 0};
  final kept = <QuickTransport, QuickCandidate>{};
  while (true) {
    final round = <QuickTransport, QuickCandidate>{};
    for (final t in sets.keys) {
      if (kept.containsKey(t)) continue;
      final list = sets[t]!;
      while (next[t]! < list.length) {
        final c = list[next[t]!];
        if (c.node == null) {
          next[t] = next[t]! + 1;
          onResult(t, QuickCandidateResult(c.spec, QuickVerdict.error,
              message: 'node could not be built'));
          continue;
        }
        round[t] = c;
        next[t] = next[t]! + 1;
        break;
      }
    }
    if (round.isEmpty) break;
    final reply = await probe(round);
    if (reply.vpnRunning) {
      return QuickRoundsResult(kept: kept, vpnRunning: true);
    }
    if (reply.fatal.isNotEmpty) {
      return QuickRoundsResult(kept: kept, fatal: reply.fatal);
    }
    final order = round.keys.toList();
    for (var i = 0; i < order.length; i++) {
      final t = order[i];
      final c = round[t]!;
      final r = reply.byIndex[i];
      if (r == null) {
        return QuickRoundsResult(
            kept: kept, fatal: 'The server test was interrupted');
      }
      final QuickCandidateResult res;
      switch (r.status) {
        case ProbeStatus.ok:
          res = QuickCandidateResult(c.spec, QuickVerdict.answered,
              delayMs: r.delayMs);
          kept[t] = c;
        case ProbeStatus.failed:
          res = QuickCandidateResult(c.spec, QuickVerdict.silent,
              message: r.message);
        case ProbeStatus.pending:
        case ProbeStatus.broken:
        case ProbeStatus.invalid:
        case ProbeStatus.group:
        case ProbeStatus.needsVpn:
          res = QuickCandidateResult(c.spec, QuickVerdict.error,
              message: r.message.isEmpty ? r.status.name : r.message);
      }
      onResult(t, res);
    }
  }
  return QuickRoundsResult(kept: kept);
}

// ───────────────────────────── the flow ──────────────────────────────────

/// The quick-start flow. One instance per `Auto` tab (or Debug API call).
class WarpQuickStart extends ChangeNotifier {
  /// [folderId] — the folder of an earlier run that `retry` adds to (the
  /// Debug API keeps it across requests); `run` always starts a new folder.
  WarpQuickStart(this._host, {Random? rng, String? folderId})
      : _rng = rng ?? Random.secure(),
        _folderId = folderId;

  final WarpQuickStartHost _host;
  final Random _rng;

  QuickStartState _state = QuickStartState.initial();
  QuickStartState get state => _state;

  WarpAccount? _warp;
  MasqueAccount? _masque;
  String? _folderId;

  /// The folder this run added its nodes to; null — nothing added yet.
  String? get folderId => _folderId;

  bool get isRunning => _state.running;

  void _set(QuickStartState s) {
    _state = s;
    notifyListeners();
  }

  void _step(QuickStepId id, QuickStep Function(QuickStep) f) {
    final steps = {..._state.steps};
    steps[id] = f(steps[id]!);
    _set(_state.copyWith(steps: steps));
  }

  void _transport(
      QuickTransport t, QuickTransportState Function(QuickTransportState) f) {
    final ts = {..._state.transports};
    ts[t] = f(ts[t]!);
    _set(_state.copyWith(transports: ts));
  }

  /// The whole flow. Returns the final state; a call while running returns
  /// the current state without starting anything.
  Future<QuickStartState> run() async {
    if (_state.running) return _state;
    _warp = null;
    _masque = null;
    _folderId = null; // a full run creates its own folder
    _set(QuickStartState.initial().copyWith(running: true));
    try {
      if (await _host.vpnRunning()) {
        AppLog.I.info('WARP quick start: VPN is on — stopped before registering');
        return _finish(QuickOutcomeKind.vpnRunning);
      }
      if (await _host.otherVpnOnNetwork()) {
        AppLog.I.info('WARP quick start: the network goes through another '
            'VPN — stopped before registering');
        return _finish(QuickOutcomeKind.otherVpn);
      }
      for (final t in QuickTransport.values) {
        await _register(t);
      }
      await _searchAndAdd(
          [for (final t in QuickTransport.values) if (_hasAccount(t)) t]);
      return _finish(_computeOutcome());
    } on _Stop catch (s) {
      return _finish(
          s.vpn ? QuickOutcomeKind.vpnRunning : QuickOutcomeKind.failed);
    } catch (e) {
      AppLog.I.warning('WARP quick start failed: $e');
      return _finish(QuickOutcomeKind.failed);
    }
  }

  /// `Try again` for one transport: registers it if it has no account yet,
  /// then a new set of 10 (candidate 1 the defaults again, 2–10 redrawn).
  /// Kept nodes go into the folder of the same run.
  Future<QuickStartState> retry(QuickTransport t) async {
    if (_state.running) return _state;
    _set(_state.copyWith(running: true, clearOutcome: true));
    _transport(t, (s) => QuickTransportState(t, registered: s.registered));
    _step(QuickStepId.testCandidates, (s) => QuickStep(s.id));
    _step(QuickStepId.addServers, (s) => QuickStep(s.id));
    try {
      if (await _host.vpnRunning()) {
        return _finish(QuickOutcomeKind.vpnRunning);
      }
      if (await _host.otherVpnOnNetwork()) {
        AppLog.I.info('WARP quick start: the network goes through another '
            'VPN — stopped before registering');
        return _finish(QuickOutcomeKind.otherVpn);
      }
      if (!_hasAccount(t)) await _register(t);
      if (_hasAccount(t)) {
        await _searchAndAdd([t]);
      } else {
        _step(QuickStepId.testCandidates,
            (s) => s.copyWith(state: QuickStepState.skipped));
        _step(QuickStepId.addServers,
            (s) => s.copyWith(state: QuickStepState.skipped));
      }
      return _finish(_computeOutcome());
    } on _Stop catch (s) {
      return _finish(
          s.vpn ? QuickOutcomeKind.vpnRunning : QuickOutcomeKind.failed);
    } catch (e) {
      AppLog.I.warning('WARP quick start retry failed: $e');
      return _finish(QuickOutcomeKind.failed);
    }
  }

  bool _hasAccount(QuickTransport t) =>
      t == QuickTransport.awg ? _warp != null : _masque != null;

  QuickStartState _finish(QuickOutcomeKind k) {
    _set(_state.copyWith(running: false, outcome: k));
    AppLog.I.info('WARP quick start: ${k.title}');
    return _state;
  }

  Future<void> _register(QuickTransport t) async {
    final id = QuickStepId.registerOf(t);
    _step(id, (s) => QuickStep(id, state: QuickStepState.running));
    if (t == QuickTransport.awg) {
      final cached = await _host.cachedWarp();
      if (cached != null) {
        _warp = cached;
      } else {
        final r = await _host.registerWarp();
        _warp = r.account;
        _applyRegistration(id, r);
      }
    } else {
      final cached = await _host.cachedMasque();
      if (cached != null) {
        _masque = cached;
      } else {
        final r = await _host.registerMasque();
        _masque = r.account;
        _applyRegistration(id, r);
      }
    }
    final ok = _hasAccount(t);
    if (ok && _state.steps[id]!.state == QuickStepState.running) {
      _step(id, (s) => s.copyWith(state: QuickStepState.done, fromCache: true));
      AppLog.I.info('WARP quick start: ${t.label} — saved account reused');
    }
    _transport(t, (s) => s.copyWith(registered: ok));
  }

  void _applyRegistration(QuickStepId id, QuickRegistration<Object> r) {
    if (r.account != null) {
      _step(
          id,
          (s) => s.copyWith(
              state: QuickStepState.done,
              bypassed: r.bypassed,
              diagnostics: r.diagnostics));
    } else {
      _step(
          id,
          (s) => s.copyWith(
              state: QuickStepState.failed,
              error: _stepError(r),
              diagnostics: r.diagnostics));
      AppLog.I.warning('WARP quick start: ${id.label} failed: ${r.error}');
    }
  }

  /// P23: the per-host lines are shown under the step; an error that only
  /// repeats them (`network error: <host> — TCP: …; <host> — …`) is dropped,
  /// so each host appears once. The log keeps the full text.
  static String _stepError(QuickRegistration<Object> r) {
    final lines = r.diagnostics?.userLines() ?? const <String>[];
    if (lines.isNotEmpty && lines.every(r.error.contains)) return '';
    return r.error;
  }

  List<QuickCandidate> _buildSet(
      QuickTransport t, ScanPool? pool, bool allowV6) {
    final specs = buildQuickCandidates(t, pool, rng: _rng, allowV6: allowV6);
    final base = quickBaseTag(t);
    return [
      for (final s in specs) _candidate(t, s, base),
    ];
  }

  QuickCandidate _candidate(QuickTransport t, QuickCandidateSpec s, String base) {
    String uriFor(String tag) => t == QuickTransport.awg
        ? (quickAwgUri(_warp!, s, tag) ?? '')
        : quickMasqueUri(_masque!, s, tag);
    NodeSpec? node;
    try {
      final uri = uriFor('$base #${s.index}');
      node = uri.isEmpty ? null : FolderMember(raw: uri).node;
    } catch (_) {
      node = null;
    }
    return QuickCandidate(s, node, uriFor);
  }

  Future<void> _searchAndAdd(List<QuickTransport> ts) async {
    if (ts.isEmpty) {
      _step(QuickStepId.testCandidates,
          (s) => s.copyWith(state: QuickStepState.skipped));
      _step(QuickStepId.addServers,
          (s) => s.copyWith(state: QuickStepState.skipped));
      return;
    }
    final pool = await _host.loadPool();
    final allowV6 = await _host.allowV6();
    final sets = {for (final t in ts) t: _buildSet(t, pool, allowV6)};
    for (final t in ts) {
      _transport(
          t,
          (s) => s.copyWith(
              candidates: [for (final c in sets[t]!) c.spec],
              results: const [],
              clearKept: true));
    }
    _step(QuickStepId.testCandidates,
        (s) => QuickStep(s.id, state: QuickStepState.running));

    final rounds = await runQuickRounds(
      sets: sets,
      probe: (round) async {
        final order = round.keys.toList();
        return _host.probe([for (final t in order) round[t]!.node!]);
      },
      onResult: (t, r) {
        _transport(t, (s) => s.copyWith(results: [...s.results, r],
            keptIndex: r.verdict == QuickVerdict.answered ? r.spec.index : null));
        AppLog.I.info('WARP quick start: ${t.label} #${r.spec.index} '
            '${r.spec.endpoint} (${r.spec.domain}) — '
            '${r.verdict == QuickVerdict.answered ? 'answered ${r.delayMs} ms' : r.verdict.name}'
            '${r.message.isNotEmpty && r.verdict != QuickVerdict.answered ? ': ${r.message}' : ''}');
      },
    );
    if (rounds.vpnRunning || rounds.fatal.isNotEmpty) {
      final why = rounds.vpnRunning
          ? 'The server test needs the VPN off'
          : rounds.fatal;
      _step(QuickStepId.testCandidates,
          (s) => s.copyWith(state: QuickStepState.failed, error: why));
      _step(QuickStepId.addServers,
          (s) => s.copyWith(state: QuickStepState.skipped));
      for (final t in ts) {
        _transport(t, (s) => s.copyWith(clearKept: true));
      }
      throw _Stop(rounds.vpnRunning);
    }
    _step(QuickStepId.testCandidates,
        (s) => s.copyWith(state: QuickStepState.done));

    final keptOrder = [
      for (final t in QuickTransport.values)
        if (rounds.kept.containsKey(t)) t
    ];
    if (keptOrder.isEmpty) {
      _step(QuickStepId.addServers,
          (s) => s.copyWith(state: QuickStepState.skipped));
      return;
    }
    _step(QuickStepId.addServers,
        (s) => QuickStep(s.id, state: QuickStepState.running));
    try {
      final added = await _host.addNodes([
        for (final t in keptOrder)
          QuickKeptNode(t, quickBaseTag(t), rounds.kept[t]!.uriFor)
      ], folderId: _folderId);
      _folderId = added.folderId;
      for (var i = 0; i < keptOrder.length; i++) {
        _transport(keptOrder[i],
            (s) => s.copyWith(keptTag: added.tags[i]));
      }
      _set(_state.copyWith(folderName: added.folderName));
      _step(QuickStepId.addServers,
          (s) => s.copyWith(state: QuickStepState.done));
      AppLog.I.info('WARP quick start: added ${added.tags.join(', ')} '
          'to folder "${added.folderName}"');
    } catch (e) {
      for (final t in keptOrder) {
        _transport(t, (s) => s.copyWith(clearKept: true));
      }
      _step(
          QuickStepId.addServers,
          (s) => s.copyWith(
              state: QuickStepState.failed, error: 'Could not add servers: $e'));
      throw _Stop(false);
    }
  }

  QuickOutcomeKind _computeOutcome() {
    final ts = _state.transports.values;
    if (!ts.any((t) => t.registered)) return QuickOutcomeKind.couldNotRegister;
    final kept = ts.where((t) => t.keptTag != null).length;
    if (kept == QuickTransport.values.length) return QuickOutcomeKind.ready;
    if (kept > 0) return QuickOutcomeKind.partlyReady;
    return QuickOutcomeKind.noWorkingServer;
  }
}

/// Internal: the flow ended on a failed step (already recorded in the state).
class _Stop implements Exception {
  const _Stop(this.vpn);
  final bool vpn;
}
