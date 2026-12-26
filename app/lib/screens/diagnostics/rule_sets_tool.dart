import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/home_controller.dart';
import '../../services/diagnostics/net_target.dart';
import '../../services/diagnostics/rule_set_search.dart';
import '../../services/diagnostics/tool_runs.dart';
import '../../services/l10n/locale_controller.dart';
import '../../widgets/blocks.dart';
import '../../widgets/safe_bottom.dart';
import 'tool_parts.dart';

/// Задача 822 — в каком наборе правил лежит сайт или IP. «Есть в наборе», а не
/// «сработает»: порядок правил знает проверка адреса.
class RuleSetsTool extends StatefulWidget {
  const RuleSetsTool({super.key, required this.homeController});

  final HomeController homeController;

  @override
  State<RuleSetsTool> createState() => _RuleSetsToolState();
}

class _RuleSetsToolState extends State<RuleSetsTool> {
  final _text = TextEditingController();
  Map<String, String> _names = const {};
  RuleSetSearchResult? _result;
  String? _error;
  bool _running = false;

  /// Номер поиска: ответ прежнего не показывается.
  int _run = 0;

  @override
  void initState() {
    super.initState();
    unawaited(loadDirectionNames().then((n) {
      if (mounted) setState(() => _names = n);
    }));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _reset() => setState(() {
        _run++;
        _running = false;
        _result = null;
        _error = null;
      });

  Future<void> _search() async {
    final target = NetTarget.parse(_text.text);
    if (target == null) {
      setState(() => _error = getLocalText.s("Enter a site or an IP address"));
      return;
    }
    FocusScope.of(context).unfocus();
    final run = ++_run;
    setState(() {
      _running = true;
      _result = null;
      _error = null;
    });
    RuleSetSearchResult? r;
    String? error;
    try {
      r = await findRuleSets(
          target, toolsConfig(widget.homeController.state.configRaw));
    } catch (e) {
      error = '$e';
    }
    if (!mounted || run != _run) return;
    setState(() {
      _running = false;
      _result = r;
      _error = error;
    });
  }

  String _owner(RuleSetOwner o) {
    final to = o.action == 'reject'
        ? getLocalText.s("blocked")
        : o.direction == null
            ? null
            : _names[o.direction] ?? o.direction!;
    // Место правила в конфиге ядра — для Debug API, человеку оно ничего не говорит.
    final name = unnamedRuleRe.hasMatch(o.name)
        ? getLocalText.s("Rule without a name")
        : o.name;
    return [
      to == null ? name : '$name → $to',
      if (!o.enabled) getLocalText.s("rule is off"),
    ].join(' · ');
  }

  Widget _match(RuleSetHit m, NetTarget target) => BlockRow(
        title: m.set.name,
        subtitle: [
          if (m.ip != null && !target.isIp)
            getLocalText.s("By the address %s", m.ip!)
          else
            target.isIp
                ? getLocalText.s("The address is in the set")
                : getLocalText.s("The name is in the set"),
          if (m.conditional)
            getLocalText.s(
                "The set also asks for something else: a port, an app or a network"),
          if (m.set.rules.isEmpty)
            getLocalText.s("No rule uses it")
          else
            ...m.set.rules.map(_owner),
        ].join('\n'),
        trailing: m.conditional
            ? ToneText(getLocalText.s("Partly"), BlockTone.warning)
            : ToneText(getLocalText.s("In the set"), BlockTone.ok),
      );

  static String _reason(RuleSetSkipReason r) => switch (r) {
        RuleSetSkipReason.notDownloaded => getLocalText.s("Not downloaded"),
        RuleSetSkipReason.unreadable =>
          getLocalText.s("The file cannot be read"),
        RuleSetSkipReason.tooLarge =>
          getLocalText.s("Too large, not checked in full"),
      };

  @override
  Widget build(BuildContext context) {
    final r = _result;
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
            onSubmitted: _running ? null : _search,
          ),
        ]),
        BlockMainButton(
          label: _running ? getLocalText.s("Searching…") : getLocalText.s("Find"),
          onPressed: _running ? null : _search,
        ),
        if (r != null) ...[
          BlockTitle(r.matches.isEmpty
              ? getLocalText.s("In none of the sets")
              : getLocalText.s("Found in sets: %d", r.matches.length)),
          if (r.matches.isNotEmpty)
            Block(children: [for (final m in r.matches) _match(m, r.target)]),
          const SizedBox(height: 8),
          BlockNote([
            getLocalText.s("Sets checked: %d.", r.checked),
            if (r.dnsError.isNotEmpty)
              getLocalText.s(
                  "DNS did not answer: only the name was checked, not its addresses."),
          ].join(' ')),
          if (r.skipped.isNotEmpty) ...[
            BlockTitle(getLocalText.s("Not checked")),
            Block(children: [
              for (final s in r.skipped)
                BlockRow(title: s.set.name, subtitle: _reason(s.reason)),
            ]),
          ],
        ],
      ],
    );
  }
}
