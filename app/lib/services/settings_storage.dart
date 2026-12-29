import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:path_provider/path_provider.dart';

import '../models/background_mode.dart';
import '../models/codec/chain_record.dart';
import '../models/core_reject_verdict.dart';
import '../models/codec/link_group_record.dart';
import '../models/codec/dns_record.dart';
import '../models/codec/rule_record.dart';
import '../models/codec/source_record.dart';
import '../models/direction.dart';
import '../models/link_group.dart';
import '../models/node_link.dart';
import '../models/dns_ref.dart';
import '../models/source_chain.dart';
import '../models/source_entry.dart';
import '../models/memory_limit_setting.dart';
import '../models/mixin.dart';
import '../models/custom_rule.dart';
import '../models/parser_config.dart';
import '../models/server_list.dart';
import '../vpn/box_vpn_client.dart';
import 'app_log.dart';
import 'backup_merge.dart';
import 'config_dirty_check.dart';
import 'l10n/app_language_reconcile.dart';
import 'listed_values.dart' show refuseForeignValues;
import 'node_link_address.dart' show containerFinalForm;
import 'pending_group_picks.dart' show PendingGroupPicks;
import 'record_vars.dart';
import 'selectable_to_custom.dart';
import 'settings_storage_keys.dart';
import 'builder/node_link_pool.dart' show computeNodeLinkPool;
import 'builder/node_link_resolve.dart' show NodeLinkTargets;
import 'builder/rule_order.dart' show normalizeRuleOrder;
import 'storage_migration/duplicate_directions.dart';
import 'storage_migration/migrate_storage.dart';
import 'storage_migration/folder_all_auto_nodes.dart';
import 'storage_migration/rule_set_tag_refs.dart';
import 'settings_storage/node_link_registry.dart' show nodeLinkSourceName;
import 'subscription/http_cache.dart';
import 'automation/automation_sync.dart' show pushDirectionAutoTags;
import 'taildrop_tags_sync.dart' show pushTaildropTags;
import 'template_loader.dart';
import 'tun_stack.dart';
import 'usage_region.dart';
import 'warp/masque_account.dart';
import 'warp/warp_account.dart';

part 'settings_storage/io.dart';
part 'settings_storage/draft.dart';
part 'settings_storage/vars.dart';
part 'settings_storage/sources_rules.dart';
part 'settings_storage/directions.dart';
part 'settings_storage/mixins.dart';
part 'settings_storage/chains.dart';
part 'settings_storage/link_groups.dart';
part 'settings_storage/network.dart';
part 'settings_storage/backup_tun.dart';
part 'settings_storage/vpn_mode.dart';
part 'settings_storage/warp.dart';
part 'settings_storage/native_prefs.dart';
part 'settings_storage/home_filters.dart';

/// Persistent storage for user settings: vars, proxy sources, enabled rules.
///
/// **Convention для list getters**: возвращаем **growable** list (`toList()`)
/// чтобы caller'ы могли делать `removeWhere`/`add` для optimistic UI update
/// (особенно в setState callbacks — иначе silent `UnsupportedError`).
/// Если нужна read-only гарантия — caller оборачивает в `UnmodifiableListView`.
/// `toList(growable: false)` приводил к Phase 3 bug в `wifi_history` Pick
/// saved sheet (см. commit `04ba3ce` follow-up).
///
/// **Структура файла**: реализация разнесена `part`'ами по доменам (та же
/// библиотека, тот же класс, идентичный доступ к приватным статикам):
///   • `io.dart`           — atomic load/save/recovery (§072) + кэш-инфра
///   • `vars.dart`         — vars-домен + var-backed feature-флаги
///   • `sources_rules.dart`— источники `sources[]`, enabled groups, правила
///   • `chains.dart`       — цепочки в `sources[]` (§509 — слоты, не хвост)
///   • `network.dart`      — route final, DNS `dns{}`, ping-options
///   • `backup_tun.dart`   — backup snapshot (§031) + tun-apps (§046)
class SettingsStorage {
  SettingsStorage._();

  static const _fileName = 'lxbox_settings.json';
  static const _bakSuffix = '.bak';
  static const _tmpSuffix = '.tmp';
  // §141 P1.5 — монотонный суффикс tmp-файлов. Два перекрывающихся `_save()`
  // раньше писали в ОДИН фиксированный `.tmp` и оба делали `tmp.rename(main)`;
  // второй rename бросал `PathNotFoundException` (первый уже консумировал tmp)
  // как unhandled async. Уникальный per-write tmp (эталон — HttpCache._tmpSeq)
  // развязывает их: каждый save renamуется из своего файла. Last-writer-wins
  // на main безвреден — оба пишут консистентный снимок общего `_cache`.
  static int _tmpSeq = 0;
  static Map<String, dynamic>? _liveCache;

  /// Настройки в памяти: в зоне [SettingsDraft] — его копия.
  static Map<String, dynamic>? get _cache =>
      SettingsDraft._current?._doc ?? _liveCache;
  static set _cache(Map<String, dynamic>? v) {
    final draft = SettingsDraft._current;
    if (draft != null && v != null) {
      draft._doc = v;
    } else {
      _liveCache = v;
    }
  }

  static Future<void>? _pendingSave;
  // §751 — все незавершённые `_atomicSave` (их бывает несколько: `_save()`
  // зовут fire-and-forget, `_pendingSave` хранит только последнюю). Нужно
  // тестам — дождаться записей перед удалением временного каталога.
  static final Set<Future<void>> _savesInFlight = {};

  // ---------------------------------------------------------------------------
  // §113 — config-dirty флаг живёт здесь (в объекте, где меняются настройки),
  // а не на SubscriptionController. `configDirty` контроллера — делегат сюда,
  // так что все существующие read/write-сайты работают без правок.
  //
  // Поднимается автоматически config-значимыми сейверами (`markConfigDirty`):
  // типизированные сейверы целиком, `setVar` — только для config-vars из
  // [_configVarKeys]. Снимается успешной пересборкой (контроллер ставит
  // `configDirty = false`). При снятом флаге `_save()` выравнивает mtime
  // конфига (`ConfigDirtyCheck.touchConfig`) — см. §113 spec.
  // ---------------------------------------------------------------------------
  /// Текущее значение config-dirty (sync). Читают home/контроллер/debug;
  /// пересборка ставит false; bootstrap mtime-compare и узловые правки — true.
  /// Config-значимые сейверы поднимают его через [markConfigDirty].
  static bool get configDirty =>
      SettingsDraft._current?._dirty ?? _configDirty;
  static bool _configDirty = false;

  /// §667 Р5 — поколение dirty: растёт на КАЖДОМ `configDirty = true`, не
  /// только на переходе false→true. `generateConfig` запоминает его на входе
  /// и гасит флаг лишь при равенстве на выходе: правка любого источника
  /// (Routing, var, тумблер, состав), сделанная под летящей пересборкой, в
  /// тот конфиг не попала и флаг переживает её по построению.
  static int get configDirtyGeneration =>
      SettingsDraft._current?._generation ?? _configDirtyGeneration;
  static int _configDirtyGeneration = 0;

  /// Настройки сборки записали, кто бы ни писал: экран, AI-чат, Debug API.
  /// Проба на копии сюда не попадает, пока копия не стала настройками.
  static final configWrites = ValueNotifier<int>(0);
  static const _selfWriteZoneKey = #lxboxConfigDirtySelfWrite;

  /// §667 Р5 — записи самой пересборки (сиды пресетов §644/§578, DNS-листы
  /// в `buildConfig`, `generatedVars`: clash-секрет и §419-heal резолверов)
  /// входы конфига не меняют: собранный конфиг уже содержит записанное.
  /// Подъём флага из [body] и всей его async-цепочки поколение не двигает.
  /// Граница — Dart-зона, а не время: записи сборки идут вперемешку с
  /// дисковым I/O, и правка пользователя, прилетевшая из UI в это окно,
  /// выполняется в своей зоне — её подъём считается, как положено.
  static Future<T> withoutDirtyBump<T>(Future<T> Function() body) =>
      runZoned(body, zoneValues: {_selfWriteZoneKey: true});

  // ---------------------------------------------------------------------------
  // §515 — окно смены слота Workspaces
  // ---------------------------------------------------------------------------
  static const _sceneOwnerZoneKey = #lxboxSceneOwner;

  /// Видит каждую запись настроек в зоне того, кто пишет: AI-чат отличает
  /// правки человека посреди пачки от своих.
  static void Function(Map<String, dynamic> settings)? saveObserver;

  /// Правка на экране с отложенной записью: в памяти она уже есть, а на диск
  /// ляжет позже и, может быть, чужой записью.
  static void Function()? editObserver;

  static bool _writesHeld = false;

  /// §515 — [body] пишет от имени владельца сцены (`HomeScreen` и его
  /// контроллеры). Как только [isLive] вернёт `false` (слот сменился или
  /// идёт смена), любое чтение хранилища внутри [body] и всей его
  /// async-цепочки бросает [StaleSceneOwnerError] — до мутации `_cache`.
  /// Код вне зоны (импорт бэкапа, Debug API, тапы UI) не затронут.
  static Future<T> runAsSceneOwner<T>(
          bool Function() isLive, Future<T> Function() body) =>
      runZoned(body, zoneValues: {_sceneOwnerZoneKey: isLive});

  static bool get _sceneOwnerRetired {
    final isLive = Zone.current[_sceneOwnerZoneKey];
    return isLive is bool Function() && !isLive();
  }

  /// §515 — на время копирования файлов слота `_save()` не пишет: `_cache`
  /// держит прежний слот, и запись легла бы поверх файлов цели. Дожидается
  /// записей, начатых раньше (`unawaited`), — иначе их rename пришёлся бы
  /// на сцену уже после копирования.
  static Future<void> holdWritesForSceneSwap() async {
    _writesHeld = true;
    while (_savesInFlight.isNotEmpty) {
      try {
        await Future.wait(_savesInFlight.toList());
      } catch (_) {
        // Ошибку записи получает тот, кто её начал; здесь важно, что она
        // закончилась.
      }
    }
  }

  /// §515 — снять удержание. [dropCache] — сцена сменилась (или копирование
  /// оборвалось): снимок прежнего слота в памяти выбрасывается, следующее
  /// чтение идёт с диска. Снимать до шагов перечитывания: они пишут законно.
  static void releaseWritesAfterSceneSwap({required bool dropCache}) {
    if (dropCache) _cache = null;
    _writesHeld = false;
  }

  /// §338 (инспекция) — переход false→true логируется с caller-фреймами:
  /// 25+ сайтов поднимают флаг, и «кто зажёг синюю плашку» иначе не выяснить
  /// на устройстве. Только переход (не каждый повторный set) и только на
  /// правках настроек — StackTrace здесь дёшев.
  static set configDirty(bool v) {
    final draft = SettingsDraft._current;
    if (draft != null) {
      if (v && Zone.current[_selfWriteZoneKey] != true) {
        draft._generation++;
        draft._changesConfig = true;
        draft._dirtyVisible = true;
      }
      if (!v) draft._dirtyVisible = false;
      draft._dirty = v;
      return;
    }
    if (v && !_configDirty) {
      final frames = StackTrace.current.toString().split('\n');
      final caller = frames
          .skip(1)
          .take(3)
          .map((f) => f.replaceAll(RegExp(r'\s+'), ' ').trim())
          .join(' ← ');
      AppLog.I.debug('configDirty ↑ $caller');
    }
    if (v && Zone.current[_selfWriteZoneKey] != true) _configDirtyGeneration++;
    if (v && SettingsDraft._current == null) configWrites.value++;
    if (!v) {
      _configDirtyVisible = false;
    } else if (Zone.current[_selfWriteZoneKey] != true &&
        Zone.current[_sourceContentZoneKey] != true) {
      _configDirtyVisible = true;
    }
    _configDirty = v;
  }

