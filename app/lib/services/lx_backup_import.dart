/// Импорт LX Backup в приложение: план слияния и его запись (слой 5, спека
/// §439 §2.5).
///
/// План — чистая функция файла и снимка приёмника ([planLxBackupImport]):
/// тот же код считает превью импорта на экране, запись после подтверждения,
/// раннер корпуса и golden-обвязку хранения. Сервис
/// ([LxBackupImportService]) читает снимок из хранения и пишет план штатными
/// сейверами.
///
/// D-117 (BACKUP.md §3) — известные цели импорта считает ПЛАН, одним списком
/// после слияния ([lxImportKnownTargets]): экран и прочие потребители его не
/// собирают.
///
/// §441 (SPEC 129 контракта) — план знает объявления переменных записей
/// шаблона приёмника ([LxImportReceiver.recordVars]): корневые
/// `dns_<tag>_<var>` переносит в записи серверов декодер (Н8), слияние DNS
/// накладывает `vars` по именам (§5.2), нормализует их и `vars` пресетов
/// (Н2–Н4) и выключает DNS-сервер с неизвестной целью маршрута (Н9). Всё это
/// считается в плане: превью показывает те же предупреждения, что запишет
/// импорт.
library;

import '../models/custom_rule.dart';
import '../models/direction.dart';
import '../models/dns_ref.dart';
import '../models/link_group.dart';
import '../models/mixin.dart';
import '../models/parser_config.dart';
import '../models/server_list.dart';
import '../models/source_chain.dart';
import 'builder/rule_order.dart' show pinRequiredRuleNums;
import 'direction_mutations.dart';
import 'dns/dns_backup.dart';
import 'dns/preset_full_names.dart';
import 'listed_values.dart';
import 'lx_backup.dart';
import 'lx_backup/preset_refs.dart';
import 'record_vars.dart';
import 'settings_storage.dart';
import 'subscription/cached_node_tags.dart';
import 'template_loader.dart';
import 'tun_stack.dart';
import 'warp/warp_backup.dart';

/// Снимок приёмника, который читает слияние.
class LxImportReceiver {
  const LxImportReceiver({
    this.lists = const [],
    this.directions = const [],
    this.chains = const [],
    this.groups = const [],
    this.rules = const [],
    this.systemTags = const {},
    this.selectableRules = const [],
    this.template,
    this.receiverTargets = const {},
    this.dns = const LxDns(),
    this.recordVars = RecordVarDecls.none,
    this.dnsTemplateServers = const [],
    this.dnsFinalDefault = '',
    this.dnsDefaultResolverDefault = '',
    this.mixins = const [],
    this.subscriptionTags = const {},
  });

  /// Источники приёмника в порядке списка.
  final List<ServerList> lists;

  /// Адрес подписки приёмника → сырые теги её узлов
  /// ([cachedSubscriptionNodeTags]): в [lists] узлов подписок нет.
  final Map<String, Set<String>> subscriptionTags;

  /// Направления приёмника в порядке списка.
  final List<Direction> directions;

  /// Цепочки приёмника в порядке списка.
  final List<SourceChain> chains;

  /// Фича 033 — группы из ссылок приёмника в порядке списка.
  final List<LinkGroup> groups;

  /// §640 — правила приёмника до импорта: весь список, который замещает
  /// [SettingsStorage.saveCustomRules] (пользовательские и пресеты). Файл без
  /// ключа `rules` оставляет их как есть; файл с ключом снимает, и их число —
  /// `count` предупреждения [kWarnRulesReplaced] (BACKUP.md §9 п. 7).
  final List<CustomRule> rules;

  /// Служебные теги шаблона приёмника ([templateSystemTags]). Пусто — шаблона
  /// нет, действуют [kLxImportDefaultSystemTags].
  final Set<String> systemTags;

  /// Пресеты шаблона приёмника: чужой пресет приезжает выключенным, а
  /// несортируемый встаёт на номер шаблона (BACKUP.md §9 п. 7). Пусто —
  /// шаблона нет, пресеты не проверяются.
  final List<SelectableRule> selectableRules;

  /// 641 — шаблон приёмника: закрытые списки значений настроек. `null` —
  /// шаблона нет, значения не проверяются (раннер корпуса).
  final WizardTemplate? template;

  /// Прочие имена, которые приёмник знает сам: известные цели и занятые теги
  /// Направлений. У приложения пусто — всё названо полями выше; раннер
  /// корпуса передаёт сюда цели своей сцены.
  final Set<String> receiverTargets;

  /// §441 — DNS приёмника до импорта: записи серверов и правил и три
  /// скаляра (`dns_final`, `dns_strategy`, `dns_default_domain_resolver`).
  final LxDns dns;

