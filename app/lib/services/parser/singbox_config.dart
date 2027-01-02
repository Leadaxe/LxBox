/// §368 — разбор sing-box JSON: одиночный outbound, массив outbound'ов,
/// полный конфиг и массив автономных конфигов.
///
/// Паритет с Xray-веткой (§321/§322/§342): те же шесть принципов — N узлов из
/// элемента, приоритет имён от одиночных к многоузловым, дедуп по идентичности,
/// таблица синонимов, warning вместо молчаливой потери, группы. Отличия схем
/// (`remarks` против собственного `tag`, `dialerProxy` против `detour`)
/// разобраны в спеке §3.
///
/// Ядро одно — обход **массива конфигов**; остальные три формы нормализуются к
/// нему вызывающим (`parse_all.dart`).
library;

import 'dart:convert';

import '../../models/auto_select.dart';
import '../../models/body_address.dart';
import '../../models/handshake_block.dart';
import '../../models/node_link.dart';
import '../../models/node_spec.dart';
import '../../models/node_warning.dart';
import '../node_hash.dart';
import '../contract/body_edit.dart' show settleSanitized;
import '../contract/body_sanitizer.dart';
import '../contract/group_genus.dart';
import '../contract/registry.dart';
import '../node_identity.dart';
import 'engine/engine_mapper.dart' show foreignExtensionReject;
import 'authored_scope.dart'
    show parsingAuthoredBody, parsingOwnSource, singboxBodySource;
import 'json_parsers.dart';
import 'uri_utils.dart';

// §404 — `kMaxDetourDepth` переехал в `uri_utils` (лимит общий с Xray-веткой,
// иначе вышел бы круговой импорт). Ре-экспорт держит прежний адрес имени:
// импортёры `singbox_config` его уже видели.
export 'uri_utils.dart' show kMaxDetourDepth;

/// §368 §3.1 — служебные типы sing-box: не серверы, узлами не становятся.
///
/// Своя константа, НЕ переиспользует `_kXrayServiceProtocols`: наборы совпадают
/// по смыслу, но не по написанию (`freedom` против `direct`), и связать их
/// значит сломаться при первом расхождении схем. `block`/`dns` удалены из ядра
/// в 1.11, но встречаются в конфигах, которые пользователь переносит.
const _kSingboxServiceTypes = {'direct', 'block', 'dns'};

/// §368 §3.1 / §565 — типы-группы (род, `genus.values` реестра): узлом-
/// сервером не становятся, приезжают как `AutoSelectSpec` (§5).
bool _isGroupType(String type) => GroupGenus.isKnown(type);

/// Разбор массива sing-box конфигов в список узлов.
///
/// Каждый элемент — самостоятельный конфиг со своими `outbounds`/`endpoints`
/// (форма подписки, §2). Одиночный конфиг — массив из одного элемента; ветвления
/// по форме внутри нет.
///
/// Не бросает: битая форма отдельного outbound'а гасится на его гранулярности,
/// соседи и остальная подписка живут (§3.5).
///
/// §561 — [dropped] (необязательный) собирает причины отбраковки записей
/// боевого прохода: тип вне ядра, битая форма. Только туда — на соседний
/// узел они не вешаются.
List<NodeSpec> parseSingboxConfigs(List<Map<String, dynamic>> configs,
    {List<NodeWarning>? dropped}) {
  if (configs.isEmpty) return const [];

  // §321 P4 / §404 D-086 — накопитель ПОДПИСЕЙ дедупа на всю подписку. Между
  // подписками дедуп НЕ работает намеренно: разные источники = разные
  // tag_prefix/detour_policy.
  final seen = <String>{};
  // §321 P6 — тег провайдера → ключ ПУЛА (`nodeIdentityKey`). Копится по ВСЕЙ
  // подписке: и состав группы, и detour могут ссылаться на тег соседнего
  // элемента. Гранулярность намеренно грубее подписи дедупа: `selector`
  // называет СЕРВЕР, а не конкретную запись подписки.
  final synonyms = <String, String>{};

  // §342 — ДВА прохода. Проход 1 (черновой, узлы выбрасываются): элементы от
  // одиночных к многоузловым, чтобы право назвать сервер досталось элементу с
  // осмысленным именем, а не пулу. Здесь же копится таблица синонимов и
  // владение идентичностями.
  //
  // Сортировка обязана быть СТАБИЛЬНОЙ, а List.sort в Dart стабилен только до
  // ~32 элементов — индекс в компараторе делает порядок связок детерминированно
  // авторским на подписке любого размера (§342).
  final indexed = configs.asMap().entries.toList()
    ..sort((a, b) {
      final byPayload = _payloadCount(a.value).compareTo(_payloadCount(b.value));
      return byPayload != 0 ? byPayload : a.key.compareTo(b.key);
    });

  final owner = <String, Map<String, dynamic>>{};
  for (final e in indexed) {
    final before = seen.toSet();
    _parseOne(e.value,
        seen: seen,
        synonyms: synonyms,
        pendingGroups: Map<AutoSelectSpec, _GroupRefs>.identity());
    for (final id in seen.difference(before)) {
      owner[id] = e.value;
    }
  }

  // Проход 2 (боевой) — элементы строго в порядке файла; элемент выпускает
  // только те серверы, что закреплены за ним в проходе 1. Имена те же, позиции
  // авторские.
  final result = <NodeSpec>[];
  final groups = Map<AutoSelectSpec, _GroupRefs>.identity();
  for (final cfg in configs) {
    result.addAll(_parseOne(
      cfg,
      // `seen` этого прохода свой: общий накопитель уже полон, и дедуп-`continue`
      // съел бы все узлы. Владение передаём через `ownedBy`.
      seen: <String>{},
      synonyms: synonyms,
      ownedBy: (sig) => identical(owner[sig], cfg),
      pendingGroups: groups,
      dropped: dropped,
    ));
  }
  return _bindGroupMembers(result, groups);
}

