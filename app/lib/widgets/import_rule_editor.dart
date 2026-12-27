/// Общий редактор правила «условия → действие» и плитка правила в списке.
/// Один и тот же экран у вкладки Filters подписки (§302, правила хранятся и
/// идут на каждом обновлении) и у вкладки Find & replace папки (задача 804,
/// правила разовые). Отличия второго места приходят параметрами.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/import_rule.dart';
import '../services/l10n/locale_controller.dart';
import 'focus_safe_tab_bar_view.dart';
import 'safe_bottom.dart';
import 'ui_helpers.dart';

/// Строка вкладки Matches: кого правило заденет и как. [disabled]:
/// `true` — выключит, `false` — включит, `null` — [detail] (следы замен
/// или причина, по которой сервер останется как был).
typedef ImportRuleHit = ({String title, bool? disabled, String detail});

/// Прогон правила по образцам: [total] — сколько образцов всего.
typedef ImportRulePreview = ({int total, List<ImportRuleHit> hits});

/// Плитка правила в списке: тумблер, бейдж действия, сводка условий,
/// удаление и ручка перетаскивания (внутри `ReorderableListView`).
class ImportRuleTile extends StatelessWidget {
  const ImportRuleTile({
    super.key,
    required this.rule,
    required this.index,
    required this.onToggle,
    required this.onDelete,
    required this.onTap,
    this.everyWhenEmpty = false,
  });

  final ImportRule rule;
  final int index;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;
  final VoidCallback onTap;

  /// Папка: правило без значения в условиях действует на каждый сервер.
  final bool everyWhenEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final i = index;
    final every =
        everyWhenEmpty && !rule.conditions.any((c) => c.pattern.isNotEmpty);
    final invalid = !every &&
        rule.enabled && rule.conditions.isNotEmpty && !rule.isUsable;
    final isReplace = rule.action == ImportRuleAction.replace;
    // Цвет бейджа действия: Replace — синий, Disable — оранжевый,
    // Enable (§332) — зелёный.
    final badgeColor = switch (rule.action) {
      ImportRuleAction.replace => Colors.blue,
      ImportRuleAction.disable => Colors.orange,
      ImportRuleAction.enable => Colors.green,
    };
    final badgeText = switch (rule.action) {
      ImportRuleAction.replace => getLocalText.s("Replace"),
      ImportRuleAction.disable => getLocalText.s("Disable"),
      ImportRuleAction.enable => getLocalText.s("Enable"),
    };
    // Сводка условий: «tag contains ⚡», несколько — через AND/OR.
    final condText = every
        ? getLocalText.s("every server")
        : rule.conditions.isEmpty
        ? getLocalText.s("(no conditions)")
        : rule.conditions
            .map((c) =>
                '${c.path.isEmpty ? '*' : c.path} ${c.negate ? '!' : ''}${c.op.name} ${c.pattern}')
            .join(rule.matchMode == ImportRuleMatchMode.all
                ? '  AND  '
                : '  OR  ');
    return ListTile(
      leading: Switch(
        value: rule.enabled,
        onChanged: (v) => onToggle(v),
      ),
      title: Row(
        children: [
          // Бейдж действия.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              badgeText,
              style: TextStyle(fontSize: 10, color: badgeColor),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              condText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ],
      ),
      subtitle: Text(
        [
          if (isReplace)
            // Пустая цель = замена по всему узлу, показываем как `*` (§307).
            '${rule.targetPath.isEmpty ? '*' : rule.targetPath} = ${rule.replacement.isEmpty ? getLocalText.s("(remove)") : rule.replacement}',
          if (invalid) getLocalText.s("invalid pattern — skipped"),
        ].join('  ·  '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: isReplace ? 'monospace' : null,
          fontSize: 11,
          color: invalid
              ? theme.colorScheme.error
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 20),
            tooltip: getLocalText.s("Delete"),
            onPressed: onDelete,
          ),
          ReorderableDragStartListener(
            index: i,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Icon(Icons.drag_handle, size: 20),
            ),
          ),
        ],
      ),
      onTap: onTap,
    );
  }
}

