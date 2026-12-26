part of '../settings_storage.dart';

// §393 C2 / D1 — источники-цепочки для [SettingsStorage].
//
// Вынесено `part`'ом по образцу `directions.dart` — та же библиотека, тот же
// доступ к `_load`/`_save`/`_cache`, тот же паттерн read-весь-объект →
// mutate-copy → rewrite-atomically.
//
// ─── Где живёт цепочка ──────────────────────────────────────────────────────
//
// Цепочка — такой же источник, как подписка, одиночный сервер и папка: она
// стоит строкой в общем списке источников и перетаскивается наравне со всеми
// (директива оператора 24.08; так же у лаунчера). §439 / §509: хранение это
// повторяет — записи `kind: chain` лежат в `sources[]` среди остальных
// источников, место — индекс записи (BACKUP §4: порядок записей нормативен).
// Отдельного ключа и поля позиции нет.
//
// §524 — и МОДЕЛЬ теперь одна: супертип `SourceEntry` накрывает контейнеры
// (`ServerList`) и цепочки (`SourceChain`), единый писатель массива живёт в
// `sources_rules.dart` (`_writeEntries`). Этот файл остался ФАСАДОМ по роду
// цепочек: у цепочки своя идентичность (тег, а не uuid), свой гейт тега и свой
// heal позиций — CRUD-операции по цепочкам осмысленны сами по себе. Двух
// писателей над одним массивом больше нет, и `_spliceSourceKind` вместе с ними
// удалён: фасад читает список ЦЕЛИКОМ и отдаёт его целиком.
//
// Инвариант «позиция вправе сослаться только на цепочку ВЫШЕ» считается по
// взаимному порядку цепочек: сервер или подписка между двумя цепочками
// законны, ни одна ссылка от этого не ломается.

/// §393 D1 — цепочки в их взаимном порядке (порядок записей `sources[]`).
///
/// ПОРЯДОК НОРМАТИВЕН: цепочка вправе сослаться только на стоящую ВЫШЕ, и
/// этим исключены циклы между цепочками (канон `source_chain.schema.json`,
/// тот же приём, что `include` у Направлений).
Future<List<SourceChain>> _getChains() async => _chainsOf(
      await _load(),
      onCorrupt: (e) => AppLog.I.warning('Skipping unreadable chain record: $e'),
      onNote: _logStorageNoteOnce,
    );

/// Цепочки документа хранения [doc] (живой файл, снимок, блок `storage`
/// бэкапа) — срез единого чтения [_sourceEntriesOf] (§524). Запись без тега
/// не адресуема: причина уходит в [onCorrupt], сама запись остаётся в списке
/// непрозрачной.
List<SourceChain> _chainsOf(
  Map<String, dynamic> doc, {
  void Function(Object error)? onCorrupt,
  void Function(String note)? onNote,
}) =>
    [
      for (final e
          in _sourceEntriesOf(doc, onCorrupt: onCorrupt, onNote: onNote))
        if (e is ChainEntry) e.chain,
    ];

/// Записать цепочки в порядке [chains], не двигая места прочих источников.
/// Новая цепочка, которой не хватило места, встаёт в конец списка.
///
/// §524 — фасад над единым писателем [_writeEntries]: список читается целиком,
/// род `chain` заменяется составом [chains] ([_replaceKind]). Сопоставления
/// слотов по ключу больше нет — чужие записи писатель держит на руках.
Future<void> _setChains(List<SourceChain> chains, {bool flush = true}) async =>
    _saveSourceEntries(
      _replaceKind<ChainEntry>(
        await _getSourceEntries(),
        [for (final c in chains) ChainEntry(c)],
      ),
      flush: flush,
    );

