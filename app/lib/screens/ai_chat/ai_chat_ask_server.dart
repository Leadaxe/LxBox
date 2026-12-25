import 'package:flutter/material.dart';

import '../../services/l10n/locale_controller.dart';

/// Вопрос под отказом по стране: спросить сервис [name] через сервер L×Box?
/// Причина и путь стоят выше, в том же блоке.
class AiAskServer extends StatelessWidget {
  const AiAskServer(
      {super.key, required this.name, required this.onYes, required this.onNo});

  final String name;

  /// `null` — идёт работа.
  final VoidCallback? onYes;
  final VoidCallback? onNo;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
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
      ]);
}
