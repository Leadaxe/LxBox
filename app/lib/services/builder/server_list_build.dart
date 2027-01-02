import 'package:collection/collection.dart' show mergeSort;

import '../../config/consts.dart';
import '../../models/emit_context.dart';
import '../../models/server_list.dart';
import '../../models/auto_select.dart';
import '../../models/node_link.dart';
import '../../models/node_spec.dart';
import '../../models/node_warning.dart' show RegistryWarning;
import '../../models/singbox_entry.dart';
import '../../models/tls_policy.dart';
import '../contract/body_sanitizer.dart' show exitCapableByRegistry;
import '../node_hash.dart';
import '../node_identity.dart';
import '../node_link_address.dart';
import '../own_only_fields.dart';
import '../safe_regex.dart';
import '../tag_resolver.dart';
import '../warp/warp_profile.dart';
import 'handshake_detour.dart';
import 'node_link_resolve.dart';
import 'source_replace_build.dart';
import 'verbatim_body.dart';

/// Сборка одной подписки в контекст `EmitContext`.
///
/// Живёт в builder-слое, чтобы модель (`lib/models/server_list.dart`)
/// осталась чистой data: без зависимостей на `SingboxEntry`/`EmitContext`.
extension ServerListBuild on ServerList {
  /// 1. Для каждого сервера решает, нужно ли пропустить детур.
  /// 2. Зовёт `server.getEntries(ctx, skipDetour)`.
  /// 3. На каждом entry: allocateTag; detour-ссылка политики (D-112)
  ///    откладывается до второго прохода сборки (`ctx.deferDetour`), финальный
  ///    тег узла записывается под его адресом (`ctx.linkTargets`).
  /// 4. Регистрирует entry в ctx: addEntry, selector/auto-списки по политике.
  void build(EmitContext ctx) {
    if (!enabled) return;
    // §237/§239 — у папки члены несут ЛИЧНЫЙ detour; интра-ссылки (пары с
    // `id` этой папки) дают план: цепочки внутри папки, exempt-набор
    // папочного override, register-гейт ⚙-целей.
    final plan = switch (this) {
      final FolderServers f => FolderDetourPlan(f),
      _ => null,
    };
    // §439 — адреса узлов: сырые теги контейнера (у одиночного сервера адрес
    // корневой — финальный тег).
    final targets = ctx.linkTargets;
    final addressTags = (targets == null || this is UserServer)
        ? null
        : containerRawTags(this);
    void noteAddress(NodeSpec node, String baseTag, String finalTag,
        {bool group = false}) {
      if (targets == null) return;
      if (this is UserServer) {
        targets.noteRootNode(finalTag);
        return;
      }
      final raw = addressTags?[node] ?? baseTag.trim();
      if (group) {
        targets.noteGroup(
            id, raw, TagResolver.displayTag(tagPrefix, raw), finalTag);
      } else {
        targets.noteMember(id, raw, finalTag);
      }
    }

    // §283 — per-node disable подписки: выключенная нода видна в UI (с
    // toggle), но в конфиг не эмитится. Ключ — идентичность узла (§400: тег,
    // уникализированный внутри источника, см. node_hash.dart). Папки
    // фильтруют members по enabled в конструкторе модели; у подписки nodes
    // нужен UI полным — поэтому фильтр здесь, в билдере.
    //
    // Карта считается от ПОЛНОГО списка узлов источника: уникализация
    // тёзок зависит от соседей, включая выключенных (иначе выключение узла
    // переименовывало бы следующего тёзку и снимало отметку с него).
    final disabledHashes = switch (this) {
      final SubscriptionServers s when s.disabledHashes.isNotEmpty =>
        s.disabledHashes,
      _ => null,
    };
    final identities =
        disabledHashes == null ? null : sourceDisableKeys(nodes);

    // Фича 565 фаза B (§74) — свёрнутый источник отдаёт узлы не в пул
    // Направлений, а плану свёртки; члены копятся с позицией узла в модели,
    // чтобы провайдерские группы (второй проход) встали на своё место.
    // Пустой `tag` групп не даёт (§74 п.1) — источник идёт в пул как обычно,
    // и это называется.
    final rep = replace;
    if (rep != null && rep.tag.trim().isEmpty) {
      ctx.warn('Replace group of "$name" has no name — the source was not '
          'replaced, its nodes go to directions one by one.');
    }
    // §77 п.5 — тег свёртки занят другим объявленным именем: источник идёт
    // несвёрнутым, код ставит сборка.
    final fold = rep == null || rep.tag.trim().isEmpty || ctx.isReplaceBlocked(id)
        ? null
        : rep;
    final foldSelector = <(int, SingboxEntry)>[];
    final foldAuto = <(int, SingboxEntry)>[];
    void toSelector(int i, SingboxEntry e) => fold == null
        ? ctx.addToSelectorTagList(e)
        : foldSelector.add((i, e));
    void toAuto(int i, SingboxEntry e) =>
        fold == null ? ctx.addToAutoList(e) : foldAuto.add((i, e));

    // §322 — узлы автовыбора собираем ВТОРЫМ проходом: их `outbounds` — теги
    // членов, а те присваиваются `allocateTag` только в цикле ниже. Копим
    // соответствие «узел → его итоговый тег», по нему потом резолвим пулы.
    final autoSelects = <(AutoSelectSpec, int)>[];
    final resolvedTags = <NodeSpec, String>{};

    // §636 — TLS-политики: у подписки и папки — уровень источника, у
    // одиночного сервера — узловой (сервер = свой источник), у члена папки —
    // узловой поверх папочного.
    final sourceTls = this is UserServer ? TlsPolicy.none : tls;
    final memberTls = switch (this) {
      final FolderServers f => f.nodeTls,
      _ => null,
    };

    final memberProfiles = switch (this) {
      final FolderServers f => f.nodeWarpProfiles,
      _ => null,
    };

    // Помощники WARP MASQUE: у сервера один на его узлы, у папки — у члена.
    final memberHelpers = switch (this) {
      final FolderServers f => f.nodeHandshakeDetours,
      _ => null,
    };

    for (var i = 0; i < nodes.length; i++) {
      final server = nodes[i];
      // Группа §322 — по сырому тегу (sourceDisableKeys): выключенная не
      // эмитится, члены остаются. Безымянный узел в карте отсутствует —
      // отметки у него быть не может, и пустой ключ на него не натягиваем.
      final identity = identities?[server];
      if (identity != null && disabledHashes!.containsKey(identity)) {
        continue;
      }
      if (server is AutoSelectSpec) {
        autoSelects.add((server, i));
        continue;
      }
      final policy =
          (plan == null ? detourPolicy : plan.policyFor(i, detourPolicy))
              .forNode(server);

      // §073: replaceMode = override + режим replace. Append keeps raw chain
      // (skipDetour: false) и подставляет overrideDetour хвостом цепочки.
      // onlyMissing: у узла с родной цепочкой ссылки здесь уже нет (forNode),
      // у прочих — тот же append.
      final link = policy.overrideDetour;
      final replaceMode = link.isNotEmpty && policy.replaceDetourChain;
      final skipDetour = !policy.useDetourServers || replaceMode;

      final raw = server.getEntries(ctx, skipDetour: skipDetour);
      final main = raw.main;
      final detours = raw.detours;

      // §455/§722 — запись вида `singbox` → тело узла дословно (объект
      // источника), а не emit() модели. Звенья родной цепочки — через модель.
      final verbatim = switch (this) {
        final UserServer u => verbatimBodyOf(u.dialect, server),
        final FolderServers f when i < f.memberDialects.length =>
          verbatimBodyOf(f.memberDialects[i], server),
        _ => null,
      };
      if (verbatim != null) {
        main.map
          ..clear()
          ..addAll(verbatim);
        // §577 — тело авторское: шаги сборки правят его только жёсткими
        // правилами реестра, мягкие дают код с `applied: false`.
        main.authored = true;
      }
      // Задача 824 — у узла подписки и звеньев его цепочки.
      raw.all.forEach(stripOwnOnlyFields);

      // Allocate tags (детуры первыми — чтобы main мог сослаться на tag).
      final detourBases = <String>[];
      // `detours[k]` — эмиссия k-го звена `server.chained…` (getEntries).
      NodeSpec? chainHop = detours.isEmpty ? null : server.chained;
      for (final d in detours) {
        detourBases.add(d.tag);
        d.map['tag'] = ctx.allocateTag(TagResolver.displayTag(tagPrefix, d.tag));
        // Фича 478 — хоп цепочки ведёт к исходному узлу (PARSING_PRINCIPLES §9.3).
        ctx.noteEmittedAlias(d.map['tag'] as String, server);
        // Задача 794 — звено → его тег (каталог состояния Tailscale, §445).
        if (chainHop != null) {
          ctx.noteEmittedHop(chainHop, d.map['tag'] as String);
          chainHop = chainHop.chained;
        }
      }
      final mainBase = main.tag;
      main.map['tag'] =
          ctx.allocateTag(TagResolver.displayTag(tagPrefix, mainBase));
      // §578 — тот же финальный тег нужен узлам пресетов с обходом.
      ctx.noteEmitted(server, main.map['tag'] as String);
      // §439 — адрес узла, затем звеньев его родной цепочки (сырой тег узла
      // сильнее тёзки-звена).
      noteAddress(server, mainBase, main.tag);
      // Фича 033 — узел в порядке контейнера: раскрытие члена группы «вся
      // папка / вся подписка» (групп и звеньев цепочек здесь нет).
      if (this is! UserServer) targets?.noteContainerNode(id, main.tag);
      // §636 — уровни TLS узла и его родной цепочки по итоговым тегам.
      final tlsLayers = TlsLayers(
        node: this is UserServer
            ? tls
            : (memberTls != null && i < memberTls.length
                ? memberTls[i]
                : TlsPolicy.none),
        source: sourceTls,
      );
      if (!tlsLayers.isEmpty) {
        ctx.noteTls(main.tag, tlsLayers);
        for (final d in detours) {
          ctx.noteTls(d.tag, tlsLayers);
        }
      }
      for (var k = 0; k < detours.length; k++) {
        if (this is UserServer) {
          targets?.noteRootNode(detours[k].tag);
        } else {
          targets?.noteMember(id, detourBases[k].trim(), detours[k].tag);
        }
      }

      applyWarpProfile(
          main.map,
          server,
          switch (this) {
            final UserServer u => u.warpProfile,
            _ => memberProfiles != null && i < memberProfiles.length
                ? memberProfiles[i]
                : null,
          },
          coreVersion: ctx.coreVersion);

      // Помощник WARP. Его тег, как и detour, пишет второй проход; узел, с
      // которым он несовместим, там же и выпадает.
      final helper = memberHelpers != null
          ? (i < memberHelpers.length ? memberHelpers[i] : NodeLink.none)
          : switch (this) {
              final UserServer u => u.handshakeDetour,
              _ => NodeLink.none,
            };
      final handshake = _handshakeOf(
        server,
        main,
        helper,
        entries: [...raw.all],
        sourceId: id,
        coreVersion: ctx.coreVersion,
        shared: this is UserServer && nodes.any(takesHandshakeDetour),
        hasDetour: (policy.useDetourServers &&
                (link.isNotEmpty || detours.isNotEmpty)) ||
            replaceMode,
      );
      if (handshake != null) ctx.deferDetour(handshake);

      // Применить detour policy. Ссылка разрешается вторым проходом сборки:
      // финальный тег цели известен только когда собраны все источники.
      void defer(SingboxEntry holder) {
        // Узел с помощником и detour выпадает: вторая ссылка ему не нужна.
        if (handshake != null) return;
        ctx.deferDetour(DeferredDetour(
          holder: holder,
          link: link,
          carrier: main,
          entries: [...raw.all],
          node: server,
        ));
      }

      // Ключ `detour` держателя не снимается до второго прохода: разрешённая
      // ссылка пишется на то же место в map (порядок ключей конфига прежний),
      // а не разрешённая роняет узел целиком.
      if (replaceMode) {
        // REPLACE — цепочка дропнута (skipDetour=true), main → override.
        defer(main);
      } else if (!policy.useDetourServers) {
        main.map.remove('detour');
      } else if (link.isNotEmpty) {
        // §073 APPEND — нативная цепочка сохранена, override хвостом.
        if (detours.isEmpty) {
          // Цепочки нет в raw config → 1-hop (как replace).
          defer(main);
        } else {
          // node → detours.first → ... → detours.last → overrideDetour
          main.map['detour'] = detours.first.tag;
          defer(detours.last);
        }
      } else if (detours.isNotEmpty) {
        main.map['detour'] = detours.first.tag;
      }

      // Регистрация: outbounds/endpoints через sealed-switch внутри ctx.
      for (final e in raw.all) {
        ctx.addEntry(e);
      }

      // Preset-группы:
      //   - main без `⚙` префикса (обычный endpoint) — всегда в selector и auto;
      //   - main с `⚙` (detour-маркер из парсинга подписки / `TagResolver`;
      //     §094 убрал ручной node_settings toggle) — регистрируется по
      //     per-server политике, как обычные chained-detours. Default обе OFF →
      //     main-as-detour скрыт в selector и ✨auto, доступен только как звено.
      //   - chained-detours (raw.detours) — как раньше, по той же политике.
      //   - §239 — член-цель ИНТРА-detour другого члена = звено цепочки папки:
      //     регистрируется по тем же register-тогглам (симметрия с ⚙ подписки).
      final isMainAsDetour = main.tag.startsWith(kDetourTagPrefix) ||
          (plan?.isChainLink(i) ?? false);
      // §435 / контракт 1.1.63 — узел, который реестр не считает выходом
      // (`exit_capable_when` тела: у Tailscale — без `exit_node`), в пул
      // Направлений не идёт ни при какой политике. В `endpoints[]` он
      // эмитирован (`addEntry` выше) — законная цель `detour`, `outbound`
      // правила узла и позиции цепочки.
      final admit = poolAdmission(
        tailnetOnly: !exitCapableByRegistry(main.map),
        detourLink: isMainAsDetour,
        policy: detourPolicy,
      );
      if (admit.selector) toSelector(i, main);
      if (admit.auto) toAuto(i, main);
      // §322 — итоговый тег нужен второму проходу: пул автовыбора ссылается
      // на членов уже ПОСЛЕ префикса и уникализации. §675 — в пул идёт тот,
      // кого гейты пускают в селекторы Направлений: Tailscale без exit node
      // и звено цепочки при выключенной «Register detour servers» — нет.
      if (admit.selector) resolvedTags[server] = main.tag;
      final hop = poolAdmission(
          tailnetOnly: false, detourLink: true, policy: detourPolicy);
      for (final d in detours) {
        if (hop.selector) toSelector(i, d);
        if (hop.auto) toAuto(i, d);
      }
    }

    // §322 — второй проход: узлы автовыбора. Их состав — теги членов ЭТОГО же
    // контейнера, известные только теперь.
    //
    // §439 — явный член — ссылка `{folder_id, tag}` на СЫРОЙ тег: у папки это
    // тег члена, у подписки и сервера — тег, уникализированный в источнике
    // (группы из тела адресуют членов им).
    final rawTags = this is FolderServers ||
            !autoSelects.any((a) => a.$1.membership is ExplicitMembers)
        ? null
        : sourceNodeRawTags(nodes);
    for (final (spec, index) in autoSelects) {
      final shown = TagResolver.displayTag(tagPrefix, spec.tag);
      final members = resolveAutoSelectMembers(
        spec,
        resolvedTags,
        containerId: id,
        rawTags: rawTags,
        groupTag: shown,
        warn: ctx.warn,
      );
      // Пустой urltest роняет старт ядра (validator.dart) — достижимо, если
      // все члены выключены (§283) или подписка обновилась и пул опустел.
      // Не эмитим вовсе: безопаснее, чем пустая группа. §675 — о снятии
      // говорит отчёт при любом режиме: явный состав, не давший ни одного
      // члена (NODE_LINK §5.1), и правило / «все», ничего не поймавшие
      // (пустая папка, все члены выключены, нет совпадений).
      if (members.isEmpty) {
        ctx.warn(spec.membership is ExplicitMembers
            ? 'Auto node "$shown" was skipped: none of its members '
                'resolved, an empty group would stop the VPN core'
            : 'Auto node "$shown" was skipped: it has no members, an empty '
                'group would stop the VPN core');
        continue;
      }
      // §675 — у свёртки Auto ручного селектора нет, а провайдерская группа
      // идёт только в него (§74 п.3): узел собран, но ни в одну группу не
      // входит. Поведение свёртки прежнее, о недостижимости говорит отчёт.
      if (fold != null && !fold.hasSelector) {
        ctx.warn('Auto node "$shown" is unreachable: its source is replaced '
            'with an Auto group, which does not include auto nodes');
      }

      // §565 — тело разбора + параметры замера, которых источник не объявил.
      final entry = spec.coreEntry(spec.emit(ctx.vars));
      // passive_check снят в §611 (ядро lx.12 удалило ключ), замена — режим
      // failover (§612).
      entry.map['tag'] =
          ctx.allocateTag(TagResolver.displayTag(tagPrefix, spec.tag));
      noteAddress(spec, spec.tag, entry.tag, group: true);
      // §675 — итоговый тег группы для экрана (значки пула по точному тегу).
      ctx.noteGroupEmitted(spec, entry.tag);
      entry.map['outbounds'] = members;
      // §565 — `default` ручного рода: сырой тег члена → итоговый. Член не
      // разрешился — поле снимается, ядро берёт первого живого члена.
      // §612 (контракт 1.1.112) — о снятии говорит код
      // `group_default_dropped`, один на группу; выпавшего члена явного
      // состава отчёт называет ещё и своим `group_member_dropped`.
      if (spec.isManual) {
        entry.map.remove('default');
        final def = resolveAutoSelectDefault(
          spec,
          resolvedTags,
          containerId: id,
          rawTags: rawTags,
          members: members,
        );
        if (def != null) {
          entry.map['default'] = def;
        } else if (spec.manualDefault.isNotEmpty) {
          ctx.code(groupDefaultDropped(entry.tag, spec.manualDefault));
        }
      }
      ctx.addEntry(entry);
      // Фича 565 фаза B (§74 п.3) — у свёртки провайдерская группа — член
      // ручного селектора, не автовыбора.
      toSelector(index, entry);
      // В ✨auto НЕ добавляем, и в urltest-двойник Направления группа тоже не
      // попадёт — билдер отсекает её по `type: urltest` (build_config).
    }

    if (fold != null) {
      // Стабильная сортировка по позиции узла в модели: порядок членов —
      // порядок источника (§74 п.3).
      int byIndex((int, SingboxEntry) a, (int, SingboxEntry) b) =>
          a.$1.compareTo(b.$1);
      mergeSort(foldSelector, compare: byIndex);
      mergeSort(foldAuto, compare: byIndex);
      final plan = ReplacePlan(
        replace: fold,
        source: name.isNotEmpty ? name : fold.tag,
      );
      plan.selectorMembers.addAll([for (final (_, e) in foldSelector) e]);
      plan.autoMembers.addAll([for (final (_, e) in foldAuto) e]);
      ctx.addReplacePlan(plan);
    }
  }
}