/// Создать цепочку. [tag] — по умолчанию первый свободный `chain-N`
/// ([nextChainTag]).
///
/// Встаёт в конец общего списка источников: новая цепочка не может быть
/// чьей-то позицией (на неё ещё никто не ссылается), а сама вправе сослаться
/// на всё, что стоит выше, — то есть на весь существующий список.
///
/// Конфликт тега проверяется по ДВУМ спискам сразу — цепочек и Направлений:
/// одинаковый тег дал бы два outbound'а с одним именем, и ядро отвергло бы
/// конфиг целиком. Узлы подписок в проверку не входят намеренно: их теги
/// зависят от тела подписки и меняются при каждом обновлении, а коллизию с
/// ними разруливает аллокатор тегов билдера (тот же путь, что у Направлений,
/// §351 — узел-тёзка получает суффикс). Машинный код причины — в тексте
/// [StateError], как у [_addDirection].
Future<SourceChain> _addChain({String? tag}) async {
  final chains = (await _getChains()).toList();
  final wanted = await _requireFreeChainTag(tag, chains);
  final chain = SourceChain(tag: wanted, enabled: true);
  chains.add(chain);
  await _setChains(chains);
  return chain;
}

/// §393 D3 — общий гейт тега для создания цепочки: пустой / служебный / дубль
/// по цепочкам И Направлениям / тёзка чьего-либо `<tag>-auto`.
///
/// Вынесен из [_addChain], потому что тем же гейтом обязан пройти атомарный
/// `POST /chains` (§393 D3): он собирает полную запись ДО записи на диск и
/// не может позволить себе «создать, потом проверить».
Future<String> _requireFreeChainTag(String? tag, List<SourceChain> chains) async {
  final directions = await _getDirections();
  final used = [
    ...chains.map((c) => c.tag),
    ...directions.map((d) => d.tag),
    // Фича 033 — группы из ссылок делят корневое пространство тегов.
    ...(await _getLinkGroups()).map((g) => g.tag),
  ];
  final wanted = (tag ?? nextChainTag(used)).trim();
  final conflict = directionTagConflict(wanted, used);
  if (conflict != null) {
    throw StateError('chain tag "$wanted" rejected: $conflict');
  }
  return wanted;
}

/// §393 D3 — создать цепочку ЦЕЛИКОМ, одной операцией.
///
/// Отличие от [_addChain]: запись ложится на диск уже полной. Прежний
/// `POST /chains` создавал пустую запись, затем применял поля и валидировал —
/// и отказ (400) оставлял в storage пустой огрызок, которого пользователь не
/// просил. Здесь вызывающий валидирует [chain] ДО вызова, а storage делает
/// ровно одну запись: не прошло — не записалось.
///
/// Запись встаёт в конец общего списка источников.
Future<SourceChain> _createChain(SourceChain chain) async {
  final chains = (await _getChains()).toList();
  // Гейт возвращает тег ПОСЛЕ trim — записываем именно его, иначе на диск
  // легла бы одна форма тега, а проверялась другая (и `chain.tag` с пробелами
  // разошёлся бы с тем, на что ссылаются позиции).
  final wanted = await _requireFreeChainTag(chain.tag, chains);
  final created = SourceChain(
    tag: wanted,
    enabled: chain.enabled,
    hops: chain.hops,
    rewrite: chain.rewrite,
  );
  chains.add(created);
  await _setChains(chains);
  return created;
}

/// Обновить цепочку по [SourceChain.tag]. Throws, если тег не найден.
///
/// Позиция в общем списке НЕ меняется: правка маршрута — не перемещение
/// источника.
Future<void> _updateChain(SourceChain chain) async {
  final chains = (await _getChains()).toList();
  final i = chains.indexWhere((c) => c.tag == chain.tag);
  if (i < 0) throw StateError('chain not found: ${chain.tag}');
  // Папку меняет только перенос ([_moveChainToFolder]): редактор и Debug API
  // собирают цепочку заново и о папке не знают.
  chains[i] = chain.copyWith(
      folderId: chains[i].folderId, warnings: _keptVerdict(chains[i], chain));
  await _setChains(chains);
}

/// Вердикт ядра живёт, пока цепочка выключена и маршрут прежний (как у узла,
/// PARSING_PRINCIPLES §9.4): включили или изменили — запись стирается.
List<StoredWarning> _keptVerdict(SourceChain stored, SourceChain next) =>
    next.enabled ||
            next.copyWith(tag: stored.tag, enabled: true, folderId: '') !=
                stored.copyWith(
                    enabled: true, folderId: '', warnings: next.warnings)
        ? dropVerdict(stored.warnings)
        : stored.warnings;

