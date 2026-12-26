import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/diagnostics/connection_test.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/settings_storage.dart';
import '../../widgets/blocks.dart';

/// Задача 822 — общие части экранов инструментов.

/// Поле адреса внутри блока: подпись, крестик, готовые значения.
class ToolField extends StatelessWidget {
  const ToolField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.error,
    this.suffix,
    this.onChanged,
    this.onSubmitted,
    this.keyboardType = TextInputType.url,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final String? error;

  /// Справа от крестика.
  final Widget? suffix;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;
  final TextInputType keyboardType;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: TextField(
          controller: controller,
          keyboardType: keyboardType,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.go,
          onChanged: onChanged,
          onSubmitted: (_) => onSubmitted?.call(),
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            errorText: error,
            errorMaxLines: 3,
            filled: true,
            // Не Outline: у него подпись встаёт на границу, а рамки здесь нет.
            border: UnderlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none),
            suffixIcon: ValueListenableBuilder(
              valueListenable: controller,
              builder: (context, v, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (v.text.isNotEmpty)
                    IconButton(
                      tooltip: getLocalText.s("Clear"),
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        controller.clear();
                        onChanged?.call('');
                      },
                    ),
                  ?suffix,
                ],
              ),
            ),
          ),
        ),
      );
}

/// Крутится справа в строке, пока идёт проверка.
class ToolSpinner extends StatelessWidget {
  const ToolSpinner({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(
      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
}

/// Слово-состояние цветом.
class ToneText extends StatelessWidget {
  const ToneText(this.text, this.tone, {super.key});

  final String text;
  final BlockTone tone;

  @override
  Widget build(BuildContext context) => Text(text,
      style: TextStyle(
          color: blockToneColor(context, tone), fontWeight: FontWeight.w600));
}

/// Заголовок-итог: цвет и слово.
class ToolVerdict extends StatelessWidget {
  const ToolVerdict(this.text, this.tone, {super.key, this.trailing});

  final String text;
  final BlockTone tone;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(24, trailing == null ? 18 : 6, 10, 8),
      child: Row(children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(text,
                style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: blockToneColor(context, tone))),
          ),
        ),
        ?trailing,
      ]),
    );
  }
}

Future<void> copyToolText(BuildContext context, String text) async {
  final messenger = ScaffoldMessenger.of(context);
  await Clipboard.setData(ClipboardData(text: text));
  messenger.showSnackBar(SnackBar(content: Text(getLocalText.s("Copied"))));
}

/// Кнопка «Копировать» справа в строке.
class CopyButton extends StatelessWidget {
  const CopyButton(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: getLocalText.s("Copy"),
        icon: const Icon(Icons.copy_outlined, size: 20),
        onPressed: () => copyToolText(context, text),
      );
}

/// Отказ или ошибка сайта словами; `null` — сайт открылся.
String? siteRefusalText(int httpStatus) => switch (siteReplyOf(httpStatus)) {
      SiteReply.refused => getLocalText.s("The site refused: %d", httpStatus),
      SiteReply.broken => getLocalText.s("Site error: %d", httpStatus),
      SiteReply.opens => null,
    };

/// Имена Направлений по тегу: на экране — как назвал человек.
Future<Map<String, String>> loadDirectionNames() async => {
      for (final d in await SettingsStorage.getDirections()) d.tag: d.displayLabel,
    };