/// Отложенная ссылка на помощника [helper] узла [server] с записью [main];
/// `null` — помощника нет. Ключ в исходнике узла или звена его цепочки без
/// ссылки в записи — чужой тег: узел выпадает, а не выходит со своей страной.
DeferredDetour? _handshakeOf(
  NodeSpec server,
  SingboxEntry main,
  NodeLink helper, {
  required List<SingboxEntry> entries,
  required String sourceId,
  required String coreVersion,
  required bool hasDetour,
  required bool shared,
}) {
  // Помощник у узла другого протокола: ключ ему не вписать, а настройка есть —
  // узел выпадает. Сервер из нескольких узлов судит по каждому WARP ([shared]).
  unfoldHandshake(main.map);
  final own =
      helper.isNotEmpty && (takesHandshakeDetour(server) || !shared);
  String? foreign = own ? null : sourceHandshakeDetourOf(server);
  // Звенья родной цепочки, снятые политикой, в конфиг не идут.
  var hop = entries.length > 1 ? server.chained : null;
  while (foreign == null && hop != null) {
    foreign = sourceHandshakeDetourOf(hop);
    hop = hop.chained;
  }
  if (!own && foreign == null) return null;
  main.map.remove(kHandshakeDetourKey);
  return DeferredDetour(
    holder: main,
    link: foreign == null ? helper : NodeLink(tag: foreign),
    carrier: main,
    entries: entries,
    node: server,
    handshake: true,
    sourceId: sourceId,
    refusal: foreign != null
        ? (
            code: kHandshakeDetourUnavailableCode,
            reason: 'the key in the server JSON is not used, the helper is '
                'chosen in the server settings',
          )
        : handshakeRefusal(main.map,
            hasDetour: hasDetour, coreVersion: coreVersion),
  );
}

