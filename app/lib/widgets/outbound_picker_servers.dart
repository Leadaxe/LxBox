import 'package:flutter/material.dart';

import '../screens/home/node_list_presenter.dart' show protoLabel;
import '../services/l10n/locale_controller.dart';
import '../services/rule_target_servers.dart';
import '../models/direction.dart' show urltestModeEmoji;

export '../services/rule_target_servers.dart';

/// Задача 790 — вид цели Servers справа от имени: протокол, «Tailscale»,
/// «auto · N» (перед ним значок режима — тот же эмодзи, что у группы в
/// списке серверов; N — число членов), «chain · N» (N — позиции).
String ruleTargetKindText(RuleTargetServer s) => switch (s.kind) {
  RuleTargetKind.server => protoLabel(s.protocol),
  // l10n-exempt: protocol name
  RuleTargetKind.tailscale => 'Tailscale',
  // l10n-exempt: group kind term, Latin in every locale (as 'Auto' on Home)
  RuleTargetKind.group => 'auto · ${s.count}',
  // l10n-exempt: chain kind term, Latin in every locale
  RuleTargetKind.chain => 'chain · ${s.count}',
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
    final emoji = server.kind == RuleTargetKind.group && mode != null
        ? '${urltestModeEmoji(mode)} '
        : '';
    return Text(
      '$emoji${ruleTargetKindText(server)}',
      style: TextStyle(fontSize: fontSize - 1, color: color),
    );
  }
}

/// Предел ширины компактного поля без [ServerAwareTargetField.width].
const double kDenseMaxWidth = 200;

/// Пункт меню пикера цели: значение и то, как его нарисовать в меню и в
/// закрытом поле.
class PickerEntry {
  const PickerEntry({required this.value, required this.child});
  final String value;
  final Widget child;
}

/// Поле цели с меню, в котором раздел «Servers (N)» раскрывается на месте
/// (стандартный `DropdownButton` так не умеет).
///
/// [entries] — обычные пункты до раздела (direct, Направления, block и
/// показ неизвестной текущей цели), [tail] — после раздела (Reject, Resolve
/// only).
class ServerAwareTargetField extends StatelessWidget {
  const ServerAwareTargetField({
    super.key,
    required this.value,
    required this.entries,
    required this.tail,
    required this.servers,
    required this.onChanged,
    required this.dense,
    required this.label,
    required this.fontSize,
    this.width,
  });

  final String value;
  final List<PickerEntry> entries;
  final List<PickerEntry> tail;
  final List<RuleTargetServer> servers;
  final ValueChanged<String> onChanged;
  final bool dense;
  final String label;
  final double fontSize;
  final double? width;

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
              s.tag,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: fontSize),
            ),
          ),
          Text(' · ', style: TextStyle(fontSize: fontSize)),
          RuleTargetKindLabel(s, fontSize: fontSize),
        ],
      );
    }
    for (final e in [...entries, ...tail]) {
      if (e.value == value) return e.child;
    }
    return entries.isNotEmpty ? entries.first.child : const SizedBox.shrink();
  }

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final rect = Rect.fromPoints(
      box.localToGlobal(Offset.zero, ancestor: overlay),
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
    );
    final picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
      constraints: BoxConstraints(minWidth: rect.width),
      initialValue: value,
      items: [
        for (final e in entries)
          PopupMenuItem<String>(value: e.value, child: e.child),
        const PopupMenuDivider(),
        ServersMenuSection(
          servers: servers,
          selected: value,
          fontSize: fontSize,
        ),
        if (tail.isNotEmpty) const PopupMenuDivider(),
        for (final e in tail)
          PopupMenuItem<String>(value: e.value, child: e.child),
      ],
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

/// Раздел «Servers (N)» меню: свёрнут, пока текущая цель не в нём; тап по
/// заголовку раскрывает список на месте, меню не закрывается.
class ServersMenuSection extends PopupMenuEntry<String> {
  const ServersMenuSection({
    super.key,
    required this.servers,
    required this.selected,
    required this.fontSize,
  });

  final List<RuleTargetServer> servers;
  final String selected;
  final double fontSize;

  @override
  double get height => kMinInteractiveDimension;

  @override
  bool represents(String? value) => servers.any((s) => s.tag == value);

  @override
  State<ServersMenuSection> createState() => _ServersMenuSectionState();
}

class _ServersMenuSectionState extends State<ServersMenuSection> {
  late bool _expanded = widget.represents(widget.selected);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final header = InkWell(
      onTap: () => setState(() => _expanded = !_expanded),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(
                _expanded ? Icons.expand_more : Icons.chevron_right,
                size: 20,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                getLocalText.s("Servers (%s)", '${widget.servers.length}'),
                style: TextStyle(
                  fontSize: widget.fontSize,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!_expanded) return header;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        for (final s in widget.servers)
          InkWell(
            onTap: () => Navigator.of(context).pop(s.tag),
            child: Container(
              color: s.tag == widget.selected ? theme.highlightColor : null,
              constraints: const BoxConstraints(
                minHeight: kMinInteractiveDimension,
              ),
              padding: const EdgeInsets.only(left: 36, right: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      s.tag,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: widget.fontSize),
                    ),
                  ),
                  const SizedBox(width: 12),
                  RuleTargetKindLabel(s, fontSize: widget.fontSize),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
