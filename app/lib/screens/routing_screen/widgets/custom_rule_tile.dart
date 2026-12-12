import 'package:flutter/material.dart';

import '../../../models/custom_rule.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../widgets/outbound_picker.dart';
import '../../../widgets/reorder_grab_strip.dart';
import '../routing_screen_helpers.dart';

/// Один tile custom-rule на табе Rules (spec §030): drag-handle, switch,
/// имя, ☁-статус (опционально), outbound-picker и subtitle. Вся state-логика
/// (download/enable/reorder/edit/delete) живёт в экране и приходит сюда
/// колбэками — поведение идентично исходному `_buildCustomRuleTile`.
class CustomRuleTile extends StatelessWidget {
  const CustomRuleTile({
    super.key,
    required this.index,
    required this.rule,
    required this.displayName,
    required this.options,
    this.targetServers = const [],
    required this.subtitle,
    required this.pickerValue,
    required this.pickerDisabled,
    this.showOutbound = true,
    this.allowReject = true,
    this.touchesDns = false,
    this.locked = false,
    this.sortable = true,
    this.waitingForDownload = false,
    required this.statusButton,
    required this.onTap,
    required this.onLongPressStart,
    required this.onSwitchChanged,
    required this.onOutboundChanged,
  });

  final int index;
  final CustomRule rule;

  /// §279 (§3.5.1) — live display-имя (label пресета из локализованного
  /// шаблона + порядковый суффикс копии; для inline/srs — `rule.name`).
  /// Резолвится экраном (`ruleDisplayName`), тайл только рендерит.
  final String displayName;

  final List<RoutingOutboundOption> options;

  /// Задача 790 — цели раздела Servers пикера.
  final List<RuleTargetServer> targetServers;
  final String subtitle;
  final String pickerValue;
  final bool pickerDisabled;

  /// Рисовать ли outbound-picker. False для DNS-only пресетов (напр. FakeIP),
  /// которым нечего роутить — picker был бы мёртвым (см.
  /// [SelectableRule.hasOutboundAffordance]).
  final bool showOutbound;

  /// Пункт Reject в пикере ([OutboundPicker.allowReject]).
  final bool allowReject;

  /// §231 — правило вносит изменения в DNS (DNS-сервер/правило). Рисует чип
  /// «DNS» рядом с именем: глядя на список, видно, что правило связано с DNS
  /// Settings. Пресет → `SelectableRule.touchesDns`; inline/srs →
  /// `dnsMirrorActive || forceIpv4Active` (§256 — Force IPv4 тоже DNS-аспект).
  final bool touchesDns;

  /// §264 — locked-пресет (traffic-processing): свич disabled, контекст-меню
  /// (delete) недоступно. Продуктовый инвариант — правило нельзя
  /// выключить/удалить.
  final bool locked;

  /// §370 — можно ли двигать правило drag'ом (`ui.isSortable`). Ортогонально
  /// [locked]: `locked` про «нельзя выключить/удалить», `sortable` про
  /// «нельзя двигать». У traffic-processing false оба, но флага два.
  final bool sortable;

  /// §601 — правило включено, но файла набора ещё нет: свич включён и
  /// приглушён, подпись — «ждёт скачивания». Набор в конфиг не идёт, файл
  /// скачает автообновление (или тап по ☁); тап по свичу — выключить.
  final bool waitingForDownload;

  /// ☁-кнопка статуса (SRS либо preset) — null если правилу не нужен SRS.
  ///
  /// §366 — время последнего обновления в тайле намеренно НЕ показывается:
  /// список правил про маршрутизацию, а не про состояние кэша. Дата и кнопка
  /// обновления живут внутри правила, в редакторе.
  final Widget? statusButton;

