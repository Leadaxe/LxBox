/// Фича 565 фаза B (контракт 1.1.78 §74) — редактор свёртки папки или
/// подписки в группу: галочка, режим (Manual / Auto / Both), имя группы и
/// параметры автовыбора — те же поля и умолчания, что у автовыбора
/// Направления (`direction_edit_screen.dart`).
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/direction.dart';
import '../models/server_list.dart';
import '../models/source_replace.dart';
import '../services/tag_resolver.dart';
import '../services/l10n/locale_controller.dart';
import '../widgets/adaptive_field_row.dart';
import '../widgets/ui_helpers.dart';
import '../widgets/safe_bottom.dart';
import '../widgets/urltest_idle_hint.dart';
import '../widgets/urltest_mode_picker.dart';

/// Итог редактора: `null` у [replace] — свёртка снята.
typedef SourceReplaceResult = ({SourceReplace? replace});

/// §568 / задача 570 — кто уже носит имя, которое вводят группе свёртки.
enum ReplaceTagOwner { node, fold, direction }

/// §568 / задача 570 — занятые имена для предупреждения редактора свёртки:
/// теги узлов других источников (с их префиксом), имена других свёрток и
/// теги Направлений. Свой источник [selfId] не считается: его узлы свёртка
/// и заменяет. При совпадении побеждает первый вид в порядке Направление →
/// свёртка → узел.
Map<String, ReplaceTagOwner> replaceTagOwnersOf({
  required Iterable<ServerList> sources,
  required String selfId,
  List<Direction> directions = const [],
}) {
  final out = <String, ReplaceTagOwner>{};
  for (final l in sources) {
    if (l.id == selfId) continue;
    for (final n in l.nodes) {
      out[TagResolver.displayTag(l.tagPrefix, n.tag)] = ReplaceTagOwner.node;
    }
  }
  for (final l in sources) {
    final r = l.replace;
    if (l.id == selfId || r == null || r.tag.trim().isEmpty) continue;
    out[r.tag] = ReplaceTagOwner.fold;
  }
  for (final d in directions) {
    out[d.tag] = ReplaceTagOwner.direction;
  }
  return out;
}

/// Открывает редактор. `null` — ушли без сохранения.
Future<SourceReplaceResult?> openSourceReplaceEditor(
  BuildContext context, {
  required SourceReplace? initial,
  required String defaultTag,
  Map<String, ReplaceTagOwner> takenTags = const {},
}) =>
    Navigator.push<SourceReplaceResult>(
      context,
      MaterialPageRoute(
        builder: (_) => SourceReplaceScreen(
            initial: initial, defaultTag: defaultTag, takenTags: takenTags),
      ),
    );

class SourceReplaceScreen extends StatefulWidget {
  const SourceReplaceScreen({
    super.key,
    required this.initial,
    required this.defaultTag,
    this.takenTags = const {},
  });

  final SourceReplace? initial;

  /// §568 / задача 570 — занятые имена ([replaceTagOwnersOf]): редактор
  /// предупреждает, но сохранять не мешает.
  final Map<String, ReplaceTagOwner> takenTags;

  /// Имя группы по умолчанию — имя источника.
  final String defaultTag;

  @override
  State<SourceReplaceScreen> createState() => _SourceReplaceScreenState();
}

class _SourceReplaceScreenState extends State<SourceReplaceScreen> {
  late bool _on;
  late ReplaceMode _mode;
  late final TextEditingController _tagCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _intervalCtrl;
  late final TextEditingController _toleranceCtrl;
  late final TextEditingController _idleCtrl;
  late final TextEditingController _poolCtrl;
  late final TextEditingController _poolToleranceCtrl;
  late UrltestMode _autoMode;
  late bool _interrupt;
  late Set<StickyHashKey> _sticky;
  /// `sticky_hash` как записан, если в нём есть элементы без чипа.
  late List<String> _stickyAsRead;