  /// §441 — объявления переменных записей шаблона приёмника (SPEC 129 Н2,
  /// Н4, Н8). [RecordVarDecls.none] — шаблона нет, нормализации нет.
  final RecordVarDecls recordVars;

  /// §681 — обёртки `dns_options.servers` шаблона приёмника в порядке
  /// шаблона: каталог переходной ветки, тела для удерживающих ссылок,
  /// `required`. Пусто — шаблона нет (раннер корпуса).
  final List<Map<String, dynamic>> dnsTemplateServers;

  /// §681 — `default_value` переменных `dns_final` /
  /// `dns_default_domain_resolver` шаблона приёмника: на них сбрасываются
  /// висячие значения файла.
  final String dnsFinalDefault;
  final String dnsDefaultResolverDefault;

  /// §704 — миксины приёмника до импорта, в порядке списка.
  final List<Mixin> mixins;
}

/// План импорта: разобранный файл и всё, что импорт запишет.
class LxImportPlan {
  const LxImportPlan({
    required this.raw,
    required this.file,
    required this.knownTargets,
    required this.directions,
    required this.appliedDirections,
    required this.directionPing,
    required this.listsBefore,
    required this.lists,
    required this.appliedSubscriptions,
    required this.appliedServers,
    required this.appliedFolders,
    required this.touched,
    required this.chains,
    required this.appliedChains,
    this.groups = const [],
    this.appliedGroups = 0,
    this.appliedFolderGroups = 0,
    required this.rules,
    this.dns,
    this.sourceOrder = const [],
    this.mixins = const [],
    this.appliedMixins = 0,
  });

  /// Текст файла: запись пересчитывает план по свежему приёмнику.
  final String raw;

  /// Файл после сверки целей: правила с неизвестной целью выключены,
  /// `route.final` в никуда снят, `warnings` — полный отчёт импорта.
  final LxBackupFile file;

  /// Известные цели импорта (D-117); `null` — проверять было нечем.
  final Set<String>? knownTargets;

  /// Направления после слияния: приёмника и приехавшие, в конце списка.
  final List<Direction> directions;

  /// Сколько Направлений файла создано.
  final int appliedDirections;

  /// §409 — бюджеты теста узла созданных Направлений.
  final Map<String, LxDirectionPing> directionPing;

  /// Источники приёмника до импорта.
  final List<ServerList> listsBefore;

  /// Источники после слияния.
  final List<ServerList> lists;

  /// Сколько подписок, серверов (корневых и в папках) и папок применено
  /// слиянием.
  final int appliedSubscriptions;
  final int appliedServers;
  final int appliedFolders;

  /// Узлы, пришедшие или узнанные этим импортом (ось правил узлов).
  final List<BackupNodeRef> touched;

  /// Цепочки после слияния: приёмника и приехавшие, в конце списка.
  final List<SourceChain> chains;

  /// Сколько цепочек файла создано.
  final int appliedChains;

  /// Фича 033 — группы из ссылок после слияния: приёмника и приехавшие, в
  /// конце списка (место из файла ставит [sourceOrder]).
  final List<LinkGroup> groups;

  /// Сколько групп файла создано.
  final int appliedGroups;

  /// Сколько групп автовыбора применено в папках.
  final int appliedFolderGroups;

  /// Корневые правила на оси порядка (полная замена, BACKUP.md §9 п. 7).
  /// §640 — файл без ключа `rules`: правила приёмника как есть, без записи.
  final List<CustomRule> rules;

  /// §393 B9 + §441 — DNS после слияния; `null` — секции DNS в файле нет.
  final DnsBackupApply? dns;

  /// §511 m2 — заведённые импортом источники и цепочки в порядке `sources[]`
  /// файла (`id:…` / `chain:…`). Подписки со списками и цепочки пишутся
  /// разными сейверами, и без этой перестановки смешанный порядок файла
  /// схлопывался в «цепочки, потом источники».
  final List<String> sourceOrder;

  /// §704 — миксины после слияния: приёмника и приехавшие (в конце, в
  /// порядке файла). Миксин файла с тем же телом (`target`+`op`+`value`),
  /// что у приёмника или у записи выше в файле, — пропуск, не дубль.
  final List<Mixin> mixins;

  /// Сколько миксинов файла добавлено.
  final int appliedMixins;
}

/// Итог записи плана: для строки результата на экране.
typedef LxImportResult = ({
  LxBackupFile file,
  int appliedDirections,
  int appliedChains,
  int appliedSettings,
  int appliedGroups,
  int appliedSubscriptions,
  int appliedServers,
  int appliedFolders,
});

