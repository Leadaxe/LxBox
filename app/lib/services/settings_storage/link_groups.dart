part of '../settings_storage.dart';

// Фича 033 (задача 782 W1) — группы из ссылок для [SettingsStorage].
//
// Группа — корневая запись `kind: auto` в `sources[]` рядом с цепочками
// (контракт 1.1.191); фасад по роду над единым писателем `_writeEntries`,
// по образцу `chains.dart`: идентичность — тег, переименование — на месте
// слота, новая группа — в конец списка источников.
//
// Тег группы уникален среди корневых тегов: серверов, цепочек, групп,
// Направлений (с их `-auto`) и встроенных (`directionTagConflict`).

/// Группы в их взаимном порядке (порядок записей `sources[]`).
Future<List<LinkGroup>> _getLinkGroups() async => [
      for (final e in await _getSourceEntries())
        if (e is GroupEntry) e.group,
    ];

/// Группы документа хранения [doc] (живой файл, снимок, блок `storage`).
List<LinkGroup> _linkGroupsOf(Map<String, dynamic> doc) => [
      for (final e in _sourceEntriesOf(doc))
        if (e is GroupEntry) e.group,
    ];

/// Записать группы в порядке [groups], не двигая места прочих источников.
Future<void> _setLinkGroups(List<LinkGroup> groups, {bool flush = true}) async =>
    _saveSourceEntries(
      _replaceKind<GroupEntry>(
        await _getSourceEntries(),
        [for (final g in groups) GroupEntry(g)],
      ),
      flush: flush,
    );

/// Корневые теги, с которыми группа [exceptGroup] (свой старый тег) не
/// вправе совпасть: цепочки, другие группы, Направления, одиночные серверы.
Future<List<String>> _rootTagsForGroup(List<SourceEntry> entries,
    {String? exceptGroup}) async {
  final directions = await _getDirections();
  return [
    for (final e in entries)
      ...switch (e) {
        ChainEntry(:final chain) => [chain.tag],
        GroupEntry(:final group) when group.tag != exceptGroup => [group.tag],
        // Корневой сервер: итоговые теги его разобранных узлов и имя записи.
        // Узлы, ещё не разобранные из текста, гейт не видит — коллизию с
        // ними разводит аллокатор тегов сборки, как у цепочек.
        ContainerEntry(list: final UserServer l) => [
            l.name,
            for (final n in l.nodes)
              if (n.tag.isNotEmpty) containerFinalForm(l, n.tag),
          ],
        _ => const <String>[],
      },
    ...directions.map((d) => d.tag),
  ]..removeWhere((t) => t.isEmpty);
}

/// Гейт тега группы: пустой / служебный / дубль корневого тега / тёзка
/// чьего-либо `-auto`. Причина — машинным кодом в тексте [StateError], как у
/// цепочки.
Future<String> _requireFreeGroupTag(String? tag, List<SourceEntry> entries,
    {String? exceptGroup}) async {
  final used = await _rootTagsForGroup(entries, exceptGroup: exceptGroup);
  final wanted = (tag ?? nextLinkGroupTag(used)).trim();
  final conflict = directionTagConflict(wanted, used);
  if (conflict != null) {
    throw StateError('group tag "$wanted" rejected: $conflict');
  }
  return wanted;
}

/// Создать группу ЦЕЛИКОМ одной записью: тег — по умолчанию первый свободный
/// `group-N`, режим новой группы — priority failover ([LinkGroup] по
/// умолчанию). Встаёт в конец списка источников.
Future<LinkGroup> _addLinkGroup(LinkGroup group) async {
  final entries = await _getSourceEntries();
  final wanted = await _requireFreeGroupTag(
      group.tag.trim().isEmpty ? null : group.tag, entries);
  final created = group.copyWith(tag: wanted);
  await _saveSourceEntries([...entries, GroupEntry(created)]);
  return created;
}

/// Обновить группу по [LinkGroup.tag] на её месте. Throws, если тега нет.
Future<void> _updateLinkGroup(LinkGroup group) async {
  final entries = await _getSourceEntries();
  final i = entries.indexWhere(
      (e) => e is GroupEntry && e.group.tag == group.tag);
  if (i < 0) throw StateError('group not found: ${group.tag}');
  await _saveSourceEntries(entries.toList()..[i] = GroupEntry(group));
}

/// Переименовать группу [oldTag] в `group.tag` НА МЕСТЕ слота (через
/// `_replaceKind` новый ключ уехал бы в конец). В той же записи ссылки со
/// старого тега переписываются, как у `_renameChain`: корневые члены-узлы
/// других групп, позиции цепочек, detour, правила, `route_final`, DNS.
Future<LinkGroup> _renameLinkGroup(String oldTag, LinkGroup group) async {
  if (group.tag == oldTag) {
    await _updateLinkGroup(group);
    return group;
  }
  final entries = await _getSourceEntries();
  if (!entries.any((e) => e is GroupEntry && e.group.tag == oldTag)) {
    throw StateError('group not found: $oldTag');
  }
  final wanted =
      await _requireFreeGroupTag(group.tag, entries, exceptGroup: oldTag);
  final renamed = group.copyWith(tag: wanted);
  final retarget = {oldTag: wanted};
  final out = <SourceEntry>[
    for (final e in entries)
      switch (e) {
        GroupEntry(:final group) when group.tag == oldTag =>
          GroupEntry(retargetGroupRootNodeMembers(renamed, retarget)),
        GroupEntry(:final group) =>
          GroupEntry(retargetGroupRootNodeMembers(group, retarget)),
        ChainEntry(:final chain) =>
          ChainEntry(retargetChainHopRefs([chain], retarget).single),
        ContainerEntry(:final list) =>
          ContainerEntry(retargetDetourRefs(list, retarget).healed ?? list),
        OpaqueEntry() => e,
      },
  ];
  await _saveSourceEntries(out, flush: false);
  await _retargetOutboundRefs(retarget);
  await _save();
  return renamed;
}

/// Удалить группу. Корневые члены-узлы других групп, указывавшие на неё,
/// снимаются (033 P5); прочие ссылки на группу — задача 782 W2.
Future<void> _removeLinkGroup(String tag) async {
  final entries = await _getSourceEntries();
  await _saveSourceEntries([
    for (final e in entries)
      if (e is! GroupEntry)
        e
      else if (e.group.tag != tag)
        GroupEntry(dropGroupRootNodeMembers(e.group, tag)),
  ]);
}
