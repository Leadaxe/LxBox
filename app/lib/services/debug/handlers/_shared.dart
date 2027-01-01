import 'dart:math' show max;

import '../../../controllers/subscription_controller.dart';
import '../../../models/codec/node_link_record.dart';
import '../../../models/direction.dart' show deleteReplacementTags;
import '../../../models/node_link.dart';
import '../../../models/node_spec.dart' show NodeSpec;
import '../../../models/node_warning.dart';
import '../../../models/source_dialect.dart';
import '../../../models/tls_policy.dart';
import '../../../models/server_list.dart';
import '../../../models/template_vars.dart';
import '../../builder/check_payload.dart' show coreRejectionOf;
import '../../builder/core_chain_capability.dart' show CoreVersionCache;
import '../../builder/handshake_detour.dart'
    show
        kHandshakeDetourUnavailableCode,
        handshakeRefusal,
        sourceHandshakeDetourOf,
        takesHandshakeDetour;
import '../../core_duration.dart';
import '../../detour_loops.dart';
import '../../node_link_address.dart' show nodeAddressIn;
import '../../preset_nodes_view.dart' show kTunnelIngressNodeTypes, kTunnelRoutesNodeTypes;
import '../../parser/body_decoder.dart';
import '../../parser/parse_all.dart';
import '../../parser/source_classify.dart';
import '../../rule_target_facts.dart';
import '../../settings_storage.dart';
import '../../warp/warp_server.dart' show warpHttp2Only;
import '../context.dart';
import '../contract/errors.dart';
import '../serializers/subs.dart' show serializeParseDrop;
import '../transport/request.dart';

/// Имя из пути: пробел, кириллица, эмодзи и `:` приходят закодированными.
String pathItem(String s) {
  try {
    return Uri.decodeComponent(s);
  } on ArgumentError {
    return s;
  }
}

/// Почему `generateConfig` ничего не собрал. Пустой причины не бывает: без
/// ошибки сборку пропускают закрытый конфиг и контроллер прежних настроек.
String buildFailure(SubscriptionController sub) =>
    sub.lastError?.renderEn() ??
    (sub.stale
        ? 'the settings were replaced and the main screen has not reopened '
            'with them yet; bring the app to the front and repeat'
        : 'skipped: the config is locked (GET /state/config_locked)');

/// `?rebuild=true` на любом CRUD-хендлере: после успешного write'а
/// триггерит `SubscriptionController.generateConfig()` +
/// `HomeController.saveParsedConfig(...)`. Возвращает extras для
/// body ответа:
///
/// - rebuild не запрошен → `{}` (не добавляет ключей).
/// - rebuild прошёл → `{'rebuilt': true, 'config_bytes': N}`.
/// - rebuild свалился → `{'rebuilt': false, 'rebuild_error': '...'}`.
///   Write уже успел — статус 200/201 остаётся, ошибка под своим ключом.
Future<Map<String, Object?>> maybeRebuild(DebugRequest req, DebugContext ctx) async {
  if (!req.qBool('rebuild')) return const {};
  final sub = ctx.requireSub();
  final home = ctx.requireHome();
  try {
    final json = await sub.generateConfig();
    if (json == null) {
      return {
        'rebuilt': false,
        'rebuild_error': 'generate failed: ${buildFailure(sub)}',
      };
    }
    final saved = await home.saveParsedConfig(json);
    if (!saved) {
      return {
        'rebuilt': false,
        'rebuild_error': 'saveParsedConfig returned false',
      };
    }
    return {'rebuilt': true, 'config_bytes': json.length};
  } catch (e) {
    return {'rebuilt': false, 'rebuild_error': e.toString()};
  }
}

/// Strict extractor: ключ из Map должен иметь нужный тип или отсутствовать.
/// Присутствие ключа с null или wrong-type → [BadRequest].
bool? fieldBool(Map<String, dynamic> m, String key) {
  if (!m.containsKey(key)) return null;
  final v = m[key];
  if (v is bool) return v;
  throw BadRequest('field "$key" must be bool, got ${v.runtimeType}');
}

