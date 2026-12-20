import 'package:flutter/material.dart';

import '../models/direction.dart';
import '../widgets/ui_helpers.dart';
import 'home/filter_widgets.dart' show NegateToggle;
import 'node_filter_picker_screen.dart';
import '../models/source_replace.dart';
import '../services/l10n/locale_controller.dart';
import '../widgets/safe_bottom.dart';
import '../widgets/urltest_idle_hint.dart';
import '../widgets/urltest_mode_picker.dart';
import '../services/settings_storage.dart' show SettingsStorage, DirectionDeleteImpact;
import '../widgets/adaptive_field_row.dart';
import '../widgets/delete_retarget_dialog.dart';
import '../widgets/outbound_picker.dart' show OutboundOption;
import 'routing_screen/routing_screen_helpers.dart' show RoutingHelpers;

/// §125 — полноэкранный редактор Направления роутинга. Идиома проекта
/// ([custom_rule_edit_screen.dart], [dns_server_edit_screen.dart]):
/// Navigator.push + PopScope back-guard (Save/Keep/Discard) + AppBar
/// delete/save. tag read-only (системный), label — единственное «имя».
///
/// Live-превью regex: [nodePool] — пул кандидатов Направления от сборщика
/// (§674, `directionPoolPreview`), не снимок ядра: состав селектора решает
/// сборка, и превью работает без поднятого туннеля. Пока пул считается —
/// спиннер; пустой результат фильтра — «No nodes match».
class DirectionEditScreen extends StatefulWidget {
  const DirectionEditScreen({
    super.key,
    required this.initial,
    required this.canDelete,
    required this.nodePool,
    this.directionsAbove = const [],
    this.foldCandidates = const [],
    this.deleteImpact,
    this.deleteTargets,
  });

  final Direction initial;

  /// Задача 783 — что задевает удаление (по умолчанию из хранения,
  /// `SettingsStorage.directionDeleteImpact`). Для тестов.
  final Future<DirectionDeleteImpact> Function()? deleteImpact;

  /// Задача 783 — цели замены в подтверждении удаления (по умолчанию —
  /// пикер цели правила по Направлениям хранения без удаляемого). Для тестов.
  final List<OutboundOption>? deleteTargets;

  /// vpn-1 неудаляем → false. Прочие → true.
  final bool canDelete;

  /// §674 — пул кандидатов Направления по хранилищу (теги, из которых сборка
  /// формирует состав `<tag>` до фильтра) для live-превью фильтров.
  final Future<List<String>> nodePool;

  /// §393 A3 — Направления, стоящие ВЫШЕ редактируемого по списку: только их
  /// законно взять опцией (`include`). Порядок исключает циклы по построению,
  /// поэтому форма кандидатов ниже не предлагает вовсе (эталон —
  /// `tagsAbove` лаунчера). У самого верхнего список пуст, и секция не
  /// рисуется.
  final List<Direction> directionsAbove;

  /// §568 / задача 570 — свёртки источников в группу (§74): их `tag` тоже
  /// законная опция Направления (`include`), сборка разворачивает его в
  /// группу свёртки. Циклов свёртка не даёт — она на Направления не
  /// ссылается, поэтому ограничения «только выше» у неё нет.
  final List<FoldCandidate> foldCandidates;

  @override
  State<DirectionEditScreen> createState() => _DirectionEditScreenState();
}

class _DirectionEditScreenState extends State<DirectionEditScreen> {
  /// §674 — null, пока пул считается.
  List<String>? _nodePool;
  late final TextEditingController _labelCtrl;
  late final TextEditingController _nodeFilterCtrl;
  late final TextEditingController _defaultFilterCtrl;
  late final TextEditingController _autoUrlCtrl;
  late final TextEditingController _autoIntervalCtrl;
  late final TextEditingController _autoToleranceCtrl;
  late final TextEditingController _autoIdleCtrl;
  // §208 — balancer-поля (round_robin)
  late final TextEditingController _autoPoolCtrl;
  late final TextEditingController _autoPoolToleranceCtrl;

  late bool _includeDirect;
  late bool _includeBlock;

  /// §393 A3 — выбранные теги других Направлений. Set для O(1) галок; в
  /// снапшот уезжает списком в порядке [DirectionEditScreen.directionsAbove]
  /// (детерминизм diff/JSON — как со sticky_hash).
  late Set<String> _include;
  late bool _isDetour;
  late bool _interrupt;
  late bool _nodeFilterInvert;
  late bool _autoEnabled;
  late bool _autoInterrupt;
  // §208 — режим балансировки + набор sticky-ключей (round_robin)
  late UrltestMode _autoMode;
  late Set<StickyHashKey> _autoSticky;
  /// `sticky_hash` как записан, если в нём есть элементы без чипа.
  late List<String> _autoStickyAsRead;