Future<bool> _rejectChain(String tag, String reason) async {
  final chains = (await _getChains()).toList();
  final i = chains.indexWhere((c) => c.tag == tag);
  if (i < 0) return false;
  chains[i] = chains[i].copyWith(
    enabled: false,
    warnings: upsertVerdict(
        chains[i].warnings, StoredWarning.coreRejected(reason)),
  );
  await _setChains(chains);
  return true;
}

/// Перенести цепочку [tag] в папку [folderId] или в корень (`''`).
///
/// В папку — запись встаёт за этой папкой (после прочих её цепочек): там же
/// её место и при следующем чтении файла, где цепочка лежит в `nodes[]`
/// папки. В корень — место не меняется (цепочка папки и так стоит за
/// папкой), снимается только отметка. Имя цепочки не меняется (префикс папки
/// к цепочке не применяется), поэтому ссылки на неё переписывать не нужно.
///
/// [ChainMoveResult.blocked] — перенос сломал бы порядок: цепочка вправе
/// начинаться только с цепочки, стоящей выше. Тогда ничего не пишется.
Future<ChainMoveResult> _moveChainToFolder(String tag, String folderId) async {
  final entries = (await _getSourceEntries()).toList();
  final at = entries.indexWhere((e) => e is ChainEntry && e.chain.tag == tag);
  if (at < 0) throw StateError('chain not found: $tag');
  final chain = (entries[at] as ChainEntry).chain;
  if (chain.folderId == folderId) return ChainMoveResult.unchanged;
  final moved = ChainEntry(chain.copyWith(folderId: folderId));
  if (folderId.isEmpty) {
    entries[at] = moved;
  } else {
    entries.removeAt(at);
    var to = entries.indexWhere((e) =>
        e is ContainerEntry && e.list is FolderServers && e.list.id == folderId);
    if (to < 0) throw StateError('folder not found: $folderId');
    to++;
    while (to < entries.length &&
        entries[to] is ChainEntry &&
        (entries[to] as ChainEntry).chain.folderId == folderId) {
      to++;
    }
    entries.insert(to, moved);
  }
  final order = chainOrderViolation([
    for (final e in entries)
      if (e is ChainEntry) e.chain,
  ]);
  if (order != null) return ChainMoveResult.blocked(order);
  await _saveSourceEntries(entries);
  return ChainMoveResult.moved;
}

