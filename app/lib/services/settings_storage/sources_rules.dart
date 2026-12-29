part of '../settings_storage.dart';

// Источники / enabled groups / global-update / custom rules для
// [SettingsStorage].
//
// Вынесено `part`'ом — та же библиотека, тот же доступ к `_load`/`_save`/
// `_cache`.

// ---------------------------------------------------------------------------
// §439/§524 — источники: записи `sources[]` контракта 1.0. ОДИН упорядоченный
// список всех родов (`subscription`/`server`/`folder`/`chain`) — супертип
// `models/source_entry.dart`, кодеки `codec/source_record.dart` (контейнеры) и
// `codec/chain_record.dart` (цепочки).
//
// §524 — ЕДИНСТВЕННЫЙ писатель массива: [_writeEntries]. До §524 их было два
// (часть без цепочек и часть цепочек), и каждый вписывал свой род в чужой
// контекст, не имея на руках чужих записей; восстановление потерянной
// информации стоило сопоставления слотов по ключу (`_spliceSourceKind`) и дало
// подряд два бага — §511 M1 (удаление сдвигало соседей того же рода) и §511 M2
// (одна нечитаемая запись отвергала любую перестановку). При едином писателе
// оба невозможны по построению: он получает весь список и пишет его целиком.
//
// Формат файла НЕ менялся: тот же ключ, те же записи, тот же порядок.
// ---------------------------------------------------------------------------

/// §524 — весь список источников в порядке `sources[]`.
///
/// Нечитаемая запись (§141 P1.8c: чужой или будущий `kind`, битый JSON) едет
/// [OpaqueEntry]'ем — она полноправный элемент списка, а не «то, чего писатель
/// не трогает». Причина уходит в [onCorrupt], остальные читаются. Прочитанное
/// не дословно (тег разошёлся с текстом, отброшенный член папки, ключи, которых
/// модель не держит) — строками в [onNote].
List<SourceEntry> _sourceEntriesOf(
  Map<String, dynamic> doc, {
  void Function(Object error)? onCorrupt,
  void Function(String note)? onNote,
}) {
  final records = _recordsAt(doc[kSourcesKey]);
  final out = <SourceEntry>[];
  Set<String>? directionTags;
  for (var i = 0; i < records.length; i++) {
    final r = records[i];
    final notes = <String>[];
    // Фича 033 — корневая группа из ссылок. Член без `type` (форма до
    // 1.1.191) читается по Направлениям этого же документа.
    if (_isLinkGroupRecord(r)) {
      final read = linkGroupFromRecord(r,
          directionTags: directionTags ??= _directionTagsOf(doc),
          notes: notes);
      final group = read.value;
      if (group == null) {
        onCorrupt?.call(read.dropped!);
        out.add(OpaqueEntry(r, i));
        continue;
      }
      if (onNote != null) {
        notes.forEach(onNote);
        if (read.unknownKeys.isNotEmpty) {
          onNote('auto group "${group.tag}": keys not kept by the model: '
              '${read.unknownKeys.join(', ')}');
        }
      }
      out.add(GroupEntry(group));
      continue;
    }
    if (_isChainRecord(r)) {
      final read = chainFromRecord(r, notes: notes);
      final chain = read.value;
      if (chain == null) {
        onCorrupt?.call(read.dropped!);
        out.add(OpaqueEntry(r, i));
        continue;
      }
      if (onNote != null) {
        notes.forEach(onNote);
        if (read.unknownKeys.isNotEmpty) {
          onNote('chain "${chain.tag}": keys not kept by the model: '
              '${read.unknownKeys.join(', ')}');
        }
      }
      out.add(ChainEntry(chain));
      continue;
    }
    // Цепочки папки (узлы `nodes[]` вида `chain`, форма лаунчера) — не
    // члены `FolderMember`: они встают в общий список цепочек сразу за своей
    // папкой, с её `id` в [SourceChain.folderId]. Кодек папки их не видит.
    final split = _splitFolderChains(r);
    final read = sourceFromRecord(split.record, notes: notes);
    final list = read.value;
    if (list == null) {
      onCorrupt?.call(read.dropped!);
      out.add(OpaqueEntry(r, i));
      continue;
    }
    if (onNote != null) {
      notes.forEach(onNote);
      if (read.unknownKeys.isNotEmpty) {
        onNote('${r['kind']} "${list.id}": keys not kept by the model: '
            '${read.unknownKeys.join(', ')}');
      }
    }
    out.add(ContainerEntry(list));
    for (final c in split.chains) {
      final cNotes = <String>[];
      final cRead = chainFromRecord(c, notes: cNotes);
      final chain = cRead.value;
      if (chain == null) {
        // Безымянная цепочка папки не адресуема — как у корневой записи,
        // причина в журнал; места в корне у неё нет, запись теряется только
        // при следующей перезаписи списка.
        onCorrupt?.call(cRead.dropped!);
        continue;
      }
      if (onNote != null) {
        cNotes.forEach(onNote);
        if (cRead.unknownKeys.isNotEmpty) {
          onNote('chain "${chain.tag}": keys not kept by the model: '
              '${cRead.unknownKeys.join(', ')}');
        }
      }
      out.add(ChainEntry(chain.copyWith(folderId: list.id)));
    }
  }
  return out;
}

