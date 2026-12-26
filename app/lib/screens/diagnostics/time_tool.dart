import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/diagnostics/exact_time.dart';
import '../../services/format_utils.dart' show formatTime;
import '../../services/l10n/locale_controller.dart';
import '../../widgets/blocks.dart';
import '../../widgets/safe_bottom.dart';
import 'tool_parts.dart';

/// Задача 822 — точное время: насколько спешат или отстают часы телефона.
class TimeTool extends StatefulWidget {
  const TimeTool({super.key, this.check = checkExactTime});

  final Future<ExactTimeResult> Function() check;

  @override
  State<TimeTool> createState() => _TimeToolState();
}

class _TimeToolState extends State<TimeTool> {
  ExactTimeResult? _result;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    if (_running) return;
    setState(() => _running = true);
    final r = await widget.check();
    if (!mounted) return;
    setState(() {
      _result = r;
      _running = false;
    });
  }

  /// Меньше секунды — часы верны.
  static String _offsetText(Duration d) {
    final ms = d.inMilliseconds.abs();
    if (ms < 1000) return getLocalText.s("under a second");
    final s = (ms / 1000).round();
    final text = s < 60
        ? getLocalText.s("%d s", s)
        : s < 3600
            ? getLocalText.s("%d min %d s", s ~/ 60, s % 60)
            : getLocalText.s("%d h %d min", s ~/ 3600, s % 3600 ~/ 60);
    return d.isNegative
        ? getLocalText.s("behind by %s", text)
        : getLocalText.s("ahead by %s", text);
  }

  static String _zone(DateTime local) {
    final o = local.timeZoneOffset;
    final m = o.inMinutes.abs();
    final rest = m % 60 == 0 ? '' : ':${'${m % 60}'.padLeft(2, '0')}';
    return 'UTC${o.isNegative ? '-' : '+'}${m ~/ 60}$rest'; // l10n-exempt: unit
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    final local = r?.deviceTime.toLocal();
    final offset = r?.offset;
    return ListView(
      padding: const EdgeInsets.only(bottom: 16).withSafeBottom(context),
      children: [
        if (r == null)
          BlockTitle(getLocalText.s("Asking for the exact time…"))
        else if (offset == null)
          ToolVerdict(getLocalText.s("Could not get the exact time"),
              BlockTone.warning)
        else if (r.withinLimit == false)
          ToolVerdict(getLocalText.s("The clock is wrong"), BlockTone.error)
        else
          ToolVerdict(getLocalText.s("The clock is right"), BlockTone.ok),
        Block(children: [
          BlockValueRow(
            title: getLocalText.s("On the phone"),
            value: local == null ? '…' : '${formatTime(local)} · ${_zone(local)}',
          ),
          BlockValueRow(
            title: getLocalText.s("Exact time"),
            value: r == null
                ? '…'
                : r.exactTime == null
                    ? '—'
                    : formatTime(r.exactTime!.toLocal()),
            subtitle: r == null
                ? null
                : r.source == null
                    ? r.error
                    : r.source == ExactTimeSource.https
                        ? getLocalText.s(
                            "From the site %s, accurate to a second", r.server)
                        : getLocalText.s("From %s", r.server),
          ),
          if (offset != null)
            BlockValueRow(
              title: getLocalText.s("Difference"),
              value: _offsetText(offset),
              subtitle: r!.withinLimit == false
                  ? getLocalText.s(
                      "Some servers will not connect: Shadowsocks 2022 allows 30 s. Turn on automatic date and time in Android Settings → System → Date & time.")
                  : null,
            ),
        ]),
        BlockMainButton(
          label: _running
              ? getLocalText.s("Checking…")
              : getLocalText.s("Check again"),
          onPressed: _running ? null : _run,
        ),
        const SizedBox(height: 12),
        BlockNote(getLocalText.s(
            "The time is asked from time.cloudflare.com, time.google.com and pool.ntp.org; if they are silent, from the sites of Cloudflare, Google and Yandex.")),
      ],
    );
  }
}
