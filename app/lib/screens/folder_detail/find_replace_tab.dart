/// Задача 804 — вкладка Find & replace папки: список правил «условия →
/// действие» в том же виде, что вкладка Filters подписки (те же плитка и
/// редактор правила), предпросмотр, кого заденет, Apply. Правила разовые:
/// ничего не хранится, список живёт, пока открыт экран папки.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/subscription_controller.dart';
import '../../models/import_rule.dart';
import '../../models/server_list.dart';
import '../../services/folder_find_replace.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/server_names.dart';
import '../../widgets/import_rule_editor.dart';

class FolderFindReplaceTab extends StatefulWidget {
  const FolderFindReplaceTab({
    super.key,
    required this.entry,
    required this.controller,
    required this.onApplied,
  });

  final SubscriptionEntry entry;
  final SubscriptionController controller;

  /// Правки записаны: текст итога для нижней строки экрана папки.
  final ValueChanged<String> onApplied;

  @override
  State<FolderFindReplaceTab> createState() => _FolderFindReplaceTabState();
}

class _FolderFindReplaceTabState extends State<FolderFindReplaceTab>
    with AutomaticKeepAliveClientMixin {
  List<ImportRule> _rules = const [];
  bool _showAll = false;
  bool _applying = false;

  FolderEditPlan _plan = const FolderEditPlan();

  /// Занятые имена: предпросмотр показывает имя, с которым сервер запишется.
  ServerNamesWithout? _names;

  @override
  bool get wantKeepAlive => true;

  FolderServers? get _folder {
    final l = widget.entry.list;
    return l is FolderServers ? l : null;
  }

  @override
  void initState() {
    super.initState();
    widget.entry.addListener(_recompute);
    final f = _folder;
    if (f != null) _plan = planFolderEdit(f, _rules);
    unawaited(_loadNames());
  }

  Future<void> _loadNames() async {
    final names = await widget.controller.folderEditNames();
    if (!mounted) return;
    _names = names;
    _recompute();
  }

  @override
  void dispose() {
    widget.entry.removeListener(_recompute);
    super.dispose();
  }

  void _recompute() {
    final f = _folder;
    if (f == null || !mounted) return;
    setState(() => _plan = planFolderEdit(f, _rules, names: _names));
  }

  void _setRules(List<ImportRule> next) {
    _rules = next;
    _showAll = false;
    _recompute();
  }

  /// Вкладка Matches редактора: что одно это правило сделает с серверами
  /// папки — тем же планом, что и Apply (с причинами «останется как был»).
  ImportRulePreview _previewRule(ImportRule rule) {
    final f = _folder;
    if (f == null) return (total: 0, hits: const []);
    final plan = planFolderEdit(f, [rule], names: _names);
    return (
      total: plan.total,
      hits: [
        for (final it in plan.items)
          (
            title: it.tag,
            disabled: it.lines.isEmpty &&
                    it.status != FolderEditStatus.stays &&
                    it.enabledAfter != null
                ? !it.enabledAfter!
                : null,
            detail: [
              ...it.lines,
              if (it.status == FolderEditStatus.already) it.reason,
              if (it.status == FolderEditStatus.stays)
                getLocalText.s("Stays as is: %s", it.reason),
            ].join('\n'),
          ),
      ],
    );
  }

  Future<ImportRule?> _openRuleEditor(ImportRule? initial) {
    final f = _folder;
    return Navigator.of(context).push<ImportRule>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ImportRuleEditorScreen(
          initial: initial,
          preview: _previewRule,
          noSamplesText: getLocalText.s("No servers in this folder yet."),
          paths: f == null ? const [] : folderFieldPaths(f),
          everyWhenEmpty: true,
        ),
      ),
    );
  }

  Future<void> _addRule() async {
    final rule = await _openRuleEditor(null);
    if (rule == null || !mounted) return;
    _setRules([..._rules, rule]);
  }

  Future<void> _editRuleAt(int i) async {
    if (i < 0 || i >= _rules.length) return;
    final rule = await _openRuleEditor(_rules[i]);
    if (rule == null || !mounted) return;
    _setRules([..._rules]..[i] = rule);
  }

  void _deleteRuleAt(int i) {
    if (i < 0 || i >= _rules.length) return;
    _setRules([..._rules]..removeAt(i));
  }

  void _toggleRuleAt(int i, bool enabled) {
    if (i < 0 || i >= _rules.length) return;
    _setRules([..._rules]..[i] = _rules[i].copyWith(enabled: enabled));
  }

  /// `onReorderItem`: newIndex уже нормализован под удалённый элемент.
  void _reorder(int oldIndex, int newIndex) {
    final next = [..._rules];
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    _setRules(next);
  }

  Future<void> _apply() async {
    final idx = widget.controller.entries.indexOf(widget.entry);
    if (idx < 0) return;
    setState(() => _applying = true);
    final plan = await widget.controller.applyFolderEdit(idx, _rules);
    if (!mounted) return;
    setState(() => _applying = false);
    if (plan == null || plan.changes == 0) {
      _recompute();
      return;
    }
    final n = plan.changes;
    // Английский — язык ключей, своих форм числа у него нет: «1 server»
    // отдельной строкой, как у счётчика папки.
    final done = n == 1
        ? getLocalText.s("Changed 1 server")
        : getLocalText.plural("Changed %d servers", n);
    final stays = plan.stays == 0
        ? ''
        : ' ${getLocalText.plural("%d stayed as is.", plan.stays)}';
    _recompute();
    widget.onApplied('$done.$stays');
  }

  String get _buttonText {
    if (_applying) return getLocalText.s("Applying…");
    final n = _plan.changes;
    if (n == 0) return getLocalText.s("Nothing to change");
    return n == 1
        ? getLocalText.s("Change 1 server")
        : getLocalText.plural("Change %d servers", n);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    return Column(
      children: [
        Expanded(child: _body(context, theme)),
        _bottomBar(context, theme),
      ],
    );
  }

  /// Нижняя панель, как у Filters подписки: кнопка применения + «Add rule».
  Widget _bottomBar(BuildContext context, ThemeData theme) {
    return Material(
      elevation: 8,
      color: theme.colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _plan.changes == 0 || _applying ? null : _apply,
                  icon: const Icon(Icons.play_arrow),
                  label: Text(_buttonText),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                onPressed: _applying ? null : _addRule,
                icon: const Icon(Icons.add),
                tooltip: getLocalText.s("Add rule"),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, ThemeData theme) {
    final cs = theme.colorScheme;
    final rules = _rules;
    final items = _plan.items;
    final shown = _showAll ? items : items.take(5).toList();
    const mono = TextStyle(fontFamily: 'monospace', fontSize: 12);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Правила разовые — говорим это там же, где у подписки сказано, когда
        // её правила срабатывают.
        Container(
          width: double.infinity,
          color: cs.surfaceContainerHighest,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 16, color: cs.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  getLocalText.s(
                      "Rules change the servers of this folder once, when you tap the button below. They are not kept after you leave the folder."),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: rules.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      getLocalText.s(
                          "No rules yet. Add one to change or switch many servers at once."),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                )
              : ListView(
                  padding: EdgeInsets.zero, // bottom-inset: handled — ниже bottom bar с SafeArea
                  children: [
                    ReorderableListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      padding: EdgeInsets.zero, // bottom-inset: handled — вложен в список над bottom bar
                      itemCount: rules.length,
                      onReorderItem: _reorder,
                      itemBuilder: (context, i) => ImportRuleTile(
                        key: ValueKey('rule-$i'),
                        rule: rules[i],
                        index: i,
                        everyWhenEmpty: true,
                        onToggle: (v) => _toggleRuleAt(i, v),
                        onDelete: () => _deleteRuleAt(i),
                        onTap: () => _editRuleAt(i),
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(getLocalText.s("Preview"),
                                  style: theme.textTheme.titleSmall),
                              const Spacer(),
                              Text(getLocalText.s("%s of %s servers",
                                  '${_plan.matched}', '${_plan.total}')),
                            ],
                          ),
                          const SizedBox(height: 4),
                          for (final it in shown)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(it.tag,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                              color: it.status ==
                                                      FolderEditStatus.change
                                                  ? null
                                                  : cs.onSurfaceVariant)),
                                  if (it.enabledAfter != null)
                                    Text(
                                        it.enabledAfter!
                                            ? getLocalText.s("off → on")
                                            : getLocalText.s("on → off"),
                                        style:
                                            mono.copyWith(color: cs.primary)),
                                  for (final l in it.lines)
                                    Text(l,
                                        style: mono.copyWith(
                                            color: it.status ==
                                                    FolderEditStatus.change
                                                ? cs.primary
                                                : cs.onSurfaceVariant)),
                                  if (it.status == FolderEditStatus.already)
                                    Text(it.reason,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                                color: cs.onSurfaceVariant)),
                                  if (it.status == FolderEditStatus.stays)
                                    Text(
                                        getLocalText.s(
                                            "Stays as is: %s", it.reason),
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(color: cs.error)),
                                ],
                              ),
                            ),
                          if (!_showAll && items.length > 5)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: () =>
                                    setState(() => _showAll = true),
                                child: Text(getLocalText.s(
                                    "Show all %s", '${items.length}')),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