/// Служебные теги шаблона (BACKUP.md §3): outbound'ы и endpoint'ы `config`
/// и теги `magic_nodes` (прямой канал и блокировка).
Set<String> templateSystemTags(WizardTemplate template) {
  final tags = <String>{};
  void addTags(Object? list) {
    if (list is! List) return;
    for (final o in list) {
      final tag = o is Map ? o['tag'] : null;
      if (tag is String && tag.trim().isNotEmpty) tags.add(tag.trim());
    }
  }

  addTags(template.config['outbounds']);
  addTags(template.config['endpoints']);
  for (final node in template.groupTemplates.magicNodes.values) {
    final tag = node.tag;
    if (tag != null && tag.trim().isNotEmpty) tags.add(tag.trim());
  }
  return tags;
}

/// План импорта файла [raw] в приёмник [receiver]. Чистая функция.
///
/// Порядок — порядок записи (BACKUP.md §9): Направления, источники, цепочки,
/// правила. Известные цели считаются после слияния источников, по тому, что
/// окажется у приёмника (D-117, [lxImportKnownTargets]); тот же набор —
/// корневые имена подъёма ссылок.
///
/// Бросает [FormatException] на файле, который не LX Backup.
LxImportPlan planLxBackupImport(String raw, LxImportReceiver receiver) {
  final receiverGroupTags = {for (final g in receiver.groups) g.tag};
  final chainTagsBefore = {
    for (final c in receiver.chains) c.tag,
    // Фича 033 — группы из ссылок сливаются по тегу тем же правилом, что
    // цепочки: тег, занятый любой из них, даёт `backup_chain_exists`.
    ...receiverGroupTags,
  };
  final decoded = _refuseForeignFileValues(decodeLxBackup(
    readPresetRefsAs(raw, receiver.selectableRules),
    takenTags: {
      ...receiver.receiverTargets,
      for (final d in receiver.directions) d.tag,
      ...chainTagsBefore,
    }..removeWhere((t) => t.isEmpty),
    knownPresets: {for (final p in receiver.selectableRules) p.presetId},
    recordVars: receiver.recordVars,
    // Merge цепочек идёт по СВОЕМУ пространству имён: `backup_chain_exists`
    // отвечает на вопрос «своя цепочка под этим тегом уже есть», а не «тег
    // вообще занят» (тёзку-Направление отсеет гейт ниже).
    knownChains: chainTagsBefore,
  ), receiver);

  // §393 B5 — Направления ПЕРВЫМИ, до правил: приехавшее правило метит в
  // цель, которой на этой стороне ещё нет. Список не перезаписывается, а
  // дополняется в конец: инвариант «vpn-1 всегда есть» держится на этом, а
  // `include[]` приехавших (ссылки только вверх) остаётся осмысленным.
  // Парсер отсеял прямые тёзки; служебные и тёзки чужих `<tag>-auto` отсеивает
  // этот гейт — единственный на пути `bulkReplace`, который валидации не
  // делает.
  final directions = receiver.directions.toList();
  final usedDirectionTags = [
    for (final d in directions) d.tag,
    // Фича 565 фаза B (§74 п.5) — имена свёрток приёмника и файла заняты для
    // Направлений: тёзка дал бы дубль тега группы в конфиге.
    ...sourceReplaceNames(receiver.lists),
    for (final s in decoded.subscriptions) ...?s.replace?.names,
    for (final f in decoded.folders) ...?f.replace?.names,
  ];
  final directionPing = <String, LxDirectionPing>{};
  var appliedDirections = 0;
  for (final d in decoded.directions) {
    if (directionTagConflict(d.tag, usedDirectionTags) != null) continue;
    directions.add(d);
    usedDirectionTags.add(d.tag);
    appliedDirections++;
    // §409 — бюджет едет только с СОЗДАННЫМ Направлением.
    final ping = decoded.directionPing[d.tag];
    if (ping != null) directionPing[d.tag] = ping;
  }

  // §393 C9 — цепочки после Направлений: тот же гейт тегов, общий список
  // тегов цепочек и Направлений ловит коллизию outbound'ов, от которой ядро
  // отвергает конфиг целиком. Гейт смотрит только на тег, поэтому решается
  // до слияния источников; позиции переводятся после.
  final usedChainTags = <String>[
    ...chainTagsBefore,
    ...usedDirectionTags,
  ];
  final acceptedChainTags = <String>{};
  for (final c in decoded.chains) {
    if (directionTagConflict(c.tag, usedChainTags) != null) continue;
    usedChainTags.add(c.tag);
    acceptedChainTags.add(c.tag);
  }
  // Фича 033 — группы тем же гейтом, после цепочек (порядок не важен: теги
  // цепочек и групп файла уже различны, их развёл декодер).
  final acceptedGroupTags = <String>{};
  for (final g in decoded.groups) {
    if (directionTagConflict(g.tag, usedChainTags) != null) continue;
    usedChainTags.add(g.tag);
    acceptedGroupTags.add(g.tag);
  }
  // Известные цели — только настоящие цепочки: группу сборка пока не эмитит
  // (задача 782 W2), и правило на неё обязано приехать выключенным.
  final chainTags = {
    ...chainTagsBefore.difference(receiverGroupTags),
    ...acceptedChainTags,
  };

  // §438 — источники ДО цепочек и правил: позиции цепочек переводятся по
  // карте папок слияния, правила узлов встают на общую ось с корневыми.
  final subMerge = mergeBackupSubscriptions(receiver.lists, decoded.subscriptions);
  final srvMerge = mergeBackupServers(
    subMerge.lists,
    decoded.servers,
    folders: decoded.folders,
    sourceIds: subMerge.ids,
    addedSources: subMerge.added,
    sourceDetours: subMerge.detours,
    subscriptionTags: receiver.subscriptionTags,
    rootNames: lxImportRootNames(
      directions: directions,
      // Фича 033 — тег группы — корневое имя: ссылка на него не поднимается
      // до пары.
      chainTags: {...chainTags, ...receiverGroupTags, ...acceptedGroupTags},
      systemTags: receiver.systemTags,
      // Фича 565 фаза B — свёртки приёмника и файла: корневые имена (§74 п.5).
      replaceTags: [
        ...sourceReplaceNames(subMerge.lists),
        for (final f in decoded.folders) ...?f.replace?.names,
      ],
    ),
  );

  // D-117 — ОДИН список известных целей, после слияния.
  final known = lxImportKnownTargets(
    directions: directions,
    // Фича 033 (задача 782 W2) — группа из ссылок собирается в конфиг, её
    // тег — законная цель правила и `route.final`.
    chainTags: {...chainTags, ...receiverGroupTags, ...acceptedGroupTags},
    lists: srvMerge.lists,
    systemTags: receiver.systemTags,
    receiverTargets: receiver.receiverTargets,
  );
  // Задача 790 — цели файла: сперва корневые имена файла, потом серверы его
  // папок, последними имена приёмника (BACKUP.md §3).
  final targets = LxFileTargets(
    known: lxImportRuleTargets(known, srvMerge.lists,
        except: srvMerge.renamedMembers,
        exceptRoots: srvMerge.renamedRoots),
    rootServers: srvMerge.rootTargets,
    folder: srvMerge.folderTargets,
    fileRoot: {
      ...lxImportRootNames(
        directions: decoded.directions,
        chainTags: [
          for (final c in decoded.chains) c.tag,
          for (final g in decoded.groups) g.tag,
        ],
        systemTags: receiver.systemTags,
        replaceTags: [
          for (final s in decoded.subscriptions) ...?s.replace?.names,
          for (final f in decoded.folders) ...?f.replace?.names,
        ],
      ),
    },
  );
  var file = gateLxBackupTargets(decoded, known,
      targets: targets, decls: receiver.recordVars);

  final incomingChains = resolveBackupChainHops(
    file,
    srvMerge.lists,
    srvMerge.folderIds,
    linkOf: srvMerge.linkOf,
  );
  final chains = [
    ...receiver.chains,
    for (final c in incomingChains)
      if (acceptedChainTags.contains(c.tag)) c,
  ];
  // Фича 033 — члены групп переводятся после слияния источников (карта
  // контейнеров) и Направлений (вид члена без `type`).
  final incomingGroups = resolveBackupLinkGroups(
    file,
    srvMerge.folderIds,
    {for (final d in directions) d.tag},
    linkOf: srvMerge.linkOf,
  );
  final groups = [
    ...receiver.groups,
    for (final g in incomingGroups)
      if (acceptedGroupTags.contains(g.tag)) g,
  ];

  final extraWarnings = <LxBackupWarning>[];
  final List<CustomRule> rules;
  if (!file.rulesDeclared) {
    // §640 (контракт 1.1.116, BACKUP.md §9 п. 7) — ключа `rules` нет: файл о
    // правилах молчит, правила приёмника остаются как были. Ось, D-117 и
    // нормализация `vars` над ними не прогоняются — трогать нечего.
    rules = receiver.rules;
  } else {
    // §640 — ключ есть (пусть `[]`): правила приёмника снимаются целиком, и
    // снятые называются одним предупреждением, только когда их было.
    if (receiver.rules.isNotEmpty) {
      extraWarnings.add(LxBackupWarning(
          kWarnRulesReplaced, 'rules: ${receiver.rules.length}'));
    }
    // §438 — ось порядка одним проходом по корневым правилам и правилам узлов,
    // пришедших или узнанных этим импортом (BACKUP.md §9 п. 7).
    var axis = renumberBackupAxis(file.rules);
    // D-117 — несортируемый пресет встаёт на номер шаблона приёмника, откуда
    // бы номер ни приехал.
    if (pinRequiredRuleNums(axis, receiver.selectableRules)) {
      axis = sortRulesByAxis(axis);
    }

    // §441 (SPEC 129 §5.4) — `vars` правил-пресетов против шаблона приёмника:
    // необъявленное имя снимается с предупреждением (Н2), умолчание — молча
    // (Н4). Пресет, которого в шаблоне нет, — прежнее `backup_unknown_preset`,
    // его `vars` не трогаются.
    rules = normalizePresetRulesVars(
      axis,
      receiver.recordVars,
      onUndeclared: (presetId, name) => extraWarnings.add(LxBackupWarning(
          kWarnVarSkipped, 'preset:$presetId.vars.$name',
          reason: kVarSkippedUndeclared)),
      // §643 (D-132) — имя `wizard_ui: internal`: значение файла не данные
      // пользователя, снимается и называется.
      onInternal: (presetId, name) => extraWarnings.add(LxBackupWarning(
          kWarnVarSkipped, 'preset:$presetId.vars.$name',
          reason: kVarSkippedInternal)),
    );
  }

  // §393 B9 + §441 — DNS: слияние §5.2, Н2/Н4 против шаблона приёмника, Н9
  // по тому же единому списку целей, что у правил.
  //
  // §443 (SPEC 129 §5.5) — СНАЧАЛА своё хранение приёмника к нормам записи
  // (Н2/Н3/Н4 над `vars` template-серверов, молча), ПОТОМ наложение файла:
  // слияние работает с записями в той форме, в которой их запишет
  // репозиторий, и план (превью, раннер корпуса) показывает нормализованными
  // и записи, которых файл не коснулся. `rules[]` приёмника в план входят
  // только у файла без ключа `rules` (§640) — как есть; иначе секция
  // замещается правилами файла, их `vars` нормализуются выше.
  //
  // §681 — точка после правил намеренно: удерживающие ссылки на шаблонные
  // серверы считаются по состоянию ПОСЛЕ импорта, а `rules` выше — уже
  // итоговые маршрутные правила (у файла с ключом `rules` правила приёмника
  // замещены). Переменные корня (`file.vars`) на DNS не влияют: секция
  // пишется после них и её скаляры замещают одноимённые var.
  final incomingDns = file.dns;
  final dns = incomingDns == null || incomingDns.isEmpty
      ? null
      : applyDnsBackup(
          incoming: incomingDns,
          servers: normalizeDnsServersVars(
              receiver.dns.servers, receiver.recordVars),
          rules: receiver.dns.rules,
          dnsFinal: receiver.dns.finalServer,
          // `dns_strategy` корня файла пишется раньше секции: пустое
          // («не задано») секция без `strategy` не должна вернуть
          // значение приёмника.
          strategy: file.vars['dns_strategy'] ?? receiver.dns.strategy,
          defaultDomainResolver: receiver.dns.defaultDomainResolver,
          recordVars: receiver.recordVars,
          targets: targets,
          warnings: extraWarnings,
          exportedByApp: file.exportedByApp,
          scene: DnsImportScene(
            templateServers: receiver.dnsTemplateServers,
            routingRules: rules,
            presets: receiver.selectableRules,
            finalDefault: receiver.dnsFinalDefault,
            defaultResolverDefault: receiver.dnsDefaultResolverDefault,
          ),
        );
  if (extraWarnings.isNotEmpty) {
    file = file.copyWith(warnings: [...file.warnings, ...extraWarnings]);
  }

  final mixins = mergeBackupMixins(receiver.mixins, file.mixins);
  return LxImportPlan(
    raw: raw,
    file: file,
    knownTargets: known,
    directions: directions,
    appliedDirections: appliedDirections,
    directionPing: directionPing,
    listsBefore: receiver.lists,
    lists: srvMerge.lists,
    appliedSubscriptions: subMerge.applied,
    appliedServers: srvMerge.appliedServers,
    appliedFolders: srvMerge.appliedFolders,
    touched: srvMerge.touched,
    chains: chains,
    appliedChains: incomingChains
        .where((c) => acceptedChainTags.contains(c.tag))
        .length,
    groups: groups,
    appliedGroups: incomingGroups
        .where((g) => acceptedGroupTags.contains(g.tag))
        .length,
    appliedFolderGroups: srvMerge.appliedAutoGroups,
    rules: rules,
    dns: dns,
    sourceOrder: _importedSourceOrder(
      srvMerge.added,
      decoded.chainPositions,
      acceptedChainTags,
      decoded.groupPositions,
      acceptedGroupTags,
    ),
    mixins: mixins.merged,
    appliedMixins: mixins.added,
  );
}

