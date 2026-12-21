import 'dart:async';

import 'package:flutter/material.dart';

import '../../../controllers/subscription_controller.dart';
import '../../../models/import_rule.dart';
import '../../../models/node_spec.dart';
import '../../../models/server_list.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../services/node_hash.dart' show disabledNodeCount;
import '../../../services/subscription/import_rules.dart';
import '../../../models/template_vars.dart';
import '../../../widgets/import_rule_editor.dart';

/// §302 — «Filters» tab: per-subscription import-rules (REPLACE + DISABLE +
/// ENABLE §332),
/// применяемые к телу подписки на импорте/обновлении. CRUD + drag-reorder +
/// общий тумблер набора. Правила вступают в силу на следующем refresh —
/// после каждой правки показываем snackbar с кнопкой Refresh, а редактор
/// правила даёт живой предпросмотр эффекта на тестовой строке.
///
/// Самодостаточна (как Source-tab): читает правила из `entry.list`, мутирует
/// через `entry.updateImportRules` / `entry.importRulesEnabled` и persist'ит
/// через `controller.persistSources()`. Слушает `entry` (ChangeNotifier),
/// чтобы фоновый refresh/rename не рассинхронил список.
class SubscriptionFiltersTab extends StatefulWidget {
  const SubscriptionFiltersTab({
    super.key,
    required this.entry,
    required this.controller,
  });

  final SubscriptionEntry entry;
  final SubscriptionController controller;

  @override
  State<SubscriptionFiltersTab> createState() => _SubscriptionFiltersTabState();
}

class _SubscriptionFiltersTabState extends State<SubscriptionFiltersTab> {
  SubscriptionServers? get _sub {
    final l = widget.entry.list;
    return l is SubscriptionServers ? l : null;
  }

  List<ImportRule> get _rules => _sub?.importRules ?? const [];
  bool get _setEnabled => _sub?.importRulesEnabled ?? true;

  void _persist() => unawaited(widget.controller.persistSources());

  /// Идёт применение (перезагрузка тела подписки) — блокирует кнопку Apply
  /// и показывает прогресс, чтобы двойной тап не запускал два фетча.
  bool _applying = false;

  /// Есть несохранённый эффект: правила правились после последнего применения.
  /// Подсвечивает кнопку Apply (filled вместо tonal) — визуальный намёк
  /// «нажми, чтобы увидеть результат».
  bool _dirty = false;

  /// Применить правила = перезагрузить тело подписки. Правила работают на
  /// этапе загрузки (decode → applyImportRules → parseAll), поэтому применить
  /// «на месте», не обращаясь к источнику, архитектурно невозможно: уже
  /// разобранные NodeSpec задним числом не переписываются. Тот же путь, что
  /// кнопка обновления в AppBar (`updateAt`).
  Future<void> _applyNow() async {
    if (_applying) return;
    final idx = widget.controller.entries.indexOf(widget.entry);
    if (idx < 0) return;
    setState(() => _applying = true);
    try {
      await widget.controller.updateAt(idx);
    } finally {
      if (mounted) {
        setState(() {
          _applying = false;
          _dirty = false;
        });
        _showApplyResult();
      }
    }
  }

