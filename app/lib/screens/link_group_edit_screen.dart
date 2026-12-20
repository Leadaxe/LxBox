// Фича 033 (задача 782 W3) — экран группы из ссылок «Auto group · <tag>».
//
// Образец — экран цепочки хопов ([chain_edit_screen.dart]): Navigator.push,
// PopScope back-guard (Save/Keep/Discard), AppBar save; поле имени, Enabled,
// список строк с grab-strip и ✕. Режим и параметры автовыбора — как у
// двойника Направления (общая сетка [ModeGrid], Tolerance только в fastest,
// поля пула только в load balance pool). Удаление — ⋮ → «Delete auto group».
//
// Строка члена — ссылка: значок вида, имя цели, место; ⚠ у члена, который
// не разрешается сейчас или выпал на последней сборке
// (`group_member_dropped`, сопоставление — [linkGroupMemberName] и финальные
// теги цели).

import 'package:flutter/material.dart';

import '../config/consts.dart';
import '../controllers/subscription_controller.dart';
import '../models/auto_select.dart';
import '../models/config_node.dart';
import '../models/direction.dart';
import '../models/link_group.dart';
import '../models/node_link.dart';
import '../models/node_warning.dart';
import '../models/server_list.dart';
import '../models/source_chain.dart';
import '../services/builder/link_group_build.dart'
    show kGroupEmptyCode, linkGroupMemberName, linkGroupsReferencing;
import '../services/builder/node_link_pool.dart' show nodeLinkDisplay;
import '../services/builder/node_link_resolve.dart';
import '../services/builder/server_list_build.dart'
    show kGroupMemberDroppedCode;
import '../services/l10n/locale_controller.dart';
import '../services/settings_storage.dart' show LinkGroupDeleteImpact;
import '../services/link_groups/link_group_texts.dart';
import '../services/tag_resolver.dart';
import '../services/link_groups/link_group_graph.dart';
import '../services/node_link_address.dart'
    show containerNodes, containerRawTags;
import '../widgets/delete_retarget_dialog.dart';
import 'link_group/member_filter_dialog.dart';
import '../widgets/adaptive_field_row.dart';
import '../widgets/emoji_picker_button.dart';
import '../widgets/focus_safe_tab_bar_view.dart';
import '../widgets/outbound_picker.dart' show OutboundOption;
import 'routing_screen/routing_screen_helpers.dart' show RoutingHelpers;
import '../widgets/link_group_member_picker.dart';
import '../widgets/reorder_grab_strip.dart';
import '../widgets/ui_helpers.dart';
import '../widgets/urltest_idle_hint.dart';
import '../widgets/urltest_mode_picker.dart';

/// Результат экрана: сохранённая группа или удаление.
class LinkGroupEditResult {
  const LinkGroupEditResult._(
      {this.saved, this.wasDeleted = false, this.deleteTarget = 'vpn-1'});

  final LinkGroup? saved;
  final bool wasDeleted;

  /// Задача 783 — цель замены для правил, `route_final` и DNS, выбранная в
  /// подтверждении удаления (vpn-1, если выбора не было).
  final String deleteTarget;

  factory LinkGroupEditResult.saved(LinkGroup g) =>
      LinkGroupEditResult._(saved: g);
  factory LinkGroupEditResult.deleted([String target = 'vpn-1']) =>
      LinkGroupEditResult._(wasDeleted: true, deleteTarget: target);
}

/// Где группа стоит: подтверждение удаления называет эти места.
typedef LinkGroupUsage = ({
  List<String> directions,
  List<String> chains,
  List<String> groups,
});

class LinkGroupEditScreen extends StatefulWidget {
  const LinkGroupEditScreen({
    super.key,
    required this.initial,
    this.entries = const [],
    this.directions = const [],
    this.chains = const [],
    this.groups = const [],
    this.pool,
    this.config = const ParsedConfig.empty(),
    this.buildWarnings = const [],
    this.takenTags = const [],
    this.deleteImpact,
    this.hydrate,
  });

  final LinkGroup initial;

  /// Источники — дерево выбора члена и место строки-ссылки.
  final List<SubscriptionEntry> entries;
  final List<Direction> directions;
  final List<SourceChain> chains;

