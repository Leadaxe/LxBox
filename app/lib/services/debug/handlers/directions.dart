import 'dart:async';

import '../../../models/direction.dart';
import '../../direction_facts.dart';
import '../../direction_mutations.dart';
import '../../pending_group_picks.dart';
import '../../settings_storage.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import '_shared.dart';

/// §238 — `/directions/*` — CRUD Направлений роутинга (§125).
///
/// Тонкая обёртка над `DirectionMutations.add / update / delete` (§275 —
/// storage-мутация + зеркальный ресинк `_entries` контроллера одной
/// операцией) — та же семантика, что у UI:
/// vpn-1 неудаляем и всегда enabled; лимита на количество нет (§393 A3).
/// Heal ссылок в
/// storage: rules-ссылки → vpn-1 при выключении, при удалении — на цель
/// `?target=` (по умолчанию vpn-1, задача 783) (§202-механика;
/// установка detour-флага rules НЕ лечит — §274, флаг = разрешение);
/// detour-ссылки → '' при удалении/выключении/снятии флага (§248);
/// счётчики вылеченного — блок `healed` в ответах мутаций.
///
/// Routes:
/// - `GET    /directions`            → list (Direction.toJson, snake_case)
/// - `POST   /directions`            → create (body: `{"label":"...",
///                                    "tag":"..."}` + опционально любые
///                                    PATCH-поля; `tag` только при создании)
/// - `POST   /directions/reorder`    → reorder (body: `{"order":[tag,...]}`;
///                                    ссылка include «вниз» → 409, §673)
/// - `GET    /directions/{tag}`      → single
/// - `PATCH  /directions/{tag}`      → partial update
/// - `DELETE /directions/{tag}`      → remove (`?target=` — цель замены для
///                                    правил, route_final и DNS; по
///                                    умолчанию vpn-1)
///
/// Все write'ы принимают `?rebuild=true`. Порядок Направлений = порядок эмита
/// в конфиге, поэтому reorder тоже config-significant.
Future<DebugResponse> directionsHandler(DebugRequest req, DebugContext ctx) async {
  final res = await _dispatch(req, ctx);
  // Главный экран берёт названия Направлений из своего кеша; экран Routing
  // обновляет его после правки, запись через API — здесь. Иначе новое имя и
  // «→ выбор» у вложенного Направления видны только после перезапуска.
  if (req.method != 'GET') {
    if (SettingsStorage.inDraft) {
      SettingsStorage.afterCommit(
          () => unawaited(ctx.home?.refreshDirectionLabels()));
    } else {
      await ctx.home?.refreshDirectionLabels();
    }
  }
  return res;
}

Future<DebugResponse> _dispatch(DebugRequest req, DebugContext ctx) async {
  final path = req.path;

  if (path == '/directions') {
    return switch (req.method) {
      'GET' => _list(ctx),
      'POST' => _create(req, ctx),
      _ => throw BadRequest('method ${req.method} not allowed on /directions'),
    };
  }

  if (path == '/directions/reorder') {
    if (req.method != 'POST') {
      throw BadRequest('reorder requires POST, got ${req.method}');
    }
    return _reorder(req, ctx);
  }

  if (path.startsWith('/directions/')) {
    final item = path.substring('/directions/'.length);
    if (item.isEmpty || item.contains('/')) {
      throw NotFound('directions path: $path');
    }
    final tag = pathItem(item);
    return switch (req.method) {
      'GET' => _single(tag, ctx),
      'PATCH' => _update(tag, req, ctx),
      'DELETE' => _delete(tag, req, ctx),
      _ => throw BadRequest('method ${req.method} not allowed on /directions/{tag}'),
    };
  }

  throw NotFound('directions path: $path');
}

Future<DebugResponse> _list(DebugContext ctx) async {
  final directions = await SettingsStorage.getDirections();
  return JsonResponse([
    for (final d in directions)
      {...d.toJson(), ...directionFacts(d, ctx.home?.state)},
  ]);
}

