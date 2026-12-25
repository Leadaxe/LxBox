import 'package:flutter/material.dart';

import '../../../widgets/reorder_grab_strip.dart';
import '../dns_body_dialogs.dart';
import '../dns_format.dart';
import 'dns_badge.dart';
import 'dns_ip_only_note.dart';
import '../../../services/l10n/locale_controller.dart';

/// §117 (решение №6) — атомарная mirror-группа в списке DNS Rules.
///
/// Содержимое (DNS-правила пресетов + mirror'ы routing-правил с DNS-опцией)
/// упорядочено **строго по routing-правилам** и внутри не реордерится.
/// Сама группа — один элемент ReorderableListView: standalone-правила можно
/// ставить только выше или ниже неё целиком.
class DnsMirrorGroupCard extends StatelessWidget {
  const DnsMirrorGroupCard({
    super.key,
    required this.children,
    this.dragIndex,
  });

  /// Под-строки группы (preset-тайлы + mirror-строки) в порядке
  /// routing-правил.
  final List<Widget> children;

  /// Display-индекс для drag'а группы целиком. null = позиция группы не
  /// персистится (нет kind:preset записей-якорей) — grab-strip не рисуем.
  final int? dragIndex;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // §117-fix: Stack+Positioned grab-strip вместо IntrinsicHeight+Row.
    // `ListTile`-дети группы под IntrinsicHeight занижают высоту и режут низ
    // контента при переносе заголовка (overflow). Stack даёт карточке
    // натуральную высоту по контенту.
    final card = Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(
              children: [
                Icon(Icons.alt_route,
                    size: 14, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    getLocalText.s("From routing rules · ordered as in Routing"),
                    style: TextStyle(
                      fontSize: 11,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          ...children,
          const SizedBox(height: 4),
        ],
      ),
    );

    if (dragIndex == null) return card;
    // Полоса 18px + горизонтальные margin 6+6 = 30px gutter слева.
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 30),
          child: card,
        ),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          child: ReorderGrabStrip(index: dragIndex!),
        ),
      ],
    );
  }
}

/// §117 — единый тайл строки внутри [DnsMirrorGroupCard]. Унифицирует оба
/// источника DNS-mirror'а, чтобы выглядели одинаково:
/// - **preset** — DNS-аспект bundle-пресета (§061-запись в `dns.rules`);
/// - **rule** — DNS-опция обычного routing-правила (задача 3, `cr.dns`).
///
/// Вид как у preset-тайла: switch + превью `rule_set` + плашка-источник
/// (`preset`/`rule`). Switch тогглит **только DNS-аспект** источника
/// (routing-часть живёт отдельно). Тап → read-only превью эмитимого DNS-rule.
class DnsMirrorTile extends StatelessWidget {
  const DnsMirrorTile({
    super.key,
    required this.title,
    required this.previewBodies,
    required this.sourceKind, // 'preset' | 'rule'
    required this.enabled,
    required this.onToggle,
    this.note,
  });

  final String title;

  /// Эмитимые DNS-rule тела (`rule_set` + `server` + package/wifi) — для
  /// превью-подзаголовка и read-only диалога по тапу. §253: пресет может
  /// нести несколько правил (switch тогглит блок атомарно); rule-источник
  /// передаёт `[body]`.
  final List<Map<String, dynamic>> previewBodies;

  /// `'preset'` | `'rule'` | `'node'` (§435 — DNS-правило из секций узла,
  /// read-only) — плашка-источник + label в диалоге.
  final String sourceKind;

  final bool enabled;

  /// §257: null → свитч не рисуется (пресет без магической var `dns_enable`
  /// — тумблера у него нет, DNS-блок жив пока routing on).
  final ValueChanged<bool>? onToggle;

  /// Доп-пометка в подзаголовке (srs-каузат / пропавший сервер).
  final String? note;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (String badgeText, Color badgeColor) = switch (sourceKind) {
      'preset' => ('preset', cs.primary),
      // §435 — правило из секций узла: read-only, плашка «node».
      'node' => ('node', cs.tertiary),
      _ => ('rule', cs.secondary),
    };
    final preview = formatRulesPreview(previewBodies, kind: sourceKind);
    final subtitle = (note != null && note!.isNotEmpty)
        ? (preview.isEmpty ? note! : '$preview · $note')
        : preview;
    return Card(
      child: ListTile(
        onTap: () =>
            showRuleBodyDialog(context, title, sourceKind, previewBodies),
        // §257: пресет без var `dns_enable` тумблера не имеет — вместо
        // серого свитча (читался бы как «выключено») нейтральная иконка.
        leading: onToggle == null
            ? Icon(Icons.dns_outlined, size: 22, color: cs.onSurfaceVariant)
            : Switch(value: enabled, onChanged: onToggle),
        title: Text(
          title.isNotEmpty ? title : getLocalText.s("(unnamed rule)"),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: enabled ? null : cs.onSurfaceVariant,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(
            fontSize: 11,
            color: cs.onSurfaceVariant,
            fontFamily: 'monospace',
          ),
          // §253: по 2 строки на правило — многоправильный пресет (AAAA-гейт
          // + маршрут у ru-direct) не прячет второе правило за ellipsis'ом.
          maxLines: previewBodies.length > 1 ? 2 * previewBodies.length : 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: DnsBadge(badgeText, badgeColor),
      ),
    );
  }
}

