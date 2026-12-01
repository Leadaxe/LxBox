/// Фича 033 (задача 782 W3) — строки, которыми подтверждения и уведомления
/// удаления называют группы из ссылок, теряющие член (033 P5): одна строка
/// на все экраны, где сегодня названы цепочки.
library;

import '../l10n/locale_controller.dart';

/// Группы [groups], теряющие ссылку, — для текста подтверждения удаления.
/// Пустой список — пустая строка.
String linkGroupsLossNote(List<String> groups) {
  if (groups.isEmpty) return '';
  return getLocalText.s("Auto groups lose this member: %s", _names(groups));
}

/// Часть уведомления после удаления: сколько групп задето и какие.
String linkGroupsTouchedPart(List<String> groups) {
  final lead = getLocalText.s(
      "member removed from %s auto group(s)", '${groups.length}');
  return '$lead (${_names(groups, limit: 3)})';
}

String _names(List<String> groups, {int limit = 0}) {
  final shown = limit > 0 ? groups.take(limit) : groups;
  final rest = limit > 0 && groups.length > limit ? ' +${groups.length - limit}' : '';
  return '${shown.map((g) => '"$g"').join(', ')}$rest';
}
