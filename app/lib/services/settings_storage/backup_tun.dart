part of '../settings_storage.dart';

// Backup snapshot (§031) + tun-apps split-tunneling (§046) для
// [SettingsStorage].
//
// Вынесено `part`'ом — та же библиотека, тот же доступ к `_load`/`_save`/
// `_cache`. Семантика storage-ключей идентична исходнику.

Future<Map<String, dynamic>> _dumpCache() async {
  final data = await _load();
  return jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
}

/// §159 — применить snapshot при импорте. Фильтр default-deny на ВХОДЕ:
/// top-level ∈ [SettingsStorage.allowedTopLevelKeys], подключи `vars` ∈
/// (app-флаги ∪ vars текущего template). Всё прочее отбрасывается и
/// возвращается в списке отброшенных (`dropped`) — caller логирует/показывает.
///
/// Закрывает оба входа в storage: UI-импорт бэкапа и Debug API
/// `POST /backup/import` (оба сходятся здесь). Экспорт (`_dumpCache`) НЕ
/// фильтруется — чистим только на входе.
///
/// `merge=false` (default) — replace целиком; `merge=true` — слияние §633
/// ([mergeStorageDoc]): добавляется то, чего у получателя нет, его записи и
/// значения остаются; итог — в [onMerged]. Фильтр применяется к обоим путям.
///
/// §413 — при `merge=false` ключи Debug API ([SettingsStorage.debugApiVarKeys]),
/// которых во входящем `vars` нет, переносятся из текущего стораджа. Экспорт
/// их по умолчанию не включает (категория «Debug config» выключена, токен —
/// секрет), и полная замена молча гасила Debug API устройства: порт и токен
/// уходили вместе со всем `vars`. «Ключа нет в файле» = «не трогать», а не
/// «сбросить». Ключ, который в файле есть, по-прежнему побеждает. §447 — так
/// же переносятся флаги стартовых промптов
/// ([SettingsStorage.startupPromptVarKeys]).
///
/// §599 — замена по категориям: [keepTopLevel] / [keepVar] — ключи, которые
/// замена НЕ трогает (у получателя остаются его значения, из снимка не
/// берутся). null — замена всего документа (Debug API без категорий).
Future<List<String>> _replaceRaw(
  Map<String, dynamic> snapshot, {
  bool merge = false,
  bool Function(String key)? keepTopLevel,
  bool Function(String varKey)? keepVar,
  void Function(StorageMergeStats stats)? onMerged,
  bool? noSubscriptions,
}) async {
  // 781 — замена и слияние меняют входы конфига. Флаг до записи: при
  // снятом `_save()` выровнял бы mtime конфига, и после смерти процесса
  // старый конфиг со старыми серверами считался бы свежим.
  SettingsStorage.markConfigDirty();
  final (:filtered, :dropped) = await _filterSnapshot(snapshot);

  if (!merge) {
    await _applyReplace(filtered,
        keepTopLevel: keepTopLevel, keepVar: keepVar);
    return dropped;
  }

  // §633 — Merge: добавляется то, чего у получателя нет; то, что есть, не
  // трогается (списки — по идентичности записи, скаляры — значение
  // получателя). Раньше здесь был upsert верхнего уровня: ключ файла целиком
  // заменял ключ получателя.
  final current = await _load();
  final stats = mergeStorageDoc(current, filtered,
      noSubscriptions: noSubscriptions,
      takeWhole: await _isFactoryRouting(current)
          ? kRoutingStorageKeys
          : const <String>{});
  SettingsStorage._cache = current;
  await _save();
  onMerged?.call(stats);
  return dropped;
}