/// §670 — допуск узла источника в пулы по политике detour. Одна функция на
/// все пулы: селекторы Направлений, `<tag>-auto` и (§675) пул auto-узла
/// источника.
///
/// - [tailnetOnly] — реестр не считает узел выходом (§435, Tailscale без
///   `exit_node`): ни в один пул.
/// - Не звено ([detourLink] false) — в оба.
/// - Звено цепочки (`⚙`, хоп родной цепочки, `isChainLink` папки):
///   `selector` — по «Register detour servers»; `auto` — по «Register detour
///   in auto group». В `<tag>-auto` Направлений запись идёт только вместе с
///   `selector` (сверка в `buildConfig`); свёртка §565 читает `auto` как есть.
({bool selector, bool auto}) poolAdmission({
  required bool tailnetOnly,
  required bool detourLink,
  required DetourPolicy policy,
}) {
  if (tailnetOnly) return (selector: false, auto: false);
  if (!detourLink) return (selector: true, auto: true);
  return (
    selector: policy.registerDetourServers,
    auto: policy.registerDetourInAuto,
  );
}

/// §670 — есть ли у папки звенья, которые регистрируют галки «Register
/// detour …»: член с родной цепочкой, член с `⚙`-тегом или член-цель
/// личного detour другого члена ЭТОЙ папки ([FolderDetourPlan.isChainLink]).
/// Личный detour на узел вне папки звена в папке не даёт.
bool folderHasDetourLinks(FolderServers folder) {
  for (final n in folder.nodes) {
    if (n is AutoSelectSpec) continue;
    if (n.chained != null || n.tag.startsWith(kDetourTagPrefix)) return true;
  }
  return FolderDetourPlan(folder).hasChainLinks;
}

