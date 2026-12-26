import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/ai_chat/batch_runner.dart';
import '../../services/ai_chat/chat_controller.dart';
import '../../services/ai_chat/step_answer.dart';
import '../../services/l10n/locale_controller.dart';
import 'ai_chat_text.dart';

/// Раскрытый вызов: что ушло приложению и что оно ответило — в том виде, в
/// каком это получил помощник: вместо ключа имя его хозяина.
class AiStepDetails extends StatefulWidget {
  const AiStepDetails({
    super.key,
    required this.entry,
    required this.index,
    required this.chat,
    this.path = true,
  });

  final AiRunEntry entry;
  final int index;
  final AiChatController chat;

  /// Метод и путь; на карточке изменений они уже видны.
  final bool path;

  /// Есть ли что раскрывать.
  static bool any(AiRunEntry e, int i) =>
      e.calls[i].body != null ||
      e.results[i] != null ||
      e.state != AiCardState.waiting;

  @override
  State<AiStepDetails> createState() => _AiStepDetailsState();
}

class _AiStepDetailsState extends State<AiStepDetails> {
  AiCallResult? _for;
  Future<AiAnswerText?>? _answer;

  AiCallResult? get _result => widget.entry.results[widget.index];

  String _present(String s) =>
      widget.chat.withoutOwnKey(aiPresent(widget.entry.labels, s));

  Future<AiAnswerText?> _load() async {
    final full = await widget.chat.stepAnswer(widget.entry, widget.index);
    return full == null ? null : aiAnswerHead(full);
  }

  Future<void> _copy() async {
    final messenger = ScaffoldMessenger.of(context);
    final full = await widget.chat.stepAnswer(widget.entry, widget.index);
    if (full == null) return;
    await Clipboard.setData(ClipboardData(text: _present(full)));
    messenger
        .showSnackBar(SnackBar(content: Text(getLocalText.s("Copied"))));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gray = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final mono = gray?.copyWith(fontFamily: 'monospace');
    final c = widget.entry.calls[widget.index];
    final r = _result;
    final answered = r != null && !r.skipped;
    if (answered && !identical(_for, r)) {
      _for = r;
      _answer = _load();
    }
    Widget head(String s) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 2),
        child: Text(s, style: theme.textTheme.labelMedium));
    Widget note(String s) =>
        Padding(padding: const EdgeInsets.only(top: 6), child: Text(s, style: gray));
    final body = c.body;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (widget.path) SelectableText('${c.method} ${_present(c.api)}', style: gray),
      if (body != null) ...[
        head(getLocalText.s("Request body")),
        SelectableText(_present(aiAnswerFull(body)), style: mono),
      ],
      if (answered)
        FutureBuilder<AiAnswerText?>(
          future: _answer,
          builder: (context, s) {
            if (s.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.only(top: 8),
                child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)),
              );
            }
            final a = s.data;
            if (a == null) {
              return note(getLocalText.s("The answer was not saved."));
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              head('${getLocalText.s("Answer")} · ${r.disable?.status ?? r.status}'),
              SelectableText(_present(a.head), style: mono),
              AiNewKeyButtons(_present(a.head)),
              if (a.cut)
                note(getLocalText.s("Lines shown: %1\$s of %2\$s", a.shown, a.lines)),
              TextButton.icon(
                onPressed: _copy,
                icon: const Icon(Icons.copy_outlined, size: 18),
                label: Text(a.cut
                    ? getLocalText.s("Copy all")
                    : getLocalText.s("Copy")),
              ),
            ]);
          },
        )
      else if (r != null)
        note(getLocalText.s("Not run: the step before it failed."))
      else if (widget.entry.state == AiCardState.running)
        note(getLocalText.s("No answer yet."))
      else if (widget.entry.state != AiCardState.waiting)
        note(getLocalText.s("Not run.")),
    ]);
  }
}