  /// Итог применения — сколько нод пришло и сколько из них выключено
  /// правилами/вручную. Отвечает на «сработало или нет» без ухода на вкладку
  /// Nodes.
  void _showApplyResult() {
    final sub = _sub;
    if (sub == null) return;
    final total = sub.nodes.length;
    final disabled = disabledNodeCount(sub.nodes, sub.disabledHashes); // §603
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(disabled > 0
            ? getLocalText.s(
                "Applied — %1\$d nodes, %2\$d disabled", total, disabled)
            : getLocalText.s("Applied — %d nodes", total)),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  /// Правила меняются — существующие ноды не переразбираются задним числом.
  /// Помечаем набор «грязным» (кнопка Apply подсвечивается) и показываем
  /// snackbar с быстрым Apply — чтобы «когда сработает» было очевидно.
  void _notifyChanged() {
    if (!mounted) return;
    setState(() => _dirty = true);
    if (!_setEnabled) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(getLocalText.s(
            "Rules changed. Refresh the subscription to apply them.")),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: getLocalText.s("Apply"),
          onPressed: () {
            unawaited(_applyNow());
          },
        ),
      ),
    );
  }

  Future<void> _addRule() async {
    final rule = await _openRuleEditor(null);
    if (rule == null) return;
    widget.entry.updateImportRules([..._rules, rule]);
    _persist();
    setState(() {});
    _notifyChanged();
  }

  Future<void> _editRuleAt(int i) async {
    if (i < 0 || i >= _rules.length) return;
    final rule = await _openRuleEditor(_rules[i]);
    if (rule == null) return;
    final next = [..._rules]..[i] = rule;
    widget.entry.updateImportRules(next);
    _persist();
    setState(() {});
    _notifyChanged();
  }

  void _deleteRuleAt(int i) {
    if (i < 0 || i >= _rules.length) return;
    final next = [..._rules]..removeAt(i);
    widget.entry.updateImportRules(next);
    _persist();
    setState(() {});
    _notifyChanged();
  }

  void _toggleRuleAt(int i, bool enabled) {
    if (i < 0 || i >= _rules.length) return;
    final next = [..._rules]..[i] = _rules[i].copyWith(enabled: enabled);
    widget.entry.updateImportRules(next);
    _persist();
    setState(() {});
    _notifyChanged();
  }

  /// Вызывается из `onReorderItem`: newIndex уже нормализован под удалённый
  /// элемент, ручной сдвиг «-1 при move вниз» не нужен.
  void _reorder(int oldIndex, int newIndex) {
    final next = [..._rules];
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    widget.entry.updateImportRules(next);
    _persist();
    setState(() {});
    _notifyChanged();
  }

  /// Вкладка Matches редактора: прогон правила по узлам подписки тем же
  /// движком, что и импорт (`applyRulesToNode`).
  ImportRulePreview _previewRule(ImportRule rule) {
    final nodes = _sub?.nodes ?? const <NodeSpec>[];
    final hits = <ImportRuleHit>[];
    for (final n in nodes) {
      final outcome = applyRulesToNode(n, [rule]);
      if (!outcome.changed) continue;
      final title = n.label.isNotEmpty ? n.label : n.tag;
      hits.add((
        title: title.isEmpty ? n.server : title,
        disabled: outcome.disabled,
        detail: outcome.replacements.join('\n'),
      ));
    }
    return (total: nodes.length, hits: hits);
  }

  /// Подсказки путей для редактора — по первым узлам подписки (у большой
  /// подписки узлы однотипны, весь список обходить незачем).
  List<String> _fieldPaths() => jsonFieldPaths([
        for (final n in (_sub?.nodes ?? const <NodeSpec>[]).take(200))
          n.emitRaw(TemplateVars.empty).map,
      ]);

  /// Открывает полноэкранный редактор правила (add/edit). Возвращает
  /// `ImportRule` или `null` (отмена/системный back).
  Future<ImportRule?> _openRuleEditor(ImportRule? initial) {
    return Navigator.of(context).push<ImportRule>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ImportRuleEditorScreen(
          initial: initial,
          preview: _previewRule,
          noSamplesText: getLocalText
              .s("No nodes loaded yet. Apply rules to load them."),
          paths: _fieldPaths(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_sub == null) {
      return Center(child: Text(getLocalText.s("No nodes found")));
    }
    final rules = _rules;
    return Column(
      children: [
        Expanded(child: _body(context, rules, theme)),
        _bottomBar(context, theme),
      ],
    );
  }

  /// Нижняя панель: «Apply rules» (перезагрузка тела подписки) + «Add rule».
  /// Закреплена под списком — обе кнопки всегда на виду и ничего не
  /// перекрывают (раньше FAB висел поверх последнего правила).
  Widget _bottomBar(BuildContext context, ThemeData theme) {
    final applyLabel = _applying
        ? getLocalText.s("Applying…")
        : getLocalText.s("Apply rules");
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
                child: _dirty
                    ? FilledButton.icon(
                        onPressed: _applying ? null : _applyNow,
                        icon: _applyIcon(theme, onPrimary: true),
                        label: Text(applyLabel),
                      )
                    : FilledButton.tonalIcon(
                        onPressed: _applying ? null : _applyNow,
                        icon: _applyIcon(theme, onPrimary: false),
                        label: Text(applyLabel),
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

  Widget _applyIcon(ThemeData theme, {required bool onPrimary}) {
    if (!_applying) return const Icon(Icons.play_arrow);
    return SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: onPrimary
            ? theme.colorScheme.onPrimary
            : theme.colorScheme.onSecondaryContainer,
      ),
    );
  }

  Widget _body(BuildContext context, List<ImportRule> rules, ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Общий тумблер набора.
        SwitchListTile(
          value: _setEnabled,
          onChanged: (v) {
            widget.entry.importRulesEnabled = v;
            _persist();
            setState(() {});
            _notifyChanged();
          },
          title: Text(getLocalText.s("Enable import rules")),
          subtitle: Text(getLocalText.s(
              "Rewrite or disable nodes when the subscription is imported")),
        ),
        const Divider(height: 1),
        // Правила применяются на импорте — существующие ноды не меняются
        // задним числом. Подсказываем, что нужно обновить.
        Container(
          width: double.infinity,
          color: theme.colorScheme.surfaceContainerHighest,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.info_outline,
                  size: 16, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  getLocalText.s(
                      "Rules run when the subscription body is loaded. Tap Apply rules to reload it now."),
                  style: TextStyle(
                      fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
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
                          "No rules yet. Add one to fix broken params or hide nodes."),
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
                )
              : ReorderableListView.builder(
                  // Нижний отступ под FAB больше не нужен — кнопки уехали в
                  // закреплённую панель под списком.
                  padding: EdgeInsets.zero, // bottom-inset: handled — ниже bottom bar с SafeArea
                  itemCount: rules.length,
                  onReorderItem: _reorder,
                  itemBuilder: (context, i) =>
                      _ruleTile(context, rules[i], i, key: ValueKey('rule-$i')),
                ),
        ),
      ],
    );
  }

  Widget _ruleTile(BuildContext context, ImportRule rule, int i,
          {required Key key}) =>
      ImportRuleTile(
        key: key,
        rule: rule,
        index: i,
        onToggle: (v) => _toggleRuleAt(i, v),
        onDelete: () => _deleteRuleAt(i),
        onTap: () => _editRuleAt(i),
      );
}
