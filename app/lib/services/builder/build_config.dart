import 'dart:convert';


import '../copy_names.dart';
import '../../models/direction.dart';
import '../../models/mixin.dart';
import '../../models/custom_rule.dart';
import '../../models/dns_ref.dart';
import '../../models/emit_context.dart';
import '../../models/node_spec.dart' show AutoSelectSpec, NodeSpec, TailscaleSpec;
import '../../models/node_warning.dart';
import '../../models/parser_config.dart';
import '../../models/server_list.dart';
import '../../models/link_group.dart';
import '../../models/source_chain.dart';
import '../../models/tls_policy.dart';
import '../contract/group_genus.dart';
import '../../models/singbox_entry.dart';
import '../../models/template_vars.dart';
import '../../config/consts.dart';
import '../../models/validation.dart';
import '../app_log.dart';
import '../json_clone.dart';
import '../node_hash.dart';
import '../safe_regex.dart';
import '../rule_set_downloader.dart';
import '../storage_migration/ip_version_not_forced.dart'
    show kTrafficProcessingPresetId;
import '../storage_migration/rule_set_cache_ids.dart';
import '../tailscale_state/state_keys.dart';
import '../settings_storage.dart';
import '../template_loader.dart';
import '../tun_stack.dart';
import 'chain_nodes.dart';
import 'core_chain_capability.dart';
import 'dns_ip_rules.dart';
import 'fast_fail.dart';
import 'if_engine.dart';
import 'link_group_build.dart';
import '../mixins/mixin_apply.dart';
import '../rule_target_servers.dart' show folderTargetTags;
import 'handshake_detour.dart';
import 'tailscale_direct_detour.dart';
import 'node_link_resolve.dart';
import 'rule_order.dart';
import 'post_steps.dart';
import '../chains/chain_takeover.dart'
    show ChainTakeoverFault, applyChainTakeover;
import 'preset_expand.dart' show PresetNode;
import 'nat64_mtu.dart';
import 'node_successor.dart';
import 'line_tags_gate.dart';
import 'omit_defaults.dart';
import 'registry_gate.dart';
import 'rule_origins.dart';
import 'rule_set_registry.dart';
import 'server_list_build.dart';
import 'source_replace_build.dart';
import 'sniff_guard.dart';
import 'taildrop_emit.dart';
import 'validator.dart';

export 'post_steps.dart'
    show CapturedTarget, DroppedDnsDetour, DroppedRuleTarget;

/// Результат сборки — готовый JSON + валидация + warnings + generated-vars
/// которые контроллеру надо записать обратно в storage (Clash API port/secret
/// — рандомизируются здесь на первом запуске).
class BuildResult {
  final String configJson;
  final Map<String, dynamic> config; // тот же config, но как Map (для тестов/debug)
  final ValidationResult validation;
  final List<String> emitWarnings;
  final Map<String, String> generatedVars; // подмножество vars, которые сгенерились в процессе

  /// §274 — display-имена Направлений, у которых непустой node_filter отсёк все
  /// ноды (Направление живёт на fallback-опциях: block-default, либо
  /// direct/block по include-галкам). UI показывает по ним транзиентный
  /// SnackBar; фактический исход — в тексте [emitWarnings]/AppLog.
  final List<String> directionsWithoutNodes;

  /// §784 — правила, снятые сборкой из-за цели, которой нет в конфиге
  /// ([dropDanglingRuleTargets]). Хранилище не трогается; UI показывает по
  /// ним транзиентный SnackBar на Home, EN-строки — в [emitWarnings].
  final List<DroppedRuleTarget> droppedRuleTargets;

  /// §784 — `route_final` из настроек, которого нет в конфиге: сборка
  /// переключила маршрут по умолчанию на vpn-1. `null` — переключения не
  /// было. Показывается тем же SnackBar, что и [droppedRuleTargets].
  final String? routeFinalMissing;

  /// §784 — DNS-серверы, выпавшие из конфига из-за `detour` на тег, которого
  /// в конфиге нет (на DNS-шаге и повторно после санитайзера). Показываются
  /// тем же SnackBar, что и [droppedRuleTargets].
  final List<DroppedDnsDetour> droppedDnsDetours;

  /// Задача 790 — цели правил и detour DNS, выбранные сервером, под чьим
  /// тегом в конфиге теперь узел подписки или папки ([findCapturedTargets]).
  /// Правило не снимается; Home показывает тем же SnackBar, что и
  /// [droppedRuleTargets].
  final List<CapturedTarget> capturedTargets;

  /// Фича 478 / PARSING_PRINCIPLES §9.3 — обратное отображение «финальный тег собранного
  /// конфига → исходный узел». Строит его та же сборка, которая теги и
  /// выдала, поэтому производные записи (хоп цепочки, узел папки, префикс
  /// подписки, WARP) ведут к своему ИСХОДНОМУ узлу.
  ///
  /// Карта НЕ полная: узлы, отсеянные гейтами и разбором, в ней не лежат, а
  /// служебные записи приложения (direct, block, группы, Направления) своего
  /// узла не имеют вовсе. Тег без узла сопоставленным не считается —
  /// автоматики нет (§9.3).
  final Map<String, NodeSpec> nodeByEmittedTag;

  /// §505 — предупреждения сборки (гард реестра) по финальному config-тегу.
  final Map<String, List<NodeWarning>> nodeBuildWarningsByEmittedTag;

  /// §555 — предупреждения движка шаблона за эту сборку (вид
  /// `template_degraded` контракта 1.1.69/1.1.70): код реестра с параметрами,
  /// без дублей по (код, параметры), в порядке первого появления. Их
  /// EN-строки стоят ПЕРВЫМИ в [emitWarnings]; сохранение они не блокируют.
  final List<TemplateWarning> templateWarnings;

  /// Контракт 1.1.80 — коды реестра уровня сборки с параметрами
  /// (`replace_tag_conflict`, `replace_group_empty`). Их EN-строки идут в
  /// [emitWarnings]; список — для сверки кодов и поверхностей UI.
  final List<RegistryWarning> buildCodes;

  /// §615 — коды отчёта сборки, адресованные источнику целиком, по `id`
  /// источника (`node_detour_through_group` и его замены у опустевшего
  /// Направления, `detour_unavailable`; одна запись на пару источник ×
  /// группа). Счётчик предупреждений строки подписки/папки.
  final Map<String, List<RegistryWarning>> sourceBuildCodes;

  /// §675 — итоговый тег узла автовыбора (§322) → его spec. Отдельно от
  /// [nodeByEmittedTag]: группа — не узел. Экран ищет по нему значки пула.
  final Map<String, AutoSelectSpec> groupByEmittedTag;

  /// §704 — конфиг до миксинов (`null` — список миксинов пуст, совпадает с
  /// [config]). База предпросмотра и подсказок формы миксина: собранный
  /// конфиг уже несёт включённые миксины, и предпросмотр по нему применил
  /// бы миксин дважды.
  final Map<String, dynamic>? configBeforeMixins;

  /// §771 — кто выпустил каждую запись `route.rules` / `dns.rules` итогового
  /// конфига: по ней вкладка Rules раскладывает счётчики ядра.
  final RuleOrigins ruleOrigins;

  const BuildResult({
    required this.configJson,
    required this.config,
    this.configBeforeMixins,
    this.ruleOrigins = const RuleOrigins(),
    required this.validation,
    required this.emitWarnings,
    required this.generatedVars,
    this.directionsWithoutNodes = const [],
    this.droppedRuleTargets = const [],
    this.routeFinalMissing,
    this.droppedDnsDetours = const [],
    this.capturedTargets = const [],
    this.nodeByEmittedTag = const {},
    this.nodeBuildWarningsByEmittedTag = const {},
    this.templateWarnings = const [],
    this.buildCodes = const [],
    this.sourceBuildCodes = const {},
    this.groupByEmittedTag = const {},
  });
}

/// Настройки сборки — то что UI/контроллер прокидывает в `buildConfig`.
class BuildSettings {
  final Map<String, String> userVars;
  final Set<String> enabledGroups;
  final List<CustomRule> customRules;
  final String routeFinal;

  /// §125 — Направления роутинга (source-of-truth состава). Пусто = старое
  /// поведение через template.groupTemplates (для тестов без storage).
  final List<Direction> directions;

  /// §393 C2/C3 — источники-цепочки хопов (SPEC 110), в порядке объявления.
  /// Порядок нормативен: позиция вправе сослаться только на цепочку,
  /// объявленную ВЫШЕ, — этим исключены циклы между цепочками.
  final List<SourceChain> chains;

  /// Фича 033 (задача 782) — группы из ссылок в порядке списка источников:
  /// порядок нормативен — кольцо группа ↔ группа рвётся у верхней.
  final List<LinkGroup> linkGroups;

  /// §393 C5 — версия установленного ядра (`Libbox.version()`), например
  /// `"1.14.0-lx.27-rc.6"`. Гейт возможностей живёт в СБОРКЕ, а не в UI:
  /// ядро без `with_lx_chain` отвергает конфиг ЦЕЛИКОМ на неизвестном типе
  /// outbound'а, и одна цепочка оставила бы пользователя вообще без VPN.
  ///
  /// Пусто = ядро не ответило → fail-open, цепочки эмитятся (деградировать
  /// на догадке значило бы отнять рабочий маршрут; подробности —
  /// `core_chain_capability.dart`).
  final String coreVersion;

  /// Контракт 1.1.60 (§56) — теги сборки ядра для узлового гейта реестра
  /// (`build_tag` + `on_core_unsupported`). Дефолт — теги встроенного AAR
  /// ([kCoreBuildTags]); `null` — теги неизвестны, гейт по тегу не
  /// применяется.
  final Set<String>? coreBuildTags;

  /// §046: OS-level split-tunneling apps list. `null` = pipeline возьмёт
  /// дефолт (mode=off — все apps через tun, sing-box обычное поведение).
  final TunAppsConfig? tunApps;

  /// §119: VPN-mode (proxy/vpn/vpn_proxy). `null` = mode=vpn (текущее
  /// поведение, post-step no-op).
  final VpnModeConfig? vpnMode;

  /// §435 — корень для `state_directory` узлов Tailscale: native
  /// `Context.filesDir` (тот же канал, что у §316). Каталог узла —
  /// `<корень>/tailscale/<имя>` подставляется при эмиссии, если в теле поля
  /// нет; в хранимое тело путь не пишется. Пусто (юнит-тесты, канал не
  /// ответил) — поле не пишется, ядро возьмёт свой дефолт.
  final String tailscaleStateRoot;

  /// §445 — имена каталогов узлов из индекса `tailscale_state.json`
  /// (`TailscaleStateStore.prepareForBuild`), карта по ссылке узла. `null` —
  /// индекса нет (тесты, сбой): имя по финальному тегу, как в 2.24.0.
  final Map<NodeSpec, String>? tailscaleStateDirs;

  /// §704 — миксины итогового конфига в порядке применения (выключенные
  /// пропускаются). Применяются последним шагом сборки, после
  /// `sanitizeOutboundGraph`, до `validateConfig`.
  final List<Mixin> mixins;

  const BuildSettings({
    this.userVars = const {},
    this.enabledGroups = const {},
    this.customRules = const [],
    this.routeFinal = '',
    this.directions = const [],
    this.chains = const [],
    this.linkGroups = const [],
    this.coreVersion = '',
    this.coreBuildTags = kCoreBuildTags,
    this.tunApps,
    this.vpnMode,
    this.tailscaleStateRoot = '',
    this.tailscaleStateDirs,
    this.mixins = const [],
  });
}

/// **Единственная точка сборки sing-box конфига** (§3.4).
///
/// Вход: список подписок + параметры. Выход: готовый JSON-конфиг.
/// GUI/контроллер ничего про wizard template, dedup, preset-группы знать
/// не должен.
///
/// Шаги (все inline):
/// 1. Load wizard template.
/// 2. Merge template defaults + user overrides → vars (§122: clash_api удалён).
/// 3. Deep-copy template.config, substitute vars.
/// 4. Пройти по `lists` → `nodes`, применить `DetourPolicy`, дедуп тегов с
///    учётом `tagPrefix`, emit() → разложить по outbounds/endpoints.
/// 5. Собрать preset-группы (vpn-1/2/3 + auto).
/// 6. Applied selectable rules, app rules, route final.
/// 7. Post-steps: tls_fragment, custom DNS.
/// 8. Validate → вернуть BuildResult с готовым `configJson`.
///
/// §555 — вся сборка идёт в зоне накопителя [TemplateWarnings]: коды движка
/// шаблона (главный конфиг, тела пресетов, шаблонные DNS-серверы) собираются
/// с параметрами и дедупом и уходят в [BuildResult.templateWarnings].
Future<BuildResult> buildConfig({
  required List<ServerList> lists,
  BuildSettings settings = const BuildSettings(),
  WizardTemplate? template,
}) {
  final templateWarnings = TemplateWarnings();
  return collectTemplateWarnings(
    templateWarnings,
    () => _buildConfig(
      lists: lists,
      settings: settings,
      template: template,
      templateWarnings: templateWarnings,
    ),
  ).then((r) => r!);
}

/// §674 — пул кандидатов Направлений: ровно тот список тегов, из которого
/// [buildConfig] формирует состав селектора `<tag>` ДО фильтра Направления
/// (`selectorTags`: узлы источников, свёртки, цепочки — после отбраковок
/// detour-резолвера, гарда реестра и свёрток). Та же сборка, остановленная
/// до групп Направлений и пост-шагов: без чтения и записи хранилища (пост-шаги
/// DNS пишут его), без сети, без ядра. Превью фильтра в UI фильтрует этот
/// список [Direction.filterNodeTags] — тем же фильтром, что и сборка.
Future<List<String>> buildDirectionPool({
  required List<ServerList> lists,
  BuildSettings settings = const BuildSettings(),
  WizardTemplate? template,
}) async {
  final pool = <String>[];
  final templateWarnings = TemplateWarnings();
  await collectTemplateWarnings(
    templateWarnings,
    () => _buildConfig(
      lists: lists,
      settings: settings,
      template: template,
      templateWarnings: templateWarnings,
      poolSink: pool,
    ),
  );
  return pool;
}

/// EN-строка предупреждения шаблона для [BuildResult.emitWarnings]: заголовок
/// кода из реестра с подстановкой параметров.
String _renderTemplateWarning(TemplateWarning w) =>
    'Template: ${RegistryWarning(code: w.code, params: w.params).renderEn()}';

/// §580 — границы int-переменных шаблона, у которых они есть
/// (TEMPLATE_LANG §6.8). Экран не сохраняет значение вне границ, сборка его
/// не подставляет.
const Map<String, (int, int)> kVarIntBounds = {
  'dns_cache_capacity': (1024, 65535),
};

/// Значение [raw] переменной [name] — целое в её границах (переменная без
/// границ — всегда да).
bool varIntInBounds(String name, String raw) {
  final b = kVarIntBounds[name];
  if (b == null) return true;
  final n = int.tryParse(raw.trim());
  return n != null && n >= b.$1 && n <= b.$2;
}

