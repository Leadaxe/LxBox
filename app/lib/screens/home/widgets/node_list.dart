import 'dart:async';

import 'package:flutter/material.dart';

import '../../../controllers/home_controller.dart';
import '../../../controllers/subscription_controller.dart';
import '../../../models/home_state.dart';
import '../../../models/node_warning.dart';
import '../../../services/direction_mutations.dart';
import '../../../services/pending_group_picks.dart';
import '../../../services/settings_storage.dart';
import '../../../services/tag_resolver.dart';
import '../../../services/haptic_service.dart';
import '../../../services/builder/tailscale_direct_detour.dart'
    show tailscaleDirectViaDetour;
import '../../../services/networks_direction.dart';
import '../../../services/openconnect_auth.dart';
import '../../../services/subscription/auto_updater.dart';
import '../../../widgets/node_row.dart';
import '../../../widgets/node_view_item.dart';
import '../../../widgets/reorder_grab_strip.dart';
import '../../../services/builder/direction_pool_preview.dart';
import '../../direction_edit_screen.dart';
import '../../lazy_persist_mixin.dart' show tellRecordGone;
import '../node_actions.dart';
import '../node_filter_view_model.dart';
import '../../../models/auto_select.dart';
import '../../../models/node_spec.dart';
import '../../../models/protocol_names.dart';
import '../manual_reorder.dart';
import '../node_list_presenter.dart';
import '../special_node_display.dart';
import 'add_server_cta.dart';
import 'filter_panel.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../widgets/safe_bottom.dart';

/// §328 — предикат полноэкранного гайда «Add a server».
///
/// «Нет серверов» ≠ «нет файла конфига»: конфиг становится непустым при нуле
/// реальных серверов (bootstrap подписки, отдавшей 0 нод; Apply в настройках;
/// удаление всех серверов), и по старому предикату (`configRaw.isEmpty`)
/// подсказка после этого не показывалась больше никогда. Считаем по
/// payload-нодам: [configNodeCount] — `ParsedConfig.nodeCount` сохранённого
/// конфига (control-типы не в счёт; покрывает сырой импорт без entries),
/// [anyServerNodes] — ноды entries (покрывает окно «сервер добавлен, конфиг
/// ещё не пересобран»).
///
/// Только при туннеле down: up с пустым списком — состояния §116 (config load
/// error) и «удалили на лету», у них свои плашки. Ветка [configEmpty]
/// сохраняет прежнее поведение (вкл. Debug API `preview-empty-state`).
bool showAddServerGuide({
  required bool tunnelUp,
  required bool configEmpty,
  required int configNodeCount,
  required bool anyServerNodes,
}) =>
    !tunnelUp && (configEmpty || (configNodeCount == 0 && !anyServerNodes));

/// §537 — порог широкого окна для двух колонок списка узлов (issue #134).
/// 600 dp — граница Material «compact → medium»: телефон в портрете остаётся
/// в одну колонку, планшет, альбом и split-screen на половину планшета — в две.
/// Сравнение нестрогое: ровно 600 dp — уже две колонки.
const double kNodeListTwoColumnsMinWidth = 600;

/// §537 — число колонок списка узлов для ширины [width].
///
/// Ручная сортировка всегда в одну колонку: drag-and-drop идёт через
/// одномерный `ReorderableListView`, в сетке «индекс → позиция» неоднозначен.
///
/// §541 — [twoColumnsEnabled] = тумблер App Settings → Appearance → «Two
/// columns on wide screens»; при false всегда одна колонка.
int nodeListColumnCount(
  double width, {
  required bool isManual,
  bool twoColumnsEnabled = true,
}) =>
    (twoColumnsEnabled && !isManual && width >= kNodeListTwoColumnsMinWidth)
        ? 2
        : 1;

/// Node-list секция главного экрана.
///
/// PRESERVED EXACTLY:
/// - §048 двухфазный filter / split (через [presenter]);
/// - §070/§071 frozen-sort cache (живёт в [presenter], переживает rebuild'ы)
///   + manual-reorder pinnedCount logic;
/// - §078 control-outbound short-circuit;
/// - все NodeRow/NodeViewItem props + callbacks байт-в-байт.
class HomeNodeList extends StatelessWidget {
  const HomeNodeList({
    super.key,
    required this.controller,
    required this.subController,
    required this.autoUpdater,
    required this.filter,
    required this.presenter,
    required this.state,
    required this.showEmptyGuide,
    required this.onRestoreFromBackup,
    this.onReceiveFromPhone,
    required this.onTapToConnect,
    required this.rowKeyFor,
    required this.onSelectServer,
    required this.onViewPool,
    this.onOpenConnectTap,
    this.scrollHeader,
  });

  /// Задача 780 — шапка главной (заголовок, кнопки, Direction, трафик,
  /// «Nodes») внутри прокрутки: первым элементом списка, а не над ним.
  /// Задаётся, только когда под список мало места и на экране список узлов
  /// ([showsNodeList]); null — шапка закреплена над списком, как раньше.
  final Widget? scrollHeader;

  /// Задача 780 — на экране список узлов (обычный или NETWORKS), а не гайд
  /// или пустое состояние. Только тогда шапке есть с чем уезжать.
  static bool showsNodeList(HomeState state, {required bool showEmptyGuide}) =>
      !showEmptyGuide && (state.showingNetworks || state.nodes.isNotEmpty);

  final HomeController controller;
  final SubscriptionController subController;
  final AutoUpdater autoUpdater;
  final NodeFilterViewModel filter;
  final NodeListPresenter presenter;
  final HomeState state;