/// 641 — значения файла не из закрытого списка своей настройки не применяются:
/// остаётся действующее у приёмника, а если его нет — умолчание. Каждая такая
/// настройка — предупреждение, в итоге она считается в «Not applied». Правило
/// то же, что у полного бэкапа ([refuseForeignValues]).
///
/// Код — [kWarnVarSkipped] без причины: в реестре контракта причины «значение
/// не из списка» нет.
LxBackupFile _refuseForeignFileValues(
    LxBackupFile file, LxImportReceiver receiver) {
  final template = receiver.template;
  if (template == null) return file;
  final refused = <String>{};

  final vars = Map<String, String>.of(file.vars);
  for (final MapEntry(:key, :value) in file.vars.entries) {
    final v = key == kTunStackVar ? canonicalTunStack(value) : value;
    if (template.globalVar(key)?.acceptsValue(v) ?? true) continue;
    vars.remove(key);
    refused.add(key);
  }

  // Правила замещаются целиком, поэтому действующее значение ставится в
  // приехавшую запись.
  final rules = [
    for (final r in file.rules)
      if (r is CustomRulePreset)
        r.copyWith(
          varsValues: _ownValues(
            r.varsValues,
            (name) => presetVarDecl(template, r.presetId, name),
            own: receiver.rules
                .whereType<CustomRulePreset>()
                .where((o) => o.presetId == r.presetId)
                .firstOrNull
                ?.varsValues,
            onRefused: (name) =>
                refused.add('preset:${r.presetId}.vars.$name'),
          ),
        )
      else
        r,
  ];

  // Значения серверов накладываются по именам: снятое имя приёмника не меняет.
  var dns = file.dns;
  if (dns != null) {
    final strategyFits =
        template.globalVar('dns_strategy')?.acceptsValue(dns.strategy) ?? true;
    if (dns.strategy.isNotEmpty && !strategyFits) refused.add('dns_strategy');
    dns = LxDns(
      servers: [
        for (final s in dns.servers)
          if (s is DnsServerTemplate)
            s.copyWith(
              varValues: _ownValues(
                s.varValues,
                (name) => dnsServerVarDecl(template, s.tag, name),
                onRefused: (name) => refused.add('dns:${s.tag}.vars.$name'),
              ),
            )
          else
            s,
      ],
      rules: dns.rules,
      finalServer: dns.finalServer,
      strategy: strategyFits ? dns.strategy : '',
      defaultDomainResolver: dns.defaultDomainResolver,
      templateCatalog: dns.templateCatalog,
    );
  }
  if (refused.isEmpty) return file;
  return file.copyWith(
    vars: vars,
    rules: rules,
    dns: dns,
    warnings: [
      ...file.warnings,
      for (final name in refused) LxBackupWarning(kWarnVarSkipped, name),
    ],
  );
}