/// Узлы-цепочки записи папки отдельно от остальных узлов. У записи другого
/// вида (или папки без цепочек) — запись как есть и пустой список.
({Map<String, dynamic> record, List<Map<String, dynamic>> chains})
    _splitFolderChains(Map<String, dynamic> r) {
  final nodes = r['nodes'];
  if (r['kind'] != 'folder' || nodes is! List) {
    return (record: r, chains: const []);
  }
  final chains = <Map<String, dynamic>>[];
  final rest = <Object?>[];
  for (final n in nodes) {
    if (n is Map && n['kind'] == kSourceKindChain) {
      chains.add(n.cast<String, dynamic>());
    } else {
      rest.add(n);
    }
  }
  if (chains.isEmpty) return (record: r, chains: const []);
  return (record: {...r, 'nodes': rest}, chains: chains);
}

Future<List<SourceEntry>> _getSourceEntries() async => _sourceEntriesOf(
      await _load(),
      onCorrupt: (e) => AppLog.I.warning('Skipping unreadable source record: $e'),
      onNote: _logStorageNoteOnce,
    );

/// §524 — записать список источников ЦЕЛИКОМ, в порядке [entries].
///
/// Единственный писатель `sources[]`: сопоставлять слоты не нужно, потому что
/// чужих записей в массиве не остаётся — все они в [entries].
/// [OpaqueEntry] едет своим сырым объектом, байт в байт.
Future<void> _writeEntries(List<SourceEntry> entries,
    {bool flush = true}) async {
  final data = await _load();
  data[kSourcesKey] = _sourceEntriesToRecords(entries);
  SettingsStorage._cache = data;
  if (flush) await _save();
}

/// Записи `sources[]` списка [entries] в его порядке. Цепочка с
/// [SourceChain.folderId] ложится узлом в `nodes[]` своей папки (после её
/// членов, в порядке списка), как у лаунчера; папки в списке нет (удалена) —
/// цепочка пишется корневой записью на своём месте и при следующем чтении
/// оказывается в корне, а не пропадает.
List<Map<String, dynamic>> _sourceEntriesToRecords(List<SourceEntry> entries) {
  final folderIds = {
    for (final e in entries)
      if (e case ContainerEntry(list: FolderServers(:final id))) id,
  };
  final folderChains = <String, List<Map<String, dynamic>>>{};
  for (final e in entries) {
    if (e case ChainEntry(:final chain)
        when chain.inFolder && folderIds.contains(chain.folderId)) {
      folderChains.putIfAbsent(chain.folderId, () => []).add(chainToRecord(chain));
    }
  }
  final out = <Map<String, dynamic>>[];
  for (final e in entries) {
    switch (e) {
      case ChainEntry(:final chain)
          when chain.inFolder && folderIds.contains(chain.folderId):
        break; // уже в `nodes[]` своей папки
      case ContainerEntry(list: final FolderServers f)
          when folderChains.containsKey(f.id):
        out.add(_withFolderChains(sourceToRecord(f), folderChains[f.id]!));
      case ContainerEntry(:final list):
        out.add(sourceToRecord(list));
      case ChainEntry(:final chain):
        out.add(chainToRecord(chain));
      case GroupEntry(:final group):
        out.add(linkGroupToRecord(group));
      case OpaqueEntry(:final record):
        out.add(record);
    }
  }
  return out;
}