/// §633 — что сделал бы Merge снимка [snapshot] с текущим документом, без
/// записи: тот же фильтр входа, слияние на копии.
Future<StorageMergeStats> _previewMergeRaw(
    Map<String, dynamic> snapshot) async {
  final (:filtered, dropped: _) = await _filterSnapshot(snapshot);
  final copy = await _dumpCache();
  return mergeStorageDoc(copy, filtered,
      takeWhole: await _isFactoryRouting(copy)
          ? kRoutingStorageKeys
          : const <String>{});
}

/// Маршрутизация документа [doc] — та, что лежит на только что установленном
/// телефоне: Направления, правила и пресеты, DNS-серверы, Tunnel apps,
/// выход по умолчанию, режим VPN и миксины не менялись. Тогда Merge берёт
/// категорию Routing из файла целиком (`takeWhole` у [mergeStorageDoc]).
///
/// Заводское состояние строится здесь же по шаблону приложения теми же
/// шагами, что посев при первом запуске. Любое отличие (правка
/// пользователя, набор старой версии, незнакомый ключ) — не заводская:
/// слияние идёт как обычно, ошибка в эту сторону ничего не теряет.
/// Сверку с настоящей новой установкой держит тест.
Future<bool> _isFactoryRouting(Map<String, dynamic> doc) async {
  final WizardTemplate t;
  final RecordVarDecls decls;
  try {
    t = await TemplateLoader.load();
    decls = await loadRecordVarDecls();
  } catch (_) {
    return false;
  }
  String canon(Object? v) => jsonEncode(_canonJson(v));

  // Направления — посев `_migrateDirectionsIfNeeded` и §612.
  final gt = t.groupTemplates;
  final varDefaults = {for (final v in t.vars) v.name: v.defaultValue};
  final hasAuto = gt.direction.include.contains('auto');
  final seeded = <String, dynamic>{
    'directions': [
      for (final dc in gt.defaultDirections)
        Direction.seedFromDefault(
          dc,
          gt.direction,
          enabled: dc.tag == 'vpn-1' ? true : dc.defaultEnabled,
          auto: hasAuto
              ? _seedAutoFromTemplate(gt.auto, varDefaults: varDefaults)
              : null,
        ).toJson(),
    ],
  };
  _migrateLeastTestToFailover(seeded);
  if (canon(doc['directions']) != canon(seeded['directions'])) return false;

  // Правила — посев дефолтных пресетов `_seedDefaultPresets`; `id` у
  // каждой установки свой.
  final rules = doc[kRulesKey];
  if (rules != null) {
    final region = await UsageRegion.effective();
    final expected = [
      for (final r in normalizePresetRulesVars([
        for (final sr in t.selectableRules)
          if (sr.enabledByDefaultIn(region)) selectableRuleToCustom(sr, t),
      ], decls))
        ruleToRecord(r)..remove('id'),
    ];
    if (rules is! List || rules.length != expected.length) return false;
    for (var i = 0; i < rules.length; i++) {
      final r = rules[i];
      if (r is! Map) return false;
      final mine = Map<String, dynamic>.of(r.cast<String, dynamic>())
        ..remove('id');
      if (canon(mine) != canon(expected[i])) return false;
    }
  }

  // DNS — ключа нет, пока списки не созданы (первая сборка конфига или экран
  // DNS); созданы — шаблонные серверы с их `enabled` в порядке шаблона плюс
  // включённые серверы пресетов, в правилах — включённые правила пресетов и
  // шаблонные правила с `enabled` шаблона.
  final dns = doc[kDnsKey];
  if (dns != null) {
    if (dns is! Map ||
        dns.keys.any((k) => k != kDnsServersKey && k != kDnsRulesKey)) {
      return false;
    }
    final dnsRules = dns[kDnsRulesKey];
    if (dnsRules != null) {
      if (dnsRules is! List) return false;
      final templateRuleOn = <String, bool>{
        for (final r in (t.dnsOptions['rules'] as List?) ?? const [])
          if (r is Map && r['name'] is String)
            r['name'] as String: r['enabled'] != false,
      };
      for (final r in dnsRules) {
        if (r is! Map) return false;
        final factory = switch (r['kind']) {
          'preset' => r['enabled'] == true,
          'template' => templateRuleOn[r['name']] == (r['enabled'] != false),
          _ => false,
        };
        if (!factory) return false;
      }
    }
    final servers = dns[kDnsServersKey];
    if (servers == null) return dnsRules != null && _restFactory(doc, t);
    if (servers is! List) return false;
    final expected = [
      for (final s in (t.dnsOptions['servers'] as List?) ?? const [])
        if (s is Map && (s['server'] as Map?)?['tag'] is String)
          {
            'kind': 'template',
            'tag': (s['server'] as Map)['tag'],
            'enabled': s['enabled'] != false,
          },
    ];
    final got = <Object?>[];
    for (final s in servers) {
      if (s is! Map) return false;
      if (s['kind'] == 'preset') {
        if (s['enabled'] != true) return false;
        continue;
      }
      if (s['kind'] != 'template') return false;
      got.add(s);
    }
    if (canon(got) != canon(expected)) return false;
  }

  return _restFactory(doc, t);
}

