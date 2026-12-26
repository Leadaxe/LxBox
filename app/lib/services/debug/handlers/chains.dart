import 'dart:convert' show jsonEncode;

import '../../../controllers/subscription_controller.dart';
import '../../../models/config_node.dart';
import '../../../models/direction.dart' show deleteReplacementTags;
import '../../../models/node_link.dart';
import '../../../models/server_list.dart';
import '../../../models/source_chain.dart';
import '../../../models/source_dialect.dart';
import '../../chains/chain_form_validation.dart';
import '../../chains/chain_hop_candidate.dart';
import '../../chains/chain_hop_targets.dart';
import '../../builder/check_payload.dart' show coreRejectionOf;
import '../../builder/node_link_pool.dart';
import '../../main_direction_guard.dart';
import '../../probe/chain_layer_probe.dart';
import '../../settings_storage.dart';
import '../../detour_loops.dart' show detourGroupLoopCheck;
import '../context.dart';
import '../contract/errors.dart';
import '../serializers/chains.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import '_shared.dart';

/// §393 C — `/chains/*` — CRUD источников-цепочек (SPEC 110).
///
/// Тонкая обёртка над `SettingsStorage.addChain / updateChain / deleteChain`
/// (отдельного `ChainMutations` нет — у цепочек нет зеркала в контроллере,
/// которое надо ресинкать: единственный in-memory буфер живёт в
/// `subscriptions_screen` и перечитывается с диска после каждой мутации).
///
/// ВАЛИДАЦИЯ — тот же рубеж, что у формы (§393 L4). `sing-box check` НЕ ловит
/// ошибки старта цепочки (снятый `tls.utls` на reality-узле, вложенная
/// цепочка на позиции ≥1 — конфиг проверку ПРОХОДИТ и падает на `run`), а
/// ядро отвергает такой конфиг ЦЕЛИКОМ: пользователь остаётся без VPN, а не
/// без одного маршрута. Поэтому write'и прогоняются через
/// [validateChainForm] — ровно то, что запирает кнопку «сохранить» в форме, —
/// и блокирующая находка даёт 400 с её машинным кодом. Debug API не имеет
/// права быть дырой в обход рубежа, через который обязан пройти UI.
///
/// Окружение для валидации собирается тем же [collectChainHopTargets], что и
/// форма: цели берутся из ПОСЛЕДНЕГО СОБРАННОГО КОНФИГА
/// (`HomeController.state.configModel`) — там теги окончательные. Контроллера
/// может не быть (Debug API поднимается раньше UI) → пустой [ParsedConfig],
/// `targetsKnown == false`: инварианты ядра (позиций <2, дубли, самоссылка,
/// пустая позиция) проверяются всегда, а «позиция потеряна» — только когда
/// снимок целей есть, иначе рабочая цепочка была бы объявлена битой.
///
/// Routes:
/// - `GET    /chains`            → list в порядке хранения ([serializeChain]:
///                                поля источника + канон
///                                `source_chain.schema.json`)
/// - `POST   /chains`            → create (body: `{"tag":"..."}`
///                                + опционально любые PATCH-поля)
/// - `GET    /chains/{tag}`      → single
/// - `PATCH  /chains/{tag}`      → partial update; `tag` переименовывает
///                                (§609, [SettingsStorage.renameChain])
/// - `DELETE /chains/{tag}`      → remove
///
/// Все write'ы принимают `?rebuild=true`: цепочка — узел конфига, правка
/// маршрута config-significant.
Future<DebugResponse> chainsHandler(DebugRequest req, DebugContext ctx) async {
  final res = await _route(req, ctx);
  if (req.method != 'GET') ctx.sub?.sourcesWritten();
  return res;
}

