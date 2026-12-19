import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:package_info_plus/package_info_plus.dart';

import '../models/custom_rule.dart';
import '../models/server_list.dart';
import '../models/source_chain.dart';
import 'app_log.dart';
import 'backup_merge.dart';
import 'json_clone.dart';
import 'record_vars.dart';
import 'settings_storage.dart';
import 'settings_storage_keys.dart';
import 'storage_migration/migrate_storage.dart';
import 'template_loader.dart';

/// Backup categories — параллельно с UI-toggle'ами в [BackupScreen].
/// Спека: docs/spec/tasks/040F-backup-restore-ui/spec.md
enum BackupCategory {
  serverLists,
  routing,
  appSettings,
  debugConfig,
  vpnSettings,
}

/// Top-level storage keys относящиеся к Routing категории.
///
/// §524 — `sources[]` СЮДА НЕ ВХОДИТ: весь список (включая цепочки) едет
/// категорией Server lists ([_filterStorage]). `storage_version` пишется при
/// любом наборе категорий.
const _topLevelRoutingKeys = {
  kRulesKey,
  'route_final',
  // §219/§221 — directions + guard миграции. КРИТИЧНО: без них backup/restore на
  // новом устройстве терял всю модель роутинг-Направлений §125 (directions в allowlist
  // restore, но забыт в export — асимметрия). directions_migrated нужен, чтобы
  // one-shot миграция не пере-сработала поверх восстановленных Направлений.
  'directions',
  'directions_migrated',
  // §612 — guard миграции режима автовыбора едет с Направлениями: архив без
  // него (до §612) после восстановления мигрирует заново.
  kUrltestModeMigratedKey,
  // §757 — guard перезаписи ссылок на теги наборов правил едет с правилами:
  // архив без него (до §757) после восстановления мигрирует заново.
  kRuleSetTagsMigratedKey,
  // 782 — guard разового удаления узлов «все узлы» папок едет с ним же;
  // архив без него восстановление всё равно помечает (узлы архива живут).
  kFolderAllAutoNodesRemovedKey,
  'enabled_groups', // §125 — DEPRECATED (legacy, читается только миграцией)
  'tun_apps',
  'vpn_mode',
  kDnsKey,
  kMixinsKey, // §704 — миксины итогового конфига
};

// §524 — КАТЕГОРИЯ ЭКСПОРТА ЦЕПОЧКИ: Server lists, наравне с одиночными и
// авто-серверами. Решение владельца 24.09: «в экспорте бэкапа категория
// Routing для цепочек — ошибка, они идут в серверы». До §524 цепочки ехали в
// Routing по доводу «цепочка — маршрут, а не набор серверов»; довод снят —
// цепочка такой же источник, как остальные, и в списке стоит с ними в одном
// ряду. Поэтому `sources[]` больше не режется по роду при фильтре категорий:
// весь ключ едет одной галкой, и разделявший его `_isChainRecord` удалён.
//
// ЧТЕНИЕ обратно совместимо: старый файл, где цепочки лежали в архиве с
// галкой Routing, читается по-прежнему — цепочки живут в том же ключе
// `sources[]`, и восстановление берёт их оттуда независимо от того, какой
// галкой их когда-то экспортировали. Формат файла не менялся (§524).


/// Top-level storage keys относящиеся к App settings (служебные timestamps,
/// UI-предпочтения, ping options, WARP-аккаунт).
const _topLevelAppKeys = {
  'ping_options',
  'last_global_update', // §593 — LEGACY: не пишется; едет в старых бэкапах
  'presets_migrated',
  'late_presets_seeded', // §578 — guard разового seed поздних пресетов
  'warp_account',
  'masque_account', // §130 — MASQUE-WARP аккаунт (ECDSA-ключи + endpoint)
  'interrupt_connections_on_switch', // §143 §9 — LEGACY: не пишется; едет в старых бэкапах
  'node_sort_mode',
  'node_manual_order',
  'profiler_retention_sec', // §219/§221 — окно Live-журнала (был в allowlist, не в export)
  'editor_magnifier', // §660 — лупа выделения редактора кода
  'editor_text_size', // §767 — поправка размера текста редактора кода
  'mixin_target_suggestions', // §704 — подсказки поля Target формы миксина
  'home_show_speed', // §800 — плашка ↑/↓ на главной: скорость или объём
  kNodeBudgetKey, // бюджет узлов приложения
};

