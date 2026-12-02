// §393 C7 — экран правки цепочки хопов (SPEC 110).
//
// Эталон UX — вкладка «Цепочка» лаунчера (`ui/configurator/tabs/
// source_chain_tab.go` + `source_chain_hops.go`), идиома экрана — проектная
// ([direction_edit_screen.dart]): Navigator.push, PopScope back-guard
// (Save/Keep/Discard), AppBar delete/save.
//
// ПОРЯДОК ПОЗИЦИЙ ПОДПИСАН СВЕРХУ, и это не украшение. `chain` читается в
// порядке ПАКЕТА (первая позиция — от вас), а `detour` — наоборот, «кто через
// кого». Это единственное различие между двумя механизмами при чтении и
// единственное, в чём легко ошибиться (SPEC 110 T3): перепутав их, соберёшь
// РАБОТАЮЩИЙ, но не тот маршрут — ошибку, которую пользователь заметит только
// по геолокации.
//
// ФОРМА — ЕДИНСТВЕННЫЙ РУБЕЖ (§393 L4): `sing-box check` ошибки старта не
// ловит. Поэтому сохранение заперто, пока есть блокирующая находка
// [validateChainForm], — собрать конфиг, на котором ядро не стартует, отсюда
// нельзя.
//
// Позиции вписываются ТОЛЬКО выбором из существующих целей (как участники
// группы и detour-мишень): опечатка в теге — это ссылка в никуда, на которой
// ядро не стартует вовсе.

import 'package:flutter/material.dart';

import '../models/config_node.dart';
import '../models/direction.dart';
import '../models/link_group.dart';
import '../models/node_link.dart';
import '../models/server_list.dart';
import '../models/source_chain.dart';
import '../services/builder/node_link_pool.dart';
import '../services/builder/node_link_resolve.dart';
import '../services/l10n/locale_controller.dart';
import '../widgets/ui_helpers.dart';
import '../widgets/emoji_picker_button.dart';
import '../widgets/reorder_grab_strip.dart';
import '../widgets/detour_target_picker.dart' show detourGroupLoopCheck;
import '../widgets/urltest_mode_picker.dart' show urltestModeLabel;
import '../services/chains/chain_form_validation.dart';
import '../services/chains/chain_takeover.dart' show ChainBodies;
import '../services/chains/chain_trouble_state.dart' show chainBodiesOfParsed;
import '../services/chains/chain_hop_candidate.dart';
import '../services/chains/chain_hop_targets.dart';
import '../widgets/app_bottom_sheet.dart';
import '../services/link_groups/link_group_refs.dart';
import 'target_delete_confirm.dart';

/// Результат редактора: saved (с обновлённой цепочкой) или deleted.
class ChainEditResult {
  const ChainEditResult._(
      {this.saved, this.wasDeleted = false, this.deleteTarget = 'vpn-1'});

  final SourceChain? saved;
  final bool wasDeleted;

  /// Задача 790 — цель замены для правил, `route_final` и DNS, выбранная в
  /// подтверждении удаления (vpn-1, если выбора не было).
  final String deleteTarget;

  factory ChainEditResult.saved(SourceChain chain) =>
      ChainEditResult._(saved: chain);
  factory ChainEditResult.deleted([String target = 'vpn-1']) =>
      ChainEditResult._(wasDeleted: true, deleteTarget: target);
}

/// Открывает редактор цепочки. null — пользователь ушёл без изменений.
Future<ChainEditResult?> openChainEditor(
  BuildContext context, {
  required SourceChain initial,
  required ParsedConfig config,
  required List<Direction> directions,
  required List<SourceChain> chains,
  NodeLinkTargets? pool,
  List<ServerList> lists = const [],
  List<LinkGroup> linkGroups = const [],
}) =>
    Navigator.push<ChainEditResult>(
      context,
      MaterialPageRoute(
        builder: (_) => ChainEditScreen(
          initial: initial,
          config: config,
          directions: directions,
          chains: chains,
          pool: pool,
          lists: lists,
          linkGroups: linkGroups,
        ),
      ),
    );

class ChainEditScreen extends StatefulWidget {
  const ChainEditScreen({
    super.key,
    required this.initial,
    required this.config,
    required this.directions,
    required this.chains,
    this.pool,
    this.lists = const [],
    this.linkGroups = const [],
  });

  final SourceChain initial;

  /// Фича 033 — группы из ссылок: предлагаются позицией секцией Auto groups.
  final List<LinkGroup> linkGroups;