  /// Все группы хранения (с этой): узлы дерева и граф колец.
  final List<LinkGroup> groups;

  /// Пул ссылок (`computeNodeLinkPool`): финальные теги, раскрытие
  /// контейнеров.
  final NodeLinkTargets? pool;

  /// Последний собранный конфиг: Направления, включившие группу, и detour.
  final ParsedConfig config;

  /// Коды последней сборки, адресованные этой группе.
  final List<NodeWarning> buildWarnings;

  /// Корневые теги, занятые другими (серверы, цепочки, группы, Направления).
  final List<String> takenTags;

  /// Что удаление задевает: правила, `route_final` и DNS переходят на
  /// выбранную цель (задача 783), detour сбрасывается в None — подтверждение
  /// называет это. null — нечего называть.
  final Future<LinkGroupDeleteImpact> Function()? deleteImpact;

  /// Догрузка узлов подписки из кэша (`SubscriptionController.ensureHydrated`):
  /// у выключенной до старта подписки узлов в памяти нет (§652), и окно
  /// фильтра не показало бы её выключенные узлы. null — не догружать.
  final Future<void> Function(SubscriptionEntry entry)? hydrate;

  @override
  State<LinkGroupEditScreen> createState() => _LinkGroupEditScreenState();
}

class _LinkGroupEditScreenState extends State<LinkGroupEditScreen>
    with SnackHelper, SingleTickerProviderStateMixin {
  /// W6 — вкладки Settings / Members · N (по образцу экрана узла).
  late final TabController _tabs;

  late final TextEditingController _tagCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _intervalCtrl;
  late final TextEditingController _toleranceCtrl;
  late final TextEditingController _idleCtrl;
  late final TextEditingController _poolCtrl;
  late final TextEditingController _poolToleranceCtrl;
  late bool _enabled;
  late bool _interrupt;
  late UrltestMode _mode;
  late Set<StickyHashKey> _sticky;
  /// `sticky_hash` как записан, если в нём есть элементы без чипа.
  late List<String> _stickyAsRead;
  late List<GroupMember> _members;

  /// Снимок «как открыли» в той же нормализации, что [_snapshot].
  late final LinkGroup _initialSnapshot;

  @override
  void initState() {
    super.initState();
    final g = widget.initial;
    final p = g.params;
    _tagCtrl = TextEditingController(text: g.tag);
    _urlCtrl = TextEditingController(text: p.url);
    _intervalCtrl = TextEditingController(text: p.interval);
    _toleranceCtrl = TextEditingController(text: '${p.tolerance}');
    _idleCtrl = TextEditingController(text: p.idleTimeout);
    _poolCtrl = TextEditingController(text: '${p.pool}');
    _poolToleranceCtrl = TextEditingController(text: '${p.poolTolerance}');
    _enabled = g.enabled;
    _interrupt = p.interruptExistConnections;
    _mode = p.mode;
    _sticky = p.stickyHash.toSet();
    _stickyAsRead = p.stickyAsRead;
    _members = [...g.members];
    // Новая группа без участников открывается на Members.
    _tabs = TabController(
        length: 2, vsync: this, initialIndex: g.members.isEmpty ? 1 : 0);
    for (final c in _ctrls) {
      c.addListener(_onChange);
    }
    _initialSnapshot = _snapshot();
  }

  List<TextEditingController> get _ctrls => [
        _tagCtrl,
        _urlCtrl,
        _intervalCtrl,
        _toleranceCtrl,
        _idleCtrl,
        _poolCtrl,
        _poolToleranceCtrl,
      ];

  @override
  void dispose() {
    _tabs.dispose();
    for (final c in _ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  void _onChange() => setState(() {});

  String _text(TextEditingController c, String fallback) {
    final v = c.text.trim();
    return v.isEmpty ? fallback : v;
  }

  /// Группа из полей формы — в той же нормализации, что хранение (пустое
  /// поле — умолчание, числа клэмпятся), иначе dirty-проверка лгала бы.
  LinkGroup _snapshot() {
    const d = AutoSelectParams();
    return widget.initial.copyWith(
      tag: _tagCtrl.text.trim(),
      enabled: _enabled,
      members: _members,
      params: AutoSelectParams(
        url: _text(_urlCtrl, d.url),
        interval: _text(_intervalCtrl, d.interval),
        tolerance: clampDirectionTolerance(
            int.tryParse(_toleranceCtrl.text.trim()) ?? d.tolerance),
        idleTimeout: _text(_idleCtrl, d.idleTimeout),
        mode: _mode,
        pool: clampDirectionPool(int.tryParse(_poolCtrl.text.trim()) ?? d.pool),
        poolTolerance: clampPoolTolerance(
            int.tryParse(_poolToleranceCtrl.text.trim()) ?? d.poolTolerance),
        stickyHash:
            StickyHashKey.values.where(_sticky.contains).toList(),
        stickyAsRead: _stickyAsRead,
        interruptExistConnections: _interrupt,
      ),
    );
  }

  bool _isDirty() => _snapshot() != _initialSnapshot;

  /// Причина, по которой имя не годится; null — годится.
  String? _tagError() {
    final code = directionTagConflict(_tagCtrl.text, widget.takenTags);
    return switch (code) {
      null => null,
      'empty' => getLocalText.s("Tag cannot be empty"),
      'reserved' => getLocalText.s("This tag is reserved by the config"),
      'duplicate' => getLocalText.s(
          "This name is already taken by a server, chain, group or direction"),
      _ => getLocalText.s("This tag collides with an auto twin (<tag>-auto)"),
    };
  }

  Future<void> _handleBack() async {
    if (!_isDirty()) {
      Navigator.pop(context);
      return;
    }
    final action =
        await showUnsavedChangesDialog(context, canSave: _tagError() == null);
    if (!mounted) return;
    if (action == 'save') {
      _save();
    } else if (action == 'discard') {
      Navigator.pop(context);
    }
  }

  void _save() {
    final error = _tagError();
    if (error != null) {
      showSnack(error);
      return;
    }
    Navigator.pop(context, LinkGroupEditResult.saved(_snapshot()));
  }

  Future<void> _delete() async {
    final result = await confirmLinkGroupDelete(
      context,
      tag: widget.initial.tag,
      directions: widget.directions,
      chains: widget.chains,
      groups: widget.groups,
      config: widget.config,
      deleteImpact: widget.deleteImpact,
    );
    if (result != null && mounted) Navigator.pop(context, result);
  }

  Map<String, List<String>> _graph() => linkGroupGraph(
        lists: [for (final e in widget.entries) e.list],
        groups: [
          for (final g in widget.groups)
            if (g.tag == widget.initial.tag) _snapshot() else g,
        ],
        chains: widget.chains,
        pool: widget.pool,
      );

  /// Догрузка узлов подписок [entries] из кэша ([LinkGroupEditScreen.hydrate]):
  /// одна точка для дерева выбора и окна фильтра. Выключенная до старта
  /// подписка узлов в памяти не держит (§652) — без этого её ветка дерева и
  /// окно пусты. Включённые уже догружены стартом: вызов для них — no-op.
  Future<void> _hydrate(Iterable<SubscriptionEntry> entries) async {
    final hydrate = widget.hydrate;
    if (hydrate == null) return;
    for (final e in entries) {
      if (e.list is SubscriptionServers && e.list.nodes.isEmpty) {
        await hydrate(e);
      }
    }
  }

  Future<void> _addMember() async {
    await _hydrate(widget.entries);
    if (!mounted) return;
    final tree = buildLinkGroupPickTree(
      group: _snapshot().copyWith(tag: widget.initial.tag),
      entries: widget.entries,
      directions: widget.directions,
      chains: widget.chains,
      groups: widget.groups,
      pool: widget.pool,
      graph: _graph(),
    );
    var picked = await showLinkGroupMemberPicker(context, tree: tree);
    if (picked == null || !mounted) return;
    // 033 P11 — контейнер добавляется через окно фильтра имени.
    if (picked.type.isContainer) {
      picked = await _openFilterDialog(picked, editing: false);
      if (picked == null || !mounted) return;
    }
    if (_members.contains(picked)) return;
    setState(() => _members = [..._members, picked!]);
  }

  /// 033 P11 — окно «Nodes from <имя>» для члена-контейнера [m].
  Future<GroupMember?> _openFilterDialog(GroupMember m,
      {required bool editing}) async {
    final id = m.link.folderId;
    await _hydrate([
      for (final e in widget.entries)
        if (e.list.id == id) e,
    ]);
    if (!mounted) return null;
    return showGroupMemberFilterDialog(
      context,
      member: m,
      containerName: _containerName(id),
      pool: widget.pool?.containerNodes(id),
      off: _offTags(id),
      editing: editing,
    );
  }

  /// Тап по строке члена-контейнера: правка фильтра. Результат, равный
  /// другой строке, сливается с ней: полностью одинаковый член дважды не
  /// стоит (остаётся строка, что выше).
  Future<void> _editMember(int i) async {
    final m = _members[i];
    final next = await _openFilterDialog(m, editing: true);
    if (next == null || !mounted || next == m) return;
    setState(() {
      final list = [..._members];
      final other = list.indexOf(next);
      if (other < 0) {
        list[i] = next;
      } else if (other < i) {
        list.removeAt(i);
      } else {
        list
          ..[i] = next
          ..removeAt(other);
      }
      _members = list;
    });
  }

  /// Итоговые теги выключенных узлов контейнера [id] (в пул не входят):
  /// строка окна «· K off».
  List<String> _offTags(String id) {
    final l = _container(id);
    if (l == null || l is UserServer) return const [];
    final raw = containerRawTags(l);
    return [
      for (final n in containerNodes(l))
        if (raw[n] case final String r when r.isNotEmpty)
          if (!l.enabled ||
              widget.pool?.finalOf(NodeLink(folderId: id, tag: r)) == null)
            if (!n.isGroup) TagResolver.displayTag(l.tagPrefix, n.tag),
    ];
  }

  /// 033 P11 — узлы члена-контейнера после фильтра по пулу экрана; `null` —
  /// регулярка невалидна.
  List<String>? _containerMatched(GroupMember m) =>
      m.filterTags(widget.pool?.containerNodes(m.link.folderId) ?? const []);

  /// Вторая строка члена-контейнера: «only re» / «except re» / «all nodes»
  /// и число узлов после фильтра.
  String _containerDetail(GroupMember m) {
    final what = !m.hasFilter
        ? getLocalText.s("all nodes")
        : (m.invert
            ? getLocalText.s("except %s", m.filter)
            : getLocalText.s("only %s", m.filter));
    final matched = _containerMatched(m);
    if (matched == null) return what;
    return '$what · ${getLocalText.plural("%d nodes", matched.length)}';
  }

  void _removeMember(int i) =>
      setState(() => _members = [..._members]..removeAt(i));

  /// `onReorderItem`: newIndex уже приведён к списку без перетаскиваемого.
  void _reorderMember(int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;
    setState(() {
      final next = [..._members];
      next.insert(newIndex, next.removeAt(oldIndex));
      _members = next;
    });
  }

  // ── Строка-ссылка ──

  ServerList? _container(String id) {
    for (final e in widget.entries) {
      if (e.list.id == id) return e.list;
    }
    return null;
  }

  String _containerName(String id) {
    for (final e in widget.entries) {
      if (e.list.id == id) return e.displayName;
    }
    return id;
  }

  /// Значок, имя и место члена.
  (IconData, String, String) _describe(GroupMember m) {
    final link = m.link;
    switch (m.type) {
      case GroupMemberType.direction:
        for (final d in widget.directions) {
          if (d.tag == link.tag) {
            return (Icons.alt_route, d.displayLabel, getLocalText.s("Direction"));
          }
          if (d.autoTag == link.tag) {
            return (
              Icons.alt_route,
              getLocalText.s("%s · auto", d.displayLabel),
              getLocalText.s("Direction")
            );
          }
        }
        return (Icons.alt_route, link.tag, getLocalText.s("Direction"));
      case GroupMemberType.folder:
        return (
          Icons.folder_outlined,
          _containerName(link.folderId),
          getLocalText.s("Folder · %s", _containerDetail(m))
        );
      case GroupMemberType.subscription:
        return (
          Icons.cloud_outlined,
          _containerName(link.folderId),
          getLocalText.s("Subscription · %s", _containerDetail(m))
        );
      case GroupMemberType.node:
        if (link.isRoot) {
          if (link.tag == kDirectOutboundTag) {
            return (Icons.north_east, link.tag, getLocalText.s("Built-in"));
          }
          if (widget.chains.any((c) => c.tag == link.tag)) {
            return (Icons.route, link.tag, getLocalText.s("Hop chain"));
          }
          if (widget.groups.any((g) => g.tag == link.tag)) {
            return (Icons.hub_outlined, link.tag, getLocalText.s("Auto group"));
          }
          return (Icons.dns_outlined, link.tag, getLocalText.s("Server"));
        }
        final name = nodeLinkDisplay(link, widget.pool,
            lists: [for (final e in widget.entries) e.list]);
        final c = _container(link.folderId);
        final place = c is SubscriptionServers
            ? getLocalText.s("Subscription · %s", _containerName(link.folderId))
            : getLocalText.s("Folder · %s", _containerName(link.folderId));
        return (Icons.dns_outlined, name, place);
    }
  }

  /// Ссылка разрешается сейчас (по пулу и спискам экрана).
  bool _resolves(GroupMember m) {
    final link = m.link;
    switch (m.type) {
      case GroupMemberType.direction:
        return widget.directions.any((d) =>
            d.tag == link.tag || (d.auto != null && d.autoTag == link.tag));
      case GroupMemberType.folder:
        return _container(link.folderId) is FolderServers;
      case GroupMemberType.subscription:
        return _container(link.folderId) is SubscriptionServers;
      case GroupMemberType.node:
        if (link.isRoot) {
          if (link.tag == kDirectOutboundTag) return true;
          if (widget.chains.any((c) => c.tag == link.tag)) return true;
          if (widget.groups.any((g) => g.tag == link.tag)) return true;
          if (widget.pool?.finalOf(link) != null) return true;
          // Выключенный одиночный сервер в пуле не виден, но ссылка цела.
          for (final e in widget.entries) {
            final l = e.list;
            if (l is UserServer &&
                l.nodes.any((n) =>
                    TagResolver.displayTag(l.tagPrefix, n.tag) == link.tag)) {
              return true;
            }
          }
          return false;
        }
        final c = _container(link.folderId);
        if (c == null) return false;
        return widget.pool?.finalOf(link) != null ||
            c.nodes.any((n) => n.tag == link.tag) ||
            (c is FolderServers &&
                c.members.any((fm) => fm.node?.tag == link.tag));
    }
  }

  /// Имена выпавших на последней сборке членов.
  Set<String> _droppedNames() => {
        for (final w in widget.buildWarnings)
          if (w is RegistryWarning && w.code == kGroupMemberDroppedCode)
            w.params['member']?.toString() ?? '',
      };

  bool get _builtEmpty => widget.buildWarnings
      .any((w) => w is RegistryWarning && w.code == kGroupEmptyCode);

  /// ⚠ строки: null — член в порядке.
  String? _memberIssue(GroupMember m, Map<String, List<String>> graph,
      Set<String> dropped) {
    if (!_resolves(m)) return getLocalText.s("Not found");
    if (m.type.isContainer && m.hasFilter) {
      final matched = _containerMatched(m);
      if (matched == null) return getLocalText.s("Invalid filter");
      if (matched.isEmpty) return getLocalText.s("No nodes match now");
    }
    final targets = linkGroupMemberTargets(m, widget.pool);
    final name = linkGroupMemberName(m,
        containerName: m.type.isContainer
            ? (widget.pool?.containerName(m.link.folderId) ?? '')
            : '');
    final hit = linkGroupMemberLeftOut(m, name, targets, dropped);
    final back = linkLeadsBack(targets, widget.initial.tag, graph);
    if (back) return getLocalText.s("Leads back to this group");
    if (hit) return getLocalText.s("Left out of the last build");
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tagError = _tagError();
    final dirty = _isDirty();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(getLocalText.s("Auto group · %s", _tagCtrl.text)),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _handleBack,
          ),
          actions: [
            IconButton(
              tooltip: getLocalText.s("Save"),
              icon: Icon(Icons.check,
                  color: tagError != null
                      ? cs.onSurfaceVariant.withValues(alpha: 0.4)
                      : (dirty ? cs.primary : cs.onSurfaceVariant)),
              onPressed: tagError == null ? _save : null,
            ),
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'delete') _delete();
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'delete',
                  child: Text(getLocalText.s("Delete auto group"),
                      style: TextStyle(color: cs.error)),
                ),
              ],
            ),
          ],
          bottom: TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: getLocalText.s("Settings")),
              Tab(
                  key: const ValueKey('link-group-tab-members'),
                  text: getLocalText.s("Members · %s", '${_members.length}')),
            ],
          ),
        ),
        // Плашка состояния — над вкладками, видна на обеих.
        body: Column(
          children: [
            // Без участников «ни один не жив» неверно: пустое состояние на
            // Members объясняет сам.
            if (_builtEmpty && _members.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: _banner(
                    cs,
                    getLocalText.s(
                        "Not in the last build: none of its members is live.")),
              ),
            Expanded(
              child: FocusSafeTabBarView(
                controller: _tabs,
                children: [
                  _tabList(context, _settingsTab(cs, tagError)),
                  _tabList(context, _membersTab(cs)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabList(BuildContext context, List<Widget> children) => ListView(
        padding: EdgeInsets.fromLTRB(
            16, 12, 16, MediaQuery.of(context).padding.bottom + 32),
        children: children,
      );

  /// Вкладка Settings: имя, Enabled, режим и параметры автовыбора.
  List<Widget> _settingsTab(ColorScheme cs, String? tagError) => [
        TextField(
          controller: _tagCtrl,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: getLocalText.s("Name"),
            errorText: tagError,
            errorMaxLines: 2,
            isDense: true,
            prefixIcon: const Icon(Icons.label_outline, size: 18),
            suffixIcon: EmojiPickerButton(onPick: _insertEmoji),
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(getLocalText.s("Enabled"),
              style: const TextStyle(fontSize: 14)),
          subtitle: Text(
              getLocalText.s(
                  "A disabled group is not built; links to it are treated as an unavailable target"),
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          value: _enabled,
          onChanged: (v) => setState(() => _enabled = v),
        ),
        const SizedBox(height: 8),
        Text(getLocalText.s("Mode"),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        ModeGrid<UrltestMode>(
          options: urltestModeOptions(),
          selected: _mode,
          onSelected: (m) => setState(() => _mode = m),
        ),
        const SizedBox(height: 4),
        _hint(cs, urltestModeHint(_mode)),
        ..._paramsBlock(cs),
      ];

  /// Вкладка Members: пояснение порядка, строки, пустое состояние, Add member.
  List<Widget> _membersTab(ColorScheme cs) => [
        Text(
            getLocalText.s(
                "Top to bottom. In priority failover the first live member is used."),
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        _membersList(cs),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _addMember,
            icon: const Icon(Icons.add, size: 18),
            label: Text(getLocalText.s("Add member")),
          ),
        ),
      ];

  void _insertEmoji(String emoji) {
    final text = _tagCtrl.text;
    final sel = _tagCtrl.selection;
    final start =
        (sel.start >= 0 && sel.start <= text.length) ? sel.start : text.length;
    final end = (sel.end >= 0 && sel.end <= text.length) ? sel.end : start;
    final insert = '$emoji ';
    _tagCtrl.value = TextEditingValue(
      text: text.replaceRange(start, end, insert),
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
  }

  Widget _hint(ColorScheme cs, String text) => Text(text,
      style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant));

  Widget _banner(ColorScheme cs, String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: cs.tertiaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(Icons.warning_amber_outlined,
                size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 12))),
          ],
        ),
      );

  /// Параметры автовыбора — как у двойника Направления.
  List<Widget> _paramsBlock(ColorScheme cs) {
    InputDecoration deco(String label, {String? hint, String? helper}) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: helper,
          // Подсказка переносится, а не обрезается (крупный шрифт, узкое поле).
          helperMaxLines: 5,
          helperStyle: const TextStyle(fontSize: 10),
          border: const OutlineInputBorder(),
          isDense: true,
        );
    const style = TextStyle(fontSize: 13);
    final interval = _text(_intervalCtrl, const AutoSelectParams().interval);
    final idle = _text(_idleCtrl, const AutoSelectParams().idleTimeout);
    return [
      if (_mode == UrltestMode.balancer) ...[
        const SizedBox(height: 10),
        AdaptiveFieldRow(
          crossAxisAlignment: CrossAxisAlignment.center,
          labels: [
            getLocalText.s("Pool size"),
            getLocalText.s("Pool tolerance (ms)"),
          ],
          children: [
            TextField(
              controller: _poolCtrl,
              keyboardType: TextInputType.number,
              decoration: deco(getLocalText.s("Pool size")),
              style: style,
            ),
            TextField(
              controller: _poolToleranceCtrl,
              keyboardType: TextInputType.number,
              decoration: deco(getLocalText.s("Pool tolerance (ms)"),
                  helper: getLocalText.s("0 = keep pool full")),
              style: style,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(getLocalText.s("Sticky session by"),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        const SizedBox(height: 4),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final k in StickyHashKey.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    // l10n-exempt: ключ ядра (wire), как у Направления
                    label: Text(k.wire.replaceAll('_', ' '),
                        style: const TextStyle(fontSize: 12)),
                    selected: _sticky.contains(k),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: (sel) => setState(() {
                      if (sel) {
                        _sticky.add(k);
                      } else {
                        _sticky.remove(k);
                      }
                    }),
                  ),
                ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 12),
      TextField(
        controller: _urlCtrl,
        decoration: deco(getLocalText.s("Test URL")),
        style: style,
      ),
      const SizedBox(height: 8),
      AdaptiveFieldRow(
        labels: [
          getLocalText.s("Interval"),
          if (_mode == UrltestMode.fastest) getLocalText.s("Tolerance (ms)"),
        ],
        children: [
          TextField(
            controller: _intervalCtrl,
            decoration: deco(getLocalText.s("Interval"),
                // l10n-exempt: duration literal, locale-independent
                hint: '15m',
                helper: getLocalText.s("Larger values save battery")),
            style: style,
          ),
          if (_mode == UrltestMode.fastest)
            TextField(
              controller: _toleranceCtrl,
              keyboardType: TextInputType.number,
              decoration: deco(getLocalText.s("Tolerance (ms)")),
              style: style,
            ),
        ],
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _idleCtrl,
        decoration: deco(getLocalText.s("Idle timeout"),
            // l10n-exempt: duration literal, locale-independent
            hint: '30m'),
        style: style,
      ),
      if (urltestIdleRaiseTarget(interval, idle) case final target?) ...[
        const SizedBox(height: 4),
        UrltestIdleRaiseHint(target: target),
      ],
      CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        visualDensity: VisualDensity.compact,
        title: Text(getLocalText.s("Interrupt connections on switch"),
            style: const TextStyle(fontSize: 14)),
        value: _interrupt,
        onChanged: (v) => setState(() => _interrupt = v ?? false),
      ),
    ];
  }

  Widget _membersList(ColorScheme cs) {
    if (_members.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
            getLocalText.s(
                "No members yet — add at least one. An empty group is not put into the config."),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      );
    }
    final graph = _graph();
    final dropped = _droppedNames();
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: _members.length,
      onReorderItem: _reorderMember,
      itemBuilder: (ctx, i) => KeyedSubtree(
        key: ValueKey('member-${_members[i]}'),
        child: _memberTile(i, cs, graph, dropped),
      ),
    );
  }

  Widget _memberTile(int i, ColorScheme cs, Map<String, List<String>> graph,
      Set<String> dropped) {
    final m = _members[i];
    final (icon, name, place) = _describe(m);
    final issue = _memberIssue(m, graph, dropped);
    final tile = ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      onTap: m.type.isContainer ? () => _editMember(i) : null,
      leading: Icon(icon, size: 20,
          color: issue != null ? cs.error : cs.onSurfaceVariant),
      title: Text(name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: 13, color: issue != null ? cs.error : null)),
      subtitle: Text(
        issue == null ? place : '$place · ⚠ $issue',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
            fontSize: 11,
            color: issue != null ? cs.error : cs.onSurfaceVariant),
      ),
      trailing: IconButton(
        tooltip: getLocalText.s("Remove member"),
        icon: Icon(Icons.close, size: 18, color: cs.error),
        onPressed: () => _removeMember(i),
      ),
    );
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReorderGrabStrip(index: i),
          Expanded(child: tile),
        ],
      ),
    );
  }
}