Future<DebugResponse> _single(String tag, DebugContext ctx) async {
  final directions = await SettingsStorage.getDirections();
  final ch = directions.where((c) => c.tag == tag).firstOrNull;
  if (ch == null) throw NotFound('direction: $tag');
  return JsonResponse(
      {...ch.toJson(), ...directionFacts(ch, ctx.home?.state, names: 1000)});
}

Future<DebugResponse> _create(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, _directionFields,
      ignored: const {...kDirectionFacts, ...kDirectionMatch});
  final label = fieldString(body, 'label');
  // §393 A3 — опциональный пользовательский тег; отсутствует → первый
  // свободный `vpn-N`. Валидацию (пустой/служебный/дубль/тёзка `<tag>-auto`)
  // делает storage — одна точка для UI и API.
  final tag = fieldString(body, 'tag');
  // §673 — include проверяется ДО создания: новое Направление встаёт
  // последним, законны цели-Направления (все выше) и свёртки источников.
  final include = fieldStringList(body, 'include');
  if (include != null) {
    _requireIncludeAbove(await SettingsStorage.getDirections(),
        tag ?? '(new)', include, ctx);
  }
  // 031F — всё тело проверяется до создания: отказ не оставляет Направления.
  _applyPatch(Direction(tag: tag ?? '', label: label ?? ''), body,
      tagConsumed: true);
  final Direction created;
  try {
    created = await DirectionMutations.add(label: label, tag: tag);
  } on StateError catch (e) {
    // Конфликт тега — precondition: юзер может выбрать другой и повторить.
    throw Conflict(e.message);
  }
  // Остальные поля body — как PATCH сразу после создания (один вызов
  // вместо POST+PATCH). label уже применён.
  var ch = created;
  // Свежий tag обычно ни на что не ссылается (счётчики нули), но re-create
  // тега после restore из backup может встретить stale-ссылку — heal тот же,
  // что у PATCH, поэтому и shape ответа единый. Достижимый путь: body с
  // `enabled:false` даёт disabling-переход, а он лечит ОБА рода ссылок.
  DirectionHealResult healed =
      (
    rules: 0,
    detours: 0,
    includes: 0,
    chainPositions: 0,
    dnsServers: 0,
    groups: const <String>[],
  );
  final patched = _applyPatch(ch, body, tagConsumed: true);
  if (patched != null) {
    ch = patched;
    healed = await DirectionMutations.update(ch, ctx.registry.sub);
  }
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    ...ch.toJson(),
    'healed': {
      'rules': healed.rules,
      'detours': healed.detours,
      'includes': healed.includes, // §393 A3
      // §393 D2 — ПОЗИЦИИ цепочек, снятые вместе с удалённым Направлением
      // (сами цепочки остались). Маршрут мог укоротиться — агент обязан
      // увидеть это в ответе, а не по пропавшему хопу в конфиге.
      'chain_positions': healed.chainPositions,
      // §441 — DNS-серверы, называвшие Направление (переменная типа
      // `outbound` у template, `body.detour` у user, секции узлов), → vpn-1.
      'dns_servers': healed.dnsServers,
    },
    ...await _match(ch, ctx),
    ...extras,
  }, status: 201);
}