/// §439 — члены группы до связывания: узел этого конфига или ключ пула
/// соседнего элемента (§3.6), плюс число потерянных на разборе.
///
/// §565 — [def] — член, которого называет `default` selector'а (узел или
/// ключ пула), чтобы связывание перевело его в тот же сырой тег, что состав.
typedef _GroupRefs = ({List<Object> refs, int lost, Object? def});

/// §439 — состав групп → ссылки на СЫРЫЕ теги членов (NODE_LINK §2.2).
///
/// Сырой тег узла — тег, уникализированный в источнике (`sourceNodeRawTags`):
/// он зависит от соседей, поэтому связывание идёт по всему списку, после
/// разбора всех элементов. Ссылка без `folder_id` — «свой контейнер»
/// (NODE_LINK §5.1 № 8): id подписки парсер не знает, в хранение группа из
/// тела не пишется. Ключ пула соседнего элемента берёт последний узел с этим
/// ключом, как прежний резолв состава по ключу на сборке.
List<NodeSpec> _bindGroupMembers(
  List<NodeSpec> nodes,
  Map<AutoSelectSpec, _GroupRefs> groups,
) {
  if (groups.isEmpty) return nodes;
  final rawTags = sourceNodeRawTags(nodes);
  final byKey = <String, NodeSpec>{};
  for (final n in nodes) {
    if (n.isGroup) continue;
    final key = nodeIdentityKey(n);
    if (key != null) byKey[key] = n;
  }
  final out = <NodeSpec>[];
  for (final n in nodes) {
    final pending = n is AutoSelectSpec ? groups[n] : null;
    if (n is! AutoSelectSpec || pending == null) {
      out.add(n);
      continue;
    }
    final links = <NodeLink>[];
    var lost = pending.lost;
    for (final ref in pending.refs) {
      final node = ref is NodeSpec ? ref : byKey[ref];
      final raw = node == null ? null : rawTags[node];
      if (raw == null) {
        lost++;
        continue;
      }
      final link = NodeLink(tag: raw);
      if (!links.contains(link)) links.add(link);
    }
    if (lost > 0) n.warnings.add(GroupMemberMissingWarning(lost));
    // §5.1 — пустой urltest роняет старт ядра: группу без членов не выпускаем.
    if (links.isEmpty) continue;
    // §565 — `default` называет члена тем же сырым тегом, что и состав;
    // член, не давший узла, — прежняя строка (сборка отпустит её к первому
    // живому члену).
    final defRef = pending.def;
    final defNode = defRef is NodeSpec
        ? defRef
        : (defRef == null ? null : byKey[defRef]);
    final defRaw = defNode == null ? null : rawTags[defNode];
    out.add(n.copyWith(
      membership: ExplicitMembers(links),
      manualDefault: defRaw ?? n.manualDefault,
    )..sourceExtended = n.sourceExtended);
  }
  return out;
}

