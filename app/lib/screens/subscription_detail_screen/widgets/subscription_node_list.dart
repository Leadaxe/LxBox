import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../models/body_address.dart';
import '../../../models/node_spec.dart';
import '../../../models/node_warning.dart';
import '../../../models/ui_msg.dart';
import '../../../services/probe/probe_detour.dart';
import '../../../services/probe/probe_runner.dart';
import '../../../services/subscription/network_nodes.dart'
    show offByDefaultWarning;
import '../../../widgets/banner_palette.dart';
import '../../../widgets/probe_badge.dart';
import 'node_warning_row.dart';
import '../node_inspect_screen.dart';
import '../../../services/l10n/count_label.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../widgets/app_bottom_sheet.dart';

/// Обратная карта сборки «тег в конфиге → узел» (`lastEmittedTagMap`
/// контроллера): узел → его тег. Узел цепочки несёт и теги своих
/// звеньев (алиасы), сборка кладёт их раньше его собственного: побеждает
/// последний.
Map<NodeSpec, String> configTagsByNode(Map<String, NodeSpec> emitted) {
  final out = Map<NodeSpec, String>.identity();
  for (final e in emitted.entries) {
    out[e.value] = e.key;
  }
  return out;
}

/// Nodes-tab list: actionable-warning banner + node rows with §283 toggle,
/// label/tag, protocol + server:port subtitle, inline warning and a
/// long-press copy menu.
class SubscriptionNodeList extends StatelessWidget {
  const SubscriptionNodeList({
    super.key,
    required this.nodes,
    required this.loading,
    required this.error,
    this.togglableNodes = const {},
    this.disabledNodes = const {},
    this.offByDefault = const {},
    this.chainHops = const {},
    this.onToggleNode,
    this.probe = const {},
    this.probeThresholds = ProbeThresholds.defaults,
    this.tagPrefix = '',
    this.notLoaded = false,
    this.emptyReason,
    this.onUpdate,
    this.fileMissing = false,
    this.onChooseFile,
    this.probeDetourOf,
    this.buildWarningsOf,
    this.onDuplicateNode,
    this.configTagOf,
    this.scrollController,
    this.scrollHeader,
  });

  final ScrollController? scrollController;

  /// Задача 780 — блок над узлами, уезжает вместе с ними.
  final Widget? scrollHeader;

  /// Имя узла в конфиге (решение владельца 21.12.2026: повтор «QX» в
  /// подписке — «QX #2», и в списке так же, как в лаунчере): строка и
  /// «Copy tag» берут его. `null` — подписи по сырому тегу (не подписка).
  final String? Function(NodeSpec node)? configTagOf;

  /// Копия узла подписки одиночным сервером под подпиской (решение владельца
  /// 21.12.2026). `null` — пункта нет (не подписка).
  final void Function(NodeSpec node)? onDuplicateNode;

  /// §730 — detour источника узла для диагностики без VPN (разбор узла).
  final ProbeDetourRoute? Function(NodeSpec node)? probeDetourOf;

  /// §739 итер. 2 — предупреждения последней сборки по узлу для его карточки.
  final List<NodeWarning> Function(NodeSpec node)? buildWarningsOf;

  /// §615 — узлы не загружены (тела в кэше не было на старте, а прошлое
  /// обновление узлы видело): вместо «No nodes found» — подсказка и Update.
  final bool notLoaded;

  /// Почему узлов нет: строка статуса из списка серверов. `null` — «No nodes
  /// found».
  final UiMsg? emptyReason;

  /// §615 — ручное обновление подписки (тот же путь, что Refresh now).
  final VoidCallback? onUpdate;

  /// §734 — файловая подписка без текста на устройстве: вместо Update —
  /// объяснение и выбор файла заново ([onChooseFile] = Edit source).
  final bool fileMissing;
  final VoidCallback? onChooseFile;