Future<DebugResponse> _update(String tag, DebugRequest req, DebugContext ctx) async {
  final directions = await SettingsStorage.getDirections();
  final ch = directions.where((c) => c.tag == tag).firstOrNull;
  if (ch == null) throw NotFound('direction: $tag');
  final shown = [ch.toJson()];
  final body = strictBody(
    req,
    _directionFields,
    ignored: const {
      'healed',
      ...kRebuildReplyFields,
      ...kDirectionFacts,
      ...kDirectionMatch,
    },
  );
  if (isShown(shown, 'tag', body['tag'])) body.remove('tag');

  final next = _applyPatch(ch, body) ?? ch;
  // §673 — правка include, нарушающая правило «только выше», отвергается,
  // а не лечится. Проверяется только переданный include: старые ссылки
  // вниз (бэкап) PATCH других полей не блокируют — их снимает сборка.
  final include = fieldStringList(body, 'include');
  if (include != null) {
    _requireIncludeAbove(directions, tag, include, ctx);
  }
  final healed = await DirectionMutations.update(next, ctx.registry.sub);
  // Задача 811 — сервер по умолчанию сменился: тот же путь, что у экрана.
  await PendingGroupPicks.defaultFilterEdited(
      tag, ch.defaultFilter, next.defaultFilter);
  final extras = await maybeRebuild(req, ctx);
  // §238-паттерн «снапшот в ответе»: healed-счётчики — API-аналог
  // UI-SnackBar'а о вылеченных ссылках (§202/§248), heal молчаливым не бывает.
  return JsonResponse({
    ...next.toJson(),
    'healed': {
      'rules': healed.rules,
      'detours': healed.detours,
      'includes': healed.includes, // §393 A3
      // §393 D2 — ПОЗИЦИИ цепочек, снятые вместе с удалённым Направлением
      // (сами цепочки остались). Маршрут мог укоротиться — агент обязан
      // увидеть это в ответе, а не по пропавшему хопу в конфиге.
      'chain_positions': healed.chainPositions,
      // §441 — DNS-серверы, называвшие Направление (переменная типа
      // `outbound` у template, `body.detour` у user, секции узлов), → vpn-1.
      'dns_servers': healed.dnsServers,
    },
    // Подбор серверов считается заново, только если его меняли.
    if (const {
      'node_filter',
      'node_filter_invert',
      'default_filter',
      'include_direct',
    }.any(body.containsKey))
      ...await _match(next, ctx),
    ...extras,
  });
}

Future<Map<String, Object?>> _match(Direction d, DebugContext ctx) async {
  final sub = ctx.registry.sub;
  if (sub == null) return const {};
  return directionMatch(d, [for (final e in sub.entries) e.list]);
}

Future<DebugResponse> _delete(String tag, DebugRequest req, DebugContext ctx) async {
  final directions = await SettingsStorage.getDirections();
  if (!directions.any((c) => c.tag == tag)) throw NotFound('direction: $tag');
  // Задача 783 — одна цель замены для правил, route_final и DNS-серверов
  // (ссылки на `<tag>-auto` туда же); без параметра — vpn-1, как в UI.
  final target = req.q('target') ?? 'vpn-1';
  final allowed = deleteReplacementTags(directions, tag);
  if (tag != 'vpn-1' && !allowed.contains(target)) {
    throw BadRequest('target "$target" is not a replacement target; '
        'allowed: ${allowed.join(', ')}');
  }
  final DirectionHealResult healed;
  try {
    healed = await DirectionMutations.delete(tag, ctx.registry.sub, to: target);
  } on StateError catch (e) {
    throw Conflict(e.message); // vpn-1 is not deletable
  }
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'directions-delete',
    'tag': tag,
    // Фича 033 — группы из ссылок, потерявшие член-Направление.
    if (healed.groups.isNotEmpty) 'link_groups': healed.groups,
    'healed': {
      // Задача 783 — куда перешли правила (с route_final) и DNS-серверы.
      'target': target,
      'rules': healed.rules,
      'detours': healed.detours,
      'includes': healed.includes, // §393 A3
      // §393 D2 — ПОЗИЦИИ цепочек, снятые вместе с удалённым Направлением
      // (сами цепочки остались). Маршрут мог укоротиться — агент обязан
      // увидеть это в ответе, а не по пропавшему хопу в конфиге.
      'chain_positions': healed.chainPositions,
      // §441 — DNS-серверы, называвшие Направление (переменная типа
      // `outbound` у template, `body.detour` у user) → цель замены.
      'dns_servers': healed.dnsServers,
    },
    ...extras,
  });
}

