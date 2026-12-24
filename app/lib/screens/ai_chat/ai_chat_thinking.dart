import 'package:flutter/material.dart';

/// Помощник думает: три точки загораются по очереди, рядом — чем он занят,
/// если сервер это сообщил.
class AiChatThinking extends StatefulWidget {
  const AiChatThinking({super.key, this.status});

  final String? status;

  @override
  State<AiChatThinking> createState() => _AiChatThinkingState();
}

class _AiChatThinkingState extends State<AiChatThinking>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1200))
    ..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = widget.status;
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Row(children: [
        AnimatedBuilder(
          animation: _c,
          builder: (_, _) => Row(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < 3; i++)
              Container(
                width: 8,
                height: 8,
                margin: const EdgeInsetsDirectional.only(end: 5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color:
                      theme.colorScheme.primary.withValues(alpha: _light(i)),
                ),
              ),
          ]),
        ),
        if (status != null) ...[
          const SizedBox(width: 6),
          Expanded(
            child: Text(status,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
        ],
      ]),
    );
  }

  /// Яркость точки [i]: вспышка на своей трети круга, дальше тускнеет.
  double _light(int i) {
    final t = (_c.value - i / 3) % 1.0;
    return 1 - 0.75 * t;
  }
}