/// §322 §3.3 — состав пула по режиму членства.
///
/// [resolved] — узлы контейнера с их ИТОГОВЫМИ тегами (после префикса и
/// `allocateTag`). Выключенных (§283) здесь уже нет: их отфильтровал билдер.
///
/// §439 — явный член — [NodeLink] на сырой тег члена контейнера [containerId]
/// (пустой `folderId` — свой контейнер, NODE_LINK §5.1 № 8). Сырой тег узла —
/// [rawTags] (уникализированный в источнике, `sourceNodeRawTags`), без карты
/// — `NodeSpec.tag` (член папки); у тёзок побеждает первый. Член, который не
/// разрешился, отсекается записью отчёта сборки в [warn] — код реестра
/// `group_member_dropped {tag, member}` (контракт 1.1.67), одна на члена.
/// [groupTag] — показанный тег группы (пусто — `spec.tag`).
List<String> resolveAutoSelectMembers(
  AutoSelectSpec spec,
  Map<NodeSpec, String> resolved, {
  String containerId = '',
  Map<NodeSpec, String>? rawTags,
  String groupTag = '',
  void Function(String line)? warn,
}) {
  final group = groupTag.isEmpty ? spec.tag : groupTag;
  final out = <String>[];
  switch (spec.membership) {
    case ExplicitMembers(:final members):
      // Порядок задаёт СПИСОК, а не обход контейнера: пользователь его
      // осмысленно упорядочил (или он приехал из selector).
      final byRaw = <String, String>{};
      for (final e in resolved.entries) {
        final raw = rawTags == null ? e.key.tag : rawTags[e.key];
        if (raw != null && raw.isNotEmpty) byRaw.putIfAbsent(raw, () => e.value);
      }
      for (final link in members) {
        if (!link.isRoot && link.folderId != containerId) {
          // Группа не выходит за свой контейнер (§322 §2).
          warn?.call(groupMemberDroppedLine(group, link.tag));
          continue;
        }
        final tag = byRaw[link.tag];
        if (tag == null) {
          // Выключен, удалён, исчез из подписки — один исход (NODE_LINK §5.1 № 3).
          warn?.call(groupMemberDroppedLine(group, link.tag));
          continue;
        }
        if (!out.contains(tag)) out.add(tag);
      }
    case RuleMembers(:final include, :final exclude):
      final inc = tryCompileRegex(include);
      final exc = tryCompileRegex(exclude);
      // §321 P6 — синонимы этого узла: теги провайдера, которые он видел в
      // СВОЁМ элементе подписки. Когда они есть, пул ограничен ими: правило
      // из `selector` написано в границах одного конфига, и матчить им по
      // всему контейнеру нельзя (тег `proxy` есть у 31 элемента Liberty).
      final scoped = spec.tagSynonyms.isNotEmpty;
      final ownKeys = spec.tagSynonyms.values.toSet();
      for (final e in resolved.entries) {
        final key = nodeIdentityKey(e.key);
        if (scoped && !ownKeys.contains(key)) continue;
        // Имена для матчинга. Пул из `selector` (scoped): только теги
        // провайдера записей своего элемента — Xray матчит `tag` префиксом, а
        // наши подписи (`remarks tag`) селектор не называет (контракт 1.1.107,
        // PARSING_PRINCIPLES §5): иначе `selector: ["pool"]` забрал бы в пул
        // все серверы элемента «pool». Без синонимов — итоговый и базовый
        // тег (правило написал человек, на наших тегах).
        final providerTags = [
          for (final s in spec.tagSynonyms.entries)
            if (s.value == key && !s.key.startsWith(kXrayUntaggedSynonymMark))
              s.key.split(kXrayUntaggedSynonymMark).first,
        ];
        final names = scoped
            ? providerTags
            : <String>[e.value, e.key.tag, ...providerTags];
        // Контракт 1.1.106 — запись пула без `tag`: `selector` её не
        // называет, но она член пула своего элемента (как в теле разбора).
        final untagged = scoped &&
            spec.tagSynonyms.entries.any((s) =>
                s.value == key &&
                s.key.startsWith(kXrayUntaggedSynonymMark));
        if (untagged || ruleAccepts(names, inc, exc)) out.add(e.value);
      }
  }
  return out;
}

