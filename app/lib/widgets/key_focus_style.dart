import 'package:flutter/material.dart';

/// Задача 372 — приложением сейчас управляют с клавиш (пульт TV, клавиатура).
/// На касании — `false`.
class KeyFocusMode extends ValueNotifier<bool> {
  KeyFocusMode._() : super(_now()) {
    FocusManager.instance.addHighlightModeListener((_) => value = _now());
  }

  static final I = KeyFocusMode._();

  static bool _now() =>
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
}

const double _ringWidth = 3;

/// Рамка для своей круглой кнопки на `InkWell` (с долгим нажатием): тема
/// кнопок до неё не доходит.
class KeyFocusCircle extends StatefulWidget {
  const KeyFocusCircle({super.key, this.filled = false, required this.child});

  /// Кнопка с заливкой: рамка снаружи, на заливке её не видно.
  final bool filled;
  final Widget child;

  @override
  State<KeyFocusCircle> createState() => _KeyFocusCircleState();
}

class _KeyFocusCircleState extends State<KeyFocusCircle> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (v) => setState(() => _focused = v),
        child: ValueListenableBuilder(
          valueListenable: KeyFocusMode.I,
          builder: (context, keys, child) => DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: ShapeDecoration(
              shape: CircleBorder(
                side: _focused && keys
                    ? BorderSide(
                        color: Theme.of(context).colorScheme.onSurface,
                        width: _ringWidth,
                        strokeAlign: widget.filled
                            ? BorderSide.strokeAlignOutside
                            : BorderSide.strokeAlignInside,
                      )
                    : BorderSide.none,
              ),
            ),
            child: child,
          ),
          child: widget.child,
        ),
      );
}

/// Рамка вокруг кнопки и переключателя в фокусе: обычное лёгкое затемнение с
/// дивана не видно. Ставится только при [KeyFocusMode], на касании тема
/// прежняя.
ThemeData withKeyFocusRing(ThemeData theme) {
  if (!KeyFocusMode.I.value) return theme;
  WidgetStateProperty<T?> focused<T>(T value) =>
      WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused) ? value : null);
  // На заливке рамку не видно — она снаружи.
  final outside = ButtonStyle(
      side: focused(BorderSide(
          color: theme.colorScheme.onSurface,
          width: _ringWidth,
          strokeAlign: BorderSide.strokeAlignOutside)));
  // Кнопка-значок своей заливки не имеет и стоит вплотную к краям панели и
  // строки: рамка внутри, снаружи её обрезает.
  final inside = ButtonStyle(
      side: focused(BorderSide(
          color: theme.colorScheme.onSurface, width: _ringWidth)));
  return theme.copyWith(
    filledButtonTheme: FilledButtonThemeData(style: outside),
    outlinedButtonTheme: OutlinedButtonThemeData(style: inside),
    textButtonTheme: TextButtonThemeData(style: inside),
    iconButtonTheme: IconButtonThemeData(style: inside),
    switchTheme: theme.switchTheme.copyWith(
      trackOutlineColor: focused(theme.colorScheme.onSurface),
      trackOutlineWidth: focused(_ringWidth),
    ),
  );
}
