import 'package:flutter/material.dart';

import '../config/consts.dart' show kBlockOutboundTag, kDirectOutboundTag;
import '../models/custom_rule.dart' show kOutboundReject;
import '../models/outbound_option.dart';
import '../services/l10n/locale_controller.dart';
import 'outbound_picker_servers.dart';

export '../models/outbound_option.dart';
export 'outbound_picker_servers.dart'
    show RuleTargetServer, RuleTargetKind, kDenseMaxWidth;

/// §683 — служебное значение пункта «Resolve only» в [OutboundPicker]
/// (не тег outbound; редактор правила переводит его в `resolve.only`).
const String kResolveOnlyAction = '__resolve_only__';

/// Унифицированный dropdown для выбора **куда маршрутизировать** правило
/// (App Rule / Custom Rule). Выбор — либо outbound tag, либо "Reject (block)".
///
/// Reject обозначается иконкой `Icons.block` + `colorScheme.error` цветом,
/// отделяется divider'ом от обычных outbound'ов. Включается флагом
/// [allowReject]; для мест где reject не применим (selectable preset rules)
/// — передай `false`.
class OutboundPicker extends StatelessWidget {
  const OutboundPicker({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.allowReject = true,
    this.allowResolveOnly = false,
    this.blankWhenUnset = false,
    this.dense = true,
    this.label,
    this.width,
    this.servers,
  });

  final String value;
  final List<OutboundOption> options;
  final ValueChanged<String> onChanged;
  final bool allowReject;

  /// Цель, которой нет среди пунктов (пусто, Reject без пункта Reject),
  /// показывается пустым полем, а не первым пунктом: выбор `@outbound` у
  /// правила из частей, где «нет выбора» — законное состояние, и первый пункт
  /// выдал бы себя за цель. Только для поля с [servers].
  final bool blankWhenUnset;

  /// §683 — пункт «Resolve only» после Reject (редактор правила, только
  /// правила с доменами / srs).
  final bool allowResolveOnly;

  /// `true` — compact underline-style для inline использования в строках
  /// списка (App Routing row, Domain/IP Routing row). `false` — full form
  /// field с outline border + labelText + нормальный шрифт для edit-экранов.
  final bool dense;

  /// Label для form-field варианта (`dense: false`). Игнорируется при dense.
  /// null — переведённое «Action».
  final String? label;

  /// Фиксированная ширина для compact варианта. Для non-dense — Expanded рядом.
  final double? width;

  /// Задача 790 — пикер цели правила или detour DNS: не null — меню групп
  /// System / Directions / Servers (N) (цели сервер, Tailscale, цепочка,
  /// группа; пусто — без группы Servers). null — прежний dropdown (цель
  /// замены при удалении и прочие места вне правил и DNS).
  final List<RuleTargetServer>? servers;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fontSize = dense ? 13.0 : 15.0;
    final iconSize = dense ? 14.0 : 18.0;

    final items = <DropdownMenuItem<String>>[];
    for (final o in options) {
      items.add(DropdownMenuItem(
        value: o.value,
        child: Text(o.label, style: TextStyle(fontSize: fontSize)),
      ));
    }
    // Задача 782 — текущая цель, которой среди вариантов нет (группа из
    // ссылок: пикер групп не предлагает, а правило из бэкапа в неё ведёт),
    // показывается как есть, своим тегом. Подмена первым вариантом выдавала
    // за цель правила `direct`, хотя сборка ведёт его в группу.
    if (value.isNotEmpty &&
        value != kOutboundReject &&
        value != kResolveOnlyAction &&
        !options.any((o) => o.value == value) &&
        !(servers ?? const []).any((s) => s.tag == value)) {
      items.add(DropdownMenuItem(
        value: value,
        child: Text(value, style: TextStyle(fontSize: fontSize)),
      ));
    }
    final headCount = items.length;
    if (allowReject) {
      items.add(DropdownMenuItem(
        value: kOutboundReject,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.block, size: iconSize, color: cs.error),
            const SizedBox(width: 6),
            Text(getLocalText.s("Reject"),
                style: TextStyle(fontSize: fontSize, color: cs.error)),
          ],
        ),
      ));
    }

    if (allowResolveOnly) {
      items.add(DropdownMenuItem(
        value: kResolveOnlyAction,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.travel_explore, size: iconSize, color: cs.primary),
            const SizedBox(width: 6),
            Text(getLocalText.s("Resolve only"),
                style: TextStyle(fontSize: fontSize)),
          ],
        ),
      ));
    }

    // Fallback: если текущее value отсутствует в пунктах (пустое значение,
    // Reject или Resolve only там, где их пункта нет), показываем первый
    // вариант, чтобы dropdown не сломался. §219 — это ТОЛЬКО
    // визуальная защита от краша: хранимое value здесь НЕ меняется (виджет
    // презентационный, onChanged дёргается лишь на явный выбор юзера). Целостность
    // висячих ссылок на удалённое Направление обеспечивается проактивно на
    // storage-уровне: `_healDirectionRefs` (§202) переводит route_final / custom-rule
    // outbound на vpn-1 при удалении Направления.
    final targetServers = servers;
    if (targetServers != null) {
      // Подпись пункта для поиска в листе целей.
      final labels = {
        for (final o in options) o.value: o.label,
        kOutboundReject: getLocalText.s("Reject"),
        kResolveOnlyAction: getLocalText.s("Resolve only"),
      };
      PickerEntry entry(DropdownMenuItem<String> i) => PickerEntry(
          value: i.value!, child: i.child, search: labels[i.value!] ?? '');
      // System — direct, block, затем Reject и Resolve only (как у лаунчера:
      // прямой выход, блокировка, отказ); остальное — Направления.
      bool isSystem(String v) =>
          v == kDirectOutboundTag || v == kBlockOutboundTag;
      final head = items.take(headCount).map(entry).toList();
      return ServerAwareTargetField(
        value: value,
        system: [
          ...head.where((e) => e.value == kDirectOutboundTag),
          ...head.where((e) => e.value == kBlockOutboundTag),
          for (final i in items.skip(headCount)) entry(i),
        ],
        directions: [
          for (final e in head)
            if (!isSystem(e.value)) e,
        ],
        servers: targetServers,
        onChanged: onChanged,
        dense: dense,
        label: label ?? getLocalText.s("Action"),
        fontSize: fontSize,
        width: width,
        blankWhenUnset: blankWhenUnset,
      );
    }

    final effectiveValue = items.any((i) => i.value == value)
        ? value
        : (options.isNotEmpty ? options.first.value : kOutboundReject);

    if (!dense) {
      return DropdownButtonFormField<String>(
        initialValue: effectiveValue,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label ?? getLocalText.s("Action"),
          border: const OutlineInputBorder(),
          isDense: false,
        ),
        items: items,
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      );
    }

    final widget = DropdownButton<String>(
      value: effectiveValue,
      isDense: true,
      isExpanded: width != null,
      items: items,
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
    return width != null ? SizedBox(width: width, child: widget) : widget;
  }
}
