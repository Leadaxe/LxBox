/// Ключи верхнего уровня `lxbox_settings.json` в форме контракта 1.0
/// (§439 §1.1): одно место на репозитории хранения, миграцию и Debug API.
///
/// Имена формы 2.23.2 (`server_lists`, `chains`, `custom_rules`,
/// `dns_options`) здесь не объявляются: после 2.23.3 их знает только
/// читатель старой формы (`storage_migration/`).
library;

/// Признак формы документа. Нет ключа — форма 2.23.2.
const String kStorageVersionKey = 'storage_version';

/// Текущая форма: записи `sources[]`, `rules[]`, `dns{}` контракта 1.0.
/// 2 — §773: режим авто-группы `fastest` | `balancer` | `hold` | `failover`
/// (в форме 1 — `least_test` | `round_robin` | `failover` = Hold).
/// 3 — версия IP не навязывается: стратегии, которые ставила галка IPv6,
/// переведены в «не задано», стратегия общего `resolve` — в записи пресета
/// traffic-processing (`storage_migration/ip_version_not_forced.dart`).
/// 4 — `handshake_detour_warmup: true` в тексте узла значит «при каждом
/// открытии»; прежнее `true` снято (`storage_migration/warmup_true_to_auto.dart`).
const int kStorageVersion = 4;

/// §612 — маркер one-shot миграции режима автовыбора от `passive_check`
/// (`least_test` → `failover`). Guard, как `directions_migrated`.
const String kUrltestModeMigratedKey = 'urltest_mode_migrated';

/// §757 — маркер разовой перезаписи рукописных ссылок `rule_set` на прежние
/// теги наборов собственных правил (контракт 1.1.182, TASKS_LXBOX §185).
const String kRuleSetTagsMigratedKey = 'rule_set_tags_migrated';

/// Маркер разовой замены коротких имён серверов и наборов пресета полными
/// (`services/dns/preset_full_names.dart`).
const String kPresetNamesFullKey = 'preset_names_full';

/// Фича 033 (задача 782 W3) — маркер разового удаления узлов автовыбора
/// папок в режиме «все узлы» (решение владельца 01.12.2026).
const String kFolderAllAutoNodesRemovedKey = 'folder_all_auto_nodes_removed';

/// Маркер разового включения серверов WARP по MASQUE, которые выключил дефект
/// 2.27.0 (`SubscriptionController.restoreMasqueRejects`). Ключ устройства: в
/// бэкап не едет — импорт и так снимает вердикты ядра.
const String kMasqueRejectsRestoredKey = 'masque_rejects_restored';

/// Источники: подписка, сервер, папка, цепочка — в порядке списка (§509).
const String kSourcesKey = 'sources';

/// Правила маршрута.
const String kRulesKey = 'rules';

/// §704 — миксины: пользовательские вставки в итоговый конфиг ядра,
/// список в порядке применения.
const String kMixinsKey = 'mixins';

/// DNS-записи: объект `{servers[], rules[]}`.
const String kDnsKey = 'dns';

/// Серверы внутри [kDnsKey].
const String kDnsServersKey = 'servers';

/// Правила внутри [kDnsKey].
const String kDnsRulesKey = 'rules';

/// Бюджет узлов — общий лимит узлов приложения (ручные + включённые члены
/// папок + доли подписок). Нет ключа — дефолт `1000`.
const String kNodeBudgetKey = 'node_budget';
