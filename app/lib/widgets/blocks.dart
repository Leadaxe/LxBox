import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';

/// Общие блоки экранов: настройки, списки и инструменты выглядят одинаково.
///
/// Правила: заголовок [BlockTitle] серый и стоит над блоком; блок из одной
/// строки название не повторяет; переключатель, флажок и отметка — справа;
/// значение видно справа от названия; пояснение занимает две строки, дальше
/// «more» раскрывает его на месте; сплошная кнопка [BlockMainButton] на
/// экране одна. Высота строк — наименьшая, а не точная: строка растёт с
/// размером шрифта телефона.

const double _kGutter = 10;
const double _kRadius = 20;
const double _kMinTouch = 48;

/// Цвет слова-состояния. Состояние всегда называется словом, цвет — добавка.
enum BlockTone { ok, warning, error }

Color blockToneColor(BuildContext context, BlockTone tone) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (tone) {
    BlockTone.ok => dark ? const Color(0xFF6ADB93) : const Color(0xFF1A7338),
    BlockTone.warning =>
      dark ? const Color(0xFFFFBE6B) : const Color(0xFF7D4B00),
    BlockTone.error => Theme.of(context).colorScheme.error,
  };
}

/// Заголовок над блоком; [trailing] — кнопки раздела справа.
class BlockTitle extends StatelessWidget {
  const BlockTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final title = Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(24, trailing == null ? 18 : 6, _kGutter, 8),
      child: trailing == null
          ? title
          : Row(children: [Expanded(child: title), trailing!]),
    );
  }
}

/// Черта между строками блока.
class BlockDivider extends StatelessWidget {
  const BlockDivider({super.key});

  @override
  Widget build(BuildContext context) => Divider(
      height: 1,
      thickness: 1,
      indent: 14,
      endIndent: 14,
      color:
          Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.6));
}

/// Полоса вкладок: выбранная — плашкой. Края тают: вкладка, срезанная краем
/// экрана, растворяется — видно, что полоса прокручивается.
class BlockTabBar extends StatelessWidget implements PreferredSizeWidget {
  const BlockTabBar({super.key, required this.tabs, this.controller});

  final List<Widget> tabs;

  /// `null` — берётся `DefaultTabController`.
  final TabController? controller;

  static const double _left = 10;
  static const double _right = 24;

  @override
  Size get preferredSize => const Size.fromHeight(kTextTabBarHeight + 2);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => LinearGradient(
        colors: const [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [
          0,
          (_left / rect.width).clamp(0.0, 0.5),
          1 - (_right / rect.width).clamp(0.0, 0.5),
          1,
        ],
      ).createShader(rect),
      child: TabBar(
        controller: controller,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        padding: const EdgeInsets.only(left: _left, right: _right),
        labelPadding: const EdgeInsets.symmetric(horizontal: 14),
        dividerHeight: 0,
        indicatorSize: TabBarIndicatorSize.tab,
        indicatorPadding: const EdgeInsets.symmetric(vertical: 5),
        indicator: BoxDecoration(
          color: cs.primaryContainer,
          borderRadius: BorderRadius.circular(_kRadius),
        ),
        splashBorderRadius: BorderRadius.circular(_kRadius),
        labelColor: cs.onPrimaryContainer,
        unselectedLabelColor: cs.onSurfaceVariant,
        tabs: tabs,
      ),
    );
  }
}

/// Пояснение к разделу под заголовком.
class BlockNote extends StatelessWidget {
  const BlockNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
        child: BlockHint(text),
      );
}

/// Блок: строки на общем фоне с тонкими чертами между ними.
class Block extends StatelessWidget {
  const Block({
    super.key,
    required this.children,
    this.margin = const EdgeInsets.symmetric(horizontal: _kGutter),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: margin,
      child: Material(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(_kRadius),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, child) in children.indexed) ...[
              if (i > 0) const BlockDivider(),
              child,
            ],
          ],
        ),
      ),
    );
  }
}

/// Пояснение в две строки. Не поместилось — в конце «more», нажатие
/// раскрывает текст на месте, повторное сворачивает. TalkBack читает текст
/// целиком в любом виде.
class BlockHint extends StatefulWidget {
  const BlockHint(this.text, {super.key, this.maxLines = 2});

  final String text;
  final int maxLines;

  @override
  State<BlockHint> createState() => _BlockHintState();
}

class _BlockHintState extends State<BlockHint> {
  bool _open = false;