/// §565 — итоговый тег члена, которого называет `default` группы ручного
/// рода ([AutoSelectSpec.manualDefault], сырой тег члена контейнера).
/// `null` — поля нет или член не вошёл в собранный состав [members].
String? resolveAutoSelectDefault(
  AutoSelectSpec spec,
  Map<NodeSpec, String> resolved, {
  String containerId = '',
  Map<NodeSpec, String>? rawTags,
  required List<String> members,
}) {
  final want = spec.manualDefault;
  if (want.isEmpty) return null;
  for (final e in resolved.entries) {
    final raw = rawTags == null ? e.key.tag : rawTags[e.key];
    if (raw == want && members.contains(e.value)) return e.value;
  }
  return members.contains(want) ? want : null;
}

/// §612 (контракт 1.1.112) — код записи отчёта сборки: `default`
/// selector-группы не вошёл в её состав и снят, группа стартует с первого
/// члена. Одна запись на группу, адресат — группа (её финальный тег).
const kGroupDefaultDroppedCode = 'group_default_dropped';

/// Запись [kGroupDefaultDroppedCode] группы [tag] с умолчанием [def].
RegistryWarning groupDefaultDropped(String tag, String def) => RegistryWarning(
      code: kGroupDefaultDroppedCode,
      params: {'tag': tag, 'default': def},
      ownerTag: tag,
    );