  @override
  void initState() {
    super.initState();
    final r = widget.initial;
    _on = r != null;
    _mode = r?.mode ?? ReplaceMode.both;
    _tagCtrl = TextEditingController(
        text: r == null || r.tag.isEmpty ? widget.defaultTag : r.tag);
    final a = r?.auto ?? const DirectionAuto();
    _urlCtrl = TextEditingController(text: a.url);
    _intervalCtrl = TextEditingController(text: a.interval);
    _toleranceCtrl = TextEditingController(text: '${a.tolerance}');
    _idleCtrl = TextEditingController(text: a.idleTimeout);
    _poolCtrl = TextEditingController(text: '${a.pool}');
    _poolToleranceCtrl = TextEditingController(text: '${a.poolTolerance}');
    // §612 — автовыбор, которого у свёртки ещё нет, предлагается failover.
    _autoMode = r?.auto?.mode ?? kNewAutoMode;
    _interrupt = a.interruptExistConnections;
    _sticky = a.stickyHash.toSet();
    _stickyAsRead = a.stickyAsRead;
    for (final c in _ctrls) {
      c.addListener(_changed);
    }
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

  void _changed() => setState(() {});

  @override
  void dispose() {
    for (final c in _ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  String _orDefault(TextEditingController c, String fallback) {
    final v = c.text.trim();
    return v.isEmpty ? fallback : v;
  }

  /// §568 / задача 570 — предупреждение о занятом имени (не запрет):
  /// узел-тёзка получит суффикс, две свёртки с одним именем дадут две
  /// группы с одним тегом, Направление-тёзка спорит с группой за ссылки.
  String? _tagClash() {
    final tag = _orDefault(_tagCtrl, widget.defaultTag.trim());
    return switch (widget.takenTags[tag]) {
      ReplaceTagOwner.node => getLocalText.s(
          "A server already has this name — it will get a numeric suffix."),
      ReplaceTagOwner.fold =>
        getLocalText.s("Another replace group already has this name."),
      ReplaceTagOwner.direction =>
        getLocalText.s("A direction already has this name."),
      null => null,
    };
  }

  SourceReplace? _snapshot() {
    if (!_on) return null;
    final tag = _orDefault(_tagCtrl, widget.defaultTag.trim());
    if (_mode == ReplaceMode.manual) {
      return SourceReplace(mode: _mode, tag: tag);
    }
    return SourceReplace(
      mode: _mode,
      tag: tag,
      auto: DirectionAuto(
        url: _orDefault(_urlCtrl, const DirectionAuto().url),
        interval: _orDefault(_intervalCtrl, '15m'),
        tolerance: clampDirectionTolerance(
            int.tryParse(_toleranceCtrl.text.trim()) ?? 50),
        idleTimeout: _orDefault(_idleCtrl, '30m'),
        interruptExistConnections: _interrupt,
        mode: _autoMode,
        pool: clampDirectionPool(int.tryParse(_poolCtrl.text.trim()) ?? 3),
        poolTolerance: clampDirectionPoolTolerance(
            int.tryParse(_poolToleranceCtrl.text.trim()) ?? 0),
        stickyHash: StickyHashKey.values.where(_sticky.contains).toList(),
        stickyAsRead: _stickyAsRead,
      ),
    );
  }

  /// §626 — Back (системный, жест, стрелка AppBar) с правками: общий
  /// диалог Discard / Keep / Save (§219). Save — как кнопка экрана.
  Future<void> _handleBack() async {
    final snap = _snapshot();
    if (snap == widget.initial) {
      Navigator.pop<SourceReplaceResult>(context);
      return;
    }
    final action = await showUnsavedChangesDialog(context); // §219
    if (!mounted) return;
    if (action == 'save') {
      Navigator.pop<SourceReplaceResult>(context, (replace: snap));
    } else if (action == 'discard') {
      Navigator.pop<SourceReplaceResult>(context);
    }
    // 'keep' / null (dismiss) — остаёмся.
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final snap = _snapshot();
    final dirty = snap != widget.initial;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handleBack());
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text(getLocalText.s("Replace with a group")),
        actions: [
          IconButton(
            key: const ValueKey('source-replace-save'),
            tooltip: getLocalText.s("Save"),
            icon: const Icon(Icons.check),
            onPressed: dirty
                ? () => Navigator.pop<SourceReplaceResult>(
                    context, (replace: snap))
                : null,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16).withSafeBottom(context),
        children: [
          SwitchListTile(
            key: const ValueKey('source-replace-toggle'),
            contentPadding: EdgeInsets.zero,
            title: Text(getLocalText.s("Replace with a group")),
            subtitle: Text(getLocalText.s(
                "Directions and rules see one group instead of every server")),
            value: _on,
            onChanged: (v) => setState(() => _on = v),
          ),
          if (_on) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _tagCtrl,
              decoration: InputDecoration(
                labelText: getLocalText.s("Group name"),
                hintText: widget.defaultTag,
                border: const OutlineInputBorder(),
                isDense: true,
                helperText: _tagClash(),
                helperMaxLines: 3,
                helperStyle: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
            const SizedBox(height: 12),
            SegmentedButton<ReplaceMode>(
              segments: [
                ButtonSegment(
                    value: ReplaceMode.manual,
                    label: Text(getLocalText.s("Manual"))),
                ButtonSegment(
                    value: ReplaceMode.auto,
                    label: Text(getLocalText.s("Auto"))),
                ButtonSegment(
                    value: ReplaceMode.both,
                    label: Text(getLocalText.s("Both"))),
              ],
              selected: {_mode},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
            const SizedBox(height: 4),
            Text(
              switch (_mode) {
                ReplaceMode.manual =>
                  getLocalText.s("You pick the server in the group"),
                ReplaceMode.auto =>
                  getLocalText.s("The group picks a server by latency"),
                ReplaceMode.both => getLocalText.s(
                    "You pick the server; the first option picks by latency"),
              },
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
            if (_mode != ReplaceMode.manual) ..._autoFields(cs),
          ],
        ],
      ),
      ),
    );
  }

  List<Widget> _autoFields(ColorScheme cs) {
    InputDecoration deco(String label, {String? hint, String? helper}) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: helper,
          helperMaxLines: 5,
          border: const OutlineInputBorder(),
          isDense: true,
        );
    final interval = _orDefault(_intervalCtrl, '15m');
    final idle = _orDefault(_idleCtrl, '30m');
    return [
      const SizedBox(height: 16),
      TextField(controller: _urlCtrl, decoration: deco(getLocalText.s("Test URL"))),
      const SizedBox(height: 8),
      // 782 — при крупном шрифте поля встают столбцом.
      AdaptiveFieldRow(
        labels: [
          getLocalText.s("Interval"),
          if (_autoMode == UrltestMode.fastest) getLocalText.s("Tolerance (ms)"),
        ],
        children: [
          Expanded(
            child: TextField(
              controller: _intervalCtrl,
              // l10n-exempt: duration literal, locale-independent
              decoration: deco(getLocalText.s("Interval"),
                  hint: '15m',
                  helper: getLocalText.s("Larger values save battery")),
            ),
          ),
          // §612/§773 — tolerance читает только fastest: у hold, balancer
          // и failover поле скрыто, значение хранится.
          if (_autoMode == UrltestMode.fastest) ...[
            Expanded(
              child: TextField(
                controller: _toleranceCtrl,
                keyboardType: TextInputType.number,
                decoration: deco(getLocalText.s("Tolerance (ms)")),
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _idleCtrl,
        // l10n-exempt: duration literal, locale-independent
        decoration: deco(getLocalText.s("Idle timeout"), hint: '30m'),
      ),
      if (urltestIdleRaiseTarget(interval, idle) case final target?) ...[
        const SizedBox(height: 4),
        UrltestIdleRaiseHint(target: target),
      ],
      const SizedBox(height: 12),
      Text(getLocalText.s("Mode"),
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      const SizedBox(height: 6),
      // §773 — четыре режима сеткой, подписи общие с лаунчером.
      ModeGrid<UrltestMode>(
        options: urltestModeOptions(),
        selected: _autoMode,
        onSelected: (m) => setState(() => _autoMode = m),
      ),
      const SizedBox(height: 4),
      Text(urltestModeHint(_autoMode),
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
      if (_autoMode == UrltestMode.balancer) ...[
        const SizedBox(height: 10),
        AdaptiveFieldRow(
          crossAxisAlignment: CrossAxisAlignment.center,
          labels: [
            getLocalText.s("Pool size"),
            getLocalText.s("Pool tolerance (ms)"),
          ],
          children: [
            Expanded(
              child: TextField(
                controller: _poolCtrl,
                keyboardType: TextInputType.number,
                decoration: deco(getLocalText.s("Pool size")),
              ),
            ),
            Expanded(
              child: TextField(
                controller: _poolToleranceCtrl,
                keyboardType: TextInputType.number,
                decoration: deco(getLocalText.s("Pool tolerance (ms)"),
                    helper: getLocalText.s("0 = keep pool full")),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(getLocalText.s("Sticky session by"),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          children: [
            for (final k in StickyHashKey.values)
              FilterChip(
                // l10n-exempt: core key names
                label: Text(k.wire.replaceAll('_', ' '),
                    style: const TextStyle(fontSize: 12)),
                selected: _sticky.contains(k),
                onSelected: (sel) => setState(
                    () => sel ? _sticky.add(k) : _sticky.remove(k)),
              ),
          ],
        ),
      ],
      CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(getLocalText.s("Interrupt connections on switch"),
            style: const TextStyle(fontSize: 14)),
        value: _interrupt,
        onChanged: (v) => setState(() => _interrupt = v ?? false),
      ),
    ];
  }
}
