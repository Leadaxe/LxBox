import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/home/home_header_mode.dart';

// Задача 780 — шапка главной уезжает со списком, когда под ней меньше 5 строк.
void main() {
  const row = 57.0;
  const overhead = 24 + 56.0; // статус-бар + заголовок приложения

  test('tall window keeps the header pinned', () {
    final m = HomeHeaderMode();
    // 800 − 80 − 230 = 490 ≥ 5 × 57
    expect(
        m.update(
            screenHeight: 800,
            overhead: overhead,
            measuredHeader: 230,
            rowHeight: row),
        isFalse);
  });

  test('landscape phone: fewer than 5 rows → header scrolls', () {
    final m = HomeHeaderMode();
    // 411 − 80 − 230 = 101 < 285
    expect(
        m.update(
            screenHeight: 411,
            overhead: overhead,
            measuredHeader: 230,
            rowHeight: row),
        isTrue);
  });

  test('exactly 4 rows → header scrolls', () {
    final m = HomeHeaderMode();
    expect(
        m.update(
            screenHeight: 80 + 200 + 4 * row,
            overhead: overhead,
            measuredHeader: 200,
            rowHeight: row),
        isTrue);
  });

  test('threshold is exactly 5 rows', () {
    final m = HomeHeaderMode();
    expect(
        m.update(
            screenHeight: 80 + 200 + 5 * row,
            overhead: overhead,
            measuredHeader: 200,
            rowHeight: row),
        isFalse);
    expect(
        m.update(
            screenHeight: 80 + 200 + 5 * row - 1,
            overhead: overhead,
            measuredHeader: 200,
            rowHeight: row),
        isTrue);
  });

  test('large font in portrait (taller header) switches without rotation', () {
    final m = HomeHeaderMode();
    // Портрет 640: шрифт 1.0 — шапка 230, шрифт 1.5 — 350.
    expect(
        m.update(
            screenHeight: 640,
            overhead: overhead,
            measuredHeader: 230,
            rowHeight: row),
        isFalse);
    expect(
        m.update(
            screenHeight: 640,
            overhead: overhead,
            measuredHeader: 350,
            rowHeight: row),
        isTrue);
  });

  test('the shorter compact header does not flip the mode back', () {
    final m = HomeHeaderMode();
    expect(
        m.update(
            screenHeight: 411,
            overhead: overhead,
            measuredHeader: 230,
            rowHeight: row),
        isTrue);
    // Ужатая шапка ниже на 110 — режим держится кадр за кадром.
    for (var i = 0; i < 5; i++) {
      expect(
          m.update(
              screenHeight: 411,
              overhead: overhead,
              measuredHeader: 120,
              rowHeight: row),
          isTrue);
    }
    // Окно выше: по ужатой шапке строк хватило бы (530 − 80 − 120 = 330),
    // но считается обычная (120 + 110 = 230), а под ней строк меньше 5.
    expect(
        m.update(
            screenHeight: 530,
            overhead: overhead,
            measuredHeader: 120,
            rowHeight: row),
        isTrue,
        reason: '530 − 80 − 230 = 220 < 285');
  });

  test('banner gone → compact header shrinks → pinned again, then stable', () {
    final m = HomeHeaderMode();
    // Обычная шапка с плашкой 330: 660 − 80 − 330 = 250 < 285 → компактно.
    expect(
        m.update(
            screenHeight: 660,
            overhead: overhead,
            measuredHeader: 330,
            rowHeight: row),
        isTrue);
    // Ужатая с плашкой 220 — разница 110.
    expect(
        m.update(
            screenHeight: 660,
            overhead: overhead,
            measuredHeader: 220,
            rowHeight: row),
        isTrue);
    // Плашка ушла: ужатая 160 → обычная по оценке 270: 660 − 80 − 270 = 310.
    expect(
        m.update(
            screenHeight: 660,
            overhead: overhead,
            measuredHeader: 160,
            rowHeight: row),
        isFalse);
    // Обычная мерится по-настоящему (270) — режим держится.
    expect(
        m.update(
            screenHeight: 660,
            overhead: overhead,
            measuredHeader: 270,
            rowHeight: row),
        isFalse);
  });

  test('reset after rotation measures from the normal layout again', () {
    final m = HomeHeaderMode();
    // Альбомная: обычная 230 → компактно, ужатая 120 (разница 110 по ширине
    // альбомной).
    m.update(
        screenHeight: 411, overhead: overhead, measuredHeader: 230, rowHeight: row);
    m.update(
        screenHeight: 411, overhead: overhead, measuredHeader: 120, rowHeight: row);
    expect(m.compact, isTrue);
    // Поворот в портрет: экран сбрасывает режим и мерит обычную шапку.
    m.reset();
    expect(m.compact, isFalse);
    expect(
        m.update(
            screenHeight: 800,
            overhead: overhead,
            measuredHeader: 250,
            rowHeight: row),
        isFalse);
  });
}