/// §368 §3.2 — сколько payload-элементов описывает конфиг. Служебные и группы
/// не в счёт: они есть почти в каждом конфиге и сортировку бы обнулили.
int _payloadCount(Map<String, dynamic> config) {
  var n = 0;
  for (final o in _allEntries(config)) {
    final type = o['type']?.toString() ?? '';
    if (_kSingboxServiceTypes.contains(type)) continue;
    if (_isGroupType(type)) continue;
    n++;
  }
  return n;
}

/// `outbounds` + `endpoints` одним списком (§3.1): WireGuard и MASQUE с
/// sing-box 1.11 живут в `endpoints`, правила для них те же.
///
/// `is`-проверки, не касты: конфиг пишет провайдер, любое поле может приехать
/// другого типа — каст уронил бы разбор всей подписки.
List<Map<String, dynamic>> _allEntries(Map<String, dynamic> config) {
  final out = <Map<String, dynamic>>[];
  for (final key in const ['outbounds', 'endpoints']) {
    final raw = config[key];
    if (raw is List) {
      // Дальше ключи Handshake detour только плоские, и в `rawSource` тоже.
      out.addAll(raw.whereType<Map<String, dynamic>>()..forEach(unfoldHandshake));
    }
  }
  return out;
}

/// Разбор ОДНОГО конфига. Общее тело обоих проходов §342.
List<NodeSpec> _parseOne(
  Map<String, dynamic> config, {
  required Set<String> seen,
  required Map<String, String> synonyms,
  required Map<AutoSelectSpec, _GroupRefs> pendingGroups,
  bool Function(String signature)? ownedBy,
  List<NodeWarning>? dropped,
}) {
  final entries = _allEntries(config);
  if (entries.isEmpty) return const [];

  // Тег → сырой entry. Основа резолва detour и состава групп.
  final byTag = <String, Map<String, dynamic>>{};
  for (final e in entries) {
    final tag = e['tag']?.toString() ?? '';
    if (tag.isNotEmpty) byTag.putIfAbsent(tag, () => e);
  }

  // §4 P3 / контракт 1.1.118 (D-128) — участники колец detour. Считаем
  // ПЕРВЫМИ: участник кольца — чья-то цель и иначе исчез бы в `detourTargets`
  // без следа (§3.5). Кольцо роняет ВСЕХ участников, и каждый оставляет
  // запись отбраковки на своей позиции — поэтому в кандидатах они остаются.
  final cycleMembers = _findCycleMembers(entries, byTag);

  // §4 P1 — цели detour: приезжают звеном владельца, самостоятельным узлом не
  // дублируются. Правило действует независимо от того, сколько узлов на цель
  // ссылается.
  final detourTargets = <String>{};
  for (final e in entries) {
    final d = e['detour'];
    if (d is! String || d.isEmpty) continue;
    detourTargets.add(d);
  }

  final extended = _prettyJson(config);

  // Кандидаты в узлы: payload, не служебные, не группы, не цели detour.
  final candidates = <Map<String, dynamic>>[];
  final groups = <Map<String, dynamic>>[];
  for (final e in entries) {
    final type = e['type']?.toString() ?? '';
    if (_kSingboxServiceTypes.contains(type)) continue;
    if (_isGroupType(type)) {
      groups.add(e);
      continue;
    }
    final tag = e['tag']?.toString() ?? '';
    if (tag.isNotEmpty &&
        detourTargets.contains(tag) &&
        !cycleMembers.contains(tag)) {
      continue;
    }
    candidates.add(e);
  }

  // §3.3 — теги, встречающиеся в конфиге больше раза: именем не служат, нужен
  // индексный фолбэк. Внутри валидного конфига теги уникальны, но файл пишет
  // провайдер, а в форме «массив конфигов» повтор между элементами обычен.
  final tagUses = <String, int>{};
  for (final e in candidates) {
    final t = e['tag']?.toString().trim() ?? '';
    if (t.isNotEmpty) tagUses[t] = (tagUses[t] ?? 0) + 1;
  }

  // Тег → готовый узел: нужен группам (§5.2), чтобы состав резолвился по
  // идентичности, а не по regex.
  final nodeByTag = <String, NodeSpec>{};
  final result = <NodeSpec>[];

  for (var i = 0; i < candidates.length; i++) {
    final ob = candidates[i];
    final rawTag = ob['tag']?.toString().trim() ?? '';
    // Контракт 1.1.118 (§591 п.4) — тип, который реестр объявляет
    // расширением другой стороны (hysteria v1): отбраковка своим кодом с
    // подсказкой, ДО модели и до правила «свой незнакомый тип» (§585).
    final foreign = foreignExtensionReject(ob['type']?.toString() ?? '');
    if (foreign != null) {
      dropped?.add(RegistryWarning(
        code: foreign.code,
        params: foreign.params,
        ownerTag: rawTag,
      ));
      continue;
    }
    // Контракт 1.1.272 — тип, который ядро создаёт себе само, в конфиге оно
    // отвергает целиком вместе с конфигом.
    if (ob['type'] case final String type
        when ContractRegistry.I.isInternalType(type)) {
      dropped?.add(RegistryWarning(
        code: 'protocol_unsupported',
        params: {'scheme': type},
        ownerTag: rawTag,
      ));
      continue;
    }
    try {
      // §454 — источник узла = оригинальный outbound (до подмены тега лейблом).
      final compact = _prettyJson(ob);
      final label = _entryLabel(tag: rawTag, index: i, tagUses: tagUses);
      final clean = _sanitizedEntry(_withLabel(ob, label));
      final spec = parseSingboxEntry(
            clean,
            rawSource: compact,
            sanitizedFrom: BodySource.singbox,
          ) ??
          _ownUnknownTypeNode(ob,
              label: label, rawSource: compact, clean: clean);
      if (spec == null) {
        // §561 — тип, которого ядро не ведёт: причина в `dropped[]` с тегом
        // записи (D-088), параметр `scheme` — значение поля `type`.
        final type = ob['type']?.toString() ?? '';
        dropped?.add(RegistryWarning(
          code: 'protocol_unsupported',
          params: {if (type.isNotEmpty) 'scheme': type},
          ownerTag: rawTag,
        ));
        continue;
      }

      // §321 P4/P6 — идентичность считаем от ГОТОВОГО узла, а не от сырого
      // JSON: конвертер один и уже отработал, так что инвариант «ключ совпадает
      // с nodeIdentityKey» выполняется по построению, а не по договорённости
      // (в Xray-ветке его приходилось держать вручную, дублируя quirk'и).
      final identity = nodeIdentityKey(spec);
      if (identity != null && rawTag.isNotEmpty) synonyms[rawTag] = identity;

      // §4 — detour-цепочка. Строим ДО дедупа (§404): путь дозвона входит в
      // подпись, значит без него дедуп не посчитать.
      //
      // Контракт 1.1.118 (D-128) — непригодная цепочка = fail-closed: узел
      // не эмитится, отбраковка в `dropped[]` с тегом записи. Узел с
      // деградировавшим маршрутом не должен молча идти напрямую.
      final (:chained, :reject) =
          _buildChain(ob, byTag, spec.warnings, rejectTag: rawTag);
      if (reject != null) {
        dropped?.add(reject);
        continue;
      }
      final node = chained == null ? spec : withChained(spec, chained);

      // §404 / D-086 — подпись записи для дедупа: эмиссия узла без tag/detour
      // + подпись пути дозвона, рекурсивно по хопам. Прежний ключ
      // `nodeIdentityKey` (четвёрка подключения) не видел ни транспорта, ни
      // релея: один сервер под двумя SNI и пара «прямая + BYPASS»
      // схлопывались в одну запись. `nodeIdentityKey` остался ключом ПУЛА
      // §322 — он выше отдан в `synonyms`.
      final signature = nodeDedupSignature(node);
      // §342 — чужой узел: право на него получил другой элемент. Пропускаем ДО
      // дедупа, чтобы `seen` этого прохода не застолбил подпись за нами.
      if (ownedBy != null && !ownedBy(signature)) continue;
      if (seen.contains(signature)) continue;
      seen.add(signature);

      // §302 — расширенный исходник: весь конфиг как пришёл (его
      // соседи-секции), только когда отличается от самого outbound'а.
      node.sourceExtended = extended == compact ? null : extended;

      if (rawTag.isNotEmpty) nodeByTag[rawTag] = node;
      result.add(node);
    } catch (_) {
      // §321 — «битые формы не роняют разбор целиком» на гранулярности УЗЛА:
      // мусорный тип поля бросает TypeError внутри конвертера, пропускаем этот
      // outbound. §561 — пропажа не молчаливая: форма не прочитана
      // (PARSING_PRINCIPLES §4.1), запись — в `dropped[]`, не на соседа.
      dropped?.add(
          RegistryWarning(code: 'form_unrecognized', ownerTag: rawTag));
    }
  }

  // §5 — группы ПОСЛЕ узлов: порядок списка = порядок появления, группа логично
  // идёт за своими членами.
  for (final g in groups) {
    final spec = _groupToSpec(g, nodeByTag, synonyms, pendingGroups);
    if (spec != null) result.add(spec..sourceExtended = extended);
  }

  // §575 — из документа берутся только узлы: `dns`, `route` и `sections`
  // документа отбрасываются (секции узла упразднены, контракт 1.1.85).
  return result;
}