/// Контракт 1.1.67 (§63) — код записи отчёта сборки о члене Auto-группы,
/// не разрешившемся в узел.
const kGroupMemberDroppedCode = 'group_member_dropped';

/// Строка отчёта сборки `group_member_dropped`: заголовок кода реестра тем
/// же рендером, что у кодов узла ([RegistryWarning.renderEn]), и сам код в
/// скобках — по нему запись ищется в логе.
String groupMemberDroppedLine(String group, String member) {
  final w = RegistryWarning(
    code: kGroupMemberDroppedCode,
    params: {'tag': group, 'member': member},
  );
  return '${w.renderEn()} [$kGroupMemberDroppedCode]';
}

/// §239 — план detour-структуры папки. Считается один раз на build:
///
/// - **Интра-ссылка**: личный detour (или папочный override) — пара с `id`
///   ЭТОЙ папки (D-112). Сама ссылка не переписывается: финальный тег цели
///   подставляет второй проход сборки (`node_link_resolve.dart`).
/// - **Циклы** интра-рёбер для структуры плана рвутся (замыкающее ребро не
///   считается звеном и не даёт exempt-закрытия); сама ссылка остаётся и
///   на втором проходе роняет участников кольца с предупреждением. Основной
///   guard — в контроллере (`setMemberDetour`), здесь страховка от ручного
///   бэкапа.
/// - **Exempt-набор**: если папочный override указывает в СВОЕГО члена X,
///   X и всё достижимое из него по интра-рёбрам ведут себя как policy=Use
///   (личные сохраняются, папочный не применяется) — иначе `…→X→…→X`.
/// - **isChainLink**: член-цель чужого интра-detour (для register-гейта).
class FolderDetourPlan {
  FolderDetourPlan(FolderServers folder) : _personal = folder.nodeDetours {
    final n = folder.nodes.length;
    final raw = containerRawTags(folder);
    final rawIndex = <String, int>{};
    for (var i = 0; i < n; i++) {
      final t = raw[folder.nodes[i]];
      if (t != null) rawIndex.putIfAbsent(t, () => i);
    }
    int? intraIndex(NodeLink l) =>
        l.folderId == folder.id ? rawIndex[l.tag] : null;

    // Интра-рёбра (self-ссылка ребром не считается).
    _edge = List<int?>.filled(n, null);
    for (var i = 0; i < n; i++) {
      final j = intraIndex(_personal[i]);
      if (j != null && j != i) _edge[i] = j;
    }

    // Разрыв циклов (DFS, замыкающее ребро выбрасывается).
    final color = List<int>.filled(n, 0); // 0=нет, 1=в пути, 2=готов
    void dfs(int u) {
      color[u] = 1;
      final v = _edge[u];
      if (v != null) {
        if (color[v] == 1) {
          _edge[u] = null; // цикл — рвём здесь
        } else if (color[v] == 0) {
          dfs(v);
        }
      }
      color[u] = 2;
    }

    for (var i = 0; i < n; i++) {
      if (color[i] == 0) dfs(i);
    }

    _chainLinks = {
      for (final v in _edge) ?v,
    };

    // Папочный override в своего члена → exempt-закрытие.
    final ovIdx = intraIndex(folder.detourPolicy.overrideDetour);
    if (ovIdx != null) {
      final exempt = <int>{};
      int? cur = ovIdx;
      while (cur != null && exempt.add(cur)) {
        cur = _edge[cur];
      }
      _exempt = exempt;
    } else {
      _exempt = const <int>{};
    }
  }

