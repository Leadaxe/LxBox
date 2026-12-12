import 'package:flutter/material.dart';

import '../../../services/dns/dns_server_holds.dart' show dnsListableTags;
import '../../../vpn/cc_channel.dart';
import '../../../widgets/reorder_grab_strip.dart';
import '../../../services/dns/resolved_server.dart';
import 'dns_badge.dart';
import '../../../services/l10n/locale_controller.dart';

/// §044: единый builder через typed `ResolvedServer`. Никаких Map['_kind'] —
/// classification через typed accessors на ResolvedServer.
///
/// §117 задача 4 (locked decision №8): тайл ужат до switch (enabled) +
/// title/subtitle + badge; **тап → полноэкранный редактор**
/// (`openDnsServerEditor`). Инлайн-тюнер и иконки edit/reset/delete
/// переехали в редактор (Params/JSON + AppBar-actions).
///
/// §117 lifecycle (locked №7): `locked` (сервер реферится активным пресетом
/// ИЛИ routing-правилом с DNS-опцией) — enabled-switch заблокирован и
/// показывается включённым (build force-include), в subtitle
/// «used by <пресет/правило>» с замком.
class MergedServerTile extends StatelessWidget {
  const MergedServerTile({
    super.key,
    required this.entry,
    required this.onToggleEnabled,
    required this.onTap,
    this.onLongPressStart,
    this.liveGroup,
    this.dragIndex,
  });

  final ResolvedServer entry;
  final void Function(String tag, bool value) onToggleEnabled;

  /// Тап по тайлу — открыть редактор сервера.
  final void Function(String tag) onTap;

  /// §680 — long-press: контекстное меню (Delete) в точке нажатия.
  final void Function(String tag, Offset globalPosition)? onLongPressStart;

  /// §312 — live-состояние DNS-группы от ядра (SPEC 035); null = туннель
  /// down / ядро без метода / сервер не группа. Рисуется доп. строкой.
  final CcDnsGroup? liveGroup;

  /// §710 — индекс в `ReorderableListView`; задан → слева полоса
  /// `ReorderGrabStrip` (как у `DnsRuleTile`), null → тайл прежний.
  final int? dragIndex;