  /// §392 — префикс тегов контейнера, нужен экрану разбора: диагностика при
  /// включённом VPN адресует узел его display-тегом из боевого конфига.
  final String tagPrefix;

  final List<NodeSpec>? nodes;
  final bool loading;
  final UiMsg? error;

  /// §283 — top-level ноды подписки (identity-set): у них есть toggle.
  /// Chained-дети (развёрнутые строки) управляются родителем — без toggle.
  /// Пусто = не подписка (UserServer) — тогглов нет вовсе.
  final Set<NodeSpec> togglableNodes;

  /// §283 — выключенные ноды (identity-subset [togglableNodes]). Дубли по
  /// хешу приходят выключенными синхронно — состояние считает экран от
  /// `disabledHashes`, не по-строчно.
  final Set<NodeSpec> disabledNodes;

  /// Выключенные узлы, которые подписка приносит выключенными: в строке код
  /// `off_by_default` (контракт 1.1.300).
  final Set<NodeSpec> offByDefault;

  /// §404 — строки-звенья цепочки (identity-set). Тег звена с D-085 — это
  /// собственный тег релея из конфига провайдера, без украшений, поэтому в
  /// списке звено ничем не отличалось бы от самостоятельного узла. Значок
  /// `⚙` вешаем ЗДЕСЬ, на отрисовке: он про то, как строка читается, а не
  /// про то, что уедет в конфиг ядра.
  final Set<NodeSpec> chainHops;

  final void Function(NodeSpec node)? onToggleNode;

  /// §339 — результаты Test servers (identity-map по инстансам top-level
  /// нод; chained-дети без бейджа). Пусто = теста не было.
  final Map<NodeSpec, ProbeResult> probe;
  final ProbeThresholds probeThresholds;

  /// §404 — подпись строки. Звено цепочки помечается `⚙` на отрисовке (в
  /// теге узла этого маркера больше нет, см. [chainHops]).
  String _rowTitle(NodeSpec node) {
    if (chainHops.contains(node)) {
      return '⚙ ${node.label.isNotEmpty ? node.label : node.tag}';
    }
    return configTagOf?.call(node) ??
        (node.label.isNotEmpty ? node.label : node.tag);
  }