/// Sub-keys внутри `vars` относящиеся к Debug API category.
/// Sensitive: token даёт полный доступ к app'у через HTTP API.
const _varDebugKeys = SettingsStorage.debugApiVarKeys;

/// Container распарсенного backup-файла. `storage` — содержимое
/// `lxbox_settings.json` целиком; `vpnSettings` — native-side VPN toggles.
///
/// §439 §3.4 — блок `storage` формы 2.23.2 и раньше мигрирует в форму 1.0 при
/// создании контейнера ([migrateStorageDoc]): превью, категорийный фильтр и
/// применение видят уже мигрированный блок. Отчёт — [storageMigration].
///
/// Источники, цепочки и правила блока `storage` читаются моделями через
/// репозиторий ([SettingsStorage.serverListsOf], [SettingsStorage.chainsOf],
/// [SettingsStorage.customRulesOf]) — тем же чтением, что живое хранение;
/// счётчики, разбивка и слияние идут на моделях. Документ целиком (`storage`)
/// остаётся для `replaceRaw`.
class BackupContents {
  /// [presetIdByDnsServerTag] — `ref` preset-серверов DNS при миграции блока
  /// (см. [presetIdsByDnsServerTag]); пусто — `ref` = тег.
  /// [subscriptionBodies] — тела подписок из `sub_cache` для перевода ссылок
  /// на их узлы (§439 п. 8, тот же словарь, что у `_load`).
  BackupContents({
    this.createdAt,
    this.sourceAppVersion,
    Map<String, dynamic>? storage,
    this.vpnSettings,
    Map<String, String> presetIdByDnsServerTag = const {},
    Map<String, String> subscriptionBodies = const {},
    RecordVarDecls recordVars = RecordVarDecls.none,
  }) : storageMigration = storage == null
            ? null
            : migrateStorageDoc(storage,
                presetIdByDnsServerTag: presetIdByDnsServerTag,
                subscriptionBodies: subscriptionBodies,
                recordVars: recordVars);

  final DateTime? createdAt;
  final String? sourceAppVersion;

  /// Итог миграции блока `storage`; null — блока нет.
  final StorageMigrationResult? storageMigration;

  /// Содержимое `lxbox_settings.json` в форме 1.0 (top-level keys: vars,
  /// sources, rules, dns, storage_version, tun_apps, и т.д.). null если в
  /// файле нет блока `storage`.
  Map<String, dynamic>? get storage => storageMigration?.doc;

  /// Native-side VPN system toggles. null если в файле нет блока
  /// `vpn_settings`.
  final Map<String, dynamic>? vpnSettings;

  /// Источники блока [storage]. Читаются один раз: разбор одиночного сервера
  /// перечитывает его тело, а превью спрашивает счётчики на каждой перерисовке.
  late final _EntitiesRead<ServerList> _serverLists =
      _readEntities(storage, SettingsStorage.serverListsOf);

  /// Правила блока [storage].
  late final _EntitiesRead<CustomRule> _rules =
      _readEntities(storage, SettingsStorage.customRulesOf);

  /// Цепочки блока [storage] (записи `kind: chain` в `sources[]`) — для
  /// merge-импорта категории Server lists (§524).
  late final _EntitiesRead<SourceChain> _chains =
      _readEntities(storage, SettingsStorage.chainsOf);

  /// Какие категории присутствуют в файле — для UI checkbox state'а.
  Set<BackupCategory> availableCategories() {
    final s = storage;
    return {
      // §524 — цепочки в категории Server lists вместе с остальными записями.
      if (_serverLists.count + _chains.count > 0) BackupCategory.serverLists,
      if (s != null && _hasAnyRouting(s)) BackupCategory.routing,
      if (s != null && _hasAnyApp(s)) BackupCategory.appSettings,
      if (s != null && _hasAnyDebug(s)) BackupCategory.debugConfig,
      if (vpnSettings != null && vpnSettings!.isNotEmpty)
        BackupCategory.vpnSettings,
    };
  }

