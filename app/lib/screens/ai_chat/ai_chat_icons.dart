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

/// Уровень ума шахматной фигурой: пешка, конь, ферзь.
class AiLevelIcon extends StatelessWidget {
  const AiLevelIcon(this.level, {super.key});

  final AiLevel level;

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ??
        Theme.of(context).colorScheme.onSurfaceVariant;
    return CustomPaint(
      size: const Size.square(24),
      painter: _ChessPainter(level, color),
    );
  }
}

/// Своя модель — гранёная G.
class AiOwnModelIcon extends StatelessWidget {
  const AiOwnModelIcon({super.key});

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: const Size.square(24),
        painter: _LetterPainter(IconTheme.of(context).color ??
            Theme.of(context).colorScheme.onSurfaceVariant),
      );
}

class _LetterPainter extends CustomPainter {
  _LetterPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
        Path()
          ..moveTo(18.8, 7.6)
          ..lineTo(15.2, 4)
          ..lineTo(8.8, 4)
          ..lineTo(4.8, 8)
          ..lineTo(4.8, 16)
          ..lineTo(8.8, 20)
          ..lineTo(15.2, 20)
          ..lineTo(19.2, 16)
          ..lineTo(19.2, 12.4)
          ..lineTo(13, 12.4),
        line);
  }

  @override
  bool shouldRepaint(_LetterPainter old) => old.color != color;
}

/// Рисунок в поле 24×24, линия 1,8.
class _ChessPainter extends CustomPainter {
  _ChessPainter(this.level, this.color);

  final AiLevel level;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;
    void dot(double x, double y, double r) =>
        canvas.drawCircle(Offset(x, y), r, fill);

    canvas.drawLine(const Offset(6.5, 20.5), const Offset(17.5, 20.5), line);
    switch (level) {
      case AiLevel.low:
        canvas.drawCircle(const Offset(12, 7.4), 3.2, line);
        canvas.drawPath(
            Path()
              ..moveTo(10.2, 10.6)
              ..relativeCubicTo(0, 3, -1.2, 4.7, -2.4, 6.4)
              ..relativeLineTo(8.4, 0)
              ..relativeCubicTo(-1.2, -1.7, -2.4, -3.4, -2.4, -6.4),
            line);
      case AiLevel.medium:
        canvas.drawPath(
            Path()
              ..moveTo(8.2, 17)
              ..relativeCubicTo(0, -3.2, 3, -4, 3, -6.4)
              ..relativeCubicTo(-1.2, 1, -2.6, 1.7, -3.9, 1.5)
              ..relativeCubicTo(-1.2, -0.2, -1.6, -1.5, -0.9, -2.5)
              ..lineTo(9, 6.2)
              ..relativeCubicTo(0.2, -1.3, 0.9, -2.3, 2, -3)
              ..relativeLineTo(0.7, 1.7)
              ..relativeCubicTo(3.6, 0.3, 5.5, 3.6, 5.5, 7.6)
              ..relativeCubicTo(0, 1.7, -0.3, 3.1, -0.6, 4.5)
              ..close(),
            line);
        dot(11, 7.8, 1);
      case AiLevel.high:
        canvas.drawPath(
            Path()
              ..moveTo(7.3, 17)
              ..lineTo(4.6, 8.2)
              ..lineTo(8.9, 11.5)
              ..lineTo(12, 5)
              ..lineTo(15.1, 11.5)
              ..lineTo(19.4, 8.2)
              ..lineTo(16.7, 17)
              ..close(),
            line);
        dot(12, 3.6, 1.5);
        dot(4.3, 6.9, 1.4);
        dot(19.7, 6.9, 1.4);
    }
  }

  @override
  bool shouldRepaint(_ChessPainter old) =>
      old.level != level || old.color != color;
}