/// Полноэкранный редактор одного правила (add/edit). Возвращает
/// `ImportRule` через `Navigator.pop` или `null` (Cancel/системный back).
///
/// Правило: условия (`путь оператор паттерн`, объединённые AND/OR) → действие
/// (Enable / Disable либо Replace `путь = значение`). Пути указывают в JSON
/// узла, поэтому одинаковы для всех форматов источника.
///
/// Вкладка «Matches» показывает [preview] — прогон правила тем же движком,
/// что и применение: что показано здесь, то и произойдёт.
class ImportRuleEditorScreen extends StatefulWidget {
  const ImportRuleEditorScreen({
    super.key,
    this.initial,
    required this.preview,
    required this.noSamplesText,
    this.paths = const [],
    this.everyWhenEmpty = false,
  });

  final ImportRule? initial;

  /// Прогон правила по узлам подписки / серверам папки.
  final ImportRulePreview Function(ImportRule rule) preview;

  /// Текст вкладки Matches, когда образцов нет.
  final String noSamplesText;

  /// Подсказки путей (▾) у полей Path и Target path; пусто — простое поле.
  final List<String> paths;

  /// Папка: условия без значения = каждый сервер (в подписке такое правило
  /// не сохраняется).
  final bool everyWhenEmpty;

  @override
  State<ImportRuleEditorScreen> createState() => _RuleEditorScreenState();
}

class _RuleEditorScreenState extends State<ImportRuleEditorScreen> {
  late List<_CondDraft> _conds;
  late ImportRuleMatchMode _matchMode;
  late ImportRuleAction _action;
  late TextEditingController _targetPath;
  late TextEditingController _replacement;
  late TextEditingController _substitute;
  late ImportRuleReplaceMode _replaceMode;
  late bool _createMissing;

  @override
  void initState() {
    super.initState();
    final r = widget.initial;
    _conds = [
      for (final c in r?.conditions ?? const <ImportRuleCondition>[])
        _CondDraft.from(c, _onChanged),
    ];
    if (_conds.isEmpty) _conds.add(_CondDraft.empty(_onChanged));
    _matchMode = r?.matchMode ?? ImportRuleMatchMode.all;
    _action = r?.action ?? ImportRuleAction.disable;
    _targetPath = TextEditingController(text: r?.targetPath ?? '')
      ..addListener(_onChanged);
    _replacement = TextEditingController(text: r?.replacement ?? '')
      ..addListener(_onChanged);
    _substitute = TextEditingController(text: r?.substitutePattern ?? '')
      ..addListener(_onChanged);
    _replaceMode = r?.replaceMode ?? ImportRuleReplaceMode.set;
    _createMissing = r?.createMissing ?? true;
    _baseline = _current();
  }

  /// §626 — правило, с которым редактор открылся: Back при отличии от него
  /// спрашивает общий диалог Unsaved changes (§219).
  late final ImportRule _baseline;

  void _onChanged() => setState(() {});

  @override
  void dispose() {
    for (final c in _conds) {
      c.dispose();
    }
    _targetPath.dispose();
    _replacement.dispose();
    _substitute.dispose();
    super.dispose();
  }

  ImportRule _current() => ImportRule(
        conditions: [for (final c in _conds) c.toCondition()],
        matchMode: _matchMode,
        action: _action,
        targetPath:
            _action == ImportRuleAction.replace ? _targetPath.text.trim() : '',
        replacement:
            _action == ImportRuleAction.replace ? _replacement.text : '',
        replaceMode: _replaceMode,
        substitutePattern:
            _replaceMode == ImportRuleReplaceMode.substitute
                ? _substitute.text
                : '',
        createMissing: _createMissing,
        enabled: widget.initial?.enabled ?? true,
      );