Future<DebugResponse> _route(DebugRequest req, DebugContext ctx) async {
  final path = req.path;

  if (path == '/chains') {
    return switch (req.method) {
      'GET' => _list(),
      'POST' => _create(req, ctx),
      _ => throw BadRequest('method ${req.method} not allowed on /chains'),
    };
  }

  if (path.startsWith('/chains/')) {
    var tag = path.substring('/chains/'.length);
    // §393F — единственный под-ресурс цепочки: послойная проба. Разбираем до
    // общей проверки «тег без слэша», иначе `/chains/{tag}/probe` уходил бы
    // в 404 вместе с настоящим мусором.
    if (tag.endsWith('/probe')) {
      tag = tag.substring(0, tag.length - '/probe'.length);
      if (tag.isEmpty || tag.contains('/')) {
        throw NotFound('chains path: $path');
      }
      if (req.method != 'GET') {
        throw BadRequest(
            'method ${req.method} not allowed on /chains/{tag}/probe');
      }
      return _probe(pathItem(tag), req, ctx);
    }
    if (tag.isEmpty || tag.contains('/')) {
      throw NotFound('chains path: $path');
    }
    tag = pathItem(tag);
    return switch (req.method) {
      'GET' => _single(tag),
      'PATCH' => _update(tag, req, ctx),
      'DELETE' => _delete(tag, req, ctx),
      _ => throw BadRequest('method ${req.method} not allowed on /chains/{tag}'),
    };
  }

  throw NotFound('chains path: $path');
}

/// §393F — чем хендлер меряет слои. Шов ради теста: прогон ходит в ядро через
/// MethodChannel, которого в юнит-тесте нет, а проверять надо СВОЮ логику
/// хендлера (404/409, форма ответа), не чужой транспорт.
ChainLayerProbe Function() chainProbeFactory = ChainLayerProbe.new;

/// §393F — `GET /chains/{tag}/probe` — послойная проба цепочки.
///
/// ТОТ ЖЕ прогон, что блок «Chain positions» вкладки Diagnostics, и намеренно
/// тот же: инструмент автоматизации, который меряет иначе, чем экран,
/// перестаёт быть инструментом отладки экрана.
///
/// Позиции берутся из ПОСЛЕДНЕГО СОБРАННОГО КОНФИГА, а не из записи storage:
/// ядро запустило собранное, служебные теги `<chain>#<i>` регистрирует оно, и
/// мерить надо работающий маршрут. Правленная без пересборки цепочка в
/// storage — это другой маршрут, и проба по нему мерила бы позиции, которых в
/// ядре нет (та же причина, по которой лаунчер спрашивает состав у ядра, а не
/// у диска: `core/debugapi/chain_endpoints.go`).
///
/// Синхронный по ответу: worst-case `positions × timeout_ms` — прогон
/// последовательный по построению (позиция i недостижима иначе как через
/// i-1). При длинной цепочке снижайте `timeout_ms`, чтобы уложиться в
/// request-timeout сервера (30с).
Future<DebugResponse> _probe(
    String tag, DebugRequest req, DebugContext ctx) async {
  final chains = await SettingsStorage.getChains();
  if (!chains.any((c) => c.tag == tag)) throw NotFound('chain: $tag');

  final config = ctx.home?.state.configModel ?? const ParsedConfig.empty();
  final hops = chainHopsFromConfig(config[tag]?.raw);
  if (hops == null) {
    // Цепочка есть в storage, но узлом конфига не стала: выключена,
    // деградировала при сборке (`chain_hop_missing` и родня) или конфиг ещё
    // ни разу не собирался. Ни в одном из случаев её нет в ядре — мерить
    // нечего, и 409 говорит это прямо, а не пустым списком слоёв.
    throw Conflict('chain "$tag" is not in the built config — '
        'it is disabled, degraded at build time, or the config was never '
        'built; there is nothing running to probe');
  }
  if (hops.isEmpty) throw Conflict('chain "$tag" has no positions');

  // Умолчания — те же `ping_options`, что у обычной пробы узла (их подставит
  // сам прогон): расхождение с кнопкой теста сделало бы «почему цифры
  // разные» ложной загадкой.
  final url = req.q('url');
  final timeoutMs = req.qInt('timeout_ms');
  if (timeoutMs != null && timeoutMs <= 0) {
    throw const BadRequest('query param "timeout_ms" must be > 0');
  }

  final ChainProbeReport report;
  try {
    report = await chainProbeFactory().run(tag, hops: hops,
        url: url, timeoutMs: timeoutMs);
  } on ChainProbeUnavailable catch (e) {
    // Туннель выключен — служебных тегов позиций в рантайме нет. Это
    // предусловие, а не сбой: агент включает VPN и повторяет.
    if (e.isVpnDown) {
      throw const Conflict(
          'VPN is down — chain hops exist only in the running core');
    }
    throw Conflict('chain probe unavailable: ${e.reason}');
  }

  return JsonResponse({
    'ok': true,
    'action': 'chain-probe',
    'tag': tag,
    'url': report.url,
    'timeout_ms': report.timeoutMs,
    'layers': [
      for (var i = 0; i < report.layers.length; i++)
        {
          'pos': report.layers[i].pos,
          // Тег позиции и тег, которым слой спрашивался у ядра: второй —
          // схема ядра (`<chain>#<i>`), и агент вправе повторить замер
          // напрямую через /action/urltest.
          'tag': report.layers[i].tag,
          'probe_tag': report.layers[i].probeTag,
          if (report.layers[i].ok)
            'cumulative_ms': report.layers[i].cumulativeMs,
          // Цена именно этого хопа: разность соседних префиксов. Ключа нет,
          // когда её не вычислить (первый слой, обрыв рядом) — ноль читался
          // бы как «хоп бесплатный».
          if (report.deltaAt(i) != null) 'delta_ms': report.deltaAt(i),
          if (report.layers[i].error.isNotEmpty)
            'error': report.layers[i].error,
          if (report.layers[i].notReached) 'not_reached': true,
        },
    ],
  });
}