/// [values] без чужих: вместо чужого — значение [own], нет его — имя снято.
Map<String, String> _ownValues(
  Map<String, String> values,
  WizardVar? Function(String name) declOf, {
  Map<String, String>? own,
  required void Function(String name) onRefused,
}) {
  final out = <String, String>{};
  for (final MapEntry(:key, :value) in values.entries) {
    if (recordValueFits(declOf(key), value)) {
      out[key] = value;
      continue;
    }
    onRefused(key);
    final mine = own?[key];
    if (mine != null) out[key] = mine;
  }
  return out;
}

/// §704 — миксины файла в конец списка приёмника; совпадение по телу —
/// пропуск.
({List<Mixin> merged, int added}) mergeBackupMixins(
  List<Mixin> receiver,
  List<Mixin> incoming,
) {
  final merged = receiver.toList();
  final bodies = {for (final m in receiver) m.bodyKey};
  var added = 0;
  for (final m in incoming) {
    if (!bodies.add(m.bodyKey)) continue;
    merged.add(m);
    added++;
  }
  return (merged: merged, added: added);
}

/// §511 m2 — ключи заведённых импортом записей по месту в файле.
List<String> _importedSourceOrder(
  Map<String, int> addedLists,
  Map<String, int> chainPositions,
  Set<String> acceptedChains,
  Map<String, int> groupPositions,
  Set<String> acceptedGroups,
) {
  final placed = <(int, String)>[
    for (final e in addedLists.entries)
      (e.value, SettingsStorage.sourceKeyForId(e.key)),
    for (final e in chainPositions.entries)
      if (acceptedChains.contains(e.key))
        (e.value, SettingsStorage.sourceKeyForChain(e.key)),
    for (final e in groupPositions.entries)
      if (acceptedGroups.contains(e.key))
        (e.value, SettingsStorage.sourceKeyForGroup(e.key)),
  ]..sort((a, b) {
      final byPos = a.$1.compareTo(b.$1);
      return byPos != 0 ? byPos : a.$2.compareTo(b.$2);
    });
  return [for (final (_, key) in placed) key];
}

