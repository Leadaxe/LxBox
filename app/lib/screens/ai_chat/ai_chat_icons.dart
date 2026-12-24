import 'package:flutter/material.dart';

import '../../services/ai_chat/chat_store.dart';
import '../../services/ai_chat/own_model.dart';
import '../../services/l10n/locale_controller.dart';

/// Значки, общие для верхней панели чата и его настроек.
IconData aiPermissionsIcon({required bool bypass}) =>
    bypass ? Icons.lock_open_outlined : Icons.lock_outlined;

String aiLevelLabel(AiLevel l) => switch (l) {
      AiLevel.low => getLocalText.s("Low"),
      AiLevel.medium => getLocalText.s("Medium"),
      AiLevel.high => getLocalText.s("High"),
    };

/// Сила своей модели, какая действует: в выбранной группе может быть пусто.
String aiOwnLevelLabel(AiOwnModel own) =>
    aiLevelLabel(own.provider.nearest(own.level));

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

/// Своя модель: Google — буква G, свой адрес — глобус. Контур буквы взят из
/// шрифта Outfit (Medium), лицензия OFL, см. LICENSING.md; сам шрифт в
/// приложение не входит.
class AiOwnModelIcon extends StatelessWidget {
  const AiOwnModelIcon(this.provider, {super.key, this.size = 24});

  final AiProvider provider;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ??
        Theme.of(context).colorScheme.onSurfaceVariant;
    return provider.custom
        ? Icon(Icons.language, size: size, color: color)
        : CustomPaint(size: Size.square(size), painter: _LetterPainter(color));
  }
}

/// Сила своей модели: та же фигура, что у промокода, и маленький значок
/// сервиса в углу — отвечает своя. Место в кнопке не меняется.
class AiOwnLevelIcon extends StatelessWidget {
  const AiOwnLevelIcon(this.own, {super.key});

  final AiOwnModel own;

  @override
  Widget build(BuildContext context) => Stack(
        clipBehavior: Clip.none,
        children: [
          AiLevelIcon(own.provider.nearest(own.level)),
          _OwnMark(own.provider),
        ],
      );
}

class _OwnMark extends StatelessWidget {
  const _OwnMark(this.provider);

  final AiProvider provider;

  @override
  Widget build(BuildContext context) => Positioned(
        right: -6,
        bottom: -2,
        width: 12,
        height: 12,
        child: AiOwnModelIcon(provider, size: 12),
      );
}

class _LetterPainter extends CustomPainter {
  _LetterPainter(this.color);

  final Color color;

  /// Поле 24×24.
  static final _g = Path()
    ..moveTo(12.11, 21)
    ..quadraticBezierTo(10.31, 21, 8.71, 20.3)
    ..quadraticBezierTo(7.11, 19.6, 5.91, 18.36)
    ..quadraticBezierTo(4.71, 17.12, 4.03, 15.49)
    ..quadraticBezierTo(3.34, 13.85, 3.34, 11.97)
    ..quadraticBezierTo(3.34, 10.1, 4.03, 8.47)
    ..quadraticBezierTo(4.71, 6.85, 5.93, 5.61)
    ..quadraticBezierTo(7.14, 4.38, 8.78, 3.69)
    ..quadraticBezierTo(10.41, 3, 12.31, 3)
    ..quadraticBezierTo(14.39, 3, 16.16, 3.8)
    ..quadraticBezierTo(17.94, 4.6, 19.14, 6.07)
    ..lineTo(17.19, 8.02)
    ..quadraticBezierTo(16.41, 6.92, 15.11, 6.34)
    ..quadraticBezierTo(13.81, 5.75, 12.31, 5.75)
    ..quadraticBezierTo(10.51, 5.75, 9.15, 6.54)
    ..quadraticBezierTo(7.79, 7.32, 7.04, 8.72)
    ..quadraticBezierTo(6.29, 10.12, 6.29, 11.97)
    ..quadraticBezierTo(6.29, 13.82, 7.05, 15.24)
    ..quadraticBezierTo(7.81, 16.65, 9.11, 17.45)
    ..quadraticBezierTo(10.41, 18.25, 12.06, 18.25)
    ..quadraticBezierTo(13.81, 18.25, 15.08, 17.61)
    ..quadraticBezierTo(16.34, 16.98, 17.01, 15.71)
    ..quadraticBezierTo(17.69, 14.45, 17.69, 12.6)
    ..lineTo(19.49, 13.9)
    ..lineTo(12.01, 13.9)
    ..lineTo(12.01, 11.28)
    ..lineTo(20.66, 11.28)
    ..lineTo(20.66, 11.67)
    ..quadraticBezierTo(20.66, 14.8, 19.55, 16.88)
    ..quadraticBezierTo(18.44, 18.95, 16.51, 19.98)
    ..quadraticBezierTo(14.59, 21, 12.11, 21)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(_g, Paint()..color = color);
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
