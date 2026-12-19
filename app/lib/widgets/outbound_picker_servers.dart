import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';
import 'picker_search.dart';
import '../services/rule_target_servers.dart';
import '../models/direction.dart' show urltestModeEmoji;
import '../models/direction.dart' show UrltestMode;

export '../services/rule_target_servers.dart';

/// Задача 790 — вид цели Servers справа от имени: протокол, «Tailscale»,
/// «<режим> · N» у группы (перед ним эмодзи режима, как в списке серверов;
/// название режима — как у лаунчера; N — число членов), «chain · N» (N —
/// позиции).
String ruleTargetKindText(RuleTargetServer s) => switch (s.kind) {
  RuleTargetKind.server => ruleTargetProtocolName(s.protocol),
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
};

/// Протокол сервера привычным написанием (решение владельца 03.12.2026,
/// набор — как у лаунчера, `configtypes` d8895c77): VLESS, Hysteria2,
/// OpenConnect, MASQUE… Неизвестный тип — заглавными.
String ruleTargetProtocolName(String type) =>
    _protocolNames[type.toLowerCase()] ?? type.toUpperCase();

// l10n-exempt: protocol names, Latin in every locale
const _protocolNames = <String, String>{
  'anytls': 'AnyTLS',
  'http': 'HTTP',
  'hysteria': 'Hysteria',
  'hysteria2': 'Hysteria2',
  'masque': 'MASQUE',
  'naive': 'Naive',
  'openconnect': 'OpenConnect',
  'openvpn': 'OpenVPN',
  'openvpn-client': 'OpenVPN',
  'shadowsocks': 'Shadowsocks',
  'shadowtls': 'ShadowTLS',
  'socks': 'SOCKS',
  'ssh': 'SSH',
  'tailscale': 'Tailscale',
  'trojan': 'Trojan',
  'trusttunnel': 'TrustTunnel',
  'tuic': 'TUIC',
  'vless': 'VLESS',
  'vmess': 'VMess',
  'wireguard': 'WireGuard',
  'awg': 'AmneziaWG',
  'amneziawg': 'AmneziaWG',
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
    final emoji = server.kind == RuleTargetKind.group && mode != null
        ? '${urltestModeEmoji(mode)} '
        : '';
    return Text(
      '$emoji${ruleTargetKindText(server)}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: fontSize - 1, color: color),
    );
  }
}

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

/// Служебный ответ меню цели: 🔍 в строке «Servers (N)» — открыть поиск.
const String _kSearchTargets = '\u0000search';