/// Импорт LX Backup в хранение: снимок приёмника, план, запись.
///
/// Все пути LX-импорта приложения идут сюда (экран «Transfer to desktop»).
/// Полный бэкап хранения (`BackupService`, restore с Home, Debug API
/// `/backup/import`) — другой формат, LX-плана он не касается.
class LxBackupImportService {
  const LxBackupImportService();

  /// Снимок приёмника из хранения и шаблона.
  Future<LxImportReceiver> loadReceiver() async {
    final template = await TemplateLoader.load();
    final vars = await SettingsStorage.getAllVars();
    String templateDefault(String name) {
      for (final v in template.vars) {
        if (v.name == name) return v.defaultValue;
      }
      return '';
    }

    final lists = await SettingsStorage.getServerLists();
    return LxImportReceiver(
      lists: lists,
      subscriptionTags: await cachedSubscriptionNodeTags(lists),
      directions: await SettingsStorage.getDirections(),
      chains: await SettingsStorage.getChains(),
      groups: await SettingsStorage.getLinkGroups(),
      rules: await SettingsStorage.getCustomRules(),
      systemTags: templateSystemTags(template),
      selectableRules: template.selectableRules,
      template: template,
      dns: LxDns(
        servers: await SettingsStorage.getDnsServers(),
        rules: await SettingsStorage.getDnsRulesList(),
        finalServer: vars['dns_final'] ?? '',
        strategy: vars['dns_strategy'] ?? '',
        defaultDomainResolver: vars['dns_default_domain_resolver'] ?? '',
      ),
      recordVars: RecordVarDecls.fromTemplate(template),
      dnsTemplateServers: [
        for (final s in template.dnsOptionsModel.servers) s.wrapper,
      ],
      dnsFinalDefault: templateDefault('dns_final'),
      dnsDefaultResolverDefault:
          templateDefault('dns_default_domain_resolver'),
      mixins: await SettingsStorage.getMixins(),
    );
  }