/// [poolSink] не null — §674: сборка кладёт в него пул кандидатов
/// Направлений и возвращает null, не доходя до групп и пост-шагов.
Future<BuildResult?> _buildConfig({
  required List<ServerList> lists,
  required BuildSettings settings,
  required WizardTemplate? template,
  required TemplateWarnings templateWarnings,
  List<String>? poolSink,
}) async {
  template ??= await TemplateLoader.load();

  // Merge template defaults + user overrides.
  final vars = <String, String>{};
  // §120: ноды переменных (метаданные: type) — из шаблона, единственный источник
  // правды о типе. Значение — из state (ниже). byName нужен резолверу для
  // coerce по node.type.
  final byName = <String, WizardVar>{};
  for (final v in template.vars) {
    // §643 (D-132) — `internal`: значение состояния не читается, действует
    // `default_value`; `unique` у `text_list` — значение без дублей.
    final raw = applyVarUnique(
        v,
        v.isInternal
            ? v.defaultValue
            : (settings.userVars[v.name] ?? v.defaultValue));
    // §161 backstop: пустое required-поле с непустым default → default. Ловит
    // источники в обход UI (импорт бэкапа/пресета, legacy-state с пустым
    // значением — напр. стёртый tolerance). ДО _substituteVars, не трогает
    // #if-логику. secret/optional (required:false) исключены — для них пусто
    // легитимно.
    vars[v.name] =
        (raw.isEmpty && v.required && v.defaultValue.isNotEmpty && v.type != 'secret')
            ? v.defaultValue
            : raw;
    byName[v.name] = v;
  }
  // §580 (TEMPLATE_LANG §6.8) — сохранённое вне границ (правка файла руками,
  // импорт) в конфиг не уходит: действует значение по умолчанию шаблона.
  for (final e in kVarIntBounds.entries) {
    final v = byName[e.key];
    final raw = vars[e.key];
    if (v == null || raw == null) continue;
    if (!varIntInBounds(e.key, raw)) vars[e.key] = v.defaultValue;
  }
  // 815 — `go` получает только ядро, которое его знает (1.15+).
  final tunStack = vars[kTunStackVar];
  if (tunStack != null) {
    vars[kTunStackVar] = tunStackForCore(
      tunStack,
      coreVersion: settings.coreVersion,
      stored: (settings.userVars[kTunStackVar] ?? '').isNotEmpty,
    );
  }
  // Также пропускаем user-override'ы, которые могут прийти вне template.vars
  // (например, clash_api/secret, сохранённые раньше).
  for (final e in settings.userVars.entries) {
    vars.putIfAbsent(e.key, () => e.value);
  }

  // §122 Фаза 1b — clash_api БОЛЬШЕ НЕ инжектится: ядро rc.3 собрано без
  // with_clash_api (server вырезан, §1a), и блок experimental.clash_api в конфиге
  // даёт ФАТАЛЬНЫЙ отказ старта ("clash api is not included in this build").
  // Управление — через CommandClient (§122). `_ensureClashApiDefaults` удалён.
  final generatedVars = <String, String>{};

  // §120/§119: проброс VPN-mode в плоский vars ПРЯМЫМ присваиванием (live
  // VpnModeConfig побеждает любой залежавшийся flat-userVar — НЕ putIfAbsent).
  // Делается ДО _substituteVars, т.к. #if в
  // шаблоне (tun-in/mixed-in/route-rules) гейтится по @vpn_mode/@proxy_*.
  // applyVpnMode удалён — вся структура теперь декларативна в шаблоне.
  final vpnMode = settings.vpnMode;
  if (vpnMode != null) {
    vars['vpn_mode'] = vpnMode.mode;
    vars['proxy_type'] = vpnMode.proxyProtocol;
    vars['proxy_listen'] = vpnMode.proxyListen;
    vars['proxy_port'] = '${vpnMode.proxyPort}';
    vars['proxy_user'] = vpnMode.proxyUsername;
    vars['proxy_pass'] = vpnMode.proxyPassword;
    // proxy_auth несёт ЭФФЕКТИВНЫЙ флаг: effectiveAuth (0.0.0.0 форсит) И
    // непустой пароль — иначе users отсутствует (защита 067 от [{"":""}]).
    vars['proxy_auth'] =
        (vpnMode.effectiveAuth && vpnMode.proxyPassword.isNotEmpty)
            ? 'true'
            : 'false';
    // §629 — системный HTTP-прокси VPN-сети: без TUN объявлять нечего.
    vars['sys_proxy'] =
        (vpnMode.systemProxyEnabled && vpnMode.mode != 'proxy')
            ? 'true'
            : 'false';
    vars['sys_proxy_port'] = '${vpnMode.effectiveSystemProxyPort}';
  } else {
    vars['vpn_mode'] = 'vpn'; // degrade к tun-only (иначе пустой inbounds[])
    vars['sys_proxy'] = 'false';
  }

  final resolve = makeResolver(vars, byName);

  final config = deepCopyJson(template.config);
  _substituteVars(config, resolve);

  // §120: sniff-rule теперь обёрнут #if @sniff_enabled в шаблоне — отдельный
  // removal-шаг не нужен (walker дропает array-element при false).

  const tvars = TemplateVars.empty;

  // Реестр rule_set/rules инициализируется из template — template может
  // содержать built-in inline rule_set (например `ru-domains`). Реестр
  // живёт один на весь buildConfig, доступен post-steps'ам через прямой
  // параметр, а ServerList.build'у — через `ctx.ruleSets`.
  final route = config['route'] as Map<String, dynamic>? ?? {};
  final ruleSets = RuleSetRegistry(
    initialRuleSets: route['rule_set'] as List<dynamic>? ?? const [],
    initialRules: route['rules'] as List<dynamic>? ?? const [],
  );

  // §125 — Направления из storage (source-of-truth). Если пусто (тесты без storage /
  // первый билд до миграции) — синтезируем из template.groupTemplates через ту
  // же seed-логику, что и one-shot миграция, чтобы билдер всегда работал с
  // List<Direction> единообразно. autoTags больше не нужен: каждое Направление делает
  // свой urltest-двойник по своему node-set. Резолвится ДО эмита узлов:
  // теги Направлений резервируются в аллокаторе (§351).
  final directions = settings.directions.isNotEmpty
      ? settings.directions
      : _directionsFromTemplate(
          template.groupTemplates, settings.enabledGroups, resolve);

  // buildConfig — тонкий оркестратор. ServerList.build(ctx) сам решает
  // политику, аллоцирует теги через ctx, регистрирует в selector/auto.
  //
  // §351 — теги Направлений (селектор + auto-двойник) резервируются заранее:
  // _buildDirectionGroups эмитит их с фиксированным `c.tag` МИМО allocateTag,
  // и узел подписки с меткой `vpn-1` дал бы дубль тега → отказ ядра на
  // старте. С резервом такой узел получает суффикс `-N` штатным путём.
  // autoTag резервируем всегда, хотя эмитится он условно: пере-резерв лишь
  // добавит суффикс узлу-тёзке, а обратная ошибка стоила бы старта.
  //
  // §393 A3 — резерв идёт по ВСЕМ Направлениям, а не по активным
  // (`enabled || required`). Зеркалить фильтр `_buildDirectionGroups` было
  // ошибкой: тег ВЫКЛЮЧЕННОГО Направления не резервировался, узел подписки
  // с таким же именем занимал literal-тег, и `include`-ссылка на выключенное
  // Направление резолвилась НЕ в дроп с warning'ом (её цели в конфиге нет),
  // а В УЗЕЛ-ТЁЗКУ — который к тому же уже лежал в составе от `nodesFor`.
  // Пользователь получал «vpn-2» опцией, ведущей в чужой сервер. Резерв
  // выключенного тега стоит ровно суффикс узлу-тёзке; ошибка стоила
  // молчаливой подмены маршрута.
  //
  // §439 (D-112) — словарь целей ссылок на узлы: контейнеры сборки (включая
  // выключенные — ссылка на них «нет узла», а не «источник удалён») и
  // корневые имена (служебные outbound'ы шаблона, Направления и их `-auto`).
  // Финальные теги узлов под их адресами записывает `ServerList.build`.
  final linkTargets = NodeLinkTargets()
    ..addRootNames([
      for (final raw in (config['outbounds'] as List<dynamic>? ?? const []))
        if (raw is Map && raw['tag'] is String) raw['tag'] as String,
      for (final c in directions) ...[c.tag, c.autoTag],
    ]);
  for (final list in lists) {
    if (list is! UserServer) {
      linkTargets.noteContainer(list.id, list.name,
          kind: containerKindOf(list));
    }
  }
  // Фича 565 фаза B (§74 п.5) — имена свёрток заняты: узел-тёзка получает
  // суффикс штатным путём, как у тегов Направлений.
  final replaceNames = sourceReplaceNames(lists);
  // §77 п.5 (контракт 1.1.80) — тег свёртки, совпавший с Направлением (или
  // его двойником), со свёрткой выше по списку или с тегом шаблона: свёртка
  // не собирается, источник идёт несвёрнутым, код в отчёте сборки.
  final replaceConflicts = findReplaceTagConflicts(
    lists,
    directionNames: {for (final c in directions) ...[c.tag, c.autoTag]},
    systemNames: {
      ...kReservedDirectionTags,
      // Фича 033 — теги групп из ссылок: корневые имена.
      for (final g in settings.linkGroups) g.tag,
      for (final raw in (config['outbounds'] as List<dynamic>? ?? const []))
        if (raw is Map && raw['tag'] is String) raw['tag'] as String,
    },
  );
  final ctx = _BuildCtx(
    tvars,
    ruleSets,
    reservedTags: [
      for (final c in directions) ...[c.tag, c.autoTag],
      ...replaceNames,
      // Фича 033 — теги групп (и выключенных: ссылка на выключенную группу
      // не должна уехать в узел-тёзку), как у Направлений §351.
      for (final g in settings.linkGroups) g.tag,
    ],
    coreVersion: settings.coreVersion,
    linkTargets: linkTargets,
    blockedReplaces: {for (final c in replaceConflicts) c.listId},
  );
  for (final list in lists) {
    list.build(ctx);
  }
  // Фича 565 фаза B — имя свёртки, у которой на сборке есть члены, —
  // корневая цель ссылок (detour `{tag}`). Свёртка без членов группы не даст,
  // и ссылка на неё обязана не разрешиться (fail-closed), а не уйти напрямую.
  linkTargets.addRootNames([
    for (final p in ctx.replacePlans)
      if (p.selectorMembers.isNotEmpty || p.autoMembers.isNotEmpty)
        ...p.replace.names,
  ]);
  // §439 / §739 — второй проход: detour-ссылки → финальные теги. Ссылка не
  // разрешилась — detour снят, носитель остаётся (код `detour_unavailable`);
  // ссылка на себя и кольцо — носители выпадают.
  // Фича 033 — теги включённых групп из ссылок — корневые имена: detour
  // (решение владельца 01.12.2026, паритет с лаунчером: корневая группа —
  // цель detour, 006 · P12 для неё снят), позиция цепочки и член другой
  // группы вправе их назвать. Выключенная группа целью не становится —
  // ссылка на неё недоступна (`detour_unavailable`). Группа, которая потом
  // опустеет, оставит висячий detour или позицию — их снимет граф-санитайзер
  // (detour — с тем же `detour_unavailable`, цепочку — целиком). Кольцо
  // «узел с detour на группу, в составе которой он сам» рвёт сборка групп:
  // узел выпадает из состава (`group_member_dropped`).
  final enabledGroupTags = [
    for (final g in settings.linkGroups)
      if (g.enabled) g.tag,
  ];
  linkTargets.addRootNames(enabledGroupTags);
  final detourReport = resolveDeferredDetours(ctx.deferredDetours, linkTargets);
  // Помощники WARP: тег узла → помощник, `id` источника. По ним до конца
  // сборки проверяется, что узел без `handshake_detour` в конфиг не ушёл.
  final handshakeSource = {
    for (final d in ctx.deferredDetours)
      if (d.handshake) d.carrier.tag: d.sourceId,
  };
  final handshakeCarriers = {
    for (final d in ctx.deferredDetours)
      if (d.handshake && !detourReport.droppedEntries.contains(d.carrier))
        d.carrier.tag: handshakeDetourOf(d.carrier.map) ?? d.link.tag,
  };
  final handshakeDrops = [...detourReport.handshakeDrops];
  ctx.dropEntries(detourReport);

  // §460 — гард реестра контракта: тела всех записей узлов чистятся по схеме
  // `body` (unknown_key / type_invalid / min_core / platform / forbidden_for).
  // Идёт ПОСЛЕ материализации источников и ДО пост-шагов: гейты ядра зависят
  // от запущенной версии, а сами записи дальше только переставляются.
  // Служебные outbound'ы шаблона и группы Направлений сюда не попадают — в
  // аккумуляторах ctx лежат только записи из источников узлов.
  final registryReport = applyRegistryGate(
    [...ctx.outbounds, ...ctx.endpoints],
    coreVersion: settings.coreVersion,
    coreBuildTags: settings.coreBuildTags,
    // §772 (волна 3) — кэш чистого вердикта: только у сборки, проба без него.
    cache: buildRegistryGateCache,
  );
  ctx.dropRegistryEntries(registryReport.dropped);
  // Реестр, который ключа не знает, снимает его как чужой: узел без ключа
  // дальше не идёт.
  if (handshakeCarriers.isNotEmpty) {
    final lost = [
      for (final e in <SingboxEntry>[...ctx.outbounds, ...ctx.endpoints])
        if (handshakeCarriers.containsKey(e.tag) &&
            handshakeDetourOf(e.map) == null)
          e,
    ];
    ctx.dropRegistryEntries(lost);
    for (final e in lost) {
      handshakeDrops.add((
        node: e.tag,
        target: handshakeCarriers[e.tag]!,
        code: kHandshakeDetourUnavailableCode,
        reason: 'this app version cannot pass it to the core',
      ));
    }
  }

  // Фича 565 фаза B (§74 п.2–4) — свёртки источников в группы: члены — узлы,
  // пережившие отбраковки выше; группа без членов не пишется.
  final buildCodes = <RegistryWarning>[
    for (final c in replaceConflicts) c.warning,
  ];
  final replaceBuild = materializeReplaceGroups(
    ctx.replacePlans,
    alive: {
      for (final e in ctx.outbounds) e.tag,
      for (final e in ctx.endpoints) e.tag,
    },
    warn: ctx.warn,
    code: buildCodes.add,
    // `@имя` в параметрах автовыбора — переменная шаблона, как у Направления.
    resolveVar: resolve,
  );
  // Выключенный источник плана не даёт: его имена тоже не написаны.
  // Свёртка в конфликте имён (§77 п.5) имя не занимает — оно владельца.
  final conflictNames = {
    for (final c in replaceConflicts) c.warning.params['tag'],
  };
  replaceBuild.dropped.addAll(replaceNames.where((n) =>
      !replaceBuild.emitted.contains(n) && !conflictNames.contains(n)));

  // §74 п.4 / §739 — detour на свёртку, опустевшую только ПОСЛЕ отбраковок
  // (ссылка разрешилась корневым именем, а группа не написана): носитель
  // остаётся, висячий detour снимет граф-санитайзер с кодом
  // `detour_unavailable`.
  _markDroppedReplaces(replaceBuild.dropped, linkTargets);

  // Warnings собираем отдельно прямым обходом (ctx их не знает).
  // §435 — кроме строк, которые `ServerList.build` отдал через `ctx.warn`.
  // Узловой гейт ядра (`tailscale_core_unsupported` и др., §56) — в
  // `registryReport.warnings`.
  final emitWarnings = <String>[
    ...ctx.warnings,
    ...detourReport.warnings,
    ...registryReport.warnings,
    // Контракт 1.1.80 — коды свёрток (`replace_tag_conflict`,
    // `replace_group_empty`) строкой по тексту реестра; сами коды — в
    // [BuildResult.buildCodes].
    for (final w in buildCodes) w.renderEn(),
  ];
  for (final list in lists) {
    if (!list.enabled) continue;
    // §283 — зеркало фильтра ServerListBuild.build: выключенная нода не
    // эмитится → её warnings не сыпем (цикл идёт по list.nodes мимо build).
    final disabledHashes = switch (list) {
      final SubscriptionServers s when s.disabledHashes.isNotEmpty =>
        s.disabledHashes,
      _ => null,
    };
    // §400 — та же карта идентичностей от полного списка, что и в билдере:
    // иначе фильтры warnings и эмиссии разошлись бы на узлах-тёзках.
    final identities =
        disabledHashes == null ? null : sourceDisableKeys(list.nodes);
    for (final node in list.nodes) {
      final identity = identities?[node];
      if (identity != null && disabledHashes!.containsKey(identity)) {
        continue;
      }
      for (final w in node.warnings) {
        final line = '${node.tag}: ${w.renderEn()}';
        if (!emitWarnings.contains(line)) emitWarnings.add(line);
      }
    }
  }

  // §393 C3 — цепочки становятся узлами ПОСЛЕ материализации ВСЕХ источников
  // и ДО сборки Направлений: их теги окончательны только теперь (подписка
  // переименовывает узлы префиксом и уникализирует дубли), а Направление
  // отбирает цепочку фильтром наравне с обычным узлом.
  //
  // Что считается известным тегом для позиции: КАЖДЫЙ эмитированный узел
  // (включая detour-серверы, которых нет в пуле отбора, — позицией они
  // законны), служебные outbound'ы шаблона (`direct-out`/`block` — форма
  // предлагает их первым хопом «без прокси») и теги ВСЕХ Направлений,
  // включая выключенные: их теги зарезервированы аллокатором (§351), и
  // ссылка на них не может уехать в узел-тёзку. Выключенное Направление в
  // конфиг не попадает — такую позицию поймает граф-санитайзер (§393 A4,
  // правило 3) и дропнет цепочку целиком уже по факту.
  final knownChainTargets = <String>{
    ...enabledGroupTags,
    for (final e in ctx.outbounds) e.tag,
    for (final e in ctx.endpoints) e.tag,
    for (final raw in (config['outbounds'] as List<dynamic>? ?? const []))
      if (raw is Map && raw['tag'] is String) raw['tag'] as String,
    for (final c in directions) c.tag,
  };
  // Цепочка выключенной папки не эмитится — как члены этой папки (у
  // лаунчера выключенный контейнер не отдаёт ни одного узла).
  final offFolders = {
    for (final l in lists)
      if (l is FolderServers && !l.enabled) l.id,
  };
  final chainResolution = resolveChains(
    [
      for (final c in settings.chains)
        c.inFolder && offFolders.contains(c.folderId)
            ? c.copyWith(enabled: false)
            : c,
    ],
    knownTags: knownChainTargets,
    targets: linkTargets,
    hopBodies: {
      for (final e in ctx.outbounds) e.tag: e.map,
      for (final e in ctx.endpoints) e.tag: e.map,
    },
    coreVersion: settings.coreVersion,
  );
  for (final d in chainResolution.degraded) {
    emitWarnings.add(d.reason);
  }
  for (final n in chainResolution.notes) {
    emitWarnings.add(n.line);
  }

  // Фича 033 (задача 782 W2) — группы из ссылок: теги цепочек уже в словаре
  // целей, состав разрешается строго по виду, кольца и пустые группы рвутся
  // здесь (`link_group_build.dart`). Без групп — пустой проход.
  final chainHops = chainHopsByTag(chainResolution.nodes);
  final detourEdges = <String, List<String>>{
    for (final e in <SingboxEntry>[...ctx.outbounds, ...ctx.endpoints])
      if (e.map['detour'] case final String d when d.isNotEmpty)
        e.tag: [d]
      else if (handshakeDetourOf(e.map) case final d?)
        e.tag: [d],
  };
  final templateTags = <String>{
    for (final raw in (config['outbounds'] as List<dynamic>? ?? const []))
      if (raw is Map && raw['tag'] is String) raw['tag'] as String,
  };
  final linkBuild = buildLinkGroups(
    settings.linkGroups,
    targets: linkTargets,
    live: {
      for (final e in ctx.outbounds) e.tag,
      for (final e in ctx.endpoints) e.tag,
      ...chainResolution.tags,
      ...replaceBuild.emitted,
      ...templateTags,
    },
    directionTargets: {
      for (final c in directions)
        if (c.enabled || c.isRequired) ...[
          c.tag,
          if (c.auto != null) c.autoTag,
        ],
    },
    directionNames: {for (final c in directions) ...[c.tag, c.autoTag]},
    edges: {...detourEdges, ...chainHops},
    resolveVar: resolve,
  );

  // §393 C3 — цепочка идёт в пул отбора Направлений последней, ПОСЛЕ узлов
  // подписок: порядок пула = порядок конфига, а цепочки эмитятся после всех
  // источников (корпус `chain_is_a_node_in_directions` нормирует именно
  // `[…узлы, hop-chain]`).
  // Фича 565 фаза B (§74 п.5) — свёрнутый источник даёт пулу ОДНОГО
  // кандидата (`tag`) вместо своих узлов.
  final selectorTags = <String>[
    ...ctx.selectorEntries.map((e) => e.tag),
    ...replaceBuild.candidates,
    ...chainResolution.tags,
    // Фича 033 — группа из ссылок — кандидат пула наравне с сервером, после
    // цепочек; в `<tag>-auto` её не пускает `groupTags` (тип `urltest`).
    ...linkBuild.groups.map((g) => g['tag'] as String),
  ];
  // §674 — превью фильтра: дальше идут группы Направлений и пост-шаги с
  // записью в хранилище, превью они не нужны.
  if (poolSink != null) {
    poolSink.addAll(selectorTags);
    return null;
  }
  // §670 — звено цепочки, которое источник пустил в селектор («Register
  // detour servers»), но не в auto («Register detour in auto group» off): в
  // пуле Направления оно есть, в `<tag>-auto` — нет. Обычный узел
  // регистрируется в оба списка и сюда не попадает.
  final autoTags = {for (final e in ctx.autoEntries) e.tag};
  final selectorOnlyTags = {
    for (final e in ctx.selectorEntries)
      if (!autoTags.contains(e.tag)) e.tag,
  };

  // §248/§254 — эмитированные узлы (те же map-объекты уходят в config ниже):
  // AWG-advisory читает типы. detour больше НЕ правится in-place (§254 —
  // детекция циклов переехала в validateConfig, конфиг не мутируется).
  // Endpoints тоже — WG/AWG живут там.
  final nodeEntries = <Map<String, dynamic>>[
    for (final e in ctx.outbounds) e.map,
    for (final e in ctx.endpoints) e.map,
    // Группы свёрток: двойник Направления их в состав не берёт.
    ...replaceBuild.groups,
    // Фича 033 — группы из ссылок: тоже.
    ...linkBuild.groups,
  ];

  final directionsWithoutNodes = <String>[]; // §274 — для SnackBar на Home
  final droppedRuleTargets = <DroppedRuleTarget>[]; // §784 — SnackBar на Home
  final capturedTargets = <CapturedTarget>[]; // задача 790 — SnackBar на Home
  String? routeFinalMissing; // §784 — SnackBar на Home
  final droppedDnsDetours = <DroppedDnsDetour>[]; // §784 — SnackBar на Home
  final presetOutbounds = _buildDirectionGroups(
    directions: directions,
    selectorTags: selectorTags,
    selectorOnlyTags: selectorOnlyTags,
    nodeEntries: nodeEntries,
    emitWarnings: emitWarnings,
    directionsWithoutNodes: directionsWithoutNodes,
    // §393 C4/T9 — карта позиций для «Направление не берёт цепочку, идущую
    // через него самого» (транзитивно).
    chainHops: chainHops,
    // Фича 565 фаза B — имена свёрток — законные опции `include`.
    includeTargets: replaceBuild.emitted,
    droppedReplaces: replaceBuild.dropped,
    // Фича 033 — группа, ведущая в Направление, в его состав не идёт.
    linkGroupTags: linkBuild.emitted,
    passEdges: {...detourEdges, ...chainHops, ...linkBuild.members},
    groupCycleCodes: linkBuild.codes,
  );

  final baseOutbounds = config['outbounds'] as List<dynamic>? ?? const [];
  config['outbounds'] = [
    ...baseOutbounds,
    ...ctx.outbounds.map((e) => e.map),
    // §393 C3 — цепочки ПЕРЕД группами Направлений: они узлы, а группы их
    // отбирают (порядок нормативен, корпус `chain_packet_order`).
    ...chainResolution.nodes,
    // Фича 565 фаза B (§74 п.3) — группы свёрток после узлов, до Направлений.
    ...replaceBuild.groups,
    // Фича 033 — группы из ссылок в порядке списка источников.
    ...linkBuild.groups,
    ...presetOutbounds,
  ];

  // §435 — `state_directory` узлов Tailscale: каталог на узел, чтобы два узла
  // tailnet не сели в общий дефолт ядра (NODE_SECTIONS.md §6). Подставляется
  // ТОЛЬКО при эмиссии и только если корень известен; в хранимое тело путь не
  // пишется (путь этой машины другой стороне бесполезен).
  // §445 — имя каталога из индекса по узлу (стабильно при переименовании и
  // смене префикса); без индекса — по финальному тегу.
  final stateRoot = settings.tailscaleStateRoot.trim();
  if (stateRoot.isNotEmpty) {
    final stateDirs = settings.tailscaleStateDirs;
    // Задача 794 — и звенья detour-цепочек: у каждого свой каталог.
    final dirByTag = <String, String>{
      if (stateDirs != null) ...{
        for (final e in ctx.emittedTagByHop.entries)
          if (stateDirs[e.key] case final String name) e.value: name,
        for (final e in ctx.emittedTagByNode.entries)
          if (stateDirs[e.key] case final String name) e.value: name,
      },
    };
    for (final ep in ctx.endpoints) {
      if (ep.map['type'] != 'tailscale') continue;
      final cur = ep.map['state_directory'];
      if (cur is String && cur.isNotEmpty) continue;
      final name = dirByTag[ep.tag];
      if (name == null && stateDirs != null) {
        AppLog.I.warning('Tailscale node "${ep.tag}" has no state record, '
            'directory named by its final tag');
      }
      ep.map['state_directory'] =
          '$stateRoot/tailscale/${name ?? tailscaleStateDirName(ep.tag)}';
    }
    // §707 — входящие Taildrop на узел: `<state_directory>/taildrop` (дефолт
    // ядра — общая папка `Taildrop` на все узлы). Явный ключ тела не
    // трогается; в хранимое тело не пишется, как и `state_directory`.
    for (final ep in ctx.endpoints) {
      if (ep.map['type'] != 'tailscale') continue;
      final cur = ep.map['taildrop_directory'];
      if (cur is String && cur.isNotEmpty) continue;
      final state = ep.map['state_directory'];
      if (state is! String || state.isEmpty) continue;
      ep.map['taildrop_directory'] = '$state/taildrop';
    }
  }
  // §707 итер. 4 — Taildrop узла выключен, пока в теле нет явного
  // `disable_taildrop: false` (контракт 1.1.150); на ядре ниже `min_core`
  // поля нет совсем. Хранимое тело не трогается.
  applyTaildropDefault(ctx.endpoints, coreVersion: settings.coreVersion);

  final nodeBodies = [
    for (final e in <SingboxEntry>[...ctx.outbounds, ...ctx.endpoints]) e.map,
  ];
  if (needsNat64Gateways(nodeBodies)) {
    final gateways = await loadNat64Gateways();
    for (final b in nodeBodies) {
      fitNat64Mtu(b, gateways);
    }
  }

  if (ctx.endpoints.isNotEmpty) {
    final baseEndpoints = config['endpoints'] as List<dynamic>? ?? const [];
    config['endpoints'] = [
      ...baseEndpoints,
      ...ctx.endpoints.map((e) => e.map),
    ];
  }

  // §578 — узлы для пресетов с обходом узлов: состав окончателен (снятия
  // detour-прохода, гейта реестра и ядра уже применены), теги финальные.
  final presetNodes = _collectPresetNodes(lists, ctx);

  // §370 — нормализация порядка по оси `num`: seed обязательного пресета
  // (traffic-processing) + разметка неразмеченных + сортировка. Гарантирует,
  // что несортируемый пресет присутствует и стоит первым, независимо от
  // storage (fresh/restore/upgrade). Критично для порядка route.rules (sniff
  // первым). Одноразово здесь → все нижеследующие проходы видят нормализованный
  // список.
  final customRules = normalizeRuleOrder(
    [...settings.customRules],
    template.selectableRules,
    template,
  );

  // Pre-resolve srs local paths (sing-box получает file:// — rule set
  // `{type: local, path: …}`). Удалённо ничего не качается.
  final srsPaths = <String, String>{};
  // §757 — старые позиционные имена файлов кэша — в имена по ссылке.
  await migrateRuleSetCacheIds(customRules);
  for (final cr in customRules) {
    if (cr is! CustomRuleTree) continue;
    // ## 12 / §757 — по файлу на каждый набор дерева; ключ — id кэша набора
    // по ссылке (`<id>~<h8>`).
    for (final cacheId in cr.cacheIds) {
      final p = await RuleSetDownloader.cachedPath(cacheId);
      if (p != null) srsPaths[cacheId] = p;
    }
  }
  // Bundle presets (spec §033, task 011) — expansion + merge. Регистрирует
  // rule-set и routing-правила в registry, extra DNS-данные возвращает для
  // передачи в applyCustomDns. Выполняется **до** applyCustomRules, чтобы
  // bundle получал свои tag'и чисто (без auto-suffix), а inline/srs правила
  // пользователя, если вдруг совпадают по name с bundle-tag'ом, ушли
  // в auto-suffix.
  //
  // Pre-resolve локально закэшированных remote rule_set'ов пресета:
  // spec §011 требует `type: local, path: <кэш>` вместо `type: remote`.
  // Ключ плоский: `<presetId>|<rule_set_tag>`.
  final presetSrsPaths =
      await cachedPresetRuleSetPaths(customRules, template.selectableRules);

  // §257: DNS-аспект пресета теперь гейтится магической var `dns_enable`
  // (внутри _applyPresetSingle) — прежний isPresetDnsEnabled из
  // dns_options.rules[kind:preset].enabled удалён (два тумблера на один
  // флаг = источник багов «поставил, а не сработало»). Запись kind:preset
  // остаётся только позиционным якорем mirror-группы (§117); её `enabled` —
  // мёртвое поле. Storage всё ещё читаем — для kind:srs cached-paths ниже.
  final dnsRulesStorage = await SettingsStorage.getDnsRulesList();

  // §033: presetIds with custom_rules.kind:preset entry AND dns_rules defined
  // in template — для auto-discovery `kind:preset` записей в dns_options.rules.
  // §121: routing-тоггл = король — выключенный пресет (cr.enabled=false) не
  // считается active'ным для DNS-правил, поэтому его kind:preset запись в
  // dns_options.rules orphan-чистится (симметрия с серверами).
  final activePresetIdsWithDnsRule = <String>{
    for (final cr in customRules)
      if (cr is CustomRulePreset && cr.enabled && cr.presetId.isNotEmpty)
        if (template.selectableRules
            .any((p) => p.presetId == cr.presetId && p.dnsRules.isNotEmpty))
          cr.presetId,
  };

  // §033: Resolve cached paths for kind:srs DNS-rules. Same RuleSetDownloader
  // as routing srs but separate id namespace (prefix `ds_` vs route's `r_`).
  final dnsSrsCachedPaths = <String, String>{};
  for (final entry in dnsRulesStorage.whereType<DnsRuleSrs>()) {
    final p = await RuleSetDownloader.cachedPath(entry.id);
    if (p != null) dnsSrsCachedPaths[entry.id] = p;
  }

  // §062: единый entry-point — обходит все custom rules (preset/inline/srs)
  // в storage order, dispatch по kind. Сохраняет user-managed order между
  // kind'ами (старый pipeline разделял на 2 прохода что ломало порядок).
  final unifiedApply = applyAllCustomRules(
    ruleSets,
    customRules,
    template.selectableRules,
    srsPaths: srsPaths,
    presetSrsPaths: presetSrsPaths,
    globalVars: vars, // §265 — ref-vars резолвятся из flat global vars
    presetNodes: presetNodes, // §578
  );
  emitWarnings.addAll(unifiedApply.warnings);

  // Flush реестра в config.route. Один раз в конце — следующие post-steps
  // (tls_fragment, mixed_case_sni) не трогают rule_set/rules.
  route['rule_set'] = ruleSets.getRuleSets();
  route['rules'] = ruleSets.getRules();
  config['route'] = route;

  // Корневой блок `lx` ядра (SPEC 098) пишет `config` шаблона (§709 итер. 3,
  // контракт 1.1.151): переменные секций Network / WireGuard / QUIC, ключ —
  // только при значении, отличном от дефолта ядра. Пустой `lx` ядро (≥ lx.13)
  // читает как отсутствующий — снимаем его, чтобы конфиг не менялся.
  // §729 — `lx.sniff_guard` ядро знает с lx.34; ниже блок снимается.
  applySniffGuardGate(config, coreVersion: settings.coreVersion);
  if (config['lx'] is Map && (config['lx'] as Map).isEmpty) config.remove('lx');
  // 814 — быстрый отказ туннеля: пара ключей, только ядру, которое их знает.
  // Выключатель — переменная пресета Traffic Processing.
  final trafficPreset = template.selectableRules
      .where((sr) => sr.presetId == kTrafficProcessingPresetId)
      .firstOrNull;
  final trafficRule = customRules
      .where((cr) => cr.presetId == kTrafficProcessingPresetId)
      .firstOrNull;
  applyFastFail(
    config,
    coreVersion: settings.coreVersion,
    sniffOwner: trafficRule?.id,
    enabled: trafficPreset == null ||
        trafficRule == null ||
        presetBoolVar(trafficRule, trafficPreset, kFastFailVar) != false,
  );

  // §125 — деградация dangling route_final → vpn-1. Ссылка на удалённое Направление
  // или legacy ✨auto (которого больше нет, Решение 2/3) схлопывается в vpn-1
  // (неудаляем → всегда валидная мишень).
  // §219 — валидные мишени берём из ФАКТИЧЕСКИ эмитированных `presetOutbounds`
  // (теги селекторов + auto-двойники), а не переугадываем `[tag, autoTag]`:
  // auto-двойник `<tag>-auto` эмитится лишь при `auto != null && nodes.isNotEmpty`
  // (см. `_buildDirectionGroups`), поэтому статичный `autoTag` для Направления с пустым
  // node-set давал бы висячую ссылку в конфиге (fatal в sing-box).
  // §274 — detour-Направления валидные rules-мишени (вычитание detourDirectionTags
  // из validFinals снято вместе с взаимоисключением ролей §248).
  if (settings.routeFinal.isNotEmpty) {
    final validFinals = <String>{
      kDirectOutboundTag,
      kBlockOutboundTag, // §201 — block системный outbound, валидная route_final-мишень
      for (final o in presetOutbounds)
        if (o['tag'] is String) o['tag'] as String,
      ...replaceBuild.emitted, // фича 565 фаза B — корневые имена свёрток
      ...linkBuild.emitted, // фича 033 — группы из ссылок
    };
    var finalTag = settings.routeFinal;
    final literal = kRouteFinalLiterals[finalTag];
    if (literal != null) {
      emitWarnings.add('Route final "$finalTag" is not an outbound — '
          'switched to $literal.');
      finalTag = literal;
    } else if (!validFinals.contains(finalTag)) {
      emitWarnings.add(
          'Route final "$finalTag" no longer exists — switched to vpn-1.');
      routeFinalMissing = finalTag; // §784 — снек на Home
      finalTag = 'vpn-1';
    }
    route['final'] = finalTag;
  }

  // Фича 565 фаза B (§74 п.4) — правило на свёртку, чья группа не написана
  // (ноль узлов): цель подменяется на `route.final`, если он жив, иначе
  // правило снимается. Включённое правило с целью в никуда роняет конфиг.
  // Фича 033 — то же для групп из ссылок: выключенной или опустевшей.
  if (replaceBuild.dropped.isNotEmpty || linkBuild.dropped.isNotEmpty) {
    emitWarnings.addAll(retargetRulesOffDroppedReplaces(
      route,
      {...replaceBuild.dropped, ...linkBuild.dropped},
      liveFinals: {
        kDirectOutboundTag,
        kBlockOutboundTag,
        for (final o in presetOutbounds)
          if (o['tag'] is String) o['tag'] as String,
        ...replaceBuild.emitted,
        ...linkBuild.emitted,
      },
    ));
  }

  // Контракт 1.1.65 — поля, уступающие дописанному сборкой `detour`
  // (`listen_port` WireGuard), снимаются кодом связи реестра. Контракт 1.1.84
  // — туда же `tls.fragment` (`detour_with_tls_fragment`). Код ложится и в
  // предупреждения узла по его config-тегу — рядом с кодами гарда реестра.
  // §577 — тела авторских записей (identity: карты тел и есть элементы
  // `outbounds[]`/`endpoints[]` конфига).
  final authoredBodies = Set<Map<String, dynamic>>.identity()
    ..addAll([
      for (final e in <SingboxEntry>[...ctx.outbounds, ...ctx.endpoints])
        if (e.authored) e.map,
    ]);
  for (final w in applyDetourYields(config, authored: authoredBodies)) {
    emitWarnings
        .add(w.applied ? w.renderEn() : '${w.renderEn()} (not applied)');
    if (w.ownerTag.isNotEmpty) {
      registryReport.warningsByEmittedTag
          .putIfAbsent(w.ownerTag, () => [])
          .add(w);
    }
  }
  // §636 — уровни узла и источника поверх глобальных `vars`.
  applyTlsFragment(config, vars, byTag: ctx.tlsByTag);
  applyMixedCaseSni(config, vars, byTag: ctx.tlsByTag);

  // §419 / §441 — умолчания шаблона резолверов DNS: замены битых ссылок
  // (сервер пресета ушёл — [healDanglingDnsResolvers]; сервер выпал из-за
  // висячего detour — [healDetourDroppedDnsRefs] внутри applyCustomDns).
  final resolverDefaults = <String, String>{
    for (final name in const ['dns_final', 'dns_default_domain_resolver'])
      name: byName[name]?.defaultValue ?? '',
  };

  // §695 итерация 4 — группы без единого включённого члена: не в конфиге.
  final emptyDnsGroups = <String>{};
  await applyCustomDns(
    config,
    template.dnsOptions,
    extraServers: unifiedApply.extraDnsServers,
    extraServerPresetIds: unifiedApply.dnsServerPresetIdByTag,
    extraDnsRulesByPresetId: unifiedApply.dnsRulesByPresetId,
    activePresetIdsWithDnsRule: activePresetIdsWithDnsRule,
    dnsSrsCachedPaths: dnsSrsCachedPaths,
    dnsMirrors: unifiedApply.dnsMirrors,
    warningsOut: emitWarnings, // §312 — дропы членов DNS-групп
    droppedDnsDetoursOut: droppedDnsDetours, // §784 — SnackBar на Home
    emptyDnsGroupsOut: emptyDnsGroups, // §695 итерация 4
    resolverDefaults: resolverDefaults, // §441 — Н10
    globalVars: vars, // §555/§570 — тела шаблонных серверов видят весь шаблон
    // §695 правило 5 — выбранное в пикерах включается в списке.
    resolverPickers: (
      dnsFinal: vars['dns_final'] ?? '',
      defaultResolver: vars['dns_default_domain_resolver'] ?? '',
    ),
    coreVersion: settings.coreVersion, // §699 — гейт `hosts` у DNS-групп
  );

  // §119/§120: VPN-mode (tun-in/mixed-in/route-rules) теперь декларативен —
  // резолвится #if-walker'ом в substitution-фазе (выше, по @vpn_mode/@proxy_*).
  // applyVpnMode удалён. К этому моменту inbounds[] уже финальный: в proxy
  // tun-in физически отсутствует → applyTunPackages (по type=='tun') no-op'ит.

  // §046: OS-level split-tunneling. Должен быть **последним** post-step'ом —
  // финальный transform tun-inbound, после всего остального.
  if (settings.tunApps != null) {
    applyTunPackages(config, settings.tunApps!);
  }

  // §691 — «Bypass the tunnel»: строка не-CIDR или накрывающая адрес TUN
  // снимается с предупреждением (иначе ядро не стартует или туннель мёртв).
  emitWarnings.addAll(healTunRouteExclude(config));

  // §247 — деградация битых `server`-ссылок у resolve-правил (симметрично
  // detour-heal выше): ядро валит каждое сматчившееся соединение лениво
  // («DNS server not found»), а не на старте — validator этого не видит.
  // Снятый server → резолв через обычный DNS-роутинг.
  final healedResolve = healDanglingResolveServers(config);
  for (final h in healedResolve) {
    emitWarnings.add(
        'Resolve server removed: route rule #${h.ruleIndex} referenced '
        'missing DNS server "${h.target}" — falling back to DNS routing.');
  }

  // §680 — `domain_resolver` DNS-сервера на тег вне `dns.servers` (новый
  // дефолт var шаблона указывает на сервер, которого в списке нет): ключ
  // снимается, ядро берёт `route.default_domain_resolver`.
  emitWarnings.addAll(healDanglingDnsServerResolvers(config));

  // §419 — битые `dns.final` / `route.default_domain_resolver` (сервер
  // выключенного/удалённого пресета) → дефолт шаблона, var уходит в
  // generatedVars и персистится контроллером. Иначе каждая сборка — fatal
  // DanglingDnsServerRef, а автосброс §121 срабатывал только при открытии
  // экрана DNS Settings: плашка «Settings changed» висела вечно.
  final healedResolvers = healDanglingDnsResolvers(
    config,
    defaults: resolverDefaults,
    // §695 итерация 4 — замена только из списка DNS пользователя.
    presetTags: unifiedApply.dnsServerPresetIdByTag.keys.toSet(),
  );
  for (final h in healedResolvers) {
    // §695 итерация 4 — группа выпала оттого, что все её члены выключены:
    // выбор пользователя цел, замена только в этом конфиге (как у лаунчера,
    // SPEC 212) — включит члена, и ссылка вернётся к группе.
    if (emptyDnsGroups.contains(h.from)) {
      emitWarnings.add('${h.field} switched to "${h.to}" in this config: '
          'DNS group "${h.from}" has no enabled servers.');
      continue;
    }
    generatedVars[h.varName] = h.to;
    emitWarnings.add(
        '${h.field} reset to "${h.to}": DNS server "${h.from}" '
        'is not in the list.');
  }

  // §695 итерация 4 — `domain_resolver` узла на сервер вне конфига
  // (выключен, удалён, опустевшая группа) → резолвер по умолчанию этого
  // конфига, без записи в настройки.
  emitWarnings.addAll(healDanglingNodeDomainResolvers(config));

  // 692 — IP-адресам не место в правилах DNS. После починки тегов пресетов:
  // состав набора ищется по итоговому тегу.
  final ruleNames = {for (final r in customRules) r.id: r.name};
  emitWarnings.addAll(dropDnsIpMatches(
      config, await dnsRuleSetContents(config),
      ruleNames: ruleNames));

  // §246 hotfix — легаси `strategy` в dns.rules × query_type/ip_version
  // (FakeIP §228, Force IPv4 §253) = fatal у ядра 1.14 на старте. Снимаем
  // strategy, если несовместимая пара присутствует (деградация вместо
  // мёртвого VPN).
  final healedDnsStrategy = healLegacyDnsStrategy(config);
  if (healedDnsStrategy.isNotEmpty) {
    emitWarnings.add(
        'DNS rule strategy removed on rules ${healedDnsStrategy.join(", ")}: '
        'incompatible with query_type/ip_version DNS rules (e.g. FakeIP or '
        'Force IPv4) — kernel would reject the config. Resolution falls back '
        'to the global DNS strategy.');
  }

  // 817 — строгий разбор правил ядром.
  emitWarnings.addAll(healCoreStrictRules(
    config,
    coreVersion: settings.coreVersion,
    ruleNames: ruleNames,
  ));
  final pairHealed =
      healTlsFragmentPair(config, coreVersion: settings.coreVersion);
  if (pairHealed.isNotEmpty) {
    emitWarnings.add('TLS Fragment and TLS Record Fragment are both on for '
        '${pairHealed.length} server(s). The core takes only one of them, '
        'TLS Record Fragment is used.');
  }

  // §281 — неизвестный uTLS fingerprint = fatal у ядра при создании outbound
  // («unknown uTLS fingerprint») — конфиг не встаёт целиком. Парсер уже
  // канонизирует на входе (xray-псевдонимы hellochrome_* → chrome, мусор →
  // chrome); этот post-step — страховка для путей мимо парсера.
  final healedFingerprints = healUnknownUtlsFingerprints(config,
      authored: authoredBodies);
  for (final h in healedFingerprints) {
    emitWarnings.add(
        'Fingerprint replaced: outbound "${h.owner}" had unknown uTLS '
        'fingerprint "${h.original}" — using "chrome" instead.');
  }

  // §343 — битый REALITY-блок (short_id нечётный/не-hex/>16, public_key не
  // X25519) = fatal ВСЕГО конфига на старте ядра. Парсер гейтит на входе
  // (§169/§343), этот post-step — страховка для путей мимо парсера (raw
  // JSON, §302 import rules, vars). Битое значение отбрасывается, нода
  // деградирует — VPN стартует.
  final healedReality = healInvalidReality(config, authored: authoredBodies);
  for (final h in healedReality) {
    emitWarnings.add(h.field == 'short_id'
        ? 'REALITY short_id cleared: outbound "${h.owner}" had invalid '
            'hex "${h.original}" — kernel would reject the whole config.'
        : 'REALITY removed: outbound "${h.owner}" had invalid public_key '
            '"${h.original}" — node degraded to plain TLS.');
  }

  // Контракт 1.1.254 — ядру 1.15 узел WARP MASQUE пишется новой формой, в
  // `endpoints`. Здесь: тела больше никто не правит, а ссылки на снятый узел
  // дочистят шаги ниже. Невыразимый узел обычно снят раньше, гардом реестра.
  final promoted = promoteNodes(config, coreVersion: settings.coreVersion);
  for (final d in [...promoted.dropped, ...promoted.lost]) {
    emitWarnings.add('${d.tag}: ${reportLineOf(d.warning)}');
    registryReport.warningsByEmittedTag
        .putIfAbsent(d.tag, () => [])
        .add(d.warning);
  }
  omitDefaults(config, coreVersion: settings.coreVersion);
  final removedLines =
      removeUnreadableLines(config, coreVersion: settings.coreVersion);

  handshakeDrops.addAll(dropLostHandshakes(config, handshakeCarriers));

  // §393 A4 — ФИНАЛЬНЫЙ граф-санитайзер. Последняя точка, где виден весь
  // outbound-граф целиком: все heal'ы выше уже отработали и могли сделать
  // висячими новые ссылки (снятый REALITY ноду не дропает, но §302-патч или
  // выключенная подписка — вполне). Поглощает §172 `healDanglingDetours`:
  // висячий detour — лишь одно из его правил, и агрегация «Detour removed»
  // (§377, одна строка на target) переехала внутрь. Здесь же чинятся
  // члены-призраки групп, `default` вне состава (L1 — иначе ядро отвергает
  // конфиг целиком) и кольца зависимостей — ДО валидатора, чей §254-fatal
  // остаётся последним рубежом на неразруленное.
  // §761 — ядро v1.14.4-lx.37-rc.2 само ставит `detour` узлам позиций ≥ 1
  // цепочек: одному узлу или группе нужен один путь, фиксированный локальный
  // порт у такого узла — ошибка загрузки. Цепочка с кольцом, конфликтом или
  // портом выпадает (ссылки на неё дочищает санитайзер ниже), порт не
  // снимается — как у лаунчера.
  final graphCodes = <RegistryWarning>[];
  emitWarnings.addAll(applyChainTakeover(config, onFailure: (f) {
    if (f.fault != ChainTakeoverFault.handshakeDetour) return;
    buildCodes.add(RegistryWarning(
      code: kChainHopHandshakeDetourCode,
      params: {
        'chain': f.chain,
        'node': f.tag,
        'position': '${f.position + 1}',
      },
      ownerTag: f.chain,
    ));
  }));
  final detourThroughGroup = <(String, String)>[];
  final detourUnavailable = <(String, String)>[...detourReport.unavailable];
  // Служебные строки санитайзера о Направлении в block: в журнал идут ниже,
  // если о нём нет записи реестра (контракт 1.1.222).
  final blockedDirectionLines = <(String, String)>[];
  emitWarnings.addAll(sanitizeOutboundGraph(
    config,
    directionTags: {for (final c in directions) c.tag},
    onDefaultDropped: graphCodes.add,
    onDetourThroughGroup: (node, group) =>
        detourThroughGroup.add((node, group)),
    onDetourUnavailable: (node, target) =>
        detourUnavailable.add((node, target)),
    onBlockedDirectionLine: (dir, line) =>
        blockedDirectionLines.add((dir, line)),
    onHandshakeUnavailable: (node, target, reason) => handshakeDrops.add((
      node: node,
      target: target,
      code: kHandshakeDetourUnavailableCode,
      reason: reason,
    )),
  ));
  // Прямые соединения Tailscale через detour: после санитайзера, он последним
  // снимает недоступный `detour`.
  final directDetourCodes = [
    for (final w in applyDirectViaDetour(
      config,
      {
        for (final list in lists)
          if (list.enabled)
            for (final n in _directViaDetourNodes(list))
              ?ctx.emittedTagByNode[n],
      },
      coreVersion: settings.coreVersion,
    ))
      // Свой ключ рядом с портом гард реестра уже снял и назвал.
      if (!(registryReport.warningsByEmittedTag[w.ownerTag] ?? const [])
          .any((x) => x is RegistryWarning && x.code == w.code))
        w,
  ];
  // Фича 033 — группа из ссылок, снятая санитайзером уже после сборки
  // (её единственный член — двойник `-auto`, который не написан, и т. п.):
  // правила и `route.final` на неё уводятся так же, иначе висячая цель
  // роняет конфиг целиком.
  if (linkBuild.emitted.isNotEmpty) {
    final liveAfter = <String>{
      for (final key in const ['outbounds', 'endpoints'])
        for (final o in (config[key] as List<dynamic>? ?? const []))
          if (o is Map && o['tag'] is String) o['tag'] as String,
    };
    final goneLate = {
      for (final t in linkBuild.emitted)
        if (!liveAfter.contains(t)) t,
    };
    if (goneLate.isNotEmpty) {
      final fin = route['final'];
      if (fin is String && goneLate.contains(fin)) {
        emitWarnings.add(
            'Route final "$fin" no longer exists — switched to vpn-1.');
        routeFinalMissing ??= fin; // §784 — снек на Home
        route['final'] = 'vpn-1';
      }
      emitWarnings.addAll(retargetRulesOffDroppedReplaces(
        route,
        goneLate,
        liveFinals: liveAfter,
      ));
    }
  }
  // §784 — последняя страховка ссылок маршрутизации после санитайзера: всё,
  // что не увели частные шаги выше (свёртки, группы из ссылок), но что
  // валидатор счёл бы `DanglingOutboundRef` и остановил бы сборку целиком.
  // `route.final` на тег, которого нет, → vpn-1 (если vpn-1 записан;
  // иначе ссылку ловит валидатор). Правило с целью, которой нет, снимается
  // ([dropDanglingRuleTargets]); хранилище не трогается. DNS-сервер с
  // висячим `detour` выпадает ([healLateDanglingDnsDetours]). Миксины идут
  // ниже и сюда не попадают — их результат судит валидатор.
  {
    final liveTags = <String>{
      for (final key in const ['outbounds', 'endpoints'])
        for (final o in (config[key] as List<dynamic>? ?? const []))
          if (o is Map && o['tag'] is String) o['tag'] as String,
    };
    final fin = route['final'];
    if (fin is String &&
        fin.isNotEmpty &&
        !liveTags.contains(fin) &&
        liveTags.contains('vpn-1')) {
      emitWarnings
          .add('Route final "$fin" no longer exists — switched to vpn-1.');
      routeFinalMissing ??= fin;
      route['final'] = 'vpn-1';
    }
    // Задача 790 — цель-сервер, чей тег забрал узел подписки или папки:
    // правило снимается, DNS-сервер выпадает (узлы подписок под запретом).
    final folderTargets =
        folderTargetTags(lists, (n) => ctx.emittedTagByNode[n]);
    capturedTargets.addAll(findCapturedTargets(
      config,
      nodeSourceByTag: {
        for (final list in lists)
          if (list is! UserServer)
            for (final n in list.nodes)
              if (ctx.emittedTagByNode[n] case final tag?
                  when !folderTargets.contains(tag))
                tag: list.name,
      },
      storedRuleTargetById: {
        for (final cr in customRules)
          cr.id: cr is CustomRulePreset
              ? (cr.varsValues['outbound'] ?? '')
              : cr.outbound,
      },
      ruleNameById: {for (final cr in customRules) cr.id: cr.name.trim()},
      presetDnsTags: unifiedApply.dnsServerPresetIdByTag.keys.toSet(),
    ));
    // DNS-сервер с `detour` на тег, снятый санитайзером или цепочками уже
    // после DNS-шага, — та же вторая линия fail-closed, что и в DNS-шаге.
    emitWarnings.addAll(healLateDanglingDnsDetours(config,
        defaults: resolverDefaults,
        droppedOut: droppedDnsDetours,
        deadServerTags: {
          for (final c in capturedTargets)
            if (c.dns) c.owner,
        }));
    // Цель, которую допишет миксин, — живая: пробный прогон миксинов по
    // копии, только если висячая цель нашлась и миксины включены.
    Set<String> mixinTags() => settings.mixins.any((m) => m.enabled)
        ? {
            for (final key in const ['outbounds', 'endpoints'])
              for (final o in (applyMixins(config, settings.mixins)
                      .config[key] as List<dynamic>? ??
                  const []))
                if (o is Map && o['tag'] is String) o['tag'] as String,
          }
        : const {};
    droppedRuleTargets.addAll(dropDanglingRuleTargets(
      config,
      ruleNameById: {
        for (final cr in customRules) cr.id: cr.name.trim(),
      },
      laterTags: mixinTags,
      // Правило из нескольких частей снимается целиком.
      wholeRuleOwners: {
        for (final cr in customRules)
          if (cr is CustomRuleJson) cr.id,
      },
    ));
  }

  // §612 (контракт 1.1.113) — `node_detour_through_group`: одна запись на
  // пару (источник, группа), адресат — источник узла; запись ложится и в
  // предупреждения каждого выброшенного из состава узла.
  final sourceOfTag = <String, ServerList>{
    for (final list in lists)
      for (final n in list.nodes) ?ctx.emittedTagByNode[n]: list,
  };
  // Контракт 1.1.221 — Направление, из которого правило 4 вынуло все
  // серверы, заблокировано или ведёт напрямую: его узлам вместо
  // `node_detour_through_group` — код этого исхода, одна запись на пару
  // (источник, Направление); пара по двойнику `-auto` идёт туда же.
  final emptiedDirections = emptiedDirectionCodes(config, directions);
  final entriesByTag = configEntriesByTag(config);
  final detourRemovedNodes = {for (final (node, _) in detourUnavailable) node};
  final throughGroup = <(String, String)>[];
  final membersDropped = <RegistryWarning>[];
  final throughEmptied = <String, List<(String, String)>>{};
  final merged = mergeDirectionTwinGroups(detourThroughGroup, directions);
  String? emptiedOf(String group) => emptiedDirections.containsKey(group)
      ? group
      : directionOfTwin(group, directions);
  // Контракт 1.1.222/1.1.224 — Направление без серверов по любой причине
  // (фильтр никого не отобрал, отобранные вынуты, то и другое): запись
  // получают все узлы, чей detour ведёт в него (сама цель или группа без
  // живых участников, кроме таких Направлений). Никто не ходит — записей нет.
  final riders =
      emptiedDirectionRiders(entriesByTag, emptiedDirections.keys.toSet());
  final riderSet = riders.toSet();
  for (final (node, group) in merged) {
    // Узел WARP, выпавший из-за помощника, назван своим кодом.
    if (handshakeCarriers.containsKey(node) &&
        !entriesByTag.containsKey(node)) {
      continue;
    }
    // Группа из явного состава: узел WARP вынут как её член — своим кодом
    // группы (контракт 1.1.262), не кодом Направления.
    if (handshakeCarriers.containsKey(node) &&
        ctx.groupByEmittedTag.containsKey(group)) {
      membersDropped.add(RegistryWarning(
        code: kGroupMemberDroppedCode,
        params: {'tag': group, 'member': node},
        ownerTag: group,
      ));
      continue;
    }
    final dir = emptiedOf(group);
    final code = dir == null ? null : emptiedDirections[dir];
    if (code != null && riderSet.contains((node, dir!))) {
      throughEmptied.putIfAbsent(code, () => []).add((node, dir));
    } else if (!detourLeadsTo(entriesByTag, node, group) &&
        detourRemovedNodes.contains(node)) {
      // detour узла сборка сняла (цель снята каскадом), узел идёт напрямую
      // и уже назван в `detour_unavailable`: «по-прежнему ходят через
      // группу» про него было бы ложью.
      continue;
    } else {
      throughGroup.add((node, group));
    }
  }
  // Узлы, что в состав не входили: после вынутых, в порядке конфига.
  for (final (node, dir) in riders) {
    throughEmptied
        .putIfAbsent(emptiedDirections[dir]!, () => [])
        .add((node, dir));
  }
  // Служебная строка санитайзера о том же Направлении — только если записи
  // реестра о нём нет: событие называется в журнале ровно один раз.
  final reportedDirections = {
    for (final list in throughEmptied.values)
      for (final (_, dir) in list) dir,
  };
  for (final (dir, line) in blockedDirectionLines) {
    if (!reportedDirections.contains(dir)) emitWarnings.add(line);
  }
  // §739 (контракт 1.1.171) — `detour_unavailable`: цель detour недоступна,
  // detour снят, узел остался и ходит напрямую. Та же адресация: одна запись
  // на пару (источник, цель), бейдж источника и карточка каждого узла.
  final detourCodes = [
    for (final (w, tags) in _sourceNodeCodes(
      throughGroup,
      code: kNodeDetourThroughGroupCode,
      subjectParam: 'group',
      sourceOfTag: sourceOfTag,
    ))
      (withDirectionGroupLabel(w, directions), tags),
    for (final e in throughEmptied.entries)
      for (final (w, tags) in _sourceNodeCodes(
        e.value,
        code: e.key,
        subjectParam: 'direction',
        sourceOfTag: sourceOfTag,
      ))
        (withDirectionName(w, directions), tags),
    ..._sourceNodeCodes(
      detourUnavailable,
      code: kDetourUnavailableCode,
      subjectParam: 'target',
      sourceOfTag: sourceOfTag,
    ),
  ];
  // §615 — те же записи по `id` источника: бейдж строки подписки/папки.
  final sourceBuildCodes = <String, List<RegistryWarning>>{};
  for (final (w, tags) in detourCodes) {
    final src = tags.isEmpty ? null : sourceOfTag[tags.first];
    if (src == null) continue;
    sourceBuildCodes.putIfAbsent(src.id, () => []).add(w);
  }
  // §612 — коды отчёта сборки уровня группы/источника: строка по тексту
  // реестра в `emitWarnings`, запись в [BuildResult.buildCodes] и в
  // предупреждения адресата по финальному тегу (карточка узла).
  final addressed = <(RegistryWarning, List<String>)>[
    for (final w in ctx.codes) (w, [w.ownerTag]),
    // Фича 033 — `group_member_dropped`, `group_empty`,
    // `group_cycle_through_direction`: адресат — группа или Направление.
    for (final w in linkBuild.codes) (w, [w.ownerTag]),
    for (final w in graphCodes) (w, [w.ownerTag]),
    for (final w in membersDropped) (w, [w.ownerTag]),
    for (final w in directDetourCodes) (w, [w.ownerTag]),
    // Узел, выпавший по другой причине, назван ею.
    for (final w in registryReport.codes)
      if (entriesByTag.containsKey(w.ownerTag)) (w, [w.ownerTag]),
    ...detourCodes,
  ];
  for (final (w, _) in addressed) {
    buildCodes.add(w);
    emitWarnings.add(_buildCodeLine(w));
  }
  // Узлы WARP, оставленные вне конфига из-за помощника: запись на узел.
  for (final d in handshakeDrops) {
    final w = withDirectionGroupLabel(handshakeDropCode(d), directions);
    buildCodes.add(w);
    emitWarnings.add(handshakeDropLine(d, target: w.displayParams['target']));
    registryReport.warningsByEmittedTag.putIfAbsent(d.node, () => []).add(w);
    if (handshakeSource[d.node] case final id?) {
      sourceBuildCodes.putIfAbsent(id, () => []).add(w);
    }
  }
  // Контракт 1.1.271 — строки I1–I5, которые это ядро не прочтёт.
  for (final r in removedLineCodes(removedLines,
      sourceOf: (node) => sourceOfTag[node]?.id)) {
    buildCodes.add(r.warning);
    emitWarnings.add(_buildCodeLine(r.warning));
    for (final node in r.nodes) {
      registryReport.warningsByEmittedTag
          .putIfAbsent(node, () => [])
          .add(r.warning);
    }
    if (r.sourceId case final id?) {
      sourceBuildCodes.putIfAbsent(id, () => []).add(r.warning);
    }
  }
  // Контракт 1.1.271 — свой сервер, записанный до правила о h1–h4: разбор его
  // узла не даёт, и отчёт обязан сказать почему.
  for (final (id, w) in overlappedHeaders(lists)) {
    buildCodes.add(w);
    emitWarnings.add(_buildCodeLine(w));
    sourceBuildCodes.putIfAbsent(id, () => []).add(w);
  }
  // Контракт 1.1.194 — `rule_target_missing`: запись на каждое снятое
  // правило. Адресата-тега нет (правило не узел): код идёт в [buildCodes] и
  // строкой реестра в `emitWarnings`, на Home — шторка из снека.
  for (final d in droppedRuleTargets) {
    final w = ruleTargetMissingWarning(d);
    buildCodes.add(w);
    emitWarnings.add(_buildCodeLine(w));
  }
  // Контракт 1.1.198/1.1.200 — запись `rule_target_not_root` на правило,
  // `dns_detour_not_root` на DNS-сервер.
  for (final c in capturedTargets) {
    final w = ruleTargetNotRootWarning(c);
    buildCodes.add(w);
    emitWarnings.add(_buildCodeLine(w));
  }
  for (final (w, targets) in addressed) {
    for (final t in targets) {
      if (t.isEmpty) continue;
      registryReport.warningsByEmittedTag.putIfAbsent(t, () => []).add(w);
    }
  }

  // §704 — миксины: сырой обход последним шагом. Санитайзер реестра и
  // автоснятия их не видят, валидатор видит результат. Отказ миксина (нет
  // совпадений, тип цели, дубль тега) — fatal-issue: конфиг не собирается.
  final mixed = applyMixins(config, settings.mixins);
  final built = mixed.config;
  // 692 — после миксинов: они могли дописать правило, с которым ядро без
  // сверки адресов не запустится.
  if (needsDnsAddressFilterOff(built, await dnsRuleSetContents(built))) {
    addDnsAddressFilterOff(built);
    if (!identical(built, config)) addDnsAddressFilterOff(config);
  }
  final checked = validateConfig(built);
  final validation = mixed.issues.isEmpty
      ? checked
      : ValidationResult([...mixed.issues, ...checked.issues]);
  // Графу, проверкам и миксинам ключи Handshake detour нужны плоскими, ядру с
  // rc.19 — блоком.
  foldHandshakes(built, coreVersion: settings.coreVersion);
  if (!identical(built, config)) {
    foldHandshakes(config, coreVersion: settings.coreVersion);
  }
  // §555 — записи template_degraded идут первыми (паритет с «Итогом» desktop).
  final templateItems = templateWarnings.items;
  return BuildResult(
    configJson: jsonEncode(built),
    config: built,
    configBeforeMixins: settings.mixins.isEmpty ? null : config,
    ruleOrigins: RuleOrigins.of(built,
        before: settings.mixins.isEmpty ? null : config),
    validation: validation,
    emitWarnings: [
      for (final w in templateItems) _renderTemplateWarning(w),
      ...emitWarnings,
    ],
    templateWarnings: templateItems,
    buildCodes: buildCodes,
    sourceBuildCodes: sourceBuildCodes,
    generatedVars: generatedVars,
    directionsWithoutNodes: directionsWithoutNodes,
    droppedRuleTargets: droppedRuleTargets,
    routeFinalMissing: routeFinalMissing,
    droppedDnsDetours: droppedDnsDetours,
    capturedTargets: capturedTargets,
    nodeByEmittedTag: {
      for (final e in ctx.emittedTagAliases.entries) e.key: e.value,
      for (final e in ctx.emittedTagByNode.entries) e.value: e.key,
    },
    nodeBuildWarningsByEmittedTag: registryReport.warningsByEmittedTag,
    groupByEmittedTag: ctx.groupByEmittedTag,
  );
}

