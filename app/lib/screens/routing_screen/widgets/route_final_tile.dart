import 'package:flutter/material.dart';

import '../routing_screen_helpers.dart';
import '../../../config/consts.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../widgets/outbound_picker.dart';

/// ListTile с полем выбора "Default traffic" (route.final) в хвосте таба Rules
/// (§676; до того жил на Directions).
class RouteFinalTile extends StatelessWidget {
  const RouteFinalTile({
    super.key,
    required this.options,
    required this.routeFinal,
    required this.onChanged,
  });

  final List<RoutingOutboundOption> options;
  final String routeFinal;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    // Литерал из бэкапа показываем тем, куда его ведёт сборка.
    final shown = kRouteFinalLiterals[routeFinal] ?? routeFinal;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      title: Text(getLocalText.s("Default traffic (no rule matched)")),
      subtitle: Text(
        getLocalText.s("Fallback for unmatched traffic (route.final)"),
        style: const TextStyle(fontSize: 12),
      ),
      trailing: SizedBox(
        width: 120,
        child: OutboundPicker(
          value: shown,
          options: [
            for (final o in options)
              OutboundOption(value: o.tag, label: o.label, danger: o.danger),
          ],
          allowReject: false,
          width: 120,
          onChanged: onChanged,
        ),
      ),
    );
  }
}