  /// null = сохранять можно; иначе причина, по которой Save заблокирован.
  String? get _saveBlocker {
    final rule = _current();
    // Условие определяется паттерном, а не путём: пустой путь = поиск по
    // всему JSON узла (валидный сценарий «не знаю, в каком поле искать»).
    final every = !rule.conditions.any((c) => c.pattern.isNotEmpty);
    if (every && !widget.everyWhenEmpty) {
      return getLocalText.s("Add at least one condition");
    }
    // Папка, «каждый сервер»: у частичной замены искомое обязано быть
    // явным — брать его из условия неоткуда.
    if (every &&
        rule.action == ImportRuleAction.replace &&
        rule.replaceMode == ImportRuleReplaceMode.substitute &&
        rule.substitutePattern.isEmpty) {
      return rule.targetPath.isEmpty
          ? getLocalText.s("Whole-node replace needs a pattern to find")
          : getLocalText.s("Condition needs a value");
    }
    for (final c in rule.conditions) {
      if (c.pattern.isEmpty && c.path.isEmpty) continue;
      if (c.pattern.isEmpty) return getLocalText.s("Condition needs a value");
      if (c.op == ImportRuleOperator.matches && c.compiledPattern == null) {
        return getLocalText.s("Invalid regular expression");
      }
    }
    if (rule.action == ImportRuleAction.replace && rule.targetPath.isEmpty) {
      // §307 — пустая цель валидна в substitute: замена по всему узлу.
      // «Set whole value» с пустой целью затирал бы весь узел — запрещено.
      if (rule.replaceMode != ImportRuleReplaceMode.substitute) {
        return getLocalText.s("Set whole value needs a target path");
      }
      final hasNeedle = rule.substitutePattern.isNotEmpty ||
          rule.conditions.any((c) => c.path.isEmpty && c.pattern.isNotEmpty);
      if (!hasNeedle) {
        return getLocalText.s("Whole-node replace needs a pattern to find");
      }
    }
    return null;
  }

  void _save() {
    if (_saveBlocker != null) return;
    Navigator.of(context).pop(_current());
  }