  /// §328 — результат [showAddServerGuide], посчитан в `_HomeScreenState.build`
  /// (там же гейтит контролы — решение одно на весь экран).
  final bool showEmptyGuide;
  final Future<void> Function() onRestoreFromBackup;

  /// §622 — приём настроек с телефона в гайде пустого экрана; null вне TV.
  final VoidCallback? onReceiveFromPhone;
  final VoidCallback onTapToConnect;

  /// §203 — per-tag GlobalKey строки (для scroll-to-node) + колбэк «перейти к
  /// выбранному urltest-серверу» (Select server в меню auto-ноды).
  final GlobalKey Function(String tag) rowKeyFor;
  final void Function(String tag) onSelectServer;

  /// §208 — открыть попап пула round_robin-Направления по его auto-тегу (View pool).
  final void Function(String autoTag) onViewPool;

  /// §654 C — открыть диалог висящего челленджа openconnect узла.
  final void Function(String tag)? onOpenConnectTap;

  @override
  Widget build(BuildContext context) {
    // §328 — ноль реальных серверов при туннеле down: гайд с CTA-кнопкой
    // берёт весь экран ДО проверки `nodes.isEmpty` — конфиг из шаблона несёт
    // control-ноды (direct/Направления), и по ним список выглядел бы «непустым».
    if (showEmptyGuide) {
      return Expanded(
        child: AddServerCta(
          controller: controller,
          subController: subController,
          autoUpdater: autoUpdater,
          onRestoreFromBackup: onRestoreFromBackup,
          onReceiveFromPhone: onReceiveFromPhone,
        ),
      );
    }
    // Задача 579 — псевдо-направление NETWORKS: свой список без фильтра,
    // сортировки и перетаскивания.
    if (state.showingNetworks) return _buildNetworksList(context);
    if (state.nodes.isEmpty) {
      // Empty state: residual-ветка гайда — туннель up при пустом конфиге
      // (§116 аномалия); остальные пустые состояния — пассивный текст.
      if (state.configRaw.isEmpty) {
        return Expanded(
          child: AddServerCta(
            controller: controller,
            subController: subController,
            autoUpdater: autoUpdater,
            onRestoreFromBackup: onRestoreFromBackup,
            onReceiveFromPhone: onReceiveFromPhone,
          ),
        );
      }
      final cs = Theme.of(context).colorScheme;
      // tunnelUp — нет узлов в текущем selector'е; пассивный hint.
      if (state.tunnelUp) {
        return Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.dns_outlined,
                      size: 48, color: cs.onSurfaceVariant.withAlpha(120)),
                  const SizedBox(height: 12),
                  Text(
                    getLocalText.s("No nodes in this direction.\nTry another one."),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      // Конфиг есть, не подключены — большая кликабельная Start-зона.
      // Тап = тот же путь что и FilledButton Start в _buildControls.
      final canStart = !state.busy &&
          state.tunnel != TunnelStatus.connecting &&
          state.tunnel != TunnelStatus.stopping;
      return Expanded(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: canStart
                  ? () {
                      HapticService.I.onConnectTap();
                      onTapToConnect();
                    }
                  : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.play_circle_outline,
                        size: 64, color: cs.primary),
                    const SizedBox(height: 12),
                    Text(
                      getLocalText.s("Tap to connect"),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final data = presenter.computeListData(state);
    final filterPanel = filter.panelExpanded
        ? FilterPanel(
              filter: filter,
              emojis: data.emojis,
              availableProtocols: data.availableProtocols,
              availableVariants: data.availableVariants,
              sourceOptions: data.sourceOptions,
              // §195 — 💾 показываем только когда активное Направление валиден
              // (selectedGroup ∈ groups). Иначе некуда сохранять → null скрывает.
              onSaveRegex: (state.selectedGroup != null &&
                      state.groups.contains(state.selectedGroup))
                  ? (pattern, invert) =>
                      _saveRegexToDirection(context, pattern, invert)
                  : null,
            )
        : null;
    // Задача 780 — в компактном режиме панель фильтра уезжает вместе с шапкой.
    final header = scrollHeader == null
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [scrollHeader!, ?filterPanel],
          );

    return Expanded(
      child: Column(
        children: [
          if (header == null) ?filterPanel,
          Expanded(
            child: RefreshIndicator(
              onRefresh: controller.pullToRefresh,
              // §071: ReorderableListView вместо ListView.separated.
              // - buildDefaultDragHandles: false — мы провайдим свои через
              //   transparent strip на левом 5% края каждого non-pinned ряда.
              // - Separator делается через BorderSide bottom внутри itemBuilder
              //   (ReorderableListView не имеет separatorBuilder).
              // - pinnedCount определяется sequential check'ом первых элементов
              //   displayList — robust против фильтра §048 (если pinned попал
              //   в nonMatching, он не на index 0 → pinnedCount=0, корректно).
              // §537 — при ширине ≥ 600 dp и не-ручной сортировке список
              // рисуется в две колонки (построчно: 1-2 / 3-4 …). Колонки
              // пересчитываются на лету от ширины секции; скролл переносится.
              child: _NodeListColumns(
                isManual: state.sortMode == NodeSortMode.manual,
                builder: (context, columns, scrollController) => columns > 1
                    ? _buildNodeGrid(
                        context,
                        columns: columns,
                        scrollController: scrollController,
                        header: header,
                        displayList: data.displayList,
                        cache: data.cache,
                        matchingSet: data.matchingSet,
                        warningsByTag: data.warningsByTag,
                      )
                    : _buildReorderableNodeList(
                        context,
                        scrollController: scrollController,
                        header: header,
                        displayList: data.displayList,
                        cache: data.cache,
                        matchingSet: data.matchingSet,
                        warningsByTag: data.warningsByTag,
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Ленивый список строк; с [header] (задача 780) — `CustomScrollView`, где
  /// шапка главной отдельным сливером перед строками, как `header` у
  /// `ReorderableListView`: смонтирована всегда, строки строятся по
  /// видимости. Без шапки — прежний `ListView.builder`.
  Widget _scrollWithHeader(
    BuildContext context, {
    Key? key,
    ScrollController? controller,
    required Widget? header,
    required int itemCount,
    required NullableIndexedWidgetBuilder itemBuilder,
  }) {
    final padding = const EdgeInsets.only(bottom: 56).withSafeBottom(context);
    if (header == null) {
      return ListView.builder(
        key: key,
        controller: controller,
        padding: padding,
        itemCount: itemCount,
        itemBuilder: itemBuilder,
      );
    }
    return CustomScrollView(
      key: key,
      controller: controller,
      slivers: [
        SliverToBoxAdapter(child: header),
        SliverPadding(
          padding: padding,
          sliver: SliverList.builder(
            itemCount: itemCount,
            itemBuilder: itemBuilder,
          ),
        ),
      ],
    );
  }

  /// Задача 579 — узлы NETWORKS в порядке конфига. Нажатие открывает экран
  /// узла (как «View details»), выбора узла и замера задержки нет; на месте
  /// задержки — состояние узла из потока ядра.
  Widget _buildNetworksList(BuildContext context) {
    final dividerColor =
        Theme.of(context).colorScheme.outlineVariant.withAlpha(128);
    final model = state.activeModel;
    final tags = state.networksNodes;
    void openDetails(String tag) => viewOutboundJson(context, tag, state,
        subController: subController,
        homeController: controller,
        openNetwork: true);
    return Expanded(
      child: _scrollWithHeader(
        context,
        key: const ValueKey('networks-list'),
        header: scrollHeader,
        itemCount: tags.length,
        itemBuilder: (ctx, i) {
          final tag = tags[i];
          final node = model[tag];
          final protoType = model.protocolOf(tag);
          return KeyedSubtree(
            key: rowKeyFor(tag),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: dividerColor, width: 1),
                ),
              ),
              child: NodeRow(
                item: NodeViewItem(
                  tag: tag,
                  active: false,
                  highlighted: false,
                  delay: null,
                  pingBusy: false,
                  tunnelUp: state.tunnelUp,
                  busy: state.busy,
                  urltestNow: null,
                  hasDetour: node?.detour != null,
                  outboundType: node?.type,
                  notificationWarnings: const <NodeWarning>[],
                  protocolLabel: protoType == null
                      ? null
                      : [
                          protoLabel(shownTypeOfBody(protoType, node?.raw)),
                          ?node?.transportLabel,
                          ?node?.securityLabel,
                        ].join('·'),
                  tailnetState: tailnetRowState(
                    tunnelUp: state.tunnelUp,
                    tag: tag,
                    byTag: state.tailscaleStatus,
                  ),
                  // §608 — срок ключа на месте `running`.
                  tailnetNote: tailnetRowNote(
                    tunnelUp: state.tunnelUp,
                    s: state.tailscaleStatus[tag],
                    now: DateTime.now(),
                    withExit: false,
                  ),
                ),
                onHighlight: () => openDetails(tag),
                // Выбора узла нет: пункт и кнопка скрыты в NodeRow.
                onActivate: () {},
                onPing: () {},
                onCopyUri: () =>
                    unawaited(copyNodeUri(context, tag, subController)),
                onViewJson: () => openDetails(tag),
              ),
            ),
          );
        },
      ),
    );
  }

  /// §071 — ReorderableListView для нод. Pinned section (direct/auto)
  /// non-draggable; остальное — Stack с transparent 5%-strip overlay'ом
  /// слева, который ловит long-press+drag через `ReorderableDragStartListener`.
  /// Drag → `commitManualReorder` переключает в `NodeSortMode.manual` +
  /// сохраняет новый порядок.
  Widget _buildReorderableNodeList(
    BuildContext context, {
    required ScrollController scrollController,
    required Widget? header,
    required List<String> displayList,
    required ParsedConfig cache,
    required Set<String> matchingSet,
    required Map<String, List<NodeWarning>> warningsByTag,
  }) {
    // §070+§071+§125+§196: pinned-секция = direct/auto/активная (источник —
    // state.pinnedNodeCount). Считаем сколько из них реально в начале
    // displayList: если фильтр §048 затолкал pinned в nonMatching → префикс
    // короче → pinnedCount меньше (drag-handle покажется на не-pinned, корректно).
    // §446 — готовое множество из HomeState вместо пересборки на каждый build.
    final pinnedTags = state.pinnedTagSet;
    int pinnedCount = 0;
    while (pinnedCount < displayList.length &&
        pinnedTags.contains(displayList[pinnedCount])) {
      pinnedCount++;
    }

    final dividerColor =
        Theme.of(context).colorScheme.outlineVariant.withAlpha(128);

    // §098 — видимый grab-strip (как в routing) показываем ТОЛЬКО в ручной
    // сортировке. В остальных режимах drag-аффорданс — прежний transparent
    // overlay (long-press → drag переключает в manual).
    final isManual = state.sortMode == NodeSortMode.manual;

    return ReorderableListView.builder(
      scrollController: scrollController,
      // Задача 780 — шапка главной в той же прокрутке; не переставляется и
      // индексы узлов не сдвигает.
      header: header,
      // §134 — bottom-spacer ~в одну строку (высота NodeRow=56): последний
      // узел не липнет к нижнему краю / не уезжает под controls-блок, всегда
      // можно доскроллить с запасом.
      padding: const EdgeInsets.only(bottom: 56).withSafeBottom(context),
      buildDefaultDragHandles: false,
      itemCount: displayList.length,
      onReorderItem: (oldIndex, newIndex) {
        // onReorderItem отдаёт newIndex уже без перетаскиваемого элемента —
        // сдвиг «-1 при move-down» делать не надо.
        if (oldIndex < pinnedCount) return; // pinned ряды не двигаются
        if (newIndex < pinnedCount) newIndex = pinnedCount; // не дроп в pinned
        final restOnly = displayList.skip(pinnedCount).toList();
        final restOld = oldIndex - pinnedCount;
        final restNew = newIndex - pinnedCount;
        final moved = restOnly.removeAt(restOld);
        restOnly.insert(restNew, moved);
        // §606 — видимый список неполон (фильтр, скрытые detour): порядок
        // собирается из ПОЛНОГО, двигается только перетащенный узел — иначе
        // скрытые выпадали из ручного порядка и уезжали в хвост.
        final fullOrder = presenter
            .viewSortedNodes(state)
            .where((t) => !pinnedTags.contains(t))
            .toList();
        controller.commitManualReorder(mergeManualReorder(
          fullOrder: fullOrder,
          visibleReordered: restOnly,
          moved: moved,
        ));
      },
      itemBuilder: (ctx, i) {
        final tag = displayList[i];
        final keyedRow = _buildNodeCell(
          context,
          tag,
          cache: cache,
          matchingSet: matchingSet,
          warningsByTag: warningsByTag,
          dividerColor: dividerColor,
        );
        // Pinned ряды — без grab strip.
        if (i < pinnedCount) {
          return KeyedSubtree(key: ValueKey('node-$tag'), child: keyedRow);
        }
        // §098 — manual-режим: видимый grab-strip слева (как routing/DNS/subs),
        // immediate-drag (dedicated handle не конфликтует со scroll-ареной).
        if (isManual) {
          return KeyedSubtree(
            key: ValueKey('node-$tag'),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ReorderGrabStrip(index: i),
                  Expanded(child: keyedRow),
                ],
              ),
            ),
          );
        }
        // Non-pinned, не-manual — overlay strip 5% от ширины слева (transparent).
        // LayoutBuilder даёт actual row width → strip всегда proportional.
        return KeyedSubtree(
          key: ValueKey('node-$tag'),
          child: LayoutBuilder(
            builder: (ctx, c) => Stack(
              children: [
                keyedRow,
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: c.maxWidth * 0.08,
                  // ReorderableDelayedDragStartListener (long-press → drag)
                  // вместо ReorderableDragStartListener (immediate). С
                  // immediate scroll-жест Scrollable выигрывает gesture
                  // arena у нашего vertical drag и reorder не начинается.
                  // Delayed обходит арбитраж: scroll работает immediately,
                  // drag активируется после long-press hold.
                  child: ReorderableDelayedDragStartListener(
                    index: i,
                    // Container(color:...) — иначе пустой SizedBox не
                    // hit-testable (RenderConstrainedBox.hitTestSelf=false,
                    // нет child'а → жест проваливается на NodeRow ниже,
                    // InkWell его съедает).
                    child: Container(color: Colors.transparent),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// §537 — сетка узлов для широкого окна. Строка `ListView` = `columns`
  /// ячеек равной ширины, порядок построчный, так что визуальный порядок
  /// совпадает с `displayList`. Пустой хвост последней строки добивается
  /// пустой ячейкой, чтобы одиночный узел не растягивался на всю ширину.
  ///
  /// Заголовков папок/групп в этом списке нет: presenter отдаёт плоский список
  /// тегов, папки (§234-239) доходят сюда только как чипы фильтра. Тап,
  /// long-press-меню и подсветка — внутри [NodeRow], как в одной колонке;
  /// перетаскивания в сетке нет (см. [nodeListColumnCount]).
  Widget _buildNodeGrid(
    BuildContext context, {
    required int columns,
    required ScrollController scrollController,
    required Widget? header,
    required List<String> displayList,
    required ParsedConfig cache,
    required Set<String> matchingSet,
    required Map<String, List<NodeWarning>> warningsByTag,
  }) {
    final dividerColor =
        Theme.of(context).colorScheme.outlineVariant.withAlpha(128);
    final rows = (displayList.length + columns - 1) ~/ columns;
    return _scrollWithHeader(
      context,
      controller: scrollController,
      header: header,
      itemCount: rows,
      itemBuilder: (ctx, r) {
        final cells = <Widget>[];
        for (var c = 0; c < columns; c++) {
          final i = r * columns + c;
          final Widget cell = i < displayList.length
              ? _buildNodeCell(
                  context,
                  displayList[i],
                  cache: cache,
                  matchingSet: matchingSet,
                  warningsByTag: warningsByTag,
                  dividerColor: dividerColor,
                )
              : const SizedBox.shrink();
          cells.add(Expanded(
            child: c < columns - 1
                // Вертикальный разделитель между колонками.
                ? DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                          right: BorderSide(color: dividerColor, width: 1)),
                    ),
                    child: cell,
                  )
                : cell,
          ));
        }
        return IntrinsicHeight(
          key: ValueKey('node-row-${displayList[r * columns]}'),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: cells,
          ),
        );
      },
    );
  }

  /// §537 — одна ячейка узла: [NodeRow] с нижним разделителем и §203-GlobalKey.
  /// Общая для одноколоночного списка и сетки ≥600 dp: тап, long-press-меню и
  /// подсветка живут внутри [NodeRow], поэтому в обеих раскладках одинаковы.
  Widget _buildNodeCell(
    BuildContext context,
    String tag, {
    required ParsedConfig cache,
    required Set<String> matchingSet,
    required Map<String, List<NodeWarning>> warningsByTag,
    required Color dividerColor,
  }) {
    final urltestNow = state.urltestNowOf(tag);
    final group = state.groupOf(tag);
    final isUrltestGroup =
        group != null && group.type.toLowerCase().contains('urltest');
    // §322 — auto-двойник НАПРАВЛЕНИЯ (не узел автовыбора): только ему положены
    // подмена имени «✨ Auto» и пин в верхнюю секцию.
    final isDirectionAuto = controller.isDirectionAutoTag(tag);
    // §102 — протокол и variant (transport/awg) берём с ОДНОГО узла:
    // сам tag, либо текущий выбор urltest-группы (§048 fallback).
    final protoSrc = cache.protocolOf(tag) != null
        ? tag
        : (urltestNow != null && cache.protocolOf(urltestNow) != null
            ? urltestNow
            : null);
    final protoSrcNode = protoSrc != null ? cache[protoSrc] : null;
    final protoType = protoSrc != null ? cache.protocolOf(protoSrc) : null;
    final transport = protoSrcNode?.transportLabel;
    final security = protoSrcNode?.securityLabel;
    final outboundType = cache[tag]?.type;
    // Член-Направление (`vpn-2` в списке `vpn-1`): заголовок строки — label,
    // tag — первым звеном подзаголовка, как на плитке Routing.
    final dirLabel = state.groupLabels[tag];
    final showDirLabel = dirLabel != null && dirLabel != tag;
    // Обращение 262 — у вложенного Направления (selector) видно, что выбрано
    // в нём: ядро отдаёт выбор группы, как у автогрупп. Без VPN групп нет —
    // строка как была.
    final selectorNow = dirLabel != null &&
            group != null &&
            group.type.toLowerCase().contains('selector') &&
            group.selected.isNotEmpty
        ? group.selected
        : null;
    final selectedLabel = selectorNow == null
        ? null
        : _memberDisplayName(controller, cache, selectorNow);
    // §608 — Tailscale-узел с exit node: через какое устройство идёт трафик,
    // живо ли оно и не истекает ли ключ. Записи ядра нет — строка как была.
    final tailnet = outboundType == 'tailscale' && state.tunnelUp
        ? state.tailscaleStatus[tag]
        : null;
    final exitName = tailnetExitName(tailnet);
    // §613 — ядро lx.12 отдаёт путь до exit-пира в потоке состояния.
    final exitPath = exitName == null
        ? null
        : tailnetExitPath(tailnet,
            viaDetour: tailscaleDirectViaDetour(
                state.runningModel?.rawOf(tag) ?? const {}));
    // §654 C — узел openconnect: ждёт входа (второй фактор / SSO) или
    // ошибка ядра. Записи ядра нет — строка как была.
    final openConnect = state.tunnelUp
        ? state.openConnect.endpoints[tag]
        : null;
    final ocRow = openConnectRowState(openConnect);
    final ocTap = ocRow.kind == OpenConnectRowKind.waiting &&
            openConnect?.challenge != null &&
            onOpenConnectTap != null
        ? () => onOpenConnectTap!(tag)
        : null;
    final notificationWarnings = _notificationWarningsForRow(
      outboundType: outboundType,
      isDirectionAuto: isDirectionAuto,
      warnings: warningsByTag[tag],
    );
    final row = DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: dividerColor, width: 1),
        ),
      ),
      child: NodeRow(
        item: NodeViewItem(
          tag: tag,
          displayLabel: showDirLabel ? dirLabel : null,
          active: tag == state.activeInGroup,
          highlighted: tag == state.highlightedNode,
          delay: state.delayOf(tag),
          // §325 — замер не этого Направления: рисуем приглушённо со значком.
          delayIsForeign: state.delayIsForeign(tag),
          pingBusy: state.pingBusy[tag] == '…',
          // §535 — состояние WG/AWG-endpoint'а: не собран / спит вместо
          // пустого бейджа. Тега нет в карте = узел не endpoint.
          endpointState: state.endpointStates[tag] ?? '',
          tunnelUp: state.tunnelUp,
          busy: state.busy,
          // §322 — у round_robin одного «выбранного» нет: трафик
          // раскладывается по пулу. Стрелку не рисуем — вместо неё
          // значки живого пула в метке.
          urltestNow:
              cache.rawOf(tag)?['balancer'] != null ? null : urltestNow,
          selectedLabel: selectedLabel,
          hasDetour: cache[tag]?.detour != null,
          outboundType: outboundType, // §125 — точный тип из конфига
          noInternetRoute: cache.hasNoInternetRoute(tag), // §718
          notificationWarnings: notificationWarnings,
          // §322 — двойник Направления vs узел автовыбора: ядру оба `urltest`.
          isDirectionAuto: isDirectionAuto,
          // §322 — метка режима узла автовыбора (`🎯 [3]` / `🚦 [15/7]` /
          // `📌 [3]` / `🔻 [3]`) в подзаголовке. §773 — у двойника Направления
          // («✨ Auto») тоже, решение владельца 30.11.2026: имя строки режима
          // не говорит. §715 — у Load balance метка вместо стрелки.
          autoGroupLabel:
              _autoLabelWithBadges(controller, subController, cache, tag),
          protocolLabel: protoType == null
              ? (showDirLabel ? tag : null)
              : [
                  if (showDirLabel) tag,
                  protoLabel(shownTypeOfBody(protoType, cache.rawOf(tag))),
                  ?transport,
                  ?security,
                  if (exitName != null) getLocalText.s("via %s", exitName),
                  ?exitPath,
                ].join('·'),
          tailnetNote: tailnetRowNote(
            tunnelUp: state.tunnelUp,
            s: tailnet,
            now: DateTime.now(),
            withExit: true,
          ),
          openConnectKind: ocRow.kind,
          openConnectText: ocRow.text,
          matches: matchingSet.contains(tag),
          // §355 — мёртвая нода с зависимыми (DNS/ноды через detour):
          // ⚠-метка, тап по ней — sheet со списком пострадавших.
          isSickRoot: state.sickRoots.containsKey(tag),
        ),
        onHighlight: () => controller.setHighlightedNode(tag),
        onActivate: () => unawaited(controller.switchNode(tag)),
        onPing: () => unawaited(controller.runNodeUrltest(tag)),
        // §466 — copyNodeUri стал async (диалог подтверждения у узла с
        // приватным ключом в ссылке); пункт меню — VoidCallback.
        // Обращение 263 — у строки-Направления ссылки нет (не узел
        // подписки): пункт давал только «No source URI», буфер пуст.
        onCopyUri: state.groups.contains(tag)
            ? null
            : () => unawaited(copyNodeUri(context, tag, subController)),
        onViewJson: () => viewOutboundJson(context, tag, state,
            subController: subController, homeController: controller),
        onRunUrltest: isUrltestGroup
            ? () => unawaited(controller.runGroupUrltest(tag))
            : null,
        // §203 — для auto/urltest-ноды с текущим выбором: «перейти к
        // выбранному серверу» (подсветка + scroll). Иначе null → пункт скрыт.
        onSelectServer:
            urltestNow != null ? () => onSelectServer(urltestNow) : null,
        // §208 — «View pool» только для auto-ноды round_robin-Направления
        // (у least_test пула нет). tag здесь = auto-тег группы.
        onViewPool: (isUrltestGroup && controller.isRoundRobinAuto(tag))
            ? () => onViewPool(tag)
            : null,
        // Обращение 263 — строка-Направление (вложенное, тег ∈ groups):
        // «Open direction» = тот же путь, что выбор в списке сверху.
        onOpenDirection: (state.groups.contains(tag) &&
                tag != state.selectedGroup)
            ? () {
                controller.setSelectedGroup(tag);
                unawaited(controller.applyGroup(tag));
              }
            : null,
        // §355 — ⚠-тап: View details сразу на вкладке Dependents
        // («кто сломан этой мёртвой нодой»).
        // §557 — выключатель WG/AWG-узла: только когда ядро отдало его
        // состояние (значит, узел — endpoint) и туннель поднят.
        onToggleEndpoint:
            state.tunnelUp && (state.endpointStates[tag] ?? '').isNotEmpty
                ? () => unawaited(toggleEndpoint(context, controller, tag))
                : null,
        onSickTap: state.sickRoots.containsKey(tag)
            ? () => viewOutboundJson(context, tag, state,
                subController: subController,
                homeController: controller,
                openDependents: true)
            : null,
        onOpenConnectTap: ocTap,
      ),
    );
    // §203 — GlobalKey на сам row (для Scrollable.ensureVisible); reorder-key
    // остаётся ValueKey('node-$tag') (его требует ReorderableListView).
    return KeyedSubtree(key: rowKeyFor(tag), child: row);
  }

  /// §195 — перенести regex из фильтра на главной в активное Направление. Не пишем
  /// тихо: спрашиваем КУДА (node_filter / default_filter), затем открываем
  /// редактор Направления с предзаполненным полем — юзер видит куда легло значение,
  /// может доредактировать и сохранить явно. Результат применяем здесь (на
  /// главной нет routing-стейта, который пишет direction-edit).
  Future<void> _saveRegexToDirection(
      BuildContext context, String pattern, bool invert) async {
    final tag = state.selectedGroup;
    if (tag == null) return;
    final directions = await SettingsStorage.getDirections();
    final idx = directions.indexWhere((c) => c.tag == tag);
    if (idx < 0 || !context.mounted) return;
    final direction = directions[idx];
    final label = direction.label.isNotEmpty ? direction.label : direction.tag;

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getLocalText.s("Apply to %s", label)),
        content: Text(getLocalText.s("Use \"%s\" as…", pattern)),
        // Горизонтально (Row), порядок: Direction filter → Default → Cancel.
        // Короткие лейблы держат всё в один ряд на телефоне.
        actionsAlignment: MainAxisAlignment.end,
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'node'),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.primary,
              textStyle: const TextStyle(fontWeight: FontWeight.w600),
            ),
            child: Text(getLocalText.s("Filter")),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'default'),
            child: Text(getLocalText.s("Default")),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(getLocalText.s("Cancel")),
          ),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;

    // Предзаполняем нужное поле и открываем редактор Направления (Routing → Directions
    // → это Направление) — юзер видит подставленное значение и сохраняет явно.
    // §197 — для node_filter переносим и инверсию с главного фильтра; default
    // инверсии не имеет (игнор).
    final seeded = choice == 'node'
        ? direction.copyWith(nodeFilter: pattern, nodeFilterInvert: invert)
        : direction.copyWith(defaultFilter: pattern);
    final renameMark = subController.replaceRenameMark;
    final result = await openDirectionEditor(
      context,
      initial: seeded,
      canDelete: !direction.isRequired,
      // §674 — пул от сборщика, как в Routing: превью без туннеля.
      nodePool: directionPoolPreview(
          [for (final e in subController.entries) e.list]),
      // §393 A3 + §568 — те же кандидаты опций, что в Routing: без них
      // сохранение отсюда вычёркивало бы опции Направления.
      directionsAbove: idx <= 0 ? const [] : directions.sublist(0, idx),
      foldCandidates: foldCandidatesOf([
        for (final e in subController.entries)
          (name: e.displayName, replace: e.list.replace),
      ]),
    );
    if (result == null || !context.mounted) return;
    if (result.wasDeleted) {
      // Задача 783 — удаление с Home идёт тем же путём, что из Routing:
      // подтверждение с выбором цели уже показал редактор; правила,
      // route_final и DNS → выбранная цель, detour/цепочки/группы снимаются.
      await DirectionMutations.delete(direction.tag, subController,
          to: result.deleteTarget);
      await controller.refreshDirectionLabels();
      if (!context.mounted) return;
      final config = await subController.generateConfig();
      var applied = false;
      if (config != null && context.mounted) {
        await controller.saveParsedConfig(config);
        applied = await controller.applyIfAutoReload();
      }
      if (!context.mounted) return;
      if (!applied &&
          controller.state.tunnelUp &&
          controller.state.configChangedNeedRestart) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(getLocalText.s("Restart VPN to apply changes"))),
        );
      }
      return;
    }
    if (result.saved == null) return;

    // Применяем сохранённое Направление + rebuild конфига (паттерн node_filter_screen).
    // §275 — DirectionMutations зеркалит detour-heal в _entries: generateConfig
    // ниже идёт от in-memory контроллера, без ресинка он воскресил бы
    // вылеченный storage.
    final saved = await DirectionMutations.overCurrent(
        direction,
        subController.followReplaceRenames(result.saved!, since: renameMark));
    if (!context.mounted) return;
    if (saved == null) return tellRecordGone(context, direction.displayLabel);
    final healed = await DirectionMutations.update(saved, subController);
    // Задача 811 — сервер по умолчанию сменился: ядро держит члена из
    // `cache.db`, новый `default` ждёт старта или перезагрузки ядра парой.
    // Без ожидания: пересчёт пар при записи конфига ниже ждёт очередь.
    unawaited(PendingGroupPicks.defaultFilterEdited(direction.tag,
        direction.defaultFilter, saved.defaultFilter));
    await controller.refreshDirectionLabels();
    if (!context.mounted) return;
    final config = await subController.generateConfig();
    var applied = false;
    if (config != null && context.mounted) {
      await controller.saveParsedConfig(config);
      // §667 Д2 — редактор Направления pushed-route: `_onReturnToHome` уже
      // отработал с чистым флагом, воронка home эту правку не увидит. Гейт
      // авто-применения зовём сами — он один для всех путей.
      applied = await controller.applyIfAutoReload();
    }
    if (!context.mounted) return;
    // §248 Q3 — heal молчаливым не бывает: flag-unset из этого пути лечит
    // detour-ссылки (rules-часть достижима только с disable/delete, которых
    // здесь нет; §274 убрал flag-set-heal) — досказываем счётчики в том же
    // SnackBar.
    // §292 — части сообщения из единого форматтера (общий с routing_screen).
    final healedParts = DirectionMutations.healMessageParts(healed);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(healedParts.isEmpty
              ? getLocalText.s("Saved direction \"%s\"", label)
              : getLocalText.s("Saved direction \"%1\$s\" — %2\$s", label,
                  healedParts.join('; ')))),
    );
    // §338/§667 — просить рестарт только когда гейт reload не запустил, а
    // применять есть что (туннель up, saved разошёлся с running — §324).
    if (!applied &&
        controller.state.tunnelUp &&
        controller.state.configChangedNeedRestart) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(getLocalText.s("Restart VPN to apply changes"))),
      );
    }
  }

  /// §502 — уведомления для строки: служебные (Direct / Auto / Block) без
  /// значка; у группы автовыбора — только собственные, не агрегат членов.
  List<NodeWarning>? _notificationWarningsForRow({
    required String? outboundType,
    required bool isDirectionAuto,
    required List<NodeWarning>? warnings,
  }) {
    final special = specialNodeDisplayForType(outboundType);
    if (special != null) {
      if (outboundType == 'urltest' && !isDirectionAuto) {
        return warnings ?? const [];
      }
      return null;
    }
    return warnings ?? const [];
  }

}