Map<String, dynamic> _withFolderChains(
  Map<String, dynamic> folder,
  List<Map<String, dynamic>> chains,
) =>
    {
      ...folder,
      'nodes': [...(folder['nodes'] as List? ?? const []), ...chains],
    };

/// §524 — записать список источников как config-значимую правку (§113).
/// Отличие от [_writeEntries]: поднимает `configDirty`.
Future<void> _saveSourceEntries(List<SourceEntry> entries,
    {bool flush = true}) async {
  await _writeEntries(entries, flush: flush);
  SettingsStorage.markConfigDirty(); // §113
}

Future<List<ServerList>> _getServerLists() async => _serverListsOf(
      await _load(),
      onCorrupt: (e) => AppLog.I.warning('Skipping unreadable source record: $e'),
      onNote: _logStorageNoteOnce,
    );

/// Контейнеры документа хранения [doc]: живого файла, его снимка или блока
/// `storage` бэкапа — срез единого чтения [_sourceEntriesOf].
List<ServerList> _serverListsOf(
  Map<String, dynamic> doc, {
  void Function(Object error)? onCorrupt,
  void Function(String note)? onNote,
}) =>
    [
      for (final e
          in _sourceEntriesOf(doc, onCorrupt: onCorrupt, onNote: onNote))
        if (e is ContainerEntry) e.list,
    ];

/// §524 — переписать контейнеры, сохранив места и взаимный порядок остальных
/// родов. Фасад над [_writeEntries]: список читается целиком, контейнеры
/// заменяются составом [lists] по своим местам, лишние места снимаются, новые
/// записи встают в конец — сдвига соседей другого рода нет по построению.
Future<void> _saveServerLists(List<ServerList> lists,
        {bool flush = true}) async =>
    _writeEntries(
      _replaceKind<ContainerEntry>(
        await _getSourceEntries(),
        [for (final l in lists) ContainerEntry(l)],
      ),
      flush: flush,
    );

/// §524 — заменить в [all] записи рода [T] составом [ours], не двигая чужие.
///
/// Места рода [T] сопоставляются ПО КЛЮЧУ ([SourceEntry.sourceKey]), не по
/// позиции (§511 M1): место, чей ключ в [ours] есть, остаётся местом и
/// получает уцелевшие записи в порядке [ours] (так перестановка своего рода
/// пишется этой же функцией); место, чей ключ пропал, снимается целиком, и
/// соседи того же рода в него не съезжают. Записи [ours] с новыми ключами —
/// в конец списка.
///
/// Нужен фасадам `saveServerLists`/`setChains`, которые по историческим
/// причинам получают половину списка: у них на руках нет ответа, КАКОЕ из мест
/// своего рода освободилось. Единый писатель [_writeEntries] в этом не
/// нуждается — ему передают список целиком, и место каждой записи задано её
/// позицией в нём.
List<SourceEntry> _replaceKind<T extends SourceEntry>(
  List<SourceEntry> all,
  List<SourceEntry> ours,
) {
  final slotKeys = {
    for (final e in all)
      if (e is T) e.sourceKey,
  };
  final survivors = <SourceEntry>[];
  final fresh = <SourceEntry>[];
  for (final e in ours) {
    (slotKeys.contains(e.sourceKey) ? survivors : fresh).add(e);
  }
  final survivorKeys = {for (final e in survivors) e.sourceKey};
  final out = <SourceEntry>[];
  var next = 0;
  for (final e in all) {
    if (e is! T) {
      out.add(e);
    } else if (survivorKeys.contains(e.sourceKey) && next < survivors.length) {
      out.add(survivors[next++]);
    }
  }
  out
    ..addAll(survivors.skip(next))
    ..addAll(fresh);
  return out;
}

Future<List<String>> _getSourceKeys() async =>
    [for (final e in await _getSourceEntries()) e.sourceKey];

