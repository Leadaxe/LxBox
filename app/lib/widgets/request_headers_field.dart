import 'package:flutter/material.dart';

import '../services/diagnostics/diagnostic_check.dart';
import '../services/l10n/locale_controller.dart';

/// §774 — поле заголовков запроса URL check, как у лаунчера: свёрнутая строка
/// «Headers (N)», по нажатию — многострочное поле, строка «Имя: значение».
///
/// Текстом владеет вызывающий ([controller]): выбор готовой записи ставит её
/// заголовки, свой адрес их не сбрасывает. Правки живут до ухода с экрана.
class RequestHeadersField extends StatefulWidget {
  const RequestHeadersField({
    super.key,
    required this.controller,
    this.enabled = true,
    this.onChanged,
    this.padding = EdgeInsets.zero,
    this.initiallyOpen = false,
  });

  final TextEditingController controller;
  final bool enabled;
  final VoidCallback? onChanged;
  final EdgeInsetsGeometry padding;

  /// Поле раскрыто сразу (окно «Заголовки» проверки адреса).
  final bool initiallyOpen;

  /// Текст ошибки для строки без «Имя:»; `null` — поле разбирается.
  static String? errorFor(String text) => parseRequestHeaders(text) == null
      ? getLocalText.s("Each header line is Name: value.")
      : null;

  @override
  State<RequestHeadersField> createState() => _RequestHeadersFieldState();
}

class _RequestHeadersFieldState extends State<RequestHeadersField> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final text = widget.controller.text;
    final count = parseRequestHeaders(text)?.length ?? 0;
    final error = RequestHeadersField.errorFor(text);
    return Padding(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('request-headers-toggle'),
              onPressed: () => setState(() => _open = !_open),
              icon: Icon(_open ? Icons.expand_less : Icons.expand_more),
              label: Text(getLocalText.s("Headers (%d)", count)),
            ),
          ),
          if (_open)
            TextField(
              key: const ValueKey('request-headers'),
              controller: widget.controller,
              enabled: widget.enabled,
              minLines: 3,
              maxLines: 8,
              keyboardType: TextInputType.multiline,
              autocorrect: false,
              onChanged: (_) {
                setState(() {});
                widget.onChanged?.call();
              },
              decoration: InputDecoration(
                hintText: 'Origin: https://example.com', // l10n-exempt: sample header
                errorText: error,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            )
          else if (error != null)
            Text(
              error,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }
}