  @override
  void initState() {
    super.initState();
    // §674 — пул от сборщика приходит асинхронно (isolate); до него превью
    // показывает спиннер. Ошибка сборки пула — пустой пул, не вечный спиннер.
    widget.nodePool.then(
      (v) {
        if (mounted) setState(() => _nodePool = v);
      },
      onError: (Object _) {
        if (mounted) setState(() => _nodePool = const []);
      },
    );
    final c = widget.initial;
    _labelCtrl = TextEditingController(text: c.label);
    _nodeFilterCtrl = TextEditingController(text: c.nodeFilter);
    _defaultFilterCtrl = TextEditingController(text: c.defaultFilter);
    _includeDirect = c.includeDirect;
    _includeBlock = c.includeBlock;
    _include = c.include.toSet();
    _isDetour = c.isDetour;
    _interrupt = c.interruptExistConnections;
    _nodeFilterInvert = c.nodeFilterInvert;
    _autoEnabled = c.auto != null;

    final a = c.auto ?? const DirectionAuto();
    _autoUrlCtrl = TextEditingController(text: a.url);
    _autoIntervalCtrl = TextEditingController(text: a.interval);
    _autoToleranceCtrl = TextEditingController(text: a.tolerance.toString());
    _autoIdleCtrl = TextEditingController(text: a.idleTimeout);
    _autoInterrupt = a.interruptExistConnections;
    // §208 — balancer. §612 — автовыбор, которого у Направления ещё нет,
    // предлагается в режиме failover.
    _autoMode = c.auto?.mode ?? kNewAutoMode;
    _autoPoolCtrl = TextEditingController(text: a.pool.toString());
    _autoPoolToleranceCtrl =
        TextEditingController(text: a.poolTolerance.toString());
    _autoSticky = a.stickyHash.toSet();
    _autoStickyAsRead = a.stickyAsRead;

    for (final ctrl in [
      _labelCtrl,
      _nodeFilterCtrl,
      _defaultFilterCtrl,
      _autoUrlCtrl,
      _autoIntervalCtrl,
      _autoToleranceCtrl,
      _autoIdleCtrl,
      _autoPoolCtrl,
      _autoPoolToleranceCtrl,
    ]) {
      ctrl.addListener(_onAnyChange);
    }
  }

  @override
  void dispose() {
    for (final ctrl in [
      _labelCtrl,
      _nodeFilterCtrl,
      _defaultFilterCtrl,
      _autoUrlCtrl,
      _autoIntervalCtrl,
      _autoToleranceCtrl,
      _autoIdleCtrl,
      _autoPoolCtrl,
      _autoPoolToleranceCtrl,
    ]) {
      ctrl.dispose();
    }
    super.dispose();
  }

  void _onAnyChange() => setState(() {}); // live-превью + dirty-индикатор

  /// Собирает редактируемое состояние в [Direction] (tag/enabled immutable —
  /// берутся из initial).
  Direction _snapshot() {
    final c = widget.initial;
    return c.copyWith(
      label: _labelCtrl.text.trim().isEmpty
          ? c.tag
          : _labelCtrl.text.trim(),
      includeDirect: _includeDirect,
      includeBlock: _includeBlock,
      // §393 A3 — сохраняем ТОЛЬКО живых кандидатов сверху: галка снятая
      // потому, что Направление уехало вниз, честно уходит из данных, а не
      // висит битой ссылкой. Порядок — по списку кандидатов.
      include: _includeSnapshot(),
      isDetour: _isDetour,
      nodeFilter: _nodeFilterCtrl.text.trim(),
      nodeFilterInvert: _nodeFilterInvert,
      defaultFilter: _defaultFilterCtrl.text.trim(),
      interruptExistConnections: _interrupt,
      clearAuto: !_autoEnabled,
      auto: _autoEnabled
          ? DirectionAuto(
              url: _autoUrlValue,
              interval: _autoIntervalValue,
              // §219/§221 — tolerance/pool/poolTolerance клэмпим ЗДЕСЬ (как в
              // DirectionAuto.toJson/copyWith): прямой конструктор не клэмпит,
              // иначе снапшот в памяти (для _isDirty) расходился бы с тем, что
              // реально персистится (uint16 [0,65535], pool≥1).
              tolerance: clampDirectionTolerance(
                  int.tryParse(_autoToleranceCtrl.text.trim()) ?? 50),
              idleTimeout: _autoIdleValue,
              interruptExistConnections: _autoInterrupt,
              // §208 — balancer (значимы только при round_robin, но храним всегда
              // — переключение режима не теряет настройки пула).
              mode: _autoMode,
              pool: clampDirectionPool(
                  int.tryParse(_autoPoolCtrl.text.trim()) ?? 3),
              poolTolerance: clampDirectionPoolTolerance(
                  int.tryParse(_autoPoolToleranceCtrl.text.trim()) ?? 0),
              // Set→List в фиксированном порядке enum (детерминизм diff/JSON).
              stickyHash: StickyHashKey.values
                  .where(_autoSticky.contains)
                  .toList(),
              stickyAsRead: _autoStickyAsRead,
            )
          : null,
    );
  }

