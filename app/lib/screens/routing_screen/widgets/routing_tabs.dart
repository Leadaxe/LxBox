import 'package:flutter/material.dart';

import '../../../services/l10n/locale_controller.dart';

/// Таб "Directions": proxy-groups + Auto tuning. Все тайлы
/// собираются в экране и приходят сюда готовыми списками — поведение
/// идентично исходному inline-ListView.
class RoutingDirectionsTab extends StatelessWidget {
  const RoutingDirectionsTab({
    super.key,
    required this.bottomPad,
    required this.directionCount,
    required this.onReorder,
    required this.onReorderStart,
    required this.onReorderEnd,
    required this.itemKey,
    required this.itemBuilder,
    required this.onAddDirection,
  });

  final double bottomPad;
  final int directionCount;

  /// §673 — перестановка Направлений: порядок нормативен («Other directions»
  /// ссылаются только вверх), drag-handle как у правил маршрута. Start/End —
  /// подсветка запретных зон на время drag.
  final ReorderCallback onReorder;
  final void Function(int index) onReorderStart;
  final void Function(int index) onReorderEnd;
  final Key Function(int index) itemKey;
  final Widget Function(int index) itemBuilder;

  /// §393 A3 — лимита на количество Направлений больше нет; callback
  /// остаётся nullable ради общей идиомы «disabled кнопки».
  final VoidCallback? onAddDirection;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.fromLTRB(12, 12, 12, bottomPad),
      children: [
        Text(
          getLocalText.s(
            "Enabled directions appear in the selector on the home screen. Tap a direction to edit its nodes, filter and auto twin.",
          ),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: directionCount,
          onReorderItem: onReorder,
          onReorderStart: onReorderStart,
          onReorderEnd: onReorderEnd,
          itemBuilder: (ctx, i) =>
              KeyedSubtree(key: itemKey(i), child: itemBuilder(i)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: TextButton.icon(
            onPressed: onAddDirection,
            icon: const Icon(Icons.add, size: 18),
            label: Text(
              getLocalText.s("Add direction  (%d)", directionCount),
            ),
          ),
        ),
      ],
    );
  }
}

/// Таб "Presets": каталог готовых правил.
class RoutingPresetsTab extends StatelessWidget {
  const RoutingPresetsTab({
    super.key,
    required this.bottomPad,
    required this.catalogTiles,
  });

  final double bottomPad;
  final List<Widget> catalogTiles;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.fromLTRB(12, 12, 12, bottomPad),
      children: [
        Text(
          getLocalText.s(
            "Ready-made rules you can copy into Rules, then edit freely.",
          ),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        ...catalogTiles,
      ],
    );
  }
}

/// Таб "Rules": unified custom routing (spec §030).
///
/// NB: ListView с горизонтальными paddings'ами 0 — чтобы тайлы растягивались
/// edge-to-edge. Интро и Add-button сами дают себе 12px через Padding.
///
/// §676 — `routeFinalTile` (route.final, «куда идёт то, что не поймало ни одно
/// правило») стоит в хвосте после кнопки добавления, ВНЕ
/// `ReorderableListView`: не перетаскивается и правилом не считается.
class RoutingRulesTab extends StatelessWidget {
  const RoutingRulesTab({
    super.key,
    required this.bottomPad,
    required this.itemCount,
    required this.onReorder,
    required this.onReorderStart,
    required this.onReorderEnd,
    required this.itemKey,
    required this.itemBuilder,
    required this.onAdd,
    required this.routeFinalTile,
  });

  final double bottomPad;
  final int itemCount;
  final ReorderCallback onReorder;
  final void Function(int index) onReorderStart;
  final void Function(int index) onReorderEnd;
  final Key Function(int index) itemKey;
  final Widget Function(int index) itemBuilder;
  final VoidCallback onAdd;
  final Widget routeFinalTile;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.only(top: 12, bottom: bottomPad),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            getLocalText.s(
              "Route or block by app / domain / IP / port / protocol, or remote .srs rule-set.",
            ),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 8),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: itemCount,
          onReorderItem: onReorder,
          onReorderStart: onReorderStart,
          onReorderEnd: onReorderEnd,
          itemBuilder: (ctx, i) =>
              KeyedSubtree(key: itemKey(i), child: itemBuilder(i)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: TextButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 18),
            label: Text(getLocalText.s("Add rule")),
          ),
        ),
        const Divider(height: 24),
        routeFinalTile,
      ],
    );
  }
}

/// §396 — кнопка ⋮ в AppBar экрана Routing: экспорт/импорт правил файлом.
/// Экран показывает её только на активном табе Rules (гейт по индексу таба
/// в `routing_screen.dart`) — на Directions/Presets меню про правила сбивало бы
/// с толку.
class RulesMenuButton extends StatelessWidget {
  const RulesMenuButton({
    super.key,
    required this.canExport,
    required this.onExport,
    required this.onImport,
  });

  /// false (правил нет) → пункт Export серый (не прячем: discoverability
  /// дороже).
  final bool canExport;
  final VoidCallback onExport;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert),
      tooltip: getLocalText.s("Rules menu"),
      onSelected: (v) {
        if (v == 'export') onExport();
        if (v == 'import') onImport();
      },
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          value: 'export',
          enabled: canExport,
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.upload_file_outlined, size: 20),
            title: Text(getLocalText.s("Export rules...")),
          ),
        ),
        PopupMenuItem<String>(
          value: 'import',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.file_open_outlined, size: 20),
            title: Text(getLocalText.s("Import rules...")),
          ),
        ),
      ],
    );
  }
}