/// Остаток сверки [_isFactoryRouting]: выход по умолчанию, Tunnel apps,
/// режим VPN, миксины, legacy-ключ групп.
bool _restFactory(Map<String, dynamic> doc, WizardTemplate t) {
  bool absentOrEmpty(Object? v) =>
      v == null || (v is List && v.isEmpty) || (v is Map && v.isEmpty);
  final templateFinal = (t.config['route'] as Map?)?['final'];
  final routeFinal = doc['route_final'];
  if (routeFinal != null && routeFinal != templateFinal) return false;

  final tun = doc['tun_apps'];
  if (tun != null) {
    if (tun is! Map ||
        tun.keys.any((k) => k != 'mode' && k != 'packages')) {
      return false;
    }
    final mode = tun['mode'];
    if (mode != null && mode != 'off') return false;
    if (!absentOrEmpty(tun['packages'])) return false;
  }
  return doc['vpn_mode'] == null &&
      absentOrEmpty(doc[kMixinsKey]) &&
      absentOrEmpty(doc['enabled_groups']);
}

/// Канонический JSON для сверки: ключи по алфавиту на всех уровнях.
Object? _canonJson(Object? v) {
  if (v is Map) {
    final keys = v.keys.map((k) => k.toString()).toList()..sort();
    return {for (final k in keys) k: _canonJson(v[k])};
  }
  if (v is List) return [for (final e in v) _canonJson(e)];
  return v;
}