Future<DebugResponse> _list() async {
  final chains = await SettingsStorage.getChains();
  return JsonResponse(chains.map(serializeChain).toList());
}

Future<DebugResponse> _single(String tag) async {
  final chains = await SettingsStorage.getChains();
  final c = chains.where((c) => c.tag == tag).firstOrNull;
  if (c == null) throw NotFound('chain: $tag');
  return JsonResponse(serializeChain(c));
}

/// §393 D3 — создание АТОМАРНО: собрать полную запись → провалидировать →
/// записать ОДНОЙ операцией.
///
/// Прежде хендлер звал `addChain` (запись на диск), затем применял поля и
/// только потом валидировал: отказ 400 (один хоп, самоссылка) возвращал
/// ошибку, а в storage оставалась ПУСТАЯ цепочка, которой пользователь не
/// просил. Теперь до записи доходит только то, что прошло рубеж, — «не
/// прошло» не оставляет следов.
///
/// Тег для новой записи выбираем здесь же (первый свободный `chain-N`, если
/// не задан), чтобы валидация видела итоговую запись целиком; коллизии
/// (пустой / служебный / дубль по цепочкам И Направлениям / тёзка
/// `<tag>-auto`) по-прежнему проверяет storage тем же `directionTagConflict`,
/// что зовёт форма создания, — правила не дублируются здесь.
Future<DebugResponse> _create(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, _chainFields, notes: _chainNotes);
  final tag = fieldString(body, 'tag');

  final existing = await SettingsStorage.getChains();
  final wanted = (tag ?? nextChainTag([
    ...existing.map((c) => c.tag),
    ...(await SettingsStorage.getDirections()).map((d) => d.tag),
  ]))
      .trim();

  // Черновик записи — ровно то, что ляжет на диск. Ничего ещё не записано.
  var chain = SourceChain(tag: wanted, enabled: true);
  chain = _applyPatch(chain, body, tagConsumed: true) ?? chain;

  // Валидируем, ТОЛЬКО когда маршрут задан. Пустая цепочка законна как
  // промежуточное состояние: тот же путь проходит UI — диалог создаёт запись
  // с нулём позиций и сразу открывает форму, которая запрёт сохранение, пока
  // позиций меньше двух. Запретить пустую здесь значило бы сделать
  // `POST /chains` без тела невозможным.
  if (chain.hops.isNotEmpty) await _requireValid(chain, ctx, isNew: true);
  await _requireRewriteAccepted(chain, ctx);
  await _requireMainDirectionKept(chain, null, existing, ctx);

  final SourceChain created;
  try {
    created = await SettingsStorage.createChain(chain);
  } on StateError catch (e) {
    // Конфликт тега — precondition: юзер может выбрать другой и повторить.
    // Машинный код причины (`duplicate`/`reserved`/…) внутри сообщения.
    throw Conflict(e.message);
  }

  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({...serializeChain(created), ...extras}, status: 201);
}