String? fieldString(Map<String, dynamic> m, String key) {
  if (!m.containsKey(key)) return null;
  final v = m[key];
  if (v is String) return v;
  throw BadRequest('field "$key" must be string, got ${v.runtimeType}');
}

int? fieldInt(Map<String, dynamic> m, String key) {
  if (!m.containsKey(key)) return null;
  final v = m[key];
  if (v is int) return v;
  throw BadRequest('field "$key" must be int, got ${v.runtimeType}');
}

List<String>? fieldStringList(Map<String, dynamic> m, String key) {
  if (!m.containsKey(key)) return null;
  final v = m[key];
  if (v is List) {
    return v.map((e) {
      if (e is String) return e;
      throw BadRequest('field "$key" must be list of strings');
    }).toList();
  }
  throw BadRequest('field "$key" must be array, got ${v.runtimeType}');
}

/// §439 (D-112) — поле-ссылка на узел: объект `{folder_id?, tag}`. Терпимо:
/// строка — корневая ссылка `{tag}` (форма до 2.23.3), `null` и пустой тег —
/// ссылки нет ([NodeLink.none]). Ключа нет — `null` (не трогать).
NodeLink? fieldNodeLink(Map<String, dynamic> m, String key) {
  if (!m.containsKey(key)) return null;
  final v = m[key];
  if (v == null) return NodeLink.none;
  final link = nodeLinkFromRecord(v);
  if (link == null) {
    throw BadRequest('field "$key" must be {"folder_id"?: string, "tag": '
        'string}, a string or null, got ${v.runtimeType}');
  }
  return link.tag.isEmpty ? NodeLink.none : link;
}

/// §439 — список ссылок на узлы (позиции цепочки): элементы как у
/// [fieldNodeLink], пустой тег остаётся позицией (её ловит проверка цепочки).
List<NodeLink>? fieldNodeLinkList(Map<String, dynamic> m, String key) {
  if (!m.containsKey(key)) return null;
  final v = m[key];
  if (v is! List) {
    throw BadRequest('field "$key" must be array, got ${v.runtimeType}');
  }
  return [
    for (final e in v)
      nodeLinkFromRecord(e) ??
          (throw BadRequest('field "$key" must be a list of '
              '{"folder_id"?: string, "tag": string} or strings')),
  ];
}

List<int>? fieldIntList(Map<String, dynamic> m, String key) {
  if (!m.containsKey(key)) return null;
  final v = m[key];
  if (v is List) {
    return v.map((e) {
      if (e is int) return e;
      throw BadRequest('field "$key" must be list of ints');
    }).toList();
  }
  throw BadRequest('field "$key" must be array, got ${v.runtimeType}');
}

/// Парсит JSON-object → `Map<String, String>`. Значения приводятся к string
/// via `toString()` (`null` → `""`). Используется для `vars_values`
/// в preset-rule'ах.
Map<String, String>? fieldStringMap(Map<String, dynamic> m, String key) {
  if (!m.containsKey(key)) return null;
  final v = m[key];
  if (v is Map) {
    return {
      for (final e in v.entries)
        if (e.key is String) e.key as String: e.value?.toString() ?? '',
    };
  }
  throw BadRequest('field "$key" must be object, got ${v.runtimeType}');
}

