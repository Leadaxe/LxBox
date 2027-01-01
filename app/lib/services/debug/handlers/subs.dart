import 'dart:async';

import '../../../controllers/subscription_controller.dart';
import '../../../models/import_rule.dart';
import '../../../models/node_spec.dart';
import '../../../models/node_warning.dart';
import '../../../models/ui_msg.dart';
import '../../../models/codec/node_link_record.dart';
import '../../../models/codec/source_replace_record.dart';
import '../../../models/direction.dart';
import '../../../models/server_list.dart';
import '../../../models/source_replace.dart';
import '../../../models/source_entry.dart';
import '../../node_hash.dart' show sourceDisableKeys;
import '../../node_link_address.dart';
import '../../parser/source_classify.dart';
import '../../subscription/network_nodes.dart' show nodeOffReason;
import '../../subscription/input_helpers.dart'
    show isSubscriptionUrl, subscriptionUrlOfLink;
import '../../server_names.dart';
import '../../settings_storage.dart';
import '../../tag_resolver.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../serializers/subs.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_auto.dart';
import '_body.dart';
import '_shared.dart';
import 'load_wait.dart';

/// `/subs/*` — CRUD для subscriptions / user servers.
///
/// Не дёргает `SettingsStorage` напрямую — идёт через публичные методы
/// `SubscriptionController`, которые несут дополнительную логику
/// (configDirty флаг, notifyListeners для UI, fetch-state машину).
///
/// Routes:
/// - `GET    /subs`               → list (alias для /state/subs)
/// - `POST   /subs`               → create (body: `{"input":"<url|URI|WG|JSON>"}`)
/// - `POST   /subs/reorder`       → reorder (body: `{"order":[source_key,...]}`,
///   §524 — ключи любого рода: `id:<uuid>` / `chain:<tag>`; голый uuid тоже)
/// - `GET    /subs/{id}`          → single
/// - `PATCH  /subs/{id}`          → update meta (enabled/name/url/identity/...);
///   у одиночного сервера ещё `raw` — текст самого узла (031F)
/// - `DELETE /subs/{id}`          → remove
/// - `POST   /subs/{id}/refresh`  → force refresh (HTTP fetch); `wait` — ответ
///   после загрузки и разбора
///
/// §346 — import-правила подписки (§302) под-ресурсом (список упорядоченный и
/// потенциально длинный — целиком в PATCH его слать нельзя: гонка двух
/// клиентов затирала бы правки, и нет адресации к одному правилу):
/// - `GET    /subs/{id}/rules`          → набор + общий тумблер
/// - `POST   /subs/{id}/rules[?index=N]`→ create (201), по умолчанию в конец
/// - `GET    /subs/{id}/rules/{idx}`    → single
/// - `PATCH  /subs/{id}/rules/{idx}`    → subset полей правила
/// - `DELETE /subs/{id}/rules/{idx}`    → remove
/// - `POST   /subs/{id}/rules/reorder`  → `{"order":[старые индексы]}`
///
/// Все write'ы принимают `?rebuild=true` — авторегенерация конфига после.
/// `?reveal=true` (как в `/state/subs`) — не маскирует subscription URL в
/// ответе. POST `input` и PATCH `url` всегда принимают clear URL.
Future<DebugResponse> subsHandler(DebugRequest req, DebugContext ctx) async {
  final path = req.path;

  if (path == '/subs') {
    return switch (req.method) {
      'GET' => _list(ctx, req),
      'POST' => _create(req, ctx),
      _ => throw BadRequest('method ${req.method} not allowed on /subs'),
    };
  }

  if (path == '/subs/reorder') {
    if (req.method != 'POST') {
      throw BadRequest('reorder requires POST, got ${req.method}');
    }
    return _reorder(req, ctx);
  }

  if (!path.startsWith('/subs/')) throw NotFound('subs path: $path');
  final segs = path.substring('/subs/'.length).split('/');
  final id = segs.first;
  if (id.isEmpty) throw NotFound('subs path: $path');

  // /subs/{id}
  if (segs.length == 1) {
    return switch (req.method) {
      'GET' => _single(id, ctx, req),
      'PATCH' => _update(id, req, ctx),
      'DELETE' => _delete(id, req, ctx),
      _ => throw BadRequest('method ${req.method} not allowed on /subs/{id}'),
    };
  }

  // /subs/{id}/refresh
  if (segs.length == 2 && segs[1] == 'refresh') {
    if (req.method != 'POST') {
      throw BadRequest('refresh requires POST, got ${req.method}');
    }
    return _refresh(id, req, ctx);
  }

  // /subs/{id}/nodes — узлы подписки и их переключатели.
  if (segs.length == 2 && segs[1] == 'nodes') {
    return switch (req.method) {
      'GET' => _nodes(id, ctx),
      'POST' => _setNodes(id, req, ctx),
      _ => throw BadRequest('method ${req.method} not allowed on /subs/{id}/nodes'),
    };
  }

  // §346 — /subs/{id}/rules[...] — import-правила §302.
  if (segs[1] == 'rules') {
    // /subs/{id}/rules
    if (segs.length == 2) {
      return switch (req.method) {
        'GET' => _rulesList(id, req, ctx),
        'POST' => _rulesCreate(id, req, ctx),
        _ => throw BadRequest(
            'method ${req.method} not allowed on /subs/{id}/rules'),
      };
    }
    // /subs/{id}/rules/reorder
    if (segs.length == 3 && segs[2] == 'reorder') {
      if (req.method != 'POST') {
        throw BadRequest('reorder requires POST, got ${req.method}');
      }
      return _rulesReorder(id, req, ctx);
    }
    // /subs/{id}/rules/{idx}
    if (segs.length == 3) {
      final ruleIdx = int.tryParse(segs[2]);
      if (ruleIdx == null) throw NotFound('rule index: ${segs[2]}');
      return switch (req.method) {
        'GET' => _rulesSingle(id, ruleIdx, req, ctx),
        'PATCH' => _rulesUpdate(id, ruleIdx, req, ctx),
        'DELETE' => _rulesDelete(id, ruleIdx, req, ctx),
        _ => throw BadRequest(
            'method ${req.method} not allowed on /subs/{id}/rules/{idx}'),
      };
    }
  }

  throw NotFound('subs path: $path');
}