  /// §439 — пул ссылок (`computeNodeLinkPool`): позиция хранится ссылкой на
  /// узел, а показывается и сверяется с кандидатами финальным тегом.
  final NodeLinkTargets? pool;

  /// Источники — показ позиции-пары, которой нет в пуле.
  final List<ServerList> lists;

  /// Последний собранный конфиг — источник ОКОНЧАТЕЛЬНЫХ тегов (см.
  /// `chain_hop_targets.dart`).
  final ParsedConfig config;

  final List<Direction> directions;

  /// Весь список цепочек в порядке объявления (включая редактируемую):
  /// порядок решает, на кого можно сослаться.
  final List<SourceChain> chains;

  @override
  State<ChainEditScreen> createState() => _ChainEditScreenState();
}

class _ChainEditScreenState extends State<ChainEditScreen> with SnackHelper {
  /// §609 — тег редактируется, как у узла; ссылки на старый тег переписывает
  /// storage при сохранении (`SettingsStorage.renameChain`).
  late final TextEditingController _tagCtrl;

  /// Позиции ссылками (§439); показ и проверка — финальными тегами
  /// ([_shown]).
  late List<NodeLink> _hops;
  late bool _enabled;

  late List<ChainHopCandidate> _cands;

  /// §761 — тела последнего собранного конфига для проверки «один путь».
  late final ChainBodies _bodies = chainBodiesOfParsed(widget.config);
  late Map<String, ChainHopCandidate> _lookup;

  @override
  void initState() {
    super.initState();
    final c = widget.initial;
    _tagCtrl = TextEditingController(text: c.tag)..addListener(_onChange);
    _hops = [...c.hops];
    _enabled = c.enabled;
    _cands = _collect(c.tag);
    _lookup = chainHopLookup(_cands);
  }

  List<ChainHopCandidate> _collect(String selfTag) => collectChainHopTargets(
        config: widget.config,
        directions: widget.directions,
        chains: widget.chains,
        selfTag: selfTag,
        pool: widget.pool,
        linkGroups: widget.linkGroups,
        // Фича 033 — группа, в составе которой эта цепочка уже есть,
        // замкнула бы кольцо (тот же граф, что у пикера detour).
        groupLoops: detourGroupLoopCheck(
          holder: [NodeLink(tag: selfTag)],
          lists: widget.lists,
          directions: widget.directions,
          linkGroups: widget.linkGroups,
          chains: widget.chains,
        ),
      );

  /// Финальный тег позиции для показа и проверки.
  String _shown(NodeLink hop) =>
      nodeLinkDisplay(hop, widget.pool, lists: widget.lists);

  @override
  void dispose() {
    _tagCtrl.dispose();
    super.dispose();
  }

  void _onChange() => setState(() {});

  /// Эмодзи-пикер поля Tag: вставка в курсор, как у узла.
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

  SourceChain _snapshot() => widget.initial.copyWith(
        tag: _tagCtrl.text.trim(),
        enabled: _enabled,
        hops: _hops,
        // §761 — `idle_timeout`, `strip_evasion`, `strip` в форме нет: ядро
        // с v1.14.4-lx.37-rc.2 их не принимает, сборка их не пишет. Сохранённые
        // значения едут из [widget.initial] как есть.
      );

  bool _isDirty() {
    final s = _snapshot();
    final i = widget.initial;
    return s.tag != i.tag ||
        s.enabled != i.enabled ||
        !_sameHops(s.hops, i.hops);
  }

