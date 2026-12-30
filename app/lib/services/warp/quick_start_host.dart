// WARP quick start — the production host: the registration cache in
// SettingsStorage, WarpClient registration, ProbeRunner, the server list of
// SubscriptionController.

import '../../controllers/subscription_controller.dart';
import '../../models/node_spec.dart';
import '../../models/tunnel_status.dart';
import '../../vpn/box_vpn_client.dart';
import '../probe/probe_runner.dart';
import '../probe/probe_trace.dart';
import '../settings_storage.dart';
import 'masque_account.dart';
import 'quick_start.dart';
import 'scan/scan_pool.dart';
import 'warp_account.dart';
import 'warp_client.dart';
import 'warp_endpoint_picker.dart';
import 'device_ipv6.dart';

/// DNS-free test target (the WARP generator's folder uses the same).
const kQuickProbeUrl = 'https://1.1.1.1/cdn-cgi/trace';

/// Per-candidate test timeout: covers MASQUE Auto (h3 leg ~3 s, then h2).
const kQuickProbeTimeoutMs = 8000;

/// A server behind a gateway opens two or three tunnels in a row.
const kQuickTraceTimeoutMs = 12000;

class DefaultWarpQuickStartHost implements WarpQuickStartHost {
  DefaultWarpQuickStartHost(
    this._sub, {
    this.probeUrl = kQuickProbeUrl,
    this.probeTimeoutMs = kQuickProbeTimeoutMs,
    WarpClient Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? WarpClient.new;

  final SubscriptionController _sub;
  final String probeUrl;
  final int probeTimeoutMs;
  final WarpClient Function() _clientFactory;

  @override
  Future<bool> vpnRunning() async {
    try {
      final s = await BoxVpnClient().getVpnStatus();
      return s == TunnelStatus.connected ||
          s == TunnelStatus.connecting ||
          s == TunnelStatus.stopping;
    } catch (_) {
      return false; // the probe itself reports a running VPN
    }
  }

  @override
  Future<bool> otherVpnOnNetwork() async {
    try {
      return await BoxVpnClient().isVpnHoldingNetwork();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<ScanPool?> loadPool() async => (await WarpEndpointPicker.load()).scan;

  @override
  Future<bool> allowV6() => DeviceIpv6.available();

  @override
  Future<WarpAccount?> cachedWarp() => SettingsStorage.getWarpAccount();

  @override
  Future<MasqueAccount?> cachedMasque() => SettingsStorage.getMasqueAccount();

  @override
  Future<QuickRegistration<WarpAccount>> registerWarp() async {
    final client = _clientFactory();
    try {
      final acc = await client.register(
          nowIso8601: DateTime.now().toUtc().toIso8601String());
      await _sub.saveQuickStartWarpAccount(acc);
      final a = client.lastAttempt;
      return QuickRegistration.ok(acc,
          bypassed: a?.bypassed ?? false, diagnostics: a);
    } on WarpException catch (e) {
      return QuickRegistration.failed(e.message,
          diagnostics: e.attempt ?? client.lastAttempt);
    } catch (e) {
      return QuickRegistration.failed('$e', diagnostics: client.lastAttempt);
    } finally {
      client.close();
    }
  }

  @override
  Future<QuickRegistration<MasqueAccount>> registerMasque() async {
    final client = _clientFactory();
    try {
      final acc = await client.registerMasque(
          nowIso8601: DateTime.now().toUtc().toIso8601String());
      await _sub.saveQuickStartMasqueAccount(acc);
      final a = client.lastAttempt;
      return QuickRegistration.ok(acc,
          bypassed: a?.bypassed ?? false, diagnostics: a);
    } on WarpException catch (e) {
      return QuickRegistration.failed(e.message,
          diagnostics: e.attempt ?? client.lastAttempt);
    } catch (e) {
      return QuickRegistration.failed('$e', diagnostics: client.lastAttempt);
    } finally {
      client.close();
    }
  }

  @override
  Future<QuickProbeReply> probe(List<NodeSpec> nodes) async {
    final results = <int, ProbeResult>{};
    final err = await ProbeRunner(concurrency: nodes.length).run(
      nodes,
      url: probeUrl,
      timeoutMs: probeTimeoutMs,
      onResult: (i, r) => results[i] = r,
    );
    if (err == kProbeVpnRunning) return const QuickProbeReply.vpnRunning();
    if (err.isNotEmpty) return QuickProbeReply.fatal(err);
    return QuickProbeReply(results);
  }

  @override
  Future<ProbeTraceReply> trace(
          List<ProbeTraceNode> nodes, List<int> targets) =>
      runProbeTrace(nodes, targets,
          url: kQuickProbeUrl, timeoutMs: kQuickTraceTimeoutMs);

  @override
  bool hasFolder(String id) => _sub.entries.any((e) => e.id == id);

  @override
  Future<QuickAddResult> addNodes(List<QuickKeptNode> nodes,
      {String? folderId}) async {
    final r = await _sub.addWarpQuickStartNodes([
      for (final n in nodes)
        (
          baseTag: n.baseTag,
          uriFor: n.uriFor,
          detour: n.detour,
          handshake: n.handshake,
          inAuto: n.inAuto,
        ),
    ], folderId: folderId);
    return QuickAddResult(
        folderId: r.folderId, folderName: r.folderName, tags: r.tags);
  }
}
