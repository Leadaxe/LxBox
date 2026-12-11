/// Задача 804 — вкладка Find & replace папки: одно условие, одно действие,
/// предпросмотр, кого заденет, Apply. Ничего не хранится: поля формы живут,
/// пока открыт экран папки.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/subscription_controller.dart';
import '../../models/import_rule.dart';
import '../../models/server_list.dart';
import '../../services/folder_find_replace.dart';
import '../../services/l10n/locale_controller.dart';

class FolderFindReplaceTab extends StatefulWidget {
  const FolderFindReplaceTab({
    super.key,
    required this.entry,
    required this.controller,
    required this.onApplied,
  });

  final SubscriptionEntry entry;
  final SubscriptionController controller;

  /// Apply записан: экран уводит на Servers и показывает [message].
  final void Function(String message) onApplied;

  @override
  State<FolderFindReplaceTab> createState() => _FolderFindReplaceTabState();
}

class _FolderFindReplaceTabState extends State<FolderFindReplaceTab>
    with AutomaticKeepAliveClientMixin {
  final _field = TextEditingController();
  final _value = TextEditingController();
  final _target = TextEditingController();
  final _find = TextEditingController();
  final _with = TextEditingController();
  ImportRuleOperator _op = ImportRuleOperator.contains;
  bool _negate = false;
  FolderEditAction _action = FolderEditAction.enable;
  bool _showAll = false;
  bool _applying = false;

  FolderEditPlan _plan = const FolderEditPlan();
  List<String> _paths = const [];
  Timer? _debounce;

  @override
  bool get wantKeepAlive => true;

  FolderServers? get _folder {
    final l = widget.entry.list;
    return l is FolderServers ? l : null;
  }

  FolderEditQuery get _query => FolderEditQuery(
        field: _field.text,
        op: _op,
        value: _value.text,
        negate: _negate,
        action: _action,
        targetField: _target.text,
        find: _find.text,
        replaceWith: _with.text,
      );

  @override
  void initState() {
    super.initState();
    for (final c in [_field, _value, _target, _find, _with]) {
      c.addListener(_schedule);
    }
    widget.entry.addListener(_recompute);
    final f = _folder;
    if (f != null) {
      _paths = folderFieldPaths(f);
      _plan = planFolderEdit(f, _query);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.entry.removeListener(_recompute);
    for (final c in [_field, _value, _target, _find, _with]) {
      c.dispose();
    }
    super.dispose();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _recompute);
  }

  void _recompute() {
    final f = _folder;
    if (f == null || !mounted) return;
    setState(() {
      _paths = folderFieldPaths(f);
      _plan = planFolderEdit(f, _query);
    });
  }

  void _set(VoidCallback change) {
    change();
    _showAll = false;
    _recompute();
  }

  Future<void> _apply() async {
    final idx = widget.controller.entries.indexOf(widget.entry);
    if (idx < 0) return;
    setState(() => _applying = true);
    final plan = await widget.controller.applyFolderEdit(idx, _query);
    if (!mounted) return;
    setState(() => _applying = false);
    if (plan == null || plan.changes == 0) {
      _recompute();
      return;
    }
    final n = plan.changes;
    // Английский — язык ключей, своих форм числа у него нет: «1 server»
    // отдельной строкой, как у счётчика папки.
    final done = switch (_action) {
      FolderEditAction.enable => n == 1
          ? getLocalText.s("Enabled 1 server")
          : getLocalText.plural("Enabled %d servers", n),
      FolderEditAction.disable => n == 1
          ? getLocalText.s("Disabled 1 server")
          : getLocalText.plural("Disabled %d servers", n),
      FolderEditAction.replace => n == 1
          ? getLocalText.s("Changed 1 server")
          : getLocalText.plural("Changed %d servers", n),
    };
    final stays = plan.stays == 0
        ? ''
        : ' ${getLocalText.plural("%d stayed as is.", plan.stays)}';
    _recompute();
    widget.onApplied('$done.$stays');
  }

  String get _buttonText {
    final n = _plan.changes;
    if (n == 0) return getLocalText.s("Nothing to change");
    return switch (_action) {
      FolderEditAction.enable => n == 1
          ? getLocalText.s("Enable 1 server")
          : getLocalText.plural("Enable %d servers", n),
      FolderEditAction.disable => n == 1
          ? getLocalText.s("Disable 1 server")
          : getLocalText.plural("Disable %d servers", n),
      FolderEditAction.replace => n == 1
          ? getLocalText.s("Change 1 server")
          : getLocalText.plural("Change %d servers", n),
    };
  }

  Widget _fieldBox(TextEditingController c, String label) => DropdownMenu<String>(
        controller: c,
        requestFocusOnTap: true,
        enableFilter: true,
        label: Text(label),
        hintText: getLocalText.s("whole server"),
        expandedInsets: EdgeInsets.zero,
        menuHeight: 320,
        textStyle: const TextStyle(fontFamily: 'monospace'),
        dropdownMenuEntries: [
          for (final p in _paths) DropdownMenuEntry(value: p, label: p),
        ],
        onSelected: (v) {
          if (v != null) _set(() => c.text = v);
        },
      );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final q = _query;
    final valueEmpty = _value.text.isEmpty;
    final items = _plan.items;
    final shown = _showAll ? items : items.take(5).toList();
    const mono = TextStyle(fontFamily: 'monospace', fontSize: 12);

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16), // bottom-inset: handled — кнопка Apply ниже в SafeArea
            children: [
              Text(getLocalText.s("Which servers"),
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _fieldBox(_field, getLocalText.s("Field"))),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _value,
                      style: const TextStyle(fontFamily: 'monospace'),
                      decoration: InputDecoration(
                        labelText: getLocalText.s("Value"),
                        hintText: getLocalText.s("every server"),
                        errorText: q.badPattern
                            ? getLocalText.s("Invalid regular expression")
                            : null,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<ImportRuleOperator>(
                      initialValue: _op,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        DropdownMenuItem(
                            value: ImportRuleOperator.contains,
                            child: Text(getLocalText.s("contains"))),
                        DropdownMenuItem(
                            value: ImportRuleOperator.equals,
                            child: Text(getLocalText.s("equals"))),
                        DropdownMenuItem(
                            value: ImportRuleOperator.matches,
                            child: Text(getLocalText.s("matches"))),
                      ],
                      onChanged: (v) =>
                          _set(() => _op = v ?? ImportRuleOperator.contains),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: CheckboxListTile(
                      value: _negate && !valueEmpty,
                      onChanged: valueEmpty
                          ? null
                          : (v) => _set(() => _negate = v ?? false),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(getLocalText.s("Not")),
                    ),
                  ),
                ],
              ),
              const Divider(height: 32),
              Text(getLocalText.s("Action"), style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              SegmentedButton<FolderEditAction>(
                segments: [
                  ButtonSegment(
                    value: FolderEditAction.enable,
                    label: Text(getLocalText.s("Enable")),
                    icon: const Icon(Icons.check_circle_outline, size: 18),
                  ),
                  ButtonSegment(
                    value: FolderEditAction.disable,
                    label: Text(getLocalText.s("Disable")),
                    icon: const Icon(Icons.block, size: 18),
                  ),
                  ButtonSegment(
                    value: FolderEditAction.replace,
                    label: Text(getLocalText.s("Replace")),
                    icon: const Icon(Icons.find_replace, size: 18),
                  ),
                ],
                selected: {_action},
                onSelectionChanged: (s) => _set(() => _action = s.first),
              ),
              if (_action == FolderEditAction.replace) ...[
                const SizedBox(height: 12),
                _fieldBox(_target, getLocalText.s("Field")),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _find,
                        style: const TextStyle(fontFamily: 'monospace'),
                        decoration: InputDecoration(
                          labelText: getLocalText.s("Find"),
                          hintText: getLocalText.s("whole value"),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _with,
                        style: const TextStyle(fontFamily: 'monospace'),
                        decoration: InputDecoration(
                          labelText: getLocalText.s("Replace with"),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                if (q.replaceIncomplete || q.replaceWithMissing)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      q.replaceIncomplete
                          ? getLocalText.s(
                              "Choose a field, or type the text to find.")
                          : getLocalText.s("Type what to replace with."),
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
              ],
              const Divider(height: 32),
              Row(
                children: [
                  Text(getLocalText.s("Preview"),
                      style: theme.textTheme.titleSmall),
                  const Spacer(),
                  Text(getLocalText.s(
                      "%s of %s servers", '${_plan.matched}', '${_plan.total}')),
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
                          style: theme.textTheme.bodyMedium?.copyWith(
                              color: it.status == FolderEditStatus.change
                                  ? null
                                  : cs.onSurfaceVariant)),
                      if (it.enabledAfter != null)
                        Text(
                            it.enabledAfter!
                                ? getLocalText.s("off → on")
                                : getLocalText.s("on → off"),
                            style: mono.copyWith(color: cs.primary)),
                      for (final l in it.lines)
                        Text(l,
                            style: mono.copyWith(
                                color: it.status == FolderEditStatus.change
                                    ? cs.primary
                                    : cs.onSurfaceVariant)),
                      if (it.status == FolderEditStatus.already)
                        Text(it.reason,
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant)),
                      if (it.status == FolderEditStatus.stays)
                        Text(
                            getLocalText.s("Stays as is: %s", it.reason),
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: cs.error)),
                    ],
                  ),
                ),
              if (!_showAll && items.length > 5)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => setState(() => _showAll = true),
                    child: Text(getLocalText.s(
                        "Show all %s", '${items.length}')),
                  ),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed:
                    _plan.changes == 0 || _applying ? null : _apply,
                child: Text(_buttonText),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