/// Обращение 262 — имя члена Направления так, как его строка подписана в
/// списке: Направление — своим названием, служебный узел (direct, auto-двойник
/// Направления, block) — подменённым именем, остальное — тегом.
String _memberDisplayName(
    HomeController controller, ParsedConfig cache, String tag) {
  final dir = controller.state.groupLabels[tag];
  if (dir != null) return dir;
  final type = cache[tag]?.type;
  if (type == 'urltest' && !controller.isDirectionAutoTag(tag)) return tag;
  return specialNodeDisplayForType(type)?.label ?? tag;
}

/// §322 — метка режима + значки живого пула: `🚦 [15/7] 🇩🇪, 🇳🇱[2]`.
///
/// Состав берём у ЯДРА (`getPool`, §208), а не из конфига: в конфиге весь
/// набор, а в работе — только `pool` штук. Кэш ленивый: первый ребилд отдаёт
/// метку без значков, следом приходит ответ и строка дорисовывается.
String? _autoLabelWithBadges(
  HomeController controller,
  SubscriptionController subs,
  ParsedConfig cache,
  String tag,
) {
  final base = autoGroupLabel(cache.rawOf(tag));
  if (base == null) return null;
  // Тег в конфиге — с префиксом контейнера и, возможно, суффиксом
  // уникализации; группа ищется по точному итоговому тегу (§675).
  final slots = controller.poolSlots(tag);
  if (slots == null || slots.isEmpty) return base;
  // §715 — значки, а без них имена слотов (как в View pool).
  final suffix =
      poolLabelSuffix([for (final s in slots) s.tag], poolBadgeOf(subs, tag));
  return suffix.isEmpty ? base : '$base $suffix';
}