  /// 801 — флаг поднят не только загрузкой подписки: правка человека,
  /// mtime-проверка старта, сбой сборки. Плашка «Settings changed» и подсветка
  /// ⟳ на главной идут за ним; гейты пересборки — за [configDirty].
  static bool get configDirtyVisible {
    final draft = SettingsDraft._current;
    return draft != null
        ? draft._dirty && draft._dirtyVisible
        : _configDirty && _configDirtyVisible;
  }

  static bool _configDirtyVisible = false;

  static const _sourceContentZoneKey = #lxboxConfigDirtySourceContent;

  /// 801 — [body] — обновление содержимого источника (загрузка подписки,
  /// скачивание набора правил): подъём флага из неё и всей её async-цепочки
  /// тихий (плашки нет), гейты пересборки работают как прежде. Правка из UI
  /// в это окно идёт в своей зоне и видна, как положено.
  static Future<T> asSourceContentUpdate<T>(Future<T> Function() body) =>
      runZoned(body, zoneValues: {_sourceContentZoneKey: true});

  /// 801 — тихий флаг сделать видимым (сборка упала — плашка остаётся
  /// единственным сигналом).
  static void revealConfigDirty() {
    if (_configDirty) _configDirtyVisible = true;
  }

  /// Действие за пределами настроек (файл, служба VPN, экран): сразу, а в
  /// зоне [SettingsDraft] — когда копия станет настройками.
  static void afterCommit(void Function() action) {
    final draft = SettingsDraft._current;
    if (draft == null) return action();
    (draft._building ? draft._afterBuild : draft._after).add(action);
  }

  /// Идёт проба правки на копии настроек ([SettingsDraft]).
  static bool get inDraft => SettingsDraft._current != null;

  /// Помечает конфиг грязным. Зовётся из config-значимых сейверов.
  static void markConfigDirty() => configDirty = true;

  /// §113 — template-`@var`, реально подставляемые в `config`
  /// (`wizard_template.json`), минус машинно-генерируемые `clash_api`/
  /// `clash_secret` (выходы сборки, не пользовательский ввод). Запись любого
  /// из этих var через `setVar` → авто-dirty.
  ///
  /// §604 — ВСЕ переменные секций шаблона (`sections[].vars[].name`), не только
  /// подставляемые в `config` через `@var`: `tls_fragment*`, `urltest_*` и
  /// прочие сборка читает сама. Гард `settings_storage_config_vars_test`
  /// сверяет список с шаблоном.
  @visibleForTesting
  static const configVarKeys = _configVarKeys;

  /// Из переменной [name] собирается конфиг.
  static bool isConfigVar(String name) => _configVarKeys.contains(name);

  static const _configVarKeys = <String>{
    'auto_detect_interface',
    'certificate_store',
    'direct_connect_timeout',
    'dns_cache_capacity',
    'dns_default_domain_resolver',
    'dns_final',
    'dns_optimistic',
    'dns_resolver_no_stale',
    'dns_store_cache',
    'dns_strategy',
    'ipv6_enabled',
    'log_level',
    'masque_idle_timeout',
    'mtu_align',
    'proxy_auth',
    'proxy_listen',
    'proxy_pass',
    'proxy_port',
    'proxy_type',
    'proxy_user',
    'resolve_enabled',
    'route_address_enable',
    'sniff_guard_persist',
    'sniff_guard_quic',
    'sniff_guard_sni_mismatch',
    'sniff_guard_tls',
    'sys_proxy',
    'sys_proxy_port',
    'tls_fragment',
    'tls_fragment_fallback_delay',
    'tls_mixed_case_sni',
    'tls_record_fragment',
    'tun_address',
    'tun_address6',
    'tun_auto_route',
    'tun_mtu',
    'tun_name',
    'tun_route_exclude',
    'tun_stack',
    'tun_strict_route',
    'urltest_interval',
    'urltest_tolerance',
    'urltest_url',
    'vpn_mode',
    'wg_build_max',
    'wg_connected_socket',
    'wg_idle_suspend',
    'wg_idle_suspend_reachable',
    'wg_lazy_build',
  };

  // ---------------------------------------------------------------------------
  // §159 — Import allowlist (default-deny). Фильтр на ВХОДЕ данных в storage
  // (`replaceRaw` — UI-импорт бэкапа + Debug API `POST /backup/import`): всё, что
  // не в allowlist, отбрасывается. Экспорт НЕ фильтруется — «что записали, то и
  // отдаём». Единственная машинерия чистки мусора/«мёртвых» ключей: legacy
  // DENY-`.remove()` и one-shot миграции удалены (см. spec/tasks/159).
  // ---------------------------------------------------------------------------

  /// §611 — снятые top-level ключи: в бэкап не пишутся, при импорте старого
  /// бэкапа молча пропускаются (не считаются неизвестными, в `dropped` не
  /// идут). Значение в сторадже получателя переживает и замену; миграция
  /// §612 (`urltest_passive_check` → режим авто-групп) его читает и снимает.
  static const retiredTopLevelKeys = <String>{'urltest_passive_check'};

  /// Валидные top-level ключи `lxbox_settings.json`. Полный закрытый список —
  /// все имена известны. `vars` — контейнер, его содержимое фильтруется
  /// отдельно через [allowedVarKeys]. Источник правды: STORAGE.md.
  static const allowedTopLevelKeys = <String>{
    kStorageVersionKey, // §439 — признак формы документа
    'vars',
    kSourcesKey, // §439 — источники, хвостом цепочки (§393 C2)
    kRulesKey,
    kDnsKey,
    kMixinsKey, // §704 — миксины итогового конфига
    'ping_options',
    'route_final',
    'enabled_groups', // §125 — DEPRECATED (читается только миграцией; safe-мусор)
    'directions', // §125/§393 — Направления роутинга (template→storage)
    'directions_migrated', // §125/§393 — guard one-shot миграции
    kUrltestModeMigratedKey, // §612 — guard миграции least_test → failover
    kRuleSetTagsMigratedKey, // §757 — guard перезаписи ссылок на теги наборов
    kPresetNamesFullKey, // guard замены коротких имён пресета полными
    kFolderAllAutoNodesRemovedKey, // 782 — guard удаления «все узлы» в папках
    // §393 A2 — легаси-пары `channels`/`channels_migrated` в allowlist НЕТ
    // намеренно: её переименовывает миграция формы (§439, `migrateStorageDoc`)
    // и в файле на диске, и в снимке `replaceRaw` до allowlist'а.
    'tun_apps',
    'vpn_mode',
    'warp_account',
    'masque_account', // §130/§219 — MASQUE-WARP аккаунт; был в бэкапе, но не в
    //                   allowlist → терялся при restore (default-deny)
    'last_global_update', // §593 — LEGACY (§010F снят): не пишется и не читается;
    //                        известен, чтобы старый бэкап не дал «unknown keys»
    'presets_migrated', // §159 — переиспользуется как «дефолты засеяны» (seed guard)
    'late_presets_seeded', // §578 — guard разового seed поздних дефолтных пресетов
    'interrupt_connections_on_switch', // §143 §9 — LEGACY: не пишется; старые архивы, переносится в Направления
    'node_sort_mode',
    'node_manual_order',
    'profiler_retention_sec', // §044/new-profiler — окно хранения Live-журнала
    'editor_magnifier', // §660 — лупа выделения редактора кода
    'editor_text_size', // §767 — поправка размера текста редактора кода
    'mixin_target_suggestions', // §704 — подсказки поля Target формы миксина
    kNodeBudgetKey, // бюджет узлов приложения
  };

  /// Var-ключи, которые живут ТОЛЬКО в коде (app feature-flags), а НЕ в
  /// `wizard_template.json`. Полный allowlist для `vars` = это множество ∪
  /// `template.vars` (см. [allowedVarKeys]). Template-vars не хардкодим — их
  /// источник правды сам template (зашит в APK, см. §159).
  static const _appFeatureFlagVars = <String>{
    // Подписки (§027, §337)
    'auto_update_subs',
    'auto_update_disabled_subs',
    // Автоприменение изменений конфига (§338)
    'auto_reload_on_change',
    // Обновления приложения (§036)
    'auto_check_updates',
    'last_update_check_at',
    'last_known_version',
    'dismissed_update_version',
    // Задача 724 — последнее выбранное Направление главного экрана
    'home_direction',
    // Краш-репорты ядра (§316)
    'shown_crash_stamp',
    // Debug API / config-lock (§031, §037)
    'config_locked_for_debug',
    'debug_enabled',
    'debug_token',
    'debug_port',
    // Wi-Fi history (§051)
    'wifi_history',
    'auto_record_wifi_history',
    // §236 — пороги цветовой шкалы Test servers (папки). НЕ config-vars
    // (в sing-box config не идут) → dirty не поднимают.
    'probe_ms_green',
    'probe_ms_yellow',
    'probe_ms_orange',
    // Автопинг при старте (App Settings; §349 — был сиротой: экспорт клал,
    // default-deny импорта отбрасывал → терялся при restore, §221)
    'auto_ping_on_start',
    // Automation API (§047)
    'automation_receive_enabled',
    'automation_emit_lifecycle',
    'automation_emit_state',
    'automation_emit_subs',
    'automation_emit_health',
    'automation_explainer_shown_v1',
    'appfunctions_enabled', // §721 — AI assistant control (Android AppFunctions)
    'appfunctions_allow_changes', // §750 — шлюз ассистента: группа «Изменения»
    // Subscription identity headers
    'subscription_user_agent',
    'subscription_send_hwid',
    'subscription_hwid',
    'subscription_device_os',
    'subscription_ver_os',
    'subscription_device_model',
    // Прочие UI/one-shot флаги
    'haptic_enabled', // §029 — НЕ в SharedPreferences (вопреки старому STORAGE.md)
    // §600 — флаги стартовых промптов ([startupPromptVarKeys], вкл.
    // `notif_perm_prompted_v1`) здесь НЕ перечислены: из файла не применяются,
    // но и в отброшенные не попадают (см. `_replaceRaw`).
    'allow_rotation', // §220 — снятие портретной фиксации
    'node_list_two_columns', // §541 — две колонки списка узлов на широком окне
    'dynamic_color', // §735 — системные цвета (Material You)
    'app_language', // §279 — язык приложения (system|en|ru); НЕ config-var
    'region', // §425 — регион использования (auto|none|<cc>); НЕ config-var
    // Ключи, которые приложение пишет само: без них импорт своего же бэкапа
    // считал их неприменёнными, а скрытое предупреждение о цепочке
    // после восстановления возвращалось.
    'dismissed_chain_trouble_stamp', // скрытая плашка «цепочка не собралась»
    'donate_cache_json', // кэш списка способов поддержки проекта
  };