/// Файлы кэша удалённых наборов пресетов: ключ `<presetId>|<rule_set_tag>`.
Future<Map<String, String>> cachedPresetRuleSetPaths(
    List<CustomRule> customRules, List<SelectableRule> presets) async {
  final out = <String, String>{};
  for (final cr in customRules) {
    if (cr is! CustomRulePreset) continue;
    if (cr.presetId.isEmpty) continue;
    final preset =
        presets.where((p) => p.presetId == cr.presetId).firstOrNull;
    if (preset == null) continue;
    for (final rs in preset.ruleSets) {
      if (rs['type'] != 'remote') continue;
      final tag = rs['tag'];
      if (tag is! String || tag.isEmpty) continue;
      final path = await RuleSetDownloader.cachedPathForPreset(cr.presetId, tag);
      if (path != null) out['${cr.presetId}|$tag'] = path;
    }
  }
  return out;
}

/// Узлы Tailscale источника [list], у которых включено `directViaDetour`.
Iterable<NodeSpec> _directViaDetourNodes(ServerList list) => switch (list) {
      final UserServer u when u.directViaDetour =>
        u.nodes.whereType<TailscaleSpec>(),
      final FolderServers f => [
          for (final m in f.members)
            if (m.enabled && m.directViaDetour) ?m.node,
        ].whereType<TailscaleSpec>(),
      _ => const [],
    };

