import '../../builder/handshake_detour.dart'
    show
        handshakeModeOf,
        handshakeWarmupOf,
        kHandshakeModeKey,
        kHandshakeWarmupKey;
import '../../warp/masque_http.dart';
import '../../warp/masque_sni.dart' show isWarpMasque, masqueSniOf;
import '../../warp/warp_profile.dart';
import '../../../controllers/subscription_controller.dart';
import '../../../models/codec/link_group_record.dart'
    show groupMemberToRecord;
import '../../../models/codec/auto_group_record.dart'
    show autoGroupMemberToRecord;
import '../../../models/codec/node_link_record.dart';
import '../../../models/codec/source_record.dart';
import '../../../models/codec/source_replace_record.dart';
import '../../../models/import_rule.dart';
import '../../../models/node_spec.dart';
import '../../../models/node_warning.dart';
import '../../../models/server_list.dart';
import '../../../models/source_chain.dart';
import '../../../models/source_entry.dart';
import '../../../models/tls_policy.dart';
import '../../../models/ui_msg.dart';
import '../../contract/registry_warning.dart';
import '../../node_link_address.dart';
import '../../parser/source_classify.dart';
import '../../url_mask.dart';
import '../../settings_storage.dart';

export '../../url_mask.dart' show maskSubscriptionUrl;

/// §524 — ЗАПИСЬ ОБЩЕГО СПИСКА для `GET /subs`: контейнер, цепочка или
/// нечитаемая запись — в порядке `sources[]`, том же, что видит пользователь.
///
/// До §524 `/subs` отдавал только контейнеры, и смешанный порядок диска этим
/// API нельзя было ни прочитать, ни выразить: цепочки жили в отдельном
/// `/chains`. Теперь список один — `/chains` остался для ПРАВКИ маршрута
/// (позиции, strip, rewrite), а состав и порядок видны здесь.
///
/// Ключ порядка — `source_key` (`id:<uuid>` / `chain:<tag>`): его принимает
/// `POST /subs/reorder`. Цепочка несёт `kind: "SourceChain"` — рядом с
/// `SubscriptionServers`/`UserServer`/`FolderServers`, потому что род записи
/// читается одним полем.
Map<String, Object?> serializeSourceEntry(
  SourceEntry entry, {
  required bool reveal,
  SubscriptionEntry? liveEntry,
}) =>
    switch (entry) {
      ContainerEntry() => {
          'source_key': entry.sourceKey,
          ...serializeSubEntry(liveEntry!, reveal: reveal),
        },
      ChainEntry(:final chain) => _serializeChainAsSource(entry, chain),
      // Фича 033 — группа из ссылок: состав и порядок списка, члены — счётом.
      GroupEntry(:final group) => {
          'source_key': entry.sourceKey,
          'id': group.tag,
          'kind': 'LinkGroup',
          'title': group.tag,
          'enabled': group.enabled,
          'nodes_count': group.members.length,
          // Задача 782 W2 — режим и состав ссылками в форме хранения
          // (`{type, folder_id?, tag?}`), в порядке списка.
          'mode': group.params.mode.wire,
          'members': [for (final m in group.members) groupMemberToRecord(m)],
        },
      OpaqueEntry() => {
          'source_key': entry.sourceKey,
          'kind': 'Unreadable',
          // §141 P1.8c — запись, которую кодек не читает: показываем только
          // то, что есть. Её `kind` с диска — единственная зацепка.
          'record_kind': entry.kind,
          'enabled': false,
        },
    };

/// Цепочка как запись общего списка. Маршрут (позиции, strip, rewrite) здесь
/// НЕ разворачивается — это `/chains/{tag}`; `/subs` отвечает за состав и
/// порядок списка.
Map<String, Object?> _serializeChainAsSource(
        ChainEntry entry, SourceChain chain) =>
    {
      'source_key': entry.sourceKey,
      'id': chain.tag, // у цепочки идентичность — тег (§509)
      'kind': 'SourceChain',
      'title': chain.tag, // §594 — у цепочки одно имя
      'enabled': chain.enabled,
      // §520 — счётчик узлов записи: у цепочки это её позиции.
      'nodes_count': chain.hops.length,
      'hops_count': chain.hops.length,
    };