/// §446 — плоский срез spec'ов автовыбора из всех подписок: пара
/// `(показанный тег, regexp значков)` в порядке обхода источников.
/// Пересобирается только когда сменился состав подписок или префикс.
///
/// §675 — показанный тег = `TagResolver.displayTag(префикс, spec.tag)`, без
/// суффикса уникализации: срез — запасной путь до первой сборки, точный
/// итоговый тег даёт карта сборки (`lastEmittedGroupMap`). Прежний суффиксный
/// матчинг (`endsWith`) не находил `Auto-1` и ловил чужие группы.
/// Узлов автовыбора единицы, а прежний обход шёл по ВСЕМ узлам всех подписок
/// — на каждую видимую строку каждый кадр.
List<(String, String)> _autoSpecs = const [];
List<List<NodeSpec>>? _autoSpecsSource;
List<String>? _autoSpecsPrefixes;

/// Сброс кэша между тестами: кэш держит ссылки на списки узлов, и соседний
/// тест с другим набором подписок получил бы чужие значки (§290 — глобальное
/// состояние течёт между тестами).
@visibleForTesting
void resetPoolBadgeCache() {
  _autoSpecs = const [];
  _autoSpecsSource = null;
  _autoSpecsPrefixes = null;
}

List<(String, String)> _autoSpecsOf(SubscriptionController subs) {
  // Ключ — identity самих списков узлов: `_replaceList` ставит новый список,
  // мутация на месте состав spec'ов не меняет. Префикс входит в показанный
  // тег — его смена тоже сбрасывает срез.
  final source = [for (final e in subs.entries) e.list.nodes];
  final prefixes = [for (final e in subs.entries) e.list.tagPrefix];
  final cached = _autoSpecsSource;
  final cachedPrefixes = _autoSpecsPrefixes;
  if (cached != null &&
      cachedPrefixes != null &&
      cached.length == source.length &&
      Iterable<int>.generate(source.length).every((i) =>
          identical(cached[i], source[i]) &&
          cachedPrefixes[i] == prefixes[i])) {
    return _autoSpecs;
  }
  _autoSpecsSource = source;
  _autoSpecsPrefixes = prefixes;
  _autoSpecs = [
    for (var i = 0; i < source.length; i++)
      for (final n in source[i])
        if (n is AutoSelectSpec)
          (TagResolver.displayTag(prefixes[i], n.tag), n.poolBadge),
  ];
  return _autoSpecs;
}

