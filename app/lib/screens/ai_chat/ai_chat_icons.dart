import 'package:flutter/material.dart';

import '../../services/ai_chat/chat_store.dart';
import '../../services/l10n/locale_controller.dart';

/// Значки, общие для верхней панели чата и его настроек.
IconData aiPermissionsIcon({required bool bypass}) =>
    bypass ? Icons.lock_open_outlined : Icons.lock_outlined;

String aiLevelLabel(AiLevel l) => switch (l) {
      AiLevel.low => getLocalText.s("Low"),
      AiLevel.medium => getLocalText.s("Medium"),
      AiLevel.high => getLocalText.s("High"),
    };

/// Уровень ума: голова и под ней одна, две или три точки.
class AiLevelIcon extends StatelessWidget {
  const AiLevelIcon(this.level, {super.key});

  final AiLevel level;

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ??
        Theme.of(context).colorScheme.onSurfaceVariant;
    return SizedBox.square(
      dimension: 24,
      child: Column(children: [
        Icon(Icons.psychology_outlined, size: 19, color: color),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (final l in AiLevel.values)
            Container(
              width: 4,
              height: 4,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: l.index <= level.index
                    ? color
                    : color.withValues(alpha: 0.25),
              ),
            ),
        ]),
      ]),
    );
  }
}
