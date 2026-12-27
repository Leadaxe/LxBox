import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Перетаскиваемый список внутри прокручиваемого экрана: строка у края экрана
/// прокручивает сам экран.
///
/// `ReorderableListView(shrinkWrap: true)` так не умеет: он прокручивает
/// ближайший Scrollable, а это его собственный, которому прокручивать нечего.
/// Здесь своего Scrollable нет, и ближайший — экран.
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

  @override
  void dispose() {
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

  static Widget _lifted(Widget child, int index, Animation<double> animation) =>
      AnimatedBuilder(
        animation: animation,
        builder: (_, child) => Material(
          elevation:
              lerpDouble(0, 6, Curves.easeInOut.transform(animation.value))!,
          child: child,
        ),
        child: child,
      );

  @override
  Widget build(BuildContext context) => ShrinkWrappingViewport(
        offset: _offset,
        slivers: [
          SliverReorderableList(
            itemCount: widget.itemCount,
            itemBuilder: _item,
            onReorderItem: widget.onReorderItem,
            onReorderStart: widget.onReorderStart,
            onReorderEnd: widget.onReorderEnd,
            proxyDecorator: _lifted,
          ),
        ],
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
