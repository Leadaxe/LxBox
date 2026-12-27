import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Перетаскиваемый список внутри прокручиваемого экрана: строка у края экрана
/// прокручивает сам экран.
///
/// `ReorderableListView(shrinkWrap: true)` так не умеет: он прокручивает
/// ближайший Scrollable, а это его собственный, которому прокручивать нечего.
/// Здесь своего Scrollable нет, и ближайший — экран.
///
/// Экран едет только до края списка: ниже может быть ещё много другого, а
/// список, уехавший из виду целиком, теряет строку, которую держат.
class NestedReorderList extends StatefulWidget {
  const NestedReorderList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.onReorderItem,
    this.onReorderStart,
    this.onReorderEnd,
    this.longPress = false,
  });

  final int itemCount;

  /// У каждой строки свой ключ.
  final IndexedWidgetBuilder itemBuilder;

  /// Новый индекс — в списке без перетаскиваемой строки.
  final ReorderCallback onReorderItem;
  final void Function(int index)? onReorderStart;
  final void Function(int index)? onReorderEnd;

  /// Строку берут и долгим нажатием, а не только за полосу.
  final bool longPress;

  @override
  State<NestedReorderList> createState() => _NestedReorderListState();
}

class _NestedReorderListState extends State<NestedReorderList> {
  final _offset = ViewportOffset.zero();

  /// Прокрутка экрана и её пределы, пока строку держат.
  ScrollPosition? _held;
  double _min = 0;
  double _max = 0;

  /// Полоса за краем списка: видно, что он кончился.
  static const _beyond = 24.0;

  void _hold() {
    _release();
    final position = Scrollable.maybeOf(context)?.position;
    final box = context.findRenderObject();
    final screen = RenderAbstractViewport.maybeOf(box?.parent);
    if (position == null || box == null || screen == null) return;
    final now = position.pixels;
    _min = math.min(now, screen.getOffsetToReveal(box, 0).offset - _beyond);
    _max = math.max(now, screen.getOffsetToReveal(box, 1).offset + _beyond);
    _held = position..addListener(_keepInside);
  }

  void _keepInside() {
    final position = _held;
    if (position == null) return;
    final inside = position.pixels.clamp(_min, _max);
    if (inside != position.pixels) position.jumpTo(inside);
  }

  /// Палец отпущен, строка опускается на место, а автопрокрутка ещё идёт:
  /// экран стоит, чтобы место не уехало.
  void _drop() {
    final position = _held;
    if (position != null) _min = _max = position.pixels;
  }

  /// Строка встала на место или жест отменён: экран свободен.
  void _landed() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final position = _held;
        _release();
        // Последний шаг автопрокрутки ещё не доигран; палец человека не сбивать.
        if (mounted &&
            position != null &&
            position.userScrollDirection == ScrollDirection.idle) {
          position.jumpTo(position.pixels);
        }
      });

  void _release() {
    _held?.removeListener(_keepInside);
    _held = null;
  }

  @override
  void dispose() {
    _release();
    _offset.dispose();
    super.dispose();
  }

  Widget _item(BuildContext context, int index) {
    final item = widget.itemBuilder(context, index);
    final key = _ItemKey(item.key!, this);
    return widget.longPress
        ? ReorderableDelayedDragStartListener(
            key: key, index: index, child: item)
        : KeyedSubtree(key: key, child: item);
  }

  Widget _lifted(Widget child, int index, Animation<double> animation) =>
      _Lifted(animation: animation, onGone: _landed, child: child);

  @override
  Widget build(BuildContext context) => Listener(
        onPointerUp: (_) => _drop(),
        onPointerCancel: (_) => _drop(),
        child: ShrinkWrappingViewport(
          offset: _offset,
          slivers: [
            SliverReorderableList(
              itemCount: widget.itemCount,
              itemBuilder: _item,
              onReorderItem: widget.onReorderItem,
              onReorderStart: (index) {
                _hold();
                widget.onReorderStart?.call(index);
              },
              onReorderEnd: widget.onReorderEnd,
              proxyDecorator: _lifted,
            ),
          ],
        ),
      );
}

/// Поднятая строка с тенью; [onGone] — её больше не держат и она на месте.
class _Lifted extends StatefulWidget {
  const _Lifted(
      {required this.animation, required this.onGone, required this.child});

  final Animation<double> animation;
  final VoidCallback onGone;
  final Widget child;

  @override
  State<_Lifted> createState() => _LiftedState();
}

class _LiftedState extends State<_Lifted> {
  @override
  void dispose() {
    widget.onGone();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: widget.animation,
        builder: (_, child) => Material(
          elevation: lerpDouble(
              0, 6, Curves.easeInOut.transform(widget.animation.value))!,
          child: child,
        ),
        child: widget.child,
      );
}

/// Строка сохраняет состояние, когда переезжает на другое место.
@immutable
class _ItemKey extends GlobalObjectKey {
  const _ItemKey(this.item, this.list) : super(item);

  final Key item;
  final State list;

  @override
  bool operator ==(Object other) =>
      other is _ItemKey && other.item == item && other.list == list;

  @override
  int get hashCode => Object.hash(item, list);
}