  /// §626 — Back (системный, жест, крестик AppBar): при правках общий диалог
  /// Discard / Keep / Save. Save с причиной блокировки — экран остаётся,
  /// причина снеком (её же показывает форма).
  Future<void> _handleBack() async {
    if (_current() == _baseline) {
      Navigator.of(context).pop();
      return;
    }
    final action = await showUnsavedChangesDialog(context); // §219
    if (!mounted) return;
    if (action == 'save') {
      final blocker = _saveBlocker;
      if (blocker == null) {
        _save();
      } else {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(blocker)));
      }
    } else if (action == 'discard') {
      Navigator.of(context).pop();
    }
    // 'keep' / null (dismiss) — остаёмся.
  }

  @override
  Widget build(BuildContext context) {
    final blocker = _saveBlocker;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handleBack());
      },
      child: DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: getLocalText.s("Cancel"),
            onPressed: () => unawaited(_handleBack()),
          ),
          title: Text(widget.initial == null
              ? getLocalText.s("Add rule")
              : getLocalText.s("Edit rule")),
          actions: [
            TextButton(
              onPressed: blocker != null ? null : _save,
              child: Text(getLocalText.s("Save")),
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: getLocalText.s("Rule")),
              Tab(text: getLocalText.s("Matches")),
            ],
          ),
        ),
        body: FocusSafeTabBarView(
          children: [
            _ruleForm(context, blocker),
            _matchesTab(context),
          ],
        ),
      ),
      ),
    );
  }

  Widget _ruleForm(BuildContext context, String? blocker) {
    final theme = Theme.of(context);
    final isReplace = _action == ImportRuleAction.replace;
    return ListView(
      padding: const EdgeInsets.all(16).withSafeBottom(context),
      children: [
        // ─── Условия ───────────────────────────────────────────────────────
        Row(
          children: [
            Text(getLocalText.s("Conditions"),
                style: theme.textTheme.titleSmall),
            const Spacer(),
            if (_conds.length > 1)
              SegmentedButton<ImportRuleMatchMode>(
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  ButtonSegment(
                    value: ImportRuleMatchMode.all,
                    label: Text(getLocalText.s("AND")),
                  ),
                  ButtonSegment(
                    value: ImportRuleMatchMode.any,
                    label: Text(getLocalText.s("OR")),
                  ),
                ],
                selected: {_matchMode},
                onSelectionChanged: (s) =>
                    setState(() => _matchMode = s.first),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          getLocalText.s(
              "Paths point into the node JSON: tag, server, tls.utls.fingerprint. Leave a path empty to search the whole node."),
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        if (widget.everyWhenEmpty) ...[
          const SizedBox(height: 4),
          Text(
            getLocalText.s("Leave the value empty to act on every server."),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 8),
        for (var i = 0; i < _conds.length; i++)
          _conditionCard(context, i),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () =>
                setState(() => _conds.add(_CondDraft.empty(_onChanged))),
            icon: const Icon(Icons.add, size: 18),
            label: Text(getLocalText.s("Add condition")),
          ),
        ),

        const Divider(height: 32),

        // ─── Действие ──────────────────────────────────────────────────────
        Text(getLocalText.s("Action"), style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        SegmentedButton<ImportRuleAction>(
          segments: [
            ButtonSegment(
              value: ImportRuleAction.disable,
              label: _oneLine(getLocalText.s("Disable")),
              icon: const Icon(Icons.block, size: 18),
            ),
            // §332 — Enable: снять disable-отметку (включая ручную).
            ButtonSegment(
              value: ImportRuleAction.enable,
              label: _oneLine(getLocalText.s("Enable")),
              icon: const Icon(Icons.check_circle_outline, size: 18),
            ),
            ButtonSegment(
              value: ImportRuleAction.replace,
              label: _oneLine(getLocalText.s("Replace")),
              icon: const Icon(Icons.find_replace, size: 18),
            ),
          ],
          selected: {_action},
          onSelectionChanged: (s) => setState(() => _action = s.first),
        ),
        const SizedBox(height: 8),
        Text(
          switch (_action) {
            ImportRuleAction.replace =>
              getLocalText.s("Writes a new value into the matching nodes."),
            ImportRuleAction.disable => getLocalText.s(
                "Hides matching nodes from routing. They stay visible, struck through."),
            // §332 — правила последовательные: Enable первым в списке
            // сбрасывает прошлые отключения перед новыми Disable-правилами.
            ImportRuleAction.enable => getLocalText.s(
                "Re-enables matching nodes, clearing disable marks from rules and manual toggles. Later rules can still disable them."),
          },
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),

        if (isReplace) ...[
          const SizedBox(height: 16),
          _pathField(
            controller: _targetPath,
            label: getLocalText.s("Target path"),
            hint: 'tls.utls.fingerprint', // l10n-exempt: JSON path example
            // §307 — пустая цель = substitute по всему узлу.
            helper: _replaceMode == ImportRuleReplaceMode.substitute
                ? getLocalText
                    .s("Leave empty to substitute across the whole node")
                : null,
          ),
          const SizedBox(height: 12),
          SegmentedButton<ImportRuleReplaceMode>(
            segments: [
              ButtonSegment(
                value: ImportRuleReplaceMode.set,
                label: Text(getLocalText.s("Set whole value")),
              ),
              ButtonSegment(
                value: ImportRuleReplaceMode.substitute,
                label: Text(getLocalText.s("Substitute part")),
              ),
            ],
            selected: {_replaceMode},
            onSelectionChanged: (s) => setState(() => _replaceMode = s.first),
          ),
          if (_replaceMode == ImportRuleReplaceMode.substitute) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _substitute,
              style: const TextStyle(fontFamily: 'monospace'),
              decoration: InputDecoration(
                labelText: getLocalText.s("Find inside the value"),
                helperText:
                    getLocalText.s("Empty reuses the condition pattern"),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _replacement,
            style: const TextStyle(fontFamily: 'monospace'),
            decoration: InputDecoration(
              labelText: getLocalText.s("New value"),
              hintText: 'chrome', // l10n-exempt: uTLS fingerprint value
              helperText: getLocalText.s(r"Use $1, $2 for regex capture groups"),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          if (_replaceMode == ImportRuleReplaceMode.set)
            CheckboxListTile(
              value: _createMissing,
              onChanged: (v) => setState(() => _createMissing = v ?? true),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                  getLocalText.s("Create the field if the node has none")),
            ),
        ],

        if (blocker != null) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(Icons.error_outline,
                  size: 16, color: theme.colorScheme.error),
              const SizedBox(width: 6),
              Expanded(
                child: Text(blocker,
                    style: TextStyle(
                        fontSize: 12, color: theme.colorScheme.error)),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _conditionCard(BuildContext context, int i) {
    final theme = Theme.of(context);
    final c = _conds[i];
    final badRegex = c.op == ImportRuleOperator.matches &&
        c.pattern.text.isNotEmpty &&
        c.toCondition().compiledPattern == null;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: _pathField(
                    controller: c.path,
                    label: getLocalText.s("Path"),
                    // Пусто — валидный ввод: ищем по всему узлу.
                    hint: getLocalText.s("whole node"),
                  ),
                ),
                if (_conds.length > 1)
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    tooltip: getLocalText.s("Delete"),
                    onPressed: () => setState(() {
                      _conds.removeAt(i).dispose();
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 4,
                  child: DropdownButtonFormField<ImportRuleOperator>(
                    initialValue: c.op,
                    isDense: true,
                    // Узкий экран и длинный перевод: текст сжимается, а не
                    // вылезает за поле.
                    isExpanded: true,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: ImportRuleOperator.contains,
                        child: Text(getLocalText.s("contains")),
                      ),
                      DropdownMenuItem(
                        value: ImportRuleOperator.equals,
                        child: Text(getLocalText.s("equals")),
                      ),
                      DropdownMenuItem(
                        value: ImportRuleOperator.matches,
                        child: Text(getLocalText.s("matches")),
                      ),
                    ],
                    onChanged: (v) => setState(
                        () => c.op = v ?? ImportRuleOperator.contains),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 6,
                  child: TextField(
                    controller: c.pattern,
                    style: const TextStyle(fontFamily: 'monospace'),
                    decoration: InputDecoration(
                      labelText: getLocalText.s("Value"),
                      errorText: badRegex
                          ? getLocalText.s("Invalid regular expression")
                          : null,
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: CheckboxListTile(
                    value: c.negate,
                    onChanged: (v) => setState(() => c.negate = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(getLocalText.s("Not"),
                        style: const TextStyle(fontSize: 12)),
                  ),
                ),
                Expanded(
                  child: CheckboxListTile(
                    value: c.caseSensitive,
                    onChanged: (v) =>
                        setState(() => c.caseSensitive = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(getLocalText.s("Case-sensitive"),
                        style: const TextStyle(fontSize: 12)),
                  ),
                ),
              ],
            ),
            if (c.op == ImportRuleOperator.matches)
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  getLocalText
                      .s(r"Capture groups are available as $1, $2 in Replace"),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Подпись кнопки одной строкой: длинная сжимается, а не рвётся по букве.
  Widget _oneLine(String text) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(text, maxLines: 1, softWrap: false),
      );

  /// Поле пути. С подсказками ([ImportRuleEditorScreen.paths]) — комбобокс:
  /// то же текстовое поле с ▾, любой путь можно набрать руками.
  Widget _pathField({
    required TextEditingController controller,
    required String label,
    required String hint,
    String? helper,
  }) {
    if (widget.paths.isEmpty) {
      return TextField(
        controller: controller,
        style: const TextStyle(fontFamily: 'monospace'),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: helper,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      );
    }
    return DropdownMenu<String>(
      controller: controller,
      requestFocusOnTap: true,
      enableFilter: true,
      // Без подсветки первой подходящей подсказки: иначе Done на клавиатуре
      // подменяет набранный путь (`server` → `server_port`).
      enableSearch: false,
      label: Text(label),
      hintText: hint,
      helperText: helper,
      expandedInsets: EdgeInsets.zero,
      menuHeight: 320,
      textStyle: const TextStyle(fontFamily: 'monospace'),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
        isDense: true,
      ),
      dropdownMenuEntries: [
        for (final p in widget.paths) DropdownMenuEntry(value: p, label: p),
      ],
      onSelected: (v) {
        if (v != null) controller.text = v;
      },
    );
  }

  /// Вкладка «Matches» — прогон правила ТЕМ ЖЕ движком, что и применение:
  /// что показано здесь, то и произойдёт при Apply.
  Widget _matchesTab(BuildContext context) {
    final theme = Theme.of(context);
    Widget note(String text) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        );

    if (_saveBlocker != null) {
      return note(getLocalText.s("Finish the rule to see what it matches."));
    }
    // Тумблер правила в списке предпросмотру не указ: показываем, что
    // правило сделает, когда включено.
    final preview = widget.preview(_current().copyWith(enabled: true));
    if (preview.total == 0) return note(widget.noSamplesText);
    final hits = preview.hits;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: theme.colorScheme.surfaceContainerHighest,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(
                hits.isEmpty
                    ? Icons.remove_circle_outline
                    : Icons.check_circle_outline,
                size: 18,
                color: hits.isEmpty
                    ? theme.colorScheme.outline
                    : theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  getLocalText.s("%1\$d of %2\$d nodes match",
                      hits.length, preview.total),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: hits.isEmpty
              ? note(getLocalText.s(
                  "No nodes match. Check the path against a node's JSON."))
              : ListView.separated(
                  itemCount: hits.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final hit = hits[i];
                    // §332 — тристейт: true=Disable, false=Enable, null=текст
                    // (следы замен или причина «останется как был»).
                    final (icon, color, subtitle) = switch (hit.disabled) {
                      true => (
                          Icons.block,
                          Colors.orange,
                          getLocalText.s("Will be disabled"),
                        ),
                      false => (
                          Icons.check_circle_outline,
                          Colors.green,
                          getLocalText.s("Will be enabled"),
                        ),
                      null => (Icons.find_replace, Colors.blue, hit.detail),
                    };
                    return ListTile(
                      dense: true,
                      leading: Icon(icon, size: 20, color: color),
                      title: Text(
                        hit.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        subtitle,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: hit.disabled == null ? 'monospace' : null,
                          fontSize: 11,
                          color: hit.disabled == null
                              ? theme.colorScheme.onSurfaceVariant
                              : color,
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// Черновик условия в редакторе: контроллеры полей + не-текстовые флаги.
class _CondDraft {
  final TextEditingController path;
  final TextEditingController pattern;
  ImportRuleOperator op;
  bool negate;
  bool caseSensitive;

  _CondDraft({
    required this.path,
    required this.pattern,
    required this.op,
    required this.negate,
    required this.caseSensitive,
  });

  factory _CondDraft.empty(VoidCallback onChanged) => _CondDraft(
        path: TextEditingController()..addListener(onChanged),
        pattern: TextEditingController()..addListener(onChanged),
        op: ImportRuleOperator.contains,
        negate: false,
        caseSensitive: false,
      );

  factory _CondDraft.from(ImportRuleCondition c, VoidCallback onChanged) =>
      _CondDraft(
        path: TextEditingController(text: c.path)..addListener(onChanged),
        pattern: TextEditingController(text: c.pattern)..addListener(onChanged),
        op: c.op,
        negate: c.negate,
        caseSensitive: c.caseSensitive,
      );

  ImportRuleCondition toCondition() => ImportRuleCondition(
        path: path.text.trim(),
        op: op,
        pattern: pattern.text,
        negate: negate,
        caseSensitive: caseSensitive,
      );

  void dispose() {
    path.dispose();
    pattern.dispose();
  }
}
