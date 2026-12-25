import 'package:flutter/material.dart';

import '../../services/l10n/locale_controller.dart';

/// Сервис [name] отказал по стране: спросить его через сервер L×Box?
class AiAskServer extends StatelessWidget {
  const AiAskServer(
      {super.key, required this.name, required this.onYes, required this.onNo});

  final String name;

  /// `null` — идёт работа.
  final VoidCallback? onYes;
  final VoidCallback? onNo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.public_off, size: 22, color: cs.onSurface),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(getLocalText.s("%s does not answer from this country", name),
                style: const TextStyle(fontWeight: FontWeight.w500)),
            const SizedBox(height: 4),
            Text(getLocalText.s(
                "Requests can be sent through the L×Box server. Your key will pass through it.")),
            const SizedBox(height: 10),
            Wrap(spacing: 10, runSpacing: 4, children: [
              FilledButton(
                onPressed: onYes,
                child: Text(getLocalText.s("Through the L×Box server")),
              ),
              TextButton(
                onPressed: onNo,
                child: Text(getLocalText.s("Not now")),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}