/// §524 — перестановка `sources[]`. [keys] — новый порядок записей
/// ([SourceEntry.sourceKey]): каждый ключ есть в списке ровно один раз и не
/// повторяется в [keys]; иначе no-op — состав списка эта операция не меняет.
///
/// Записи вне [keys] (нечитаемые, §141 P1.8c) остаются в своих слотах; слоты
/// записей из [keys] заполняются в порядке [keys] (§511 M2).
///
/// `false` — перестановка отвергнута, причина уходит в AppLog (§511 m4):
/// раньше отказ был тихим, и строка на экране просто отпрыгивала назад.
Future<bool> _reorderSources(List<String> keys) async {
  final entries = await _getSourceEntries();
  bool reject(String why) {
    AppLog.I.warning('reorderSources rejected: $why '
        '(keys=${keys.length}, records=${entries.length})');
    return false;
  }

  final want = keys.toSet();
  if (want.length != keys.length) return reject('duplicate key');
  final byKey = <String, SourceEntry>{};
  for (final e in entries) {
    final k = e.sourceKey;
    if (!want.contains(k)) continue;
    if (byKey.containsKey(k)) return reject('ambiguous record $k');
    byKey[k] = e;
  }
  if (byKey.length != keys.length) {
    return reject('unknown key ${want.difference(byKey.keys.toSet()).first}');
  }
  var next = 0;
  await _saveSourceEntries([
    for (final e in entries)
      want.contains(e.sourceKey) ? byKey[keys[next++]]! : e,
  ]);
  return true;
}

/// Объекты-записи массива [raw]; не объекты пропускаются.
List<Map<String, dynamic>> _recordsAt(Object? raw) => raw is List
    ? [
        for (final e in raw)
          if (e is Map<String, dynamic>)
            e
          else if (e is Map)
            e.cast<String, dynamic>(),
      ]
    : const [];

bool _isChainRecord(Map<String, dynamic> r) => r['kind'] == kSourceKindChain;

/// Фича 033 — `kind: auto` в КОРНЕ `sources[]` — группа из ссылок (в папке
/// тот же `kind` — член-группа, его читает кодек папки).
bool _isLinkGroupRecord(Map<String, dynamic> r) =>
    r['kind'] == kSourceKindLinkGroup;

/// Теги Направлений документа [doc] — для вида члена группы без `type`.
Set<String> _directionTagsOf(Map<String, dynamic> doc) => {
      for (final d in _recordsAt(doc['directions']))
        if (d['tag'] case final String tag) tag,
    };

/// Строки чтения записей в AppLog — каждая один раз за процесс: источники
/// перечитываются на каждом обращении, а расхождение живёт до следующей
/// записи.
final Set<String> _loggedStorageNotes = {};

void _logStorageNoteOnce(String note) {
  if (_loggedStorageNotes.add(note)) {
    AppLog.I.warning('SettingsStorage: $note');
  }
}

// §159 — `enabled_rules` API удалён (legacy-миграция в `custom_rules` снята).

// ---------------------------------------------------------------------------
// Enabled preset groups
// ---------------------------------------------------------------------------

Future<Set<String>> _getEnabledGroups() async {
  final data = await _load();
  final list = data['enabled_groups'] as List<dynamic>? ?? [];
  return list.map((e) => e.toString()).toSet();
}

Future<void> _saveEnabledGroups(Set<String> groups,
    {bool flush = true}) async {
  final data = await _load();
  data['enabled_groups'] = groups.toList();
  SettingsStorage._cache = data;
  SettingsStorage.markConfigDirty(); // §113
  if (flush) await _save();
}

// §159 — `rule_outbounds` API удалён (legacy-миграция в `custom_rules` снята).

// ---------------------------------------------------------------------------
// Custom rules (§030) — записи `rules[]` контракта 1.0 кодеком
// `models/codec/rule_record.dart` (§439). Per-app rules сюда же (поле
// `packages`), отдельного типа нет.
// ---------------------------------------------------------------------------

Future<List<CustomRule>> _getCustomRules() async =>
    _customRulesOf(await _load());

