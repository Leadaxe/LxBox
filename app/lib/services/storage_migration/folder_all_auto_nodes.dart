/// Фича 033 (задача 782 W3) — разовое удаление узлов автовыбора папки в
/// режиме «все узлы».
///
/// Решения владельца 01.12.2026: ручное создание узла автовыбора в папке
/// убрано («мы же делаем нормальную замену этому» — группа из ссылок), а из
/// уже созданных «выкинуть только все узлы и то разово! только при
/// миграции». Удаляется член `kind: auto` записи-папки, у которого нет
/// явного состава (`members[]` пуст или отсутствует) и чьё правило членства
/// `members_rule` — с пустыми `include` и `exclude` (в `group` или на уровне
/// узла — dev-форма до контракта 1.0.1).
///
/// Не трогаются: ручной род (`group_type: selector`) — у группы из ссылок
/// ручного рода нет, выбор пользователя и detour на узел сохраняются
/// (решение AI PM 02.12.2026: «работающее не ломаем»); явный `members[]` (старый Pick, провайдерские группы из
/// бэкапа лаунчера), непустое правило (Rule, импортированный балансер Xray),
/// записи подписок и одиночных серверов. Ссылки на удалённый узел не
/// лечатся: они ведут себя как ссылки на пропавший узел (штатный
/// fail-closed сборки).
///
/// Чистая функция над документом хранения; маркер, запись и журнал — у
/// вызывающего (`settings_storage/sources_rules.dart`).
library;

import '../settings_storage_keys.dart' show kSourcesKey;

/// Удалённый узел: тег и имя папки (для строки журнала).
typedef RemovedFolderAutoNode = ({String tag, String folder});

/// Удаляет из [doc] (на месте) узлы автовыбора папок в режиме «все узлы».
/// Возвращает удалённые в порядке документа.
List<RemovedFolderAutoNode> dropFolderAllNodesAutoNodes(
    Map<String, dynamic> doc) {
  final removed = <RemovedFolderAutoNode>[];
  final sources = doc[kSourcesKey];
  if (sources is! List) return removed;
  for (final src in sources) {
    if (src is! Map || src['kind'] != 'folder') continue;
    final nodes = src['nodes'];
    if (nodes is! List) continue;
    final folder = src['name'] is String ? src['name'] as String : '';
    nodes.removeWhere((n) {
      if (!isFolderAllNodesAutoRecord(n)) return false;
      removed.add((tag: '${(n as Map)['tag'] ?? ''}', folder: folder));
      return true;
    });
  }
  return removed;
}

/// Запись члена папки [n] — узел автовыбора «все узлы».
bool isFolderAllNodesAutoRecord(Object? n) {
  if (n is! Map || n['kind'] != 'auto') return false;
  final group = n['group'];
  if (group is! Map) return false;
  if (group['group_type'] == 'selector') return false;
  final members = group['members'];
  if (members is List && members.isNotEmpty) return false;
  if (members != null && members is! List) return false;
  final rule = group.containsKey('members_rule')
      ? group['members_rule']
      : n['members_rule'];
  if (rule is! Map) return false;
  bool blank(Object? v) => v == null || (v is String && v.trim().isEmpty);
  return blank(rule['include']) && blank(rule['exclude']);
}