Future<DebugResponse> _update(String tag, DebugRequest req, DebugContext ctx) async {
  final chains = await SettingsStorage.getChains();
  final chain = chains.where((c) => c.tag == tag).firstOrNull;
  if (chain == null) throw NotFound('chain: $tag');
  final body = strictBody(
    req,
    _chainPatchFields,
    ignored: kRebuildReplyFields,
    shown: [serializeChain(chain)],
    notes: _chainNotes,
  );

  final next = _applyPatch(chain, body) ?? chain;
  // §609 — пустой тег запирает форму (tagEmpty) и при пустом маршруте тоже:
  // рубеж ниже на 0 позиций не зовётся.
  if (next.tag.trim().isEmpty) {
    throw const BadRequest('field "tag" must not be empty');
  }
  // Пустая цепочка (0 позиций) — законное промежуточное состояние, как в UI:
  // запись создана, маршрут ещё не набран. Всё остальное — через рубеж.
  // Выключить можно и цепочку с маршрутом, который уже не годится, — как
  // переключателем в списке.
  final onlyOff = body.length == 1 && body['enabled'] == false;
  if (next.hops.isNotEmpty && !onlyOff) {
    await _requireValid(next, ctx, originalTag: tag);
  }
  if (body.containsKey('rewrite')) await _requireRewriteAccepted(next, ctx);
  await _requireMainDirectionKept(next, tag, chains, ctx);
  await _move(chain, body, ctx);
  final SourceChain saved;
  try {
    // §609 — тот же путь, что у формы: переименование на месте с
    // переписью ссылок; тег не менялся — обычный update.
    saved = await SettingsStorage.renameChain(tag, next);
  } on StateError catch (e) {
    throw Conflict(e.message);
  }
  if (saved.tag != tag) ctx.sub?.syncDetourRefsRetargeted({tag: saved.tag});
  final extras = await maybeRebuild(req, ctx);
  // Папку меняет перенос выше: в [saved] она прежняя.
  final now = (await SettingsStorage.getChains())
      .firstWhere((c) => c.tag == saved.tag, orElse: () => saved);
  return JsonResponse({...serializeChain(now), ...extras});
}

/// `folder_id`: перенос в папку и обратно, как «Move to folder» в списке.
Future<void> _move(
    SourceChain chain, Map<String, dynamic> body, DebugContext ctx) async {
  if (!body.containsKey('folder_id')) return;
  final to = body['folder_id'] == null ? '' : fieldString(body, 'folder_id')!;
  if (to == chain.folderId) return;
  if (to.isNotEmpty &&
      !ctx
          .requireSub()
          .entries
          .any((e) => e.id == to && e.list is FolderServers)) {
    throw BadRequest('field "folder_id": no such folder "$to"');
  }
  final v = (await SettingsStorage.moveChainToFolder(chain.tag, to)).violation;
  if (v != null) {
    throw Conflict('Not moved: chain "${v.chain}" starts from chain '
        '"${v.hop}", which has to stay above it in the list');
  }
}

/// Позиция на главное Направление не должна оставить его без серверов —
/// тот же отказ, что у формы цепочки (409). [originalTag] — тег правимой
/// записи в [chains] (null — новая).
Future<void> _requireMainDirectionKept(SourceChain next, String? originalTag,
    List<SourceChain> chains, DebugContext ctx) async {
  final sub = ctx.sub;
  if (sub == null) return;
  // Только позиции, добавленные этим сохранением (как у формы).
  final before = originalTag == null
      ? const <NodeLink>[]
      : chains.where((c) => c.tag == originalTag).firstOrNull?.hops ??
          const <NodeLink>[];
  final refusal = mainDirectionDetourRefusal(
    targets: [
      for (final h in next.hops)
        if (!before.contains(h)) h,
    ],
    lists: [for (final e in sub.entries) e.list],
    directions: await SettingsStorage.getDirections(),
    chains: [
      for (final c in chains) c.tag == originalTag ? next : c,
      if (originalTag == null) next,
    ],
    linkGroups: await SettingsStorage.getLinkGroups(),
  );
  if (refusal != null) throw Conflict(refusal.renderEn());
}