/// Правила документа хранения [doc] (живой файл или блок `storage` бэкапа).
///
/// Тело, которое типизированная модель не выражает, читается правилом вида
/// json (`unknownAsVerbatim`): в конфиг оно уходит как лежит.
///
/// [onCorrupt] задан — нечитаемая запись пропускается и уходит в него: так
/// читает превью бэкапа, которому чужой файл не должен ронять диалог. Не
/// задан — [FormatException] летит вызывающему: живое хранение не вправе
/// молча выкинуть правило, которое следующая запись стёрла бы с диска.
List<CustomRule> _customRulesOf(
  Map<String, dynamic> doc, {
  void Function(Object error)? onCorrupt,
}) {
  final out = <CustomRule>[];
  for (final r in _recordsAt(doc[kRulesKey])) {
    final read = ruleFromRecord(r, unknownAsVerbatim: true);
    final rule = read.value;
    if (rule != null) {
      out.add(rule);
    } else if (onCorrupt != null) {
      onCorrupt(read.dropped!);
    } else {
      throw FormatException('unreadable rule record: ${read.dropped}');
    }
  }
  return out;
}

/// json-правило с массивом — одна запись (правило из нескольких частей,
/// решение владельца 12.12.2026; раскладки «имя #2» нет).
///
/// §441 — `vars` правила-пресета пишутся по нормам Н2–Н4 против шаблона
/// ([normalizePresetRulesVars]): необъявленное имя и значение, равное
/// умолчанию, снимаются молча.
Future<void> _saveCustomRules(List<CustomRule> rules,
    {bool flush = true}) async {
  final decls = await loadRecordVarDecls();
  final data = await _load();
  data[kRulesKey] = [
    for (final r in normalizePresetRulesVars(rules, decls)) ruleToRecord(r),
  ];
  SettingsStorage._cache = data;
  SettingsStorage.markConfigDirty(); // §113
  if (flush) await _save();
}

// §229 — one-shot ремап preset_id (§228: `bittorrent-direct`→`bittorrent`,
// `private-ip-direct`→`private-ip`, `block_unknown`→`unknown-traffic`) удалён:
// §228 вышел в v2.10.0, обновившиеся юзеры давно отремаплены, код был мёртвым
// грузом. Guard-ключ `preset_ids_remapped` читателей не имеет и удаляется
// миграцией §439 (имя не переиспользовать). Пропустивший v2.10.0..v2.17.x
// получит «Preset not found» на трёх старых id (мягкая деградация: warning +
// дроп при сборке).

/// §159 — флаг «дефолтные пресеты уже засеяны» (fresh-install seed). Хранится
/// в том же storage-ключе `presets_migrated`, что и снятая legacy-миграция —
/// чтобы юзеры, уже прошедшие миграцию, НЕ получили повторный seed дефолтов.
Future<bool> _hasDefaultsSeeded() async {
  final data = await _load();
  return data['presets_migrated'] == true;
}

Future<void> _markDefaultsSeeded() async {
  final data = await _load();
  data['presets_migrated'] = true;
  // §578 — первый seed уже взял все дефолтные пресеты шаблона, поздние тоже.
  data[_kLatePresetsSeededKey] = kLateDefaultPresetIds.toList()..sort();
  SettingsStorage._cache = data;
  await _save();
}

/// §644 — первый seed дефолтов: пресеты шаблона с `default: true` добавляются
/// в правила один раз на установку (метка `presets_migrated`). Идёт в общем
/// пути хранилища — при старте приложения, перед сборкой конфига и на экране
/// маршрутов, а не только на экране: иначе Connect до первого открытия Routing
/// собирал конфиг без дефолтных пресетов. Пресет, уже лежащий в правилах
/// (импорт бэкапа, Debug API), не дублируется. `true` — список правил изменился.
///
/// Пресеты с `default_regions` (Ru, China) включаются по региону приложения на
/// этот момент; позже ни смена региона, ни обновление их не трогают.
Future<bool> _seedDefaultPresets(WizardTemplate? template) async {
  if (await _hasDefaultsSeeded()) return false;
  final WizardTemplate tpl;
  try {
    tpl = template ?? await TemplateLoader.load();
  } catch (e) {
    AppLog.I.warning('SettingsStorage: default presets not seeded, '
        'template unavailable: $e');
    return false;
  }
  final region = await UsageRegion.effective();
  final rules = _customRulesOf(await _load());
  final present = {
    for (final cr in rules)
      if (cr is CustomRulePreset) cr.presetId,
  };
  var added = false;
  for (final sr in tpl.selectableRules) {
    if (!sr.enabledByDefaultIn(region) || present.contains(sr.presetId)) {
      continue;
    }
    rules.add(selectableRuleToCustom(sr, tpl));
    added = true;
  }
  if (added) await _saveCustomRules(rules);
  await _markDefaultsSeeded();
  return added;
}

