import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';
import 'outbound_picker.dart';

/// Задача 783 — что задевает удаление Направления или группы из ссылок.
///
/// Первые три поля переходят на одну выбранную цель (правила, `route_final`,
/// DNS-серверы), остальные теряют ссылку (detour и позиции цепочек, члены
/// групп из ссылок, опции других Направлений).
class DeleteRefs {
  const DeleteRefs({
    this.rules = const [],
    this.routeFinal = false,
    this.dnsServers = const [],
    this.detoursAndChains = const [],
    this.groups = const [],
    this.directionOptions = const [],
  });

  final List<String> rules;
  final bool routeFinal;
  final List<String> dnsServers;
  final List<String> detoursAndChains;
  final List<String> groups;
  final List<String> directionOptions;

  /// Есть что переводить на цель замены — подтверждение показывает выбор.
  bool get hasSwitch => rules.isNotEmpty || routeFinal || dnsServers.isNotEmpty;

  bool get hasLoss =>
      detoursAndChains.isNotEmpty ||
      groups.isNotEmpty ||
      directionOptions.isNotEmpty;
}

/// Подтверждение удаления с выбором одной цели замены (задача 783).
///
/// Возвращает выбранную цель (по умолчанию [initial], vpn-1) на «Delete»,
/// null — на «Cancel» / закрытие. Выбор показывается, только когда есть что
/// переводить ([DeleteRefs.hasSwitch]); пункта «без цели» нет. Ссылок нет
/// совсем — одна строка «Nothing refers to it.».
///
/// [options] — цели замены (пикер цели правила, [OutboundPicker]) без
/// удаляемого тега и его `-auto`.
Future<String?> showDeleteRetargetDialog(
  BuildContext context, {
  required String title,
  required String lead,
  required DeleteRefs refs,
  required List<OutboundOption> options,
  String initial = 'vpn-1',
  String? confirmLabel,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => DeleteRetargetDialog(
        title: title,
        lead: lead,
        refs: refs,
        options: options,
        initial: initial,
        confirmLabel: confirmLabel,
      ),
    );

class DeleteRetargetDialog extends StatefulWidget {
  const DeleteRetargetDialog({
    super.key,
    required this.title,
    required this.lead,
    required this.refs,
    required this.options,
    this.initial = 'vpn-1',
    this.confirmLabel,
  });

  final String title;
  final String lead;
  final DeleteRefs refs;
  final List<OutboundOption> options;
  final String initial;

  /// Подпись действия; null — «Delete».
  final String? confirmLabel;

  @override
  State<DeleteRetargetDialog> createState() => _DeleteRetargetDialogState();
}

class _DeleteRetargetDialogState extends State<DeleteRetargetDialog> {
  late String _target = widget.initial;

  static String _names(List<String> l) => l.map((n) => '"$n"').join(', ');

  @override
  Widget build(BuildContext context) {
    final r = widget.refs;
    final theme = Theme.of(context);
    Widget line(String text) => Padding(
          padding: const EdgeInsets.only(left: 12, top: 4),
          child: Text(text),
        );
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(text, style: theme.textTheme.titleSmall),
        );
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.lead),
            if (!r.hasSwitch && !r.hasLoss)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(getLocalText.s("Nothing refers to it.")),
              ),
            if (r.hasSwitch) ...[
              heading(getLocalText.s("These will switch to the chosen target:")),
              if (r.rules.isNotEmpty)
                line(getLocalText.s("Rules: %s", _names(r.rules))),
              if (r.routeFinal) line(getLocalText.s("Default route")),
              if (r.dnsServers.isNotEmpty)
                line(getLocalText.s("DNS servers: %s", _names(r.dnsServers))),
              const SizedBox(height: 12),
              OutboundPicker(
                key: const ValueKey('delete-retarget-picker'),
                value: _target,
                options: widget.options,
                allowReject: false,
                dense: false,
                label: getLocalText.s("Switch to"),
                onChanged: (v) => setState(() => _target = v),
              ),
            ],
            if (r.hasLoss) ...[
              heading(getLocalText.s("These lose the link:")),
              if (r.detoursAndChains.isNotEmpty)
                line(getLocalText.s(
                    "Detour and chains: %s", _names(r.detoursAndChains))),
              if (r.groups.isNotEmpty)
                line(getLocalText.s("Groups: %s", _names(r.groups))),
              if (r.directionOptions.isNotEmpty)
                line(getLocalText.s(
                    "Direction options: %s", _names(r.directionOptions))),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(getLocalText.s("Cancel")),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _target),
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          child: Text(widget.confirmLabel ?? getLocalText.s("Delete")),
        ),
      ],
    );
  }
}