/// §524 — ВЕСЬ список источников в порядке `sources[]`: подписки, серверы,
/// папки и цепочки одним массивом, как их видит пользователь. До §524 ответ
/// нёс только контейнеры, и смешанный порядок диска этим API нельзя было ни
/// прочитать, ни выразить.
Future<DebugResponse> _list(DebugContext ctx, DebugRequest req) async {
  final sub = ctx.requireSub();
  final reveal = req.qBool('reveal');
  final live = {for (final e in sub.entries) sourceKeyForIdOf(e.id): e};
  final targets = await ruleTargetFacts(sub);
  final out = <Map<String, Object?>>[];
  for (final e in await sub.sourceEntries()) {
    final liveEntry = live[e.sourceKey];
    if (e is ContainerEntry && liveEntry == null) continue;
    out.add({
      ...serializeSourceEntry(e, reveal: reveal, liveEntry: liveEntry),
      if (liveEntry != null) ...targets.ofSource(liveEntry.list),
    });
  }
  return JsonResponse(out);
}

/// Подписка [id] с прочитанными узлами: позиция, запись и имена узлов (§400 —
/// тёзки нумеруются, имя совпадает с отметкой «выключен»).
Future<(int, SubscriptionServers, Map<NodeSpec, String>)> _subscriptionNodes(
    String id, SubscriptionController sub) async {
  final at = sub.entries.indexWhere((e) => e.id == id);
  if (at < 0) throw NotFound('sub: $id');
  final entry = sub.entries[at];
  if (entry.list is! SubscriptionServers) {
    throw const Conflict('not a subscription: a single server is switched by '
        'PATCH /subs/{id} {"enabled"}, a folder member by '
        'PATCH /folders/{id}/members/{idx}');
  }
  await sub.ensureHydrated(entry);
  final idx = sub.entries.indexOf(entry);
  final list = entry.list;
  if (idx < 0 || list is! SubscriptionServers) throw NotFound('sub: $id');
  return (idx, list, sourceDisableKeys(list.nodes));
}

List<Map<String, Object?>> _nodeRows(
        SubscriptionServers list, Map<NodeSpec, String> names) =>
    [
      for (final n in list.nodes)
        if (names[n] case final name?)
          {
            'node': name,
            'protocol': n.protocol,
            'enabled': !list.disabledHashes.containsKey(name),
            if (list.disabledHashes.containsKey(name))
              'off_reason': nodeOffReason(list, n, name),
          },
    ];

Future<DebugResponse> _nodes(String id, DebugContext ctx) async {
  final (_, list, names) = await _subscriptionNodes(id, ctx.requireSub());
  return JsonResponse({'nodes': _nodeRows(list, names)});
}

/// `POST /subs/{id}/nodes {"enabled": bool, "nodes"?: [name…]}` — без `nodes`
/// переключаются все. Имена — как в `GET`; незнакомое имя — 404, ничего не
/// меняется.
Future<DebugResponse> _setNodes(
    String id, DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'enabled', 'nodes'});
  final enabled = fieldBool(body, 'enabled');
  if (enabled == null) throw const BadRequest('field "enabled" required');
  final sub = ctx.requireSub();
  final (idx, list, names) = await _subscriptionNodes(id, sub);
  if (!body.containsKey('nodes')) {
    await sub.setAllSubscriptionNodes(idx, enabled: enabled);
  } else {
    final raw = body['nodes'];
    if (raw is! List || raw.isEmpty || raw.any((n) => n is! String)) {
      throw const BadRequest('nodes: a non-empty list of names');
    }
    final wanted = raw.cast<String>().toSet();
    final unknown = wanted.difference(names.values.toSet());
    if (unknown.isNotEmpty) throw NotFound('nodes: ${unknown.join(', ')}');
    for (final n in list.nodes) {
      final name = names[n];
      if (!wanted.contains(name)) continue;
      // Поштучно: включение снимает вердикт ядра, как переключатель на экране.
      if (list.disabledHashes.containsKey(name) == enabled) {
        await sub.toggleSubscriptionNode(idx, n);
      }
    }
  }
  final now = sub.entries[idx].list as SubscriptionServers;
  return JsonResponse({
    'ok': true,
    'nodes': _nodeRows(now, names),
    ...await maybeRebuild(req, ctx),
  });
}

Future<DebugResponse> _single(String id, DebugContext ctx, DebugRequest req) async {
  final sub = ctx.requireSub();
  final reveal = req.qBool('reveal');
  // Фича 478 — `?warnings=true` добавляет предупреждения разбора по узлам.
  // Отдельным ключом, а не вместо записи: сверять код с телом узла надо в
  // одном ответе. По умолчанию выключено — на 500 узлах это лишний вес.
  final warnings = req.qBool('warnings');
  for (final e in sub.entries) {
    if (e.id == id) {
      return JsonResponse({
        ...serializeSubEntry(e, reveal: reveal),
        ...await sourceTargetFields(sub, e.list),
        if (warnings) ...{
          ...entrySourceKinds(e),
          'warnings': serializeEntryWarnings(e),
        },
      });
    }
  }
  throw NotFound('sub: $id');
}

/// Запас до таймаута запроса Debug API: ответ `POST /subs` уходит раньше.
const _kCreateReplyMargin = Duration(seconds: 5);