/// §578 — узлы конфига для обхода узлов в порядке конфига (`outbounds`, затем
/// `endpoints`). Берутся только записи узлов из источников, у которых есть
/// финальный тег в `emittedTagByNode`: выключенный, снятый гейтом реестра,
/// ядра или detour-проходом узел туда не попадает. Поля записи (§656:
/// `skip_tailscale_presets`, `allow_local`, `allow_lan`, `allow_gateway`,
/// `own_routes`) —
/// у своего сервера или члена папки; у узла подписки записи нет — `false`.
List<PresetNode> _collectPresetNodes(List<ServerList> lists, _BuildCtx ctx) {
  final record = <NodeSpec, PresetNode Function(String, Map<String, dynamic>)>{};
  for (final list in lists) {
    switch (list) {
      case UserServer u:
        for (final n in u.nodes) {
          record[n] = (tag, body) => PresetNode(
                tag: tag,
                body: body,
                skipTailscalePresets: u.skipTailscalePresets,
                allowLocal: u.allowLocal,
                allowLan: u.allowLan,
                allowGateway: u.allowGateway,
                ownRoutes: u.ownRoutes,
              );
        }
      case FolderServers f:
        for (final m in f.members) {
          final node = m.node;
          if (node == null) continue;
          record[node] = (tag, body) => PresetNode(
                tag: tag,
                body: body,
                skipTailscalePresets: m.skipTailscalePresets,
                allowLocal: m.allowLocal,
                allowLan: m.allowLan,
                allowGateway: m.allowGateway,
                ownRoutes: m.ownRoutes,
              );
        }
      case SubscriptionServers():
        break;
    }
  }
  final nodeByTag = <String, NodeSpec>{
    for (final e in ctx.emittedTagByNode.entries) e.value: e.key,
  };
  // Звенья родных цепочек: своим узлом они не стоят, а входящие принимают.
  final hopTags = ctx.emittedTagByHop.values.toSet();
  return [
    for (final e in <SingboxEntry>[...ctx.outbounds, ...ctx.endpoints])
      if (nodeByTag[e.tag] case final NodeSpec node)
        record[node]?.call(e.tag, e.map) ??
            PresetNode(tag: e.tag, body: e.map)
      else if (hopTags.contains(e.tag))
        PresetNode(tag: e.tag, body: e.map, hop: true),
  ];
}

