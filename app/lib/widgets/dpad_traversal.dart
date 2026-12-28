import 'package:flutter/widgets.dart';

/// Задача 372 — стрелки ←/→ заходят внутрь строки списка.
///
/// Строка (`ListTile`, `InkWell`) — фокусный узел, её переключатель и кнопка —
/// узлы внутри неё. Обычная навигация ищет соседа за краем строки и вложенные
/// узлы не видит: пультом TV до них было не дойти. Здесь строка и её элементы
/// стоят в ряд: элементы левой половины, сама строка, элементы правой.
/// Стрелка идёт по ряду, с края ряда — обычная навигация.
class DpadTraversalPolicy extends ReadingOrderTraversalPolicy {
  DpadTraversalPolicy({super.requestFocusCallback});

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final step = switch (direction) {
      TraversalDirection.left => -1,
      TraversalDirection.right => 1,
      _ => 0,
    };
    if (step != 0) {
      final row = _rowOf(currentNode);
      if (row != null) {
        final i = row.indexOf(currentNode) + step;
        if (i >= 0 && i < row.length) {
          final scope = currentNode.nearestScope;
          if (scope != null) invalidateScopeData(scope);
          requestFocusCallback(row[i],
              alignmentPolicy: ScrollPositionAlignmentPolicy.explicit);
          return true;
        }
      }
    }
    return super.inDirection(currentNode, direction);
  }

  /// Ряд, в котором стоит [node], слева направо; `null` — узел не в строке.
  static List<FocusNode>? _rowOf(FocusNode node) {
    final own = _nested(node);
    if (own.isNotEmpty) return _ordered(node, own);
    for (final owner in node.ancestors) {
      if (owner is FocusScopeNode) return null;
      if (!owner.canRequestFocus || owner.skipTraversal) continue;
      final nested = _nested(owner);
      return nested.contains(node) ? _ordered(owner, nested) : null;
    }
    return null;
  }

  static List<FocusNode> _ordered(FocusNode owner, List<FocusNode> nested) {
    nested.sort((a, b) => a.rect.center.dx.compareTo(b.rect.center.dx));
    final middle = owner.rect.center.dx;
    return [
      ...nested.where((n) => n.rect.center.dx < middle),
      owner,
      ...nested.where((n) => n.rect.center.dx >= middle),
    ];
  }

  /// Элементы строки [owner]. Узел почти во всю её ширину — не элемент:
  /// так лежит поле ввода в своей обёртке `Focus`.
  static List<FocusNode> _nested(FocusNode owner) {
    if (owner is FocusScopeNode || owner.context == null) return [];
    return [
      for (final n in owner.traversalDescendants)
        if (n.context != null && n.rect.width < owner.rect.width / 2) n,
    ];
  }
}