  /// 031F — подключи `vars`, с которыми ничего не теряется: функции больше нет
  /// либо ключ в корне никогда не действовал. При импорте не применяются и
  /// остаются в списке отброшенных (его отдаёт Debug API), значение из
  /// хранилища не отдаёт ни [getAllVars], ни снимок AI-чата, но итог
  /// восстановления их неприменёнными настройками не считает.
  ///
  /// Сюда НЕ входит ключ, за которым стоял выбор человека, даже если настройка
  /// переехала или сменила имя (`sniff_enabled`, `quic_sniff_decoy`): о такой
  /// потере итог обязан сказать.
  static const retiredVarKeys = <String>{
    'auto_proxy_tag', // §267 — внутренний тег, на экране не показывался
    'auto_rebuild', // §107 — пересборка всегда автоматическая
    'automation_require_permission', // §157 — галка не работала
    'awg_masquerade', // 720 — ключ удалён из ядра
    'clash_api', // §122 — Clash API снят, значение писала сборка
    'clash_secret', // §122
    'dns_independent_cache', // v1.6 — настройка удалена, на экране только чтение
    'hijack_dns_enabled', // §264 — живёт в правиле, в корне не действовал
    // Ядро 1.15 (rc.12) `lx.wg.buffers` не исполняет: выбор ни на что не влиял,
    // настройки сняты (решение владельца 25.12.2026).
    'wg_read_datagram_count',
    'wg_send_by_mtu',
  };

  /// Полный allowlist для подключей `vars` при импорте: кодовые флаги ∪ все
  /// имена vars из текущего (локального) template. Template в бэкап не входит —
  /// резолвим против зашитого в APK (§159).
  static Set<String> allowedVarKeys(Iterable<String> templateVarNames) =>
      {..._appFeatureFlagVars, ...templateVarNames};

  /// §072 — sticky флаг что main файл был повреждён и .bak не помог.
  /// Используется чтобы:
  ///   (а) логировать факт повреждения ровно один раз за сессию (см.
  ///       `_corruptionLogged`),
  ///   (б) дать диагностикам/тестам способ узнать произошёл ли drop.
  /// **Не блокирует** последующие записи — `_save()` после первого
  /// успешного write флаг сбрасывает. Defaultнутый `_cache = {}` после
  /// drop'а сохраняется только если юзер начал что-то записывать заново
  /// (что и означает «хочу заново»).
  static bool _mainIsCorrupted = false;

  /// Чтение с диска поправило Направления, и конфиг им уже не соответствует.
  static bool _healedOnLoad = false;

  /// Прочитать отметку [_healedOnLoad] и снять её.
  static bool takeHealedOnLoad() {
    final v = _healedOnLoad;
    _healedOnLoad = false;
    return v;
  }
  static bool _corruptionLogged = false;

  /// §751 — дождаться всех начатых записей на диск (в том числе запущенных
  /// через `unawaited`, например `HomeController._persistSort`). Тест зовёт
  /// перед удалением своего временного каталога: иначе `rename` фоновой записи
  /// падает `PathNotFoundException` уже после завершения теста.
  ///
  /// Сеттер до `_save()` ждёт `_load()`: при пустом кэше это чтение с диска,
  /// и запись ещё не учтена в `_savesInFlight`. Поэтому сначала ждём чтение,
  /// потом даём сеттеру шаг цикла событий дойти до `_save()`, потом — записи;
  /// цикл — пока не станет тихо. Ошибки самих записей сюда не приходят и не
  /// глотаются — их получает тот, кто запись начал. Только для `test()` на
  /// живом времени: в fake-async зоне `testWidgets` чтение может не
  /// завершиться никогда.
  @visibleForTesting
  static Future<void> settleSavesForTesting() async {
    while (true) {
      final load = _loadInFlight;
      if (load != null) {
        try {
          await load;
        } catch (_) {
          // Ошибку чтения получает и сеттер, который его ждёт; здесь важно
          // только, что чтение закончилось.
        }
      }
      await Future<void>.delayed(Duration.zero);
      if (_savesInFlight.isEmpty && _loadInFlight == null) return;
      await Future.wait(_savesInFlight.toList());
    }
  }

  /// Test-only: drop in-memory cache so the next read goes back to disk.
  /// Used by unit tests that rotate `getApplicationDocumentsPath()` between
  /// runs to keep storage isolated.
  static void resetCacheForTesting() {
    _cache = null;
    _pendingSave = null;
    // Чтение, начатое прошлым тестом (часто в fake-async зоне testWidgets),
    // может не завершиться никогда — следующий `_load()` ждал бы его вечно.
    _loadInFlight = null;
    _mainIsCorrupted = false;
    _corruptionLogged = false;
    configDirty = false; // §113
  }

  /// §072 — true если последний `_load()` обнаружил битый main и не смог
  /// восстановить из `.bak`. Сбрасывается на первой успешной записи
  /// (юзер начал заново вводить данные).
  static bool get mainIsCorruptedForTesting => _mainIsCorrupted;

  /// Clears the in-memory cache (useful for tests).
  static void clearCache() => _cache = null;

  /// §107 — дисковый flush staged-изменений. Lazy-экраны (LazyPersistMixin /
  /// settings_screen Core vars) пишут мутации в `_cache` сразу через
  /// `setX(..., flush: false)`, а на диск — одним атомарным `_save()` на
  /// dispose/paused. No-op если `_cache` ещё не загружен (нечего флашить).
  static Future<void> flushToDisk() async {
    if (_cache == null) return;
    await _save();
  }

  /// Разделы хранилища [keys] как записаны, копией: с чем сравнивать правку
  /// экрана ([mergeSections]).
  static Future<Map<String, Object?>> sections(Iterable<String> keys) async {
    final data = await _load();
    return jsonDecode(jsonEncode({
      for (final k in keys)
        if (data.containsKey(k)) k: data[k],
    })) as Map<String, Object?>;
  }

  /// Записать разделы, прочитанные [sections]; на диск — [flushToDisk].
  static Future<void> putSections(Map<String, Object?> sections) async {
    final data = await _load();
    data.addAll(jsonDecode(jsonEncode(sections)) as Map<String, dynamic>);
    _cache = data;
    markConfigDirty();
  }

  // ---------------------------------------------------------------------------
  // Vars
  // ---------------------------------------------------------------------------

  static Future<String> getVar(String name, String defaultValue) =>
      _getVar(name, defaultValue);

  /// `flush: false` (§107) — staged-запись: обновляет только in-memory
  /// `_cache`, дисковый `_save()` откладывается до [flushToDisk].
  static Future<void> setVar(String name, String value,
          {bool flush = true}) =>
      _setVar(name, value, flush: flush);

  static Future<Map<String, String>> getAllVars() => _getAllVars();

  /// Удаляет var из storage. Разница с `setVar(k, '')`:
  /// пустая строка — legitimate value, `getVar(k, default)` возвращает `''`;
  /// `removeVar` → ключ отсутствует, `getVar(k, default)` возвращает default.
  /// Используется в Debug API `DELETE /settings/vars/{key}`.
  static Future<void> removeVar(String name) => _removeVar(name);

  // ---------------------------------------------------------------------------
  // §439/§524 — источники: ОДИН упорядоченный список всех родов
  // (`subscription`/`server`/`folder`/`chain`) записями `sources[]`.
  // Супертип — `models/source_entry.dart`.
  // ---------------------------------------------------------------------------

  /// §524 — весь список источников в порядке `sources[]`: подписки, серверы,
  /// папки и цепочки одним рядом. Нечитаемая запись едет [OpaqueEntry]'ем и
  /// своего места не теряет.
  static Future<List<SourceEntry>> getSourceEntries() => _getSourceEntries();

  /// §524 — записать список источников ЦЕЛИКОМ, в порядке [entries].
  /// ЕДИНСТВЕННЫЙ писатель массива: перестановка, удаление и toggle любого
  /// рода — одна запись на операцию, сопоставлять слоты не нужно.
  static Future<void> saveSourceEntries(List<SourceEntry> entries,
          {bool flush = true}) =>
      _saveSourceEntries(entries, flush: flush);

  /// §524 — источники документа хранения [doc] (снимок [dumpCache], блок
  /// `storage` бэкапа) тем же чтением, что [getSourceEntries].
  static List<SourceEntry> sourceEntriesOf(
    Map<String, dynamic> doc, {
    void Function(Object error)? onCorrupt,
  }) =>
      _sourceEntriesOf(doc, onCorrupt: onCorrupt);

  static Future<List<ServerList>> getServerLists() => _getServerLists();

  /// Переписывает источники-контейнеры; места цепочек и нечитаемых записей в
  /// `sources[]` сохраняются (§509/§524).
  static Future<void> saveServerLists(List<ServerList> lists) =>
      _saveServerLists(lists);

  /// Ключ записи подписки/сервера/папки в общем порядке `sources[]`.
  /// §524 — реализация в `models/source_entry.dart`; здесь делегат, чтобы
  /// существующие вызовы не менялись.
  static String sourceKeyForId(String id) => sourceKeyForIdOf(id);

  /// Ключ записи цепочки в общем порядке `sources[]`.
  static String sourceKeyForChain(String tag) => sourceKeyForChainOf(tag);

  /// Порядок `sources[]`: `id:<uuid>` и `chain:<tag>` в том виде, как
  /// лежит массив.
  static Future<List<String>> getSourceKeys() => _getSourceKeys();

  /// Перестановка `sources[]` (drag на Servers). [keys] — перестановка
  /// видимых ключей [getSourceKeys]; нечитаемые записи остаются на местах.
  /// `false` — отвергнута (причина в AppLog).
  static Future<bool> reorderSources(List<String> keys) =>
      _reorderSources(keys);

  /// Источники документа хранения [doc] — снимка [dumpCache] или блока
  /// `storage` бэкапа — тем же чтением, что [getServerLists]. Нечитаемая
  /// запись пропускается, причина уходит в [onCorrupt].
  static List<ServerList> serverListsOf(
    Map<String, dynamic> doc, {
    void Function(Object error)? onCorrupt,
  }) =>
      _serverListsOf(doc, onCorrupt: onCorrupt);

  // §159 — getEnabledRules/saveEnabledRules удалены (legacy-миграция снята).

  // ---------------------------------------------------------------------------
  // Enabled preset groups
  // ---------------------------------------------------------------------------

  static Future<Set<String>> getEnabledGroups() => _getEnabledGroups();

  static Future<void> saveEnabledGroups(Set<String> groups,
          {bool flush = true}) =>
      _saveEnabledGroups(groups, flush: flush);

  // ---------------------------------------------------------------------------
  // §125 — Направления роутинга (directions[]). Заменяют enabled_groups[] + статичные
  // template-пресеты как source-of-truth. На первом запуске seeded из template
  // (migrateDirectionsIfNeeded; §267 — из group_templates). vpn-1 неудаляем;
  // лимита на количество нет (§393 A3 — паритет с лаунчером).
  // ---------------------------------------------------------------------------

  static Future<List<Direction>> getDirections() => _getDirections();

  /// §704 — миксины итогового конфига в порядке применения.
  static Future<List<Mixin>> getMixins() => _getMixins();

  /// §704 — весь список целиком (добавление, правка, порядок, удаление —
  /// перезапись). Config-significant: [markConfigDirty].
  static Future<void> setMixins(List<Mixin> mixins, {bool flush = true}) =>
      _setMixins(mixins, flush: flush);