/// Вход снимка: миграция формы 2.23.2 и allowlist (default-deny). Возвращает
/// допущенный документ и отброшенные ключи — неизвестные и те, чьё значение не
/// из списка (031F).
Future<({Map<String, dynamic> filtered, List<String> dropped})>
    _filterSnapshot(Map<String, dynamic> snapshot) async {
  // Allowlist для vars: кодовые флаги ∪ имена vars из локального template
  // (template в бэкап не входит — резолвим против зашитого в APK, §159).
  final template = await TemplateLoader.load();

  // §439 §3.4 — снимок формы 2.23.2 мигрирует до allowlist'а. Входы бэкапа и
  // Debug API мигрируют раньше (им нужен отчёт); здесь это no-op, а вызов
  // страхует прочих вызывающих.
  final doc = jsonDecode(jsonEncode(snapshot)) as Map<String, dynamic>;
  final migration = migrateStorageDoc(
    doc,
    presetIdByDnsServerTag: presetIdsByDnsServerTag(template.selectableRules),
    subscriptionBodies: storageDocNeedsMigration(doc)
        ? await _subscriptionBodiesForMigration(doc)
        : const {},
    recordVars: RecordVarDecls.fromTemplate(template), // §441 — Н2–Н4
  );
  if (migration.info.isNotEmpty) {
    AppLog.I.info('replaceRaw: snapshot migrated to storage_version '
        '${storageDocVersion(migration.doc)} — ${migration.summary}');
  }
  if (migration.warnings.isNotEmpty) {
    AppLog.I.warning('replaceRaw: snapshot migration losses: '
        '${migration.warnings.join('; ')}');
  }
  final clean = migration.doc;
  canonicalizeTunStackIn(clean); // 815 — прежние имена стека из файла
  dropDuplicateDirectionsIn(clean); // копия, снятая в 2.27.4
  // 031F — чужое значение из файла не применяется: остаётся действующее или
  // умолчание, настройка уходит в список отброшенных.
  final refused = refuseForeignValues(clean, await _load(), template);

  final allowedVars =
      SettingsStorage.allowedVarKeys(template.vars.map((v) => v.name));

  final dropped = <String>[...refused];
  final filtered = <String, dynamic>{};
  for (final entry in clean.entries) {
    final key = entry.key;
    final value = entry.value;
    // §607 — зеркало тумблеров VPN не применяется из снимка и неизвестным
    // не считается.
    if (key == SettingsStorage.nativePrefsKey) continue;
    // Задача 083 — фильтры главной: свойство экрана, из снимка не берутся.
    if (key == SettingsStorage.homeFiltersKey) continue;
    // Отметка устройства: из снимка не берётся и неизвестной не считается.
    if (key == kMasqueRejectsRestoredKey) continue;
    // §611 — снятый ключ старого бэкапа: молча мимо, без предупреждения.
    if (SettingsStorage.retiredTopLevelKeys.contains(key)) continue;
    if (!SettingsStorage.allowedTopLevelKeys.contains(key)) {
      dropped.add(key);
      continue;
    }
    if (key == 'vars' && value is Map) {
      final outVars = <String, dynamic>{};
      for (final v in value.entries) {
        final vk = v.key.toString();
        if (allowedVars.contains(vk)) {
          outVars[vk] = v.value;
        } else if (!SettingsStorage.startupPromptVarKeys.contains(vk)) {
          // §600 — флаги стартовых промптов (свойство устройства, §447) из
          // файла не применяются и неизвестными не считаются.
          dropped.add('vars.$vk');
        }
      }
      filtered[key] = outVars;
    } else {
      filtered[key] = value;
    }
  }
  return (filtered: filtered, dropped: dropped);
}

/// Replace (§599): отмеченные категории — из [filtered], неотмеченные
/// ([keepTopLevel] / [keepVar]) и свойства устройства — у получателя.
Future<void> _applyReplace(
  Map<String, dynamic> filtered, {
  bool Function(String key)? keepTopLevel,
  bool Function(String varKey)? keepVar,
}) async {
  final current = await _load();
  final currentVars = current['vars'];
  // §599 — неотмеченные категории не трогаются: их ключи и подключи `vars`
  // берутся у получателя, снимок для них не читается.
  if (keepTopLevel != null) {
    filtered.removeWhere((k, _) => k != 'vars' && keepTopLevel(k));
    for (final entry in current.entries) {
      if (entry.key != 'vars' && keepTopLevel(entry.key)) {
        filtered[entry.key] = entry.value;
      }
    }
  }
  if (keepVar != null) {
    final outVars = (filtered['vars'] as Map<String, dynamic>?) ??
        <String, dynamic>{};
    outVars.removeWhere((k, _) => keepVar(k));
    if (currentVars is Map) {
      for (final v in currentVars.entries) {
        final vk = v.key.toString();
        if (keepVar(vk)) outVars[vk] = v.value;
      }
    }
    if (outVars.isNotEmpty) filtered['vars'] = outVars;
  }
  // §413 — Debug API устройства переживает замену, если файл о нём молчит
  // (в том числе при отмеченной категории Debug config без этих ключей).
  if (currentVars is Map) {
    final outVars = (filtered['vars'] as Map<String, dynamic>?) ??
        <String, dynamic>{};
    for (final k in const {
      ...SettingsStorage.debugApiVarKeys,
      ...SettingsStorage.startupPromptVarKeys, // §447
    }) {
      if (!outVars.containsKey(k) && currentVars.containsKey(k)) {
        outVars[k] = currentVars[k];
      }
    }
    if (outVars.isNotEmpty) filtered['vars'] = outVars;
  }
  // §607 — зеркало тумблеров VPN получателя переживает замену: без него
  // экраны до рестарта видели дефолты, а первая запись тумблера создавала
  // секцию из одного ключа (остальные при старте уезжали в native
  // дефолтами).
  final nativePrefs = current[SettingsStorage.nativePrefsKey];
  if (nativePrefs != null) {
    filtered[SettingsStorage.nativePrefsKey] = nativePrefs;
  }
  // Задача 083 — фильтры главной получателя переживают замену.
  final homeFilters = current[SettingsStorage.homeFiltersKey];
  if (homeFilters != null) {
    filtered[SettingsStorage.homeFiltersKey] = homeFilters;
  }
  if (current[kMasqueRejectsRestoredKey] == true) {
    filtered[kMasqueRejectsRestoredKey] = true;
  }
  // §611 — снятые ключи получателя переживают замену (их читает §612).
  for (final k in SettingsStorage.retiredTopLevelKeys) {
    if (current.containsKey(k)) filtered[k] = current[k];
  }
  SettingsStorage._cache = filtered;
  await _save();
}