/// Поле цели правила или detour DNS с двухуровневым меню (решение владельца
/// 03.12.2026, паритет с лаунчером SPEC 205 §10): группы **System** (direct,
/// block, Reject, Resolve only — что есть у поля) и **Directions** раскрыты
/// всегда и не сворачиваются; **Servers (N)** свёрнута, пока текущая цель не
/// в ней, и раскрывается на месте (стандартный `DropdownButton` так не
/// умеет). Без серверов группы Servers нет. За ней — такая же свёрнутая ветка
/// на каждую папку, как в выборе detour (владелец, 19.12.2026).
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

  /// Разделы серверов: Servers (имя null), затем папки в порядке источников.
  List<({String? folder, List<RuleTargetServer> servers})> get _branches {
    final byFolder = <String, List<RuleTargetServer>>{};
    for (final s in servers) {
      (byFolder[s.folderId] ??= []).add(s);
    }
    final root = byFolder.remove('');
    return [
      if (root != null) (folder: null, servers: root),
      for (final list in byFolder.values)
        (folder: list.first.folderName, servers: list),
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
              s.tag,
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
    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final branches = _branches;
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
        if (system.isNotEmpty) ...[
          _groupHeader(context, getLocalText.s("System")),
          for (final e in system) _item(e),
        ],
        if (directions.isNotEmpty) ...[
          if (system.isNotEmpty) const PopupMenuDivider(),
          _groupHeader(context, getLocalText.s("Directions")),
          for (final e in directions) _item(e),
        ],
        if (servers.isNotEmpty) ...[
          const PopupMenuDivider(),
          for (final (i, b) in branches.indexed)
            ServersMenuSection(
              servers: b.servers,
              folder: b.folder,
              // Поиск общий на все цели — в первой строке раздела.
              search: i == 0,
              selected: value,
              fontSize: fontSize,
            ),
        ],
      ],
    );
    if (picked == _kSearchTargets) {
      if (!context.mounted) return;
      return _search(context);
    }
    if (picked != null && picked != value) onChanged(picked);
  }

  /// Поиск по всем целям меню — общий лист выбора узла с открытым полем:
  /// разделы System / Directions / Servers те же, что в меню.
  Future<void> _search(BuildContext context) async {
    PickerItem entryItem(PickerEntry e) => PickerItem(
          search: [e.search.isNotEmpty ? e.search : e.value],
          build: (ctx) => ListTile(
            dense: true,
            selected: e.value == value,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: DefaultTextStyle.merge(
                style: TextStyle(fontSize: fontSize), child: e.child),
            onTap: () => Navigator.pop(ctx, e.value),
          ),
        );
    PickerItem serverItem(RuleTargetServer s) => PickerItem(
          search: [s.tag, ruleTargetKindText(s)],
          build: (ctx) => ListTile(
            dense: true,
            selected: s.tag == value,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: Row(
              children: [
                Expanded(
                  child: Text(s.tag,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: fontSize)),
                ),
                const SizedBox(width: 12),
                RuleTargetKindLabel(s, fontSize: fontSize),
              ],
            ),
            onTap: () => Navigator.pop(ctx, s.tag),
          ),
        );
    final picked = await showPickerSheet<String>(
      context: context,
      builder: (ctx) => SearchablePickerSheet(
        title: getLocalText.s("Target"),
        startSearching: true,
        sections: [
          PickerSection(
              title: getLocalText.s("System"),
              items: [for (final e in system) entryItem(e)]),
          PickerSection(
              title: getLocalText.s("Directions"),
              items: [for (final e in directions) entryItem(e)]),
          for (final b in _branches)
            PickerSection(
                title: b.folder ?? getLocalText.s("Servers"),
                items: [for (final s in b.servers) serverItem(s)]),
        ],
      ),
    );
    if (picked != null && picked != value) onChanged(picked);
  }

  /// Пункт группы — с отступом под заголовком группы.
  PopupMenuItem<String> _item(PickerEntry e) => PopupMenuItem<String>(
    value: e.value,
    padding: const EdgeInsets.only(left: 36, right: 12),
    child: e.child,
  );

  /// Заголовок несворачиваемой группы: не выбирается.
  PopupMenuItem<String> _groupHeader(BuildContext context, String title) {
    final cs = Theme.of(context).colorScheme;
    return PopupMenuItem<String>(
      enabled: false,
      height: 32,
      child: Text(
        title,
        style: TextStyle(
          fontSize: fontSize - 1,
          fontWeight: FontWeight.w600,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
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

/// Раздел «Servers (N)» меню или ветка папки «📁 имя (N)»: свёрнут, пока текущая цель не в нём; тап по
/// заголовку раскрывает список на месте, меню не закрывается.
class ServersMenuSection extends PopupMenuEntry<String> {
  const ServersMenuSection({
    super.key,
    required this.servers,
    required this.selected,
    required this.fontSize,
    this.folder,
    this.search = true,
  });

  final List<RuleTargetServer> servers;

  /// Имя папки; null — раздел Servers.
  final String? folder;

  /// Кнопка поиска по всем целям в строке заголовка.
  final bool search;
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
              if (widget.folder != null) ...[
                Icon(Icons.folder_outlined,
                    size: 18, color: cs.onSurfaceVariant),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  switch (widget.folder) {
                    null => getLocalText.s(
                        "Servers (%s)", '${widget.servers.length}'),
                    final name => '$name (${widget.servers.length})',
                  },
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: widget.fontSize,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              // Поиск по всем целям: меню закрывается, открывается лист
              // выбора с полем поиска (общий для окон выбора узла).
              if (widget.search)
                IconButton(
                  key: const ValueKey('target-servers-search'),
                  tooltip: getLocalText.s("Search"),
                  visualDensity: VisualDensity.compact,
                  icon:
                      Icon(Icons.search, size: 20, color: cs.onSurfaceVariant),
                  onPressed: () => Navigator.of(context).pop(_kSearchTargets),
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