  @override
  void didUpdateWidget(BlockHint old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _open = false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = (Theme.of(context).textTheme.bodySmall ?? const TextStyle())
        .copyWith(fontSize: 13.5, height: 1.35, color: cs.onSurfaceVariant);
    final more = TextSpan(
      text: getLocalText.s("more"),
      style: TextStyle(color: cs.primary, fontWeight: FontWeight.w500),
    );
    return LayoutBuilder(builder: (context, box) {
      final merged = DefaultTextStyle.of(context).style.merge(style);
      final scaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);

      bool fits(InlineSpan span) {
        final painter = TextPainter(
          text: TextSpan(style: merged, children: [span]),
          textDirection: direction,
          textScaler: scaler,
          maxLines: widget.maxLines,
        )..layout(maxWidth: box.maxWidth);
        final ok = !painter.didExceedMaxLines;
        painter.dispose();
        return ok;
      }

      if (fits(TextSpan(text: widget.text))) {
        return Text(widget.text, style: style);
      }
      final InlineSpan shown;
      if (_open) {
        shown = TextSpan(text: widget.text);
      } else {
        // Наибольшая часть текста, после которой ещё помещается «… more».
        final chars = widget.text.characters;
        InlineSpan cut(int n) => TextSpan(children: [
              TextSpan(text: '${chars.take(n).string.trimRight()}… '),
              more,
            ]);
        var low = 0;
        var high = chars.length;
        while (low < high) {
          final mid = (low + high + 1) ~/ 2;
          if (fits(cut(mid))) {
            low = mid;
          } else {
            high = mid - 1;
          }
        }
        shown = cut(low);
      }
      return Semantics(
        // Отдельный элемент для TalkBack: иначе текст сливается с названием
        // строки, а раскрыть его нельзя отдельно от самой строки.
        container: true,
        button: true,
        expanded: _open,
        label: widget.text,
        excludeSemantics: true,
        onTap: () => setState(() => _open = !_open),
        child: InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Text.rich(shown, style: style),
        ),
      );
    });
  }
}

/// Строка блока: название, пояснение, что-то справа.
///
/// [subtitle] — обычное пояснение ([BlockHint]); [details] — своя вторая
/// строка (состояние цветом, несколько частей).
class BlockRow extends StatelessWidget {
  const BlockRow({
    super.key,
    required this.title,
    this.subtitle,
    this.details,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.enabled = true,
    this.titleColor,
  }) : assert(subtitle == null || details == null);

  final String title;
  final String? subtitle;
  final Widget? details;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool enabled;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final second = details ??
        (subtitle == null || subtitle!.isEmpty ? null : BlockHint(subtitle!));
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 10)],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                      height: 1.25,
                      letterSpacing: 0,
                      color: titleColor,
                    ),
                  ),
                  if (second != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: DefaultTextStyle.merge(
                        style: TextStyle(
                            fontSize: 13.5,
                            height: 1.35,
                            color: theme.colorScheme.onSurfaceVariant),
                        child: second,
                      ),
                    ),
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          ],
        ),
      ),
    );
    final body = enabled ? row : Opacity(opacity: 0.5, child: row);
    if (onTap == null && onLongPress == null) return body;
    return InkWell(
      onTap: enabled ? onTap : null,
      onLongPress: enabled ? onLongPress : null,
      child: body,
    );
  }
}

/// Строка с переключателем. Нажатие на строку переключает так же.
class BlockSwitchRow extends StatelessWidget {
  const BlockSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;

  /// `null` — переключить нельзя; причину называет [subtitle].
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => BlockRow(
        title: title,
        subtitle: subtitle,
        titleColor: onChanged == null
            ? Theme.of(context).colorScheme.onSurfaceVariant
            : null,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        trailing: Semantics(
          label: title,
          child: Switch(value: value, onChanged: onChanged),
        ),
      );
}

/// Строка с выбранным значением справа; нажатие открывает выбор или поле.
class BlockValueRow extends StatelessWidget {
  const BlockValueRow({
    super.key,
    required this.title,
    required this.value,
    this.subtitle,
    this.onTap,
    this.enabled = true,
  });

  final String title;
  final String value;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Text(
                    title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                        height: 1.25,
                        letterSpacing: 0),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  flex: 2,
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                  ),
                ),
                if (onTap != null)
                  Icon(Icons.chevron_right, size: 20, color: muted),
              ],
            ),
            if (subtitle != null && subtitle!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 1, right: 20),
                child: BlockHint(subtitle!),
              ),
          ],
        ),
      ),
    );
    final body = enabled ? row : Opacity(opacity: 0.5, child: row);
    return onTap == null
        ? body
        : InkWell(onTap: enabled ? onTap : null, child: body);
  }
}

/// Один вариант из списка; выбранный отмечен справа.
class BlockPickRow extends StatelessWidget {
  const BlockPickRow({
    super.key,
    required this.title,
    this.subtitle,
    this.titleColor,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final Color? titleColor;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: BlockRow(
          title: title,
          subtitle: subtitle,
          titleColor: titleColor,
          onTap: onTap,
          trailing: SizedBox(
            width: 24,
            child: selected
                ? Icon(Icons.check_circle_outline,
                    color: Theme.of(context).colorScheme.primary)
                : null,
          ),
        ),
      );
}

/// Окно выбора одного значения: строки с отметкой справа.
/// [danger] — варианты цветом ошибки (block).
Future<T?> pickBlockValue<T>(
  BuildContext context, {
  required String title,
  required List<(T, String)> options,
  required T selected,
  Set<T> danger = const {},
}) =>
    showDialog<T>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: [
          for (final (value, label) in options)
            BlockPickRow(
              title: label,
              titleColor: danger.contains(value)
                  ? Theme.of(ctx).colorScheme.error
                  : null,
              selected: value == selected,
              onTap: () => Navigator.of(ctx).pop(value),
            ),
        ],
      ),
    );