Future<DebugResponse> _delete(String tag, DebugRequest req, DebugContext ctx) async {
  final chains = await SettingsStorage.getChains();
  if (!chains.any((c) => c.tag == tag)) throw NotFound('chain: $tag');
  // §393 D2 — каскад: позиции с этим тегом уходят из ОСТАЛЬНЫХ цепочек, сами
  // они остаются. Рекурсия только через цепочки-позиции: удаление A убирает
  // позицию A из B, а B живёт дальше (возможно, укороченной).
  // Задача 790 — правила, route_final и DNS на цепочке переходят на одну
  // цель замены, как у DELETE /directions; без параметра — vpn-1.
  final target = req.q('target') ?? 'vpn-1';
  final allowed = deleteReplacementTags(await SettingsStorage.getDirections(), tag);
  if (!allowed.contains(target)) {
    throw BadRequest('target "$target" is not a replacement target; '
        'allowed: ${allowed.join(', ')}');
  }
  final healed = await SettingsStorage.deleteChain(tag, to: target);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'chains-delete',
    'tag': tag,
    // Кого задело и насколько: цепочка ниже двух позиций теперь не эмитится
    // (`chainEmitError`), цепочка 3+ хопов эмитится УКОРОЧЕННЫМ маршрутом.
    // Агент обязан увидеть это в ответе, а не по пропавшему хопу в конфиге.
    'healed': {'chain_positions': healed.positions, 'target': target},
    'chains_touched': healed.touched,
    ...extras,
  });
}

/// `rewrite` правит тело узла на позициях со второй, и негодное поле ядро
/// отвергает всем конфигом: VPN не включился бы. Тело с патчем проверяет ядро;
/// нет собранного конфига или ядра — сохраняется, как раньше.
Future<void> _requireRewriteAccepted(SourceChain c, DebugContext ctx) async {
  if (c.rewrite.isEmpty) return;
  final config = ctx.home?.state.configModel ?? const ParsedConfig.empty();
  for (final MapEntry(key: type, value: patch) in c.rewrite.entries) {
    // Образец тела этого типа — любой узел собранного конфига.
    final body = config.byTag.values
        .map((n) => n.raw)
        .where((r) => r['type'] == type)
        .firstOrNull;
    if (body == null || patch is! Map) continue;
    final next = _merged(body, patch) as Map
      ..remove('detour');
    final why = await coreRejectionOf(jsonEncode(next), SourceDialect.singbox);
    if (why != null) {
      throw BadRequest('field "rewrite": the core does not take "$type" with '
          'this change: $why');
    }
  }
}

/// RFC 7396: `null` удаляет ключ, объект сливается, прочее заменяется.
Object? _merged(Object? to, Object? patch) {
  if (patch is! Map) return patch;
  final out = <String, dynamic>{
    if (to is Map) ...to.cast<String, dynamic>(),
  };
  for (final MapEntry(:key, :value) in patch.entries) {
    value == null ? out.remove(key) : out['$key'] = _merged(out[key], value);
  }
  return out;
}

/// §393 L4 — тот же рубеж, что запирает «сохранить» в форме.
///
/// Блокирующая находка → 400 с её машинным кодом ([ChainIssueCode]) и текстом
/// формы. Предупреждения и справки (потерянная позиция, detour на входе)
/// write не запрещают — это осознанный выбор пользователя, а не сломанный
/// конфиг: ровно та же граница, что у [chainFormCanSave].
Future<void> _requireValid(
  SourceChain chain,
  DebugContext ctx, {
  bool isNew = false,
  String? originalTag,
}) async {
  // §609 — при переименовании своя запись на диске ещё под старым тегом.
  final selfTag = originalTag ?? chain.tag;
  final chains = await SettingsStorage.getChains();
  final directions = await SettingsStorage.getDirections();
  // Список цепочек с ПОДСТАВЛЕННЫМ кандидатом: порядок нормативен (ссылка
  // только на цепочку ВЫШЕ по общему списку источников), а редактируемая
  // версия может отличаться от лежащей на диске.
  //
  // §393 D3 — создаваемой на диске ещё нет: она встанет в КОНЕЦ общего списка
  // (`_createChain`), и валидация обязана видеть её ровно там. Подставить её
  // в начало значило бы разрешить ссылку вперёд, которую сборка потом
  // деградирует, — 201 на цепочку, которая не соберётся.
  final ordered = isNew
      ? [...chains, chain]
      : [
          for (final c in chains)
            if (c.tag == selfTag) chain else c,
        ];
  final config = ctx.home?.state.configModel ?? const ParsedConfig.empty();
  // §439 — пул ссылок: позиция-ссылка сверяется с кандидатами финальным тегом.
  final lists = [
    for (final e in ctx.sub?.entries ?? const <SubscriptionEntry>[]) e.list,
  ];
  final pool = computeNodeLinkPool(lists, directions: directions);
  final candidates = chainHopLookup(collectChainHopTargets(
    config: config,
    directions: directions,
    chains: ordered,
    selfTag: chain.tag,
    pool: pool,
  ));
  // Группа, ведущая обратно в цепочку: в редакторе такую не выбрать.
  final leadsBack = detourGroupLoopCheck(
    holder: [NodeLink(tag: chain.tag)],
    lists: lists,
    directions: directions,
    linkGroups: await SettingsStorage.getLinkGroups(),
    chains: ordered,
  );
  for (final hop in chain.hops) {
    if (!hop.isRoot || !leadsBack(hop.tag)) continue;
    throw BadRequest('Not saved: this would make a loop. The chain '
        '"${chain.tag}" goes through the group "${hop.tag}", and that group '
        'leads back to "${chain.tag}", so it could not connect. Pick another '
        'hop, or take "${chain.tag}" out of "${hop.tag}" first.');
  }
  final issues = validateChainForm(
    ChainFormState.of(chain, pool: pool, lists: lists),
    ChainFormContext(
      candidates: candidates,
      targetsKnown: chainTargetsKnown(config),
      // Тег занят кем-то ДРУГИМ: Направлением, другой цепочкой, узлом
      // конфига. Свой тег не считается — цепочка занимает своё же имя.
      takenTags: {
        for (final d in directions) d.tag,
        // §609 — «свой» = сама запись (по ссылке, тег у неё мог смениться)
        // и её прежний тег в конфиге; тёзка нового тега — чужой.
        for (final c in ordered)
          if (!identical(c, chain)) c.tag,
        for (final t in config.byTag.keys)
          if (t != selfTag) t,
      },
      originalTag: selfTag,
    ),
  );
  final blocker = issues.where((i) => i.blocks).firstOrNull;
  if (blocker != null) {
    throw BadRequest('chain ${chain.tag} rejected '
        '(${blocker.code.name}): ${blocker.message}');
  }
}