  /// §393 A3 + §568 — опции: сохраняем ТОЛЬКО живых кандидатов (Направления
  /// выше и свёртки): галка, снятая потому, что кандидат ушёл, честно
  /// уходит из данных, а не висит битой ссылкой. Порядок сохранённых —
  /// прежний (порядок опций в селекторе значим), новые — в порядке
  /// кандидатов после них.
  List<String> _includeSnapshot() {
    final candidates = [
      for (final d in widget.directionsAbove) d.tag,
      for (final f in widget.foldCandidates) f.tag,
    ];
    final live = candidates.toSet();
    final out = <String>[
      for (final t in widget.initial.include)
        if (live.contains(t) && _include.contains(t)) t,
    ];
    for (final t in candidates) {
      if (_include.contains(t) && !out.contains(t)) out.add(t);
    }
    return out;
  }

  bool _isDirty() {
    final s = _snapshot();
    final i = widget.initial;
    return s.label != i.label ||
        s.includeDirect != i.includeDirect ||
        s.includeBlock != i.includeBlock ||
        !_sameTags(s.include, i.include) ||
        s.isDetour != i.isDetour ||
        s.nodeFilter != i.nodeFilter ||
        s.nodeFilterInvert != i.nodeFilterInvert ||
        s.defaultFilter != i.defaultFilter ||
        s.interruptExistConnections != i.interruptExistConnections ||
        (s.auto == null) != (i.auto == null) ||
        (s.auto != null &&
            i.auto != null &&
            (s.auto!.url != i.auto!.url ||
                s.auto!.interval != i.auto!.interval ||
                s.auto!.tolerance != i.auto!.tolerance ||
                s.auto!.idleTimeout != i.auto!.idleTimeout ||
                s.auto!.interruptExistConnections !=
                    i.auto!.interruptExistConnections ||
                // §208 — balancer-поля
                s.auto!.mode != i.auto!.mode ||
                s.auto!.pool != i.auto!.pool ||
                s.auto!.poolTolerance != i.auto!.poolTolerance ||
                !_sameSticky(s.auto!.stickyHash, i.auto!.stickyHash)));
  }