/// §636 — частичная правка TLS-политики из ключа `tls` тела: ключа нет —
/// `null` (не трогать); поле, которого нет в объекте, не меняется; `null` —
/// сброс в «наследовать». Пауза проверяется той же функцией, что в UI и
/// сборке ([parseCoreDurationNanos]).
TlsPolicy? fieldTlsPatch(Map<String, dynamic> m, TlsPolicy current) {
  if (!m.containsKey('tls')) return null;
  final raw = m['tls'];
  if (raw is! Map) throw const BadRequest('field "tls" must be an object');
  final patch = raw.cast<String, dynamic>();
  for (final k in patch.keys) {
    if (!TlsPolicy.keys.contains(k)) {
      throw BadRequest('field "tls.$k" is unknown; expected one of '
          '${TlsPolicy.keys.join(', ')}');
    }
  }
  final TlsPolicy next;
  try {
    next = current.patched(patch);
  } on FormatException catch (e) {
    throw BadRequest('field ${e.message}');
  }
  final delay = next.fallbackDelay;
  if (patch.containsKey('fallback_delay') &&
      delay != null &&
      parseCoreDurationNanos(delay) == null) {
    throw BadRequest('field "tls.fallback_delay": "$delay" is not a duration '
        'like 500ms or 1s');
  }
  return next;
}

/// Задача 790 — `?target=`: куда уходят правила, `route_final` и DNS-серверы
/// удаляемых серверов [tags]. На серверы ссылаются, а замены нет — 409 со
/// списком ссылок: молча трафик не переводим (владелец, 19.12.2026).
Future<String> deleteTarget(DebugRequest req, List<String> tags,
    {String nothing = 'nothing deleted'}) async {
  final target = req.q('target');
  final allowed =
      deleteReplacementTags(await SettingsStorage.getDirections(), '');
  if (target != null) {
    if (allowed.contains(target)) return target;
    throw BadRequest('target "$target" is not a replacement target; '
        'allowed: ${allowed.join(', ')}');
  }
  if (tags.isEmpty) return 'vpn-1';
  final refs = await SettingsStorage.outboundRefImpact(tags);
  final conflicts = <Map<String, Object?>>[
    for (final name in refs.rules) {'kind': 'rule', 'name': name},
    if (refs.routeFinal) {'kind': 'route_final'},
    for (final tag in refs.dnsServers) {'kind': 'dns_server', 'name': tag},
  ];
  if (conflicts.isEmpty) return 'vpn-1';
  final who = [
    if (refs.rules.isNotEmpty)
      'rules ${refs.rules.map((n) => '"$n"').join(', ')}',
    if (refs.routeFinal) 'route_final',
    if (refs.dnsServers.isNotEmpty)
      'DNS servers ${refs.dnsServers.map((n) => '"$n"').join(', ')}',
  ].join('; ');
  throw Conflict(
      'in use by $who; $nothing. Repeat with ?target=<replacement>: '
      '${allowed.join(', ')}',
      conflicts: conflicts);
}

/// 031F — проверка поля `raw` до записи, одна для одиночного сервера
/// (`PATCH /subs/{id}`) и члена папки (`PATCH /folders/{id}/members/{idx}`).
/// Текст — новый вход, как на Save вкладки Source (§722): вид определяет
/// движок, документ обрезается до узловых массивов. [currentRaw] и [current] —
/// текст и узел записи сейчас. Отказ — 400; другой тип протокола без [force] —
/// 409: чаще всего это ошибка в адресе узла.
Future<SourceItem> checkNodeRaw(
  String raw, {
  required String currentRaw,
  required NodeSpec? current,
  required bool force,
}) async {
  if (raw.trim().isEmpty) throw const BadRequest('field "raw" is empty');
  final c = classifySource(raw);
  if (c.jsonError != null) {
    throw BadRequest('raw rejected: invalid JSON: ${c.jsonError}');
  }
  if (c.items.isEmpty) {
    throw const BadRequest('raw rejected: not a node (link, WireGuard .conf, '
        'sing-box or Xray outbound, or a document with outbounds/endpoints)');
  }
  final dropped = <NodeWarning>[];
  final (:nodes, :written) = _nodesOf(raw, dropped);
  // Запись с несколькими узлами (документ с двумя корнями) остаётся
  // правимой: прочитанный `raw` принимается обратно.
  final limit = max(1, _nodesOf(currentRaw).written);
  // Массив — форма ввода, а не хранения: из него записался бы один элемент.
  if (c.items.length > 1 || written > limit) {
    throw BadRequest('raw rejected: ${max(c.items.length, written)} nodes, '
        'expected $limit; add other nodes with a separate POST');
  }
  if (nodes.isEmpty) {
    throw BadRequest(
        'raw rejected: no node could be parsed, '
        'the current one is kept${handshakeKeyHint(dropped)}',
        dropped: [
          for (final w in dropped)
            if (w is RegistryWarning) serializeParseDrop(w),
        ]);
  }
  final helper = _foreignHelper(nodes);
  if (helper != null &&
      helper != (current == null ? null : sourceHandshakeDetourOf(current))) {
    throw BadRequest('raw rejected: $kHandshakeKeyInText');
  }
  final was = current?.protocol;
  final now = nodes.first.protocol;
  if (!force && was != null && was != now) {
    throw Conflict('raw changes the node type from $was to $now, the current '
        'node is kept; send "force": true to replace it');
  }
  final item = c.items.first;
  await _requireCoreAccepts(item.text, item.dialect);
  return item;
}

