import 'package:flutter/material.dart';

import '../models/protocol_names.dart';
import '../services/l10n/locale_controller.dart';
import 'picker_search.dart';
import '../services/rule_target_servers.dart';
import '../models/direction.dart' show urltestModeEmoji;
import '../models/direction.dart' show UrltestMode;
import '../models/source_replace.dart' show ReplaceMode;

export '../services/rule_target_servers.dart';

/// Задача 790 — вид цели Servers справа от имени: протокол, «Tailscale»,
/// «<режим> · N» у группы (перед ним эмодзи режима, как в списке серверов;
/// название режима — как у лаунчера; N — число членов), «chain · N» (N —
/// позиции).
String ruleTargetKindText(RuleTargetServer s) => switch (s.kind) {
  RuleTargetKind.server => protocolName(s.protocol),
  // l10n-exempt: protocol name
  RuleTargetKind.tailscale => 'Tailscale',
  // Режим группы вместо «auto» (решение владельца 03.12.2026, названия —
  // как у лаунчера).
  RuleTargetKind.group => switch (s.mode) {
    final m? => '${_modeWord(m)} · ${s.count}',
    // l10n-exempt: group kind term, Latin in every locale (as 'Auto' on Home)
    null => 'auto · ${s.count}',
  },
  // l10n-exempt: chain kind term, Latin in every locale
  RuleTargetKind.chain => 'chain · ${s.count}',
  // 565F — папка или подписка, заменённая группой.
  RuleTargetKind.replace =>
    switch ((s.replaceMode, s.mode)) {
    (_, final m?) => '${_modeWord(m)} · ${s.count}',
    // l10n-exempt: replace mode term, Latin in every locale
    (ReplaceMode.both, _) => 'both · ${s.count}',
    // l10n-exempt: replace mode term, Latin in every locale
    _ => 'manual · ${s.count}',
  },
};

/// Название режима группы — как у лаунчера, латиницей во всех языках.
String _modeWord(UrltestMode m) => switch (m) {
  // l10n-exempt: group mode term, as in the launcher
  UrltestMode.fastest => 'fastest',
  // l10n-exempt: group mode term, as in the launcher
  UrltestMode.balancer => 'balancer',
  // l10n-exempt: group mode term, as in the launcher
  UrltestMode.hold => 'hold',
  // l10n-exempt: group mode term, as in the launcher
  UrltestMode.failover => 'failover',
};

/// Вид цели: значок режима группы (если есть) и текст.
class RuleTargetKindLabel extends StatelessWidget {
  const RuleTargetKindLabel(this.server, {super.key, required this.fontSize});

  final RuleTargetServer server;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    final mode = server.mode;
    final emoji = mode != null
        ? '${urltestModeEmoji(mode)} '
        : '';
    final style = TextStyle(fontSize: fontSize - 1, color: color);
    final kind = Text(
      '$emoji${ruleTargetKindText(server)}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (server.title == server.tag) return kind;
    // Своё имя группы сжимается первым: режим и число видны целиком.
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(server.tag,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
        ),
        Text(' · ', style: style),
        kind,
      ],
    );
  }
}

/// Раздел окна цели: Servers или источник; [head] — его группа (565F).
typedef TargetBranch = ({
  String? folder,
  RuleTargetServer? head,
  List<RuleTargetServer> servers,
});

/// Предел ширины компактного поля без [ServerAwareTargetField.width].
const double kDenseMaxWidth = 200;

/// Пункт меню пикера цели: значение и то, как его нарисовать в меню и в
/// закрытом поле.
class PickerEntry {
  const PickerEntry({required this.value, required this.child, this.search = ''});
  final String value;
  final Widget child;

  /// Текст пункта для поиска (подпись; пусто — ищем по [value]).
  final String search;
}

/// Поле цели с окном выбора по центру экрана (790): группы **System** (direct,
/// block, Reject, Resolve only — что есть у поля) и **Directions** раскрыты
/// всегда; **Servers (N)** и ветка на каждую папку свёрнуты, пока текущая цель
/// не в них. Папка или подписка, заменённая группой, сама выбирается строкой
/// ветки, стрелка раскрывает серверы папки.
///
/// [system] — служебные цели в порядке показа, [directions] — Направления и
/// показ неизвестной текущей цели.
class ServerAwareTargetField extends StatelessWidget {
  const ServerAwareTargetField({
    super.key,
    required this.value,
    required this.system,
    required this.directions,
    required this.servers,
    required this.onChanged,
    required this.dense,
    required this.label,
    required this.fontSize,
    this.width,
    this.blankWhenUnset = false,
  });

  final String value;
  final List<PickerEntry> system;
  final List<PickerEntry> directions;
  final List<RuleTargetServer> servers;
  final ValueChanged<String> onChanged;
  final bool dense;
  final String label;
  final double fontSize;
  final double? width;

  /// Цель вне пунктов — пустое поле вместо первого пункта
  /// ([OutboundPicker.blankWhenUnset]).
  final bool blankWhenUnset;

