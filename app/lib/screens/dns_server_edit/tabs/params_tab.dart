import 'package:flutter/material.dart';

import '../../../widgets/outbound_picker.dart';
import '../../../widgets/template_var_list.dart';
import '../../../services/dns/resolved_server.dart';
import '../edit_controller.dart';
import '../sections/server_form_section.dart';
import '../../../services/l10n/locale_controller.dart';

/// §117 задача 4 — Params tab редактора DNS-сервера. Состав по `kind`:
///
/// - общее: Description + Enabled (при locked — disabled, показан ON,
///   пометка «used by <пресет/правило>»);
/// - `template` → [TemplateVarListView] (vars: outbound/enum/dns_servers/…) —
///   перенос инлайн-тюнера с тайла, логика `varValues` без изменений;
///   §695 — под vars форма тела [ServerFormSection] (правка → override);
/// - `inline` → Tag (locked при edit existing) + Outbound (detour)
///   [OutboundPicker] → пишет/стирает `body['detour']` (inline-detour,
///   locked decision №10);
/// - `preset` → read-only пометка (параметры живут в редакторе пресета).
class DnsServerParamsTab extends StatelessWidget {
  const DnsServerParamsTab({super.key, required this.onSave});

  /// §695 — группа (по сохранённому состоянию), у которой в списке нет ни
  /// одного включённого члена.
  static bool _emptyGroup(DnsServerEditController c) {
    final r = c.resolved;
    return r != null && r.isGroup && r.groupLiveMembers == 0;
  }

  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final c = DnsServerEditScope.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return ListView(
      padding: EdgeInsets.fromLTRB(
          16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        if (c.kind == ServerKind.inline) ...[
          TextField(
            controller: c.tagCtrl,
            decoration: InputDecoration(
              labelText: getLocalText.s("Tag"),
              border: const OutlineInputBorder(),
              isDense: true,
              prefixIcon: const Icon(Icons.tag, size: 18),
              helperText: c.isNew
                  ? getLocalText.s("Unique id — referenced by DNS rules / resolvers")
                  // §117 задача 4b: rename каскадно обновляет все ссылки
                  // (DNS-правила, resolvers, domain_resolver'ы).
                  : getLocalText.s("Renaming updates all references automatically"),
            ),
          ),
          const SizedBox(height: 12),
        ],
        // §682 — у шаблонной/пресетной записи тег правится, но смена тега
        // сохраняет копию, а не переименовывает ссылку.
        if (c.kind != ServerKind.inline && !c.isNew) ...[
          TextField(
            controller: c.tagCtrl,
            decoration: InputDecoration(
              labelText: getLocalText.s("Tag"),
              border: const OutlineInputBorder(),
              isDense: true,
              prefixIcon: const Icon(Icons.tag, size: 18),
              helperText: getLocalText.s("Changing the tag creates a custom copy. The original server stays in the list."),
              helperMaxLines: 3,
            ),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: c.descCtrl,
          decoration: InputDecoration(
            labelText: getLocalText.s("Description"),
            border: const OutlineInputBorder(),
            isDense: true,
            prefixIcon: const Icon(Icons.label_outline, size: 18),
          ),
        ),
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(getLocalText.s("Enabled")),
          // §117 lifecycle (locked №7): реферимый сервер force-include'ится
          // build'ом — показываем ON, тоггл заблокирован.
          subtitle: c.locked
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_outline, size: 14, color: cs.primary),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(getLocalText.s("used by %s", c.lockedByLabel),
                          style: TextStyle(fontSize: 12, color: cs.primary)),
                    ),
                  ],
                )
              : null,
          // §680: лок ссылкой из списка держит включённый сервер включённым.
          value: c.enabled || c.forceIncluded,
          // §680: залоченный включённый — активный и ON; тап объясняет лок
          // SnackBar'ом вместо переключения (disabled рисовался серым).
          // §695 итерация 4 — членство в группе выключению не мешает.
          onChanged: c.disableLocked && (c.enabled || c.forceIncluded)
              ? (_) => ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(
                  content: Text(getLocalText.s(
                    "Locked: used by %s. Remove the reference first.",
                    c.disableLockedByLabel,
                  )),
                ))
              // §695 — выключенную группу без живых членов в списке не
              // включаем: сборка получила бы пустую группу.
              : !c.enabled && !c.forceIncluded && _emptyGroup(c)
              ? (_) => ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(
                  content: Text(getLocalText.s(
                    "No members left in the list. Enable or add a member first.",
                  )),
                ))
              : c.setEnabled,
        ),
        const Divider(),
        switch (c.kind) {
          // §695 — под vars та же форма тела, что у inline: правка тела
          // сохраняется override'ом (inline с тем же тегом). Detour у
          // шаблонного сервера — var `outbound` выше.
          ServerKind.template => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TemplateVarListView(
                  key: ValueKey('dns-edit-vars-${c.resolved?.tag ?? ''}'),
                  vars: c.vars,
                  model: c.varModel,
                  showSectionHeaders: false,
                  outboundOptions: c.outboundOptions,
                  outboundServers: c.targetServers,
                  dnsServerTags: c.dnsServerTags,
                  onChanged: c.setVarValue,
                ),
                // Тип вне формы (local) — правка только JSON-ом, а JSON у
                // шаблонной записи read-only: формы нет.
                if (c.serverMode != null) ...[
                  if (c.vars.isNotEmpty) const Divider(),
                  ServerFormSection(c: c),
                ],
              ],
            ),
          // §117 задача 4b: структурная форма (UDP/DoT/DoH + адрес/порт/
          // path/SNI/domain_resolver) + detour-пикер.
          ServerKind.inline => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ServerFormSection(c: c),
                // §319 — у ГРУППЫ нет своего транспорта: запросы несут её
                // участники, каждый со своим detour. Ядро принимает у
                // `type: group` только {servers, mode, error_ttl, win_ttl}
                // (kernel SPEC 033) и падает на лишнем ключе — поэтому
                // пикер для группы не рисуем вовсе.
                // §435 — у `tailscale` транспорт задаёт `endpoint` (узел
                // tailnet), поля `detour` у типа нет — пикер тоже прячем.
                // §699 — у `hosts` ответ локальный, dial-полей нет вовсе.
                if (!kDnsAddresslessModes.contains(c.serverMode))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 16, 0, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(getLocalText.s("Outbound (detour)"),
                            style: theme.textTheme.bodyLarge),
                        const SizedBox(height: 2),
                        Text(
                          getLocalText.s("Which direction carries DNS queries to this server. Direct — no detour key in the config."),
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 8),
                        OutboundPicker(
                          value: c.inlineDetour,
                          options: c.outboundOptions,
                          servers: c.targetServers,
                          allowReject: false,
                          onChanged: c.setInlineDetour,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ServerKind.preset => Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.push_pin_outlined, size: 16, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      getLocalText.s("Registered by preset \"%s\". Parameters are edited in the preset rule (Routing → Rules).", c.resolved?.presetLabel ?? ''),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
        },
        const SizedBox(height: 24),
        const Divider(),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: const Icon(Icons.save, size: 18),
          label: Text(c.savesAsCopy
              ? getLocalText.s("Save as copy")
              : getLocalText.s("Save")),
          onPressed: onSave,
        ),
      ],
    );
  }
}