/// §585/§586 — запись с типом без своей модели в приложении: узел с телом
/// как написано; у типа вне реестра — предупреждение [UnknownNodeTypeWarning].
///
/// `null` — правило не действует, запись отбрасывается прежним путём. Оно
/// действует, когда выполнены все условия: (1) `type` записи — строка, не
/// пустая; (2) у типа нет своей модели ([isAppKnownSingboxType]): тип с
/// моделью и негодной формой (нет `server`) по-прежнему отбрасывается;
/// (3) разбор своего источника ([parsingOwnSource]) — ЛИБО у типа есть схема
/// тела в реестре ([ContractRegistry.knowsType], §586; контракт 1.1.122:
/// `openvpn-client`, `openconnect`) и вход `singbox` в `sources` — тогда и
/// тело подписки, и без предупреждения.
///
/// Контракт 1.1.122 — тело узла типа со схемой в реестре — ОЧИЩЕННОЕ
/// санитайзером ([clean], та же точка правки, что у моделей): описанные поля
/// судятся правилами, неописанные проходят через wildcard `*`. Вердикт о
/// снятии записи и коды ставит проход по дословной карте
/// (`annotateFromRawBody`). Тег — исходный, адрес в тело не дописывается
/// (`server_port` у `openconnect` не описан и в ядро не уходит).
/// Служебные типы и группы сюда не доходят — их отсеивает `_parseOne` раньше.
NodeSpec? _ownUnknownTypeNode(
  Map<String, dynamic> ob, {
  required String label,
  required String rawSource,
  Map<String, dynamic>? clean,
}) {
  final type = ob['type'];
  if (type is! String || type.trim().isEmpty) return null;
  if (isAppKnownSingboxType(type)) return null;
  // §586 — у типа есть схема в реестре (`openvpn-client`, `openconnect`):
  // принимается из любого источника, без предупреждения. Задача 824 — из
  // чужого источника только тип, который реестр объявляет узлом (`sources`).
  final known = ContractRegistry.I.knowsType(type);
  if (!parsingOwnSource && !ContractRegistry.I.acceptsSingboxNode(type)) {
    return null;
  }
  final body = known && clean != null ? _withOriginalTag(clean, ob) : ob;
  return unknownTypeNodeFromBody(
    type: type,
    body: body,
    label: label,
    rawSource: rawSource,
    server: ob['server'],
    port: ob['server_port'],
    warnings: known ? [] : [UnknownNodeTypeWarning(type)],
  );
}