  static bool _sameHops(List<NodeLink> a, List<NodeLink> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  List<ChainFormIssue> _issues() => validateChainForm(
        ChainFormState.of(_snapshot(),
            pool: widget.pool, lists: widget.lists),
        ChainFormContext(
          candidates: _lookup,
          targetsKnown: chainTargetsKnown(widget.config),
          // §609 — тег правится в форме: пустой или занятый другим
          // запирает сохранение. Свой исходный тег свободен ([originalTag]).
          takenTags: _takenTags(),
          originalTag: widget.initial.tag,
          bodies: _bodies,
        ),
      );

  /// Теги, занятые кем-то ДРУГИМ: Направлениями, узлами конфига и прочими
  /// цепочками. Свой тег сюда не попадает — цепочка занимает своё же имя.
  Set<String> _takenTags() => {
        for (final d in widget.directions) d.tag,
        for (final c in widget.chains)
          if (c.tag != widget.initial.tag) c.tag,
        for (final t in widget.config.byTag.keys)
          if (t != widget.initial.tag) t,
      };

  Future<void> _handleBack() async {
    if (!_isDirty()) {
      Navigator.pop(context);
      return;
    }
    final action = await showUnsavedChangesDialog(context,
        canSave: chainFormCanSave(_issues()));
    if (!mounted) return;
    if (action == 'save') {
      _save();
    } else if (action == 'discard') {
      Navigator.pop(context);
    }
  }

  /// Сохранение заперто блокирующими находками (§393 L4): цепочка, на которой
  /// ядро не стартует, отвергает конфиг ЦЕЛИКОМ — пользователь остался бы без
  /// VPN, а не без одного маршрута.
  void _save() {
    final blockers = _issues().where((i) => i.blocks).toList();
    if (blockers.isNotEmpty) {
      showSnack(blockers.first.message);
      return;
    }
    Navigator.pop(context, ChainEditResult.saved(_snapshot()));
  }

  Future<void> _delete() async {
    // Фича 033 — группы из ссылок, теряющие член-цепочку.
    final tag = widget.initial.tag;
    final lead = getLocalText.s(
        "Remove \"%s\"? Chains using this node will be rebuilt without it.",
        tag);
    final message = await withLinkGroupLoss(lead, linkGroupHitsRoot(tag));
    if (!mounted) return;
    // Задача 790 — на цепочку указывают правила или DNS: выбор цели замены,
    // как у Направления и группы; иначе прежнее подтверждение.
    final target = await confirmTargetDelete(
      context,
      title: getLocalText.s("Delete hop chain?"),
      lead: lead,
      message: message,
      tags: [tag],
      lossGroups: [
        for (final g in widget.linkGroups)
          if (g.members.any(linkGroupHitsRoot(tag))) g.tag,
      ],
    );
    if (target != null && mounted) {
      Navigator.pop(context, ChainEditResult.deleted(target));
    }
  }

  /// Кандидаты пересобираются на КАЖДОЕ открытие пикера: галка detour у
  /// Направления могла измениться, пока форма открыта (второе окно, Debug
  /// API) — initState-снимок протухает (полевая находка оператора 25.08).
  void _refreshCandidates() {
    _cands = _collect(widget.initial.tag);
    _lookup = chainHopLookup(_cands);
  }

  Future<void> _addHop() async {
    setState(_refreshCandidates);
    final chosen = _hops.map(_shown).toSet();
    final options = [
      for (final c in _cands)
        if (!chosen.contains(c.tag) && c.offered) c,
    ];
    if (options.isEmpty) {
      showSnack(getLocalText.s(
          "Nothing left to add: every available target is already in the chain."));
      return;
    }
    final picked = await showAppBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      // Кандидатов у живого профиля сотни (все узлы подписок) — без потолка
      // лист накрывал весь экран. Директива оператора 24.08: не выше 3/4;
      // внутри — собственный скролл листа.
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.75,
      ),
      builder: (ctx) => _HopPickerSheet(options: options),
    );
    if (picked == null || !mounted) return;
    // §439 — кандидат знает свой адрес: в позицию уходит ссылка на узел.
    final link = _lookup[picked]?.address ?? NodeLink(tag: picked);
    setState(() => _hops = [..._hops, link]);
  }

  void _removeHop(int index) {
    setState(() {
      final next = [..._hops]..removeAt(index);
      _hops = next;
    });
  }

  /// Reorder-колбэк `ReorderableListView` (§098-идиома: grab-strip слева,
  /// как у правил роутинга/подписок). Порядок позиций — это маршрут пакета,
  /// поэтому перестановка проходит через тот же `setState`, что и
  /// добавление/удаление: дифф формы и находки пересчитываются на месте.
  ///
  /// Колбэк — `onReorderItem` (не устаревший `onReorder`): newIndex здесь уже
  /// приведён к списку БЕЗ перетаскиваемого элемента, ручной сдвиг «-1 при
  /// move вниз» не нужен.
  /// Колбэк — `onReorderItem` (не устаревший `onReorder`): newIndex здесь уже
  /// приведён к списку БЕЗ перетаскиваемого элемента, поэтому ручного сдвига
  /// «-1 при move вниз» быть не должно — с ним позиция уезжала бы мимо места,
  /// куда её отпустили. Порядок позиций и есть маршрут, так что ошибка на
  /// единицу молча поменяла бы цепочку.
  void _reorderHop(int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;
    setState(() {
      final next = [..._hops];
      final hop = next.removeAt(oldIndex);
      next.insert(newIndex, hop);
      _hops = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final issues = _issues();
    final canSave = chainFormCanSave(issues);
    final dirty = _isDirty();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(getLocalText.s("Hop chain · %s", _tagCtrl.text)),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _handleBack,
          ),
          actions: [
            IconButton(
              tooltip: getLocalText.s("Delete hop chain"),
              icon: Icon(Icons.delete_outline, color: cs.error),
              onPressed: _delete,
            ),
            IconButton(
              tooltip: getLocalText.s("Save"),
              icon: Icon(Icons.check,
                  color: !canSave
                      ? cs.onSurfaceVariant.withValues(alpha: 0.4)
                      : (dirty ? cs.primary : cs.onSurfaceVariant)),
              onPressed: canSave ? _save : null,
            ),
          ],
        ),
        body: ListView(
          padding: EdgeInsets.fromLTRB(
              16, 12, 16, MediaQuery.of(context).padding.bottom + 32),
          children: [
            TextField(
              controller: _tagCtrl,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: getLocalText.s("Tag"),
                hintText: getLocalText.s("Display name in node list"),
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
                  getLocalText.s("A disabled chain is not built and cannot be used as a position"),
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),

            const SizedBox(height: 8),
            ..._issueBanners(issues, cs),

            const SizedBox(height: 8),
            Text(getLocalText.s("Positions"),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            // Подпись порядка — единственная защита от путаницы с detour
            // (SPEC 110 T3): у одного стрелка смотрит от клиента, у другого
            // к нему.
            Text(
                getLocalText.s(
                    "In packet order: the first position is the hop closest to you, the last one is what the destination sees."),
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
            const SizedBox(height: 6),
            _hopsList(cs),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _addHop,
                icon: const Icon(Icons.add, size: 18),
                label: Text(getLocalText.s("Add position")),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _issueBanners(List<ChainFormIssue> issues, ColorScheme cs) {
    if (issues.isEmpty) return const [];
    return [
      for (final (n, i) in issues.indexed)
        Container(
          key: ValueKey('chain-issue-${i.code.name}-$n'),
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: switch (i.level) {
              ChainIssueLevel.blocking => cs.errorContainer,
              ChainIssueLevel.warning => cs.tertiaryContainer,
              ChainIssueLevel.info => cs.surfaceContainerHighest,
            },
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                switch (i.level) {
                  ChainIssueLevel.blocking => Icons.error_outline,
                  ChainIssueLevel.warning => Icons.warning_amber_outlined,
                  ChainIssueLevel.info => Icons.info_outline,
                },
                size: 18,
                color: i.level == ChainIssueLevel.blocking
                    ? cs.onErrorContainer
                    : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  i.message,
                  style: TextStyle(
                    fontSize: 12,
                    color: i.level == ChainIssueLevel.blocking
                        ? cs.onErrorContainer
                        : cs.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
  }

  Widget _hopsList(ColorScheme cs) {
    if (_hops.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(getLocalText.s("No positions yet — add at least two."),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      );
    }
    // Вложенный в скроллируемую форму список — как таб правил
    // ([routing_tabs.dart]) и список DNS-правил: shrinkWrap + отключённый
    // собственный скролл, drag-старт только с grab-strip.
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: _hops.length,
      onReorderItem: _reorderHop,
      itemBuilder: (ctx, i) =>
          KeyedSubtree(key: ValueKey('hop-${_hops[i]}'), child: _hopTile(i, cs)),
    );
  }

  Widget _hopTile(int index, ColorScheme cs) {
    final tag = _shown(_hops[index]);
    final cand = describeChainHop(tag, _lookup,
        targetsKnown: chainTargetsKnown(widget.config));
    final lost = cand.kind == ChainHopKind.unknown;
    final tile = ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 13,
        backgroundColor: lost ? cs.errorContainer : cs.secondaryContainer,
        child: Text('${index + 1}',
            style: TextStyle(
                fontSize: 12,
                color: lost ? cs.onErrorContainer : cs.onSecondaryContainer)),
      ),
      // Строка позиции — ТОЛЬКО тег. Позиция это ссылка на тег, и именно его
      // пользователь увидит в конфиге и в логе ядра; имя рядом удваивало бы
      // строку почти дословно.
      title: Text(tag,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: 13,
              fontFamily: 'monospace',
              color: lost ? cs.error : null)),
      subtitle: Text(chainHopKindText(cand.kind),
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
      trailing: IconButton(
        tooltip: getLocalText.s("Remove position"),
        icon: Icon(Icons.close, size: 18, color: cs.error),
        onPressed: () => _removeHop(index),
      ),
    );
    // §098 — grab-strip первым ребёнком Row внутри IntrinsicHeight: полоса
    // тянется на высоту строки (тот же приём, что в custom_rule_tile).
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReorderGrabStrip(index: index),
          Expanded(child: tile),
        ],
      ),
    );
  }
}

/// Пикер позиции: список существующих целей с видом. Уже занятые исключены —
/// ядро отвергает цепочку с дублем.
class _HopPickerSheet extends StatelessWidget {
  const _HopPickerSheet({required this.options});

  final List<ChainHopCandidate> options;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(getLocalText.s("Add position"),
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          ),
          Flexible(
            // Секции как в detour-пикере (директива оператора 25.08):
            // Направления / встроенные / цепочки / группы / серверы, у каждой
            // строки человеческая подпись + сабстрока с данными.
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final section in _sections(context))
                  ...section,
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Секции в порядке пикера. Пустые не рисуются вовсе (ни заголовка, ни
  /// отступа) — как подсекция Направлений в форме.
  List<List<Widget>> _sections(BuildContext context) {
    // Типографика — байт-в-байт как у detour-пикера (§239/§248): секция
    // titleSmall+primary, строки стандартного ListTile (не dense), сабстрока
    // 12/muted — директива оператора 25.08 «как в detour».
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    List<Widget> group(String title, List<ChainHopCandidate> items) {
      if (items.isEmpty) return const [];
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(title,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: theme.colorScheme.primary)),
        ),
        for (final c in items)
          ListTile(
            title: Text(c.displayLabel.isNotEmpty ? c.displayLabel : c.tag,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: c.subline.isEmpty
                ? null
                : Text(
                    c.kind == ChainHopKind.chain
                        ? getLocalText.plural('%d hops', int.tryParse(c.subline) ?? 0)
                        : c.subline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: muted)),
            onTap: () => Navigator.pop(context, c.tag),
          ),
      ];
    }

    List<ChainHopCandidate> of(ChainHopKind k) =>
        [for (final c in options) if (c.kind == k) c];
    // Директива оператора 25.08: в предложениях только detour-Направления и
    // серверы; direct-out, группы подписок и цепочки отфильтрованы
    // offered-флагом ещё в targets — секции им не нужны. Группы из ссылок
    // (фича 033) — своей секцией ниже.
    // Фича 033 — группы из ссылок секцией Auto groups, как в пикере detour.
    final linkGroups = [for (final c in options) if (c.linkGroup != null) c];
    return [
      group(getLocalText.s("Directions"), of(ChainHopKind.direction)),
      if (linkGroups.isNotEmpty)
        [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(getLocalText.s("Auto groups"),
                style: theme.textTheme.titleSmall
                    ?.copyWith(color: theme.colorScheme.primary)),
          ),
          for (final c in linkGroups)
            ListTile(
              key: ValueKey('hop-group-${c.tag}'),
              enabled: !c.loops,
              title: Text(c.tag, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                c.loops
                    ? getLocalText.s("leads back here")
                    : getLocalText.plural(
                        "Auto group · %2\$s %3\$s · %1\$d members",
                        c.linkGroup!.members.length,
                        urltestModeEmoji(c.linkGroup!.params.mode),
                        urltestModeLabel(c.linkGroup!.params.mode)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    color: c.loops ? theme.colorScheme.error : muted),
              ),
              onTap: c.loops ? null : () => Navigator.pop(context, c.tag),
            ),
        ],
      group(getLocalText.s("Servers"), [
        ...of(ChainHopKind.node),
        ...of(ChainHopKind.unknown),
        ...of(ChainHopKind.pending),
      ]),
    ];
  }
}

/// Подпись вида позиции. Для чтения списка важен не только тег, но и ЧТО за
/// ним стоит: группа выбирает участника на лету, а вложенная цепочка законна
/// только первой позицией.
String chainHopKindText(ChainHopKind kind) => switch (kind) {
      ChainHopKind.node => getLocalText.s("node"),
      ChainHopKind.group => getLocalText.s("group"),
      ChainHopKind.direction => getLocalText.s("direction"),
      ChainHopKind.chain => getLocalText.s("chain"),
      ChainHopKind.builtin => getLocalText.s("built-in"),
      ChainHopKind.pending => getLocalText.s("loading…"),
      ChainHopKind.unknown => getLocalText.s("not found"),
    };
