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
/// Не трогаются: явный `members[]` (старый Pick, провайдерские группы из
/// бэкапа лаунчера), непустое правило (Rule, импортированный балансер Xray),
/// записи подписок и одиночных серверов.
///
/// Одиночные цели по имени на удалённый узел — правила (и переменные типа
/// `outbound` пресетов), `route_final`, DNS-серверы — в той же операции
/// переходят на vpn-1 тем же ядром, что удаление Направления (задача 783):
/// без этого правило с целью на удалённый тег роняло сборку
/// (`DanglingOutboundRef`). Ссылки-NodeLink (detour, позиции цепочек, члены
/// групп) не трогаются — их штатно разбирает сборка; detour-ссылки только
/// считаются ([countFolderAutoDetourRefs]) для разового уведомления.
///
/// Чистые функции над документом хранения; маркер, перевод ссылок, запись,
/// журнал и уведомление — у вызывающего (`settings_storage/sources_rules.dart`).
library;

import '../../models/codec/node_link_record.dart' show nodeLinkFromRecord;
import '../settings_storage_keys.dart' show kSourcesKey;
import '../tag_resolver.dart';

/// Удалённый узел: тег, имя и `id` папки, префикс тегов папки (без
/// разделяющего пробела, как `ServerList.tagPrefix`).
typedef RemovedFolderAutoNode = ({
  String tag,
  String folder,
  String folderId,
  String prefix,
});

/// Формы тега, которыми правило могло ссылаться на удалённый узел [r]:
/// сырой тег и финальная форма «префикс + тег» (`TagResolver.displayTag`).
/// Итоговый тег сборки с суффиксом уникализации вызывающий добавляет сам.
Set<String> folderAutoNodeTagForms(RemovedFolderAutoNode r) => {
      if (r.tag.isNotEmpty) r.tag,
      if (r.tag.isNotEmpty) TagResolver.displayTag(r.prefix, r.tag),
    };

/// Сколько detour-ссылок документа [doc] (источник или член папки) указывает
/// на удалённый узел [r]: ссылкой `{folder_id, tag}` или корневой ссылкой
/// одной из форм [forms]. Ничего не меняет.
int countFolderAutoDetourRefs(
  Map<String, dynamic> doc,
  RemovedFolderAutoNode r,
  Set<String> forms,
) {
  bool hits(Object? raw) {
    final link = nodeLinkFromRecord(raw);
    if (link == null || link.tag.isEmpty) return false;
    return link.isRoot
        ? forms.contains(link.tag)
        : link.folderId == r.folderId && link.tag == r.tag;
  }

  var count = 0;
  final sources = doc[kSourcesKey];
  if (sources is! List) return 0;
  for (final src in sources) {
    if (src is! Map) continue;
    if (hits(src['detour'])) count++;
    final nodes = src['nodes'];
    if (nodes is! List) continue;
    for (final n in nodes) {
      if (n is Map && hits(n['detour'])) count++;
    }
  }
  return count;
}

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
    final folderId = src['id'] is String ? src['id'] as String : '';
    final policy = src['tag_policy'];
    var prefix = policy is Map && policy['prefix'] is String
        ? policy['prefix'] as String
        : '';
    // Запись хранит префикс с разделяющим пробелом (`source_record.dart`).
    if (prefix.endsWith(' ')) prefix = prefix.substring(0, prefix.length - 1);
    nodes.removeWhere((n) {
      if (!isFolderAllNodesAutoRecord(n)) return false;
      removed.add((
        tag: '${(n as Map)['tag'] ?? ''}',
        folder: folder,
        folderId: folderId,
        prefix: prefix,
      ));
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
