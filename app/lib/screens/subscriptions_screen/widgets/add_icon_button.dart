import 'package:flutter/material.dart';

import '../../../widgets/key_focus_style.dart';

/// §074 — custom «+» button с поддержкой onTap + onLongPress (без
/// встроенного Tooltip widget'а, который перехватывал бы long-press).
/// Визуально match'ит `IconButton.filled` — primary background, circle,
/// 40dp tap-target.
class AddIconButton extends StatefulWidget {
  const AddIconButton({
    super.key,
    required this.busy,
    required this.onTap,
    required this.onLongPress,
  });

  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  State<AddIconButton> createState() => _AddIconButtonState();
}

class _AddIconButtonState extends State<AddIconButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final busy = widget.busy;
    return Material(
      color: busy ? cs.surfaceContainerHighest : cs.primary,
      // Задача 372 — рамка с пульта: тема кнопок сюда не доходит.
      shape: CircleBorder(
        side: _focused && KeyFocusMode.I.value
            ? keyFocusRing(cs)
            : BorderSide.none,
      ),
      child: InkWell(
        customBorder: const CircleBorder(),
        onFocusChange: (v) => setState(() => _focused = v),
        onTap: busy ? null : widget.onTap,
        onLongPress: busy ? null : widget.onLongPress,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: Icon(
              Icons.add,
              size: 20,
              color: busy ? cs.onSurfaceVariant : cs.onPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
