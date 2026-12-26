import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/home_controller.dart';
import '../../services/diagnostics/dns_lookup.dart';
import '../../services/diagnostics/dns_message.dart';
import '../../services/diagnostics/dns_server_query.dart';
import '../../services/diagnostics/net_target.dart';
import '../../services/diagnostics/tool_runs.dart';
import '../../services/diagnostics/whois.dart';
import '../../services/format_utils.dart' show keepUnits;
import '../../services/l10n/locale_controller.dart';
import '../../widgets/blocks.dart';
import '../../widgets/safe_bottom.dart';
import 'tool_parts.dart';

/// Задача 822 — DNS и WHOIS: ответы трёх источников рядом и владелец.
class DnsTool extends StatefulWidget {
  const DnsTool({super.key, required this.homeController});

  final HomeController homeController;

  @override
  State<DnsTool> createState() => _DnsToolState();
}

class _DnsToolState extends State<DnsTool> {
  final _text = TextEditingController();
  final _server = TextEditingController(text: kDefaultDnsServer);
  String? _error;
  String? _serverError;
  DnsLookupResult? _dns;
  WhoisResult? _whois;
  bool _dnsRunning = false;
  bool _whoisRunning = false;
  int _run = 0;
  DnsSource? _open;

  void _onHome() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.homeController.addListener(_onHome);
  }

  @override
  void dispose() {
    widget.homeController.removeListener(_onHome);
    _text.dispose();
    _server.dispose();
    super.dispose();
  }

  void _reset() => setState(() {
        _run++;
        _dnsRunning = _whoisRunning = false;
        _dns = null;
        _whois = null;
        _error = _serverError = null;
        _open = null;
      });

  Future<void> _start() async {
    final target = NetTarget.parse(_text.text);
    final server = DnsServerAddress.parse(_server.text);
    if (target == null || server == null) {
      setState(() {
        _error = target == null
            ? getLocalText.s("Enter a site or an IP address")
            : null;
        _serverError = server == null
            ? getLocalText.s("https://…, tls://host, an IP or IP:port")
            : null;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    _reset();
    final run = _run;
    setState(() => _dnsRunning = _whoisRunning = true);
    unawaited(lookupWhois(target).then((w) {
      if (!mounted || run != _run) return;
      setState(() {
        _whois = w;
        _whoisRunning = false;
      });
    }));
    final d =
        await lookupDns(target, server: server, vpnUp: await toolsVpnUp());
    if (!mounted || run != _run) return;
    setState(() {
      _dns = d;
      _dnsRunning = false;
    });
  }

  static String _sourceName(DnsSource s) => switch (s) {
        DnsSource.system => getLocalText.s("Phone network, without VPN"),
        DnsSource.core => getLocalText.s("What apps get"),
        DnsSource.server => getLocalText.s("Chosen server"),
      };

  static String _signText(DnsSign s) => switch (s.code) {
        'private_address' => getLocalText.s(
            "%s is an address of a private network, a site cannot be there",
            s.address),
        'stub_address' =>
          getLocalText.s("%s is a stub, a site cannot be there", s.address),
        'wrong_certificate' => getLocalText.s(
            "%s answers with a certificate of another site", s.address),
        _ => getLocalText.s(
            "%s is given to apps by the core (FakeIP), this is not tampering",
            s.address),
      };

  Widget _verdict(DnsLookupResult d) => switch (d.verdict) {
        DnsVerdict.same =>
          ToolVerdict(getLocalText.s("The answers are the same"), BlockTone.ok),
        DnsVerdict.different => BlockTitle(getLocalText.s("The answers differ")),
        DnsVerdict.suspicious =>
          ToolVerdict(getLocalText.s("Looks like tampering"), BlockTone.error),
        DnsVerdict.incomplete =>
          BlockTitle(getLocalText.s("Nothing to compare")),
      };

  static String _outcome(DnsSourceAnswer a) => switch (a.outcome) {
        DnsOutcome.vpnOff => getLocalText.s("Start VPN to see it"),
        DnsOutcome.unsupported =>
          getLocalText.s("The core answers only for A, AAAA and HTTPS"),
        DnsOutcome.busy => getLocalText.s("Too many checks running, try again"),
        DnsOutcome.timeout => getLocalText.s("No answer in time"),
        // DoH без HTTP/2 принимают не все; у таких серверов есть и tls://.
        _ when a.error == 'HTTP 505' => getLocalText.s(
            "This server takes only HTTP/2. Try its name with tls://"),
        _ => a.error.isEmpty ? getLocalText.s("No answer") : a.error,
      };

  List<Widget> _source(DnsSourceAnswer a) {
    final ok = a.outcome == DnsOutcome.ok;
    final open = _open == a.source;
    final small = Theme.of(context).textTheme.bodySmall;
    final short = a.addresses.isNotEmpty
        ? a.addresses.join(', ')
        : a.records.isNotEmpty
            ? a.records.first.value
            : getLocalText.s("No records");
    return [
      BlockRow(
        title: _sourceName(a.source),
        subtitle: ok ? [short, ?a.server].join(' · ') : _outcome(a),
        onTap: ok ? () => setState(() => _open = open ? null : a.source) : null,
        trailing: ok
            ? Row(mainAxisSize: MainAxisSize.min, children: [
                if (a.elapsedMs case final ms?)
                  Text(keepUnits(getLocalText.s("%d ms", ms)), style: small),
                Icon(open ? Icons.expand_less : Icons.expand_more, size: 20),
              ])
            : null,
      ),
      if (open)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final r in a.records) _record(r),
            if (a.empty.isNotEmpty)
              Text(getLocalText.s("No records: %s", a.empty.join(', ')),
                  style: small),
            for (final f in a.failed) Text('${f.type}: ${f.error}', style: small),
            if (a.intercepted)
              Text(
                  getLocalText.s(
                      "With VPN on, the core takes over queries to port 53: the answer may be its own."),
                  style: small),
          ]),
        ),
    ];
  }

  Widget _record(DnsRecord r) {
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            [
              r.type,
              if (r.ttl case final ttl?) 'TTL $ttl', // l10n-exempt: DNS term
              if (r.name != _dns?.name) r.name,
            ].join(' · '),
            style: theme.bodySmall),
        SelectableText(r.value,
            style: theme.bodyMedium?.copyWith(fontFamily: 'monospace')),
      ]),
    );
  }

  static String _registryError(String error) => error == kWhoisNoServer
      ? getLocalText.s("This zone has no server that answers about names")
      : error.endsWith(kWhoisUnknownForm)
          ? getLocalText.s("%s answered in a form the app does not know",
              error.split(':').first)
          : error;

  List<Widget> _owner(WhoisResult w) {
    if (!w.ok) {
      return [
        BlockRow(title: getLocalText.s("No data from the registry"), subtitle: _registryError(w.error)),
      ];
    }
    if (w.registered == false) {
      return [
        BlockRow(
            title: w.target, subtitle: getLocalText.s("Not registered: nobody owns it")),
      ];
    }
    final rows = <(String, String?)>[
      if (w.kind == 'domain') ...[
        (getLocalText.s("Domain"), w.target),
        (getLocalText.s("Owner"), w.owner ?? getLocalText.s("The registry does not name it")),
        (getLocalText.s("Registrar"), w.registrar),
        (getLocalText.s("Created"), w.created),
        (getLocalText.s("Updated"), w.updated),
        (getLocalText.s("Expires"), w.expires),
        (
          getLocalText.s("Name servers"),
          w.nameServers.isEmpty ? null : w.nameServers.join(', ')
        ),
      ] else ...[
        (getLocalText.s("Owner"), w.owner),
        (getLocalText.s("Network"), w.network),
        (getLocalText.s("Range"), w.range),
        (getLocalText.s("Country"), w.country),
      ],
    ];
    return [
      for (final (name, value) in rows)
        if (value != null) BlockRow(title: name, subtitle: value),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = _dns;
    final w = _whois;
    final running = _dnsRunning || _whoisRunning;
    return ListView(
      padding: const EdgeInsets.only(bottom: 16).withSafeBottom(context),
      children: [
        const SizedBox(height: 8),
        Block(children: [
          ToolField(
            controller: _text,
            label: getLocalText.s("Site or IP"),
            hint: 'example.com', // l10n-exempt: sample address
            error: _error,
            onChanged: (_) => _reset(),
            onSubmitted: running ? null : _start,
          ),
          ToolField(
            controller: _server,
            label: getLocalText.s("DNS server to compare with"),
            error: _serverError,
            onChanged: (_) => _reset(),
            onSubmitted: running ? null : _start,
          ),
        ]),
        if (widget.homeController.state.tunnelUp) const PastVpnNote(),
        BlockMainButton(
          label: running ? getLocalText.s("Asking…") : getLocalText.s("Look up"),
          onPressed: running ? null : _start,
        ),
        if (d != null) ...[
          _verdict(d),
          if (d.verdict == DnsVerdict.different)
            BlockNote(getLocalText.s(
                "Usual for large sites: their addresses change. This is not a sign of tampering.")),
          for (final s in d.signs) BlockNote(_signText(s)),
          Block(children: [for (final a in d.answers) ..._source(a)]),
        ] else if (_dnsRunning)
          BlockTitle(getLocalText.s("Asking DNS…")),
        if (w != null || _whoisRunning) ...[
          BlockTitle(getLocalText.s("Who owns it")),
          Block(children: [
            if (w == null)
              BlockRow(
                  title: getLocalText.s("Asking the registry…"),
                  trailing: const ToolSpinner())
            else
              ..._owner(w),
          ]),
          if (w != null && w.server.isNotEmpty) ...[
            const SizedBox(height: 8),
            BlockNote(getLocalText.s("Answered by %s.", w.server)),
          ],
        ],
      ],
    );
  }
}