/// Подписка обрезана бюджетом узлов: сколько серверов в ней на самом деле и
/// почему взяты не все. Взяты все — пусто.
Map<String, Object?> nodeCutFields(SubscriptionEntry e) {
  final cut = e.budgetCut;
  if (cut == null) return const {};
  return {
    'nodes_total': cut.total,
    'nodes_cut': 'only ${cut.kept} of ${cut.total} servers are taken: the app '
        'holds at most ${SettingsStorage.nodeBudget.value} in all (node '
        'budget). Manual servers and folders come first, enabled subscriptions '
        'share the rest. The limit: PUT /settings/node_budget {"value": N}; '
        'above ${SettingsStorage.nodeBudgetDefault} the app may freeze',
  };
}

/// Почему последнее обновление подписки не дало серверов; `null` — дало.
/// Адрес остаётся сохранённым и без них.
String? subProblem(SubscriptionEntry e) {
  if (e.list is! SubscriptionServers ||
      e.lastUpdateStatus != UpdateStatus.failed) {
    return null;
  }
  final path = Uri.tryParse(e.url)?.path.toLowerCase() ?? '';
  if (e.nodeCount == 0 && path.endsWith('.srs')) {
    return '0 nodes: this address is a rule set (.srs), not a subscription. '
        'It belongs in a rule: POST /rules with "srs_url"';
  }
  final status = e.status?.renderEn() ?? '';
  if (status.isEmpty) return 'the last update failed';
  final why = switch (e.status) {
    SubStatusUpdateFailed(:final reason?) => ': ${reason.renderEn()}',
    _ => '',
  };
  // В тексте ошибки сети бывает адрес подписки целиком.
  return '$status$why'.replaceAllMapped(
      RegExp(r'https?://[^\s,]+'), (m) => shownSubscriptionUrl(m[0]!));
}

/// Одна запись подписки / пользовательского сервера для `/state/subs`.
Map<String, Object?> serializeSubEntry(
  SubscriptionEntry e, {
  required bool reveal,
}) {
  final list = e.list;
  final rawUrl = e.url;
  return {
    'id': e.id,
    'kind': switch (list) {
      SubscriptionServers() => 'SubscriptionServers',
      UserServer() => 'UserServer',
      FolderServers() => 'FolderServers', // §234
    },
    'url': reveal ? rawUrl : shownSubscriptionUrl(rawUrl),
    'title': e.name,
    // Своего имени у подписки нет — под каким человек видит её в списке.
    if (list is SubscriptionServers && e.name.isEmpty)
      'shown_as': e.displayName,
    'enabled': e.enabled,
    'tag_prefix': e.tagPrefix,
    'nodes_count': e.nodeCount,
    ...nodeCutFields(e),
    'last_update_at': e.lastUpdated?.toUtc().toIso8601String(),
    'last_update_status': e.lastUpdateStatus.name,
    'problem': ?subProblem(e),
    'consecutive_fails': e.consecutiveFails,
    'update_interval_hours': e.updateIntervalHours,
    // Full detour policy (task 006 — per-server detour toggles).
    // `override_detour` оставлен top-level для backward-compat клиентов,
    // дополнительно группируем в nested object для полного view'а.
    // §439 (D-112) — ссылка на узел `{folder_id?, tag}`, нет — null.
    'override_detour': nodeLinkToRecordOrNull(e.overrideDetour),
    if (e.list case final UserServer u) ...{
      'handshake_detour': nodeLinkToRecordOrNull(u.handshakeDetour),
      ..._warp(u.nodes.firstOrNull, u.warpProfile),
    },
    'detour_policy': {
      'register_detour_servers': e.registerDetourServers,
      'register_detour_in_auto': e.registerDetourInAuto,
      'use_detour_servers': e.useDetourServers,
      'replace_detour_chain': e.detourPolicy.replaceDetourChain,
      'detour_only_missing': e.detourPolicy.detourOnlyMissing,
      'override_detour': nodeLinkToRecordOrNull(e.overrideDetour),
    },
    // §346 — настройки, живущие только у SubscriptionServers. У UserServer /
    // FolderServers полей нет (их никто не фетчит) — ключи не кладём вовсе,
    // чтобы `null` не читался как «Default identity» у записи, где режима нет.
    // §578/§656 — поля записи узла, read-only (контракт 1.1.126:
    // `skip_presets` → `skip_tailscale_presets`).
    if (list is UserServer) ...{
      'skip_tailscale_presets': list.skipTailscalePresets,
      'allow_local': list.allowLocal,
      'allow_lan': list.allowLan,
      'allow_gateway': list.allowGateway,
      'own_routes': list.ownRoutes,
      if (list.nodes.any((n) => n is TailscaleSpec))
        kDirectViaDetourKey: list.directViaDetour,
    },
    // §636 — TLS-политика: у подписки и папки — уровень источника, у
    // одиночного сервера — узловой.
    'tls': serializeTlsPolicy(list.tls),
    // Серверы папки или подписки одной группой; `null` — по отдельности.
    if (list is! UserServer)
      'replace': list.replace == null
          ? null
          : sourceReplaceToRecord(list.replace!),
    // Фича 478 — `raw` одиночного узла под `reveal=true`. Раньше сырое тело
    // отдавал только член папки (`serializeFolderMember`), и проверить, что
    // именно лежит у одиночной записи, снаружи было нечем — при разборе
    // ссылки это ровно то, что нужно сличить. Несёт credentials, поэтому
    // симметрично папке: только под `reveal` (скраббер `/state/storage`).
    if (list is UserServer && reveal) 'raw': list.rawBody,
    if (list is SubscriptionServers) ...{
      'on_update_action': list.onUpdateAction.name, // §323
      // §289 — null = режим Default (глобальная идентичность §118).
      // hwid не маскируем под reveal: это идентификатор устройства, а не
      // секрет провайдера (симметрия со скраббером /state/storage).
      'identity': list.identity?.toJson(),
      'import_rules_enabled': list.importRulesEnabled, // §302
      // Сам список — под-ресурс /subs/{id}/rules: у подписки правил может быть
      // много, а это общий листинг.
      'import_rules_count': list.importRules.length,
      // §648 — описание подписки из заголовка `announce`; нет — пустая строка.
      'announce': e.announce,
    },
  };
}

