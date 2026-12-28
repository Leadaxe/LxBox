import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';

/// Окно выбора выхода по центру экрана (790, решение владельца 27.12.2026,
/// как в лаунчере): одна шапка, одно поле поиска, один фильтр на все места —
/// цель правила и DNS, Default traffic, цель замены, Direction на главном,
/// detour, позиция цепочки, участник авто-группы, «через» в диагностике.
///
/// Без запроса окно рисует свой список ([PickerWindow.idle]): ветки, свёрнутые
/// разделы, заглушки. С запросом — плоский список: заголовок раздела и
/// совпавшие строки; раздел без совпадений скрыт целиком, ничего не нашлось —
/// строка «No matches».

/// Показывает [PickerWindow]. Клавиатура сжимает окно: `Dialog` сам держит его
/// в свободной части экрана.
Future<T?> showPickerWindow<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) =>
    showDialog<T>(
      context: context,
      builder: (ctx) => Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: EdgeInsets.symmetric(
            horizontal: 16,
            vertical: MediaQuery.sizeOf(ctx).height < 480 ? 6 : 16),
        child: builder(ctx),
      ),
    );

/// Строка окна для поиска: текст, по которому ищем (имя, подпись, источник),
/// и построитель плитки — та же плитка, что окно рисует без поиска.
class PickerItem {
  PickerItem({required List<String> search, required this.build})
      : _haystack = search.join('\n').toLowerCase();

  final String _haystack;
  final WidgetBuilder build;

  /// [query] — уже приведённый [normalizePickerQuery].
  bool matches(String query) => query.isEmpty || _haystack.contains(query);
}

/// Раздел окна. [title] null — строки без заголовка (None, direct-out,
/// «по правилам маршрутизации»).
class PickerSection {
  const PickerSection({this.title, required this.items});

  final String? title;
  final List<PickerItem> items;
}

/// Запрос без пробелов по краям, в нижнем регистре.
String normalizePickerQuery(String raw) => raw.trim().toLowerCase();

/// Разделы с совпавшими строками в прежнем порядке; раздел без совпадений
/// выброшен. Пустой запрос — всё как есть.
List<PickerSection> filterPickerSections(
    List<PickerSection> sections, String rawQuery) {
  final q = normalizePickerQuery(rawQuery);
  return [
    for (final s in sections)
      if ([for (final i in s.items) if (i.matches(q)) i] case final hit
          when hit.isNotEmpty)
        PickerSection(title: s.title, items: hit),
  ];
}

/// Заголовок раздела — как в пикерах detour и цепочки.
Widget pickerSectionHeader(BuildContext context, String title) {
  final theme = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Text(title,
        style: theme.textTheme.titleSmall
            ?.copyWith(color: theme.colorScheme.primary)),
  );
}

/// Тело окна выбора: заголовок и ×, поле поиска, под ними прокручиваемый
/// список — [idle] без запроса, отфильтрованные [sections] с запросом.
class PickerWindow extends StatefulWidget {
  const PickerWindow({
    super.key,
    required this.title,
    required this.sections,
    this.idle,
    this.current,
  });

  final String title;
  final List<PickerSection> sections;

  /// Список окна без запроса. null — все [sections] плоским ленивым списком,
  /// как в результатах поиска.
  final List<Widget>? idle;

  /// Ключ выбранной строки в [idle]: окно открывается прокрученным к ней.
  final GlobalKey? current;

  @override
  State<PickerWindow> createState() => _PickerWindowState();

  /// Ставит в поиск окна над [context] запрос [query] (строка-переход из
  /// [idle], напр. «Show all» длинной ветки).
  static void searchFor(BuildContext context, String query) =>
      context.findAncestorStateOfType<_PickerWindowState>()?._searchFor(query);
}

class _PickerWindowState extends State<PickerWindow> {
  final _ctl = TextEditingController();