/// §257 — данные одной под-строки DNS-аспекта в [DnsRuleAspectsTile].
class DnsAspectRow {
  const DnsAspectRow({
    required this.body,
    required this.enabled,
    this.onToggle,
    this.onRemove,
    this.note,
    this.preview,
  });

  /// Эмитимое DNS-rule тело аспекта — превью-подзаголовок + диалог по тапу.
  final Map<String, dynamic> body;
  final bool enabled;

  /// §257: свитч вкл/выкл. null → свитча нет (Force-аспект — только крестик,
  /// «выключить» нечего: снял = убрал).
  final ValueChanged<bool>? onToggle;

  /// §257: крестик-удаление аспекта (Server — стереть serverTag; Force —
  /// снять галку). Убрав ОБА аспекта, правило исчезает из DNS-секции.
  final VoidCallback? onRemove;
  final String? note;

  /// §683 — свой текст превью вместо [formatRulePreview] (Fixed IP: одна
  /// строка на два тела A/AAAA).
  final String? preview;
}

/// §257 — объединённый блок DNS-аспектов ОДНОГО пользовательского правила
/// (inline/srs) внутри [DnsMirrorGroupCard]. Правило может нести до двух
/// независимых DNS-аспектов — каждый со своим свитчем:
/// - «Server» — mirror на dedicated DNS-сервер (`RuleDns.enabled`, §117);
/// - «IPv4 only» / «IPv6 only» — пустой ответ на запрос другой версии IP
///   (версия IP правила: `resolve.strategy`, сохранённая галка
///   `dns.forceIpv4` = IPv4 only);
/// - «Block HTTPS/SVCB records» — HTTPS/SVCB-глушилка (`RuleDns.blockHttps`,
///   §755).
/// Общий заголовок = имя правила (владелец: один блок, не две карточки).
class DnsRuleAspectsTile extends StatelessWidget {
  const DnsRuleAspectsTile({
    super.key,
    required this.title,
    this.serverRow,
    this.forceIpv4Row,
    this.ipv6Only = false,
    this.fixedIpRow,
    this.blockHttpsRow,
    this.ipOnly = false,
  });

  /// 692 — в списке правила одни IP-адреса: его DNS-правил в конфиге не будет.
  final bool ipOnly;

  final String title;
  final DnsAspectRow? serverRow;
  final DnsAspectRow? forceIpv4Row;

  /// Строка [forceIpv4Row] — версия IPv6 only (пустой ответ на запрос
  /// IPv4); иначе IPv4 only.
  final bool ipv6Only;

  /// §683 — Answer = Fixed IP (`predefined` с адресами правила).
  final DnsAspectRow? fixedIpRow;

  /// §755 — Block HTTPS/SVCB records (`predefined` на HTTPS/SVCB-запросы).
  final DnsAspectRow? blockHttpsRow;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title.isNotEmpty ? title : getLocalText.s("(unnamed rule)"),
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ),
                DnsBadge('rule', cs.secondary),
              ],
            ),
          ),
          if (ipOnly)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 2, 12, 0),
              child: DnsIpOnlyNote(inRouting: true),
            ),
          if (serverRow != null)
            _aspectRow(context, getLocalText.s("Server"), serverRow!),
          if (fixedIpRow != null)
            _aspectRow(context, getLocalText.s("Fixed IP"), fixedIpRow!),
          if (blockHttpsRow != null)
            _aspectRow(context, getLocalText.s("Block HTTPS/SVCB records"),
                blockHttpsRow!),
          if (forceIpv4Row != null)
            _aspectRow(
                context,
                ipv6Only
                    ? getLocalText.s("IPv6 only")
                    : getLocalText.s("IPv4 only"),
                forceIpv4Row!),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _aspectRow(BuildContext context, String label, DnsAspectRow row) {
    final cs = Theme.of(context).colorScheme;
    final preview = row.preview ?? formatRulePreview(row.body, kind: 'rule');
    final subtitle = (row.note != null && row.note!.isNotEmpty)
        ? '$preview · ${row.note}'
        : preview;
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      onTap: () =>
          showRuleBodyDialog(context, '$title · $label', 'rule', row.body),
      // Server: свитч (вкл/выкл, сервер помнится — удаление в редакторе).
      // Force IPv4: свитча нет (onToggle == null) — только крестик-удаление.
      leading: row.onToggle != null
          ? Switch(value: row.enabled, onChanged: row.onToggle)
          : Icon(Icons.dns_outlined, size: 20, color: cs.onSurfaceVariant),
      title: Text(
        label,
        style: TextStyle(
          fontSize: 12.5,
          color: row.enabled ? null : cs.onSurfaceVariant,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          fontSize: 11,
          color: cs.onSurfaceVariant,
          fontFamily: 'monospace',
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: row.onRemove == null
          ? null
          : IconButton(
              icon: Icon(Icons.close, size: 18, color: cs.error),
              tooltip: getLocalText.s("Remove"),
              visualDensity: VisualDensity.compact,
              onPressed: row.onRemove,
            ),
    );
  }
}