Future<DebugResponse> _create(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'input'}, notes: const {
    'url': 'field "url" is not read here; use "input"',
    'raw': 'field "raw" is not read here; use "input"',
    'name': 'field "name" is not read here; rename with PATCH /subs/{id}',
  });
  final input = fieldString(body, 'input') ?? '';
  if (input.trim().isEmpty) {
    throw const BadRequest('field "input" required (url|URI|WG|JSON)');
  }
  final sub = ctx.requireSub();
  // Подписка с тем же адресом уже есть — второй не заводим (повтор запроса
  // после таймаута давал дубль). Как у правил: 409 и id существующей.
  final trimmed = input.trim();
  final url = subscriptionUrlOfLink(trimmed) ?? trimmed;
  if (isSubscriptionUrl(url)) {
    for (final e in sub.entries) {
      final l = e.list;
      if (l is SubscriptionServers && l.url.trim() == url) {
        throw Conflict('subscription with this url already exists: '
            'id ${e.id}; refresh it with POST /subs/${e.id}/refresh');
      }
    }
  }
  final before = sub.entries.map((e) => e.id).toSet();
  // Подписка по URL ждёт первого скачивания. Медленный источник упирался в
  // таймаут запроса (504), хотя запись уже создана. Ждём не дольше бюджета;
  // не уложились — отвечаем 202 с id, скачивание идёт дальше само.
  final adding = sub.addFromInput(input);
  final budget = ctx.config.requestTimeout - _kCreateReplyMargin;
  final done = await Future.any([
    adding.then((_) => true),
    Future<bool>.delayed(budget.isNegative ? Duration.zero : budget, () => false),
  ]);
  if (!done) {
    unawaited(adding);
    final pending = sub.entries.where((e) => !before.contains(e.id)).toList();
    if (pending.length == 1) {
      return JsonResponse({
        'ok': true,
        'action': 'subs-add',
        'id': pending.first.id,
        'kind': 'SubscriptionServers',
        'pending': 'first update is still running; its result: '
            'GET /subs/${pending.first.id} → nodes_count, '
            'last_update_status, problem',
        'tags': const <String>[],
      }, status: 202);
    }
    await adding;
  }
  // Если controller записал lastError — input отвергнут целиком, ничего не добавилось.
  if (sub.lastError != null &&
      sub.entries.map((e) => e.id).toSet().length == before.length) {
    final err = sub.lastError!;
    List<Map<String, Object?>>? dropped;
    if (err is ParseInputRejectedMsg && err.hasDropped) {
      dropped = [
        for (final w in err.dropped)
          if (w is RegistryWarning) serializeParseDrop(w),
      ];
    }
    throw BadRequest('addFromInput rejected: ${err.renderEn()}',
        dropped: dropped);
  }
  // Находим новую запись (или записи — JSON outbounds могут создать несколько).
  final added = sub.entries.where((e) => !before.contains(e.id)).toList();
  final extras = await maybeRebuild(req, ctx);
  if (added.length == 1) {
    return JsonResponse({
      'ok': true,
      'action': 'subs-add',
      'id': added.first.id,
      'kind': added.first.list is SubscriptionServers
          ? 'SubscriptionServers'
          : 'UserServer',
      // §762 — итоговые теги узлов в конфиге (с эмодзи и префиксом): на них
      // ссылаются следующие вызовы скрипта (`/impair/{tag}`, detour).
      'tags': _finalTags(added.first, sub),
      'nodes_count': added.first.nodeCount,
      if (added.first.list is SubscriptionServers) ...{
        'last_update_status': added.first.lastUpdateStatus.name,
        'problem': ?subProblem(added.first),
        ...nodeCutFields(added.first),
      },
      ...removedLinksField(sub),
      ...extras,
    }, status: 201);
  }
  return JsonResponse({
    'ok': true,
    'action': 'subs-add',
    'ids': added.map((e) => e.id).toList(),
    'count': added.length,
    'tags': [for (final e in added) ..._finalTags(e, sub)],
    ...removedLinksField(sub),
    ...extras,
  }, status: 201);
}

/// §762 — теги узлов записи [e] так, как они стоят в конфиге: после сборки —
/// по карте последней сборки (там и разведение дублей), до неё — префикс
/// записи плюс тег узла, как пишет сборка ([TagResolver.displayTag]).
List<String> _finalTags(SubscriptionEntry e, SubscriptionController sub) {
  final emitted = sub.lastEmittedTagMap;
  return [
    for (final n in e.list.nodes)
      emitted.entries
              .where((m) => m.value.id == n.id)
              .map((m) => m.key)
              .firstOrNull ??
          TagResolver.displayTag(e.tagPrefix, n.tag),
  ];
}

/// Поля `PATCH /subs/{id}` любой записи; `raw` у папки и подписки — 409.
const _entryFields = {
  'raw',
  'force',
  'name',
  'enabled',
  'tag_prefix',
  'register_detour_servers',
  'register_detour_in_auto',
  'use_detour_servers',
  'replace_detour_chain',
  'detour_only_missing',
  'override_detour',
  'tls',
};

/// Группа вместо серверов: у папки и подписки.
const _replaceFields = {'replace'};

/// Есть только у подписки: у сервера и папки сеттер их молча пропускает.
const _subscriptionFields = {
  'url',
  'update_interval_hours',
  'on_update_action',
  'import_rules_enabled',
  'identity',
};

/// Вычисляемые поля ответа: после чтения могли измениться.
const _entryComputed = {
  'source_key',
  'nodes_count',
  'nodes_total',
  'nodes_cut',
  'problem',
  'last_update_at',
  'last_update_status',
  'consecutive_fails',
  'announce',
  'import_rules_count',
  'members_count',
  'disabled_count',
  'origin_kind',
  'source_kind',
  'warnings',
  'raw_extras_dropped',
  'lost_detours',
  'rule_target',
  'make_group',
  ...kRebuildReplyFields,
};