  bool get _searching => normalizePickerQuery(_ctl.text).isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (widget.current == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = widget.current?.currentContext;
      if (row != null) Scrollable.ensureVisible(row, alignment: 0.5);
    });
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _searchFor(String query) => setState(() => _ctl.text = query);

  Widget _closeButton(BuildContext context) => IconButton(
        key: const ValueKey('picker-close'),
        tooltip: getLocalText.s("Close"),
        icon: const Icon(Icons.close),
        onPressed: () => Navigator.pop(context),
      );

  Widget _header(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            _closeButton(context),
          ],
        ),
      );

  Widget _field() => TextField(
          key: const ValueKey('picker-search-field'),
          controller: _ctl,
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: getLocalText.s("Search"),
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _ctl.text.isEmpty
                ? null
                : IconButton(
                    key: const ValueKey('picker-search-clear'),
                    tooltip: getLocalText.s("Clear"),
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () => setState(_ctl.clear),
                  ),
            isDense: true,
            border: const OutlineInputBorder(),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
          style: const TextStyle(fontSize: 14),
      );

  Widget _results(BuildContext context, {required bool tight}) {
    final hit = [
      for (final s in filterPickerSections(widget.sections, _ctl.text))
        // Места на строку-две: заголовок раздела закрыл бы первую находку.
        tight ? PickerSection(items: s.items) : s,
    ];
    if (hit.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(getLocalText.s("No matches"),
            key: const ValueKey('picker-search-empty'),
            style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
    }
    return _flat(hit, shrinkWrap: false);
  }

  /// Плоский список строится лениво: у пользователя тысячи узлов.
  Widget _flat(List<PickerSection> sections, {required bool shrinkWrap}) {
    final rows = <Object>[
      for (final s in sections) ...[
        if (s.title != null) s.title!,
        ...s.items,
      ],
    ];
    return ListView.builder(
      shrinkWrap: shrinkWrap,
      itemCount: rows.length,
      itemBuilder: (ctx, i) => switch (rows[i]) {
        final String t => pickerSectionHeader(ctx, t),
        final PickerItem it => it.build(ctx),
        _ => const SizedBox.shrink(),
      },
    );
  }

  Widget _idle(List<Widget> idle) => widget.current == null
      ? ListView(shrinkWrap: true, children: idle)
      // К выбранной строке прокрутить можно, только когда она построена.
      : SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: idle,
          ),
        );

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context).height;
    // Низкий экран (телефон боком) — вся доступная высота.
    final maxH = screen < 480 ? screen : screen * 0.75;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH, maxWidth: 480),
      // С запросом высота не скачет при каждой букве: окно держит максимум
      // (над клавиатурой — сколько осталось).
      child: LayoutBuilder(builder: (context, box) {
        // Телефон боком с клавиатурой: заголовок уступает место списку, ×
        // встаёт рядом с полем.
        final tight = box.maxHeight < 260;
        return Column(
          mainAxisSize: _searching ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Место заголовка остаётся в списке детей: иначе поле ниже
            // пересоздаётся, теряет фокус, и клавиатура прячется.
            tight ? const SizedBox.shrink() : _header(context),
            Padding(
              padding: tight
                  ? const EdgeInsets.fromLTRB(12, 4, 4, 4)
                  : const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(children: [
                Expanded(child: _field()),
                if (tight) _closeButton(context),
              ]),
            ),
            const Divider(height: 1),
            if (_searching)
              Expanded(child: _results(context, tight: tight))
            else
              Flexible(
                child: switch (widget.idle) {
                  final idle? => _idle(idle),
                  null => _flat(widget.sections, shrinkWrap: true),
                },
              ),
          ],
        );
      }),
    );
  }
}

/// Место вида справа: по содержимому, но не больше половины строки, — имя
/// забирает остальное.
Widget _kindSlot(BuildContext context, Widget child) => ConstrainedBox(
      constraints: BoxConstraints(
          maxWidth:
              (MediaQuery.sizeOf(context).width - 32).clamp(0, 480) * 0.45),
      child: child,
    );

/// Строка окна: имя, вид справа, ✓ у выбранной.
class PickerTargetRow extends StatelessWidget {
  const PickerTargetRow({
    super.key,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.trailing,
    this.selected = false,
  });

  final Widget title;

  /// Второе имя мелко под первым (группа, если зовётся не как папка).
  final String? subtitle;
  final Widget? trailing;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        dense: true,
        selected: selected,
        contentPadding: const EdgeInsets.only(left: 32, right: 16),
        title: Row(
          children: [
            Expanded(child: title),
            if (trailing case final t?) ...[
              const SizedBox(width: 12),
              _kindSlot(context, t),
            ],
            if (selected) ...[
              const SizedBox(width: 8),
              const Icon(Icons.check, size: 18),
            ],
          ],
        ),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: onTap,
      );
}

/// Ветка окна: папка или раздел, раскрывается на месте. С [onPick] строка
/// сама — цель (источник заменён группой, 565F): тап по ней выбирает, стрелка
/// справа раскрывает [children]; без детей стрелки нет.
class PickerBranch extends StatefulWidget {
  const PickerBranch({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.trailing,
    this.folder = true,
    this.expanded = false,
    this.selected = false,
    this.selectedKey,
    this.enabled = true,
    this.onPick,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool folder;
  final bool expanded;
  final bool selected;

  /// Ключ строки, к которой прокручивается окно ([PickerWindow.current]).
  final Key? selectedKey;

  /// false — выбрать саму ветку нельзя (кольцо), раскрыть можно.
  final bool enabled;
  final VoidCallback? onPick;
  final List<Widget> children;

  @override
  State<PickerBranch> createState() => _PickerBranchState();
}

class _PickerBranchState extends State<PickerBranch> {
  late bool _expanded = widget.expanded;

  void _toggle() => setState(() => _expanded = !_expanded);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final w = widget;
    final pick = w.onPick;
    final arrow = Icon(_expanded ? Icons.expand_more : Icons.chevron_right,
        size: 22, color: cs.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          key: w.selectedKey,
          dense: true,
          selected: w.selected,
          contentPadding: EdgeInsets.only(
              left: 16, right: w.children.isEmpty || pick == null ? 16 : 4),
          leading: Icon(w.folder ? Icons.folder_outlined : Icons.dns_outlined,
              size: 20),
          minLeadingWidth: 20,
          horizontalTitleGap: 10,
          title: Row(
            children: [
              Expanded(
                child: Text(w.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 15,
                        color: w.enabled ? null : cs.onSurfaceVariant)),
              ),
              if (w.trailing case final t?) ...[
                const SizedBox(width: 12),
                _kindSlot(context, t),
              ],
              if (w.selected) ...[
                const SizedBox(width: 8),
                const Icon(Icons.check, size: 18),
              ],
            ],
          ),
          subtitle: w.subtitle == null
              ? null
              : Text(w.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: w.children.isEmpty
              ? null
              : pick == null
                  ? arrow
                  : IconButton(
                      key: ValueKey('picker-branch-expand-${w.title}'),
                      tooltip: getLocalText.s("Servers"),
                      icon: arrow,
                      onPressed: _toggle,
                    ),
          onTap: pick == null
              ? _toggle
              : w.enabled
                  ? pick
                  : null,
        ),
        if (_expanded) ...w.children,
      ],
    );
  }
}