/// Узел текста [raw], принятого [checkNodeRaw].
NodeSpec? nodeOfRaw(String raw) => _nodesOf(raw).nodes.firstOrNull;

/// Узлы текста [raw] и число написанных — вместе с отвергнутыми записями и
/// неразобранными строками: иначе из двух узлов негодный пропал бы молча.
/// Повторы одного сервера в документе разбор схлопывает в один узел. Звено
/// цепочки (`detour`) — часть своего узла.
({List<NodeSpec> nodes, int written}) _nodesOf(String raw,
    [List<NodeWarning>? dropped]) {
  final decoded = decode(raw);
  final out = dropped ?? <NodeWarning>[];
  final nodes = parseAll(decoded, own: true, dropped: out);
  final lines = decoded is UriLines && decoded.records == null
      ? decoded.lines.length
      : 0;
  return (nodes: nodes, written: max(nodes.length + out.length, lines));
}

/// 031F — ворота ядра перед записью текста узла, как у Save экрана: JSON-узел
/// уходит в конфиг дословно. Отказ ядра — 422; ядро не ответило — сохранение
/// не блокируется.
Future<void> _requireCoreAccepts(String raw, SourceDialect dialect) async {
  final rejection = await coreRejectionOf(raw, dialect);
  if (rejection != null) {
    throw CoreRefused(rejection, field: 'raw');
  }
}

/// Узел WARP с помощником (`handshake_detour`) обычного detour не берёт: ядро
/// пару отвергает, и узел выпал бы из конфига — 400 с причиной. Detour папки
/// целиком сюда не относится: такой член сборка исключает и называет.
void _refuseDetourBesideHelper(ServerList list, Iterable<NodeSpec> nodes) {
  for (final n in nodes) {
    if (!takesHandshakeDetour(n)) continue;
    final helper = switch (list) {
      final UserServer u => u.handshakeDetour,
      final FolderServers f when nodes.length == 1 => f.members
              .where((m) => identical(m.node, n))
              .firstOrNull
              ?.handshakeDetour ??
          NodeLink.none,
      _ => NodeLink.none,
    };
    if (helper.isEmpty) continue;
    throw BadRequest('Not saved: "${n.tag}" opens through a handshake detour '
        '("${helper.tag}"), and the core does not take a detour beside it. '
        'Remove it first: PATCH /nodes/{tag} {"handshake_detour": null}.');
  }
}

/// Detour [link] у узлов [nodes] источника [list] замкнул бы круг — 400 с кругом
/// по именам. Проверка та же, что приглушает цель в пикере.
Future<void> refuseDetourLoop(SubscriptionController sub, ServerList list,
    Iterable<NodeSpec> nodes, NodeLink link) async {
  if (link.isNotEmpty) _refuseDetourBesideHelper(list, nodes);
  final why = await detourLoopRefusal(
    holder: [for (final n in nodes) ?nodeAddressIn(list, n)],
    link: link,
    lists: [for (final e in sub.entries) e.list],
  );
  if (why != null) throw BadRequest(why);
}