  @override
  Widget build(BuildContext context) {
    final type = entry.body['type']?.toString() ?? '';
    final addr = entry.body['server']?.toString() ?? '';
    final theme = Theme.of(context);
    final locked = entry.locked;
    // §117: force-include сборки → показываем ON. §680: лок ссылкой из
    // списка держит включённый сервер включённым; выключенный (состояние
    // до §680) остаётся выключенным, но включить его можно.
    final switchOn = entry.enabled || entry.forceIncluded;

    // Короткие labels (§044).
    final (String badgeText, Color badgeColor) = switch (entry.kind) {
      ServerKind.template => (
        getLocalText.s("Template"),
        theme.colorScheme.tertiary,
      ),
      ServerKind.preset => (
        getLocalText.s("Preset"),
        theme.colorScheme.primary,
      ),
      ServerKind.inline =>
        entry.isOverridden
            ? (
                getLocalText.s("Overridden"),
                theme.colorScheme.error.withValues(alpha: 0.9),
              )
            : (getLocalText.s("User"), theme.colorScheme.secondary),
    };

    // §312 — у группы вместо адреса: режим + число членов. §695 — членов,
    // которые реально есть в списке (тело шаблонной группы всегда полное).
    // §699 — группа с ключом `hosts`: «+hosts» в конце.
    final groupHosts = type == 'group' &&
        dnsListableTags(entry.body['hosts']).isNotEmpty;
    final groupInfo = type == 'group'
        ? ' · ${(entry.body['mode'] as String?) ?? 'stable'}'
              ' · ${entry.groupMembersInList}'
              // l10n-exempt: wire key `hosts`
              '${groupHosts ? ' · +hosts' : ''}'
        : '';
    // §699 — сервер `hosts`: число имён (`predefined`).
    final predefined = entry.body['predefined'];
    final names = predefined is Map ? predefined.length : 0;
    final hostsInfo = type == 'hosts'
        ? ' · ${names == 1 ? getLocalText.s("1 name") : getLocalText.plural("%d names", names)}'
        : '';
    final subtitleLine =
        '${entry.tag} · $type$groupInfo$hostsInfo${addr.isNotEmpty ? ' · $addr' : ''}'
        '${entry.presetLabel != null && entry.presetLabel!.isNotEmpty ? ' · ${entry.presetLabel}' : ''}';

    final longPress = onLongPressStart;
    final tile = GestureDetector(
      onLongPressStart: longPress == null
          ? null
          : (d) => longPress(entry.tag, d.globalPosition),
      child: Card(
      child: ListTile(
        onTap: () => onTap(entry.tag),
        leading: SizedBox(
          width: 40,
          child: Switch(
            // §117: locked-сервер build force-include'ит — показываем ON.
            value: switchOn,
            // §680: залоченный включённый — активный и ON (disabled Material
            // рисует серым, строка читалась как выключенная); тап объясняет
            // лок вместо переключения. §695 итерация 4 — членство в группе
            // выключению не мешает (держит только удаление).
            onChanged: entry.disableLocked && switchOn
                ? (_) => ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(SnackBar(
                    content: Text(getLocalText.s(
                      "Locked: used by %s. Remove the reference first.",
                      entry.disableLockedByLabel,
                    )),
                  ))
                // §695 — выключенную группу без живых членов не включаем:
                // сборка получила бы пустую группу.
                : entry.enableBlockedEmptyGroup
                ? (_) => ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(SnackBar(
                    content: Text(getLocalText.s(
                      "No members left in the list. Enable or add a member first.",
                    )),
                  ))
                : (v) => onToggleEnabled(entry.tag, v),
          ),
        ),
        title: Text(
          entry.description.isNotEmpty ? entry.description : entry.tag,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: switchOn
                ? null
                : theme.colorScheme.onSurfaceVariant,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              subtitleLine,
              style: TextStyle(
                fontSize: 11,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (locked)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.lock_outline,
                    size: 12,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 4),
                  // §680 — источников может быть несколько: длинная подпись
                  // переносится, а не переполняет строку.
                  Flexible(
                    child: Text(
                      getLocalText.s("used by %s", entry.lockedByLabel),
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            // §695 итерация 4 (лаунчер SPEC 212) — включённая группа, которую
            // сборка не выпустит: ни одного включённого члена.
            if (entry.emptiedInBuild)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 12,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      getLocalText.s(
                          "No enabled servers in this group: it is not written to the config."),
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            // §312 — live-состояние группы (pull на открытии экрана).
            if (liveGroup != null) _LiveGroupLine(liveGroup!),
          ],
        ),
        trailing: DnsBadge(badgeText, badgeColor),
      ),
      ),
    );

    if (dragIndex == null) return tile;
    // §710 — полоса 18px + горизонтальные margin 6+6 = 30px gutter слева.
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 30),
          child: tile,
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

/// §312 — компактная live-строка состояния DNS-группы (SPEC 035): текущая
/// цель + по каждому члену чистота/ошибки/RTT. Wrap — членов может быть
/// много; данные — снапшот на открытии экрана (решение №2, без таймера).
class _LiveGroupLine extends StatelessWidget {
  const _LiveGroupLine(this.g);
  final CcDnsGroup g;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        spacing: 10,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (g.current.isNotEmpty)
            Text(
              // l10n-exempt: compact live-status arrow
              '→ ${g.current}',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: cs.primary,
              ),
            ),
          for (final m in g.members)
            Text(
              _memberLabel(m),
              style: TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                color: m.clean ? cs.onSurfaceVariant : cs.error,
              ),
            ),
        ],
      ),
    );
  }

  /// `google ✓ 12ms ●` / `quad9 ✗2 (34s)`. Wire-теги и цифры — не переводим.
  String _memberLabel(CcDnsGroupMember m) {
    final b = StringBuffer(m.tag);
    if (m.clean) {
      b.write(' ✓'); // ✓
      if (m.lastRttMs > 0) b.write(' ${m.lastRttMs}ms');
      if (g.mode == 'fastest' && m.liveWins > 0) b.write(' w${m.liveWins}');
    } else {
      b.write(' ✗${m.liveErrors}'); // ✗N
      if (m.lastErrorAgeMs >= 0) {
        b.write(' (${(m.lastErrorAgeMs / 1000).round()}s)');
      }
    }
    if (m.current) b.write(' ●'); // ●
    return b.toString();
  }
}