/// Строка с числом: поле и сброс к умолчанию. Значение фиксируется по Enter и
/// по потере фокуса; пустое поле = умолчание (`onChanged(null)`), выход за
/// диапазон приводится к границе.
class BlockNumberRow extends StatefulWidget {
  const BlockNumberRow({
    super.key,
    required this.title,
    this.subtitle,
    this.details,
    required this.enabled,
    required this.value,
    required this.defaultValue,
    required this.min,
    this.max,
    this.fieldWidth = 64,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final Widget? details;
  final bool enabled;
  final int value;
  final int defaultValue;
  final int min;

  /// `null` — верхней границы нет.
  final int? max;
  final double fieldWidth;
  final ValueChanged<int?> onChanged;

  @override
  State<BlockNumberRow> createState() => _BlockNumberRowState();
}

class _BlockNumberRowState extends State<BlockNumberRow> {
  late final _ctl = TextEditingController(text: '${widget.value}');
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit(_ctl.text);
    });
  }

  @override
  void didUpdateWidget(BlockNumberRow old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !_focus.hasFocus) {
      _ctl.text = '${widget.value}';
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _ctl.dispose();
    super.dispose();
  }

  void _reset() {
    _ctl.text = '${widget.defaultValue}';
    widget.onChanged(null);
  }

  void _commit(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return _reset();
    final parsed = int.tryParse(text);
    if (parsed == null) {
      _ctl.text = '${widget.value}';
      return;
    }
    final max = widget.max;
    final fixed = parsed < widget.min
        ? widget.min
        : (max != null && parsed > max ? max : parsed);
    _ctl.text = '$fixed';
    if (fixed != widget.value) widget.onChanged(fixed);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return BlockRow(
      title: widget.title,
      subtitle: widget.subtitle,
      details: widget.details,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: getLocalText.s("Reset to default"),
            icon: const Icon(Icons.restart_alt),
            onPressed: widget.enabled && widget.value != widget.defaultValue
                ? _reset
                : null,
          ),
          SizedBox(
            // Число не режется и при крупном шрифте телефона.
            width: MediaQuery.textScalerOf(context)
                .scale(widget.fieldWidth)
                .clamp(widget.fieldWidth, widget.fieldWidth * 1.6),
            child: Semantics(
              label: widget.title,
              child: TextField(
                controller: _ctl,
                focusNode: _focus,
                enabled: widget.enabled,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: cs.surfaceContainerHighest,
                  constraints: const BoxConstraints(minHeight: _kMinTouch),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 6, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
                onSubmitted: _commit,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Ручка перестановки слева от строки списка (`ReorderableListView` с
/// `buildDefaultDragHandles: false`).
class BlockGrip extends StatelessWidget {
  const BlockGrip({super.key, required this.index});

  final int index;

  /// Ширина ручки: строка, которую двигать нельзя, получает такой же отступ.
  static const double width = 40;

  @override
  Widget build(BuildContext context) => ReorderableDragStartListener(
        index: index,
        child: SizedBox(
          width: width,
          height: _kMinTouch,
          child: Icon(Icons.drag_indicator,
              size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
}

/// Строка-переход: значок вида, название, что внутри, стрелка.
class BlockLinkRow extends StatelessWidget {
  const BlockLinkRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return BlockRow(
      title: title,
      subtitle: subtitle,
      onTap: onTap,
      leading: icon == null ? null : Icon(icon, size: 22, color: muted),
      trailing: Icon(Icons.chevron_right, size: 20, color: muted),
    );
  }
}

/// Главная кнопка экрана — одна на экран.
class BlockMainButton extends StatelessWidget {
  const BlockMainButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(_kGutter, 12, _kGutter, 0),
        child: FilledButton(
          style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(_kMinTouch + 2)),
          onPressed: onPressed,
          child: Text(label, textAlign: TextAlign.center),
        ),
      );
}

/// Кнопка «добавить» под списком.
class BlockAddButton extends StatelessWidget {
  const BlockAddButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(_kGutter, 10, _kGutter, 0),
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(_kMinTouch + 2),
          backgroundColor: cs.surfaceContainerHighest,
          foregroundColor: cs.onSurface,
        ),
        onPressed: onPressed,
        icon: const Icon(Icons.add, size: 20),
        label: Text(label, textAlign: TextAlign.center),
      ),
    );
  }
}
