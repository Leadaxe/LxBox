// Фича 033 (задача 782 W3) — строка группы из ссылок в общем списке
// источников. Строение — дословно как у строки цепочки ([ChainEntryTile]):
// оба ряда живут в одном `ReorderableListView` и не должны расходиться в
// высоте и в положении полосы захвата.

import 'package:flutter/material.dart';

import '../../../models/direction.dart' show urltestModeEmoji;
import '../../../models/link_group.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../widgets/reorder_grab_strip.dart';
import '../../../widgets/urltest_mode_picker.dart' show urltestModeLabel;

class LinkGroupEntryTile extends StatelessWidget {
  const LinkGroupEntryTile({
    super.key,
    required this.group,
    required this.dragIndex,
    required this.onTap,
    required this.onToggle,
    this.onLongPress,
  });

  final LinkGroup group;
  final int dragIndex;
  final VoidCallback onTap;
  final VoidCallback onToggle;

  /// Меню записи (Delete), как у соседних строк списка.
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mode = group.params.mode;
    final tile = ListTile(
      contentPadding: EdgeInsets.zero,
      leading: SizedBox(
        width: 40,
        child: Switch(
          value: group.enabled,
          onChanged: (_) => onToggle(),
        ),
      ),
      title: Text(
        group.tag,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: group.enabled ? null : cs.onSurfaceVariant,
        ),
      ),
      subtitle: Text(
        getLocalText.plural("Auto group · %2\$s %3\$s · %1\$d members",
            group.members.length, urltestModeEmoji(mode), urltestModeLabel(mode)),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
      ),
      trailing: Icon(Icons.hub_outlined, size: 20, color: cs.onSurfaceVariant),
      onTap: onTap,
      onLongPress: onLongPress,
    );
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReorderGrabStrip(index: dragIndex),
          Expanded(
            child: Column(
              children: [
                tile,
                const Divider(height: 1),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
