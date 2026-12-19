import 'package:flutter/material.dart';

import '../models/ui_msg.dart';
import '../services/l10n/locale_controller.dart';

/// Сохранение сервера с проверкой имени (NODE_LINK §3): [save] пишет с именем
/// записи [nameHint]; отказ «имя занято» открывает окно со свободным именем, и
/// запись повторяется с ним. `saved: false` без ошибки — окно отменили,
/// человек вернулся к правке.
Future<({bool saved, UiMsg? error})> saveWithFreeName(
  BuildContext context,
  Future<UiMsg?> Function(String? nameHint) save, {
  String? nameHint,
}) async {
  var name = nameHint;
  while (true) {
    final err = await save(name);
    if (err is! ServerNameTaken) return (saved: err == null, error: err);
    if (!context.mounted) return (saved: false, error: null);
    name = await showNameTakenDialog(context, err);
    if (name == null) return (saved: false, error: null);
  }
}

/// «Имя уже занято» (вид утверждён владельцем 19.12.2026): кто носит имя и поле
/// с готовым свободным. `null` — отмена.
Future<String?> showNameTakenDialog(
        BuildContext context, ServerNameTaken taken) =>
    showDialog<String>(
      context: context,
      builder: (_) => _NameTakenDialog(taken: taken),
    );

class _NameTakenDialog extends StatefulWidget {
  const _NameTakenDialog({required this.taken});

  final ServerNameTaken taken;

  @override
  State<_NameTakenDialog> createState() => _NameTakenDialogState();
}

class _NameTakenDialogState extends State<_NameTakenDialog> {
  late final _name = TextEditingController(text: widget.taken.suggested);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _free =>
      _name.text.trim().isNotEmpty && widget.taken.holderOf(_name.text) == null;

  void _save() {
    if (_free) Navigator.pop(context, _name.text.trim());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(getLocalText.s("Name already taken")),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${widget.taken.render()}\n'
                  '${getLocalText.s("Every server needs its own name.")}'),
              const SizedBox(height: 16),
              Text(getLocalText.s("New name:")),
              const SizedBox(height: 4),
              TextField(
                key: const ValueKey('name-taken-field'),
                controller: _name,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _save(),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(getLocalText.s("Cancel")),
          ),
          FilledButton(
            onPressed: _free ? _save : null,
            child: Text(getLocalText.s("Save")),
          ),
        ],
      );
}
