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

/// Рамка вокруг кнопки в фокусе: обычное лёгкое затемнение с дивана не видно.
/// Ставится только при [KeyFocusMode], на касании тема прежняя.
ThemeData withKeyFocusRing(ThemeData theme) {
  if (!KeyFocusMode.I.value) return theme;
  final ring = ButtonStyle(
    side: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.focused)
            ? BorderSide(
                color: theme.colorScheme.onSurface,
                width: 3,
                strokeAlign: BorderSide.strokeAlignOutside,
              )
            : null),
  );
  return theme.copyWith(
    filledButtonTheme: FilledButtonThemeData(style: ring),
    outlinedButtonTheme: OutlinedButtonThemeData(style: ring),
    textButtonTheme: TextButtonThemeData(style: ring),
    iconButtonTheme: IconButtonThemeData(style: ring),
  );
}
