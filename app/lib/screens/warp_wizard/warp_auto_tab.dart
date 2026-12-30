import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../services/l10n/locale_controller.dart';
import '../../services/url_launcher.dart';
import '../../services/warp/quick_start.dart';
import '../../services/warp/warp_reg_diagnostics.dart';
import '../../widgets/safe_bottom.dart';

/// Cloudflare's terms page for WARP (spec 015-WARP quick start: the terms
/// line on both tabs of the wizard).
const String kWarpTermsUrl = 'https://www.cloudflare.com/application/terms/';

/// `By using WARP you agree to the Cloudflare terms.` (one line) with
/// the tappable link. Shared by the `Auto` and `Manual` tabs.
class WarpTermsLine extends StatefulWidget {
  const WarpTermsLine({super.key});

  @override
  State<WarpTermsLine> createState() => _WarpTermsLineState();
}

class _WarpTermsLineState extends State<WarpTermsLine> {
  final _tap = TapGestureRecognizer();

  @override
  void initState() {
    super.initState();
    _tap.onTap = () => UrlLauncher.open(kWarpTermsUrl);
  }

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: cs.onSurfaceVariant);
    final link = getLocalText.s("Cloudflare terms");
    final full = getLocalText.s("By using WARP you agree to the %s.", link);
    final at = full.indexOf(link);
    final spans = at < 0
        ? [TextSpan(text: full)]
        : [
            TextSpan(text: full.substring(0, at)),
            TextSpan(
              text: link,
              recognizer: _tap,
              style: TextStyle(
                color: cs.primary,
                decoration: TextDecoration.underline,
              ),
            ),
            TextSpan(text: full.substring(at + link.length)),
          ];
    // Always one line: a long translation shrinks instead of wrapping.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text.rich(
        TextSpan(style: base, children: spans),
        maxLines: 1,
        softWrap: false,
        textAlign: TextAlign.center,
      ),
    );
  }
}

/// The header of both wizard tabs: the Cloudflare cloud over the full content
/// width, the title, the tab's [description] and the terms line.
class WarpHeader extends StatelessWidget {
  const WarpHeader({super.key, required this.description});

  final String description;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Image.asset('assets/icons/cloudflare.png', fit: BoxFit.contain),
        const SizedBox(height: 16),
        Text(
          // l10n-exempt: brand name heading
          'Cloudflare WARP',
          textAlign: TextAlign.center,
          style: tt.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(
          description,
          textAlign: TextAlign.center,
          style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        const WarpTermsLine(),
      ],
    );
  }
}

/// The `Auto` tab of the "Get WARP" wizard: renders [WarpQuickStart] state.
/// Actions belong to the wizard: [onStart] (`Get WARP`), [onRetry]
/// (`Try again` — null transport = the whole flow), [onConnect], [onOk].
class WarpAutoTab extends StatelessWidget {
  const WarpAutoTab({
    super.key,
    required this.quick,
    required this.onStart,
    required this.onRetry,
    required this.onOk,
    this.onConnect,
    this.saving = false,
  });

  final WarpQuickStart quick;
  final VoidCallback onStart;
  final void Function(QuickTransport? t) onRetry;
  final VoidCallback onOk;

  /// null — no `Connect` button.
  final VoidCallback? onConnect;