  /// §393 A3 — подсекция «Other directions» внутри блока состава: чекбокс на
  /// каждое Направление ВЫШЕ текущего. Пустой список кандидатов → подсекции
  /// нет вовсе, вместе с разделителем и заголовком (у самого верхнего
  /// включать нечего, и заголовок над пустотой только сбивал бы с толку).
  List<Widget> _includeSection(ColorScheme cs) {
    if (widget.directionsAbove.isEmpty && widget.foldCandidates.isEmpty) {
      return const [];
    }
    return [
      if (widget.directionsAbove.isNotEmpty) ...[
      const Divider(height: 20),
      Text(getLocalText.s("Other directions"),
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      Text(getLocalText.s("only directions listed above this one"),
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
      const SizedBox(height: 4),
      for (final d in widget.directionsAbove)
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          visualDensity: VisualDensity.compact,
          title: Text(d.displayLabel, style: const TextStyle(fontSize: 14)),
          subtitle: Text(d.tag,
              style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: cs.onSurfaceVariant)),
          value: _include.contains(d.tag),
          onChanged: (v) => _toggleInclude(d.tag, v ?? false),
        ),
      ],
      // §568 / задача 570 — группы свёрток источников.
      if (widget.foldCandidates.isNotEmpty) ...[
        const Divider(height: 20),
        Text(getLocalText.s("Replace groups"),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        Text(getLocalText.s("a folder or subscription replaced with one group"),
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
        // §686 п.12 — галка ставит группу в служебный блок селектора мимо
        // фильтра; в urltest-двойник группы не идут (§322/§565).
        Text(
            getLocalText.s(
                "A ticked group joins even when the filter does not match it, and goes above the servers. Groups never join the Direction's auto group."),
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
        const SizedBox(height: 4),
        for (final f in widget.foldCandidates)
          CheckboxListTile(
            key: ValueKey('direction-include-fold-${f.tag}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            visualDensity: VisualDensity.compact,
            title: Text(f.tag, style: const TextStyle(fontSize: 14)),
            subtitle: Text(f.source,
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
            value: _include.contains(f.tag),
            onChanged: (v) => _toggleInclude(f.tag, v ?? false),
          ),
      ],
    ];
  }

  void _toggleInclude(String tag, bool on) => setState(() {
        on ? _include.add(tag) : _include.remove(tag);
      });

  /// §393 A3 — равенство include-наборов (порядок детерминирован снапшотом,
  /// но сравниваем как последовательности: порядок опций в селекторе значим).
  static bool _sameTags(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// §208 — равенство sticky-наборов (порядок детерминирован в _snapshot, но
  /// сравниваем как множества — безопаснее).
  static bool _sameSticky(List<StickyHashKey> a, List<StickyHashKey> b) =>
      a.length == b.length && a.toSet().containsAll(b);

  Future<void> _handleBack() async {
    if (!_isDirty()) {
      Navigator.pop(context);
      return;
    }
    final action = await showUnsavedChangesDialog(context); // §219
    if (!mounted) return;
    if (action == 'save') {
      _save();
    } else if (action == 'discard') {
      Navigator.pop(context);
    }
  }

  void _save() {
    Navigator.pop(context, DirectionEditResult.saved(_snapshot()));
  }

  Future<void> _delete() async {
    // Задача 783 — подтверждение всегда: что перейдёт на выбранную цель
    // (правила, route_final, DNS) и что потеряет ссылку.
    final tag = widget.initial.tag;
    final impact = await (widget.deleteImpact?.call() ??
        SettingsStorage.directionDeleteImpact(tag));
    final options = widget.deleteTargets ?? await _deleteTargetsFromStorage(tag);
    if (!mounted) return;
    final target = await showDeleteRetargetDialog(
      context,
      title: getLocalText.s("Delete direction?"),
      lead: getLocalText.s(
          "Direction %s will be deleted.", '"${widget.initial.displayLabel}"'),
      refs: DeleteRefs(
        rules: impact.rules,
        routeFinal: impact.routeFinal,
        dnsServers: impact.dnsServers,
        detoursAndChains: [...impact.detours, ...impact.chains],
        groups: impact.groups,
        directionOptions: impact.includes,
      ),
      options: options,
    );
    if (target != null && mounted) {
      Navigator.pop(context, DirectionEditResult.deleted(target));
    }
  }

  /// Цели замены: пикер цели правила ([RoutingHelpers.outboundOptions]) без
  /// удаляемого тега и его `-auto` ([deleteReplacementTags]).
  static Future<List<OutboundOption>> _deleteTargetsFromStorage(
      String tag) async {
    final directions = await SettingsStorage.getDirections();
    final allowed = deleteReplacementTags(directions, tag).toSet();
    return [
      for (final o in RoutingHelpers.outboundOptions(directions))
        if (allowed.contains(o.tag)) OutboundOption(value: o.tag, label: o.label),
    ];
  }

  Future<void> _openFilterPicker() async {
    final pick = await Navigator.push<NodeFilterPick>(
      context,
      MaterialPageRoute(
        builder: (_) => NodeFilterPickerScreen(
          pattern: _nodeFilterCtrl.text,
          invert: _nodeFilterInvert,
          pool: _nodePool ?? const [],
        ),
      ),
    );
    if (pick == null || !mounted) return;
    setState(() {
      _nodeFilterCtrl.text = pick.pattern;
      _nodeFilterInvert = pick.invert;
    });
  }

  // ── live-превью regex ──

  /// Компиляция regex, null при невалидном.
  RegExp? _compile(String pattern) {
    if (pattern.isEmpty) return null;
    try {
      // §301 — node-filter regex регистронезависимы во всех точках (основное
      // окно, превью, подсчёт, билдер). Юзер вводит `warp`, ждёт единого
      // поведения; Dart RegExp не понимает inline `(?i)`, только этот флаг.
      return RegExp(pattern, caseSensitive: false);
    } catch (_) {
      return null;
    }
  }
  // §219 — _isValidRegex удалён: валидность выводится из _compile()!=null,
  // не компилируем один паттерн дважды за build.

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = widget.initial;
    final dirty = _isDirty();

    final nodeFilterText = _nodeFilterCtrl.text.trim();
    // §219 — компилируем RegExp ОДИН раз за build. Валидность выводим из
    // результата (раньше _isValidRegex + _compile компилили один паттерн дважды).
    final re = _compile(nodeFilterText);
    final nodeFilterValid = nodeFilterText.isEmpty || re != null;
    // §197 — превью учитывает инверсию (как билдер): invert → ноды НЕ матчащие.
    final pool = _nodePool ?? const <String>[];
    final matchedNodes = nodeFilterText.isEmpty
        ? pool
        : (re == null
            ? pool
            : pool
                .where((t) => re.hasMatch(t) != _nodeFilterInvert)
                .toList());

    final defaultText = _defaultFilterCtrl.text.trim();
    final defaultRe = _compile(defaultText);
    final defaultValid = defaultText.isEmpty || defaultRe != null;
    final defaultPick = (defaultText.isEmpty || defaultRe == null)
        ? null
        : _firstMatch(matchedNodes, defaultRe);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        appBar: AppBar(
          // Заголовок — label (как плитка Routing), tag — строкой ниже.
          title: Text(getLocalText.s("Edit direction · %s", c.displayLabel)),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _handleBack,
          ),
          actions: [
            if (widget.canDelete)
              IconButton(
                tooltip: getLocalText.s("Delete direction"),
                icon: Icon(Icons.delete_outline, color: cs.error),
                onPressed: _delete,
              ),
            IconButton(
              tooltip: getLocalText.s("Save"),
              icon: Icon(Icons.check,
                  color: dirty ? cs.primary : cs.onSurfaceVariant),
              onPressed: _save,
            ),
          ],
        ),
        // Бледный hint во всех полях формы — чтобы placeholder не сливался с
        // вводимым текстом (один источник через InputDecorationTheme).
        body: Theme(
          data: Theme.of(context).copyWith(
            inputDecorationTheme:
                Theme.of(context).inputDecorationTheme.copyWith(
                      hintStyle: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant.withAlpha(110),
                      ),
                    ),
          ),
          child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32).withSafeBottom(context),
          children: [
            // системный tag (read-only)
            Text(c.tag,
                style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    color: cs.onSurfaceVariant)),
            const SizedBox(height: 8),
            TextField(
              controller: _labelCtrl,
              decoration: InputDecoration(
                labelText: getLocalText.s("Title"),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              style: const TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 8),

            // ── Блок 1: СОСТАВ. Всё, что окажется опциями селектора этого
            // Направления, — одним блоком и в порядке сверху вниз:
            // direct-out, block, другие Направления. Раньше эти три галки
            // шли вперемешку с ролью (detour) и поведением при switch, и
            // юзер не видел, что это один и тот же список опций.
            _sectionHeader(
                theme,
                getLocalText.s("What goes into this direction"),
                getLocalText.s("options offered in the selector")),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              visualDensity: VisualDensity.compact,
              title: Text(getLocalText.s("Include direct-out"),
                  style: const TextStyle(fontSize: 14)),
              subtitle: Text(getLocalText.s("direct connection option in the selector"),
                  style: const TextStyle(fontSize: 11)),
              value: _includeDirect,
              onChanged: (v) => setState(() => _includeDirect = v ?? false),
            ),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              visualDensity: VisualDensity.compact,
              title: Text(getLocalText.s("Include block"),
                  style: const TextStyle(fontSize: 14)),
              subtitle: Text(getLocalText.s("drop traffic option in the selector"),
                  style: const TextStyle(fontSize: 11)),
              value: _includeBlock,
              onChanged: (v) => setState(() => _includeBlock = v ?? false),
            ),
            // §393 A3 — другие Направления опциями этого. Показываем ТОЛЬКО
            // стоящие выше по списку: UX-правило 026 (§673) — порядок списка
            // задаёт, кто кого включает, циклы исключены по построению;
            // ядру порядок безразличен (разрешает зависимости само).
            // У самого верхнего Направления кандидатов нет → подсекции нет.
            ...(_includeSection(cs)),
            const SizedBox(height: 12),

            // ── Блок 2: ПОВЕДЕНИЕ. Роль самого Направления (detour-мишень) и
            // что происходит с живыми соединениями при переключении — другая
            // ось, чем состав, поэтому отдельной секцией.
            _sectionHeader(theme, getLocalText.s("Behavior"),
                getLocalText.s("how this direction acts when used")),
            // §248/§274 — detour-флаг = разрешение выбирать Направление как
            // detour-мишень; роль в правилах ортогональна. Галка есть и у
            // главного Направления: она не меняет его роль цели правил по
            // умолчанию, только пускает его в пикеры «go through» (сохранение,
            // оставляющее его без серверов, отклоняет main_direction_guard).
            // Include block с detour совместим (§274 снял запрет Q1).
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              visualDensity: VisualDensity.compact,
              title: Text(getLocalText.s("Use as detour"),
                  style: const TextStyle(fontSize: 14)),
              subtitle: Text(getLocalText.s("can be picked as a detour target for servers and folders"),
                  style: const TextStyle(fontSize: 11)),
              value: _isDetour,
              // §274 — ⚙ живёт в самом label: переименовываем поле СРАЗУ,
              // не дожидаясь Save (нормализация в _snapshot/copyWith —
              // страховка). Пустой label не трогаем: display-фолбэк на tag.
              onChanged: (v) => setState(() {
                _isDetour = v ?? false;
                _labelCtrl.text = Direction.normalizeLabel(
                    _labelCtrl.text.trim(), _isDetour);
              }),
            ),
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
            const Divider(height: 24),

            // node-filter regex + live-превью. §197 — `!`-тогл слева
            // (NegateToggle, как §048): инвертирует фильтр (ноды НЕ матчащие).
            Text(getLocalText.s("Node filter (regex)"),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: NegateToggle(
                    active: _nodeFilterInvert,
                    onToggle: () => setState(
                        () => _nodeFilterInvert = !_nodeFilterInvert),
                    tooltip: getLocalText.s("Exclude matching (invert)"),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: TextField(
                    controller: _nodeFilterCtrl,
                    decoration: InputDecoration(
                      hintText: getLocalText.s("e.g. 🇩🇪|🇳🇱 — empty = all nodes"),
                      border: const OutlineInputBorder(),
                      isDense: true,
                      errorText: nodeFilterValid ? null : 'Invalid regex',
                      errorStyle: const TextStyle(fontSize: 10),
                    ),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                // §702 — полноэкранный пикер: эмодзи пула + список ✓/✗.
                IconButton(
                  tooltip: getLocalText.s("Open picker"),
                  icon: const Icon(Icons.open_in_full, size: 20),
                  visualDensity: VisualDensity.compact,
                  onPressed: _nodePool == null ? null : _openFilterPicker,
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (_nodePool == null)
              const Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                ),
              )
            else
              _previewLine(
                cs,
                matchedNodes.isEmpty
                    ? getLocalText.s("No nodes match")
                    : (_nodeFilterInvert
                        ? getLocalText.s(
                            "excluded → matched: %1\$s / %2\$s nodes",
                            '${matchedNodes.length}',
                            '${pool.length}')
                        : getLocalText.s("matched: %1\$s / %2\$s nodes",
                            '${matchedNodes.length}', '${pool.length}')),
              ),
            const SizedBox(height: 16),

            // default-filter regex + live-превью
            Text(getLocalText.s("Default (regex)"),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            const SizedBox(height: 4),
            TextField(
              controller: _defaultFilterCtrl,
              decoration: InputDecoration(
                hintText: getLocalText.s("first matching node becomes default"),
                border: const OutlineInputBorder(),
                isDense: true,
                errorText: defaultValid ? null : 'Invalid regex',
                errorStyle: const TextStyle(fontSize: 10),
              ),
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 4),
            if (defaultText.isNotEmpty)
              _previewLine(
                cs,
                defaultPick == null
                    ? getLocalText.s("no match → first option used")
                    : '→ "$defaultPick"',
              ),
            const Divider(height: 24),

            // auto-двойник (urltest)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              visualDensity: VisualDensity.compact,
              title: Text(getLocalText.s("Include auto (urltest)"),
                  style: const TextStyle(fontSize: 14)),
              subtitle: Text(getLocalText.s("latency-tested twin of this direction"),
                  style: const TextStyle(fontSize: 11)),
              value: _autoEnabled,
              onChanged: (v) => setState(() => _autoEnabled = v ?? false),
            ),
            if (_autoEnabled) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _autoUrlCtrl,
                decoration: InputDecoration(
                  labelText: getLocalText.s("Test URL"),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 8),
              AdaptiveFieldRow(
                // §279 — выравнивание по верху: у полей разная высота helper'а
                // (у Interval он всегда есть, у Tolerance — только в round-robin),
                // дефолтный center разносил сами инпуты по высоте.
                // 782 — при крупном шрифте поля встают столбцом.
                labels: [
                  getLocalText.s("Interval"),
                  if (_autoMode == UrltestMode.fastest)
                    getLocalText.s("Tolerance (ms)"),
                ],
                children: [
                  Expanded(
                    child: TextField(
                      controller: _autoIntervalCtrl,
                      decoration: InputDecoration(
                        labelText: getLocalText.s("Interval"),
                        // l10n-exempt: duration literal, locale-independent
                        hintText: '15m',
                        // §272 — каждый цикл дайлит серверы (будит спящие
                        // туннели): большие значения экономят батарею.
                        helperText: getLocalText.s("Larger values save battery"),
                        helperMaxLines: 5,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  // §612/§773 — tolerance читает только fastest: у hold,
                  // balancer и failover поле скрыто, значение хранится.
                  if (_autoMode == UrltestMode.fastest) ...[
                  Expanded(
                    child: TextField(
                      controller: _autoToleranceCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: getLocalText.s("Tolerance (ms)"),
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _autoIdleCtrl,
                decoration: InputDecoration(
                  labelText: getLocalText.s("Idle timeout"),
                  // l10n-exempt: duration literal, locale-independent
                  hintText: '30m',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 13),
              ),
              // §442 — interval > idle_timeout: сохранить можно, санитайзер
              // сборки поднимет idle_timeout до interval. Подсказка, а не
              // ошибка — говорит, что окажется в конфиге.
              if (urltestIdleRaiseTarget(_autoIntervalValue, _autoIdleValue)
                  case final target?) ...[
                const SizedBox(height: 4),
                UrltestIdleRaiseHint(
                  key: const ValueKey('direction-auto-idle-raise-hint'),
                  target: target,
                ),
              ],
              const SizedBox(height: 12),

              // §208/§773 — режим выбора узла, четыре режима сеткой (подписи
              // общие с лаунчером). Балансировщик-поля — только под Load
              // balance, порядок переключения — под failback.
              Text(getLocalText.s("Mode"),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              const SizedBox(height: 6),
              ModeGrid<UrltestMode>(
                options: urltestModeOptions(),
                selected: _autoMode,
                onSelected: (m) => setState(() => _autoMode = m),
              ),
              const SizedBox(height: 4),
              _previewLine(cs, urltestModeHint(_autoMode)),
              if (_autoMode == UrltestMode.failover &&
                  matchedNodes.isNotEmpty) ...[
                const SizedBox(height: 2),
                _previewLine(cs, _failbackOrderLine(matchedNodes)),
              ],
              if (_autoMode == UrltestMode.balancer) ..._balancerControls(cs),
              const SizedBox(height: 4),

              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                visualDensity: VisualDensity.compact,
                title: Text(getLocalText.s("Interrupt connections on switch"),
                    style: const TextStyle(fontSize: 14)),
                value: _autoInterrupt,
                onChanged: (v) => setState(() => _autoInterrupt = v ?? false),
              ),
            ],
          ],
          ),
        ),
      ),
    );
  }

  /// §773 — порядок переключения failback: узлы Направления в порядке
  /// списка, первые три и остаток числом.
  String _failbackOrderLine(List<String> nodes) {
    const shown = 3;
    final head = [
      for (var i = 0; i < nodes.length && i < shown; i++)
        '${i + 1}. ${nodes[i]}',
    ].join(' → ');
    final rest = nodes.length - shown;
    return rest > 0
        ? getLocalText.s("order: %s (+%d more)", head, rest)
        : getLocalText.s("order: %s", head);
  }

  Widget _previewLine(ColorScheme cs, String text) => Text(
        text,
        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
      );

  /// Заголовок смысловой группы формы. Идиома проекта — та же, что в
  /// [node_settings_screen.dart] и `custom_rule_edit/widgets/section_header`:
  /// titleSmall в primary + подпись onSurfaceVariant + Divider под ними.
  /// Отступы свои: тут ListView уже даёт горизонтальный padding 16.
  Widget _sectionHeader(ThemeData theme, String title, String description) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const Divider(),
          ],
        ),
      );

  // ── §208 — balancer-контролы (round_robin) ──

  /// Pool size / Pool tolerance + ряд sticky-чипов. Рендерится только под
  /// Load balance.
  List<Widget> _balancerControls(ColorScheme cs) {
    final nodeCount = _nodePool?.length ?? 0;
    return [
      const SizedBox(height: 10),
      _previewLine(
          cs, getLocalText.s("15m interval recommended for large pools")),
      const SizedBox(height: 8),
      AdaptiveFieldRow(
        crossAxisAlignment: CrossAxisAlignment.center,
        labels: [
          getLocalText.s("Pool size"),
          getLocalText.s("Pool tolerance (ms)"),
        ],
        children: [
          Expanded(
            child: TextField(
              controller: _autoPoolCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: getLocalText.s("Pool size"),
                border: const OutlineInputBorder(),
                isDense: true,
                helperText: nodeCount > 0
                    ? getLocalText.plural("of %d nodes", nodeCount)
                    : null,
                helperStyle: const TextStyle(fontSize: 10),
              ),
              style: const TextStyle(fontSize: 13),
            ),
          ),
          Expanded(
            child: TextField(
              controller: _autoPoolToleranceCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: getLocalText.s("Pool tolerance (ms)"),
                border: const OutlineInputBorder(),
                isDense: true,
                helperText: getLocalText.s("0 = keep pool full"),
                helperMaxLines: 5,
                helperStyle: const TextStyle(fontSize: 10),
              ),
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      Text(getLocalText.s("Sticky session by"),
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      const SizedBox(height: 4),
      // §208 — чипы в один ряд с горизонтальной прокруткой (не Wrap-перенос:
      // юзер просил листать лево-право). 5 ключей не влезают в узкий экран.
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final k in StickyHashKey.values)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  label: Text(_stickyLabel(k),
                      style: const TextStyle(fontSize: 12)),
                  selected: _autoSticky.contains(k),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (sel) => setState(() {
                    if (sel) {
                      _autoSticky.add(k);
                    } else {
                      _autoSticky.remove(k);
                    }
                  }),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 2),
      _previewLine(
        cs,
        _autoSticky.isEmpty
            ? getLocalText.s("none selected → no stickiness (pure rotation)")
            : getLocalText.s(
                "sessions stick to a server by the selected keys"),
      ),
    ];
  }

  /// Человекочитаемый лейбл sticky-ключа (wire — snake_case, в UI — пробелы).
  static String _stickyLabel(StickyHashKey k) {
    switch (k) {
      case StickyHashKey.process:
        return 'process';
      case StickyHashKey.domain:
        return 'domain';
      case StickyHashKey.sourceIp:
        return 'source ip';
      case StickyHashKey.destIp:
        return 'dest ip';
      case StickyHashKey.destPort:
        return 'dest port';
    }
  }

  /// Значения полей автовыбора ровно такими, какими они уйдут в хранение:
  /// пустое поле — умолчание формы.
  String get _autoIntervalValue {
    final v = _autoIntervalCtrl.text.trim();
    return v.isEmpty ? DirectionAuto.defaultInterval : v;
  }

  /// §604 — пустой Test URL → умолчание, а не `url: ""` в urltest ядра.
  String get _autoUrlValue {
    final v = _autoUrlCtrl.text.trim();
    return v.isEmpty ? DirectionAuto.defaultUrl : v;
  }

  String get _autoIdleValue {
    final v = _autoIdleCtrl.text.trim();
    return v.isEmpty ? '30m' : v;
  }

  static String? _firstMatch(List<String> tags, RegExp re) {
    for (final t in tags) {
      if (re.hasMatch(t)) return t;
    }
    return null;
  }
}

/// Результат редактора: saved (с обновлённым Направлением) или deleted.
class DirectionEditResult {
  const DirectionEditResult._(
      {this.saved, this.wasDeleted = false, this.deleteTarget = 'vpn-1'});
  final Direction? saved;
  final bool wasDeleted;

  /// Задача 783 — цель замены, выбранная в подтверждении удаления.
  final String deleteTarget;

  factory DirectionEditResult.saved(Direction direction) =>
      DirectionEditResult._(saved: direction);
  factory DirectionEditResult.deleted([String target = 'vpn-1']) =>
      DirectionEditResult._(wasDeleted: true, deleteTarget: target);
}

/// Открывает редактор Направления. Возвращает null если юзер ушёл без изменений.
Future<DirectionEditResult?> openDirectionEditor(
  BuildContext context, {
  required Direction initial,
  required bool canDelete,
  required Future<List<String>> nodePool,
  List<Direction> directionsAbove = const [],
  List<FoldCandidate> foldCandidates = const [],
}) =>
    Navigator.push<DirectionEditResult>(
      context,
      MaterialPageRoute(
        builder: (_) => DirectionEditScreen(
          initial: initial,
          canDelete: canDelete,
          nodePool: nodePool,
          directionsAbove: directionsAbove,
          foldCandidates: foldCandidates,
        ),
      ),
    );

/// §568 / задача 570 — кандидат `include` из свёртки источника: имя группы
/// и имя источника (подпись).
typedef FoldCandidate = ({String tag, String source});

/// Свёртки источников с непустым именем, в порядке списка источников.
List<FoldCandidate> foldCandidatesOf(
        Iterable<({String name, SourceReplace? replace})> sources) =>
    [
      for (final s in sources)
        if (s.replace != null && s.replace!.tag.trim().isNotEmpty)
          (tag: s.replace!.tag, source: s.name),
    ];