/// §322 — regexp значков у группы с итоговым тегом [tag]. §675 — сравнение
/// по точному тегу: сначала карта последней сборки (тег с префиксом и
/// суффиксом уникализации), до неё — показанный тег spec'а. Дефолт, если
/// группа не нашлась (узел мог приехать из конфиг-редактора, минуя подписки).
@visibleForTesting
String poolBadgeOf(SubscriptionController subs, String tag) {
  final built = subs.lastEmittedGroupMap[tag];
  if (built != null) return built.poolBadge;
  for (final (shown, badge) in _autoSpecsOf(subs)) {
    if (shown == tag) return badge;
  }
  return kDefaultPoolBadge;
}

/// §537 — выбирает число колонок по ширине секции и держит общий
/// [ScrollController] для обеих раскладок. При смене числа колонок
/// (поворот, split-screen, переход в ручную сортировку) смещение
/// пересчитывается пропорционально числу строк, чтобы на экране остались
/// те же узлы. Подсветка и выбор живут в [HomeState] и не теряются.
class _NodeListColumns extends StatefulWidget {
  const _NodeListColumns({required this.isManual, required this.builder});

  final bool isManual;
  final Widget Function(
    BuildContext context,
    int columns,
    ScrollController scrollController,
  ) builder;

  @override
  State<_NodeListColumns> createState() => _NodeListColumnsState();
}

class _NodeListColumnsState extends State<_NodeListColumns> {
  ScrollController _scroll = ScrollController();
  int? _columns;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // §541 — тумблер двух колонок слушается напрямую: переключение в
    // настройках перестраивает список без перезапуска.
    return ValueListenableBuilder<bool>(
      valueListenable: SettingsStorage.nodeListTwoColumns,
      builder: (context, twoColumnsEnabled, _) => LayoutBuilder(
        builder: (context, constraints) {
          final columns = nodeListColumnCount(
            constraints.maxWidth,
            isManual: widget.isManual,
            twoColumnsEnabled: twoColumnsEnabled,
          );
          final prev = _columns;
          if (prev != null && prev != columns) {
            final old = _scroll;
            final offset = old.hasClients && old.positions.length == 1
                ? old.offset * prev / columns
                : 0.0;
            _scroll = ScrollController(initialScrollOffset: offset);
            // Старый контроллер ещё прицеплен к уходящему списку — отпускаем
            // после кадра, когда тот размонтирован.
            WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
          }
          _columns = columns;
          return widget.builder(context, columns, _scroll);
        },
      ),
    );
  }
}
