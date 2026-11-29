import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/diagnostics/http_reply.dart';
import '../services/l10n/locale_controller.dart';

/// §769 — ответ сервера как есть: `<статус> · <N>ms` с кнопкой копирования,
/// Content-Type или заголовки, тело в рамке. Общий для карточки узла
/// (заголовков нет — ядро их не отдаёт) и вкладки URL Check.
/// Заголовки по умолчанию свёрнуты в строку «Headers (N)», раскрываются тапом.
class HttpReplyView extends StatefulWidget {
  const HttpReplyView({super.key, required this.reply});

  final HttpReply reply;

  @override
  State<HttpReplyView> createState() => _HttpReplyViewState();
}

class _HttpReplyViewState extends State<HttpReplyView> {
  bool _headersOpen = false;

  HttpReply get reply => widget.reply;

  String _copyText() {
    final headers = reply.headers;
    if (headers == null) return reply.body;
    return [
      '${reply.status}',
      for (final (k, v) in headers) '$k: $v',
      '',
      reply.body,
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    const mono = TextStyle(fontSize: 12, fontFamily: 'monospace');
    if (!reply.ok) {
      return Text(
        reply.error,
        style: theme.textTheme.bodyMedium
            ?.copyWith(color: theme.colorScheme.error),
      );
    }
    final headers = reply.headers;
    final ok2xx = reply.status >= 200 && reply.status < 300;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                // Не-2xx — результат, а не сбой: статус ровно так же, как 200.
                // l10n-exempt: HTTP-код + число мс, слов нет
                '${reply.status} · ${reply.elapsedMs}ms',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: ok2xx
                      ? theme.colorScheme.primary
                      : theme.colorScheme.tertiary,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.copy, size: 18),
              tooltip: getLocalText.s("Copy"),
              visualDensity: VisualDensity.compact,
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _copyText()));
                ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(getLocalText.s("Copied"))));
              },
            ),
          ],
        ),
        if (headers == null && reply.contentType.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            // l10n-exempt: имя HTTP-заголовка
            child: SelectableText('Content-Type: ${reply.contentType}',
                style: mono),
          ),
        if (headers != null && headers.isNotEmpty) ...[
          InkWell(
            key: const ValueKey('reply-headers-toggle'),
            onTap: () => setState(() => _headersOpen = !_headersOpen),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      getLocalText.s("Headers (%s)", '${headers.length}'),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  Icon(
                    _headersOpen ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_headersOpen)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: SelectableText(
                [for (final (k, v) in headers) '$k: $v'].join('\n'),
                key: const ValueKey('reply-headers'),
                style: mono,
              ),
            )
          else
            const SizedBox(height: 8),
        ],
        if (reply.binary)
          Text(
            getLocalText.s(
                "Binary body, %s bytes — not shown.", '${reply.bodyBytes}'),
            key: const ValueKey('reply-binary'),
            style: muted,
          )
        else
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: theme.dividerColor),
              borderRadius: BorderRadius.circular(4),
            ),
            child: SelectableText(
              reply.body.isEmpty
                  ? getLocalText.s("(empty response)")
                  : reply.body,
              key: const ValueKey('reply-body'),
              style: mono,
            ),
          ),
        if (reply.truncated)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              getLocalText.s("Response was longer and got cut off."),
              style: muted,
            ),
          ),
      ],
    );
  }
}
