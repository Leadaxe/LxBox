import 'package:flutter/material.dart';

import '../services/l10n/locale_controller.dart';
import 'app_bottom_sheet.dart';

/// Поиск в окнах выбора узла: одна шапка, одно поле, один фильтр на все
/// окна (цепочка, detour, участник авто-группы, цель правила или DNS,
/// «через» в STUN и Network quality).
///
/// Без запроса окно рисует свой прежний список ([SearchablePickerSheet.idle]):
/// ветки, свёрнутые разделы, заглушки остаются как были. С запросом — плоский
/// список: заголовок раздела и совпавшие строки; раздел без совпадений
/// скрыт целиком, ничего не нашлось — строка «No matches».

/// Шторка окна выбора узла — механика листа цепочки (`Add position`):
/// потолок 3/4 экрана задан самой шторке, внутри — собственный скролл.
/// Клавиатура поднимает контент внутри этой высоты, и верх листа не уходит
/// под строку состояния (модальная шторка убирает верхний отступ из
/// MediaQuery, SafeArea внутри его не видит).
Future<T?> showPickerSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) =>
    showAppBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.75,
      ),
      builder: builder,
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

/// Тело шторки выбора с поиском: шапка (заголовок + 🔍), без запроса —
/// [idle], с открытым поиском — отфильтрованные [sections].
class SearchablePickerSheet extends StatefulWidget {
  const SearchablePickerSheet({
    super.key,
    required this.title,
    required this.sections,
    this.idle,
    this.titleStyle,
    this.maxHeightFactor = 0.7,
    this.startSearching = false,
  });

  final String title;
  final TextStyle? titleStyle;
  final List<PickerSection> sections;

  /// Прежний список окна (без шапки). null — все [sections] плоским ленивым
  /// списком, как в результатах поиска.
  final List<Widget>? idle;
  final double maxHeightFactor;

  /// Открыть сразу с полем поиска (переход из меню цели правила).
  final bool startSearching;

  @override
  State<SearchablePickerSheet> createState() => _SearchablePickerSheetState();

  /// Открывает поиск ближайшего листа над [context] с готовым запросом
  /// [query] (строка-переход из [idle], напр. «Show all» длинной ветки).
  static void searchFor(BuildContext context, String query) => context
      .findAncestorStateOfType<_SearchablePickerSheetState>()
      ?._searchFor(query);
}

class _SearchablePickerSheetState extends State<SearchablePickerSheet> {
  late bool _searching = widget.startSearching;
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _searchFor(String query) => setState(() {
        _searching = true;
        _ctl.text = query;
      });

  void _close() => setState(() {
        _searching = false;
        _ctl.clear();
      });

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    if (!_searching) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: widget.titleStyle ?? theme.textTheme.titleMedium),
            ),
            IconButton(
              key: const ValueKey('picker-search-open'),
              tooltip: getLocalText.s("Search"),
              icon: const Icon(Icons.search),
              onPressed: () => setState(() => _searching = true),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 4),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('picker-search-field'),
              controller: _ctl,
              autofocus: true,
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
            ),
          ),
          IconButton(
            key: const ValueKey('picker-search-close'),
            tooltip: getLocalText.s("Close search"),
            icon: const Icon(Icons.close),
            onPressed: _close,
          ),
        ],
      ),
    );
  }

  Widget _results(BuildContext context) {
    final hit = filterPickerSections(widget.sections, _ctl.text);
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

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * widget.maxHeightFactor;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        // С поиском высота не скачет при каждой букве: окно держит максимум
        // (над клавиатурой — сколько осталось).
        child: Column(
          mainAxisSize: _searching ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context),
            if (_searching)
              Expanded(child: _results(context))
            else
              Flexible(
                child: switch (widget.idle) {
                  final idle? => ListView(shrinkWrap: true, children: idle),
                  null => _flat(widget.sections, shrinkWrap: true),
                },
              ),
          ],
        ),
      ),
    );
  }
}