/// Тело `PATCH /subs/{id}` записи [entry]. Ответ `GET /subs/{id}` и
/// `GET /folders/{id}` принимается обратно, с `reveal` и без.
Map<String, dynamic> _entryBody(DebugRequest req, SubscriptionEntry entry) {
  final list = entry.list;
  final shown = [
    for (final reveal in const [false, true])
      list is FolderServers
          ? serializeFolderEntry(entry, reveal: reveal)
          : serializeSubEntry(entry, reveal: reveal),
  ];
  final isSubscription = list is SubscriptionServers;
  final body = strictBody(
    req,
    {
      ..._entryFields,
      if (isSubscription) ..._subscriptionFields,
      ...list is UserServer ? kNodeFlagFields.keys : _replaceFields,
    },
    ignored: _entryComputed,
    shown: shown,
    notes: {
      if (!isSubscription)
        for (final k in _subscriptionFields)
          k: 'field "$k" applies only to a subscription; '
              '${entry.id} is a ${list is FolderServers ? 'folder' : 'server'}',
      if (list is UserServer)
        'replace': 'field "replace" applies only to a folder or a '
            'subscription; ${entry.id} is a server',
      if (list is FolderServers)
        for (final k in kNodeFlagFields.keys)
          k: 'field "$k" belongs to a server; for a server of this folder use '
              'PATCH /folders/${entry.id}/members/{idx}',
      'title': 'field "title" is read-only; use "name"',
      'handshake_detour': kHandshakeFieldNote,
      kDirectViaDetourKey: kDirectViaDetourFieldNote,
      'detour_policy': 'field "detour_policy" is read-only; send its fields '
          'at the top level, e.g. "use_detour_servers": true',
      'members': 'field "members" is read-only; use '
          'PATCH /folders/{id}/members/{idx}',
    },
  );
  // Без `reveal` ответ несёт маску адреса: записанная, она стёрла бы его.
  if (isShown(shown, 'url', body['url'])) body.remove('url');
  dropShownRaw(body, shown);
  return body;
}

/// Режим цепочки из флагов тела `replace_detour_chain` /
/// `detour_only_missing`; `null` — ни одного нет. Флаг, которого в теле нет,
/// берётся из [current]; включённый флаг снимает другой, оба сразу — 400.
DetourChainMode? _chainModeField(
    Map<String, dynamic> body, DetourChainMode current) {
  final replace = fieldBool(body, 'replace_detour_chain');
  final onlyMissing = fieldBool(body, 'detour_only_missing');
  if (replace == null && onlyMissing == null) return null;
  if (replace == true && onlyMissing == true) {
    throw const BadRequest('"replace_detour_chain" and "detour_only_missing" '
        'cannot both be true');
  }
  return DetourPolicy.chainModeOf(
    replace: replace ??
        (onlyMissing != true && current == DetourChainMode.replace),
    onlyMissing: onlyMissing ?? current == DetourChainMode.onlyMissing,
  );
}