/// Фича 478 — предупреждения разбора одного узла для `?warnings=true`.
///
/// Почему это API, а не экран: предупреждения вычисляются при разборе и на
/// узле не хранятся, а экран показывает уже отрендеренную строку по активной
/// локали. Проверять же надо резолв КОДА и подстановки — поэтому здесь и код,
/// и severity, и оба текста реестра пиненным английским: ответ не должен
/// зависеть от языка устройства.
///
/// `path`/`value` есть у кодов реестра ([RegistryWarning]); у классов, чей
/// текст живёт в приложении, их нет — там `null`, а `text_en` даёт [renderEn].
/// Общий интерфейс — [NodeWarning], поэтому перевод классов на
/// `RegistryWarning` форму ответа не двигает: у переведённого кода просто
/// появляются `path`/`value`.
/// §500 — причина отбраковки одиночного ввода (`addFromInput`).
Map<String, Object?> serializeParseDrop(RegistryWarning w) {
  final code = w.code;
  final value = maskRegistrySecretValue(w.path, w.value);
  return {
    'code': code,
    'path': w.path,
    'value': value,
    'title_en': registryTitle(code, RegistryLang.en,
        path: w.path, value: value, params: w.params),
  };
}

Map<String, Object?> serializeNodeWarning(NodeWarning w) {
  final reg = w is RegistryWarning ? w : null;
  final code = reg?.code;
  return {
    'code': code,
    'severity': w.severity.name,
    'path': reg?.path,
    'value': reg?.value,
    if (reg != null && reg.params.isNotEmpty) 'params': {...reg.params},
    // §577 — правка по правилу реестра применена к телу; `false` — тело
    // авторское, правило мягкое, тело не изменено.
    'applied': w.applied,
    // Заголовок есть только у кодов реестра — у классов приложения его нет,
    // и выдумывать его из текста нельзя.
    //
    // Д-2 (эмулятор 19.09.2026) — `path`/`value` передаются НАРАВНЕ с
    // `params`: реестр объявил их неявными (`text_params_implicit`), и
    // заголовки их зовут (`awg_header_invalid` → «magic header {path} not
    // applied»). Без них в ответ уезжал незаполненный плейсхолдер.
    'title_en': code == null
        ? null
        : registryTitle(code, RegistryLang.en,
            path: reg!.path, value: reg.value, params: reg.params),
    // Текст — всегда: у кода реестра из реестра, у класса приложения его
    // собственный пиненный английский.
    'text_en': w.renderEn(),
  };
}

/// §494 — `origin_kind` / `source_kind` записи для `?warnings=true`.
Map<String, String> entrySourceKinds(SubscriptionEntry e) {
  final raw = entryRawText(e);
  if (raw.isEmpty) {
    return const {'origin_kind': '', 'source_kind': ''};
  }
  // §722 — у своей записи и члена папки вид хранится (`origin.kind`); у
  // подписки он информативен и определяется движком по тексту.
  final list = e.list;
  final kind = switch (list) {
    UserServer() => list.dialect,
    FolderServers() => list.memberDialects.isNotEmpty
        ? list.memberDialects.first
        : sourceDialectOf(raw),
    SubscriptionServers() => sourceDialectOf(raw),
  };
  return {
    'origin_kind': kind.code,
    'source_kind': sourceKindOf(raw),
  };
}