/// §717 — узел типа без своей модели ([UnknownTypeSpec]) из готового тела.
///
/// Общий конструктор двух входов: sing-box-JSON ([_ownUnknownTypeNode]) и
/// конвейер ссылки (`uri_pipeline.dart`), когда тип известен реестру, а
/// `parseSingboxEntry` модели для него не знает. Тег — [tag]; не назван —
/// [label], пустой — имя типа, и метка тогда равна тегу. С названным [tag]
/// метка остаётся как пришла: у ссылки без имени она пуста, а тег-фолбэк в
/// имя не подставляется (иначе `toUri()` вернул бы выдуманное имя). Адрес —
/// [server]/[port], если это строка и число; [server] не назван — первый из
/// `servers[]` тела (OpenVPN с несколькими `remote`), тело при этом не меняется.
UnknownTypeSpec unknownTypeNodeFromBody({
  required String type,
  required Map<String, dynamic> body,
  required String label,
  required String rawSource,
  String? tag,
  Object? server,
  Object? port,
  List<NodeWarning>? warnings,
}) {
  final own = label.isNotEmpty ? label : type;
  final named = server is String && server.isNotEmpty;
  final listed = bodyAddress(body);
  return UnknownTypeSpec(
    id: newUuidV4(),
    tag: tag ?? own,
    label: tag == null ? own : label,
    type: type,
    body: body,
    server: named ? server : listed.server,
    port: named || listed.server.isEmpty
        ? (port is num ? port.toInt() : 0)
        : listed.port ?? 0,
    rawSource: rawSource,
    warnings: warnings ?? [],
  );
}

