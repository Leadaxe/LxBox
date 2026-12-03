import 'package:flutter/material.dart';

/// Задача 782 — пара (или больше) полей в ряд, которая при крупном шрифте
/// встаёт столбцом.
///
/// Подпись поля (`InputDecoration.labelText`) Flutter рисует в одну строку и
/// режет многоточием; подпись в две строки в рамке поля вылезает вверх и
/// наезжает на соседний блок. Поэтому, если хоть одна подпись [labels] при
/// текущем масштабе шрифта не помещается в свою долю ширины, поля идут друг под
/// другом на всю ширину — текст целиком, без сокращений.
///
/// Мерка — плавающая подпись (0.75 от стиля подписи темы `bodyLarge`): у
/// этих полей всегда есть значение, подпись стоит в рамке; плюс внутренние
/// отступы плотного поля с рамкой.
class AdaptiveFieldRow extends StatelessWidget {
  const AdaptiveFieldRow({
    super.key,
    required this.labels,
    required this.children,
    this.gap = 8,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  }) : assert(labels.length == children.length);

  final List<String> labels;
  final List<Widget> children;
  final double gap;
  final CrossAxisAlignment crossAxisAlignment;

  /// Отступы подписи внутри плотного поля с рамкой и запас.
  static const double _chrome = 32;

  /// Масштаб плавающей подписи Material.
  static const double _floatingScale = 0.75;

  @override
  Widget build(BuildContext context) {
    // Поле, уже обёрнутое в `Expanded` (разметка ряда), — без обёртки: в
    // столбце `Expanded` недопустим, в ряду обёртку ставит сам виджет.
    final children = [
      for (final w in this.children) w is Expanded ? w.child : w,
    ];
    if (children.length < 2) {
      return children.isEmpty ? const SizedBox() : children.single;
    }
    final scaler = MediaQuery.textScalerOf(context);
    final style = Theme.of(context).textTheme.bodyLarge ?? const TextStyle(fontSize: 16);
    final direction = Directionality.of(context);
    return LayoutBuilder(builder: (context, c) {
      final each = (c.maxWidth - gap * (children.length - 1)) / children.length;
      final fits = labels.every((l) {
        final tp = TextPainter(
          text: TextSpan(text: l, style: style),
          textScaler: scaler,
          textDirection: direction,
          maxLines: 1,
        )..layout();
        final w = tp.width * _floatingScale;
        tp.dispose();
        return w + _chrome <= each;
      });
      if (fits) {
        return Row(
          crossAxisAlignment: crossAxisAlignment,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(width: gap),
              Expanded(child: children[i]),
            ],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(height: gap),
            children[i],
          ],
        ],
      );
    });
  }
}