  /// Разделы серверов: Servers (имя null), затем источники в их порядке;
  /// [head] — группа, которой источник заменён.
  List<TargetBranch> get _branches {
    final byFolder = <String, List<RuleTargetServer>>{};
    for (final s in servers) {
      (byFolder[s.folderId] ??= []).add(s);
    }
    final root = byFolder.remove('');
    return [
      if (root != null) (folder: null, head: null, servers: root),
      for (final list in byFolder.values)
        (
          folder: list.first.folderName,
          head: list
              .where((s) => s.kind == RuleTargetKind.replace)
              .firstOrNull,
          servers: [
            for (final s in list)
              if (s.kind != RuleTargetKind.replace) s,
          ],
        ),
    ];
  }

  RuleTargetServer? get _server {
    for (final s in servers) {
      if (s.tag == value) return s;
    }
    return null;
  }

  Widget _closed(BuildContext context) {
    final s = _server;
    if (s != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              s.title,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: fontSize),
            ),
          ),
          Text(' · ', style: TextStyle(fontSize: fontSize)),
          Flexible(child: RuleTargetKindLabel(s, fontSize: fontSize)),
        ],
      );
    }
    final all = [...system, ...directions];
    for (final e in all) {
      if (e.value == value) return e.child;
    }
    return all.isNotEmpty && !blankWhenUnset
        ? all.first.child
        : const SizedBox.shrink();
  }

  Future<void> _open(BuildContext context) async {
    final current = GlobalKey();
    PickerItem entryItem(PickerEntry e) => PickerItem(
          search: [e.search.isNotEmpty ? e.search : e.value],
          build: (ctx) => PickerTargetRow(
            key: e.value == value ? current : null,
            selected: e.value == value,
            title: DefaultTextStyle.merge(
                style: TextStyle(fontSize: fontSize),
                child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: e.child)),
            onTap: () => Navigator.pop(ctx, e.value),
          ),
        );
    PickerItem serverItem(RuleTargetServer s) => PickerItem(
          search: [s.title, s.tag, ruleTargetKindText(s)],
          build: (ctx) => PickerTargetRow(
            key: s.tag == value ? current : null,
            selected: s.tag == value,
            title: Text(s.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: fontSize)),
            trailing: RuleTargetKindLabel(s, fontSize: fontSize),
            onTap: () => Navigator.pop(ctx, s.tag),
          ),
        );
    final branches = _branches;
    final systemItems = [for (final e in system) entryItem(e)];
    final directionItems = [for (final e in directions) entryItem(e)];
    final picked = await showPickerWindow<String>(
      context: context,
      builder: (ctx) => PickerWindow(
        title: getLocalText.s("Target"),
        current: current,
        sections: [
          PickerSection(title: getLocalText.s("System"), items: systemItems),
          PickerSection(
              title: getLocalText.s("Directions"), items: directionItems),
          for (final b in branches)
            PickerSection(
              title: b.folder ?? getLocalText.s("Servers"),
              items: [
                if (b.head case final h?) serverItem(h),
                for (final s in b.servers) serverItem(s),
              ],
            ),
        ],
        idle: [
          if (systemItems.isNotEmpty) ...[
            pickerSectionHeader(ctx, getLocalText.s("System")),
            for (final i in systemItems) i.build(ctx),
          ],
          if (directionItems.isNotEmpty) ...[
            pickerSectionHeader(ctx, getLocalText.s("Directions")),
            for (final i in directionItems) i.build(ctx),
          ],
          if (branches.isNotEmpty) const Divider(height: 9),
          for (final b in branches)
            PickerBranch(
              title: b.head?.title ??
                  (b.folder == null
                      ? getLocalText.s("Servers (%s)", '${b.servers.length}')
                      : '${b.folder} (${b.servers.length})'),
              folder: b.folder != null,
              expanded: b.servers.any((s) => s.tag == value),
              trailing: b.head == null
                  ? null
                  : RuleTargetKindLabel(b.head!, fontSize: fontSize),
              selected: b.head != null && b.head!.tag == value,
              selectedKey:
                  b.head != null && b.head!.tag == value ? current : null,
              onPick: b.head == null
                  ? null
                  : () => Navigator.pop(ctx, b.head!.tag),
              children: [for (final s in b.servers) serverItem(s).build(ctx)],
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
    if (picked != null && picked != value) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (!dense) {
      return InkWell(
        onTap: () => _open(context),
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            suffixIcon: const Icon(Icons.arrow_drop_down),
          ),
          child: DefaultTextStyle.merge(
            style: TextStyle(fontSize: fontSize),
            child: _closed(context),
          ),
        ),
      );
    }
    final field = InkWell(
      onTap: () => _open(context),
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: cs.outlineVariant)),
        ),
        child: Row(
          mainAxisSize: width != null ? MainAxisSize.max : MainAxisSize.min,
          children: [
            if (width != null)
              Expanded(child: _closed(context))
            else
              Flexible(child: _closed(context)),
            Icon(Icons.arrow_drop_down, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
    // Без ширины поле стоит в строке списка рядом с именем правила: длинное
    // имя сервера режется многоточием, а не распирает строку.
    return width != null
        ? SizedBox(width: width, child: field)
        : ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kDenseMaxWidth),
            child: field,
          );
  }
}
