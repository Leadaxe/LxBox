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

/// Рамка для того, до чего тема кнопок не доходит: своей круглой кнопки на
/// `InkWell` (с долгим нажатием), поля с выпадающим списком.
class KeyFocusFrame extends StatefulWidget {
  const KeyFocusFrame({
    super.key,
    this.filled = false,
    this.shape = const CircleBorder(),
    required this.child,
  });

  /// Кнопка с заливкой: рамка снаружи, на заливке её не видно.
  final bool filled;
  final OutlinedBorder shape;
  final Widget child;

  @override
  State<KeyFocusFrame> createState() => _KeyFocusFrameState();
}

class _KeyFocusFrameState extends State<KeyFocusFrame> {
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
              shape: widget.shape.copyWith(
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

/// Задача 372 — фокус ждёт на месте кнопки, пока она недоступна из-за своего же
/// действия (Start: подключение, системный запрос VPN), и возвращается в неё.
/// Иначе Flutter забирает фокус у недоступной кнопки, и следующее нажатие
/// пульта приходилось на кнопку меню.
///
/// Только при [KeyFocusMode]. Человек ушёл стрелкой, в меню или на другой
/// экран — фокус остаётся у него: ждёт узел [_hold], а его фокуса уже нет.
class KeyFocusReturn extends StatefulWidget {
  const KeyFocusReturn({super.key, required this.enabled, required this.builder});

  /// Доступна ли кнопка сейчас.
  final bool enabled;

  /// Строит кнопку с этим фокусным узлом.
  final Widget Function(BuildContext context, FocusNode node) builder;

  @override
  State<KeyFocusReturn> createState() => _KeyFocusReturnState();
}

class _KeyFocusReturnState extends State<KeyFocusReturn> {
  final _node = FocusNode(debugLabel: 'key-focus-return');
  final _hold = FocusNode(
      debugLabel: 'key-focus-hold', canRequestFocus: false, skipTraversal: true);

  @override
  void dispose() {
    _node.dispose();
    _hold.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(KeyFocusReturn old) {
    super.didUpdateWidget(old);
    if (old.enabled && !widget.enabled) {
      if (!KeyFocusMode.I.value || !_node.hasPrimaryFocus) return;
      // Кнопка теряет фокус при своей перерисовке — занять место после неё.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.enabled) return;
        // Потеря фокуса применяется после кадра: им ещё может числиться кнопка.
        final now = FocusManager.instance.primaryFocus;
        if (now != _node && now is! FocusScopeNode) return;
        _hold
          ..canRequestFocus = true
          ..requestFocus();
      });
    } else if (!old.enabled && widget.enabled && _hold.canRequestFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_hold.hasPrimaryFocus) _node.requestFocus();
        _hold.canRequestFocus = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _hold,
        child: widget.builder(context, _node),
      );
}