Future<DebugResponse> _update(
  String id,
  DebugRequest req,
  DebugContext ctx,
) async {
  final sub = ctx.requireSub();
  final idx = sub.entries.indexWhere((e) => e.id == id);
  if (idx < 0) throw NotFound('sub: $id');
  final entry = sub.entries[idx];
  final body = _entryBody(req, entry);
  // 031F — всё тело запроса проверяется до первой записи: негодное поле — 400,
  // и ни одно другое поле не применено.
  final rawField = fieldString(body, 'raw');
  final force = fieldBool(body, 'force') ?? false;
  final name = fieldString(body, 'name');
  final enabled = fieldBool(body, 'enabled');
  final tagPrefix = fieldString(body, 'tag_prefix');
  final interval = fieldInt(body, 'update_interval_hours');
  final regDetourServers = fieldBool(body, 'register_detour_servers');
  final regDetourInAuto = fieldBool(body, 'register_detour_in_auto');
  final rulesEnabled = fieldBool(body, 'import_rules_enabled');
  final newUrl = fieldString(body, 'url');
  final onUpdate = _onUpdateField(body);
  final hasIdentity = body.containsKey('identity');
  final identity = hasIdentity ? _identityField(body['identity']) : null;
  final tls = fieldTlsPatch(body, entry.tls); // §636
  final raw = rawField == null ? null : await _checkRaw(entry, rawField, force: force);
  final flags = entry.list is UserServer
      ? fieldNodeFlags(
          body,
          raw == null
              ? entry.list.nodes.firstOrNull
              : nodeOfRaw(raw.text) ?? entry.list.nodes.firstOrNull)
      : const <NodeRecordFlag, bool>{};
  final hasReplace = body.containsKey('replace');
  final replace = hasReplace ? await _replaceField(body['replace'], entry, sub) : null;
  // 790 — замена снимается, а на группу ведут правила или DNS: нужна цель.
  final ungrouped = hasReplace && replace == null && entry.replace != null
      ? await sub.replaceTagsAt(idx)
      : const <String>[];
  final ungroupTo =
      await deleteTarget(req, ungrouped, nothing: 'nothing changed');
  // Detour через группу перевести не на что: узел пойдёт без него.
  final lostDetours = {
    for (final t in ungrouped)
      ...(await SettingsStorage.linkGroupDeleteImpact(t)).detours,
  }.toList();
  // Главное Направление не должно остаться без серверов: detour-поля тела,
  // наложенные на текущую политику, проверяются до первых записей (409).
  final patchedOverride = fieldNodeLink(body, 'override_detour');
  final patchedUse = fieldBool(body, 'use_detour_servers');
  final patchedChain = _chainModeField(body, entry.detourChainMode);
  if (patchedOverride != null ||
      patchedUse != null ||
      patchedChain != null) {
    final list = entry.list;
    final policy = entry.detourPolicy.copyWith(
      overrideDetour: patchedOverride == null
          ? null
          : list is FolderServers
              ? liftSiblingLink(
                  patchedOverride, list.id, containerRawTagSet(list))
              : patchedOverride,
      useDetourServers: patchedUse,
      chainMode: patchedChain,
    );
    final active = policy.useDetourServers || policy.replaceDetourChain;
    if (active) {
      await refuseDetourLoop(sub, list, list.nodes, policy.overrideDetour);
      final err = await sub.mainDirectionDetourCheck(
          entry.withDetourPolicy(policy), [policy.overrideDetour]);
      if (err != null) throw Conflict(err.renderEn());
    }
  }

  // 031F — тело узла пишется первым, тем же методом, что Save вкладки Source
  // экрана узла: имя, вердикт ядра и ссылки на узел решает контроллер. Явный
  // `enabled` того же запроса применяется после и сильнее.
  if (raw != null) {
    // Индекс мог съехать за время проверок выше.
    final at = sub.entries.indexOf(entry);
    if (at < 0) throw NotFound('sub: $id');
    final err =
        await sub.updateConnectionAt(at, [raw.text], dialect: raw.dialect);
    if (err is ServerNameTaken) {
      throw Conflict('raw rejected: ${err.renderEn()} Free name: '
          '"${err.suggested}"', suggested: err.suggested);
    }
    if (err != null) throw BadRequest('raw rejected: ${err.renderEn()}');
  }

  // Простые setter'ы через SubscriptionEntry — они мутируют wrapped list
  // через copyWith, после всех изменений дёргаем persistSources().
  if (name != null) entry.name = name;
  if (enabled != null) entry.enabled = enabled;
  final prefixBefore = entry.tagPrefix;
  if (tagPrefix != null) entry.tagPrefix = tagPrefix;
  if (interval != null) entry.updateIntervalHours = interval;
  // §439 (D-112) — ссылка `{folder_id?, tag}`; строка читается терпимо:
  // корневой ссылкой, а у папки — парой, если это сырой тег её члена (S1).
  if (patchedOverride != null) {
    final list = entry.list;
    entry.overrideDetour = list is FolderServers
        ? liftSiblingLink(patchedOverride, list.id, containerRawTagSet(list))
        : patchedOverride;
  }
  if (regDetourServers != null) entry.registerDetourServers = regDetourServers;
  if (regDetourInAuto != null) entry.registerDetourInAuto = regDetourInAuto;
  if (patchedUse != null) entry.useDetourServers = patchedUse;
  if (patchedChain != null) entry.detourChainMode = patchedChain;
  // §636 — TLS-политика: частичная правка, `null` поля — «наследовать».
  // Разобрана до первых записей (негодное тело — 400 без побочных правок).
  if (tls != null) entry.tls = tls;

  // §346 — поля SubscriptionServers, ранее недоступные headless-пути (тот же
  // класс дефекта, что §073 выше). У записи другого
  // вида поле отклонено в [_entryBody].

  // §323 — реакция на успешное авто-обновление.
  if (onUpdate != null) entry.onUpdateAction = onUpdate;

  // §302 — общий тумблер набора import-правил (сами правила — /subs/{id}/rules).
  if (rulesEnabled != null) entry.importRulesEnabled = rulesEnabled;

  // §289 — identity: тристейт, поэтому не через field*-хелперы (они не
  // отличают «ключ отсутствует» от «ключ = null»).
  if (hasIdentity) _applyIdentity(entry, identity);

  // URL — только у SubscriptionServers ([_entryBody]).
  if (newUrl != null) {
    final list = entry.list;
    if (list is SubscriptionServers) {
      await sub.replaceList(idx, list.copyWith(url: newUrl));
    }
  }

  // persist изменения setter'ов (replaceList уже persist'ит своё).
  await sub.persistSources();
  // §439 (D-113) — префикс одиночного сервера входит в его корневой адрес.
  if (tagPrefix != null) {
    await sub.relinkServerTagPrefix(entry, prefixBefore);
  }

  if (hasReplace) await sub.setSourceReplace(entry, replace, to: ungroupTo);
  for (final MapEntry(:key, :value) in flags.entries) {
    final err = await sub.setNodeRecordFlag(
        sub.entries.indexOf(entry), null, key, value);
    if (err != null) throw BadRequest('${key.name} rejected: ${err.renderEn()}');
  }

  final reveal = req.qBool('reveal');
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    ...serializeSubEntry(entry, reveal: reveal),
    ...await sourceTargetFields(sub, entry.list),
    if (raw != null && raw.extrasDropped) 'raw_extras_dropped': true,
    if (lostDetours.isNotEmpty) 'lost_detours': lostDetours,
    ...extras,
  });
}

/// `replace` папки или подписки [entry]: `null` — серверы по отдельности,
/// объект — поля поверх нынешней свёртки (у новой `mode` — both, `tag` — имя
/// источника, как в редакторе). Имя, которое носит другая группа, цепочка или
/// Направление, — 409: в конфиге оно было бы у двоих.
Future<SourceReplace?> _replaceField(
    Object? raw, SubscriptionEntry entry, SubscriptionController sub) async {
  if (raw == null) return null;
  if (raw is! Map) {
    throw BadRequest('field "replace" must be object or null, '
        'got ${raw.runtimeType}');
  }
  checkFields(raw, kReplaceRecordKeys, at: 'replace');
  final was = entry.replace;
  final modes = [for (final m in ReplaceMode.values) m.name];
  final mode = raw['mode'] ?? was?.mode.name ?? ReplaceMode.both.name;
  if (!modes.contains(mode)) {
    throw BadRequest('field "replace.mode" must be ${modes.join('|')}, '
        'got $mode');
  }
  final tag = raw.containsKey('tag') ? raw['tag'] : was?.tag ?? entry.displayName;
  if (tag is! String || tag.trim().isEmpty) {
    throw const BadRequest('field "replace.tag" must be a non-empty string: '
        'the name of the group');
  }
  if (mode == ReplaceMode.manual.name && raw['auto'] != null) {
    throw const BadRequest('field "replace.auto" applies only with mode auto '
        'or both');
  }
  final next = sourceReplaceFromRecord({
    'mode': mode,
    'tag': tag,
    if (mode != ReplaceMode.manual.name)
      'auto': strategyPatch(
          raw['auto'] ?? const <String, dynamic>{},
          directionAutoToRecord(
              was?.auto ?? const DirectionAuto(mode: kNewAutoMode)),
          'replace.auto'),
  })!;
  final others = ServerNames.rootNamesOf(
    directions: await SettingsStorage.getDirections(),
    tags: [
      for (final c in await SettingsStorage.getChains()) c.tag,
      for (final g in await SettingsStorage.getLinkGroups()) g.tag,
    ],
    lists: [
      for (final e in sub.entries)
        if (!identical(e, entry)) e.list,
    ],
  );
  final taken = next.names
      .where((n) => !(was?.names.contains(n) ?? false) && others.contains(n));
  if (taken.isNotEmpty) {
    throw Conflict('the name "${taken.first}" is already taken by a Direction, '
        'a chain or another group; send another "replace.tag"');
  }
  return next;
}