  /// Counts для UI preview.
  int countFor(BackupCategory cat) {
    final s = storage ?? const <String, dynamic>{};
    return switch (cat) {
      BackupCategory.serverLists => _serverLists.count + _chains.count,
      BackupCategory.routing => _rules.count,
      BackupCategory.appSettings => () {
          final vars = s['vars'];
          if (vars is! Map) return 0;
          return vars.keys
              .where((k) => !_varDebugKeys.contains(k.toString()))
              .length;
        }(),
      BackupCategory.debugConfig => () {
          final vars = s['vars'];
          if (vars is! Map) return 0;
          return vars.keys
              .where((k) => _varDebugKeys.contains(k.toString()))
              .length;
        }(),
      BackupCategory.vpnSettings => vpnSettings?.length ?? 0,
    };
  }

  /// Опциональные «полезные при preview» детали — текущий final outbound.
  String? get routingFinalOutbound => storage?['route_final'] as String?;

  /// Сколько источников — подписки, сколько прочие (для UI-надписи). Битая
  /// запись считается прочей.
  ({int subs, int custom}) splitServerLists() {
    final subs =
        _serverLists.items.whereType<SubscriptionServers>().length;
    return (subs: subs, custom: _serverLists.count - subs);
  }

  static bool _hasAnyRouting(Map<String, dynamic> s) {
    // §524 — цепочки сюда больше не входят: их категория — Server lists.
    for (final k in _topLevelRoutingKeys) {
      final v = s[k];
      if (v is List && v.isNotEmpty) return true;
      if (v is Map && v.isNotEmpty) return true;
      if (v is String && v.isNotEmpty) return true;
    }
    return false;
  }

  static bool _hasAnyApp(Map<String, dynamic> s) {
    final vars = s['vars'];
    if (vars is Map) {
      for (final k in vars.keys) {
        if (!_varDebugKeys.contains(k.toString())) return true;
      }
    }
    for (final k in _topLevelAppKeys) {
      if (s[k] != null) return true;
    }
    return false;
  }

  static bool _hasAnyDebug(Map<String, dynamic> s) {
    final vars = s['vars'];
    if (vars is! Map) return false;
    for (final k in vars.keys) {
      if (_varDebugKeys.contains(k.toString())) return true;
    }
    return false;
  }
}

/// Сущности документа, прочитанные репозиторием: модели и ошибки битых
/// записей. Битая запись входит в [count] — превью показывает, сколько записей
/// в файле, а не сколько из них прочиталось.
typedef _EntitiesRead<T> = ({List<T> items, List<Object> corrupt});

extension<T> on _EntitiesRead<T> {
  int get count => items.length + corrupt.length;
}

_EntitiesRead<T> _readEntities<T>(
  Map<String, dynamic>? doc,
  List<T> Function(
    Map<String, dynamic> doc, {
    void Function(Object error)? onCorrupt,
  }) read,
) {
  final corrupt = <Object>[];
  final items = doc == null ? <T>[] : read(doc, onCorrupt: corrupt.add);
  return (items: items, corrupt: corrupt);
}

/// Результат применения import'а — используется UI для SnackBar'а.
class BackupApplyResult {
  const BackupApplyResult({
    this.serverListsApplied = 0,
    this.routingApplied = 0,
    this.appSettingsApplied = 0,
    this.debugConfigApplied = 0,
    this.vpnSettingsApplied = 0,
    this.merged = false,
    this.mergeKept = 0,
    this.droppedKeys = const [],
    this.errors = const [],
  });

  final int serverListsApplied;
  final int routingApplied;
  final int appSettingsApplied;
  final int debugConfigApplied;
  final int vpnSettingsApplied;

  /// §633 — импорт шёл в режиме Merge. Тогда `*Applied` — сколько записей и
  /// ключей добавлено (у получателя их не было), а [mergeKept] — сколько
  /// пропущено как уже существующие (осталось значение получателя).
  final bool merged;
  final int mergeKept;

