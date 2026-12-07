/// §773 — выбор режима авто-группы: одна раскладка и одни подписи у
/// редактора Направления, свёртки источника и авто-группы папки. Подписи —
/// решение владельца 30.11.2026, общие с лаунчером.
///
/// Раскладка — сетка по два сегмента в ряд: четыре режима (и `Manual` у
/// папки) в один ряд на экране телефона не помещаются.
library;

import 'package:flutter/material.dart';

import '../models/direction.dart' show UrltestMode;
import '../services/l10n/locale_controller.dart';

/// Подпись режима.
String urltestModeLabel(UrltestMode m) => switch (m) {
      UrltestMode.fastest => getLocalText.s("fastest node"),
      UrltestMode.balancer => getLocalText.s("load balance pool"),
      UrltestMode.hold => getLocalText.s("hold until failure"),
      UrltestMode.failover => getLocalText.s("priority failover"),
    };

/// Строка-пояснение под выбором режима.
String urltestModeHint(UrltestMode m) => switch (m) {
      UrltestMode.fastest => getLocalText.s(
          "Lowest URL-test delay. Switches when another node is faster by more than tolerance."),
      UrltestMode.balancer => getLocalText
          .s("Connections spread over a pool of the N best nodes."),
      UrltestMode.hold => getLocalText.s(
          "Keeps the selected node until its check fails, then takes the fastest."),
      UrltestMode.failover => getLocalText.s(
          "First alive node in list order. Returns to a higher node once it recovers. Last = reserve."),
    };

/// Значок режима.
IconData urltestModeIcon(UrltestMode m) => switch (m) {
      UrltestMode.fastest => Icons.bolt,
      UrltestMode.balancer => Icons.shuffle,
      UrltestMode.hold => Icons.push_pin_outlined,
      UrltestMode.failover => Icons.format_list_numbered,
    };

/// Сегмент сетки.
class ModeGridOption<T> {
  const ModeGridOption(this.value, this.label, this.icon);
  final T value;
  final String label;
  final IconData icon;
}

/// Сегменты режима для [ModeGrid] в порядке показа.
List<ModeGridOption<UrltestMode>> urltestModeOptions() => [
      for (final m in UrltestMode.values)
        ModeGridOption(m, urltestModeLabel(m), urltestModeIcon(m)),
    ];

/// Сетка сегментов: по [columns] в ряд, выбран ровно один на всю сетку.
class ModeGrid<T> extends StatelessWidget {
  const ModeGrid({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.columns = 2,
  });

  final List<ModeGridOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelected;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < options.length; i += columns) {
      final chunk = options.sublist(
          i, i + columns > options.length ? options.length : i + columns);
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 6));
      rows.add(SizedBox(
        width: double.infinity,
        child: SegmentedButton<T>(
          segments: [
            for (final o in chunk)
              ButtonSegment(
                value: o.value,
                // Отступ — у самой подписи: сегмент меряет высоту по
                // содержимому и `padding` стиля по вертикали не учитывает.
                label: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(o.label, textAlign: TextAlign.center),
                ),
                icon: Icon(o.icon, size: 16),
              ),
          ],
          selected: {
            for (final o in chunk)
              if (o.value == selected) o.value,
          },
          emptySelectionAllowed: true,
          showSelectedIcon: false,
          // Крупный шрифт переносит подпись на две строки: вертикальный
          // отступ и скругление постоянного радиуса (а не стадион) не дают
          // кнопке срезать текст сверху и снизу. При обычном шрифте высоту
          // держит минимальный размер кнопки — вид прежний.
          style: const ButtonStyle(
            visualDensity: VisualDensity.compact,
            textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12)),
            shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(18)))),
          ),
          onSelectionChanged: (s) {
            if (s.isNotEmpty) onSelected(s.first);
          },
        ),
      ));
    }
    return Column(children: rows);
  }
}