  /// §292 — код приложения зовёт `DirectionMutations.bulkReplace`: bulk-overwrite
  /// мимо heal'а допустим только там, где ссылка структурно не может повиснуть
  /// (staging-буфер, reorder). Голый вызов из `lib/` — предупреждение analyze'а.
  @visibleForTesting
  static Future<void> setDirections(List<Direction> directions, {bool flush = true}) =>
      _setDirections(directions, flush: flush);

  /// Добавить Направление. §393 A3 — [tag] опционален (по умолчанию первый
  /// свободный `vpn-N`, [nextDirectionTag]); throws [StateError] на конфликте
  /// тега (`directionTagConflict`). Лимита на количество нет.
  ///
  /// §275 — код приложения зовёт `DirectionMutations.add`: мутаторы Направлений
  /// парные с ресинком контроллера, здесь — только storage-половина.
  @visibleForTesting
  static Future<Direction> addDirection({String? label, String? tag}) =>
      _addDirection(label: label, tag: tag);

  /// Обновить Направление по [Direction.tag]. Throws если tag не найден.
  /// §248 — возвращает счётчики вылеченных ссылок (disable/flag-set →
  /// rules-ссылки → vpn-1; disable/flag-unset → detour-ссылки → '').
  ///
  /// §275 — код приложения зовёт `DirectionMutations.update`: detour-heal ОБЯЗАН
  /// зеркалиться в `_entries` контроллера, иначе следующий `_persist()`
  /// воскресит вылеченную ссылку. Голый вызов из `lib/` — предупреждение
  /// analyze'а (это и есть страховка от «забыл ресинк»).
  @visibleForTesting
  static Future<DirectionHealResult> updateDirection(Direction direction) =>
      _updateDirection(direction);

  /// Удалить Направление. Throws для 'vpn-1'. Переводит правила, `route_final`
  /// и DNS-серверы на цель замены [to] (по умолчанию 'vpn-1', задача 783;
  /// недопустимая цель — [ArgumentError]), §248 detour-ссылки — на '' (None);
  /// возвращает счётчики.
  ///
  /// §275 — код приложения зовёт `DirectionMutations.delete` (см. выше).
  @visibleForTesting
  static Future<DirectionHealResult> deleteDirection(String tag,
          {String to = 'vpn-1'}) =>
      _deleteDirection(tag, to: to);

  /// Задача 783 — что удаление Направления [tag] задевает: что перейдёт на
  /// цель замены и что потеряет ссылку. Для подтверждения; ничего не пишет.
  static Future<DirectionDeleteImpact> directionDeleteImpact(String tag) =>
      _directionDeleteImpact(tag);

  /// One-shot миграция состава Направлений: легаси `channels`/`channels_migrated`
  /// → `directions`/`directions_migrated` с удалением легаси-пары (§393 A2);
  /// на чистой установке — seed из template (legacy-цепочка `enabled_groups[]`).
  /// §267 — сид из `template.groupTemplates` (json-ключи default_directions + direction).
  /// Идемпотентна. Зовётся из main() init до первого билда И из
  /// `BackupService.applyImport` после restore (порядок restore→migrate).
  /// §327 — `varDefaults` (имя var → `default_value`) резолвит `@urltest_*`
  /// в `group_templates.auto.options`: на этом этапе var-substitution ещё не
  /// отработала, а дефолт обязан быть один — шаблонный.
  static Future<void> migrateDirectionsIfNeeded(
    GroupTemplates gt, {
    Map<String, String> varDefaults = const {},
  }) =>
      _migrateDirectionsIfNeeded(gt, varDefaults: varDefaults);

  // ---------------------------------------------------------------------------
  // §393 C2 — источники-цепочки: записи `kind: chain` в `sources[]` (§439,
  // §509 — среди остальных источников, не отдельным хвостом). Тип источника
  // рядом с подпиской и сервером (SPEC 110); НЕ Направление (§393 L5) и НЕ
  // узел подписки. Порядок списка нормативен: ссылка позиции разрешена только
  // на цепочку, объявленную ВЫШЕ, — этим исключены циклы между цепочками.
  // ---------------------------------------------------------------------------

  static Future<List<SourceChain>> getChains() => _getChains();

  /// Цепочки документа хранения [doc] (снимок [dumpCache], блок `storage`
  /// бэкапа) тем же чтением, что [getChains]. Нечитаемая запись
  /// пропускается, причина уходит в [onCorrupt].
  static List<SourceChain> chainsOf(
    Map<String, dynamic> doc, {
    void Function(Object error)? onCorrupt,
  }) =>
      _chainsOf(doc, onCorrupt: onCorrupt);

  static Future<void> setChains(List<SourceChain> chains, {bool flush = true}) =>
      _setChains(chains, flush: flush);

  /// Добавить цепочку. [tag] опционален (по умолчанию первый свободный
  /// `chain-N`, [nextChainTag]); throws [StateError] на конфликте тега с
  /// другой цепочкой или Направлением.
  static Future<SourceChain> addChain({String? tag}) =>
      _addChain(tag: tag);

  /// §393 D3 — создать цепочку ЦЕЛИКОМ, одной записью на диск.
  ///
  /// Для вызывающих, которые собирают полную запись и валидируют её ДО
  /// сохранения (`POST /chains`): отказ не оставляет следов в storage.
  /// throws [StateError] на конфликте тега — так же, как [addChain].
  static Future<SourceChain> createChain(SourceChain chain) =>
      _createChain(chain);

  /// Обновить цепочку по [SourceChain.tag]. Throws, если тег не найден.
  /// Позиция в общем списке источников не меняется.
  static Future<void> updateChain(SourceChain chain) => _updateChain(chain);

  /// Ядро не приняло цепочку [tag]: выключить и запомнить причину. `false` —
  /// цепочки нет.
  static Future<bool> rejectChain(String tag, String reason) =>
      _rejectChain(tag, reason);

  /// Перенести цепочку [tag] в папку [folderId] или в корень (`''`); см.
  /// [ChainMoveResult]. Ссылки на цепочку не меняются: имя остаётся прежним.
  static Future<ChainMoveResult> moveChainToFolder(
          String tag, String folderId) =>
      _moveChainToFolder(tag, folderId);

  /// §609 — обновить цепочку [oldTag] с переименованием в `chain.tag`: место
  /// в списке источников сохраняется, ссылки на старый тег переписываются в
  /// той же записи. Throws [StateError] на неизвестном [oldTag] или занятом
  /// теге.
  static Future<SourceChain> renameChain(String oldTag, SourceChain chain) =>
      _renameChain(oldTag, chain);

  /// Переставить цепочки в их взаимном порядке, не двигая чужие слоты.
  /// Смешение с подписками и серверами — [reorderSources].
  static Future<void> reorderChains(List<SourceChain> chains) =>
      _reorderChains(chains);

  /// Удалить цепочку. §393 D2 — позиции с её тегом вычищаются из ОСТАЛЬНЫХ
  /// цепочек (сами они остаются); счётчик снятого — в [ChainHealResult].
  /// Задача 790 — правила, `route_final` и DNS на цепочке переходят на [to]
  /// (по умолчанию vpn-1; недопустимая цель — [ArgumentError]).
  static Future<ChainHealResult> deleteChain(String tag,
          {String to = 'vpn-1'}) =>
      _deleteChain(tag, to: to);

  /// Задача 790 — что удаление цели [tags] (цепочка, одиночный сервер)
  /// переведёт на цель замены: правила, `route_final`, DNS-серверы. Ничего
  /// не пишет.
  static Future<OutboundRefImpact> outboundRefImpact(Iterable<String> tags) =>
      _outboundRefImpact({for (final t in tags) t: 'vpn-1'});

  /// Задача 790 — перевести правила, `route_final` и DNS-серверы по карте
  /// [retarget] (старый тег → новый) одной записью: переименование или
  /// удаление одиночного сервера.
  static Future<({int rules, int dnsServers})> retargetOutboundRefs(
      Map<String, String> retarget) async {
    if (retarget.isEmpty) return (rules: 0, dnsServers: 0);
    final r = await _retargetOutboundRefs(retarget);
    await _save();
    return r;
  }

  /// Задача 820 — ссылки хранения на группу источника по [retarget] (старое
  /// имя → новое): Направления, цепочки, группы из ссылок, правила,
  /// `route_final`, DNS. Без сброса на диск: источники с их detour и новым
  /// именем пишет следом контроллер, одной записью с этим.
  static Future<void> retargetReplaceRefs(Map<String, String> retarget) =>
      _retargetReplaceRefs(retarget);

  /// §393 D2 — вычистить позиции-корневые ссылки на [tag] из всех цепочек.
  /// Зовётся при удалении Направления; ссылки на узлы (сервер, член папки,
  /// узел подписки) гасит реестр ссылок (`node_link_registry.dart`).
  /// Обновление подписки сюда НЕ входит — см. `_healChainHops`.
  static Future<ChainHealResult> healChainHops(String tag, {bool flush = true}) =>
      _healChainHops(tag, flush: flush);

  // ---------------------------------------------------------------------------
  // Фича 033 (задача 782) — группы из ссылок: корневые записи `kind: auto` в
  // `sources[]` рядом с цепочками (контракт 1.1.191).
  // ---------------------------------------------------------------------------

  /// Группы в их взаимном порядке (порядок записей `sources[]`).
  static Future<List<LinkGroup>> getLinkGroups() => _getLinkGroups();

  /// Записать группы в порядке [groups], не двигая места прочих источников.
  static Future<void> setLinkGroups(List<LinkGroup> groups,
          {bool flush = true}) =>
      _setLinkGroups(groups, flush: flush);

  /// Создать группу одной записью в конце списка источников. Пустой тег —
  /// первый свободный `group-N`. Throws [StateError] на занятом теге.
  static Future<LinkGroup> addLinkGroup(
          [LinkGroup group = const LinkGroup(tag: '')]) =>
      _addLinkGroup(group);

  /// Обновить группу по тегу на её месте. Throws, если тега нет.
  static Future<void> updateLinkGroup(LinkGroup group) =>
      _updateLinkGroup(group);

  /// Переименовать группу [oldTag] в `group.tag` на месте слота; ссылки на
  /// старый тег переписываются в той же записи.
  static Future<LinkGroup> renameLinkGroup(String oldTag, LinkGroup group) =>
      _renameLinkGroup(oldTag, group);

  /// Удалить группу и вылечить ссылки на неё: члены других групп и позиции
  /// цепочек снимаются, detour — в None; правила, `route_final` и DNS
  /// переходят на цель замены [to] (по умолчанию vpn-1, задача 783;
  /// недопустимая цель — [ArgumentError]).
  static Future<LinkGroupDeleteResult> removeLinkGroup(String tag,
          {String to = 'vpn-1'}) =>
      _removeLinkGroup(tag, to: to);

  /// Что удаление группы [tag] задевает (правила, `route_final`, DNS, которые
  /// перейдут на цель замены; сбрасываемые detour) — для подтверждения;
  /// ничего не пишет.
  static Future<LinkGroupDeleteImpact> linkGroupDeleteImpact(String tag) =>
      _linkGroupDeleteImpact(tag);

  /// Ключ записи группы в общем порядке `sources[]`.
  static String sourceKeyForGroup(String tag) => sourceKeyForGroupOf(tag);