/// 031F — `raw` правит только одиночный сервер; папка и подписка — 409.
Future<SourceItem> _checkRaw(
  SubscriptionEntry entry,
  String raw, {
  required bool force,
}) {
  final list = entry.list;
  if (list is FolderServers) {
    throw Conflict('raw: entry ${entry.id} is a folder; edit its member with '
        'PATCH /folders/${entry.id}/members/{idx} {"raw": ...}');
  }
  if (list is! UserServer) {
    throw Conflict('raw: entry ${entry.id} is a subscription; its nodes come '
        'from the fetched body and cannot be edited');
  }
  return checkNodeRaw(
    raw,
    currentRaw: list.rawBody,
    current: list.nodes.firstOrNull,
    force: force,
  );
}

/// §323 — `on_update_action`. Строго, в отличие от толерантного fromJson: там
/// мусор → дефолт (защита загрузки storage), здесь это превратило бы опечатку
/// в тихо другое поведение.
SubscriptionOnUpdateAction? _onUpdateField(Map<String, dynamic> body) {
  final raw = fieldString(body, 'on_update_action');
  if (raw == null) return null;
  return SubscriptionOnUpdateAction.values
          .where((a) => a.name == raw)
          .firstOrNull ??
      (throw BadRequest('on_update_action must be one of '
          '${SubscriptionOnUpdateAction.values.map((a) => a.name).join('|')}, '
          'got "$raw"'));
}

/// §346/§289 — применяет `identity` из PATCH-body. Тристейт:
///
/// - `null`  → Custom off (вернуться к глобальной идентичности §118);
/// - объект  → Custom on + наложение переданных полей **поверх слепка**.
///
/// Патч, а не полная замена: типовой вызов — «включить HWID этой подписке»
/// (`{"send_hwid":true,"hwid":"…"}`), и он не должен попутно обнулять UA и
/// device-meta. Если Custom ещё не активен, слепок сначала инициализируется
/// копией глобальных значений — ровно как `enableCustomIdentity` в UI.
///
/// No-op для не-подписок (у UserServer/FolderServers идентичности фетча нет —
/// их никто не фетчит).
void _applyIdentity(SubscriptionEntry entry, _IdentityPatch? patch) {
  if (patch == null) {
    entry.disableCustomIdentity();
    return;
  }
  entry.enableCustomIdentity(); // no-op если Custom уже активен
  final current = entry.identity;
  if (current == null) return; // не-подписка: enable был no-op

  entry.updateIdentity(current.copyWith(
    userAgent: patch.userAgent,
    sendHwid: patch.sendHwid,
    hwid: patch.hwid,
    deviceOs: patch.deviceOs,
    verOs: patch.verOs,
    deviceModel: patch.deviceModel,
  ));
}

typedef _IdentityPatch = ({
  String? userAgent,
  bool? sendHwid,
  String? hwid,
  String? deviceOs,
  String? verOs,
  String? deviceModel,
});

/// Разбор `identity` без записи: негодный ключ или тип → 400.
_IdentityPatch? _identityField(Object? raw) {
  if (raw == null) return null;
  if (raw is! Map) {
    throw BadRequest('field "identity" must be object or null, '
        'got ${raw.runtimeType}');
  }
  final body = raw.cast<String, dynamic>();
  const known = {
    'user_agent',
    'send_hwid',
    'hwid',
    'device_os',
    'ver_os',
    'device_model',
  };
  checkFields(body, known, at: 'identity');

  return (
    userAgent: fieldString(body, 'user_agent'),
    sendHwid: fieldBool(body, 'send_hwid'),
    hwid: fieldString(body, 'hwid'),
    deviceOs: fieldString(body, 'device_os'),
    verOs: fieldString(body, 'ver_os'),
    deviceModel: fieldString(body, 'device_model'),
  );
}

Future<DebugResponse> _delete(
  String id,
  DebugRequest req,
  DebugContext ctx,
) async {
  final sub = ctx.requireSub();
  final idx = sub.entries.indexWhere((e) => e.id == id);
  if (idx < 0) throw NotFound('sub: $id');
  final retargeted = await sub.serverTargetTagsAt(idx);
  final target = await deleteTarget(req, retargeted);
  await sub.removeAt(idx, to: target);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'subs-delete',
    'id': id,
    if (retargeted.isNotEmpty)
      'healed': {'target': target, 'tags': retargeted},
    ...extras,
  });
}

Future<DebugResponse> _refresh(
  String id,
  DebugRequest req,
  DebugContext ctx,
) async {
  final sub = ctx.requireSub();
  final idx = sub.entries.indexWhere((e) => e.id == id);
  if (idx < 0) throw NotFound('sub: $id');
  final entry = sub.entries[idx];
  if (entry.list is! SubscriptionServers) {
    throw const Conflict('refresh requires SubscriptionServers (UserServer has no URL)');
  }
  final body = strictBody(req, const {'wait'});
  final wait = loadWaitOf(req.query['wait'] ?? body['wait']);
  if (wait == null) {
    // Fire-and-forget: долгий HTTP fetch, не держим TCP-коннект открытым.
    unawaited(sub.refreshEntry(entry));
    return JsonResponse({
      'ok': true,
      'action': 'subs-refresh',
      'id': id,
    });
  }
  final changed = await _loaded(sub, entry).timeout(wait,
      onTimeout: () => throw StillLoading(
          'the subscription is still loading after ${wait.inSeconds} s, the load '
          'goes on: its servers are the previous ones, do not rebuild the config '
          'yet, read GET /subs/$id later'));
  // Отказ — ошибкой: за вызовом обычно идут пересборка и перезапуск VPN, а
  // применять нечего.
  if (entry.lastUpdateStatus != UpdateStatus.ok) {
    throw UpstreamError('the subscription was not loaded'
        '${switch (subProblem(entry)) { final p? => ': $p', _ => '' }}; '
        'the previous servers stay: ${entry.nodeCount}');
  }
  return JsonResponse({
    'ok': true,
    'action': 'subs-refresh',
    ...subLoadResult(entry),
    'changed': changed,
  });
}

