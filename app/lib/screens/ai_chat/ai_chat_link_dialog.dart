import 'package:flutter/material.dart';

import '../../services/l10n/locale_controller.dart';

/// Ответ о ссылках сообщения: отправить или вырезать; `always` — больше не
/// спрашивать.
typedef AiLinkAnswer = ({bool send, bool always});

/// «В вашем сообщении есть ссылка». `null` — передумал отправлять.
Future<AiLinkAnswer?> askAboutLinks(BuildContext context, List<String> links) {
  var always = false;
  final many = links.length > 1;
  return showDialog<AiLinkAnswer>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(many
            ? getLocalText.s("Your message has links")
            : getLocalText.s("Your message has a link")),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final l in links.take(3))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(l,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                ),
              if (links.length > 3) const Text('…'),
              const SizedBox(height: 6),
              CheckboxListTile(
                value: always,
                onChanged: (v) => setState(() => always = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: Text(getLocalText.s("Always trust")),
              ),
            ],
          ),
        ),
        actions: [
          // «Всегда» относится к отправке.
          TextButton(
            onPressed: always
                ? null
                : () => Navigator.pop(ctx, (send: false, always: false)),
            child: Text(getLocalText.s("Cut out")),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, (send: true, always: always)),
            child: Text(many
                ? getLocalText.s("Send with them")
                : getLocalText.s("Send with it")),
          ),
        ],
      ),
    ),
  );
}