/// Реализация `EmitContext`: vars + аллокатор уникальных тегов +
/// аккумуляторы entries + RuleSetRegistry.
/// §612 (контракт 1.1.113) — код записи: группа не взяла в состав узлы,
/// которые своим detour ходят через неё же (правило 4 граф-санитайзера).
const kNodeDetourThroughGroupCode = 'node_detour_through_group';

/// Контракт 1.1.221 — вместо [kNodeDetourThroughGroupCode]: Направление
/// осталось без серверов и заблокировано, узлы через него — тоже.
const kNodeDetourThroughBlockedDirectionCode =
    'node_detour_through_blocked_direction';

/// Контракт 1.1.221 — вместо [kNodeDetourThroughGroupCode]: в Направлении
/// остался только direct, узлы через него подключаются напрямую.
const kNodeDetourDirectionNowDirectCode = 'node_detour_direction_now_direct';

/// §739 (контракт 1.1.171) — код записи: цель detour источника или узла в
/// собранном конфиге недоступна (правило 1 граф-санитайзера), detour снят,
/// узлы остались в конфиге и ходят напрямую.
const kDetourUnavailableCode = 'detour_unavailable';

/// Контракт 1.1.194 — правило снято сборкой: его цели нет в конфиге.
const kRuleTargetMissingCode = 'rule_target_missing';