const _chainFields = {'tag', 'enabled', 'hops', 'rewrite'};

/// `PATCH`: ещё и папка (`""` или null — корень списка).
const _chainPatchFields = {..._chainFields, 'folder_id'};

/// Поля, которых у цепочки нет: §594 (`label`), §761 (остальные — их отвергает
/// ядро) и место записи в списке.
const _chainNotes = {
  'label': 'field "label" was removed: the chain name is its tag, use "tag"',
  'idle_timeout': 'field "idle_timeout" was removed',
  'strip_evasion': 'field "strip_evasion" was removed',
  'strip': 'field "strip" was removed',
  'folder_id': 'field "folder_id" is not read here: create the chain, then '
      'PATCH /chains/{tag} {"folder_id": ...}',
};

/// Применяет PATCH-поля body к [c]. Возвращает новую цепочку или null, если
/// ни одно изменяемое поле не передано. Бросает [BadRequest] на невалидные
/// значения.
SourceChain? _applyPatch(SourceChain c, Map<String, dynamic> body,
    {bool tagConsumed = false}) {
  // POST применяет `tag` выше (пожелание для СОЗДАНИЯ); PATCH — здесь: §609,
  // тег редактируется, ссылки на старый переписывает storage
  // ([SettingsStorage.renameChain]).
  final tag = tagConsumed ? null : fieldString(body, 'tag')?.trim();

  final enabled = fieldBool(body, 'enabled');
  // §439 (D-112) — позиции ссылками `{folder_id?, tag}`; строка — корневая
  // ссылка (форма до 2.23.3).
  final hops = fieldNodeLinkList(body, 'hops');

  // `rewrite` — произвольный JSON merge-patch по типам outbound'ов (RFC 7396),
  // формой не правится: `null` внутри патча УДАЛЯЕТ ключ, и «чистка пустого»
  // сломала бы round-trip. Проверяем только форму верхнего уровня.
  Map<String, dynamic>? rewrite;
  if (body.containsKey('rewrite')) {
    final raw = body['rewrite'];
    if (raw is! Map) {
      throw BadRequest('field "rewrite" must be object, got ${raw.runtimeType}');
    }
    rewrite = <String, dynamic>{};
    for (final e in raw.entries) {
      final key = e.key;
      if (key is! String) {
        throw BadRequest('field "rewrite" keys must be strings, got ${key.runtimeType}');
      }
      rewrite[key] = e.value;
    }
  }

  final changed = tag != null ||
      enabled != null ||
      hops != null ||
      rewrite != null;
  if (!changed) return null;

  return c.copyWith(
    tag: tag,
    enabled: enabled,
    hops: hops,
    rewrite: rewrite,
  );
}
