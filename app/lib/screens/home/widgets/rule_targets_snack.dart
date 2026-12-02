import 'package:flutter/material.dart';

import '../../../services/builder/build_config.dart'
    show
        CapturedTarget,
        DroppedDnsDetour,
        DroppedRuleTarget,
        ruleTargetMissingWarning,
        ruleTargetNotRootWarning;
import '../../../services/l10n/locale_controller.dart';
import '../../subscription_detail_screen/widgets/node_warnings_sheet.dart'
    show showNodeWarningsSheet;

/// Всплывашка на Home об итоге одной сборки: правила, снятые из-за цели,
/// которой нет в конфиге, DNS-серверы, выпавшие из-за `detour`, которого
/// нет, и `route_final`, переключённый на vpn-1. Снятые правила — записи
/// `rule_target_missing` реестра: «Show» открывает их шторку.
///
/// Всплывашка показывает ТОЛЬКО результат своей сборки:
/// - `persist: false` — у SnackBar с action Flutter по умолчанию отключает
///   таймаут, и прежняя всплывашка висела бы перед очередью новых до ручного
///   закрытия (в том числе после смены воркспейса — ScaffoldMessenger общий
///   на приложение);
/// - показ новой закрывает прежнюю, если та на экране;
/// - [dismiss] закрывает текущую (Home зовёт его при уходе со сцены, в том
///   числе при смене воркспейса).
class RuleTargetsSnack {
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _current;
  bool _visible = false;

  /// Строки всплывашки; пусто — показывать нечего.
  static List<String> lines({
    required List<DroppedRuleTarget> rules,
    required List<DroppedDnsDetour> dns,
    required String? missingFinal,
    List<CapturedTarget> captured = const [],
  }) =>
      [
        if (rules.length == 1)
          getLocalText.s(
              "Rule \"%s\" was left out: its target \"%s\" does not exist.",
              rules.first.rule,
              rules.first.target)
        else if (rules.length > 1)
          getLocalText.plural(
              "%d rules were left out: their targets do not exist.",
              rules.length),
        if (dns.length == 1)
          getLocalText.s(
              "DNS server \"%s\" was left out: its detour \"%s\" does not exist.",
              dns.first.server,
              dns.first.detour)
        else if (dns.length > 1)
          getLocalText.plural(
              "%d DNS servers were left out: their detours do not exist.",
              dns.length),
        if (missingFinal != null)
          getLocalText.s(
              "Default route \"%s\" does not exist — traffic goes to vpn-1.",
              missingFinal),
        // Задача 790 — тег сервера забрал узел подписки или папки: правило
        // или DNS-сервер сняты (узлы подписок под запретом).
        for (final c in captured)
          c.dns
              ? getLocalText.s(
                  "DNS server \"%1\$s\" was left out: its detour \"%2\$s\" is a node of \"%3\$s\", not your server. The server may have been renamed.",
                  c.owner,
                  c.target,
                  c.source)
              : getLocalText.s(
                  "Rule \"%1\$s\" was left out: its target \"%2\$s\" is a node of \"%3\$s\", not your server. The server may have been renamed.",
                  c.owner,
                  c.target,
                  c.source),
      ];

  /// Показать итог сборки. Пустой итог закрывает прежнюю всплывашку и
  /// ничего не показывает.
  void show(
    BuildContext context, {
    required List<DroppedRuleTarget> rules,
    required List<DroppedDnsDetour> dns,
    required String? missingFinal,
    List<CapturedTarget> captured = const [],
  }) {
    dismiss();
    final text = lines(
        rules: rules, dns: dns, missingFinal: missingFinal, captured: captured);
    if (text.isEmpty) return;
    // Снимок итога этой сборки: шторка «Show» не читает чужой результат.
    final warnings = [
      for (final d in rules) ruleTargetMissingWarning(d),
      for (final c in captured) ruleTargetNotRootWarning(c),
    ];
    late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
        controller;
    controller = ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      key: const ValueKey('rule-targets-snack'),
      content: Text(text.join('\n')),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 6),
      persist: false,
      onVisible: () {
        if (identical(_current, controller)) _visible = true;
      },
      action: warnings.isEmpty
          ? null
          : SnackBarAction(
              label: getLocalText.s("Show"),
              onPressed: () {
                if (!context.mounted) return;
                showNodeWarningsSheet(context, warnings,
                    sourceLabel: getLocalText.s("Rules"));
              },
            ),
    ));
    _current = controller;
    _visible = false;
    controller.closed.whenComplete(() {
      if (identical(_current, controller)) {
        _current = null;
        _visible = false;
      }
    });
  }

  /// Закрыть текущую всплывашку, если она на экране. Стоящая в очереди
  /// уходит сама по таймауту (`persist: false`).
  void dismiss() {
    final c = _current;
    if (c != null && _visible) c.close();
    _current = null;
    _visible = false;
  }
}