/// Задача 790 (контракт 1.1.198) — цель правила или detour DNS — тег узла
/// подписки или папки, а не Направления и не корневого узла.
const kRuleTargetNotRootCode = 'rule_target_not_root';

/// Задача 790 (контракт 1.1.200) — DNS-сервер выпал: его detour — тег узла
/// подписки или папки.
const kDnsDetourNotRootCode = 'dns_detour_not_root';

/// Запись реестра на перехваченную цель: правило — `rule_target_not_root`
/// {rule, target}, DNS-сервер — `dns_detour_not_root` {server, target}.
RegistryWarning ruleTargetNotRootWarning(CapturedTarget c) => c.dns
    ? RegistryWarning(
        code: kDnsDetourNotRootCode,
        params: {'server': c.owner, 'target': c.target},
      )
    : RegistryWarning(
        code: kRuleTargetNotRootCode,
        params: {'rule': c.owner, 'target': c.target},
      );

/// Запись `rule_target_missing` для снятого правила [d].
RegistryWarning ruleTargetMissingWarning(DroppedRuleTarget d) =>
    RegistryWarning(
      code: kRuleTargetMissingCode,
      params: {'rule': d.rule, 'target': d.target},
    );

/// §612 — строка отчёта сборки для кода [w]: заголовок реестра, узлы (у
/// `node_detour_through_group` — его `tags`) и код в скобках, по которому
/// запись ищется в логе (как у `group_member_dropped`).
String _buildCodeLine(RegistryWarning w) {
  var tags = w.code == kNodeDetourThroughGroupCode ||
          w.code == kNodeDetourThroughBlockedDirectionCode ||
          w.code == kNodeDetourDirectionNowDirectCode ||
          w.code == kDetourUnavailableCode
      ? w.params['tags']
      : null;
  // §377 — подписка на сотню узлов с одним недоступным detour: в строке
  // отчёта первые пять имён и счётчик остатка (в параметре кода — все).
  if (tags != null && w.code == kDetourUnavailableCode) {
    const shown = 5;
    final names = tags.split(', ');
    if (names.length > shown) {
      tags = '${names.take(shown).join(', ')}, and ${names.length - shown} more';
    }
  }
  return '${w.renderEn()}${tags == null ? '' : ': $tags'} [${w.code}]';
}

/// Пары «узел, группа» правила 4: запись по двойнику `<tag>-auto` у узла,
/// вынутого и из самого Направления, сливается с ней (одна запись на пару
/// «узел, Направление»). Группа остаётся ТЕГОМ — параметр `group` контракта
/// машинный (лаунчер читает тег); подпись ставит [withDirectionGroupLabel].
List<(String, String)> mergeDirectionTwinGroups(
    List<(String, String)> pairs, List<Direction> directions) {
  final byTwin = {for (final d in directions) d.autoTag: d.tag};
  final direct = {for (final p in pairs) p};
  return [
    for (final (node, group) in pairs)
      if (byTwin[group] case final parent?
          when direct.contains((node, parent)))
        (node, parent)
      else
        (node, group),
  ];
}

/// Подпись Направления для показа человеку поверх тега в `group` и `target`
/// ([RegistryWarning.displayParams]): Направление — [Direction.displayLabel],
/// двойник — она же с `(auto)`; прочие группы — без подписи (тег и есть имя).
RegistryWarning withDirectionGroupLabel(
    RegistryWarning w, List<Direction> directions) {
  final shown = <String, String>{
    for (final key in const ['group', 'target'])
      for (final d in directions)
        if (w.params[key] == d.tag)
          key: d.displayLabel
        else if (w.params[key] == d.autoTag)
          key: '${d.displayLabel} (auto)',
  };
  if (shown.isEmpty) return w;
  return RegistryWarning(
    code: w.code,
    path: w.path,
    value: w.value,
    params: w.params,
    ownerTag: w.ownerTag,
    applied: w.applied,
    displayParams: {...w.displayParams, ...shown},
  );
}

/// Контракт 1.1.221 — Направления собранного [config] без серверов: в
/// составе селектора только `block` / `direct-out`. Значение — код записи
/// для их узлов по тому, куда идёт трафик (`default`, а без него первая
/// опция, как у ядра): `block` — [kNodeDetourThroughBlockedDirectionCode],
/// `direct-out` — [kNodeDetourDirectionNowDirectCode]. Прочие Направления
/// (есть сервер, группа или другое Направление) в карту не попадают.
Map<String, String> emptiedDirectionCodes(
    Map<String, dynamic> config, List<Direction> directions) {
  final byTag = configEntriesByTag(config);
  final out = <String, String>{};
  for (final d in directions) {
    final e = byTag[d.tag];
    if (e == null || e['type'] != 'selector') continue;
    final members = [
      for (final m in (e['outbounds'] as List<dynamic>? ?? const []))
        if (m is String) m,
    ];
    if (members.isEmpty ||
        members.any(
            (m) => m != kBlockOutboundTag && m != kDirectOutboundTag)) {
      continue;
    }
    final def = e['default'];
    final effective =
        def is String && members.contains(def) ? def : members.first;
    out[d.tag] = effective == kBlockOutboundTag
        ? kNodeDetourThroughBlockedDirectionCode
        : kNodeDetourDirectionNowDirectCode;
  }
  return out;
}

/// Контракт 1.1.222 — все узлы собранного конфига (записи по тегу —
/// [configEntriesByTag]), чей `detour` ведёт в Направление из [emptied]:
/// пары «узел, Направление» в порядке конфига. Не только вынутые из
/// состава: трафик узла, что в Направление и не входил, блокируется или идёт
/// напрямую точно так же. Узел со снятым detour сюда не попадает.
List<(String, String)> emptiedDirectionRiders(
    Map<String, Map<String, dynamic>> byTag, Set<String> emptied) {
  if (emptied.isEmpty) return const [];
  return [
    for (final e in byTag.entries)
      if (e.value['detour'] case final String d when d.isNotEmpty)
        for (final dir
            in leadsOnlyIntoEmptied(d, emptied, byTag, <String>{}) ?? const [])
          (e.key, dir),
  ];
}

/// Опустевшие Направления, в которые ведёт тег [t], если других путей нет:
/// [t] — само такое Направление либо группа, в составе которой (вглубь)
/// только они. Группа, где есть хоть что-то живое (сервер, `block`,
/// `direct-out`, другое Направление), — `null`: трафик узла может идти туда,
/// и «blocked too» / «goes directly» про него было бы ложью. Зеркало
/// `leadsOnlyIntoEmptied` лаунчера.
List<String>? leadsOnlyIntoEmptied(String t, Set<String> emptied,
    Map<String, Map<String, dynamic>> byTag, Set<String> visiting) {
  if (emptied.contains(t)) return [t];
  final e = byTag[t];
  final type = e?['type'];
  if (type != 'selector' && type != 'urltest') return null;
  final members = [
    for (final m in (e!['outbounds'] as List<dynamic>? ?? const []))
      if (m is String) m,
  ];
  if (members.isEmpty || !visiting.add(t)) return null;
  try {
    final out = <String>[];
    for (final m in members) {
      final r = leadsOnlyIntoEmptied(m, emptied, byTag, visiting);
      if (r == null) return null;
      for (final dir in r) {
        if (!out.contains(dir)) out.add(dir);
      }
    }
    return out;
  } finally {
    visiting.remove(t);
  }
}

/// Тег Направления, чей двойник `-auto` — [tag]; `null` — не двойник.
String? directionOfTwin(String tag, List<Direction> directions) {
  for (final d in directions) {
    if (d.autoTag == tag) return d.tag;
  }
  return null;
}

/// Ведёт ли `detour` узла [node] собранного конфига (записи по тегу —
/// [configEntriesByTag]) в [target]: сама цель или состав групп вглубь.
/// Узел, чей detour сборка сняла, — нет: он идёт напрямую, и текст «идёт
/// через Направление» про него был бы ложью.
bool detourLeadsTo(
    Map<String, Map<String, dynamic>> byTag, String node, String target) {
  final d = byTag[node]?['detour'];
  if (d is! String || d.isEmpty) return false;
  final seen = <String>{};
  final queue = <String>[d];
  while (queue.isNotEmpty) {
    final tag = queue.removeLast();
    if (tag == target) return true;
    if (!seen.add(tag)) continue;
    final e = byTag[tag];
    final type = e?['type'];
    if (type != 'selector' && type != 'urltest') continue;
    for (final m in (e!['outbounds'] as List<dynamic>? ?? const [])) {
      if (m is String) queue.add(m);
    }
  }
  return false;
}

/// Записи `outbounds` и `endpoints` конфига по тегу.
Map<String, Map<String, dynamic>> configEntriesByTag(
        Map<String, dynamic> config) =>
    {
      for (final key in const ['outbounds', 'endpoints'])
        for (final o in (config[key] as List<dynamic>? ?? const []))
          if (o is Map<String, dynamic> && o['tag'] is String)
            o['tag'] as String: o,
    };