/// §578 — пресеты с `default: true`, добавленные в шаблон, когда у
/// пользователей уже было сохранённое состояние. Первый seed дефолтов
/// ([_markDefaultsSeeded]) идёт один раз на установку, и новый дефолтный
/// пресет до такого пользователя сам не доходит. Список только растёт.
const Set<String> kLateDefaultPresetIds = {
  'tailscale',
  'tunnel-ingress',
  'tunnel-routes',
};

/// §578 — ключ хранения: id из [kLateDefaultPresetIds], для которых разовый
/// шаг уже прошёл.
const String _kLatePresetsSeededKey = 'late_presets_seeded';

/// §578 — разовый шаг при чтении состояния: пресет из [kLateDefaultPresetIds]
/// добавляется в правила включённым с `num` шаблона, если дефолты уже были
/// засеяны (`presets_migrated`), пресета в правилах нет и шаблон объявляет его
/// `default: true`. id отмечается в [_kLatePresetsSeededKey] и больше не
/// добавляется: удалённый пользователем пресет не возвращается.
///
/// Свежая установка (дефолты ещё не засеяны) не трогается: первый seed
/// возьмёт пресет вместе с остальными дефолтами.
Future<bool> _seedLateDefaultPresets(WizardTemplate? template) async {
  final data = await _load();
  if (data['presets_migrated'] != true) return false;
  final done = <String>{
    ...(data[_kLatePresetsSeededKey] as List? ?? const []).whereType<String>(),
  };
  final pending = kLateDefaultPresetIds.difference(done);
  if (pending.isEmpty) return false;

  final WizardTemplate tpl;
  try {
    tpl = template ?? await TemplateLoader.load();
  } catch (e) {
    AppLog.I.warning('SettingsStorage: late presets not seeded, '
        'template unavailable: $e');
    return false;
  }
  final rules = _customRulesOf(data);
  final present = {
    for (final cr in rules)
      if (cr is CustomRulePreset) cr.presetId,
  };
  var added = false;
  for (final id in pending.toList()..sort()) {
    if (present.contains(id)) continue;
    SelectableRule? spec;
    for (final p in tpl.selectableRules) {
      if (p.presetId == id) {
        spec = p;
        break;
      }
    }
    if (spec == null || !spec.defaultEnabled) continue;
    final seeded = selectableRuleToCustom(spec, tpl);
    rules.add(CustomRulePreset(
      name: seeded.name,
      presetId: seeded.presetId,
      varsValues: seeded.varsValues,
      orderNum: spec.num,
    ));
    added = true;
    AppLog.I.info('SettingsStorage: default preset "$id" added once');
  }
  data[_kLatePresetsSeededKey] = ({...done, ...pending}.toList()..sort());
  SettingsStorage._cache = data;
  if (added) {
    await _saveCustomRules(rules);
  } else {
    await _save();
  }
  return added;
}

// ---------------------------------------------------------------------------
// §757 (контракт 1.1.182, TASKS_LXBOX §185) — разовая перезапись рукописных
// ссылок `rule_set` на прежние теги наборов собственных правил. Маркер
// `rule_set_tags_migrated`: голый `имя`, написанный пользователем ПОСЛЕ
// обновления как ссылка на свой набор, повторно не переписывается. Архив
// без маркера (до §757) после восстановления мигрирует заново.
// ---------------------------------------------------------------------------

Future<void> _migrateRuleSetTagRefsIfNeeded(WizardTemplate template) async {
  final data = await _load();
  if (data[kRuleSetTagsMigratedKey] == true) return;
  final route = template.config['route'];
  final sets = route is Map ? route['rule_set'] : null;
  final changed = migrateRuleSetTagRefs(
    data,
    takenTags: [
      if (sets is List)
        for (final rs in sets)
          if (rs is Map && rs['tag'] is String) rs['tag'] as String,
    ],
    presets: template.selectableRules,
    order: (rules) =>
        normalizeRuleOrder(rules, template.selectableRules, template),
  );
  data[kRuleSetTagsMigratedKey] = true;
  SettingsStorage._cache = data;
  if (changed > 0) SettingsStorage.markConfigDirty();
  await _save();
  AppLog.I.info('SettingsStorage: rule set tag references migration (§757): '
      '$changed reference(s) rewritten');
}