/// Загрузить и разобрать [entry]. Её уже загружает кто-то другой — дождаться
/// его: второй запрос контроллер не начинает.
Future<bool> _loaded(SubscriptionController sub, SubscriptionEntry entry) async {
  if (entry.lastUpdateStatus != UpdateStatus.inProgress) {
    final changed = await sub.refreshEntry(entry);
    if (entry.lastUpdateStatus != UpdateStatus.inProgress) return changed;
  }
  final was = entry.nodeCount;
  while (entry.lastUpdateStatus == UpdateStatus.inProgress &&
      sub.entries.contains(entry)) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  return entry.nodeCount != was;
}

/// Чем кончилась загрузка подписки.
Map<String, Object?> subLoadResult(SubscriptionEntry e) => {
      'id': e.id,
      // Имя, под которым подписку видит человек: своё бывает пустым.
      'title': e.displayName,
      'last_update_status': e.lastUpdateStatus.name,
      'last_update_at': e.lastUpdated?.toUtc().toIso8601String(),
      'nodes_count': e.nodeCount,
      ...nodeCutFields(e),
      'problem': ?subProblem(e),
    };

Future<DebugResponse> _reorder(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'order'});
  final order = fieldStringList(body, 'order');
  if (order == null) {
    throw const BadRequest('body must contain "order": [id, ...]');
  }
  final sub = ctx.requireSub();
  // §524 — порядок ОБЩЕГО списка: элементами могут быть ключи любого рода
  // (`id:<uuid>` / `chain:<tag>`, поле `source_key` ответа `GET /subs`). Голый
  // uuid тоже принимается — так звали этот API до §524, и клиенты его знают.
  final entries = await sub.sourceEntries();
  final keys = [
    for (final raw in order)
      raw.contains(':') ? raw : sourceKeyForIdOf(raw),
  ];
  final current = [for (final e in entries) e.sourceKey];
  if (keys.length != current.length) {
    throw BadRequest(
      'order length ${keys.length} != current source count ${current.length}',
    );
  }
  final missing = current.toSet().difference(keys.toSet());
  final extra = keys.toSet().difference(current.toSet());
  if (missing.isNotEmpty || extra.isNotEmpty) {
    throw BadRequest(
      'order must contain exactly the current source keys '
      '(missing: $missing, extra: $extra)',
    );
  }
  if (!await sub.applySourceOrder(keys)) {
    throw const BadRequest('reorder rejected (see app log)');
  }
  return JsonResponse({
    'ok': true,
    'action': 'subs-reorder',
    'count': keys.length,
  });
}

// ─────────────────────────── §346 — import rules (§302) ───────────────────────
//
// Правила — упорядоченная коллекция без id: порядок значим (применяются
// последовательно, последнее сработавшее enable/disable побеждает, §332).
// Адресация позиционным индексом — как у членов папки в §238, с той же
// оговоркой: после DELETE/reorder индексы съезжают, следующий вызов строить по
// свежему снапшоту из ответа (все write'ы его возвращают в `rules`).

(int, SubscriptionEntry, SubscriptionServers) _requireSubscription(
  SubscriptionController sub,
  String id,
) {
  final idx = sub.entries.indexWhere((e) => e.id == id);
  if (idx < 0) throw NotFound('sub: $id');
  final entry = sub.entries[idx];
  final list = entry.list;
  if (list is! SubscriptionServers) {
    throw Conflict('entry $id is ${list.type}, not a subscription '
        '(import rules apply to fetched bodies only)');
  }
  return (idx, entry, list);
}

int _ruleIndex(int i, SubscriptionServers list) {
  if (i < 0 || i >= list.importRules.length) {
    throw NotFound('rule index $i out of range '
        '(subscription has ${list.importRules.length} rule(s))');
  }
  return i;
}

List<Map<String, Object?>> _serializeRules(SubscriptionServers list) => [
      for (var i = 0; i < list.importRules.length; i++)
        serializeImportRule(list.importRules[i], i),
    ];

/// Общий хвост write'ов: persist + `?rebuild` + свежий снапшот набора.
///
/// `?rebuild=true` здесь почти всегда бесполезен (правила применяются на
/// СЛЕДУЮЩЕМ refresh, существующие ноды на месте не переразбираются — §302),
/// но принимается для единообразия со всеми write'ами Debug API.
Future<DebugResponse> _rulesWriteResponse(
  SubscriptionController sub,
  SubscriptionEntry entry,
  String action,
  DebugRequest req,
  DebugContext ctx, {
  int status = 200,
  Map<String, Object?> extra = const {},
}) async {
  await sub.persistSources();
  final list = entry.list as SubscriptionServers;
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': action,
    'id': entry.id,
    ...extra,
    'rules': _serializeRules(list),
    ...extras,
  }, status: status);
}

const _importRuleFields = {
  'conditions',
  'match',
  'action',
  'target_path',
  'replacement',
  'replace_mode',
  'substitute',
  'create_missing',
  'enabled',
};