/// §609 — обновить цепочку, записанную под [oldTag], с переименованием в
/// [SourceChain.tag] у [chain]. Тег не изменился — ровно [_updateChain].
///
/// Запись меняется НА МЕСТЕ: слот `chain:<old>` в `sources[]` получает ключ
/// `chain:<new>`. Через [_setChains] нельзя: [_replaceKind] сопоставляет
/// места по ключу, новый ключ уехал бы в конец списка, и цепочки, которые
/// ссылаются на переименованную, оказались бы выше неё (`chain_hop_missing`).
///
/// Гейт тега — [_requireFreeChainTag] против цепочек (кроме самой) и
/// Направлений: свой старый тег свободен. В ТОЙ ЖЕ записи на диск ссылки со
/// старого тега переписываются на новый:
///   1. корневые позиции других цепочек;
///   2. `CustomRule.outbound`, переменные типа `outbound` пресета,
///      `route_final`;
///   3. корневые `overrideDetour` / `FolderMember.detour`;
///   4. DNS: `body.detour`, `vars.outbound`.
/// 2–4 из UI цепочку не выбирают, но через Debug API и бэкап могут её
/// содержать. In-memory зеркало detour-ссылок (п. 3) у контроллера ресинкает
/// вызывающий (`SubscriptionController.syncDetourRefsRetargeted`).
///
/// Возвращает записанную цепочку (тег — после trim).
Future<SourceChain> _renameChain(String oldTag, SourceChain chain) async {
  if (chain.tag == oldTag) {
    await _updateChain(chain);
    return chain;
  }
  final entries = await _getSourceEntries();
  final chains = [
    for (final e in entries)
      if (e is ChainEntry) e.chain,
  ];
  if (!chains.any((c) => c.tag == oldTag)) {
    throw StateError('chain not found: $oldTag');
  }
  final wanted = await _requireFreeChainTag(chain.tag, [
    for (final c in chains)
      if (c.tag != oldTag) c,
  ]);
  // Папку меняет только перенос, как в [_updateChain].
  final stored = chains.firstWhere((c) => c.tag == oldTag);
  final renamed = chain.copyWith(
      tag: wanted,
      folderId: stored.folderId,
      warnings: _keptVerdict(stored, chain));
  if (wanted == oldTag) {
    await _updateChain(renamed);
    return renamed;
  }
  final retarget = {oldTag: wanted};
  final out = <SourceEntry>[
    for (final e in entries)
      switch (e) {
        ChainEntry(:final chain) when chain.tag == oldTag =>
          ChainEntry(retargetChainHopRefs([renamed], retarget).single),
        ChainEntry(:final chain) =>
          ChainEntry(retargetChainHopRefs([chain], retarget).single),
        // Фича 033 — корневой член-узел группы идёт за цепочкой.
        GroupEntry(:final group) =>
          GroupEntry(retargetGroupRootNodeMembers(group, retarget)),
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

/// §393 D1 — переставить цепочки в их взаимном порядке, не двигая чужие
/// слоты. Смешение с подписками и серверами — [SettingsStorage.reorderSources].
Future<void> _reorderChains(List<SourceChain> chains) => _setChains(chains);

/// Удалить цепочку.
///
/// §393 D2 — ПОЗИЦИИ с тегом удалённой вычищаются из ОСТАЛЬНЫХ цепочек, сами
/// они остаются (директива оператора 24.08). Каскад рекурсивен только через
/// цепочки-позиции: удаление A убирает позицию A из B, а B живёт дальше.
///
/// Прежде ссылки не чистились вовсе, и цепочка с висячей позицией
/// деградировала целиком (`chain_hop_missing`). Директива поменяла границу:
/// ОСОЗНАННОЕ удаление источника пользователем — это высказывание про состав,
/// и маршрут переживает его укороченным. Последствия приняты явно:
///   • цепочка, упавшая ниже двух позиций, остаётся в storage, но не
///     эмитится (`chainEmitError` → `tooFewHops`) — чинит пользователь;
///   • цепочка 3+ хопов эмитится УКОРОЧЕННЫМ маршрутом.
/// Поэтому вычистка обязана быть ЗАМЕТНОЙ: счётчик уезжает вызывающему
/// ([ChainHealResult]) и показывается тем же механизмом, что rules/detours/
/// includes-heal (§202/§248).
///
/// Граница (решение оператора): пропажа узла при ОБНОВЛЕНИИ подписки сюда НЕ
/// попадает — там остаётся деградация билдера `chain_hop_missing`. Узел может
/// вернуться следующим обновлением, и фоновое событие не вправе молча резать
/// маршруты, которые пользователь написал руками.
///
/// Задача 790 — правила, `route_final` и DNS-серверы на цепочке переходят на
/// цель замены [to] (по умолчанию vpn-1), как у удаления группы (задача
/// 783). Допустимы только [deleteReplacementTags], иначе [ArgumentError]
/// до любой записи.
Future<ChainHealResult> _deleteChain(String tag, {String to = 'vpn-1'}) async {
  if (!deleteReplacementTags(await _getDirections(), tag).contains(to)) {
    throw ArgumentError.value(to, 'to', 'not a replacement target');
  }
  final chains = (await _getChains()).toList()..removeWhere((c) => c.tag == tag);
  final healed = clearChainHopRefs(chains, tag);
  await _setChains(healed.chains, flush: false);
  // Фича 033 (P5) — член-узел группы на удалённую цепочку снимается.
  await _dropLinkGroupRootNodeRefs(tag, flush: false);
  await _retargetOutboundRefs({tag: to});
  await _save();
  return healed;
}

/// §393 D2 — вычистить позиции-корневые ссылки на [tag] из ВСЕХ цепочек
/// storage.
///
/// Каскад удаления Направления; удаление самой цепочки идёт через
/// [_deleteChain], которому нужно ещё и убрать запись. Ссылки на узлы гасит
/// реестр ссылок (`node_link_registry.dart`).
///
/// Ничего не нашлось → ноль записей на диск: цепочек у большинства
/// пользователей нет вовсе.
Future<ChainHealResult> _healChainHops(String tag, {bool flush = true}) async {
  final chains = await _getChains();
  final healed = clearChainHopRefs(chains, tag);
  if (healed.positions == 0) return healed;
  await _setChains(healed.chains, flush: flush);
  return healed;
}