Future<TunAppsConfig> _getTunApps() async {
  final data = await _load();
  final raw = data['tun_apps'];
  if (raw is Map<String, dynamic>) {
    final mode = raw['mode'];
    final packages = (raw['packages'] as List<dynamic>?)
            ?.whereType<String>()
            .toList() ??
        const <String>[];
    if (mode == SettingsStorage._tunAppsModeAllow ||
        mode == SettingsStorage._tunAppsModeDeny ||
        mode == SettingsStorage._tunAppsModeOff) {
      return TunAppsConfig(mode: mode as String, packages: packages);
    }
  }
  return const TunAppsConfig(
    mode: SettingsStorage._tunAppsModeOff,
    packages: <String>[],
  );
}

Future<void> _setTunApps(TunAppsConfig cfg, {bool flush = true}) async {
  if (!TunAppsConfig.isValidMode(cfg.mode)) {
    throw ArgumentError('tun_apps.mode must be off|allow|deny: ${cfg.mode}');
  }
  final dedup = <String>{};
  for (final p in cfg.packages) {
    final t = p.trim();
    if (t.isEmpty) continue;
    dedup.add(t);
  }
  final data = await _load();
  data['tun_apps'] = {
    'mode': cfg.mode,
    'packages': dedup.toList()..sort(),
  };
  SettingsStorage._cache = data;
  SettingsStorage.markConfigDirty(); // §113
  if (flush) await _save();
}

/// Typed wrapper over `tun_apps` storage shape (§046).
class TunAppsConfig {
  const TunAppsConfig({required this.mode, required this.packages});

  /// `"off"` | `"allow"` | `"deny"`.
  final String mode;
  final List<String> packages;

  /// §293 — валиден ли `mode` (единый источник для write-путей: storage-сеттер
  /// и Debug-handler; был инлайн-список в обоих).
  static bool isValidMode(String mode) =>
      mode == 'off' || mode == 'allow' || mode == 'deny';

  bool get isOff => mode == 'off';
  bool get isAllow => mode == 'allow';
  bool get isDeny => mode == 'deny';

  TunAppsConfig copyWith({String? mode, List<String>? packages}) =>
      TunAppsConfig(
        mode: mode ?? this.mode,
        packages: packages ?? this.packages,
      );

  Map<String, Object?> toJson() => {'mode': mode, 'packages': packages};
}