/// Ключ `handshake_detour` в тексте узла не действует, а сам узел с ним
/// остаётся вне конфига.
const kHandshakeKeyInText =
    '"handshake_detour" inside the server text is not used and keeps the '
    'server out of the config; leave it out of the text and set it with '
    'PATCH /nodes/{tag} {"handshake_detour": ...}';

/// Поле видно в ответах сервера и члена папки, меняется другим вызовом.
const kDirectViaDetourFieldNote = 'field "$kDirectViaDetourKey" is not changed '
    'here; use PATCH /nodes/{tag} {"$kDirectViaDetourKey": true}';

const kHandshakeFieldNote = 'field "handshake_detour" is not changed here; use '
    'PATCH /nodes/{tag} {"handshake_detour": ...}';

String? _foreignHelper(Iterable<NodeSpec> nodes) =>
    nodes.map(sourceHandshakeDetourOf).nonNulls.firstOrNull;

/// Хвост отказа правке текста, когда разбор отверг узел из-за ключа в нём
/// ([dropped] — причины разбора); иначе пусто.
String handshakeKeyHint(Iterable<NodeWarning> dropped) => dropped.any((w) =>
        w is RegistryWarning && w.code == kHandshakeDetourUnavailableCode)
    ? '. $kHandshakeKeyInText'
    : '';

/// Поле ответа на вставку: ссылки, убранные из текста, — серверов с такими
/// тегами в нём не было.
Map<String, Object?> removedLinksField(SubscriptionController sub) =>
    sub.lastRemovedLinks.isEmpty
        ? const {}
        : {
            'links_removed': [
              for (final l in sub.lastRemovedLinks)
                {'tag': l.tag, 'field': l.field, 'target': l.target},
            ],
            'links_note': 'no such servers in the pasted text; set a link with '
                'PATCH /nodes/{tag} {"detour": ...} or {"handshake_detour": ...}',
          };

/// Помощник WARP [link] узла [node] источника [list]: те же условия, что на
/// экране узла и у сборки. Иначе узел молча остался бы вне конфига — 400 с
/// причиной и тем, что сделать.
Future<void> refuseHandshakeDetour(SubscriptionController sub, ServerList list,
    NodeSpec node, NodeLink link) async {
  if (link.isEmpty) return;
  if (!takesHandshakeDetour(node)) {
    throw BadRequest('Not saved: "${node.tag}" is ${node.protocol}, and a '
        'handshake detour works only with Cloudflare WARP over MASQUE '
        '(POST /warp/quick adds one). For other servers use "detour".');
  }
  final member = list is FolderServers
      ? list.members.where((m) => identical(m.node, node)).firstOrNull
      : null;
  final own = switch (list) {
    final UserServer u => u.detourPolicy.overrideDetour,
    _ => member?.detour ?? NodeLink.none,
  };
  if (own.isNotEmpty) {
    throw BadRequest('Not saved: "${node.tag}" has a detour ("${own.tag}"), '
        'and the core does not take a handshake detour beside it. Remove it '
        'first: PATCH /nodes/{tag} {"detour": null}.');
  }
  final policy = list.detourPolicy;
  if (member != null &&
      policy.useDetourServers &&
      policy.overrideDetour.isNotEmpty) {
    throw BadRequest('Not saved: the folder of "${node.tag}" has a detour '
        '("${policy.overrideDetour.tag}"), and the core does not take a '
        'handshake detour beside it. Remove it first: PATCH /subs/${list.id} '
        '{"override_detour": null}.');
  }
  final refusal = handshakeRefusal(
    node.emit(TemplateVars.empty).map,
    hasDetour: node.chained != null,
    coreVersion: CoreVersionCache.known,
  );
  if (refusal != null) {
    throw BadRequest('Not saved: "${node.tag}" cannot take a handshake '
        'detour: ${refusal.reason}.'
        '${warpHttp2Only(node) ? ' Choose another HTTP version: PATCH '
            '/nodes/{tag} {"vhttp": "auto"}.' : ''}');
  }
  final holder = [?nodeAddressIn(list, node)];
  final lists = [for (final e in sub.entries) e.list];
  final loop = await detourLoopRefusal(holder: holder, link: link, lists: lists);
  if (loop != null) throw BadRequest(loop);
  final fault = handshakeHelperFault(
    link,
    holder: holder,
    lists: lists,
    directions: await SettingsStorage.getDirections(),
    linkGroups: await SettingsStorage.getLinkGroups(),
    chains: await SettingsStorage.getChains(),
  );
  if (fault != null) {
    throw BadRequest('Not saved: "${link.tag}" cannot be a handshake detour: '
        '$fault. Use a server, a Direction or a group of servers; a server of '
        'a folder or a subscription is {"folder_id": "<its id>", "tag": '
        '"<its tag there>"}.');
  }
}