/// Текст источника записи для классификации вида (§455/§480).
String entryRawText(SubscriptionEntry e) {
  final list = e.list;
  return switch (list) {
    UserServer() => list.rawBody,
    SubscriptionServers() => list.url.isNotEmpty
        ? list.url
        : (list.nodes.isNotEmpty ? list.nodes.first.rawSource : ''),
    FolderServers() =>
        list.memberRaws.isNotEmpty ? list.memberRaws.first : '',
  };
}

/// Фича 478 / §494 — предупреждения по узлам записи: `tag` → список.
/// Все узлы присутствуют; у узла без предупреждений — пустой список.
///
/// §520 — ключ это СЫРОЙ ТЕГ УЗЛА В КОНТЕЙНЕРЕ ([containerRawTags],
/// NODE_LINK §2.2), а не `NodeSpec.tag`. Провайдер вправе звать узлы
/// одинаково (§310 — все `proxy`; дубль `vpn://`↔`amneziawg://` под одним
/// именем), и на сыром `n.tag` карта схлопывалась last-write-wins: у 12
/// узлов-тёзок ответ отдавал 8 записей, предупреждения ранних дублей молча
/// пропадали, а `nodes_count` при этом оставался верен — счётчик расходился
/// со списком, хотя комментарий обещал «все узлы присутствуют».
///
/// Источник истины выбран [containerRawTags], а не уникализатор сборки
/// (`build_config.dart` `allocateTag`, суффиксы `-1`/`-2`): адрес сборки
/// живёт только внутри конфига, знает про `tag_prefix` и меняется от состава
/// остальных источников, тогда как `containerRawTags` — тот же модуль
/// адресов, которым уже ключуются `nodeWarnings` в хранении
/// (`sourceNodeIdentities`), экран деталей записи, probe и ссылки
/// `{folder_id?, tag}`. Значит ключ этого ответа совпадает с тем, чем узел
/// адресуют `nodes[]`, `/nodes/link?tag=` и `switch-node`, а не расходится
/// с ними на суффиксе.
///
/// Форма ответа не двигается: тот же JSON-объект «тег → список». У записи
/// без тёзок каждый ключ дословно равен прежнему `n.tag`; различаются только
/// тёзки — ровно как в списке узлов (`X`, `X #2`, `X #3`).
///
/// Безымянный узел адреса не имеет ([containerRawTags] его не отдаёт) — под
/// пустой ключ такие узлы схлопнулись бы обратно, поэтому им выдаётся
/// позиционный ключ `#<index>`: узел в ответе присутствует, но ключ не
/// притворяется адресом, по которому его можно позвать.
///
/// Состав узлов оставлен прежним — `e.list.nodes`, тот же список, что считает
/// `nodes_count`. Брать здесь [containerNodes] нельзя: у папки он включает
/// выключенных членов, которых `nodes` (фильтр `enabled && parsed`) не видит,
/// и ответ стал бы шире счётчика — ровно та расходимость, которую §520
/// закрывает. Карта адресов ключуется по ссылке узла, поэтому шире своего
/// входа она безвредна.
Map<String, Object?> serializeEntryWarnings(SubscriptionEntry e) {
  final rawTags = containerRawTags(e.list);
  final byTag = <String, Object?>{};
  final nodes = e.list.nodes;
  for (var i = 0; i < nodes.length; i++) {
    final n = nodes[i];
    // У подписки [containerRawTags] уникализирует сам, и этот виток не
    // срабатывает. У ПАПКИ адрес члена — тег как есть, и тёзкам его делить
    // норма (NODE_LINK §2.2, у ссылки побеждает первый), так что ключ пришлось
    // бы схлопнуть — а это та же потеря. Суффикс ставим ТОЛЬКО на фактической
    // коллизии, и это ИНДЕКС УЗЛА в списке (`X#3`), а не порядковый номер
    // тёзки: индекс адресует член папки в `/folders/*` (`serializeFolderMember`
    // отдаёт его полем `index`), поэтому по такому ключу узел ещё и находится.
    // Разделитель `#` тот же, что у безымянного, и в уникализации источника
    // (`-2`/`-3`) не встречается — ключ-адрес от ключа-заплатки отличим.
    final key = rawTags[n] ?? '#$i';
    byTag[byTag.containsKey(key) ? '$key#$i' : key] = [
      for (final w in n.warnings) serializeNodeWarning(w),
    ];
  }
  return byTag;
}