  // §159 — getRuleOutbounds/saveRuleOutbounds удалены (legacy-миграция снята).

  // ---------------------------------------------------------------------------
  // Custom rules (§030) — записи `rules[]` (§439). Единая модель для
  // domain/IP/port/package/protocol/srs; per-app rules сюда же (поле
  // `packages`), отдельного типа нет.
  // ---------------------------------------------------------------------------

  static Future<List<CustomRule>> getCustomRules() => _getCustomRules();

  /// Правила документа хранения [doc] (блок `storage` бэкапа) тем же чтением,
  /// что [getCustomRules]. С [onCorrupt] нечитаемая запись пропускается и
  /// уходит в него, без него ошибка разбора летит вызывающему.
  static List<CustomRule> customRulesOf(
    Map<String, dynamic> doc, {
    void Function(Object error)? onCorrupt,
  }) =>
      _customRulesOf(doc, onCorrupt: onCorrupt);

  static Future<void> saveCustomRules(List<CustomRule> rules,
          {bool flush = true}) =>
      _saveCustomRules(rules, flush: flush);

  /// §159 — флаг «дефолтные пресеты засеяны» (fresh-install seed). Хранится в
  /// том же ключе `presets_migrated` (см. `_hasDefaultsSeeded`).
  static Future<bool> hasDefaultsSeeded() => _hasDefaultsSeeded();

  static Future<void> markDefaultsSeeded() => _markDefaultsSeeded();

  /// §644 — первый seed дефолтных пресетов шаблона (`default: true`), один
  /// раз на установку. `true` — список правил изменился.
  static Future<bool> seedDefaultPresets([WizardTemplate? template]) =>
      _seedDefaultPresets(template);

  /// §578 — разовое добавление пресетов с `default: true`, появившихся в
  /// шаблоне после первой установки ([kLateDefaultPresetIds]). `true` — список
  /// правил изменился.
  static Future<bool> seedLateDefaultPresets([WizardTemplate? template]) =>
      _seedLateDefaultPresets(template);

  /// §757 (контракт 1.1.182) — один раз до первой сборки: рукописные ссылки
  /// `rule_set` на прежние теги наборов собственных правил (тела правил
  /// маршрута, свои DNS-правила) переписываются на нынешние
  /// ([migrateRuleSetTagRefs]); ставится маркер `rule_set_tags_migrated`.
  /// Зовётся из main() и после восстановления бэкапа / смены слота.
  static Future<void> migrateRuleSetTagRefsIfNeeded(WizardTemplate template) =>
      _migrateRuleSetTagRefsIfNeeded(template);

  /// Фича 033 (задача 782 W3) — разово, до первой сборки: узлы автовыбора
  /// папок в режиме «все узлы» удаляются ([dropFolderAllNodesAutoNodes]),
  /// каждый — строкой журнала с тегом; ставится маркер
  /// `folder_all_auto_nodes_removed`. Зовётся только из main(): восстановление
  /// бэкапа и импорт такие узлы не мигрируют
  /// ([markFolderAllAutoNodesMigrated]).
  static Future<void> migrateFolderAllAutoNodesIfNeeded() =>
      _migrateFolderAllAutoNodesIfNeeded();

  /// Поставить маркер миграции «все узлы» без самой миграции: после
  /// восстановления бэкапа его узлы остаются как в архиве (решение владельца
  /// 01.12.2026 — «только при миграции»).
  static Future<void> markFolderAllAutoNodesMigrated() =>
      _markFolderAllAutoNodesMigrated();

  /// Короткие имена серверов и наборов пресета уже заменены полными.
  static Future<bool> presetNamesFull() async =>
      (await _load())[kPresetNamesFullKey] == true;

  static Future<void> markPresetNamesFull() async {
    final data = await _load();
    if (data[kPresetNamesFullKey] == true) return;
    data[kPresetNamesFullKey] = true;
    await _save();
  }

  /// Разовое включение серверов MASQUE ([kMasqueRejectsRestoredKey]) прошло.
  static Future<bool> getMasqueRejectsRestored() async =>
      (await _load())[kMasqueRejectsRestoredKey] == true;

  static Future<void> markMasqueRejectsRestored() async {
    final data = await _load();
    data[kMasqueRejectsRestoredKey] = true;
    _cache = data;
    await _save();
  }

  // ---------------------------------------------------------------------------
  // Route final outbound
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  static Future<String> getRouteFinal() => _getRouteFinal();

  static Future<void> saveRouteFinal(String outbound, {bool flush = true}) =>
      _saveRouteFinal(outbound, flush: flush);

  /// §612 — один раз до первой сборки: `urltest_passive_check` (§611)
  /// true/отсутствует → автовыбор `least_test` становится `failover`; ключ
  /// снимается, ставится маркер `urltest_mode_migrated`. Идемпотентна.
  static Future<void> migrateUrltestModeIfNeeded() =>
      _migrateUrltestModeIfNeeded();

  // §125-cleanup — excluded_nodes (§048 глобальный фильтр) удалён; ключ снимает
  // миграция §439.

  // §100 — персист сортировки нод (имя режима + порядок ручной сортировки).
  static Future<({String mode, List<String> order})> getNodeSort() async {
    final c = await _load();
    final raw = c['node_manual_order'];
    return (
      mode: c['node_sort_mode'] as String? ?? '',
      order: raw is List ? raw.whereType<String>().toList() : const <String>[],
    );
  }

  static Future<void> setNodeSort(String mode, List<String> order) async {
    final c = await _load();
    c['node_sort_mode'] = mode;
    c['node_manual_order'] = List<String>.from(order);
    await _save();
  }

  /// Задача 083 (03.12.2026) — фильтры списка узлов главной: набор на
  /// каждое Направление + общие тоглы. Свойство экрана на устройстве, как
  /// [nativePrefsKey]: в [allowedTopLevelKeys] нет (там только то, что
  /// переносит бэкап), в экспорт не идёт, замена из снимка оставляет
  /// значение получателя. Форма — spec/tasks/083, «Изменение 03.12.2026».
  static const String homeFiltersKey = 'home_filters';

  static Future<Map<String, dynamic>> getHomeFilters() => _getHomeFilters();

  static Future<void> setHomeFilters(Map<String, dynamic> value) =>
      _setHomeFilters(value);

  static final StreamController<String> _directionDeleted =
      StreamController<String>.broadcast();

  /// Тег удалённого Направления — сразу после записи удаления. Главная
  /// забывает его набор фильтров, иначе следующая запись вернула бы его.
  static Stream<String> get directionDeleted => _directionDeleted.stream;

  /// §143 §9 — разовый перенос снятого тумблера «Interrupt connections on
  /// switch» (`interrupt_connections_on_switch`) в галки Направлений. При
  /// `true` у всех Направлений с выключенным `interrupt_exist_connections`
  /// галка включается; ключ удаляется при любом значении. Признак — наличие
  /// ключа. Зовётся из main() после посева Направлений и из
  /// `BackupService.applyImport` после restore (старый архив несёт ключ).
  static Future<void> migrateInterruptOnSwitchIfNeeded() =>
      _migrateInterruptOnSwitchIfNeeded();

  /// §660 — лупа выделения в редакторе кода (sora). Одна на всё
  /// приложение. Не config-significant → без markConfigDirty. Default true.
  static Future<bool> getEditorMagnifier() async {
    final c = await _load();
    return c['editor_magnifier'] != false;
  }

  static Future<void> setEditorMagnifier(bool value) async {
    final c = await _load();
    c['editor_magnifier'] = value;
    SettingsStorage._cache = c;
    await _save();
  }

  /// §767 — поправка размера текста редактора кода (логические пиксели,
  /// от −4 до +8). Одна на всё приложение. Не config-significant.
  /// Default 0.
  static Future<int> getEditorTextSize() async {
    final c = await _load();
    final v = c['editor_text_size'];
    return v is num ? v.toInt() : 0;
  }

  static Future<void> setEditorTextSize(int value) async {
    final c = await _load();
    c['editor_text_size'] = value;
    SettingsStorage._cache = c;
    await _save();
  }

  /// §800 — режим плашки ↑/↓ на главной: `true` — скорость, `false` —
  /// объём за сессию. Не config-significant. Default false (объём).
  static Future<bool> getHomeShowSpeed() async {
    final c = await _load();
    return c['home_show_speed'] == true;
  }

  static Future<void> setHomeShowSpeed(bool value) async {
    final c = await _load();
    c['home_show_speed'] = value;
    SettingsStorage._cache = c;
    await _save();
  }

  /// §704 — подсказки автодополнения у поля Target формы миксина (значок
  /// справа в поле). Не config-significant → без markConfigDirty. Default true.
  static Future<bool> getMixinTargetSuggestions() async {
    final c = await _load();
    return c['mixin_target_suggestions'] != false;
  }

  static Future<void> setMixinTargetSuggestions(bool value) async {
    final c = await _load();
    c['mixin_target_suggestions'] = value;
    SettingsStorage._cache = c;
    await _save();
  }

  /// §044/new-profiler — окно хранения Live-журнала профайлера в секундах
  /// (global rolling buffer). Не config-significant (поведение UI-буфера, не
  /// идёт в sing-box config) → без markConfigDirty. Default 600s (10 мин).
  /// Опции в UI: 60 / 600 / 3600. Дольше = больше памяти на busy device.
  static const int profilerRetentionDefaultSec = 600;

  static Future<int> getProfilerRetentionSec() async {
    final c = await _load();
    final v = c['profiler_retention_sec'];
    if (v is int && v > 0) return v;
    return profilerRetentionDefaultSec;
  }

  static Future<void> setProfilerRetentionSec(int seconds) async {
    final c = await _load();
    c['profiler_retention_sec'] = seconds;
    SettingsStorage._cache = c;
    await _save();
  }

  /// §439 — DNS-серверы (`dns.servers`) моделями. Записи, которые кодек не
  /// читает, сюда не попадают и сохранением не стираются
  /// (`settings_storage/network.dart`).
  static Future<List<DnsServerRef>> getDnsServers() => _getDnsServers();

  /// §680 — список серверов уже создан: ключ `dns.servers` есть в хранилище
  /// (в том числе пустым списком). [getDnsServers] отдаёт `[]` и для
  /// отсутствующего ключа, различать по нему нельзя.
  static Future<bool> hasDnsServersList() => _hasDnsServersList();

  /// Записи `dns.<key>[]` (`servers` или `rules`) как лежат, копией: и те,
  /// что кодек не читает, и с ключами, которых он не знает.
  static Future<List<Object?>> dnsRecords(String key) => _dnsRecords(key);

  /// Пишет записи [dnsRecords] без перекодирования, вместе со всем, что
  /// отложено (`flush: false`).
  static Future<void> saveDnsRecords(
          {List<Object?>? servers, List<Object?>? rules}) =>
      _saveDnsRecords(servers: servers, rules: rules);

  /// Сохраняет список серверов целиком. Orphan-cleanup и auto-discovery —
  /// забота вызывающего (`resolveDnsServersList`).
  static Future<void> saveDnsServers(List<DnsServerRef> servers,
          {bool flush = true}) =>
      _saveDnsServers(servers, flush: flush);

  // ---------------------------------------------------------------------------
  // Ping/test options (§040)
  // ---------------------------------------------------------------------------