  /// План для превью: что приедет и что не применится. Ничего не пишет.
  Future<LxImportPlan> prepare(String raw) async =>
      planLxBackupImport(raw, await loadReceiver());

  /// Запись импорта. План пересчитывается по свежему приёмнику: между превью
  /// и подтверждением хранение могло измениться (фоновое обновление
  /// подписок), и запись по устаревшему снимку затёрла бы изменения.
  Future<LxImportResult> apply(LxImportPlan preview) async {
    final plan = planLxBackupImport(preview.raw, await loadReceiver());
    final file = plan.file;

    if (plan.appliedDirections > 0) {
      await DirectionMutations.bulkReplace(plan.directions);
    }
    // §409 — после bulkReplace: ключ `ping_options.groups` без своего
    // Направления был бы сиротой.
    for (final entry in plan.directionPing.entries) {
      await SettingsStorage.setGroupPing(
        entry.key,
        url: entry.value.url,
        timeoutMs: entry.value.timeoutMs,
      );
    }
    // Фича 033 — группы из ссылок, тем же фасадом по роду, что цепочки.
    if (plan.appliedGroups > 0) {
      await SettingsStorage.setLinkGroups(plan.groups);
    }
    // §640 — файл без ключа `rules` правил не трогает: записи нет вовсе.
    if (file.rulesDeclared) await SettingsStorage.saveCustomRules(plan.rules);

    final settings = await _applySections(plan);
    // Короткие имена серверов и наборов пресета из файла → полные.
    if (file.rulesDeclared || plan.dns != null || plan.appliedMixins > 0) {
      await migratePresetNames(always: true);
    }
    // Цепочки — после источников: цепочка папки ложится узлом своей папки, и
    // папка, заведённая этим импортом, к записи цепочек уже обязана быть в
    // списке (иначе писатель положил бы цепочку в корень).
    if (plan.appliedChains > 0) await SettingsStorage.setChains(plan.chains);
    await _placeImportedSources(plan.sourceOrder);
    return (
      file: file,
      appliedDirections: plan.appliedDirections,
      appliedChains: plan.appliedChains,
      appliedSettings: settings,
      appliedGroups: plan.appliedGroups + plan.appliedFolderGroups,
      appliedSubscriptions: plan.appliedSubscriptions,
      appliedServers: plan.appliedServers,
      appliedFolders: plan.appliedFolders,
    );
  }