/// Контракт 1.1.221 — параметр `direction` несёт название Направления, как
/// его видит человек (`desc` реестра: «у LxBox — его название»), а не тег.
RegistryWarning withDirectionName(
    RegistryWarning w, List<Direction> directions) {
  final tag = w.params['direction'];
  for (final d in directions) {
    if (d.tag != tag) continue;
    return RegistryWarning(
      code: w.code,
      path: w.path,
      value: w.value,
      params: {...w.params, 'direction': d.displayLabel},
      ownerTag: w.ownerTag,
      applied: w.applied,
    );
  }
  return w;
}

/// §612 / §739 — пары «узел, предмет» (группа правила 4 либо недоступная цель
/// правила 1) → записи [code], одна на пару (источник, предмет), вместе с
/// финальными тегами её узлов; предмет ложится в параметр [subjectParam]. Источник узла — по [sourceOfTag] (финальный
/// тег → источник), его имя — [RegistryWarning.ownerTag]; у узла без
/// источника — запись без адреса. Порядок — первого появления пары.
List<(RegistryWarning, List<String>)> _sourceNodeCodes(
  List<(String, String)> pairs, {
  required String code,
  required String subjectParam,
  required Map<String, ServerList> sourceOfTag,
}) {
  final byKey = <(String, String), List<String>>{};
  final ownerOf = <(String, String), String>{};
  for (final (node, group) in pairs) {
    final src = sourceOfTag[node];
    final key = (src?.id ?? '', group);
    final tags = byKey.putIfAbsent(key, () => []);
    if (!tags.contains(node)) tags.add(node);
    ownerOf[key] = src == null
        ? ''
        : (src.name.isNotEmpty ? src.name : src.id);
  }
  return [
    for (final e in byKey.entries)
      (
        RegistryWarning(
          code: code,
          params: {
            subjectParam: e.key.$2,
            'count': '${e.value.length}',
            'tags': e.value.join(', '),
          },
          ownerTag: ownerOf[e.key] ?? '',
        ),
        e.value,
      ),
  ];
}

class _BuildCtx implements EmitContext {
  _BuildCtx(
    this._vars,
    this._ruleSets, {
    Iterable<String> reservedTags = const [],
    String coreVersion = '',
    this.linkTargets,
    Set<String> blockedReplaces = const {},
  })  : _coreVersion = coreVersion,
        _blockedReplaces = blockedReplaces {
    _taken.addAll(reservedTags); // §351 — теги Направлений, эмитятся мимо аллокатора
  }

  final Set<String> _blockedReplaces;

  @override
  bool isReplaceBlocked(String listId) => _blockedReplaces.contains(listId);

  @override
  final NodeLinkTargets? linkTargets;

  /// §439 — detour-ссылки узлов, ждущие второго прохода.
  final deferredDetours = <DeferredDetour>[];

  @override
  void deferDetour(DeferredDetour detour) => deferredDetours.add(detour);

  /// §439 — убрать узлы, выпавшие на втором проходе detour-ссылок, из всех
  /// аккумуляторов: в конфиг, пулы Направлений и секции они не идут.
  void dropEntries(DeferredDetourReport report) {
    if (report.droppedEntries.isEmpty) return;
    bool gone(SingboxEntry e) => report.droppedEntries.contains(e);
    outbounds.removeWhere(gone);
    endpoints.removeWhere(gone);
    selectorEntries.removeWhere(gone);
    autoEntries.removeWhere(gone);
    emittedTagByNode
        .removeWhere((node, _) => report.droppedNodes.contains(node));
  }

  /// §460 — убрать записи, снятые гардом реестра (`drop_node`): их тело ядро
  /// не примет, а конфиг падает целиком, не одним узлом.
  ///
  /// §56 (контракт 1.1.60) — из `emittedTagByNode`/`emittedTagAliases` снятое
  /// чистится по финальному тегу записи: секции узла (NODE_SECTIONS.md —
  /// DNS-сервер `tailscale` со ссылкой на endpoint) без самого узла ядро
  /// отвергло бы вместе со всем конфигом.
  void dropRegistryEntries(List<SingboxEntry> dropped) {
    if (dropped.isEmpty) return;
    bool gone(SingboxEntry e) => dropped.contains(e);
    outbounds.removeWhere(gone);
    endpoints.removeWhere(gone);
    selectorEntries.removeWhere(gone);
    autoEntries.removeWhere(gone);
    final tags = {for (final e in dropped) e.tag};
    emittedTagByNode.removeWhere((_, tag) => tags.contains(tag));
    emittedTagAliases.removeWhere((tag, _) => tags.contains(tag));
    emittedTagByHop.removeWhere((_, tag) => tags.contains(tag));
  }
  final TemplateVars _vars;
  final RuleSetRegistry _ruleSets;
  final String _coreVersion;
  final _taken = <String>{kDirectOutboundTag, 'dns-out', 'block-out'};

  final outbounds = <Outbound>[];
  final endpoints = <Endpoint>[];
  final selectorEntries = <SingboxEntry>[];
  final autoEntries = <SingboxEntry>[];

  /// Фича 565 фаза B — планы свёрнутых источников в порядке источников.
  final replacePlans = <ReplacePlan>[];

  @override
  void addReplacePlan(ReplacePlan plan) => replacePlans.add(plan);

  /// §435 — узел → финальный тег (после префикса и `allocateTag`).
  final emittedTagByNode = <NodeSpec, String>{};

  /// Фича 478 — финальный тег хопа цепочки → владелец узла (main outbound).
  final emittedTagAliases = <String, NodeSpec>{};

  /// §435 — строки отчёта из `ServerList.build` (гейт ядра).
  final warnings = <String>[];

  /// §636 — итоговый тег → уровни TLS-политики (узел, источник).
  final tlsByTag = <String, TlsLayers>{};

  @override
  void noteTls(String finalTag, TlsLayers layers) {
    if (!layers.isEmpty) tlsByTag[finalTag] = layers;
  }

  @override
  TemplateVars get vars => _vars;

  @override
  RuleSetRegistry get ruleSets => _ruleSets;

  @override
  String get coreVersion => _coreVersion;

  @override
  void noteEmitted(NodeSpec node, String finalTag) {
    emittedTagByNode[node] = finalTag;
  }

  @override
  void noteEmittedAlias(String finalTag, NodeSpec owner) {
    emittedTagAliases[finalTag] = owner;
  }

  /// Задача 794 — звено родной цепочки → финальный тег (по ссылке объекта:
  /// `NodeSpec ==` сравнивает тип, id и тег, а у звеньев они могут совпасть).
  final emittedTagByHop = Map<NodeSpec, String>.identity();

  @override
  void noteEmittedHop(NodeSpec hop, String finalTag) {
    emittedTagByHop[hop] = finalTag;
  }

  /// §675 — итоговый тег → узел автовыбора (§322).
  final groupByEmittedTag = <String, AutoSelectSpec>{};

  @override
  void noteGroupEmitted(AutoSelectSpec group, String finalTag) {
    groupByEmittedTag[finalTag] = group;
  }

  @override
  void warn(String line) {
    if (!warnings.contains(line)) warnings.add(line);
  }

  /// §612 — коды отчёта из `ServerList.build`, без дублей.
  final codes = <RegistryWarning>[];

  @override
  void code(RegistryWarning w) {
    if (!codes.any((c) =>
        c.code == w.code &&
        c.ownerTag == w.ownerTag &&
        _sameParams(c.params, w.params))) {
      codes.add(w);
    }
  }