/// Переключатели записи узла (Tailscale и входящие из туннеля): поле ответа →
/// флаг.
const kNodeFlagFields = {
  'skip_tailscale_presets': NodeRecordFlag.skipTailscalePresets,
  'allow_local': NodeRecordFlag.allowLocal,
  'allow_lan': NodeRecordFlag.allowLan,
  'allow_gateway': NodeRecordFlag.allowGateway,
  'own_routes': NodeRecordFlag.ownRoutes,
};

/// Переключатели узла [node] из тела. Включить тот, которого у этого узла на
/// экране нет, — 400: он ни на что бы не повлиял.
Map<NodeRecordFlag, bool> fieldNodeFlags(
    Map<String, dynamic> body, NodeSpec? node) {
  final out = <NodeRecordFlag, bool>{};
  final type = node?.emit(TemplateVars.empty).map['type'];
  for (final MapEntry(:key, value: flag) in kNodeFlagFields.entries) {
    final on = fieldBool(body, key);
    if (on == null) continue;
    final types = switch (flag) {
      NodeRecordFlag.skipTailscalePresets => const {'tailscale'},
      NodeRecordFlag.ownRoutes => kTunnelRoutesNodeTypes,
      _ => kTunnelIngressNodeTypes,
    };
    if (on && !types.contains(type)) {
      throw BadRequest('Not saved: "$key" has no effect on '
          '"${node?.tag ?? ''}" ($type); it works for '
          '${types.join(', ')}');
    }
    out[flag] = on;
  }
  return out;
}

/// Имя сервера или группы из запроса [name] — тегом работающего конфига.
/// Модель сжимает двойные пробелы имён провайдера: нет точного тега — берётся
/// единственный, который отличается только пробелами.
String coreTag(DebugContext ctx, String name) => tagIgnoringSpaces(
    ctx.home?.state.activeModel.byTag.keys ?? const [], name);

/// [name] из [tags]: буква в букву, иначе единственный с другими пробелами;
/// не нашёлся — как назвали.
String tagIgnoringSpaces(Iterable<String> tags, String name) {
  if (name.isEmpty || tags.contains(name)) return name;
  String flat(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');
  final asked = flat(name);
  final fit = [
    for (final t in tags)
      if (flat(t) == asked) t,
  ];
  return fit.length == 1 ? fit.single : name;
}

/// 790 — имя цели для правила или запрос, которым папка [list] станет группой.
Future<Map<String, Object?>> sourceTargetFields(
        SubscriptionController sub, ServerList list) async =>
    list is UserServer
        ? const {}
        : (await ruleTargetFacts(sub)).ofSource(list);

Future<RuleTargetFacts> ruleTargetFacts(SubscriptionController sub) =>
    RuleTargetFacts.load(
      [for (final e in sub.entries) e.list],
      titles: {for (final e in sub.entries) e.id: e.displayName},
    );