/// §368 §3.3 — имя узла.
///
/// У sing-box, в отличие от Xray, имя приходит из самого outbound'а: `tag`, как
/// правило, уже осмысленный («🇩🇪 Frankfurt»). `remarks`-логики §321 P3 (кому
/// достаётся чистое имя, `solo`, драка узла с группой) здесь не нужно — у
/// каждой сущности имя своё.
///
/// [index] — позиция в исходном порядке (§321 P3): при пропуске дубля имена не
/// съезжают.
String _entryLabel({
  required String tag,
  required int index,
  required Map<String, int> tagUses,
}) {
  if (tag.isEmpty) return '';
  // Неуникальный тег именем не служит — индексный фолбэк.
  if ((tagUses[tag] ?? 0) > 1) return '$tag ${index + 1}';
  return tag;
}

/// Подмена тега на разведённый лейбл перед конвертацией.
///
/// `parseSingboxEntry` берёт и `tag`, и `label` из поля `tag`; когда тег
/// повторяется, нам нужен суффикс. Копия — не мутация: исходный конфиг ещё
/// нужен для `rawSource` и резолва detour по оригинальным тегам.
Map<String, dynamic> _withLabel(Map<String, dynamic> entry, String label) {
  if (label.isEmpty || label == entry['tag']?.toString()) return entry;
  return {...entry, 'tag': label};
}

/// §368 §4 P3 / контракт 1.1.118 (D-128) — теги всех участников колец
/// `detour` (самоссылка — кольцо из одного узла).
///
/// Обход по каждому старту; ребро, ведущее на узел, уже находящийся в
/// **текущем пути**, замыкает кольцо — его участники = отрезок пути от цели
/// ребра до конца. Узлы, которые лишь ведут В кольцо, участниками не
/// считаются: их отбраковывает собственная цепочка тем же кодом.
Set<String> _findCycleMembers(
  List<Map<String, dynamic>> entries,
  Map<String, Map<String, dynamic>> byTag,
) {
  final members = <String>{};
  // Узлы, для которых обход уже завершён: повторно стартовать смысла нет.
  final settled = <String>{};

  for (final start in entries) {
    final startTag = start['tag']?.toString() ?? '';
    if (startTag.isEmpty || settled.contains(startTag)) continue;

    final path = <String>[];
    var current = start;
    var tag = startTag;
    while (true) {
      path.add(tag);
      settled.add(tag);
      final d = current['detour'];
      if (d is! String || d.isEmpty) break;
      final at = path.indexOf(d);
      if (at >= 0) {
        members.addAll(path.sublist(at));
        break;
      }
      // Дальше уже обходили: кольцо там, если было, уже записано.
      if (settled.contains(d)) break;
      final next = byTag[d];
      if (next == null) break;
      current = next;
      tag = d;
    }
  }
  return members;
}