  /// null — у строки нет редактора (tap ничего не делает).
  final VoidCallback? onTap;
  final ValueChanged<Offset> onLongPressStart;
  final ValueChanged<bool> onSwitchChanged;
  final ValueChanged<String> onOutboundChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // §601 — «ждёт скачивания» рисуется как неактивное (правило не работает),
    // но свич остаётся включённым: намерение пользователя не меняется.
    final active = rule.enabled && !waitingForDownload;
    final subtitleColor = active ? cs.primary : cs.onSurfaceVariant;
    final Widget toggle = Switch(
      value: rule.enabled,
      // §264 — locked-пресет нельзя выключить (disabled свич).
      onChanged: locked ? null : onSwitchChanged,
    );

    final content = GestureDetector(
      onTap: onTap,
      // §264 — locked: контекст-меню (delete/reorder) недоступно.
      onLongPressStart: locked
          ? null
          : (d) => onLongPressStart(d.globalPosition),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (waitingForDownload)
                  Opacity(opacity: 0.5, child: toggle)
                else
                  toggle,
                const SizedBox(width: 8),
                Expanded(
                  child: Text(displayName,
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: active ? null : cs.onSurfaceVariant,
                      )),
                ),
                ?statusButton,
                if (!showOutbound)
                  const SizedBox.shrink()
                else if (pickerDisabled)
                  Icon(Icons.warning_amber_outlined,
                      color: cs.error, size: 18)
                else
                  OutboundPicker(
                    value: pickerValue,
                    options: options
                        .map((o) =>
                            OutboundOption(value: o.tag, label: o.label))
                        .toList(),
                    servers: targetServers,
                    allowReject: allowReject,
                    onChanged: onOutboundChanged,
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 64, right: 8, bottom: 4),
              child: Row(
                children: [
                  if (rule.kind == CustomRuleKind.preset) ...[
                    Icon(Icons.lock_outline,
                        size: 12, color: subtitleColor),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(
                        waitingForDownload
                            ? getLocalText.s("Waiting for download")
                            : subtitle,
                        style:
                            TextStyle(fontSize: 12, color: subtitleColor),
                        overflow: TextOverflow.ellipsis),
                  ),
                  // §247 — значок ✳: у правила resolve-опция (action сложнее
                  // простого outbound). Просто маркер, деталей в списке нет.
                  if (rule.resolveActive) ...[
                    const SizedBox(width: 6),
                    Text('✳',
                        style: TextStyle(
                            fontSize: 12,
                            color: active ? cs.primary : cs.onSurfaceVariant)),
                  ],
                  // §757 — ⚠: DNS-опция включена, а DNS-зеркало правила
                  // пустое (опция не действует, маршрут работает).
                  if (rule.dnsOptionsWithoutEffect) ...[
                    const SizedBox(width: 6),
                    Tooltip(
                      message: getLocalText.s(
                          "DNS options have no effect: the rule has no condition DNS can see"),
                      child: Icon(Icons.warning_amber_outlined,
                          color: cs.error, size: 14),
                    ),
                  ],
                  // §231 — чип «DNS» справа на нижней строке, под outbound-пикером.
                  if (touchesDns) ...[
                    const SizedBox(width: 6),
                    _dnsChip(cs, active),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // §370 — несортируемое правило не двигается: вместо grab-strip
          // пустой отступ (ширина = 18 + margin 6×2, выравнивание с tile).
          if (!sortable)
            const SizedBox(width: 30)
          else
            ReorderGrabStrip(index: index),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                content,
                const Divider(height: 1),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// §231 — компактный бейдж «DNS»: правило трогает DNS-настройки. Приглушён,
  /// когда правило выключено.
  Widget _dnsChip(ColorScheme cs, bool enabled) {
    final c = enabled ? cs.primary : cs.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: c.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.dns_outlined, size: 12, color: c),
          const SizedBox(width: 3),
          // l10n-exempt: acronym, same in all locales
          Text('DNS',
              style: TextStyle(
                  fontSize: 10, fontWeight: FontWeight.w600, color: c)),
        ],
      ),
    );
  }
}