  /// §471 — есть ли у узла то, что требует действия (error/warning). Один
  /// предикат на три места: счётчик в шапке, строка предупреждения и значок
  /// info у имени (значок и строка — взаимоисключающие, см. ревизию 1).
  static bool _hasActionable(NodeSpec node) =>
      node.warnings.any((w) => w.severity != WarningSeverity.info);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(error!.render(),
              style: TextStyle(color: theme.colorScheme.error)),
        ),
      );
    }

    final nodes = this.nodes;
    if (nodes == null && !loading) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(getLocalText.s("Update subscription to see nodes")),
        ),
      );
    }

    if (nodes == null || nodes.isEmpty) {
      if (loading) return const SizedBox.shrink();
      if (fileMissing) {
        return Center(
          key: const ValueKey('nodes-file-missing'),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  getLocalText.s(
                      "This subscription was added from a file, and the file is not on this device. A backup keeps subscription settings, not their contents, and Android does not let the app read the file again. Choose the file again to load its servers."),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  key: const ValueKey('nodes-file-missing-choose'),
                  onPressed: onChooseFile,
                  icon: const Icon(Icons.insert_drive_file_outlined, size: 18),
                  label: Text(getLocalText.s("Pick file...")),
                ),
              ],
            ),
          ),
        );
      }
      if (notLoaded) {
        return Center(
          key: const ValueKey('nodes-not-loaded'),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  getLocalText.s(
                      "Nodes are not loaded. Update the subscription to see them"),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  key: const ValueKey('nodes-not-loaded-update'),
                  onPressed: onUpdate,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(getLocalText.s("Update")),
                ),
              ],
            ),
          ),
        );
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            emptyReason?.render() ?? getLocalText.s("No nodes found"),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return CustomScrollView(
      controller: scrollController,
      slivers: [
        if (scrollHeader != null) SliverToBoxAdapter(child: scrollHeader),
        SliverPadding(
      // Bottom safe-area: последняя нода не должна прятаться за системной
      // навигацией Android. Паттерн проекта — padding.bottom + 24.
      padding: EdgeInsets.fromLTRB(
          12, 0, 12, MediaQuery.of(context).padding.bottom + 24),
          sliver: SliverList.separated(
      itemCount: nodes.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final node = nodes[i];
        final addr = addressText(node.server, node.port);
        // §283 — per-node toggle (только top-level ноды подписки).
        final togglable =
            onToggleNode != null && togglableNodes.contains(node);
        final disabled = disabledNodes.contains(node);
        final offByDefault = this.offByDefault.contains(node);
        final warnings = [
          if (offByDefault) offByDefaultWarning,
          ...node.warnings,
        ];
        final probeResult = probe[node]; // §339
        return ListTile(
          contentPadding: EdgeInsets.zero,
          // §283 — Switch слева, как per-member toggle папок (§234). Иконки
          // протокола нет (решение пользователя): протокол виден в подстроке.
          // Строки без тоггла (chained-дети) получают placeholder той же
          // ширины — выравнивание не пляшет; UserServer — без leading вовсе.
          leading: togglable
              ? SizedBox(
                  width: 40,
                  child: Switch(
                    value: !disabled,
                    onChanged: (_) => onToggleNode!(node),
                  ),
                )
              : (togglableNodes.isEmpty ? null : const SizedBox(width: 40)),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  _rowTitle(node),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    // Выключенная — глушим цветом (паттерн folder_detail §234).
                    color:
                        disabled ? theme.colorScheme.onSurfaceVariant : null,
                  ),
                ),
              ),
              // §302/§307 — значок «тело изменено import-rules» (REPLACE).
              // Ключ — ruleTrail: контроллер заполняет его при каждом
              // применении правил (refresh И регидрация из кэша), поэтому
              // значок переживает рестарты. Прежний ключ originLine никогда
              // не проставлялся — значок был мёртв. Сами замены — во вкладке
              // Replacements экрана разбора (тап по строке).
              if (node.ruleTrail.isNotEmpty) ...[
                const SizedBox(width: 6),
                Tooltip(
                  message: getLocalText.s("Modified by import rules"),
                  child: Icon(Icons.edit_note,
                      size: 16, color: theme.colorScheme.primary),
                ),
              ],
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  // §479 — приглушённый `ⓘ` в НАЧАЛЕ строки протокола: у узла,
                  // которому нечего сказать кроме info. Когда есть
                  // warning/error, значок стоит в конце строки предупреждения
                  // (сам `NodeWarningRow`), и здесь его быть не должно —
                  // иначе он задваивается. Имя узла остаётся чистым
                  // (ревизия 1 §471 отменена).
                  if (node.warnings.isNotEmpty &&
                      !offByDefault &&
                      !_hasActionable(node))
                    NodeInfoBadge(node.warnings),
                  Flexible(
                    child: Text(
                      [node.shownProtocol, if (addr.isNotEmpty) addr].join('  '),
                      style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
              // §471 — в списке info только значком, без текста: строки нет
              // вовсе, если требующего действия нечего сказать.
              if (offByDefault || _hasActionable(node))
                NodeWarningRow(warnings),
            ],
          ),
          // §339 — бейдж результата теста; тап по err — текст ошибки.
          trailing: probeResult == null
              ? null
              : ProbeBadge(
                  result: probeResult,
                  thresholds: probeThresholds,
                  onTap: () {
                    if (probeResult.message.isEmpty) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(probeResult.message)),
                    );
                  },
                ),
          dense: true,
          // §302 — короткий тап открывает разбор ноды (JSON + исходник):
          // самое частое действие, ради него не надо лезть в меню. Включение/
          // выключение узла живёт на Switch слева, так что тап по строке
          // свободен. Долгий тап — меню (копирование, diff замен).
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => NodeInspectScreen(
              node: node,
              tagPrefix: tagPrefix,
              probeDetour: probeDetourOf?.call(node),
              buildWarnings: buildWarningsOf?.call(node) ?? const [],
            ),
          )),
          onLongPress: () => _showNodeMenu(context, node),
        );
      },
          ),
        ),
      ],
    );
  }

  void _showNodeMenu(BuildContext context, NodeSpec node) {
    final tag =
        (chainHops.contains(node) ? null : configTagOf?.call(node)) ?? node.tag;
    final addr = addressText(node.server, node.port);
    final info = node.rawSource.isNotEmpty
        ? node.rawSource
        : [node.shownProtocol, if (addr.isNotEmpty) addr].join('://');
    showAppBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy),
              title: Text(getLocalText.s("Copy node info")),
              subtitle: Text(info, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
              onTap: () {
                Clipboard.setData(ClipboardData(text: info));
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(getLocalText.s("Node info copied"))),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.label_outline),
              title: Text(getLocalText.s("Copy tag")),
              subtitle: Text(tag, style: const TextStyle(fontSize: 11)),
              onTap: () {
                Clipboard.setData(ClipboardData(text: tag));
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(getLocalText.s("Tag copied"))),
                );
              },
            ),
            if (onDuplicateNode != null && node.rawSource.trim().isNotEmpty)
              ListTile(
                leading: const Icon(Icons.copy_all_outlined),
                title: Text(getLocalText.s("Duplicate to servers")),
                onTap: () {
                  Navigator.pop(ctx);
                  onDuplicateNode!(node);
                },
              ),
            // §302 — экран разбора ноды: JSON (результат парсинга) + Source
            // (исходный фрагмент подписки, для JSON-тел с переключателем
            // Compact/Extended). Заменил попап «View JSON» — в попапе не
            // помещался ни источник, ни переключение вида.
            ListTile(
              leading: const Icon(Icons.data_object),
              title: Text(getLocalText.s("Inspect node")),
              // §307 — у пропатченных нод там же третья вкладка Replacements.
              subtitle: Text(getLocalText.s("JSON, source and replacements"),
                  style: const TextStyle(fontSize: 11)),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => NodeInspectScreen(
                    node: node,
                    tagPrefix: tagPrefix,
                    probeDetour: probeDetourOf?.call(node),
                    buildWarnings: buildWarningsOf?.call(node) ?? const [],
                  ),
                ));
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Полоса «N nodes with warnings» над списком узлов.
class NodeWarningsStrip extends StatelessWidget {
  const NodeWarningsStrip({super.key, required this.nodes});

  final List<NodeSpec> nodes;

  @override
  Widget build(BuildContext context) {
    // Считаем только actionable (warning/error). Info (TLS-insecure) тут
    // не учитываем — это часто намеренный выбор провайдера, чтобы не пугать.
    final actionableCount =
        nodes.where(SubscriptionNodeList._hasActionable).length;
    // §471 — цвет полосы берётся из общей палитры уровней (был плоский
    // `Colors.orange`, не считавшийся с темой).
    final warnColor = warningSeverityColor(context, WarningSeverity.warning);
    if (actionableCount == 0) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: warnColor.withValues(alpha: 0.15),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Icon(Icons.warning_amber, size: 16, color: warnColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              countLabel(
                actionableCount,
                getLocalText.plural(
                    "%d nodes with warnings (XHTTP fallback etc.)",
                    actionableCount),
                getLocalText
                    .s("1 node with warnings (XHTTP fallback etc.)"),
              ),
              style: TextStyle(fontSize: 12, color: warnColor),
            ),
          ),
        ],
      ),
    );
  }
}