  /// Сколько применено во всех категориях (для Merge — добавлено).
  int get totalApplied =>
      serverListsApplied +
      routingApplied +
      appSettingsApplied +
      debugConfigApplied +
      vpnSettingsApplied;

  /// §159 — ключи, отброшенные allowlist'ом при импорте (неизвестные top-level
  /// или `vars.<key>`). Пусто для «чистого» нашего бэкапа; непусто для
  /// чужеродного/устаревшего файла. UI показывает count исчезающим снэкбаром.
  final List<String> droppedKeys;

  /// 031F — сколько настроек не применено: [droppedKeys] без снятых ключей
  /// ([SettingsStorage.retiredVarKeys]), с которыми ничего не потеряно.
  int get settingsNotApplied => droppedKeys
      .where((k) => !(k.startsWith('vars.') &&
          SettingsStorage.retiredVarKeys.contains(k.substring(5))))
      .length;

  final List<String> errors;

  bool get hasErrors => errors.isNotEmpty;
}

/// Service-слой над export/import-логикой. UI ([BackupScreen]) использует
/// только это API; SettingsStorage и BoxVpnClient напрямую не дёргает.
///
/// Wire-format:
/// ```json
/// {
///   "app": "lxbox",
///   "kind": "backup",
///   "created_at": "...",
///   "source_app_version": "...",
///   "storage": { ...lxbox_settings.json целиком... },
///   "vpn_settings": { auto_start, keep_on_exit, background_mode,
///                     core_logs_enabled, allow_bypass, auto_redirect,
///                     memory_limit }
/// }
/// ```
///
/// Симметрично с HTTP `/backup/*` (см.
/// `lib/services/debug/handlers/backup.dart`).
class BackupService {
  const BackupService();

  /// Build JSON-string для export'а согласно [include]'у.
  Future<String> buildExport({required Set<BackupCategory> include}) async {
    final out = <String, dynamic>{
      'app': 'lxbox',
      'kind': 'backup',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };

    try {
      final info = await PackageInfo.fromPlatform();
      out['source_app_version'] = '${info.version}+${info.buildNumber}';
    } catch (_) {
      // PackageInfo может упасть в test environment — graceful skip.
    }

    final raw = await SettingsStorage.exportRaw();
    final filtered = filterStorageForExport(raw, include: include);
    if (filtered.isNotEmpty) {
      out['storage'] = filtered;
    }

    if (include.contains(BackupCategory.vpnSettings)) {
      out['vpn_settings'] = await _readVpnSettings();
    }

    return const JsonEncoder.withIndent('  ').convert(out);
  }

  /// Parse + validate import JSON. Throws [FormatException] на invalid format.
  Future<BackupContents> parseImport(String raw) async {
    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (e) {
      throw const FormatException(
          'Not a valid JSON file. Make sure you picked a LxBox backup file.');
    }

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backup root must be a JSON object.');
    }

    final app = decoded['app']?.toString();
    final kind = decoded['kind']?.toString();
    if (app != 'lxbox' || kind != 'backup') {
      throw const FormatException(
          'Not a LxBox backup file (missing or invalid app/kind markers).');
    }

    final storage = decoded['storage'];
    if (storage is! Map<String, dynamic>) {
      throw const FormatException(
          'Unsupported backup format. Re-export from a recent app version.');
    }

    DateTime? createdAt;
    final createdRaw = decoded['created_at']?.toString();
    if (createdRaw != null) {
      createdAt = DateTime.tryParse(createdRaw);
    }

    Map<String, dynamic>? vpn;
    final rawVpn = decoded['vpn_settings'];
    if (rawVpn is Map<String, dynamic>) {
      vpn = Map<String, dynamic>.from(rawVpn);
    }

