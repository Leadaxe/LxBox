import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/diagnostics/http_reply.dart';
import '../services/format_utils.dart';
import '../services/l10n/locale_controller.dart';

/// §769 — ответ сервера как есть: `<статус> · <N>ms` с кнопкой копирования,
/// заголовки (или Content-Type, если источник их не отдал), цепочка редиректов,
/// тело в рамке. Общий для карточки узла и вкладки URL Check.
/// Заголовки и редиректы по умолчанию свёрнуты в строки «Headers (N)» и
/// «Redirects (N)», раскрываются тапом.
class HttpReplyView extends StatefulWidget {
  const HttpReplyView({
    super.key,
    required this.reply,
    this.collapseBody = false,
  });

  final HttpReply reply;

  /// Тело свёрнуто в строку «Body · <объём>» (URL Check); в карточке узла
  /// тело развёрнуто.
  final bool collapseBody;

  @override
  State<HttpReplyView> createState() => _HttpReplyViewState();
}

class _HttpReplyViewState extends State<HttpReplyView> {
  bool _headersOpen = false;
  bool _redirectsOpen = false;
  bool _bodyOpen = false;

  HttpReply get reply => widget.reply;

  String _copyText() {
    final headers = reply.headers;
    if (headers == null && reply.redirects.isEmpty) return reply.body;
    return [
      for (final hop in reply.redirects) ...[
        '${hop.status} ${hop.link}',
        for (final (k, v) in hop.headers) '$k: $v',
        if (hop.headers.isEmpty) 'Location: ${hop.location}',
        '',
      ],
      '${reply.status}',
      for (final (k, v) in headers ?? const <(String, String)>[]) '$k: $v',
      '',
      reply.body,
    ].join('\n');
  }

  /// Свёрнутая строка «<заголовок> ▾», раскрывается тапом.
  Widget _toggleRow(
    ThemeData theme, {
    required Key key,
    required String label,
    required bool open,
    required VoidCallback onTap,
  }) =>
      InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
              Icon(
                open ? Icons.expand_less : Icons.expand_more,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      );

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
        if (reply.redirects.isNotEmpty) ...[
          _toggleRow(
            theme,
            key: const ValueKey('reply-redirects-toggle'),
            label: getLocalText.s(
                "Redirects (%s)", '${reply.redirects.length}'),
            open: _redirectsOpen,
            onTap: () => setState(() => _redirectsOpen = !_redirectsOpen),
          ),
          if (_redirectsOpen)
            Padding(
              key: const ValueKey('reply-redirects'),
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final hop in reply.redirects)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: SelectableText(
                        [
                          // l10n-exempt: HTTP-код, адреса и заголовки
                          '${hop.status} ${hop.link}',
                          '→ ${hop.location}',
                          for (final (k, v) in hop.headers) '  $k: $v',
                        ].join('\n'),
                        style: mono,
                      ),
                    ),
                ],
              ),
            )
          else
            const SizedBox(height: 4),
        ],
        if (headers != null && headers.isNotEmpty) ...[
          _toggleRow(
            theme,
            key: const ValueKey('reply-headers-toggle'),
            label: reply.status > 0
                // l10n-exempt: код ответа HTTP
                ? '${getLocalText.s("Headers (%s)", '${headers.length}')} · HTTP ${reply.status}'
                : getLocalText.s("Headers (%s)", '${headers.length}'),
            open: _headersOpen,
            onTap: () => setState(() => _headersOpen = !_headersOpen),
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
        if (reply.headersTruncated)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              getLocalText.s(
                  "Some headers did not fit into 16 KiB and are not shown."),
              key: const ValueKey('reply-headers-truncated'),
              style: muted,
            ),
          ),
        if (reply.binary)
          Text(
            getLocalText.s(
                "Binary body, %s bytes — not shown.", '${reply.bodyBytes}'),
            key: const ValueKey('reply-binary'),
            style: muted,
          )
        else if (widget.collapseBody && reply.body.isEmpty)
          Text(getLocalText.s("(empty response)"),
              key: const ValueKey('reply-body-empty'), style: muted)
        else ...[
          if (widget.collapseBody)
            _toggleRow(
              theme,
              key: const ValueKey('reply-body-toggle'),
              // l10n-exempt: объём тела
              label: '${getLocalText.s("Body")} · ${formatBytes(reply.bodyBytes, spaced: true)}',
              open: _bodyOpen,
              onTap: () => setState(() => _bodyOpen = !_bodyOpen),
            ),
          if (!widget.collapseBody || _bodyOpen) ...[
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
        ],
      ],
    );
  }
}