  static bool _sameParams(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  @override
  String allocateTag(String baseTag) {
    if (!_taken.contains(baseTag)) {
      _taken.add(baseTag);
      return baseTag;
    }
    // «X #2», «X #4» → «X #5» — одно правило с копиями (решение владельца
    // 21.12.2026, контракт 1.1.244).
    final c = nextCopyLabel(baseTag, _taken.contains);
    _taken.add(c);
    return c;
  }

  @override
  void addEntry(SingboxEntry entry) {
    switch (entry) {
      case Outbound():
        outbounds.add(entry);
      case Endpoint():
        endpoints.add(entry);
    }
  }

  @override
  void addToSelectorTagList(SingboxEntry entry) => selectorEntries.add(entry);

  @override
  void addToAutoList(SingboxEntry entry) => autoEntries.add(entry);
}

/// Собирает direction-группы (vpn-1..vpn-10 + их auto-двойники). Приватный
/// helper `buildConfig` — специфичен для одного вызова, выделение в
/// отдельный файл/модуль не даёт пользы (YAGNI, решение §Принципы #4).
/// §125 — собирает outbound-группы из пользовательских [directions] (storage).
/// Каждый **включённый** Направление эмитит selector `<tag>`; если у Направления есть
/// `auto` И его node-set непуст — дополнительно urltest-двойник `<tag>-auto`.
///
/// Per-direction node-set: `selectorTags`, отфильтрованные `direction.nodeFilter`
/// (regex по **итоговому tag** ноды, §048-style — что видно в имени, то и
/// матчится). Пустой/невалидный фильтр → все ноды. Это снимает прежнее
/// допущение «все selector делят один набор нод».
List<Map<String, dynamic>> _buildDirectionGroups({
  required List<Direction> directions,
  required List<String> selectorTags,
  // §670 — теги, которым путь в `<tag>-auto` закрыт политикой detour.
  Set<String> selectorOnlyTags = const {},
  required List<Map<String, dynamic>> nodeEntries,
  required List<String> emitWarnings,
  required List<String> directionsWithoutNodes, // §274 — display-имена, out-параметр
  // §393 C4 — «тег цепочки → её позиции». Пусто = цепочек нет, и весь блок
  // T9 схлопывается в no-op: конфиги без цепочек собираются как раньше.
  Map<String, List<String>> chainHops = const {},
  // Фича 565 фаза B (§74 п.5) — эмитированные имена свёрток: опции `include`
  // наравне с Направлениями выше по списку.
  Set<String> includeTargets = const {},
  // 790 — объявленные, но не написанные группы источников (выключен, пуст).
  Set<String> droppedReplaces = const {},
  // Фича 033 — написанные группы из ссылок. Пусто — блок колец через
  // Направление прежний (только цепочки по их позициям).
  Set<String> linkGroupTags = const {},
  // Фича 033 — рёбра графа без Направлений: позиции цепочек, члены групп,
  // detour узлов. Состав Направлений добавляется здесь.
  Map<String, List<String>> passEdges = const {},
  // Фича 033 — сюда ложится `group_cycle_through_direction`.
  List<RegistryWarning>? groupCycleCodes,
}) {
  // §125 — единственный слой фильтрации нод теперь per-direction regex
  // (node_filter). Глобальный excluded_nodes (§048) удалён.
  final baseNodes = selectorTags;

  final active = directions.where((c) => c.enabled || c.isRequired).toList();

  /// Ноды Направления после regex-фильтра. Пустой/битый regex → все baseNodes.
  /// §197 — nodeFilterInvert инвертирует смысл: true → ноды, чей tag НЕ матчит.
  List<String> nodesFor(Direction c) => c.filterNodeTags(baseNodes);

  // §248 — member-set'ы считаем один раз: их делят selector и auto-двойник.
  // §254 — детур-циклы билдер больше НЕ рвёт: детекция и минимальный набор
  // виновников — в validateConfig (fatal, конфиг не собирается).
  // §393 C4 / T9 (§393 L6) — Направление НЕ берёт в состав цепочку, которая
  // через него же проходит (транзитивно). Считается ПОСЛЕ фильтра: фильтр не
  // знает, что такое цепочка, и знать не должен — «все узлы» обязано означать
  // все узлы. Самый частый сценарий ломается сразу: цепочка `[proxy-out,
  // exit]` при фильтре «всё» у `proxy-out` замкнула бы трафик на себя.
  final memberSets = <List<String>>[];
  // Отобранное ФИЛЬТРОМ, до вычета T9. Нужно ровно для одного: не соврать в
  // предупреждении «node filter matched no nodes». Фильтр, поймавший только
  // цепочку, которую затем вычел T9, отработал ПРАВИЛЬНО, и посылать
  // пользователя его чинить («Check its node filter») значит отправить его
  // искать несуществующую опечатку вместо настоящей причины — а она названа
  // отдельной строкой про цикл, которая уже выдана выше.
  final filteredCounts = <int>[];
  final filteredSets = [for (final c in active) nodesFor(c)];
  // Фича 033 (SPEC 201 лаунчера) — с группами кольцо через Направление
  // замыкается не только цепочкой: общий граф — позиции цепочек, члены
  // групп, detour узлов и состав Направлений (опции, двойник, отобранное
  // фильтром). Кандидаты на вычет — цепочки и группы. Без групп — прежний
  // граф цепочек, конфиги собираются байт-в-байт как раньше.
  var cycleEdges = chainHops;
  Set<String>? cycleCandidates;
  if (linkGroupTags.isNotEmpty) {
    cycleEdges = {
      for (final e in passEdges.entries) e.key: [...e.value],
    };
    for (var i = 0; i < active.length; i++) {
      final c = active[i];
      final filtered = filteredSets[i];
      (cycleEdges[c.tag] ??= []).addAll([
        ...c.include,
        if (c.auto != null) c.autoTag,
        if (c.includeDirect) kDirectOutboundTag,
        ...filtered,
      ]);
      // Двойник групп не берёт: ссылка на `-auto` кольца не даёт.
      if (c.auto != null) {
        (cycleEdges[c.autoTag] ??= []).addAll([
          for (final t in filtered)
            if (!linkGroupTags.contains(t)) t,
        ]);
      }
    }
    cycleCandidates = {...chainHops.keys, ...linkGroupTags};
  }
  for (var i = 0; i < active.length; i++) {
    final c = active[i];
    final filtered = filteredSets[i];
    filteredCounts.add(filtered.length);
    final (:kept, :dropped) = dropChainsThroughDirection(
        filtered, c.tag, cycleEdges,
        candidates: cycleCandidates);
    memberSets.add(kept);
    final chains = [
      for (final t in dropped)
        if (!linkGroupTags.contains(t)) t,
    ];
    if (chains.isNotEmpty) {
      emitWarnings.add(chainCycleThroughDirectionLine(c.displayLabel, chains));
    }
    for (final g in dropped) {
      if (!linkGroupTags.contains(g)) continue;
      groupCycleCodes?.add(RegistryWarning(
        code: kGroupCycleThroughDirectionCode,
        params: {'group': g, 'direction': c.tag},
        ownerTag: c.tag,
      ));
    }
  }
  // §322 — узел автовыбора в urltest-двойник Направления не идёт: urltest внутри
  // urltest мерил бы уже выбранный внутренней группой узел, а не сервер.
  // Тип берём из эмитированных entry (там же, откуда его читает AWG-advisory).
  // §565 — оба рода: selector внутри urltest мерил бы выбранного вручную.
  final groupTags = {
    for (final e in nodeEntries)
      if (GroupGenus.isKnown('${e['type']}')) e['tag'] as String,
  };
  final autoSets = [
    for (final ms in memberSets)
      [
        for (final t in ms)
          if (!groupTags.contains(t) && !selectorOnlyTags.contains(t)) t,
      ],
  ];

  // §393 A3 — теги Направлений, УЖЕ эмитированных выше по списку. Только на
  // них законна ссылка `include` — UX-правило 026 (решение владельца, §673):
  // включать можно только Направления выше, порядок списка исключает циклы
  // по построению, как у лаунчера (`tagsAbove` в форме). Ядру порядок
  // безразличен: зависимости outbound'ов оно разрешает само.
  final emittedAbove = <String>{};

  final result = <Map<String, dynamic>>[];
  for (var i = 0; i < active.length; i++) {
    final c = active[i];
    final nodes = memberSets[i];
    final autoNodes = autoSets[i]; // §322 — без узлов автовыбора
    final emitAuto = c.auto != null && autoNodes.isNotEmpty;

    // §393 A3 — фильтр include: в состав идут только теги Направлений,
    // эмитированных ВЫШЕ. Отсеиваются три случая, все одним warning'ом:
    //   • ссылка ВНИЗ по списку: UX-правило 026 «включать можно только
    //     Направления выше» (ядру порядок безразличен — разрешает
    //     зависимости само). UI и Debug API такой порядок/include не
    //     пропускают (§673), здесь — последний гард для данных старых
    //     бэкапов: деградируем состав, а не ломаем сборку;
    //   • ссылка на выключенное Направление: его нет в `active`, значит и
    //     тега в конфиге нет — dangling ref не даёт ядру стартовать;
    //   • ссылка на несуществующий тег (удалённое Направление, правленый
    //     руками файл, restore из чужого бэкапа).
    // Самоссылка отсеивается тем же условием: свой тег в `emittedAbove` ещё
    // не лежит (кладём его в конце итерации).
    final includeTags = <String>[];
    for (final t in c.include) {
      if (emittedAbove.contains(t) || includeTargets.contains(t)) {
        if (!includeTags.contains(t)) includeTags.add(t);
        continue;
      }
      if (droppedReplaces.contains(t)) {
        emitWarnings.add('Direction "${c.displayLabel}" (${c.tag}): option '
            '"$t" is left out: its folder or subscription is off or has no '
            'servers that are on.');
        continue;
      }
      emitWarnings.add(
          'Direction "${c.displayLabel}" (${c.tag}): option "$t" dropped — '
          'it must be another direction listed above this one (and enabled).');
    }

    // §393 A3 — ПОРЯДОК СОСТАВА нормативен (corpus/direction/README.md
    // «сначала служебные опции и ссылки на другие Направления, потом узлы
    // в порядке конфига»), потому что первый элемент = НЕЯВНЫЙ default
    // sing-box: селектор без поля `default` стартует на первой опции.
    // Служебные опции спереди — это и UX (не листать сотню узлов, чтобы
    // включить direct), и семантика (узел подписки не должен молча стать
    // умолчанием Направления, состоящего из ссылок).
    //
    // Порядок ВНУТРИ служебного блока: `<tag>-auto`, direct-out, block-out,
    // include-теги. Эталон — лаунчер: у него direct/block и include лежат
    // ОДНИМ списком `Direction.AddOutbounds`, который эмитится целиком перед
    // узлами (outbound_generator.go:575-576 «Add addOutbounds first»), а
    // собирается формой в фиксированном порядке чекбоксов
    // `direct-out → block → прочие теги` (edit_dialog.go:462-472). У мобилы
    // те же данные разложены на два флага + список, поэтому порядок
    // воспроизводим руками. auto-двойник впереди всех — так его кладёт
    // `direction_twins.go:112` (`prependUnique(twinTag, parent.AddOutbounds)`).
    //
    // Обе фикстуры корпуса сходятся на этом порядке: у
    // `include_earlier_direction` служебных опций нет → `[vpn-1, узлы…]`;
    // у `include_direct_and_block` нет include → `[direct-out, block-out,
    // узел]`. Кейса с обеими категориями сразу в корпусе нет — тай-брейк
    // взят у лаунчера, а не выдуман.
    final selectorOutbounds = <String>[
      if (emitAuto) c.autoTag,
      if (c.includeDirect) kDirectOutboundTag,
      if (c.includeBlock) kBlockOutboundTag, // §274 — совместим с detour
      ...includeTags,
      // Кандидат-свёртка, уже взятая опцией `include`, второй раз не идёт.
      for (final t in nodes)
        if (!includeTags.contains(t)) t,
    ];
    // §201/§274 — пустой набор (regex не матчит / нет нод) → fallback на
    // [block, direct-out] с default=block для ВСЕХ Направлений (безопаснее
    // блокировать, чем выпускать мимо VPN; direct остаётся доступной
    // опцией). Detour-исключение §248 Q1 ([direct], «нет хопа») снято:
    // detour-Направление может одновременно быть целью правил, и direct-fallback
    // молча выпускал бы rule-трафик мимо VPN. selector не должен быть
    // пустой группой (fatal в sing-box).
    final emptyFallback = selectorOutbounds.isEmpty;
    if (emptyFallback) {
      selectorOutbounds.addAll([kBlockOutboundTag, kDirectOutboundTag]);
    }
    // §200/§274 — предупреждаем, если ИМЕННО фильтр Направления отсёк все ноды
    // (фильтр непустой, но 0 совпадений): в AppLog текстом, в UI
    // транзиентным SnackBar (directionsWithoutNodes). Текст отражает
    // ФАКТИЧЕСКИЙ исход: при emptyFallback ядро берёт default=block, иначе
    // (include_direct/include_block без нод) — ПЕРВУЮ опцию списка, и при
    // include_direct это direct-out (юзер сам включил опцию — трафик идёт
    // мимо VPN, врать «blocked» нельзя). Пустой фильтр с 0 нод (нет
    // подписки) НЕ варним — это не вина фильтра.
    for (final (name, filter) in [
      ('node', c.nodeFilter),
      ('default server', c.defaultFilter),
    ]) {
      if (filter.isEmpty || tryCompileRegex(filter) != null) continue;
      emitWarnings.add(
          'Direction "${c.displayLabel}" (${c.tag}): the $name filter is not '
          'a valid regex and is ignored'
          '${name == 'node' ? ', so every server is in it' : ''}. Correct it.');
    }
    if (nodes.isEmpty &&
        filteredCounts[i] == 0 && // §393 C4 — не винить фильтр за вычет T9
        c.nodeFilter.isNotEmpty &&
        // 790 — группа папки, стоящая опцией, и есть выход Направления.
        !includeTags.any(includeTargets.contains) &&
        selectorTags.isNotEmpty) {
      final effective = emptyFallback || c.startsBlocked
          ? kBlockOutboundTag
          : selectorOutbounds.first;
      // §393 A3 — исход зависит от того, ЧТО стало первой опцией: block
      // (пустой fallback), direct-out (юзер включил галку — трафик идёт мимо
      // VPN, врать «blocked» нельзя) или другое Направление из `include`,
      // которое ведёт трафик СВОИМИ узлами (ни то, ни другое).
      final outcome = switch (effective) {
        kDirectOutboundTag => 'traffic goes direct (no VPN hop)',
        kBlockOutboundTag => 'traffic is blocked (default)',
        _ => 'traffic falls back to "$effective"',
      };
      emitWarnings.add(
          'Direction "${c.displayLabel}" (${c.tag}): node filter matched no '
          'nodes — $outcome. '
          'Check its node filter.');
      // §393 A3 — SnackBar «Направления без узлов» гейтится УЖЕ ИСХОДОМ, а не
      // фактом пустого node-set. Список `directionsWithoutNodes` в UI зовёт
      // пользователя чинить фильтр СРОЧНО, потому что Направление
      // фактически не ведёт трафик: block-fallback (`emptyFallback`) или
      // единственные служебные опции direct/block. Если же `include[]` дал
      // рабочих участников — Направление живое, трафик идёт узлами цели, и
      // поднимать тревогу не за что. Текст в AppLog остаётся в обоих
      // случаях: он информирует, а не требует действия.
      final onlyMagic = selectorOutbounds
          .every((t) => t == kDirectOutboundTag || t == kBlockOutboundTag);
      if (emptyFallback || onlyMagic) {
        directionsWithoutNodes.add(c.displayLabel);
      }
    }

    final selector = <String, dynamic>{
      'tag': c.tag,
      'type': 'selector',
      'outbounds': selectorOutbounds,
      'interrupt_exist_connections': c.interruptExistConnections,
    };
    // §201/§274 — fallback пустого Направления: block для всех.
    if (emptyFallback) {
      selector['default'] = kBlockOutboundTag;
    }
    // §141 — default = первая нода Направления, чей итоговый tag матчит defaultFilter.
    // Не матчит/пусто → default не выставляется (sing-box берёт первую опцию).
    if (c.defaultFilter.isNotEmpty) {
      final re = tryCompileRegex(c.defaultFilter, caseSensitive: false);
      final def = re == null ? null : _firstMatch(nodes, re);
      // Гейт-защита (§141 P1.8b): default обязан быть валидным членом
      // outbounds — иначе ядро отвергает конфиг ЦЕЛИКОМ («default outbound
      // not found», L1). Здесь не-член просто НЕ ставится: ключа нет, ядро
      // берёт первую опцию — это и есть корректный исход, а не расхождение с
      // эталоном (`outbound_graph_sanitize.go:216-221` подставляет `kept[0]`
      // там, где ключ УЖЕ записан и оказался вне состава). Ровно этот случай
      // — состав ужался каскадом, а default остался от прошлой жизни — чинит
      // правило 3 санитайзера (§393 A4).
      if (def != null && selectorOutbounds.contains(def)) {
        selector['default'] = def;
      }
    }
    // §393 A5 — умолчанием Направления с автовыбором становится его двойник:
    // ради автовыбора галку и включали, и без ключа ядро взяло бы ПЕРВУЮ
    // опцию — сегодня это тот же `<tag>-auto`, но стоит юзеру включить
    // direct/block или сослаться include'ом, и умолчание молча уехало бы на
    // служебную опцию. Эталон — `outbound_generator.go:676-682`
    // (`defaultTag == "" && TwinTag != ""`), нормативный кейс корпуса —
    // `auto_twin_emitted_and_default`.
    //
    // Только когда `defaultFilter` пользователя НИЧЕГО не поймал: явно
    // выбранный узел важнее автовыбора (`auto_twin_default_yields_to_
    // explicit`). Условие вхождения в состав выполнено по построению —
    // `emitAuto` кладёт `c.autoTag` первым элементом `selectorOutbounds`.
    if (emitAuto && !selector.containsKey('default')) {
      selector['default'] = c.autoTag;
    }
    // Issue #275 — ни сервера, ни автовыбора: новое Направление с direct и
    // block стоит на block, а не идёт мимо VPN.
    if (c.startsBlocked && !selector.containsKey('default')) {
      selector['default'] = kBlockOutboundTag;
    }

    // urltest-двойник: ТОЛЬКО ноды Направления (без direct/auto). Не эмитим при
    // пустом наборе (urltest без нод недопустим).
    // passive_check снят в §611 (ядро lx.12 удалило ключ), замена — режим
    // failover (§612). §208 round_robin (`mode` + `balancer{}` только у
    // round_robin, пустой sticky_hash → sentinel ["none"]) — одна форма с
    // автовыбором свёртки (`buildAutoGroup`).
    if (emitAuto) {
      result.add(buildAutoGroup(
        tag: c.autoTag,
        outbounds: autoNodes,
        a: c.auto!,
      ));
    }
    // §393 A5 — ПОРЯДОК ЭМИССИИ нормативен (corpus/direction/README.md:
    // «сначала auto-группа, потом само Направление»), поэтому селектор
    // добавляется ПОСЛЕ своего двойника, а не до. Дело не в эстетике: и
    // `default`, и первая опция селектора смотрят на `<tag>-auto`, и запись,
    // на которую ссылаются, обязана лежать в файле раньше ссылки — так
    // конфиг читается человеком и так его собирает лаунчер
    // (`direction_twins.go:105-114`: `out = append(out, buildTwin…)`, затем
    // родитель). Ядру порядок безразличен, читателю и диффу — нет.
    result.add(selector);

    // §393 A3 — тег этого Направления становится законной целью `include`
    // для СЛЕДУЮЩИХ. Регистрируем в конце итерации: свой же тег не должен
    // попасть в собственный состав (самоссылка = кольцо на одном узле).
    // Двойник `<tag>-auto` сюда НЕ кладём — он опция только своего
    // Направления (канон схемы + `direction_twins.go:buildTwin`, где
    // производная запись помечена TwinOf и другим не предлагается).
    emittedAbove.add(c.tag);
  }
  return result;
}

/// §125 fallback — синтез `List<Direction>` из `template.groupTemplates`, когда
/// storage ещё пуст (тесты без storage / первый билд до миграции). Та же
/// seed-логика, что и one-shot миграция `_migrateDirectionsIfNeeded`, но auto-
/// параметры резолвятся через [resolve] (@urltest_* vars). §267 — итерируем
/// `default_directions`, auto-подгруппа при `direction.include ∋ auto`.
List<Direction> _directionsFromTemplate(
  GroupTemplates gt,
  Set<String> enabledGroupTags,
  VarResolver resolve,
) {
  // §327 — дефолты живут в шаблоне (`vars[].default_value`), и `resolve` их уже
  // применил: `vars` в buildConfig наполнен `userVars[name] ?? defaultValue`.
  // Прежние литералы (`'50'`, `'15m'`) были недостижимой копией шаблона и
  // разошлись с ним (шаблон: 30). Здесь остаются только дефолты `DirectionAuto`
  // — последний рубеж, если var из шаблона исчезнет.
  const fallback = DirectionAuto();
  String? s(String name) => resolve(name)?.toString();

  DirectionAuto seedAuto() => DirectionAuto(
        url: s('urltest_url') ?? fallback.url,
        interval: s('urltest_interval') ?? fallback.interval,
        tolerance: int.tryParse(s('urltest_tolerance') ?? '') ?? fallback.tolerance,
        idleTimeout: fallback.idleTimeout,
        interruptExistConnections: fallback.interruptExistConnections,
      );

  final hasAuto = gt.direction.include.contains('auto');
  final out = <Direction>[];
  for (final dc in gt.defaultDirections) {
    final enabled = dc.tag == 'vpn-1'
        ? true
        : (enabledGroupTags.isEmpty
            ? dc.defaultEnabled
            : enabledGroupTags.contains(dc.tag));
    final auto = hasAuto ? seedAuto() : null;
    out.add(
        Direction.seedFromDefault(dc, gt.direction, enabled: enabled, auto: auto));
  }
  return out;
}

/// Компилирует regex, `null` при невалидном паттерне (caller → fallback на все
/// ноды). Общий helper для билдера и live-превью редактора (§125 F4).

/// Первая нода (по порядку) из [tags], чей итоговый tag матчит [re]. `null` если
/// нет совпадений.
String? _firstMatch(List<String> tags, RegExp re) {
  for (final t in tags) {
    if (re.hasMatch(t)) return t;
  }
  return null;
}

// §122 Фаза 1b — `_ensureClashApiDefaults` удалён: clash_api больше не инжектится
// (ядро rc.3 без with_clash_api → блок даёт фатальный отказ старта). Управление
// через CommandClient (§122). Рандомизация порта/secret больше не нужна.

/// §120 — typed substitution + `#if`. Тонкая обёртка над общим [walk]-движком
/// ([if_engine.dart]). `obj` мутируется на месте. Coerce — по `node.type`
/// (через [resolve]), `#if` — резолвится здесь же (substitution-фаза, до
/// post-steps). §219 — переписанная версия: заменяет ЛОГИКУ прежних
/// `_substituteVars`/`_resolveVar` (гадали тип по содержимому строки) на
/// типизированный walk-движок.
void _substituteVars(dynamic obj, VarResolver resolve) {
  walk(obj, resolve);
}

/// §74 п.4 / §739 — свёртки из [dropped] группу не написали. Их имена
/// помечаются в [targets] выпавшими: позиции цепочек на них не разрешатся.
/// Носители, чей `detour` указывает на такое имя, до §739 выпадали
/// (fail-closed); теперь остаются: висячий `detour` снимает правило 1
/// граф-санитайзера и ставит код `detour_unavailable` (контракт 1.1.171).
void _markDroppedReplaces(Set<String> dropped, NodeLinkTargets targets) {
  if (dropped.isEmpty) return;
  targets.markDropped(dropped);
}
