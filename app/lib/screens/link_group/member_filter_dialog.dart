// Фича 033 (задача 782 W5, P11) — окно «Nodes from <имя>»: фильтр имени
// члена «папка» / «подписка» авто-группы.
//
// Открывается из дерева выбора члена (строка «Nodes of this folder…») и
// тапом по строке члена-контейнера на экране группы. Поле — по образцу
// фильтра Направления (`direction_edit_screen.dart`): `!` слева, регулярка,
// `open_in_full` в полноэкранный выбор, суженный до узлов контейнера.
// Совпадение — та же [GroupMember.filterTags], что у сборки: итоговый тег,
// без учёта регистра; невалидная регулярка — «Invalid regex», Add неактивен.

import 'package:flutter/material.dart';

import '../../models/link_group.dart';
import '../../services/l10n/locale_controller.dart';
import '../home/filter_widgets.dart' show NegateToggle;
import '../node_filter_picker_screen.dart';

/// Открывает окно для члена-контейнера [member] с именем контейнера
/// [containerName]. [pool] — итоговые теги узлов контейнера в пуле сборки
/// (`null` — пул ещё считается, спиннер); [off] — теги выключенных узлов
/// контейнера (в пул не входят, считаются строкой «· K off»). [editing] —
/// окно правки строки: кнопка Save вместо Add. null — отмена.
Future<GroupMember?> showGroupMemberFilterDialog(
  BuildContext context, {
  required GroupMember member,
  required String containerName,
  required List<String>? pool,
  List<String> off = const [],
  bool editing = false,
}) =>
    showDialog<GroupMember>(
      context: context,
      builder: (_) => GroupMemberFilterDialog(
        member: member,
        containerName: containerName,
        pool: pool,
        off: off,
        editing: editing,
      ),
    );

class GroupMemberFilterDialog extends StatefulWidget {
  const GroupMemberFilterDialog({
    super.key,
    required this.member,
    required this.containerName,
    required this.pool,
    this.off = const [],
    this.editing = false,
  });

  final GroupMember member;
  final String containerName;
  final List<String>? pool;
  final List<String> off;
  final bool editing;

  @override
  State<GroupMemberFilterDialog> createState() =>
      _GroupMemberFilterDialogState();
}

class _GroupMemberFilterDialogState extends State<GroupMemberFilterDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.member.filter);
  late bool _invert = widget.member.invert;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  GroupMember get _draft =>
      widget.member.withFilter(_ctrl.text.trim(), invert: _invert);

  Future<void> _openPicker() async {
    final pick = await Navigator.push<NodeFilterPick>(
      context,
      MaterialPageRoute(
        builder: (_) => NodeFilterPickerScreen(
          pattern: _ctrl.text,
          invert: _invert,
          pool: widget.pool ?? const [],
          off: widget.off,
        ),
      ),
    );
    if (pick == null || !mounted) return;
    setState(() {
      _ctrl.text = pick.pattern;
      _invert = pick.invert;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final draft = _draft;
    final pool = widget.pool;
    final matched = draft.filterTags(pool ?? const []);
    final valid = matched != null;
    final offList = draft.filterTags(widget.off) ?? const <String>[];
    final offMatched = offList.length;
    final hint = TextStyle(fontSize: 11, color: cs.onSurfaceVariant);

    Widget countLine() {
      if (pool == null) {
        return const Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
            key: ValueKey('member-filter-loading'),
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 1.5),
          ),
        );
      }
      if (!valid) return const SizedBox.shrink();
      final n = matched.length;
      final base = n == 0
          ? getLocalText.s("No nodes match")
          : (draft.invert
              ? getLocalText.s(
                  "excluded → matched: %1\$s / %2\$s nodes", '$n', '${pool.length}')
              : getLocalText.s(
                  "matched: %1\$s / %2\$s nodes", '$n', '${pool.length}'));
      final off = offMatched > 0
          ? ' ${getLocalText.s("· %s off", '$offMatched')}'
          : '';
      return Text('$base$off',
          key: const ValueKey('member-filter-count'), style: hint);
    }

    return AlertDialog(
      title: Text(getLocalText.s("Nodes from %s", widget.containerName),
          maxLines: 2, overflow: TextOverflow.ellipsis),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: NegateToggle(
                    key: const ValueKey('member-filter-invert'),
                    active: _invert,
                    onToggle: () => setState(() => _invert = !_invert),
                    tooltip: getLocalText.s("Exclude matching (invert)"),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: TextField(
                    key: const ValueKey('member-filter-field'),
                    controller: _ctrl,
                    autofocus: !widget.editing,
                    decoration: InputDecoration(
                      hintText:
                          getLocalText.s("e.g. 🇳🇱|NL — empty = all nodes"),
                      border: const OutlineInputBorder(),
                      isDense: true,
                      errorText:
                          valid ? null : getLocalText.s("Invalid regex"),
                      errorStyle: const TextStyle(fontSize: 10),
                    ),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                IconButton(
                  tooltip: getLocalText.s("Open picker"),
                  icon: const Icon(Icons.open_in_full, size: 20),
                  visualDensity: VisualDensity.compact,
                  onPressed: pool == null ? null : _openPicker,
                ),
              ],
            ),
            const SizedBox(height: 6),
            countLine(),
            const SizedBox(height: 6),
            if (valid && (matched.isNotEmpty || offList.isNotEmpty))
              Flexible(
                child: ListView(
                  key: const ValueKey('member-filter-list'),
                  shrinkWrap: true,
                  children: [
                    for (final t in matched)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(t,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12)),
                      ),
                    // Выключенные — серые, с пометкой (решение владельца 03.12).
                    for (final t in offList)
                      Padding(
                        key: ValueKey('member-filter-off-$t'),
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(t,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: cs.onSurfaceVariant
                                          .withAlpha(110))),
                            ),
                            Text(getLocalText.s("disabled"),
                                style: TextStyle(
                                    fontSize: 11,
                                    color:
                                        cs.onSurfaceVariant.withAlpha(110))),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            Text(
                getLocalText.s(
                    "Empty = all nodes. New matching nodes join on every rebuild."),
                style: hint),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(getLocalText.s("Cancel")),
        ),
        FilledButton(
          key: const ValueKey('member-filter-apply'),
          // Черновик — на момент нажатия, не с прошлого кадра.
          onPressed: valid
              ? () {
                  final d = _draft;
                  if (d.filterTags(const []) != null) Navigator.pop(context, d);
                }
              : null,
          child: Text(widget.editing
              ? getLocalText.s("Save")
              : getLocalText.s("Add")),
        ),
      ],
    );
  }
}