/// Строгий парс правила из body. В отличие от толерантного [ImportRule.fromJson]
/// (мусор в storage не должен ронять загрузку) здесь enum'ы проверяются по
/// закрытым спискам: иначе `{"action":"replase"}` молча стало бы `replace`.
///
/// [base] — правило, поверх которого накладываются переданные поля (PATCH);
/// `null` — создание с нуля (POST), пропущенные поля берут дефолты модели.
ImportRule _parseRule(Map<String, dynamic> body, {ImportRule? base}) {
  T enumField<T extends Enum>(String key, List<T> values) {
    final raw = fieldString(body, key);
    if (raw == null) throw StateError('unreachable'); // caller проверил ключ
    final hit = values.where((v) => v.name == raw).firstOrNull;
    if (hit == null) {
      throw BadRequest('$key must be one of '
          '${values.map((v) => v.name).join('|')}, got "$raw"');
    }
    return hit;
  }

  List<ImportRuleCondition>? conditions;
  if (body.containsKey('conditions')) {
    final raw = body['conditions'];
    if (raw is! List) {
      throw BadRequest('field "conditions" must be array, '
          'got ${raw.runtimeType}');
    }
    conditions = [
      for (var i = 0; i < raw.length; i++)
        _parseCondition(raw[i], i),
    ];
  }

  final start = base ?? const ImportRule();
  return start.copyWith(
    conditions: conditions,
    matchMode: body.containsKey('match')
        ? enumField('match', ImportRuleMatchMode.values)
        : null,
    action: body.containsKey('action')
        ? enumField('action', ImportRuleAction.values)
        : null,
    targetPath: fieldString(body, 'target_path'),
    replacement: fieldString(body, 'replacement'),
    replaceMode: body.containsKey('replace_mode')
        ? enumField('replace_mode', ImportRuleReplaceMode.values)
        : null,
    substitutePattern: fieldString(body, 'substitute'),
    createMissing: fieldBool(body, 'create_missing'),
    enabled: fieldBool(body, 'enabled'),
  );
}

ImportRuleCondition _parseCondition(Object? raw, int i) {
  if (raw is! Map) {
    throw BadRequest('conditions[$i] must be object, got ${raw.runtimeType}');
  }
  final c = raw.cast<String, dynamic>();
  const known = {'path', 'op', 'pattern', 'negate', 'case_sensitive'};
  checkFields(c, known, at: 'conditions[$i]');
  final opRaw = fieldString(c, 'op');
  final op = opRaw == null
      ? ImportRuleOperator.contains
      : (ImportRuleOperator.values.where((v) => v.name == opRaw).firstOrNull ??
          (throw BadRequest('conditions[$i].op must be one of '
              '${ImportRuleOperator.values.map((v) => v.name).join('|')}, '
              'got "$opRaw"')));
  return ImportRuleCondition(
    path: fieldString(c, 'path') ?? '',
    op: op,
    pattern: fieldString(c, 'pattern') ?? '',
    negate: fieldBool(c, 'negate') ?? false,
    caseSensitive: fieldBool(c, 'case_sensitive') ?? false,
  );
}

Future<DebugResponse> _rulesList(
  String id,
  DebugRequest req,
  DebugContext ctx,
) async {
  final sub = ctx.requireSub();
  final (_, _, list) = _requireSubscription(sub, id);
  return JsonResponse({
    'id': id,
    'import_rules_enabled': list.importRulesEnabled,
    'rules': _serializeRules(list),
  });
}

Future<DebugResponse> _rulesSingle(
  String id,
  int ruleIdx,
  DebugRequest req,
  DebugContext ctx,
) async {
  final sub = ctx.requireSub();
  final (_, _, list) = _requireSubscription(sub, id);
  final i = _ruleIndex(ruleIdx, list);
  return JsonResponse(serializeImportRule(list.importRules[i], i));
}

/// `?index=N` — вставка в позицию (порядок значим); по умолчанию в конец.
Future<DebugResponse> _rulesCreate(
  String id,
  DebugRequest req,
  DebugContext ctx,
) async {
  final body = strictBody(req, _importRuleFields);
  final sub = ctx.requireSub();
  final (_, entry, list) = _requireSubscription(sub, id);
  final rule = _parseRule(body);

  final rules = [...list.importRules];
  final at = req.qInt('index') ?? rules.length;
  if (at < 0 || at > rules.length) {
    throw BadRequest('index $at out of range (0..${rules.length})');
  }
  rules.insert(at, rule);
  entry.updateImportRules(rules);

  return _rulesWriteResponse(
    sub, entry, 'subs-rule-add', req, ctx,
    status: 201,
    extra: {'index': at, 'usable': rule.isUsable},
  );
}

Future<DebugResponse> _rulesUpdate(
  String id,
  int ruleIdx,
  DebugRequest req,
  DebugContext ctx,
) async {
  final sub = ctx.requireSub();
  final (_, entry, list) = _requireSubscription(sub, id);
  final i = _ruleIndex(ruleIdx, list);
  final body = strictBody(
    req,
    _importRuleFields,
    ignored: const {'usable'},
    shown: [serializeImportRule(list.importRules[i], i)],
  );

  final next = _parseRule(body, base: list.importRules[i]);
  final rules = [...list.importRules]..[i] = next;
  entry.updateImportRules(rules);

  return _rulesWriteResponse(
    sub, entry, 'subs-rule-update', req, ctx,
    extra: {'index': i, 'usable': next.isUsable},
  );
}

Future<DebugResponse> _rulesDelete(
  String id,
  int ruleIdx,
  DebugRequest req,
  DebugContext ctx,
) async {
  final sub = ctx.requireSub();
  final (_, entry, list) = _requireSubscription(sub, id);
  final i = _ruleIndex(ruleIdx, list);

  final rules = [...list.importRules]..removeAt(i);
  entry.updateImportRules(rules);

  return _rulesWriteResponse(
    sub, entry, 'subs-rule-delete', req, ctx,
    extra: {'index': i},
  );
}

Future<DebugResponse> _rulesReorder(
  String id,
  DebugRequest req,
  DebugContext ctx,
) async {
  final body = strictBody(req, const {'order'});
  final order = fieldIntList(body, 'order');
  if (order == null) {
    throw const BadRequest(
        'body must contain "order": [old rule indexes in new order]');
  }
  final sub = ctx.requireSub();
  final (_, entry, list) = _requireSubscription(sub, id);
  final n = list.importRules.length;
  if (order.length != n ||
      order.toSet().length != n ||
      order.any((i) => i < 0 || i >= n)) {
    throw BadRequest(
        'order must be a full permutation of rule indexes 0..${n - 1}');
  }

  entry.updateImportRules([for (final i in order) list.importRules[i]]);

  return _rulesWriteResponse(
    sub, entry, 'subs-rules-reorder', req, ctx,
    extra: {'count': n},
  );
}