  /// §511 m2 — заведённые импортом записи встают в `sources[]` в порядке
  /// файла: цепочки пишет `setChains`, источники — `saveServerLists`, и без
  /// перестановки новые цепочки оказывались перед новыми источниками.
  /// Прочие записи приёмника остаются в своих слотах.
  Future<void> _placeImportedSources(List<String> order) async {
    if (order.length < 2) return;
    final present = (await SettingsStorage.getSourceKeys()).toSet();
    final keys = [
      for (final k in order)
        if (present.contains(k)) k,
    ];
    if (keys.length < 2) return;
    await SettingsStorage.reorderSources(keys);
  }

  /// §393 B6-B9 — остальные секции. Возвращает число применённых
  /// настроек; источники считает план.
  ///
  /// Всё идёт через штатные сейверы [SettingsStorage] с `flush: false` и одним
  /// flush в конце: прерывание в середине не оставит половину настроек.
  Future<int> _applySections(LxImportPlan plan) async {
    final file = plan.file;
    var applied = 0;

    // §393 B6 — переменные: фильтр переносимости сделал парсер.
    for (final e in file.vars.entries) {
      await SettingsStorage.setVar(e.key, e.value, flush: false);
      applied++;
    }

    // §393 B6 — route.final: цель уже сверена со списком известных целей.
    final routeFinal = file.routeFinal;
    if (routeFinal != null && routeFinal.isNotEmpty) {
      await SettingsStorage.saveRouteFinal(routeFinal, flush: false);
      applied++;
    }

    // §393 B6/B10 + §401 + §438 — источники. Сравнение поэлементно по
    // identity: `copyWith` даёт новый объект на месте старого, и длина списка
    // не меняется.
    final before = plan.listsBefore;
    final merged = plan.lists;
    final listsChanged = merged.length != before.length ||
        plan.touched.isNotEmpty ||
        [
          for (var i = 0; i < before.length; i++)
            if (!identical(merged[i], before[i])) i,
        ].isNotEmpty;
    if (listsChanged) await SettingsStorage.saveServerLists(merged);

    // §393 B9 — DNS. Merge (своя запись под тем же адресом сильнее, §441 —
    // наложение `vars` template-серверов) посчитан планом по свежему
    // приёмнику.
    final result = plan.dns;
    if (result != null) {
      await SettingsStorage.saveDnsServers(result.servers, flush: false);
      await SettingsStorage.saveDnsRulesList(result.rules, flush: false);
      await SettingsStorage.setVar('dns_final', result.dnsFinal, flush: false);
      await SettingsStorage.setVar('dns_strategy', result.strategy,
          flush: false);
      // §438 — третий скаляр секции; у 0.x он пуст, и var остаётся своей.
      if (result.defaultDomainResolver.isNotEmpty) {
        await SettingsStorage.setVar(
            'dns_default_domain_resolver', result.defaultDomainResolver,
            flush: false);
      }
      applied += result.applied;
    }

    // §393 B8 — регистрации WARP: живую не перетирает.
    for (final entry in file.warp) {
      if (entry['type'] == 'wg') {
        if (await SettingsStorage.getWarpAccount() != null) continue;
        final acc = warpAccountFromBackup(entry);
        if (acc == null) continue;
        await SettingsStorage.setWarpAccount(acc, flush: false);
        applied++;
      } else if (entry['type'] == 'masque') {
        if (await SettingsStorage.getMasqueAccount() != null) continue;
        final acc = masqueAccountFromBackup(entry);
        if (acc == null) continue;
        await SettingsStorage.setMasqueAccount(acc, flush: false);
        applied++;
      }
    }

    // §704 — миксины: дописанные в конец, совпавшие по телу пропущены.
    if (plan.appliedMixins > 0) {
      await SettingsStorage.setMixins(plan.mixins, flush: false);
      applied += plan.appliedMixins;
    }

    // §707 итер. 9 (контракт 1.1.158) — настройки телефона через слой
    // native_prefs (JSON + зеркало); ключа нет в файле — своё остаётся.
    if (file.nativePrefs.isNotEmpty) {
      applied += await SettingsStorage.applyNativePrefsBackup(file.nativePrefs);
    }

    await SettingsStorage.flushToDisk();
    return applied;
  }
}
