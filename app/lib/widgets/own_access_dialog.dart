import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';
import '../services/own_access.dart';

/// Что сервер из [input] откроет на этом устройстве — строкой на настройку и
/// советом; пусто — сказать нечего.
String ownAccessText(Object? input) {
  final kinds = findOwnAccess(input);
  if (kinds.isEmpty) return '';
  return [
    if (kinds.contains(OwnAccess.remoteLogin))
      getLocalText.s(
          "This server lets others log in to this device remotely, over SSH."),
    if (kinds.contains(OwnAccess.runsProgram))
      getLocalText
          .s("This server runs a program on this device when it connects."),
    if (kinds.contains(OwnAccess.ownFolder))
      getLocalText.s(
          "This server writes files into a folder of its choice on this device."),
    getLocalText.s("Add it only if you trust who sent it."),
  ].join('\n\n');
}

/// Вопрос перед добавлением сервера, пришедшего текстом. `true` — добавлять:
/// согласились либо спрашивать не о чем.
Future<bool> confirmOwnAccess(BuildContext context, Object? input) async {
  final text = ownAccessText(input);
  if (text.isEmpty) return true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(getLocalText.s("Add this server?")),
      content: Text(text),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(getLocalText.s("Cancel"))),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(getLocalText.s("Add"))),
      ],
    ),
  );
  return ok == true;
}
