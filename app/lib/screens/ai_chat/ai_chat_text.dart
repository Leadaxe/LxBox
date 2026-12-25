import 'package:flutter/material.dart';

import '../../services/ai_chat/chat_controller.dart';
import '../../services/ai_chat/secret_labels.dart';
import '../../services/format_utils.dart' show formatDayMonthTime, formatTimeHm;
import '../../services/l10n/locale_controller.dart';

/// Имя ключа для человека: чей он.
String aiSecretName(AiSecret s) => switch (s.origin) {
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

/// Текст с метками → текст для экрана.
String aiPresent(AiSecretLabels labels, String text) => labels.present(
    text,
    (s) => s.keyNo > 0
        ? '[${aiSecretName(s)}]'
        : getLocalText.s("[key: %s]", aiSecretName(s)));

final _inlineRe = RegExp(r'\*\*(.+?)\*\*|`([^`\n]+)`');

final _tableRow = RegExp(r'^\s*\|(.*)\|\s*$');
final _tableRule = RegExp(r'^\s*\|?(\s*:?-{3,}:?\s*\|)+\s*:?-*:?\s*$');

/// Лёгкий Markdown ответа: жирный, код, заголовки, списки; таблица —
/// строками.
class AiChatText extends StatelessWidget {
  const AiChatText(this.text, {super.key});

  final String text;

  static const _mono = TextStyle(fontFamily: 'monospace', fontSize: 13);

  static List<InlineSpan> _inline(String line) {
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in _inlineRe.allMatches(line)) {
      if (m.start > at) out.add(TextSpan(text: line.substring(at, m.start)));
      out.add(m[1] != null
          // Внутри жирного бывает код.
          ? TextSpan(
              children: _inline(m[1]!),
              style: const TextStyle(fontWeight: FontWeight.w600))
          : TextSpan(text: m[2], style: _mono));
      at = m.end;
    }
    if (at < line.length) out.add(TextSpan(text: line.substring(at)));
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
    return SelectableText.rich(
      TextSpan(children: spans),
      style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 15, height: 1.45),
    );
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