  /// Возвращает raw `ping_options` Map (= storage). Empty map если не set —
  /// caller должен fallback'нуться на template default.
  static Future<Map<String, dynamic>> getPingOptions() => _getPingOptions();

  /// Сохраняет всю structure целиком (atomic). Caller передаёт final shape —
  /// ничего не мерджится, только overwrite. Для частичных изменений см.
  /// [setGlobalPingUrl] / [setGroupPing] / [clearGroupPing].
  static Future<void> savePingOptions(Map<String, dynamic> options) =>
      _savePingOptions(options);

  /// Sugared: установить global URL без затирания timeout / groups.
  static Future<void> setGlobalPingUrl(String url) => _setGlobalPingUrl(url);

  /// §713 — параллельность проверки серверов (`ping_options.concurrency`):
  /// сколько узлов mass ping и «Test servers» меряют одновременно.
  static const int pingConcurrencyDefault = 10;
  static const int pingConcurrencyMin = 1;
  static const int pingConcurrencyMax = 100;

  /// §713 — значение из storage, приведённое к диапазону; нет/мусор → дефолт.
  static Future<int> getPingConcurrency() => _getPingConcurrency();

  /// §713 — `null` снимает ключ (= дефолт).
  static Future<void> setPingConcurrency(int? value) =>
      _setPingConcurrency(value);

  /// Бюджет узлов приложения (верхнеуровневый `node_budget`): сколько узлов
  /// всего держат ручные серверы, включённые члены папок и подписки.
  /// Минимум 1, верхнего потолка нет.
  static const int nodeBudgetDefault = 1000;
  static const int nodeBudgetMin = 1;

  /// Текущее значение бюджета для подписчиков (контроллер подписок
  /// перерезает доли при смене). Обновляется чтением и записью.
  static final ValueNotifier<int> nodeBudget =
      ValueNotifier<int>(nodeBudgetDefault);

  /// Значение из storage; нет/мусор → дефолт, ниже минимума → минимум.
  static Future<int> getNodeBudget() async {
    final c = await _load();
    final raw = c[kNodeBudgetKey];
    final v = raw is num
        ? (raw.toInt() < nodeBudgetMin ? nodeBudgetMin : raw.toInt())
        : nodeBudgetDefault;
    nodeBudget.value = v;
    return v;
  }

  /// `null` снимает ключ (= дефолт); число ниже минимума → минимум.
  static Future<void> setNodeBudget(int? value) async {
    final c = await _load();
    final int effective;
    if (value == null) {
      c.remove(kNodeBudgetKey);
      effective = nodeBudgetDefault;
    } else {
      effective = value < nodeBudgetMin ? nodeBudgetMin : value;
      c[kNodeBudgetKey] = effective;
    }
    SettingsStorage._cache = c;
    await _save();
    nodeBudget.value = effective;
  }

  /// Sugared: установить global timeout (ms) без затирания url / groups.
  static Future<void> setGlobalPingTimeout(int timeoutMs) =>
      _setGlobalPingTimeout(timeoutMs);

  /// Sugared: установить per-group override. Передаётся одно из / оба из
  /// `url` / `timeoutMs`; nil-аргументы не трогают существующее. Создаёт
  /// `groups[tag]` если не было.
  static Future<void> setGroupPing(
    String groupTag, {
    String? url,
    int? timeoutMs,
  }) =>
      _setGroupPing(groupTag, url: url, timeoutMs: timeoutMs);

  /// Sugared: убрать override этой группы целиком. No-op если не было.
  static Future<void> clearGroupPing(String groupTag) =>
      _clearGroupPing(groupTag);

  /// §439 — DNS-правила (`dns.rules`, §061/§033) моделями. Пусто —
  /// auto-discovery билдера/экрана заполнит начальный набор.
  static Future<List<DnsRuleRef>> getDnsRulesList() => _getDnsRulesList();

  /// Сохраняет список DNS-правил целиком. Orphan-cleanup (§061) — забота
  /// вызывающего (`resolveDnsRulesList`, `cleanDnsRulesForPersist`).
  static Future<void> saveDnsRulesList(List<DnsRuleRef> rules,
          {bool flush = true}) =>
      _saveDnsRulesList(rules, flush: flush);

  // ---------------------------------------------------------------------------
  // Auto-update subscriptions (§027) — global on/off gate. Manual refresh
  // работает всегда; affects только автоматические триггеры (appStart /
  // vpnConnected / periodic / vpnStopped).
  // ---------------------------------------------------------------------------

  static Future<bool> getAutoUpdateSubs() async =>
      (await getVar('auto_update_subs', 'true')) != 'false';

  static Future<void> setAutoUpdateSubs(bool enabled) =>
      setVar('auto_update_subs', enabled ? 'true' : 'false');

  /// §337 — обновлять и **выключенные** подписки, чтобы их снапшот не тух до
  /// момента, когда юзер их включит. Off по умолчанию: существующие установки
  /// поведение не меняют. Живёт внутри `auto_update_subs` — при выключенном
  /// глобальном тумблере не обновляется ничего.
  static Future<bool> getAutoUpdateDisabledSubs() async =>
      (await getVar('auto_update_disabled_subs', 'false')) == 'true';

  static Future<void> setAutoUpdateDisabledSubs(bool enabled) =>
      setVar('auto_update_disabled_subs', enabled ? 'true' : 'false');

  /// §338 — автоперезапуск VPN при любом изменении конфига: приложение само
  /// применяет правку к живому туннелю, плашек не остаётся вовсе. Off по
  /// умолчанию — каждое применение стоит ~3с разрыва и всех in-flight TCP.
  ///
  /// Включена — перекрывает per-subscription `onUpdateAction` (§323): см.
  /// `AutoUpdater.effectiveOnUpdateAction`. Само поле подписки не трогаем,
  /// чтобы выключение галки вернуло сохранённый выбор юзера.
  static Future<bool> getAutoReloadOnChange() async =>
      (await getVar('auto_reload_on_change', 'false')) == 'true';

  static Future<void> setAutoReloadOnChange(bool enabled) =>
      setVar('auto_reload_on_change', enabled ? 'true' : 'false');

  // ---------------------------------------------------------------------------
  // §037: Config lock for Debug API. Когда true — `generateConfig()` возвращает
  // null silently, любые UI-rebuild'ы skipped. Используется когда юзер pin'ит
  // свой config через `PUT /config` для экспериментов с фичами которые
  // parser/builder не понимают (Tailscale outbound, custom DNS shapes etc).
  // Default false — обычный flow.
  // ---------------------------------------------------------------------------

  static Future<bool> getConfigLockedForDebug() async =>
      (await getVar('config_locked_for_debug', 'false')) == 'true';

  /// 797 — снятие блокировки поднимает dirty: под ней конфиг мог остаться
  /// собранным прошлой версией приложения (старт обновил только отметку
  /// версии), и без подъёма он дожил бы до случайной правки.
  static Future<void> setConfigLockedForDebug(bool locked) async {
    await setVar('config_locked_for_debug', locked ? 'true' : 'false');
    if (!locked) {
      markConfigDirty();
      // Задача 811 — закреплённый конфиг прежних настроек снова устаревший.
      await PendingGroupPicks.configUnlocked();
    }
  }

  // ---------------------------------------------------------------------------
  // §051 Phase 2 — Wi-Fi network history (для CustomRuleEditScreen «Pick saved»).
  //
  // Локальная история сетей которые юзер когда-либо прокинул через Add current
  // / Manual в каком-либо custom rule. Stays in app private storage, никуда не
  // уходит. Cap 50 entries, evict oldest by `lastSeen`.
  //
  // Schema: list of `{ssid, bssid, last_seen}` (last_seen — ISO8601 UTC).
  // ---------------------------------------------------------------------------

  static const int _wifiHistoryCap = 50;

  static Future<List<Map<String, String>>> getWifiHistory() => _getWifiHistory();

  /// Upsert по composite key `(ssid, bssid)`. Если уже есть — обновляет
  /// `last_seen`. Иначе добавляет в начало списка. Cap 50 (evict oldest).
  static Future<void> addToWifiHistory(String ssid, String bssid) =>
      _addToWifiHistory(ssid, bssid);

  static Future<void> removeFromWifiHistory(String ssid, String bssid) =>
      _removeFromWifiHistory(ssid, bssid);

  static Future<void> clearWifiHistory() => setVar('wifi_history', '[]');

  /// §051 Phase 3 — flag для auto-record visited Wi-Fi networks в
  /// `wifi_history`. Default false — silent network logging это privacy
  /// след даже local-only. Юзер включает в Settings → Diagnostics когда
  /// захочет. Stickiness threshold 5 минут (см. `WifiNetworkObserver`).
  static Future<bool> getAutoRecordWifi() async =>
      (await getVar('auto_record_wifi_history', 'false')) == 'true';

  static Future<void> setAutoRecordWifi(bool enabled) =>
      setVar('auto_record_wifi_history', enabled ? 'true' : 'false');

  /// §220 — разрешить поворот UI (landscape). Default false — жёсткий портрет,
  /// как было всегда; поведение телефонов не меняется. Toggle в App Settings →
  /// Appearance; применяется сразу через `applyAllowRotationSetting()`
  /// (main.dart), без рестарта.
  static Future<bool> getAllowRotation() async =>
      (await getVar('allow_rotation', 'false')) == 'true';

  static Future<void> setAllowRotation(bool enabled) =>
      setVar('allow_rotation', enabled ? 'true' : 'false');

  /// §541 — две колонки списка узлов при ширине ≥ 600 dp (§537). Default
  /// true. Toggle в App Settings → Appearance → Node list. [nodeListTwoColumns]
  /// — живое значение для списка на главном экране: смена применяется без
  /// перезапуска; геттер синхронизирует его с хранилищем (старт, restore).
  static final ValueNotifier<bool> nodeListTwoColumns = ValueNotifier<bool>(true);

  static Future<bool> getNodeListTwoColumns() async {
    final v = (await getVar('node_list_two_columns', 'true')) != 'false';
    nodeListTwoColumns.value = v;
    return v;
  }

  static Future<void> setNodeListTwoColumns(bool enabled) {
    nodeListTwoColumns.value = enabled;
    return setVar('node_list_two_columns', enabled ? 'true' : 'false');
  }

  /// §735 — тема из системной палитры (Material You, Android 12+). Default
  /// false: вид приложения не меняется, пока пользователь не включит.
  static Future<bool> getDynamicColor() async =>
      (await getVar('dynamic_color', 'false')) == 'true';

  static Future<void> setDynamicColor(bool enabled) =>
      setVar('dynamic_color', enabled ? 'true' : 'false');

  /// §279 — допустимые значения `app_language`. Неизвестное (hand-edited
  /// бэкап, будущие языки) → 'system'.
  static const appLanguageValues = {'system', 'en', 'ru', 'zh'};

  /// §279 — язык приложения. Default 'system' — следовать языку устройства.
  /// Запись из кода приложения — только через LocaleController.set()
  /// (владелец пайплайна); прямой setAppLanguage — storage-половина.
  static Future<String> getAppLanguage() async {
    final v = await getVar('app_language', 'system');
    return appLanguageValues.contains(v) ? v : 'system';
  }

  static Future<void> setAppLanguage(String value) async {
    final v = appLanguageValues.contains(value) ? value : 'system';
    await setVar('app_language', v);
    await _mirrorAppLanguageToNative(v);
  }

