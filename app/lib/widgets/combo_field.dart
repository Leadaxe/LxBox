import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Строка списка [ComboField].
class ComboItem {
  const ComboItem(this.value, {this.title, this.note, this.selected = false});

  /// Заголовок группы.
  const ComboItem.header(Widget this.title)
      : value = null,
        note = null,
        selected = false;

  /// Что отдать при выборе; `null` — заголовок.
  final String? value;

  /// Вид строки; `null` — [value].
  final Widget? title;
  final String? note;
  final bool selected;
}

/// Ошибки полей [ComboField] экрана: Save смотрит сюда, всё ли записано.
class ComboErrors extends InheritedWidget {
  const ComboErrors({super.key, required this.errors, required super.child});

  /// Поле → почему вписанное в него не сохранено.
  final Map<Object, String> errors;

  @override
  bool updateShouldNotify(ComboErrors old) => old.errors != errors;
}

/// Поле со списком и своим вводом для экрана, где значение пишется сразу:
/// стрелка открывает список, в поле печатают. Вписанное отдаётся по
/// окончании ввода (Enter, уход с поля, скрытая клавиатура); негодное не
/// отдаётся, под полем причина.
class ComboField extends StatefulWidget {
  const ComboField({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.error,
    required this.onChanged,
    this.display,
    this.hint,
    this.helper,
    this.digits = false,
    this.enabled = true,
    this.onError,
    this.small = false,
  });

  final String label;
  final String value;
  final List<ComboItem> Function() items;

  /// Почему вписанное не годится; `null` — годится.
  final String? Function(String) error;

  /// Запись нового значения. После неё поле показывает [value]: не записалось
  /// — прежнее.
  final Future<void> Function(String) onChanged;

  /// Вид значения, пока поле не правят; `null` — сам текст.
  final Widget? display;
  final String? hint;
  final String? helper;
  final bool digits;
  final bool enabled;

  /// Ошибку показывает родитель: у узкого поля ей нет места.
  final ValueChanged<String?>? onError;

  /// Мелкий шрифт: узкий экран.
  final bool small;

  @override
  State<ComboField> createState() => _ComboFieldState();
}

class _ComboFieldState extends State<ComboField> with WidgetsBindingObserver {
  late final _text = TextEditingController(text: widget.value);
  final _focus = FocusNode();
  final _menu = MenuController();
  final _selected = GlobalKey();
  bool _editing = false;
  bool _keyboard = false;
  String? _error;
  Map<Object, String>? _errors;

  /// Скобки IPv6 люди вставляют вместе с адресом.
  String get _typed => _text.text.trim().replaceAll(RegExp(r'^\[|\]$'), '');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(() {
      if (!_focus.hasFocus && _editing) unawaited(_commit());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _errors =
        context.dependOnInheritedWidgetOfExactType<ComboErrors>()?.errors;
  }

  @override
  void didUpdateWidget(ComboField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !_focus.hasFocus) {
      _text.text = widget.value;
      // Значение сменили мимо поля (кубик): прежняя ошибка не о нём.
      if (_error != null) {
        WidgetsBinding.instance
            .addPostFrameCallback((_) => mounted ? _setError(null) : null);
      }
    }
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final shown = View.of(context).viewInsets.bottom > 0;
    if (_keyboard && !shown) _focus.unfocus();
    _keyboard = shown;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _errors?.remove(this);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _setError(String? e) {
    if (e == _error) return;
    setState(() => _error = e);
    e == null ? _errors?.remove(this) : _errors?[this] = e;
    widget.onError?.call(e);
  }

  Future<void> _commit() async {
    final to = _typed;
    final error = to == widget.value ? null : widget.error(to);
    _setError(error);
    if (error != null) return;
    _editing = false;
    await _send(to);
  }

  Future<void> _send(String to) async {
    if (to != widget.value) await widget.onChanged(to);
    if (!mounted || _focus.hasFocus) return;
    setState(() => _text.text = widget.value);
    _setError(null);
  }

  void _edit() {
    setState(() => _editing = true);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
  }

  void _toggle() {
    if (_menu.isOpen) return _menu.close();
    _focus.unfocus();
    _menu.open();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _selected.currentContext;
      if (c != null) unawaited(Scrollable.ensureVisible(c, alignment: 0.5));
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => MenuAnchor(
          controller: _menu,
          style: MenuStyle(
            minimumSize: WidgetStatePropertyAll(Size(box.maxWidth, 0)),
            maximumSize:
                WidgetStatePropertyAll(Size(max(box.maxWidth, 320),
                    MediaQuery.sizeOf(context).height * 0.45)),
          ),
          menuChildren: [for (final i in widget.items()) _row(context, i)],
          child: _field(context),
        ),
      );

  Widget _field(BuildContext context) {
    final arrow = IconButton(
      icon: const Icon(Icons.arrow_drop_down),
      style: IconButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(24, 48),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: widget.enabled ? _toggle : null,
    );
    final decoration = InputDecoration(
      labelText: widget.label,
      // Подсказка вместо пустого значения видна и без фокуса.
      floatingLabelBehavior: FloatingLabelBehavior.always,
      hintText: widget.hint,
      helperText: widget.helper,
      helperMaxLines: 3,
      error: _error != null && widget.onError != null
          ? const SizedBox.shrink()
          : null,
      errorText: widget.onError == null ? _error : null,
      errorMaxLines: 3,
      border: const OutlineInputBorder(),
      isDense: true,
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 0, 12),
      suffixIcon: arrow,
      suffixIconConstraints: const BoxConstraints(minWidth: 24, minHeight: 48),
    );
    final display = widget.display;
    if (display != null && !_editing) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? _edit : null,
        child: InputDecorator(decoration: decoration, child: display),
      );
    }
    return TextField(
      controller: _text,
      focusNode: _focus,
      enabled: widget.enabled,
      style: widget.small ? Theme.of(context).textTheme.bodyMedium : null,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: widget.digits ? TextInputType.number : TextInputType.url,
      inputFormatters: [
        if (widget.digits) FilteringTextInputFormatter.digitsOnly,
      ],
      decoration: decoration,
      onChanged: (_) {
        _editing = true;
        _setError(_typed == widget.value ? null : widget.error(_typed));
      },
      onTapOutside: (_) => _focus.unfocus(),
    );
  }

  Widget _row(BuildContext context, ComboItem i) {
    final theme = Theme.of(context);
    final value = i.value;
    if (value == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: DefaultTextStyle.merge(
          style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
          child: i.title!,
        ),
      );
    }
    return MenuItemButton(
      key: i.selected ? _selected : null,
      style: i.selected
          ? MenuItemButton.styleFrom(
              backgroundColor: theme.colorScheme.secondaryContainer)
          : null,
      onPressed: () {
        _editing = false;
        unawaited(_send(value));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              i.title ?? Text(value),
              if (i.note case final note?)
                Text(note,
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}
