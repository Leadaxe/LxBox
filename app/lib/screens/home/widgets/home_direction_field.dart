import 'package:flutter/material.dart';

import '../../../services/l10n/locale_controller.dart';
import '../../../services/networks_direction.dart';
import '../../../widgets/picker_search.dart';

/// Поле Direction главного экрана: текущее Направление, тап — окно выбора по
/// центру (790, 27.12.2026). NETWORKS (579) — последним, это вид, а не тег:
/// настоящее Направление с тегом `NETWORKS` с ним не совпадает.
class HomeDirectionField extends StatelessWidget {
  const HomeDirectionField({
    super.key,
    required this.groups,
    required this.labelOf,
    required this.selected,
    required this.hasNetworks,
    required this.showingNetworks,
    required this.enabled,
    required this.onSelected,
    required this.onNetworks,
  });

  final List<String> groups;
  final String Function(String tag) labelOf;
  final String? selected;
  final bool hasNetworks;
  final bool showingNetworks;
  final bool enabled;
  final ValueChanged<String> onSelected;
  final VoidCallback onNetworks;

  Future<void> _open(BuildContext context) async {
    final current = GlobalKey();
    PickerItem item(String value, String label, bool on) => PickerItem(
          search: [label, value],
          build: (ctx) => PickerTargetRow(
            key: on ? current : null,
            selected: on,
            title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => Navigator.pop(ctx, value),
          ),
        );
    final items = [
      for (final g in groups)
        item(g, labelOf(g), !showingNetworks && g == selected),
      if (hasNetworks)
        item(kNetworksDirectionValue, kNetworksLabel, showingNetworks),
    ];
    final picked = await showPickerWindow<String>(
      context: context,
      builder: (ctx) => PickerWindow(
        title: getLocalText.s("Direction"),
        current: current,
        sections: [PickerSection(items: items)],
        idle: [
          const SizedBox(height: 4),
          for (final i in items) i.build(ctx),
          const SizedBox(height: 8),
        ],
      ),
    );
    if (picked == null) return;
    picked == kNetworksDirectionValue ? onNetworks() : onSelected(picked);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final known = showingNetworks || groups.contains(selected);
    final text = showingNetworks
        ? kNetworksLabel
        : known
            ? labelOf(selected!)
            : getLocalText.s("Select direction");
    return InkWell(
      key: const ValueKey('home-direction'),
      borderRadius: BorderRadius.circular(4),
      onTap: enabled ? () => _open(context) : null,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          border: Border.all(color: cs.outline),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          children: [
            Expanded(
              // Поле высотой 40: одна строка с многоточием и у подсказки, и у
              // длинного имени.
              child: Text(text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: enabled && known
                          ? null
                          : Theme.of(context).disabledColor)),
            ),
            Icon(Icons.arrow_drop_down,
                color: enabled
                    ? cs.onSurfaceVariant
                    : Theme.of(context).disabledColor),
          ],
        ),
      ),
    );
  }
}
