import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/ai_chat/chat_controller.dart';
import '../../services/ai_chat/secret_labels.dart';
import '../../services/format_utils.dart' show formatDayMonthTime, formatTimeHm;
import '../../services/l10n/locale_controller.dart';

/// Имя ключа для человека: чей он.
String aiSecretName(AiSecret s) => switch (s.origin) {
      _ when s.created => getLocalText.s("new, made in this chat"),
      AiSecretOrigin.named when s.keyNo > 0 =>
        getLocalText.s("%1\$s, key %2\$s", s.ownerName, s.keyNo),
      AiSecretOrigin.named => s.ownerName,
      AiSecretOrigin.warp => 'WARP',
      AiSecretOrigin.debugApi => 'Debug API',
      AiSecretOrigin.localProxy => getLocalText.s("local proxy"),
      AiSecretOrigin.message ||
      AiSecretOrigin.link =>
        getLocalText.s("from your message"),
      AiSecretOrigin.wifi => s.value,
      AiSecretOrigin.other => getLocalText.s("saved in the app"),
    };

/// Прерванные чтения пошли дальше.
String aiResumedText() => getLocalText
    .s("Reading was interrupted when the app closed. It goes on now.");

/// Строка «VPN включило приложение».
String aiVpnBackText(AiVpnBackEntry e) => e.error == null
    ? getLocalText.s("The changes stopped on an error. The app turned the VPN back on.")
    : getLocalText.s("The VPN did not turn back on: %s", e.error!);

/// Созданные ключи, показанные на экране целиком: по ним [AiNewKeyButtons]
/// находит в готовом тексте, что копировать. Живут только в памяти.
final _newKeys = <String>{};

/// Текст с метками → текст для экрана. Созданный ключ виден целиком, в копии
/// всего разговора ([newKeys] `false`) — именем.
String aiPresent(AiSecretLabels labels, String text, {bool newKeys = true}) {
  if (newKeys) _newKeys.addAll(labels.createdIn(text));
  return labels.present(
      text,
      (s) => s.keyNo > 0 && !s.created
          ? '[${aiSecretName(s)}]'
          : getLocalText.s("[key: %s]", aiSecretName(s)),
      created: newKeys);
}

/// Кнопка «Копировать ключ» на каждый созданный ключ в [text].
class AiNewKeyButtons extends StatelessWidget {
  const AiNewKeyButtons(this.text, {super.key});

  final String text;

  static List<String> keysIn(String text) => [
        for (final k in _newKeys)
          if (text.contains(k)) k,
      ];

  @override
  Widget build(BuildContext context) {
    final keys = keysIn(text);
    if (keys.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 8, children: [
      for (final k in keys)
        TextButton.icon(
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            await Clipboard.setData(ClipboardData(text: k));
            messenger.showSnackBar(
                SnackBar(content: Text(getLocalText.s("Copied"))));
          },
          icon: const Icon(Icons.copy_outlined, size: 18),
          label: Text(keys.length == 1
              ? getLocalText.s("Copy key")
              : '${getLocalText.s("Copy key")} ${k.substring(0, 6)}…'),
        ),
    ]);
  }
}

final _inlineRe = RegExp(r'\*\*(.+?)\*\*|`([^`\n]+)`');

final _tableRow = RegExp(r'^\s*\|(.*)\|\s*$');
final _tableRule = RegExp(r'^\s*\|?(\s*:?-{3,}:?\s*\|)+\s*:?-*:?\s*$');

/// Лёгкий Markdown ответа: жирный, код, заголовки, списки; таблица —
/// строками.
class AiChatText extends StatelessWidget {
  const AiChatText(this.text, {super.key});

  final String text;

  static const _mono = TextStyle(fontFamily: 'monospace', fontSize: 13);

  /// Созданный ключ — моноширинным, чтобы его было легко сверить.
  static List<InlineSpan> _plain(String text) {
    final keys = AiNewKeyButtons.keysIn(text);
    if (keys.isEmpty) return [TextSpan(text: text)];
    final out = <InlineSpan>[];
    text.splitMapJoin(RegExp(keys.map(RegExp.escape).join('|')), onMatch: (m) {
      out.add(TextSpan(text: m[0], style: _mono));
      return '';
    }, onNonMatch: (s) {
      if (s.isNotEmpty) out.add(TextSpan(text: s));
      return '';
    });
    return out;
  }

  static List<InlineSpan> _inline(String line) {
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in _inlineRe.allMatches(line)) {
      if (m.start > at) out.addAll(_plain(line.substring(at, m.start)));
      out.add(m[1] != null
          // Внутри жирного бывает код.
          ? TextSpan(
              children: _inline(m[1]!),
              style: const TextStyle(fontWeight: FontWeight.w600))
          : TextSpan(text: m[2], style: _mono));
      at = m.end;
    }
    if (at < line.length) out.addAll(_plain(line.substring(at)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var code = false;
    for (final raw in text.split('\n')) {
      if (raw.trimLeft().startsWith('```')) {
        code = !code;
        continue;
      }
      if (spans.isNotEmpty) spans.add(const TextSpan(text: '\n'));
      if (code) {
        spans.add(TextSpan(text: raw, style: _mono));
        continue;
      }
      if (_tableRule.hasMatch(raw)) {
        spans.removeLast();
        continue;
      }
      final row = _tableRow.firstMatch(raw);
      if (row != null) {
        // Таблица на узком экране нечитаема: строка — ячейки через точку.
        final cells = [
          for (final c in row[1]!.split('|'))
            if (c.trim().isNotEmpty) c.trim(),
        ];
        spans.addAll(_inline(cells.join('  ·  ')));
        continue;
      }
      final head = RegExp(r'^#{1,4}\s+(.*)$').firstMatch(raw);
      if (head != null) {
        spans.add(TextSpan(
            children: _inline(head[1]!),
            style: const TextStyle(fontWeight: FontWeight.w600)));
        continue;
      }
      spans.addAll(_inline(
          raw.replaceFirstMapped(RegExp(r'^(\s*)[-*]\s+'), (m) => '${m[1]}•  ')));
    }
    final body = SelectableText.rich(
      TextSpan(children: spans),
      style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 15, height: 1.45),
    );
    if (AiNewKeyButtons.keysIn(text).isEmpty) return body;
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [body, AiNewKeyButtons(text)]);
  }
}

/// «Повторить можно …» — по сроку, который назвал поставщик модели.
String aiRetryText(DateTime at) {
  final now = DateTime.now();
  final left = at.difference(now).inSeconds + 1;
  if (left <= 1) return getLocalText.s("You can try again now.");
  if (left <= 120) return getLocalText.s("You can try again in %d s.", left);
  return getLocalText.s("You can try again at %s.",
      at.day == now.day ? formatTimeHm(at) : formatDayMonthTime(at));
}