  /// §425 — регион использования приложения (см. `UsageRegion`). `auto` —
  /// по стране сети/локали, `none` — без региона, иначе код страны (нижний
  /// регистр, 2 буквы). Прочее → `auto`.
  static const regionAuto = 'auto';
  static const regionNone = 'none';

  static String normalizeRegion(String value) {
    final v = value.trim().toLowerCase();
    if (v == regionAuto || v == regionNone) return v;
    return RegExp(r'^[a-z]{2}$').hasMatch(v) ? v : regionAuto;
  }

  static Future<String> getRegion() async =>
      normalizeRegion(await getVar('region', regionAuto));

  static Future<void> setRegion(String value) =>
      setVar('region', normalizeRegion(value));

  // ---------------------------------------------------------------------------
  // App update check (§036) — GitHub Releases polling on launch with 24h cap.
  // Sideload-flow: SnackBar → user opens release page in browser → downloads
  // APK manually. No in-app installer.
  // ---------------------------------------------------------------------------

  /// §395 — дефолт `false`: до ответа на first-run-промпт
  /// (`maybeShowUpdateCheckPrompt`) приложение в сеть за релизами не ходит.
  /// Фоновый запрос без явного согласия — anti-feature `Tracking` по правилам
  /// F-Droid, а установка могла прийти из любого клиента каталога.
  static Future<bool> getAutoCheckUpdates() async =>
      (await getVar('auto_check_updates', 'false')) != 'false';

  static Future<void> setAutoCheckUpdates(bool enabled) =>
      setVar('auto_check_updates', enabled ? 'true' : 'false');

  static Future<DateTime?> getLastUpdateCheck() async {
    final raw = await getVar('last_update_check_at', '');
    return raw.isEmpty ? null : DateTime.tryParse(raw);
  }

  static Future<void> setLastUpdateCheck(DateTime dt) =>
      setVar('last_update_check_at', dt.toUtc().toIso8601String());

  /// Cached latest release tag — снэкбар при следующем запуске показываем
  /// сразу, не ждём сетевого fetch'а.
  static Future<String> getLastKnownVersion() async =>
      getVar('last_known_version', '');

  static Future<void> setLastKnownVersion(String tag) =>
      setVar('last_known_version', tag);

  /// Тег который юзер уже dismiss'нул — снэкбар для него не показываем.
  /// При новом релизе тег меняется, dismissed становится stale → показываем.
  static Future<String> getDismissedUpdateVersion() async =>
      getVar('dismissed_update_version', '');

  static Future<void> setDismissedUpdateVersion(String tag) =>
      setVar('dismissed_update_version', tag);

  /// Задача 724 — тег Направления, выбранного на главном экране последним.
  /// Не config-var: в конфиг ядра не идёт, dirty не поднимает.
  static Future<String> getHomeDirection() async =>
      getVar('home_direction', '');

  static Future<void> setHomeDirection(String tag) =>
      setVar('home_direction', tag);

  // ---------------------------------------------------------------------------
  // Краш-репорты ядра (§316) — отметка «про этот краш уже сказали».
  // ---------------------------------------------------------------------------

  /// Штамп (`имя@mtime`, см. `CrashReports.stamp`) последнего краш-репорта,
  /// про который баннер уже показали. Привязка к КОНКРЕТНОМУ файлу, а не
  /// счётчик показов: повторный запуск молчит, новый краш — говорит.
  static Future<String> getShownCrashStamp() async =>
      getVar('shown_crash_stamp', '');

  static Future<void> setShownCrashStamp(String stamp) =>
      setVar('shown_crash_stamp', stamp);

  /// §761 — отметка «плашку выпадающих цепочек скрыли» (хеш собранного
  /// конфига и отказов, `chainTroubleStamp`). Новая сборка с другим
  /// конфигом — другая отметка, плашка возвращается.
  static Future<String> getDismissedChainTroubleStamp() async =>
      getVar('dismissed_chain_trouble_stamp', '');

  static Future<void> setDismissedChainTroubleStamp(String stamp) =>
      setVar('dismissed_chain_trouble_stamp', stamp);

  // ---------------------------------------------------------------------------
  // Debug API (§031) — runtime toggle, bearer token, port.
  // ---------------------------------------------------------------------------

  static const int debugPortDefault = 9269;

  /// §141 P2.4d — допустимый диапазон Debug API-порта. Раньше `1024`/`49151`
  /// были захардкожены в 3 местах (этот валидатор, app_settings_screen,
  /// diagnostics_tab helperText). Единый источник.
  static const int debugPortMin = 1024;
  static const int debugPortMax = 49151;

  static Future<bool> getDebugEnabled() async =>
      (await getVar('debug_enabled', 'false')) == 'true';

  static Future<void> setDebugEnabled(bool enabled) =>
      setVar('debug_enabled', enabled ? 'true' : 'false');

  static Future<String> getDebugToken() async => getVar('debug_token', '');

  static Future<void> setDebugToken(String token) =>
      setVar('debug_token', token);