/// §368 §4 — `detour: "<tag>"` → вложенный `chained`.
///
/// `chained` — звено (со своей цепочкой внутри) либо `null`, если цепочки
/// нет. `reject` — причина отбраковки НОСИТЕЛЯ (контракт 1.1.118, D-128,
/// fail-closed): цели нет или она узлом не стала (`detour_target_missing`),
/// цель — группа (`detour_to_group`), цепочка замкнулась
/// (`detour_cycle_broken`). `detour: "direct"` (служебная цель) — не звено и
/// не ошибка; предел глубины ([kMaxDetourDepth]) по-прежнему обрезает хвост
/// предупреждением в [warnings] носителя, узел живёт. [rejectTag] — тег
/// записи носителя для `reject` ([NodeWarning.ownerTag], D-088).
({NodeSpec? chained, NodeWarning? reject}) _buildChain(
  Map<String, dynamic> owner,
  Map<String, Map<String, dynamic>> byTag,
  List<NodeWarning> warnings, {
  required String rejectTag,
}) {
  // Кольцо ищем по тегам ТЕКУЩЕЙ цепочки, а не по всему конфигу: два разных
  // узла законно ссылаются на один джамп.
  final visited = <String>{};
  final ownerTag = owner['tag']?.toString() ?? '';
  if (ownerTag.isNotEmpty) visited.add(ownerTag);
  NodeWarning? reject;

  NodeSpec? build(Map<String, dynamic> node, int depth) {
    final raw = node['detour'];
    if (raw is! String || raw.isEmpty) return null;

    // §4 P2 — глубже лимита не идём.
    if (depth >= kMaxDetourDepth) {
      warnings.add(const DetourChainTooDeepWarning(kMaxDetourDepth));
      return null;
    }

    // §4 P3 — замыкающее ребро: кольцо роняет носителя.
    if (visited.contains(raw)) {
      reject = DetourCycleBrokenWarning(raw, ownerTag: rejectTag);
      return null;
    }

    final target = byTag[raw];
    // §4 P4 — висячая ссылка.
    if (target == null) {
      reject = DetourTargetMissingWarning(raw, ownerTag: rejectTag);
      return null;
    }

    // §4 P5 — цепочка на группу: группа не может быть хопом.
    final type = target['type']?.toString() ?? '';
    if (_isGroupType(type)) {
      reject = DetourToGroupWarning(raw, ownerTag: rejectTag);
      return null;
    }
    if (_kSingboxServiceTypes.contains(type)) {
      // `detour: "direct"` — распространённая форма «ходи напрямую». Это не
      // ошибка конфига и не звено: у нас прямой выход не узел. Молча.
      return null;
    }

    visited.add(raw);
    final NodeSpec? spec;
    try {
      spec = parseSingboxEntry(
        _sanitizedEntry(target),
        rawSource: _prettyJson(target),
        sanitizedFrom: BodySource.singbox,
      );
    } catch (_) {
      // Битое звено = хоп, который узлом не стал.
      reject = DetourTargetMissingWarning(raw, ownerTag: rejectTag);
      return null;
    }
    if (spec == null) {
      reject = DetourTargetMissingWarning(raw, ownerTag: rejectTag);
      return null;
    }

    final next = build(target, depth + 1);
    if (reject != null) return null;
    return next == null ? spec : withChained(spec, next);
  }

  final chained = build(owner, 0);
  return (chained: reject == null ? chained : null, reject: reject);
}

/// §368 §5 — `urltest`/`selector` → узел автовыбора.
///
/// `null`, если состав пуст: пустой `urltest` роняет старт ядра
/// (`server_list_build.dart`), не эмитим вовсе.
///
/// §439 — состав копится в [groups] и связывается со ссылками после разбора
/// всей подписки ([_bindGroupMembers]): сырой тег члена зависит от соседей.
AutoSelectSpec? _groupToSpec(
  Map<String, dynamic> group,
  Map<String, NodeSpec> nodeByTag,
  Map<String, String> synonyms,
  Map<AutoSelectSpec, _GroupRefs> groups,
) {
  final warnings = <NodeWarning>[];
  final type = group['type']?.toString() ?? '';

  // §565 — род несёт сам тип (`genus.by_source.singbox` = `$as_is`):
  // selector остаётся selector'ом, urltest — urltest'ом.
  final genus = GroupGenus.resolve(kGenusSourceSingbox, type) ?? GroupGenus.auto;

  // §5.2 — состав по ТОЧНЫМ идентичностям, а не regex'ом (как §322 для Xray):
  // тег внутри конфига ведёт ровно к одному outbound'у, который мы уже
  // разобрали, — гадать незачем.
  final rawMembers = group['outbounds'];
  final memberTags = rawMembers is List
      ? rawMembers.map((e) => '$e').where((e) => e.isNotEmpty).toList()
      : const <String>[];

  final keys = <String>[];
  final refs = <Object>[];
  var lost = 0;
  final rawDefault = group['default']?.toString() ?? '';
  Object? def;
  for (final tag in memberTags) {
    // Свой узел этого конфига — приоритет; иначе тег соседнего элемента через
    // таблицу синонимов (§3.6).
    final node = nodeByTag[tag];
    final key = node != null ? nodeIdentityKey(node) : synonyms[tag];
    // §5.3 — вложенная группа, служебный тип или битый outbound: членом пула
    // быть не может (nodeIdentityKey группы = null).
    if (key == null) {
      lost++;
      continue;
    }
    if (tag == rawDefault) def ??= node ?? key;
    if (keys.contains(key)) continue;
    keys.add(key);
    refs.add(node ?? key);
  }
  if (keys.isEmpty) {
    if (lost > 0) warnings.add(GroupMemberMissingWarning(lost));
    return null;
  }

  final label = group['tag']?.toString() ?? '';
  const d = AutoSelectParams();
  final params = AutoSelectParams(
    // §5.1 — дефолты берём из НАШИХ AutoSelectParams, не из апстрима: значения
    // совпадают, а источник истины должен быть один.
    url: group['url']?.toString() ?? d.url,
    interval: group['interval']?.toString() ?? d.interval,
    tolerance: _asInt(group['tolerance']) ?? d.tolerance,
    idleTimeout: group['idle_timeout']?.toString() ?? d.idleTimeout,
    interruptExistConnections:
        group['interrupt_exist_connections'] == true,
    // Режим не переносим: `mode`/`balancer` — наше расширение (§208), у
    // апстримного urltest его нет. Дефолт least_test отвечает семантике
    // «самый быстрый по замерам».
    mode: d.mode,
  );

  final spec = AutoSelectSpec(
    id: newUuidV4(),
    tag: tagFromLabel(label, 'urltest', 'auto', 0),
    label: label,
    // Ссылки появятся в [_bindGroupMembers]; синонимы явному составу не нужны
    // — они ограничивают пул правила (§321 P6).
    membership: const ExplicitMembers([]),
    params: params,
    genus: genus,
    // §565 — тело разбора несёт только то, что объявил источник.
    sourceParamKeys: {
      for (final k in params.toJson().keys)
        if (group.containsKey(k)) k,
    },
    // §565 — у selector'а `default` — выбранный член, у urltest поле чужое:
    // сохраняется сквозным (контракт 1.1.50) и в тело не идёт.
    manualDefault: group['default']?.toString() ?? '',
    warnings: warnings,
    rawSource: _prettyJson(group), // §454 — источник группы = её объект
  );
  groups[spec] = (refs: refs, lost: lost, def: def);
  return spec;
}