/// Подтверждение удаления группы из ссылок [tag] — одно на меню экрана группы
/// и долгое нажатие на её строку в Servers. null — отказ; иначе
/// [LinkGroupEditResult.deleted] с целью замены для правил, `route_final` и
/// DNS (задача 783).
Future<LinkGroupEditResult?> confirmLinkGroupDelete(
  BuildContext context, {
  required String tag,
  required List<Direction> directions,
  required List<SourceChain> chains,
  required List<LinkGroup> groups,
  required ParsedConfig config,
  Future<LinkGroupDeleteImpact> Function()? deleteImpact,
}) async {
  bool configHas(String outbound) {
    final list = config.rawOf(outbound)?['outbounds'];
    return list is List && list.contains(tag);
  }

  // Направления, цепочки и группы, где группа стоит.
  final LinkGroupUsage usage = (
    directions: <String>[
      for (final d in directions)
        if (configHas(d.tag) || configHas(d.autoTag)) d.displayLabel,
    ],
    chains: <String>[
      for (final c in chains)
        if (c.hops.any((h) => h.isRoot && h.tag == tag)) c.tag,
    ],
    groups: linkGroupsReferencing(
        [for (final g in groups) if (g.tag != tag) g],
        (m) =>
            m.type == GroupMemberType.node && m.link.isRoot && m.link.tag == tag),
  );
  final impact = await deleteImpact?.call();
  if (!context.mounted) return null;
  final title = getLocalText.s("Delete auto group?");
  final lead = getLocalText.s("Remove \"%s\"?", tag);
  final hasSwitch = impact != null &&
      (impact.rules.isNotEmpty ||
          impact.routeFinal ||
          impact.dnsServers.isNotEmpty);
  // Задача 783 — на группу указывают правила, route_final или DNS: тот же
  // выбор одной цели, что у удаления Направления; висячая цель правила
  // остановила бы старт VPN.
  if (hasSwitch) {
    // Цели замены: пикер цели правила без самой группы
    // ([deleteReplacementTags]).
    final allowed = deleteReplacementTags(directions, tag).toSet();
    final target = await showDeleteRetargetDialog(
      context,
      title: title,
      lead: lead,
      refs: DeleteRefs(
        rules: impact.rules,
        routeFinal: impact.routeFinal,
        dnsServers: impact.dnsServers,
        detoursAndChains: [...impact.detours, ...usage.chains],
        groups: usage.groups,
        directionOptions: usage.directions,
      ),
      options: [
        for (final o in RoutingHelpers.outboundOptions(directions))
          if (allowed.contains(o.tag)) OutboundOption(value: o.tag, label: o.label),
      ],
    );
    return target == null ? null : LinkGroupEditResult.deleted(target);
  }
  String names(List<String> l) => l.map((n) => '"$n"').join(', ');
  final message = [
    lead,
    if (usage.directions.isNotEmpty)
      getLocalText.s("Directions lose it: %s", names(usage.directions)),
    if (usage.chains.isNotEmpty)
      getLocalText.s("Hop chains lose the position: %s", names(usage.chains)),
    if (usage.groups.isNotEmpty) linkGroupsLossNote(usage.groups),
    // 033 P5: detour сбрасывается в None.
    if (impact != null && impact.detours.isNotEmpty)
      getLocalText.s("Detour resets to None: %s", names(impact.detours)),
  ].join('\n\n');
  final confirmed = await showDeleteConfirmDialog(
    context,
    title: title,
    message: message,
  );
  return confirmed == true ? LinkGroupEditResult.deleted() : null;
}