  static Future<int> getDebugPort() async {
    final raw = await getVar('debug_port', '$debugPortDefault');
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < debugPortMin || parsed > debugPortMax) {
      return debugPortDefault;
    }
    return parsed;
  }

  static Future<void> setDebugPort(int port) =>
      setVar('debug_port', port.toString());

  // ---------------------------------------------------------------------------
  // Automation API (§047) — public broadcast intents (Tasker / Macrodroid).
  //
  // Все ключи default false — фича opt-in, по умолчанию receiver disabled и
  // эмиттер молчит. Барьер приёма — мастер-toggle (receiver enabled=false).
  // Per-app пропуск удалён (§157 — permission-чек в broadcast недетерминирован).
  // ---------------------------------------------------------------------------

  /// Мастер-toggle приёма команд автоматизации. При смене вызывается
  /// `setComponentEnabledSetting` на native — receiver включается/выключается.
  static Future<bool> getAutomationReceiveEnabled() async =>
      (await getVar('automation_receive_enabled', 'false')) == 'true';

  static Future<void> setAutomationReceiveEnabled(bool enabled) =>
      setVar('automation_receive_enabled', enabled ? 'true' : 'false');

  /// Emit-категория: lifecycle (VPN_CONNECTED/DISCONNECTED/ERROR/REVOKED +
  /// UPDATE_AVAILABLE/PERMISSION_NEEDED).
  static Future<bool> getAutomationEmitLifecycle() async =>
      (await getVar('automation_emit_lifecycle', 'false')) == 'true';

  static Future<void> setAutomationEmitLifecycle(bool enabled) =>
      setVar('automation_emit_lifecycle', enabled ? 'true' : 'false');

  /// Emit-категория: state (ACTIVE_NODE_CHANGED / ACTIVE_GROUP_CHANGED).
  static Future<bool> getAutomationEmitState() async =>
      (await getVar('automation_emit_state', 'false')) == 'true';

  static Future<void> setAutomationEmitState(bool enabled) =>
      setVar('automation_emit_state', enabled ? 'true' : 'false');

  /// Emit-категория: subscription (SUB_REFRESHED / SUB_REFRESH_FAILED).
  static Future<bool> getAutomationEmitSubs() async =>
      (await getVar('automation_emit_subs', 'false')) == 'true';

  static Future<void> setAutomationEmitSubs(bool enabled) =>
      setVar('automation_emit_subs', enabled ? 'true' : 'false');

  /// Emit-категория: health (зарезервирована под §042 watchdog).
  static Future<bool> getAutomationEmitHealth() async =>
      (await getVar('automation_emit_health', 'false')) == 'true';

  static Future<void> setAutomationEmitHealth(bool enabled) =>
      setVar('automation_emit_health', enabled ? 'true' : 'false');

  /// Флаг «explainer-диалог при первом включении emit-категории уже показан».
  static Future<bool> getAutomationExplainerShown() async =>
      (await getVar('automation_explainer_shown_v1', 'false')) == 'true';

  static Future<void> setAutomationExplainerShown(bool shown) =>
      setVar('automation_explainer_shown_v1', shown ? 'true' : 'false');

  /// §721 — тумблер «AI assistant control»: Android AppFunctions (16+)
  /// startVpn / stopVpn / getVpnStatus. Default OFF. Native — зеркало
  /// `boxvpn_boot.appfunctions_enabled` + состояние функций в системе.
  static Future<bool> getAppFunctionsEnabled() async =>
      (await getVar('appfunctions_enabled', 'false')) == 'true';

  static Future<void> setAppFunctionsEnabled(bool enabled) =>
      setVar('appfunctions_enabled', enabled ? 'true' : 'false');

  /// §750 — тумблер «Let assistants change settings»: шлюз ассистента к
  /// Debug API исполняет группу «Изменения» (правила, Направления,
  /// источники). Default OFF. Читает только Dart-шлюз, зеркала в натив нет.
  static Future<bool> getAppFunctionsAllowChanges() async =>
      (await getVar('appfunctions_allow_changes', 'false')) == 'true';

  static Future<void> setAppFunctionsAllowChanges(bool enabled) =>
      setVar('appfunctions_allow_changes', enabled ? 'true' : 'false');

  // ---------------------------------------------------------------------------
  // Backup snapshot (§031) — dump/export/replace всего `lxbox_settings.json`.
  // ---------------------------------------------------------------------------

  /// Снимок всего `_cache` для `/state/storage` (§031). Возвращает
  /// глубокую копию — сериализатор сам фильтрует по allow-list,
  /// чтобы не утекли чувствительные поля (debug_token, subscription URLs).
  static Future<Map<String, dynamic>> dumpCache() => _dumpCache();

  /// Backup: глубокая копия всего `lxbox_settings.json` для export'а через
  /// [BackupService]. То же, что [dumpCache], кроме стека TUN: файл может
  /// открыть L×Box на ядре 1.14, а оно значения `go` не знает (815).
  static Future<Map<String, dynamic>> exportRaw() async {
    final doc = await dumpCache();
    exportTunStackIn(doc);
    return doc;
  }

  /// §439 §3.5 — документ `lxbox_settings.json.v0.bak`: состояние хранения
  /// формы 2.23.2 на момент миграции. null — копии нет или она не читается.
  static Future<Map<String, dynamic>?> exportV0Backup() => _readV0Backup();

  /// §439 §3.1 шаг 2 — тег preset-сервера DNS → `preset_id` по шаблону для
  /// [migrateStorageDoc] на входах старой формы. Шаблон не загрузился — пусто:
  /// preset-серверы получают `ref` = тег.
  static Future<Map<String, String>> presetIdsForMigration() =>
      _presetIdsForMigration();

  /// §439 п. 8 — тела подписок документа [doc] формы 2.23.2 из `sub_cache`
  /// («адрес → тело») для [migrateStorageDoc] на входах старой формы: ссылки
  /// на узлы подписок переводятся в пары тем же словарём, что в `_load`.
  /// Кэша нет — пусто.
  static Future<Map<String, String>> subscriptionBodiesForMigration(
          Map<String, dynamic> doc) =>
      _subscriptionBodiesForMigration(doc);

  /// §413 — подключи `vars` Debug API: секрет и адрес сервера конкретного
  /// устройства. Экспорт их по умолчанию не включает; замена
  /// ([replaceRaw], `merge=false`) переносит их из текущего стораджа, если
  /// во входящем снимке их нет.
  ///
  /// §607 — сюда же закрепление конфига (§037): без Debug API его не снять,
  /// поэтому оно едет категорией Debug API config вместе с ним, а не App
  /// settings (иначе restore App settings привозил замок без Debug API и
  /// пересборка вставала).
  static const Set<String> debugApiVarKeys = {
    'debug_enabled',
    'debug_token',
    'debug_port',
    'config_locked_for_debug',
  };

  /// §607 — зеркало тумблеров VPN (§189): свойство устройства, как флаги
  /// [startupPromptVarKeys]. Из снимка [replaceRaw] не берётся (тумблеры
  /// восстанавливает блок `vpn_settings`), в отброшенные не попадает, замена
  /// оставляет секцию получателя.
  static const String nativePrefsKey = 'native_prefs';

  /// §447 — одноразовые флаги стартовых промптов («уже спрашивали»): свойство
  /// устройства, а не настройка. Полная замена ([replaceRaw], `merge=false`)
  /// переносит их из текущего стораджа, как [debugApiVarKeys], если во
  /// входящем снимке их нет: иначе после restore на холодном старте заново
  /// всплывали «Add tile» и «Check for updates?». В allowlist импорта их нет —
  /// из файла они не приходят вовсе; §600 — при этом импорт пропускает их
  /// молча, не записывая в отброшенные «неизвестные» ключи.
  static const String batteryPromptVar = 'wizard_battery_v1';
  static const String addTilePromptVar = 'wizard_addtile_v1';
  static const String updateCheckPromptVar = 'wizard_update_check_v1';
  static const String notificationPromptVar = 'notif_perm_prompted_v1';

  /// Задача 782 — разовое уведомление о миграции «все узлы»: JSON-список
  /// удалённых узлов папок со счётчиками переведённых на vpn-1 ссылок. Ставит
  /// миграция, снимает показ (`maybeShowFolderAutoNodesNotice`). Нет ключа —
  /// показывать нечего.
  static const String folderAutoNodesNoticeVar = 'folder_auto_nodes_notice_v1';
  static const Set<String> startupPromptVarKeys = {
    batteryPromptVar,
    addTilePromptVar,
    updateCheckPromptVar,
    notificationPromptVar,
    folderAutoNodesNoticeVar,
  };

  /// Backup: применить snapshot. `merge=false` (default) — replace (overwrite
  /// cache + flush на disk), `merge=true` — top-level merge: присутствующие в
  /// [snapshot] ключи overwrite, отсутствующие — keep. `vars` мерджится
  /// recursively (subkey-level upsert) при `merge=true`.
  ///
  /// §159 — применяет default-deny allowlist (см. [allowedTopLevelKeys] /
  /// [allowedVarKeys]). Возвращает список **отброшенных** ключей (top-level имена
  /// + `vars.<key>` для подключей) — caller логирует в applog и показывает юзеру.
  ///
  /// §599 — [keepTopLevel] / [keepVar] (только при `merge=false`): ключи
  /// верхнего уровня и подключи `vars`, которые замена оставляет получателю
  /// (неотмеченные категории бэкапа). null — замена всего документа.
  static Future<List<String>> replaceRaw(
    Map<String, dynamic> snapshot, {
    bool merge = false,
    bool Function(String key)? keepTopLevel,
    bool Function(String varKey)? keepVar,
    void Function(StorageMergeStats stats)? onMerged,
    bool? noSubscriptions,
  }) =>
      _replaceRaw(snapshot,
          merge: merge,
          keepTopLevel: keepTopLevel,
          keepVar: keepVar,
          onMerged: onMerged,
          noSubscriptions: noSubscriptions);

  /// §633 — итог Merge снимка [snapshot] с текущим документом без записи
  /// (превью импорта): тот же фильтр входа и то же слияние, что у
  /// [replaceRaw] с `merge: true`.
  static Future<StorageMergeStats> previewMergeRaw(
          Map<String, dynamic> snapshot) =>
      _previewMergeRaw(snapshot);

  // ---------------------------------------------------------------------------
  // Tunnel apps — OS-level split-tunneling (§046)
  //
  // Storage shape: `{mode: "off"|"allow"|"deny", packages: [pkg, ...]}`.
  // Builder transforms into `inbound[tun].include_package` (mode=allow) или
  // `exclude_package` (mode=deny); mode=off → ничего не пишем (sing-box default
  // = всё через tun).
  //
  // Native слой (BoxVpnService.kt:557-560) уже умеет — просто читает
  // `options.includePackage`/`excludePackage` от libbox и зовёт
  // `VpnService.Builder.addAllowedApplication`/`addDisallowedApplication`.
  // applies на `builder.establish()` — на изменение нужен FULL VPN restart.
  // ---------------------------------------------------------------------------

  static const _tunAppsModeOff = 'off';
  static const _tunAppsModeAllow = 'allow';
  static const _tunAppsModeDeny = 'deny';

  /// Возвращает текущий tun-apps config. Default: `{mode: 'off', packages: []}`
  /// — backward-compat для existing юзеров.
  static Future<TunAppsConfig> getTunApps() => _getTunApps();

  /// Persist `tun_apps`. Caller передаёт финальный shape, мы только проверяем
  /// валидность. Дубликаты в `packages` schлопываются (idempotent).
  static Future<void> setTunApps(TunAppsConfig cfg, {bool flush = true}) =>
      _setTunApps(cfg, flush: flush);

  // ---------------------------------------------------------------------------
  // VPN mode — Proxy / VPN / VPN+Proxy (§119)
  //
  // Storage shape: `{mode, proxy_port, proxy_listen, proxy_auth_enabled,
  // proxy_username, proxy_password}`. Билдер (`applyVpnMode`) трансформирует
  // config.inbounds: mode=vpn → tun (как сейчас); mode=proxy → mixed без tun
  // (libbox не зовёт openTun → нет establish); mode=vpn_proxy → tun + mixed.
  // Смена inbounds → FULL VPN restart (наследуется от config-dirty машинерии).
  // ---------------------------------------------------------------------------

  static const _vpnModeVpn = 'vpn';
  static const _vpnModeProxy = 'proxy';
  static const _vpnModeVpnProxy = 'vpn_proxy';

  /// Возвращает текущий VPN-mode config. Default: `mode=vpn` —
  /// backward-compat для existing юзеров (= текущее поведение).
  static Future<VpnModeConfig> getVpnMode() => _getVpnMode();

  /// Persist `vpn_mode`. Caller передаёт финальный shape; валидируем mode.
  static Future<void> setVpnMode(VpnModeConfig cfg, {bool flush = true}) =>
      _setVpnMode(cfg, flush: flush);

  // §189 native_prefs — JSON-зеркало Android-prefs. JSON = истина, native =
  // рабочая копия. Все писатели идут через setNativeBool/setNativeBackgroundMode
  // (write-through: JSON + зеркало в native). См. settings_storage/native_prefs.dart.
  static Future<Map<String, dynamic>> getNativePrefs() => _getNativePrefs();
  static Future<bool> getNativeBool(String key) => _getNativeBool(key);
  static Future<String> getNativeBackgroundMode() => _getNativeBackgroundMode();
  static Future<void> setNativeBool(String key, bool value) =>
      _setNativeBool(key, value);
  static Future<void> setNativeBackgroundMode(String wireValue) =>
      _setNativeBackgroundMode(wireValue);
  // §271 — memory limit ядра (wire-значения в MemoryLimitSetting).
  static Future<String> getNativeMemoryLimit() => _getNativeMemoryLimit();
  static Future<void> setNativeMemoryLimit(String wireValue) =>
      _setNativeMemoryLimit(wireValue);
  // §707 итер. 9 — тема приложения (AppThemeModeSetting): только JSON.
  static Future<String> getNativeThemeMode() => _getNativeThemeMode();
  static Future<void> setNativeThemeMode(String value) =>
      _setNativeThemeMode(value);
  static Future<bool> hasNativeThemeMode() => _hasNativeThemeMode();

  /// Старт: bootstrap (первый запуск §189 — seed native⇒JSON) или sync
  /// (JSON⇒native). Зовётся из app init до UI.
  static Future<void> bootstrapAndSyncNativePrefs() async {
    await _bootstrapAndSyncNativePrefs();
    nativePrefsGeneration.value++;
  }

  /// §707 итер. 9 — поколение секции `native_prefs`: растёт после импорта
  /// бэкапа ([applyNativePrefsBackup]) и после пересинка на старте или при
  /// смене Workspaces ([bootstrapAndSyncNativePrefs]). Слушатели, живущие в
  /// памяти (тема в `ThemeNotifier`), перечитывают хранилище по нему, а не
  /// по перезапуску. Обычные сеттеры поколение не трогают: их вызывает тот
  /// же экран, что и держит значение.
  static final ValueNotifier<int> nativePrefsGeneration = ValueNotifier<int>(0);

  /// §189 — единая сериализация backup-блока vpn_settings (состав/дефолты/типы
  /// в одном месте). backup_service и Debug-handler делегируют сюда.
  static Future<Map<String, dynamic>> exportNativePrefsBackup() =>
      _exportToBackupMap();
  ///
  /// §633 — [onlyMissing]: Merge — применяются только ключи, которых нет в
  /// зеркале `native_prefs` получателя; прочие отдаются в [onKept].
  static Future<int> applyNativePrefsBackup(Map<String, dynamic> data,
      {void Function(String, Object)? onError,
      bool onlyMissing = false,
      void Function(String key)? onKept}) async {
    final n = await _applyFromBackupMap(data,
        onError: onError, onlyMissing: onlyMissing, onKept: onKept);
    nativePrefsGeneration.value++;
    return n;
  }

  /// §192 — зеркалить has_tun (производное от vpn_mode) в native. Гейтит
  /// VpnService.prepare(). Зовётся при смене режима в Mode-вкладке.
  static Future<void> setNativeHasTun(bool hasTun) => _setNativeHasTun(hasTun);

  // ---------------------------------------------------------------------------
  // §025 — Cloudflare WARP account cache. Закешированный аккаунт переиспользуется
  // при повторном «Get WARP» (идемпотентность), null = не зарегистрирован.
  // ---------------------------------------------------------------------------

  /// Закешированный WARP-аккаунт или null.
  static Future<WarpAccount?> getWarpAccount() => _getWarpAccount();

  /// Persist (или очистить при null) WARP-аккаунт.
  static Future<void> setWarpAccount(WarpAccount? account,
          {bool flush = true}) =>
      _setWarpAccount(account, flush: flush);

  /// §130 — закешированный MASQUE-WARP аккаунт или null.
  static Future<MasqueAccount?> getMasqueAccount() => _getMasqueAccount();

  /// §130 — persist (или очистить при null) MASQUE-WARP аккаунт.
  static Future<void> setMasqueAccount(MasqueAccount? account,
          {bool flush = true}) =>
      _setMasqueAccount(account, flush: flush);
}

/// §515 — чтение хранилища из зоны [SettingsStorage.runAsSceneOwner], чей
/// владелец уже не владеет сценой (слот сменился или идёт смена).
class StaleSceneOwnerError implements Exception {
  const StaleSceneOwnerError();

  @override
  String toString() => 'StaleSceneOwnerError: workspace changed under the '
      'writer, settings access dropped';
}