/// §346 — одно import-правило (§302) для `/subs/{id}/rules`. Shape — канонный
/// `ImportRule.toJson()` (через него же едут storage и backup), плюс два
/// вычисляемых поля для клиента:
///
/// - `index` — позиционный адрес для write'ов (у ImportRule нет id, как у
///   членов папки в §238); после DELETE/reorder съезжает.
/// - `usable` — правило пройдёт применение (§302 `isUsable`). `false` — не
///   ошибка: недособранное правило легально и в UI-редакторе.
Map<String, Object?> serializeImportRule(ImportRule r, int index) => {
      'index': index,
      'usable': r.isUsable,
      ...r.toJson(),
    };

/// §238 — folder-entry (§234) для `/folders/*`: базовый sub-entry shape +
/// created_at и члены. `raw` члена несёт credentials (URI/ключи, симметрия
/// со скраббером `/state/storage`) — отдаётся только под `reveal=true`.
Map<String, Object?> serializeFolderEntry(
  SubscriptionEntry e, {
  required bool reveal,
}) {
  final folder = e.list as FolderServers;
  return {
    ...serializeSubEntry(e, reveal: reveal),
    'created_at': folder.createdAt.toUtc().toIso8601String(),
    'members_count': folder.members.length,
    'disabled_count': folder.disabledCount,
    'members': [
      for (var i = 0; i < folder.members.length; i++)
        serializeFolderMember(folder.members[i], i,
            folderId: folder.id, reveal: reveal),
    ],
  };
}

/// §238 — член папки. `index` — позиционный адрес для member-write'ов
/// (у FolderMember нет id); `broken` = raw не парсится (§234).
Map<String, Object?> serializeFolderMember(
  FolderMember m,
  int index, {
  required String folderId,
  required bool reveal,
}) =>
    {
      'index': index,
      'enabled': m.enabled,
      // §237 — личный detour; §439 — ссылка `{folder_id?, tag}`, нет — null.
      'detour': nodeLinkToRecordOrNull(m.detour),
      'handshake_detour': nodeLinkToRecordOrNull(m.handshakeDetour),
      ..._warp(m.node, m.warpProfile),
      'tag': m.node?.tag,
      'protocol': m.node?.protocol,
      'broken': m.node == null,
      // Узел автовыбора: состав и параметры, форма записи.
      if (m.node case final AutoSelectSpec g)
        'group': autoGroupMemberToRecord(m, g, folderId)['group'],
      if (reveal) 'raw': m.raw,
      // §578/§656 — поля записи узла, read-only.
      'skip_tailscale_presets': m.skipTailscalePresets,
      'allow_local': m.allowLocal,
      'allow_lan': m.allowLan,
      'allow_gateway': m.allowGateway,
      'own_routes': m.ownRoutes,
      if (m.node is TailscaleSpec) kDirectViaDetourKey: m.directViaDetour,
      'tls': serializeTlsPolicy(m.tls), // §636 — узловая политика члена
    };

/// §636 — TLS-политика: четыре ключа, не заданное — `null`; пустая — `{}`.
Map<String, Object?> serializeTlsPolicy(TlsPolicy p) => p.isEmpty
    ? const {}
    : {
        'fragment': p.fragment,
        'record_fragment': p.recordFragment,
        'fallback_delay': p.fallbackDelay,
        'mixed_case_sni': p.mixedCaseSni,
      };

/// Поля узла WARP, которые ставит `PATCH /nodes/{tag}`: по WireGuard — выбор
/// формата [profile] (`null` — умолчание), по MASQUE — ключи текста.
Map<String, Object?> _warp(NodeSpec? node, bool? profile) => switch (node) {
      null => const {},
      _ when isWarpWireguard(node) => {
          kWarpProfileRecordKey: profile,
          'server': node.server,
          'port': node.port,
        },
      _ when isWarpMasque(node) => {
          kHandshakeWarmupKey: handshakeWarmupOf(node).api,
          kHandshakeModeKey: handshakeModeOf(node).name,
          kMasqueHttpKey: masqueHttpOf(node).name,
          'sni': switch (masqueSniOf(node)) { '' => null, final s => s },
          'server': node.server,
          'port': node.port,
        },
      _ => const {},
    };