    final legacy = storageDocNeedsMigration(storage);
    return BackupContents(
      createdAt: createdAt,
      sourceAppVersion: decoded['source_app_version']?.toString(),
      storage: storage,
      vpnSettings: vpn,
      presetIdByDnsServerTag: legacy
          ? await SettingsStorage.presetIdsForMigration()
          : const {},
      // §439 п. 8 — без тел подписок позиция цепочки на узел подписки
      // («PR DE-1») оставалась корневой ссылкой и не разрешалась на сборке.
      subscriptionBodies: legacy
          ? await SettingsStorage.subscriptionBodiesForMigration(storage)
          : const {},
      // §441 — Н2–Н4 у vars template-серверов DNS и пресетов.
      recordVars: legacy ? await loadRecordVarDecls() : RecordVarDecls.none,
    );
  }

  /// Apply import согласно [include] (юзер мог снять галочки в preview-dialog'е).
  /// `merge=true` — слияние (§633): добавляется то, чего у получателя нет, его
  /// записи и значения остаются (источники по `id`, цепочки по тегу; правила,
  /// Направления, DNS, Tunnel apps — по идентичности записи; скаляры и
  /// `vars` — значение получателя, см. [mergeStorageDoc]);
  /// `merge=false` — replace (§599): отмеченная категория заменяется целиком
  /// содержимым файла, неотмеченная не трогается.
  Future<BackupApplyResult> applyImport(
    BackupContents contents, {
    required bool merge,
    required Set<BackupCategory> include,
  }) async {
    final errors = <String>[];
    final droppedKeys = <String>[];
    var serverLists = 0;
    var routing = 0;
    var appS = 0;
    var debug = 0;
    var vpn = 0;
    var kept = 0;

    final raw = contents.storage;
    if (raw != null) {
      final migration = contents.storageMigration;
      if (migration != null && migration.migrated) {
        AppLog.I.info('Backup import: storage block migrated to '
            'storage_version ${storageDocVersion(migration.doc)}'
            '${migration.summary.isEmpty ? '' : ' — ${migration.summary}'}');
      }
      if (migration != null && migration.warnings.isNotEmpty) {
        AppLog.I.warning('Backup import: storage migration losses: '
            '${migration.warnings.join('; ')}');
      }

      // merge: источники дописываются по `id`, цепочки — по тегу, на моделях
      // (счётчики и ошибки битых записей); в документ для replaceRaw
      // `sources` не идёт (§439: цепочки и прочие источники — один ключ).
      Map<BackupCategory, MergeCount>? mergeCounts;
      final mergeServerLists =
          merge && include.contains(BackupCategory.serverLists);
      // §524 — цепочки идут той же галкой, что остальные записи списка.
      final mergeChains = mergeServerLists;
      final filtered = _filterStorage(raw, include: include);
      if (merge) filtered.remove(kSourcesKey);

      if (mergeServerLists) {
        for (final e in contents._serverLists.corrupt) {
          errors.add('Server list parse: $e');
        }
        try {
          final existing = await SettingsStorage.getServerLists();
          final ids = existing.map((e) => e.id).toSet();
          for (final list in contents._serverLists.items) {
            if (ids.add(list.id)) {
              existing.add(list);
              serverLists++;
            } else {
              kept++;
            }
          }
          if (serverLists > 0) await SettingsStorage.saveServerLists(existing);
        } catch (e) {
          errors.add('Server lists: $e');
        }
      } else if (include.contains(BackupCategory.serverLists)) {
        serverLists = contents.countFor(BackupCategory.serverLists);
      }

      if (mergeChains) {
        for (final e in contents._chains.corrupt) {
          errors.add('Chain parse: $e');
        }
        // §633 — цепочки дописываются по тегу: цепочка получателя с тем же
        // тегом остаётся его; тег, занятый его Направлением, пропускается
        // (два outbound с одним тегом сломали бы конфиг).
        if (contents._chains.items.isNotEmpty) {
          try {
            final chains = await SettingsStorage.getChains();
            final taken = {
              for (final c in chains) c.tag,
              for (final d in await SettingsStorage.getDirections()) d.tag,
            };
            var added = 0;
            for (final c in contents._chains.items) {
              if (taken.add(c.tag)) {
                chains.add(c);
                added++;
              } else {
                kept++;
              }
            }
            if (added > 0) await SettingsStorage.setChains(chains);
            serverLists += added;
          } catch (e) {
            errors.add('Chains: $e');
          }
        }
      }

      try {
        // §159 — replaceRaw применяет allowlist (default-deny) и возвращает
        // отброшенные ключи. Для нашего бэкапа пусто; для чужого/устаревшего —
        // непусто (логируем + покажем юзеру).
        // §599 — replace заменяет только отмеченные категории: ключи
        // неотмеченных остаются у получателя.
        final dropped = await SettingsStorage.replaceRaw(
          filtered,
          merge: merge,
          keepTopLevel: (k) {
            final cat = categoryOfTopLevelKey(k);
            return cat != null && !include.contains(cat);
          },
          keepVar: (vk) => !include.contains(categoryOfVarKey(vk)),
          onMerged: (stats) => mergeCounts = mergeCountsByCategory(stats),
        );
        droppedKeys.addAll(dropped);
        if (dropped.isNotEmpty) {
          AppLog.I.warning(
              'Backup import dropped ${dropped.length} key(s), unknown or '
              'with a value outside the list: '
              '${dropped.join(', ')}');
        }
      } catch (e) {
        errors.add('Storage: $e');
      }

      // §393 A2 — порядок restore→migrate. Легаси-пару `channels` уже
      // переименовала миграция блока; вызов держит seed и vpn-1 для архива без
      // Направлений. Идемпотентен — на новом архиве это дешёвый no-op.
      try {
        final template = await TemplateLoader.load();
        await SettingsStorage.migrateDirectionsIfNeeded(
          template.groupTemplates,
          varDefaults: {
            for (final v in template.vars) v.name: v.defaultValue,
          },
        );
      } catch (e) {
        errors.add('Directions migration: $e');
      }

      // §143 §9 — старый архив несёт снятый тумблер interrupt-on-switch:
      // переносим его в галки Направлений. ПОСЛЕ посева Направлений.
      try {
        await SettingsStorage.migrateInterruptOnSwitchIfNeeded();
      } catch (e) {
        errors.add('Interrupt-on-switch migration: $e');
      }

      // §757 — архив без маркера несёт ссылки на прежние теги наборов правил.
      try {
        await SettingsStorage.migrateRuleSetTagRefsIfNeeded(
            await TemplateLoader.load());
      } catch (e) {
        errors.add('Rule set tag references migration: $e');
      }

      // 782 — узлы автовыбора «все узлы» из архива не мигрируют: маркер
      // ставится, чтобы следующий старт их не удалил.
      try {
        await SettingsStorage.markFolderAllAutoNodesMigrated();
      } catch (e) {
        errors.add('Folder auto nodes marker: $e');
      }

      if (merge) {
        // §633 — для Merge счётчик категории — сколько добавлено.
        final m = mergeCounts ?? const <BackupCategory, MergeCount>{};
        routing = m[BackupCategory.routing]?.added ?? 0;
        appS = m[BackupCategory.appSettings]?.added ?? 0;
        debug = m[BackupCategory.debugConfig]?.added ?? 0;
        for (final c in m.values) {
          kept += c.kept;
        }
      } else {
        routing = contents.countFor(BackupCategory.routing);
        appS = contents.countFor(BackupCategory.appSettings);
        debug = contents.countFor(BackupCategory.debugConfig);
      }
      if (!include.contains(BackupCategory.routing)) routing = 0;
      if (!include.contains(BackupCategory.appSettings)) appS = 0;
      if (!include.contains(BackupCategory.debugConfig)) debug = 0;
    }

    if (include.contains(BackupCategory.vpnSettings) &&
        contents.vpnSettings != null) {
      vpn = await SettingsStorage.applyNativePrefsBackup(
        contents.vpnSettings!,
        onError: (key, e) => errors.add('vpn_settings.$key: $e'),
        onlyMissing: merge,
        onKept: (_) => kept++,
      );
    }

    return BackupApplyResult(
      serverListsApplied: serverLists,
      routingApplied: routing,
      appSettingsApplied: appS,
      debugConfigApplied: debug,
      vpnSettingsApplied: vpn,
      merged: merge,
      mergeKept: merge ? kept : 0,
      droppedKeys: droppedKeys,
      errors: errors,
    );
  }

  // §189 — делегируем единой сериализации NativePrefs (состав/дефолты/типы в
  // одном месте, см. settings_storage/native_prefs.dart). Wire-формат бэкапа
  // НЕ меняется — старые бэкапы импортируются.
  Future<Map<String, dynamic>> _readVpnSettings() =>
      SettingsStorage.exportNativePrefsBackup();

  /// §633 — превью Merge по категориям файла: сколько записей и ключей
  /// добавится и сколько уже есть у получателя. Считает то же слияние, что
  /// [applyImport] с `merge: true`, на копии — без записи.
  Future<Map<BackupCategory, MergeCount>> previewMerge(
      BackupContents contents) async {
    final out = <BackupCategory, MergeCount>{};
    final raw = contents.storage;
    if (raw != null) {
      final all = contents.availableCategories();
      final filtered = _filterStorage(raw, include: all)..remove(kSourcesKey);
      final stats = await SettingsStorage.previewMergeRaw(filtered);
      out.addAll(mergeCountsByCategory(stats));

      final servers = MergeCount();
      final ids = {
        for (final l in await SettingsStorage.getServerLists()) l.id,
      };
      for (final l in contents._serverLists.items) {
        if (ids.add(l.id)) {
          servers.added++;
        } else {
          servers.kept++;
        }
      }
      final taken = {
        for (final c in await SettingsStorage.getChains()) c.tag,
        for (final d in await SettingsStorage.getDirections()) d.tag,
      };
      for (final c in contents._chains.items) {
        if (taken.add(c.tag)) {
          servers.added++;
        } else {
          servers.kept++;
        }
      }
      out[BackupCategory.serverLists] = servers;
    }
    final vpnFile = contents.vpnSettings;
    if (vpnFile != null) {
      final mine =
          (await SettingsStorage.exportRaw())[SettingsStorage.nativePrefsKey];
      final vpnCount = MergeCount();
      for (final k in vpnFile.keys) {
        if (mine is Map && mine.containsKey(k)) {
          vpnCount.kept++;
        } else {
          vpnCount.added++;
        }
      }
      out[BackupCategory.vpnSettings] = vpnCount;
    }
    return out;
  }

  /// §633 — итог слияния документа по категориям бэкапа: списки Routing
  /// (правила, Направления, DNS, Tunnel apps) и скалярные ключи — по
  /// [categoryOfTopLevelKey] / [categoryOfVarKey].
  @visibleForTesting
  static Map<BackupCategory, MergeCount> mergeCountsByCategory(
      StorageMergeStats stats) {
    final out = {for (final c in BackupCategory.values) c: MergeCount()};
    void addTo(BackupCategory cat, MergeCount c) {
      out[cat]!.added += c.added;
      out[cat]!.kept += c.kept;
    }

    addTo(BackupCategory.serverLists, stats.sources);
    for (final c in [
      stats.rules,
      stats.directions,
      stats.dnsServers,
      stats.dnsRules,
      stats.tunApps,
      stats.mixins, // §704
    ]) {
      addTo(BackupCategory.routing, c);
    }
    BackupCategory? catOf(String key) => key.startsWith('vars.')
        ? categoryOfVarKey(key.substring('vars.'.length))
        : categoryOfTopLevelKey(key);
    for (final k in stats.addedKeys) {
      final cat = catOf(k);
      if (cat != null) out[cat]!.added++;
    }
    for (final k in stats.keptKeys) {
      final cat = catOf(k);
      if (cat != null) out[cat]!.kept++;
    }
    return out;
  }

  /// Suggested filename для export'а: `lxbox-backup-v{appver}-{YYYYMMDD-HHMM}.json`.
  ///
  /// §279 Phase 5 — timestamp в ИМЕНИ ФАЙЛА сознательно locale-invariant
  /// (machine-поверхность, спека §5): ручная композиция, не intl DateFormat.
  static Future<String> suggestedFilename() async {
    String appVersion = '0';
    try {
      final info = await PackageInfo.fromPlatform();
      appVersion = info.version;
    } catch (_) {}
    final now = DateTime.now();
    String pad(int n) => n.toString().padLeft(2, '0');
    final date =
        '${now.year}${pad(now.month)}${pad(now.day)}-${pad(now.hour)}${pad(now.minute)}';
    return 'lxbox-backup-v$appVersion-$date.json';
  }

  /// §599 — категория ключа верхнего уровня документа настроек; null — ключ
  /// вне категорий (`storage_version`, `vars` — у `vars` категория по
  /// подключу, см. [categoryOfVarKey]; неизвестные ключи).
  static BackupCategory? categoryOfTopLevelKey(String key) {
    if (key == kSourcesKey) return BackupCategory.serverLists;
    if (_topLevelRoutingKeys.contains(key)) return BackupCategory.routing;
    if (_topLevelAppKeys.contains(key)) return BackupCategory.appSettings;
    return null;
  }

  /// §599 — категория подключа `vars`: Debug API — Debug config, прочие —
  /// App settings (как в [_filterStorage]).
  static BackupCategory categoryOfVarKey(String varKey) =>
      _varDebugKeys.contains(varKey)
          ? BackupCategory.debugConfig
          : BackupCategory.appSettings;

  /// Filter storage map по category-toggles для ЗАПИСИ в архив. Visible for tests.
  @visibleForTesting
  static Map<String, dynamic> filterStorageForExport(
    Map<String, dynamic> raw, {
    required Set<BackupCategory> include,
  }) {
    return _filterStorage(raw, include: include);
  }

  /// Категорийный filter для top-level + vars subkeys по category-toggles
  /// (Server lists / Routing / App / Debug). Это UX-выбор юзера («что
  /// выгрузить / что применить»), НЕ защита от мусора.
  ///
  /// Используется на export-time (что записать в файл) и на import-time (что
  /// применить, если юзер снял галочки в preview). §159 — строгая чистка
  /// чужеродных/«мёртвых» ключей делается отдельно на ВХОДЕ в
  /// `SettingsStorage.replaceRaw` (allowlist default-deny); здесь else-ветки
  /// «unknown → куда-нибудь» нет.
  ///
  /// §439 — на импорте блок уже в форме 1.0 ([BackupContents] мигрирует его
  /// при разборе): легаси-ключей здесь не бывает.
  static Map<String, dynamic> _filterStorage(
    Map<String, dynamic> raw, {
    required Set<BackupCategory> include,
  }) {
    final wantServers = include.contains(BackupCategory.serverLists);
    final wantRouting = include.contains(BackupCategory.routing);
    final wantApp = include.contains(BackupCategory.appSettings);
    final wantDebug = include.contains(BackupCategory.debugConfig);

    final out = <String, dynamic>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key == kStorageVersionKey) {
        // Признак формы едет при любом наборе категорий: без него блок
        // читался бы как форма 2.23.2.
        out[key] = value;
      } else if (key == kSourcesKey) {
        // §524 — весь список едет одной категорией: цепочка — такая же
        // запись серверов, как одиночный и авто-сервер.
        if (value is List && wantServers) {
          out[key] = [for (final r in value) deepCloneJson(r)];
        }
      } else if (key == 'vars') {
        if (value is Map) {
          final filteredVars = <String, dynamic>{};
          for (final v in value.entries) {
            final vk = v.key.toString();
            final isDebug = _varDebugKeys.contains(vk);
            if (isDebug && wantDebug) {
              filteredVars[vk] = deepCloneJson(v.value);
            } else if (!isDebug && wantApp) {
              filteredVars[vk] = deepCloneJson(v.value);
            }
          }
          if (filteredVars.isNotEmpty) out[key] = filteredVars;
        }
      } else if (_topLevelRoutingKeys.contains(key)) {
        if (wantRouting) out[key] = deepCloneJson(value);
      } else if (_topLevelAppKeys.contains(key)) {
        if (wantApp) out[key] = deepCloneJson(value);
      }
      // §159 — НЕТ else-ветки «unknown → App settings». Категорийный фильтр
      // работает только по известным ключам; чистка чужеродного/«мёртвого»
      // мусора — строгий allowlist на ВХОДЕ (`SettingsStorage.replaceRaw`), а
      // не здесь. Все валидные top-level ключи перечислены в категориях выше
      // (route/app); новый ключ — добавить в нужную категорию + в
      // [SettingsStorage.allowedTopLevelKeys].
    }
    return out;
  }
}