Future<DebugResponse> _reorder(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'order'});
  final order = fieldStringList(body, 'order');
  if (order == null) {
    throw const BadRequest('body must contain "order": [tag, ...]');
  }
  final directions = await SettingsStorage.getDirections();
  final current = directions.map((c) => c.tag).toList();
  if (order.length != current.length) {
    throw BadRequest(
      'order length ${order.length} != current direction count ${current.length}',
    );
  }
  final missing = current.toSet().difference(order.toSet());
  final extra = order.toSet().difference(current.toSet());
  if (missing.isNotEmpty || extra.isNotEmpty) {
    throw BadRequest(
      'order must contain exactly the current direction tags '
      '(missing: $missing, extra: $extra)',
    );
  }
  final byTag = {for (final c in directions) c.tag: c};
  final next = [for (final t in order) byTag[t]!];
  // §673 — порядок, ставящий ссылку include «вниз», отвергается (правило 026,
  // то же, что запретные зоны на вкладке Directions); хранилище не меняется.
  // Ссылки, стоявшие вниз и до перестановки (старый бэкап), не мешают.
  final conflicts = directionOrderConflicts(next, before: directions);
  if (conflicts.isNotEmpty) {
    throw Conflict(
      'order puts an "include" reference below its direction: '
      'a direction may include only directions listed above it',
      conflicts: conflicts.map(directionIncludeConflictJson).toList(),
    );
  }
  await DirectionMutations.bulkReplace(next);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'directions-reorder',
    'count': order.length,
    ...extras,
  });
}

const _directionFields = {
  'tag',
  'label',
  'enabled',
  'include_direct',
  'include_block',
  'prefer_block',
  'include',
  'node_filter',
  'node_filter_invert',
  'default_filter',
  'interrupt_exist_connections',
  'auto',
  'detour',
};
const _autoFields = {
  'url',
  'interval',
  'tolerance',
  'idle_timeout',
  'interrupt_exist_connections',
  'mode',
  'balancer',
};
const _balancerFields = {'pool', 'pool_tolerance', 'sticky_hash'};