  /// The config is being rebuilt after nodes were added: `Connect` waits.
  final bool saving;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: quick,
      builder: (context, _) => _build(context, quick.state),
    );
  }

  static String stepLabel(QuickStepId id) => switch (id) {
        QuickStepId.registerWireguard =>
          getLocalText.s("Registering WireGuard account"),
        QuickStepId.registerMasque =>
          getLocalText.s("Registering MASQUE account"),
        QuickStepId.testCandidates => getLocalText.s("Testing candidates"),
        QuickStepId.testNat64 => getLocalText.s("Testing NAT64 gateways"),
        QuickStepId.addServers => getLocalText.s("Adding servers"),
      };

  static String outcomeTitle(QuickOutcomeKind k) => switch (k) {
        QuickOutcomeKind.ready => getLocalText.s("Ready"),
        QuickOutcomeKind.partlyReady => getLocalText.s("Partly ready"),
        QuickOutcomeKind.noWorkingServer =>
          getLocalText.s("Not ready: no working WARP server on this network"),
        QuickOutcomeKind.couldNotRegister =>
          getLocalText.s("Not ready: couldn't register with Cloudflare"),
        QuickOutcomeKind.vpnRunning =>
          getLocalText.s("Not ready: turn the VPN off to test servers"),
        QuickOutcomeKind.otherVpn => getLocalText.s(
            "Not ready: another VPN is using this phone's network. Turn it off, then try again."),
        QuickOutcomeKind.failed => getLocalText.s("Not ready"),
      };

  /// The transport's line: [QuickTransportState.summary] in the app's language.
  static String summary(QuickTransportState t) {
    final kept = t.kept;
    final said = kept == null
        ? getLocalText.s("none of %d answered", t.results.length)
        : [
            getLocalText.s(
                "#%1\$d answered (%2\$d ms)", kept.spec.index, kept.delayMs),
            if (t.silent.isNotEmpty) getLocalText.s("%s silent", t.silent),
            if (t.failed.isNotEmpty) getLocalText.s("%s failed", t.failed),
          ].join(', ');
    return '${t.transport.label}: $said';
  }

  static String nat64Miss(QuickNat64Miss m) => switch (m) {
        QuickNat64Miss.noAccount =>
          getLocalText.s("there is no account for it."),
        QuickNat64Miss.noBridge =>
          getLocalText.s("no WARP server works on this network."),
        QuickNat64Miss.silent => getLocalText.s("no NAT64 gateway answered."),
        QuickNat64Miss.sameCountry => getLocalText.s(
            "the gateways answered, but the country did not change."),
        QuickNat64Miss.noHelper => getLocalText.s(
            "it connects through a NAT64 server, and none works."),
        QuickNat64Miss.interrupted =>
          getLocalText.s("the server test was interrupted."),
      };

  /// Every host failed at the TLS stage, split round included (helper a).
  static bool _blockedOnNetwork(WarpRegAttempt? a) =>
      a != null &&
      !a.ok &&
      a.attempts.isNotEmpty &&
      a.attempts.every((h) => h.failedAtTls);

  Widget _build(BuildContext context, QuickStartState s) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final idle = !s.running && s.outcome == null;
    final muted = tt.bodySmall?.copyWith(color: cs.onSurfaceVariant);

    final children = <Widget>[];

    if (idle) {
      children.addAll([
        WarpHeader(
          description: getLocalText.s("Registers this device with Cloudflare, tests WARP servers on this network and adds the ones that answer."),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: onStart,
          icon: const Icon(Icons.bolt),
          label: Text(getLocalText.s("Get WARP")),
        ),
      ]);
    } else {
      // The header gives its place to the steps; the terms line stays on top.
      children.addAll(const [WarpTermsLine(), SizedBox(height: 20)]);
      for (final id in QuickStepId.values) {
        children.add(_stepTile(context, s.steps[id]!, muted));
      }
      final lines = [
        for (final t in QuickTransport.values)
          if (s.transports[t]!.results.isNotEmpty) summary(s.transports[t]!)
      ];
      if (lines.isNotEmpty) {
        children.add(const SizedBox(height: 12));
        for (final l in lines) {
          children.add(Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(l, style: tt.bodyMedium),
          ));
        }
      }
      if (s.outcome != null) {
        children.addAll(_outcome(context, s, muted));
      }
    }

    return SingleChildScrollView(
      padding:
          const EdgeInsets.fromLTRB(16, 24, 16, 32).withSafeBottom(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _stepTile(BuildContext context, QuickStep st, TextStyle? muted) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final Widget icon = switch (st.state) {
      QuickStepState.running => const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      QuickStepState.done =>
        Icon(Icons.check_circle, size: 20, color: cs.primary),
      QuickStepState.failed => Icon(Icons.error, size: 20, color: cs.error),
      QuickStepState.skipped =>
        Icon(Icons.remove_circle_outline, size: 20, color: cs.outline),
      QuickStepState.pending =>
        Icon(Icons.radio_button_unchecked, size: 20, color: cs.outline),
    };
    final label = st.fromCache
        ? getLocalText.s("%s (saved account)", stepLabel(st.id))
        : stepLabel(st.id);
    final sub = <Widget>[
      if (st.bypassed && st.state == QuickStepState.done)
        Text(getLocalText.s("Bypassed a network restriction."), style: muted),
      if (st.state == QuickStepState.failed) ...[
        if (st.error.isNotEmpty) Text(st.error, style: muted),
        for (final l in st.diagnostics?.userLines() ?? const <String>[])
          Text(l, style: muted),
        if (_blockedOnNetwork(st.diagnostics))
          Text(
              getLocalText.s("Registration is blocked on this network. WARP itself may still work — add a WARP server from another device."),
              style: muted),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 24, child: Center(child: icon)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: st.state == QuickStepState.running
                      ? tt.bodyLarge?.copyWith(fontWeight: FontWeight.w600)
                      : tt.bodyLarge,
                ),
                ...sub.map((w) => Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: w,
                    )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _outcome(
      BuildContext context, QuickStartState s, TextStyle? muted) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final k = s.outcome!;
    final ready = k == QuickOutcomeKind.ready;
    final out = <Widget>[
      const SizedBox(height: 20),
      Text(
        outcomeTitle(k),
        style: tt.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: ready || k == QuickOutcomeKind.partlyReady
              ? cs.primary
              : cs.error,
        ),
      ),
    ];
    for (final t in QuickTransport.values) {
      final ts = s.transports[t]!;
      final kept = ts.kept;
      if (ts.keptTag != null && kept != null) {
        out.add(Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
              getLocalText.s("%s: %d ms", ts.keptTag!, kept.delayMs),
              style: tt.bodyMedium),
        ));
      }
    }
    for (final r in s.nat64) {
      final added = r.tag != null && r.trace != null;
      if (!added && r.miss == null) continue;
      out.add(Padding(
        padding: const EdgeInsets.only(top: 4),
        child: added
            ? Text(getLocalText.s("%s: %d ms", r.tag!, r.trace!.delayMs),
                style: tt.bodyMedium)
            : Text(
                getLocalText.s("%1\$s not added: %2\$s", r.server.tag(),
                    nat64Miss(r.miss!)),
                style: muted),
      ));
    }
    if (k == QuickOutcomeKind.noWorkingServer) {
      out.add(Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
            getLocalText.s("Try another network, or add your own servers."),
            style: muted),
      ));
    }
    out.add(const SizedBox(height: 20));
    if (ready && onConnect != null) {
      out.add(FilledButton.icon(
        onPressed: saving ? null : onConnect,
        icon: const Icon(Icons.power_settings_new),
        label: Text(getLocalText.s("Connect")),
      ));
      out.add(const SizedBox(height: 8));
    }
    final retry = s.retryable;
    if (retry.isNotEmpty) {
      if (retry.length == QuickTransport.values.length) {
        out.add(OutlinedButton.icon(
          onPressed: () => onRetry(null),
          icon: const Icon(Icons.refresh),
          label: Text(getLocalText.s("Try again")),
        ));
        out.add(const SizedBox(height: 8));
      } else {
        for (final t in retry) {
          out.add(OutlinedButton.icon(
            onPressed: () => onRetry(t),
            icon: const Icon(Icons.refresh),
            label: Text(getLocalText.s("Try again (%s)", t.label)),
          ));
          out.add(const SizedBox(height: 8));
        }
      }
    }
    out.add(ready
        ? OutlinedButton(
            onPressed: saving ? null : onOk,
            child: Text(getLocalText.s("OK")))
        : FilledButton.tonal(
            onPressed: saving ? null : onOk,
            child: Text(getLocalText.s("OK"))));
    return out;
  }
}