// ---------------------------------------------------------------------------
// Фича 033 (задача 782 W3) — разовое удаление узлов автовыбора папок в
// режиме «все узлы» (`storage_migration/folder_all_auto_nodes.dart`). Маркер
// `folder_all_auto_nodes_removed`: миграция идёт один раз на установку.
// ---------------------------------------------------------------------------

Future<void> _migrateFolderAllAutoNodesIfNeeded() async {
  final data = await _load();
  if (data[kFolderAllAutoNodesRemovedKey] == true) return;
  // Итоговые теги узлов до удаления — тем же пулом, что сборка (префикс и
  // уникализация); выключенная папка в пул не входит, её формы — запасные.
  final directions = await _getDirections();
  NodeLinkTargets pool() => computeNodeLinkPool(
        _serverListsOf(data),
        directions: directions,
        linkGroupTags: [
          for (final g in _linkGroupsOf(data))
            if (g.enabled) g.tag,
        ],
      );
  final poolBefore = pool();
  final removed = dropFolderAllNodesAutoNodes(data);
  data[kFolderAllAutoNodesRemovedKey] = true;
  SettingsStorage._cache = data;
  final notice = <Map<String, dynamic>>[];
  final logs = <String>[];
  if (removed.isNotEmpty) {
    SettingsStorage.markConfigDirty();
    // Форма тега, которая и после удаления называет живую цель (узел,
    // Направление, группа, цепочка, свёртка), не переводится: правило на неё
    // ссылается законно.
    final poolAfter = pool();
    final chainTags = {for (final c in _chainsOf(data)) c.tag};
    bool live(String t) =>
        !poolAfter.linkOfFinal(t).isRoot ||
        poolAfter.resolve(NodeLink(tag: t)).ok ||
        chainTags.contains(t);
    for (final r in removed) {
      final forms = {
        ...folderAutoNodeTagForms(r),
        ?poolBefore.finalOf(NodeLink(folderId: r.folderId, tag: r.tag)),
      }..removeWhere(live);
      // Ядро удаления Направления (задача 783): правила, переменные типа
      // `outbound` пресетов, route_final, DNS-серверы → vpn-1. NodeLink-ссылки
      // (detour, позиции цепочек, члены групп) разбирает сборка.
      final moved = forms.isEmpty
          ? (rules: 0, dnsServers: 0)
          : await _retargetOutboundRefs({for (final f in forms) f: 'vpn-1'});
      final detours = countFolderAutoDetourRefs(data, r, forms);
      logs.add('SettingsStorage: folder auto node "${r.tag}" (all nodes) '
          'removed from folder "${r.folder}" — replaced by link groups (782); '
          '${moved.rules} rule/route_final and ${moved.dnsServers} DNS server '
          'reference(s) moved to vpn-1 from ${forms.map((f) => '"$f"').join(', ')}'
          '${forms.isEmpty ? 'none' : ''}, $detours detour reference(s) left '
          'to the build');
      notice.add({
        'tag': r.tag,
        'folder': r.folder,
        'rules': moved.rules,
        'dns_servers': moved.dnsServers,
        'detours': detours,
      });
    }
    // Разовое уведомление на главной (`maybeShowFolderAutoNodesNotice`):
    // флаг устройства, в той же записи, что удаление.
    await SettingsStorage.setVar(
        SettingsStorage.folderAutoNodesNoticeVar, jsonEncode(notice),
        flush: false);
  }
  await _save();
  logs.forEach(AppLog.I.info);
}

Future<void> _markFolderAllAutoNodesMigrated() async {
  final data = await _load();
  if (data[kFolderAllAutoNodesRemovedKey] == true) return;
  data[kFolderAllAutoNodesRemovedKey] = true;
  SettingsStorage._cache = data;
  await _save();
}