  final List<NodeLink> _personal;
  late final List<int?> _edge;
  late final Set<int> _chainLinks;
  late final Set<int> _exempt;

  /// Член-цель чужого интра-detour → регистрируется как звено (⚙-семантика).
  bool isChainLink(int i) => _chainLinks.contains(i);

  /// §670 — хотя бы один член — звено интра-цепочки.
  bool get hasChainLinks => _chainLinks.isNotEmpty;

  /// Эффективная политика ноды [i] поверх папочной [base] (§237-семантика +
  /// §239 exempt). Личная ссылка всегда идёт в режиме append: режим папки
  /// относится только к папочной.
  DetourPolicy policyFor(int i, DetourPolicy base) {
    final personal = _personal[i];

    if (_exempt.contains(i)) {
      // Инфраструктура папочного override: как Use — личный сохраняется,
      // папочный не применяется (иначе цикл через цель).
      return base.copyWith(
          overrideDetour: personal, chainMode: DetourChainMode.append);
    }

    final folderReplaces =
        base.overrideDetour.isNotEmpty && base.replaceDetourChain;
    if (personal.isNotEmpty && base.useDetourServers && !folderReplaces) {
      return base.copyWith(
          overrideDetour: personal, chainMode: DetourChainMode.append);
    }
    return base;
  }
}
