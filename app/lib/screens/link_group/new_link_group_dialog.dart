// Фича 033 (задача 782 W3) — диалог создания группы из ссылок: только имя,
// как у цепочки (`new_chain_dialog.dart`). Проверка — тот же
// [directionTagConflict], что зовёт хранение (`_addLinkGroup`).

import 'package:flutter/material.dart';

import '../../models/direction.dart';
import '../../models/link_group.dart';
import '../../services/l10n/locale_controller.dart';

/// Открывает диалог. null — отмена, иначе имя новой группы.
///
/// [usedTags] — корневые теги: серверы, цепочки, группы, Направления.
Future<String?> showNewLinkGroupDialog(
  BuildContext context, {
  required List<String> usedTags,
}) =>
    showDialog<String>(
      context: context,
      builder: (ctx) => _NewLinkGroupDialog(usedTags: usedTags),
    );

class _NewLinkGroupDialog extends StatefulWidget {
  const _NewLinkGroupDialog({required this.usedTags});

  final List<String> usedTags;

  @override
  State<_NewLinkGroupDialog> createState() => _NewLinkGroupDialogState();
}

class _NewLinkGroupDialogState extends State<_NewLinkGroupDialog> {
  late final TextEditingController _tagCtrl;

  @override
  void initState() {
    super.initState();
    _tagCtrl = TextEditingController(text: nextLinkGroupTag(widget.usedTags))
      ..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tagCtrl.dispose();
    super.dispose();
  }

  String? _tagError() =>
      switch (directionTagConflict(_tagCtrl.text, widget.usedTags)) {
        null => null,
        'empty' => getLocalText.s("Tag cannot be empty"),
        'reserved' => getLocalText.s("This tag is reserved by the config"),
        'duplicate' => getLocalText.s(
            "This name is already taken by a server, chain, group or direction"),
        _ => getLocalText.s("This tag collides with an auto twin (<tag>-auto)"),
      };

  @override
  Widget build(BuildContext context) {
    final error = _tagError();
    return AlertDialog(
      title: Text(getLocalText.s("New auto group")),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
              getLocalText.s(
                  "A group picks one of its members: nodes from anywhere, whole folders, subscriptions or directions. Members are links, not copies."),
              style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          TextField(
            controller: _tagCtrl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: getLocalText.s("Name"),
              errorText: error,
              errorMaxLines: 2,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            style: const TextStyle(fontSize: 14, fontFamily: 'monospace'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(getLocalText.s("Cancel")),
        ),
        TextButton(
          onPressed: error != null
              ? null
              : () => Navigator.pop(context, _tagCtrl.text.trim()),
          child: Text(getLocalText.s("Create")),
        ),
      ],
    );
  }
}
