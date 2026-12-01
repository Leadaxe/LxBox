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

/// Итог удаления группы: что в хранении перестало на неё ссылаться.
typedef LinkGroupDeleteResult = ({
  /// Теги других групп, потерявших член-узел на неё.
  List<String> groups,

  /// Сброшенные detour (политика источника, личный detour члена папки).
  int detours,

  /// Снятые позиции цепочек и подписи задетых цепочек.
  int positions,
  List<String> chains,
});

/// Удалить группу и вылечить ссылки на её тег одной записью (задача 782 W3):
///
/// - корневые члены-узлы других групп снимаются (033 P5);
/// - позиции цепочек снимаются — как у удаления цепочки ([clearChainHopRefs]);
/// - detour источников и членов папок сбрасываются в None — то же ядро, что
///   у удалённого Направления ([clearDetourDirectionRefs]); контроллер
///   зеркалит их `syncDetourDirectionRefsCleared`;
/// - одиночные цели по имени (правила, `route_final`, DNS-серверы) не
///   переписываются — как у удаления цепочки и как в лаунчере; подтверждение
///   называет их ([_linkGroupDeleteImpact]).
Future<LinkGroupDeleteResult> _removeLinkGroup(String tag) async {
  final entries = await _getSourceEntries();
  final touched = <String>[];
  final chains = clearChainHopRefs([
    for (final e in entries)
      if (e is ChainEntry) e.chain,
  ], tag);
  final healedChains = {for (final c in chains.chains) c.tag: c};
  var detours = 0;
  await _saveSourceEntries([
    for (final e in entries)
      switch (e) {
        GroupEntry(:final group) when group.tag == tag => null,
        GroupEntry(:final group) => GroupEntry(
            _noteTouched(group, dropGroupRootNodeMembers(group, tag), touched)),
        ChainEntry(:final chain) => ChainEntry(healedChains[chain.tag] ?? chain),
        ContainerEntry(:final list) => () {
            final r = clearDetourDirectionRefs(list, tag);
            detours += r.count;
            return r.healed == null ? e : ContainerEntry(r.healed!);
          }(),
        OpaqueEntry() => e,
      },
  ].whereType<SourceEntry>().toList(), flush: false);
  await _save();
  return (
    groups: touched,
    detours: detours,
    positions: chains.positions,
    chains: chains.touched,
  );
}

/// Что удаление группы [tag] задевает — для подтверждения удаления.
/// Правила, `route_final` и DNS-серверы остаются с висячей целью (не
/// переписываются), detour сбрасывается в None ([_removeLinkGroup]).
typedef LinkGroupDeleteImpact = ({
  /// Правила по имени; без имени — «#N» по месту в списке.
  List<String> rules,

  /// `route_final` указывает на группу.
  bool routeFinal,

  /// DNS-серверы (описание, иначе тег).
  List<String> dnsServers,

  /// Носители detour: источник (политика) или узел папки (личный detour).
  List<String> detours,
});

Future<LinkGroupDeleteImpact> _linkGroupDeleteImpact(String tag) async {
  final retarget = directionRefRetarget(tag, 'vpn-1');
  final decls = await loadRecordVarDecls();
  final rules = await SettingsStorage.getCustomRules();
  final ruleNames = <String>[];
  for (var i = 0; i < rules.length; i++) {
    final r = rules[i];
    final hit = r is CustomRulePreset
        ? !identical(retargetPresetOutboundVars(r, decls, retarget), r)
        : retarget[r.outbound] != null;
    if (hit) ruleNames.add(r.name.isNotEmpty ? r.name : '#${i + 1}');
  }
  final routeFinal =
      retarget[await SettingsStorage.getRouteFinal()] != null;
  final dns = <String>[
    for (final s in await SettingsStorage.getDnsServers())
      if (!identical(retargetDnsServerDirectionRefs(s, decls, retarget), s))
        (s.description ?? '').isNotEmpty ? s.description! : s.tag,
  ];
  // Предикат [clearDetourDirectionRefs]: корневой тег или `-auto`.
  bool matches(NodeLink v) => v.isRoot && retarget.containsKey(v.tag);
  final detours = <String>[];
  for (final l in await _getServerLists()) {
    if (matches(l.detourPolicy.overrideDetour)) {
      detours.add(nodeLinkSourceName(l));
    }
    if (l is FolderServers) {
      for (final m in l.members) {
        if (matches(m.detour)) detours.add(m.node?.tag ?? '');
      }
    }
  }
  return (
    rules: ruleNames,
    routeFinal: routeFinal,
    dnsServers: dns,
    detours: [
      for (final d in detours)
        if (d.isNotEmpty) d,
    ],
  );
}

LinkGroup _noteTouched(LinkGroup was, LinkGroup now, List<String> touched) {
  if (!identical(was, now)) touched.add(was.tag);
  return now;
}

/// Фича 033 (P5) — снять корневых членов-узлов с тегом [tag] у всех групп
/// (удалена цепочка). Теги задетых групп. flush:false — `_save()` на
/// вызывающем либо следующая запись.
Future<List<String>> _dropLinkGroupRootNodeRefs(String tag,
    {bool flush = true}) async {
  final groups = await _getLinkGroups();
  final touched = <String>[];
  final next = [
    for (final g in groups)
      _noteTouched(g, dropGroupRootNodeMembers(g, tag), touched),
  ];
  if (touched.isNotEmpty) await _setLinkGroups(next, flush: flush);
  return touched;
}

/// Фича 033 (P5) — удалено Направление [tag]: члены вида `direction` на него
/// и на его `-auto` снимаются (а не перенацеливаются на `vpn-1`, как
/// detour). Теги задетых групп.
Future<List<String>> _dropLinkGroupDirectionRefs(String tag,
    {bool flush = true}) async {
  final groups = await _getLinkGroups();
  final touched = <String>[];
  final next = [
    for (final g in groups)
      _noteTouched(g, dropGroupDirectionMembers(g, tag), touched),
  ];
  if (touched.isNotEmpty) await _setLinkGroups(next, flush: flush);
  return touched;
}