/// Число из значения провайдера: `7`, `7.0` или `"7"`. Иначе `null`.
int? _asInt(Object? v) => switch (v) {
      final num n => n.toInt(),
      final String s => int.tryParse(s.trim()),
      _ => null,
    };

/// §545 — карта, по которой строится модель JSON-узла: entry, очищенный
/// санитайзером реестра. Связи полей (`conflicts`, `requires`,
/// `forbidden_for`) судит реестр, как у ссылки (`mappers/uri_pipeline.dart`),
/// и рукописных копий правил в эмиттере не нужно.
///
/// Вход `singbox` — только у авторского тела (§576 п.5: свой сервер или член
/// папки, вид источника `singbox_outbound`): `max_when` с `except_sources`
/// написанное автором не подменяет (§473). Тело подписки — вход `other`. Как у прохода
/// по дословной карте (`annotateFromRawBody`) и гарда сборки. Коды здесь не
/// собираются: их ставит тот проход, по той же карте и с тем же входом.
///
/// Санитайзер переписывает и вложенные карты, поэтому ему идёт глубокая
/// копия: исходный entry нужен дальше (`rawSource` по §454, резолв detour).
/// Тела нет (`drop_node`, снято обязательное поле) — модель строится по
/// сырой карте, как до §545: снимать такой узел при разборе решает §477, а не
/// этот шаг.
Map<String, dynamic> _sanitizedEntry(Map<String, dynamic> entry) {
  if (!ContractRegistry.I.isLoaded) return entry;
  final type = entry['type'];
  if (type is! String || type.isEmpty) return entry;
  final Map<String, dynamic> copy;
  try {
    copy = (jsonDecode(jsonEncode(entry)) as Map).cast<String, dynamic>();
  } catch (_) {
    return entry;
  }
  // §577 — модель авторского узла строится по его телу как написано, с
  // правками только жёстких правил (та же точка правки, что у сборки).
  final res = settleSanitized(
    type,
    entry,
    RegistrySanitizer.sanitize(
      copy,
      scheme: type,
      coreVersion: '0.0.0',
      applyCoreGates: false,
      // §576 п.5 — `singbox` только у авторского тела; подписка — `other`.
      source: singboxBodySource,
    ),
    authored: parsingAuthoredBody,
  );
  return res.body ?? entry;
}

/// Очищенное тело с ИСХОДНЫМ тегом записи: [_withLabel] подменил его
/// лейблом ради разбора, а тело узла хранит то, что прислал провайдер.
Map<String, dynamic> _withOriginalTag(
    Map<String, dynamic> clean, Map<String, dynamic> ob) {
  final out = Map<String, dynamic>.of(clean);
  if (ob.containsKey('tag')) {
    out['tag'] = ob['tag'];
  } else {
    out.remove('tag');
  }
  return out;
}

/// §302 — стабильный отступ для показа фрагмента конфига пользователю.
String _prettyJson(Object? value) {
  try {
    return const JsonEncoder.withIndent('  ').convert(value);
  } catch (_) {
    return value.toString();
  }
}