/// Применяет PATCH-поля body к [ch]. Возвращает новый Direction или null,
/// если ни одно изменяемое поле не передано. Бросает [BadRequest] /
/// [Conflict] на невалидные значения и нарушение инвариантов.
Direction? _applyPatch(Direction ch, Map<String, dynamic> body,
    {bool tagConsumed = false}) {
  // §393 A3 — POST принимает `tag` (пожелание для СОЗДАНИЯ, уже применён
  // выше); PATCH — нет: после создания тег immutable, на него ссылаются
  // правила/detour'ы.
  if (!tagConsumed && body.containsKey('tag')) {
    throw const BadRequest('field "tag" is immutable (system id, edit "label" instead)');
  }

  final enabled = fieldBool(body, 'enabled');
  if (enabled == false && ch.isRequired) {
    throw Conflict('direction ${ch.tag} is always enabled and cannot be disabled');
  }

  final nodeFilter = fieldString(body, 'node_filter');
  final defaultFilter = fieldString(body, 'default_filter');
  _requireValidRegex('node_filter', nodeFilter);
  _requireValidRegex('default_filter', defaultFilter);

  // auto: null (ключ присутствует) = снять галку; object = merge в текущий
  // (или дефолтный) DirectionAuto — PATCH одним полем не должен сбрасывать
  // остальные urltest-опции в дефолты. balancer{} мержится одним уровнем.
  // §612 — авто включается впервые (POST или PATCH Направления без auto) =
  // новый автовыбор: режим без `mode` в body — [kNewAutoMode], как в форме.
  // Сохранённая запись без `mode` по-прежнему читается least_test (кодек).
  var clearAuto = false;
  DirectionAuto? auto;
  if (body.containsKey('auto')) {
    final rawAuto = body['auto'];
    if (rawAuto == null) {
      clearAuto = true;
    } else if (rawAuto is Map<String, dynamic>) {
      checkFields(rawAuto, _autoFields, at: 'auto');
      final base =
          (ch.auto ?? const DirectionAuto(mode: kNewAutoMode)).toJson();
      final baseBal = base['balancer'] as Map<String, dynamic>;
      final patchBal = rawAuto['balancer'];
      if (patchBal != null && patchBal is! Map<String, dynamic>) {
        throw BadRequest('field "auto.balancer" must be object, got ${patchBal.runtimeType}');
      }
      if (patchBal is Map<String, dynamic>) {
        checkFields(patchBal, _balancerFields, at: 'auto.balancer');
      }
      auto = DirectionAuto.fromJson({
        ...base,
        ...rawAuto,
        'balancer': {...baseBal, if (patchBal is Map<String, dynamic>) ...patchBal},
      });
    } else {
      throw BadRequest('field "auto" must be object or null, got ${rawAuto.runtimeType}');
    }
  }

  final label = fieldString(body, 'label');
  final includeDirect = fieldBool(body, 'include_direct');
  final includeBlock = fieldBool(body, 'include_block');
  final preferBlock = fieldBool(body, 'prefer_block');
  // §393 A3 — `include`: теги других Направлений опциями селектора. Здесь
  // проверяется ФОРМА (список строк); правило «цель выше по списку»
  // (§673) проверяют вызывающие (`_update`/`_create`) — им нужен список
  // Направлений. Сборщик снимает ссылку вниз с предупреждением только как
  // последний гард для данных старых бэкапов (`_buildDirectionGroups`).
  final include = fieldStringList(body, 'include');
  final nodeFilterInvert = fieldBool(body, 'node_filter_invert');
  final interrupt = fieldBool(body, 'interrupt_exist_connections');

  // §248/§274 — detour-флаг = разрешение выбирать Направление как detour-мишень;
  // роль в правилах ортогональна, include_block совместим (запрет Q1 снят
  // §274). У главного Направления флаг тоже допустим (решение владельца
  // 13.12.2026); отказ «главное без серверов» — у сохранения detour'а
  // источника/члена/позиции, не здесь.
  final detour = fieldBool(body, 'detour');

  final changed = label != null ||
      enabled != null ||
      includeDirect != null ||
      includeBlock != null ||
      nodeFilter != null ||
      nodeFilterInvert != null ||
      defaultFilter != null ||
      include != null ||
      interrupt != null ||
      detour != null ||
      auto != null ||
      clearAuto;
  if (!changed) return null;

  return ch.copyWith(
    label: label,
    enabled: enabled,
    includeDirect: includeDirect,
    includeBlock: includeBlock,
    preferBlock: preferBlock,
    include: include,
    nodeFilter: nodeFilter,
    nodeFilterInvert: nodeFilterInvert,
    defaultFilter: defaultFilter,
    interruptExistConnections: interrupt,
    auto: auto,
    clearAuto: clearAuto,
    isDetour: detour,
  );
}

/// §673 — `include` Направления [tag] по правилу 026: цель — Направление
/// ВЫШЕ по списку или свёртка источника; самоссылка, цель ниже и
/// несуществующий тег → 409 с перечнем `conflicts`.
void _requireIncludeAbove(List<Direction> directions, String tag,
    List<String> include, DebugContext ctx) {
  final foldTags = <String>{
    for (final e in ctx.registry.sub?.entries ?? const [])
      if (e.list.replace != null && e.list.replace!.tag.trim().isNotEmpty)
        e.list.replace!.tag,
  };
  final conflicts =
      directionIncludeConflicts(directions, tag, include, foldTags: foldTags);
  if (conflicts.isEmpty) return;
  throw Conflict(
    '"include" may name only directions listed above this one '
    'or source replace groups',
    conflicts: conflicts.map(directionIncludeConflictJson).toList(),
  );
}

/// Битый regex в node_filter/default_filter ронял бы сборку конфига —
/// отклоняем на входе.
void _requireValidRegex(String field, String? value) {
  if (value == null || value.isEmpty) return;
  try {
    RegExp(value);
  } on FormatException catch (e) {
    throw BadRequest('field "$field" is not a valid regex: ${e.message}');
  }
}
