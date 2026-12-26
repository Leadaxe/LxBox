import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/diagnostics/connection_test.dart';
import '../../services/format_utils.dart' show keepUnits;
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
  Widget build(BuildContext context) => Text(keepUnits(text),
      style: TextStyle(
          color: blockToneColor(context, tone), fontWeight: FontWeight.w600));
}

/// Этап проверки: название, главное о нём, время или «Сбой» и стрелка. Главное,
/// которому рядом со временем тесно, занимает всю ширину под ними: адрес и имя
/// сайта не рвутся.
class ToolStepRow extends StatelessWidget {
  const ToolStepRow({
    super.key,
    required this.title,
    this.about,
    this.state,
    required this.open,
    required this.onTap,
  });

  final String title;
  final String? about;

  /// Слово и его цвет; `null` — ещё идёт.
  final ({String text, BlockTone? tone})? state;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        double widthOf(String text, TextStyle style) {
          final p = TextPainter(
            text: TextSpan(
                text: text, style: DefaultTextStyle.of(context).style.merge(style)),
            textScaler: MediaQuery.textScalerOf(context),
            textDirection: Directionality.of(context),
          )..layout();
          final w = p.width;
          p.dispose();
          return w.ceilToDouble();
        }

        final about = this.about ?? '';
        final word = state?.text ?? '';
        // Поля строки 28, промежуток 12, стрелка 20.
        final room = box.maxWidth -
            60 -
            (state == null
                ? 18
                : widthOf(word, const TextStyle(fontWeight: FontWeight.w600)));
        final under =
            about.isNotEmpty && widthOf(about, const TextStyle(fontSize: 13.5)) > room;
        final row = BlockRow(
          title: title,
          subtitle: under ? null : about,
          onTap: under ? null : onTap,
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (state case (:final text, :final tone)?) ...[
              if (tone != null) ToneText(text, tone),
            ] else
              const ToolSpinner(),
            Icon(open ? Icons.expand_less : Icons.expand_more, size: 20),
          ]),
        );
        if (!under) return row;
        return InkWell(
          onTap: onTap,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            row,
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 9),
              child: BlockHint(about, maxLines: 4),
            ),
          ]),
        );
      });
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
            child: Text(keepUnits(text),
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

/// Факт до нажатия: при включённом VPN инструмент спрашивает и сеть телефона.
class PastVpnNote extends StatelessWidget {
  const PastVpnNote({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
        child: BlockHint(
            getLocalText.s(
                "The request goes past the VPN too: your operator will see the name of the site"),
            maxLines: 5),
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
