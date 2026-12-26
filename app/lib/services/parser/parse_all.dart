import '../../models/node_spec.dart';
import '../../models/node_warning.dart';
import '../contract/parse_warnings.dart';
import '../contract/registry.dart';
import '../node_hash.dart';
import 'authored_scope.dart';
import 'bare_proxy_url.dart';
import 'body_decoder.dart';
import 'engine/document.dart';
import 'ini_parser.dart';
import 'json_parsers.dart';
import 'mappers/uri_pipeline.dart' show parseProfileViaPipeline;
import 'singbox_config.dart';
import 'uri_lines_split.dart';
import 'uri_parsers.dart';

/// Парсинг декодированного тела в список узлов (§3.3).
///
/// Ошибки отдельных строк — null-skip, не throw. Верхнеуровневый exhaustive
/// switch гарантирует, что новый тип DecodedBody сломает компиляцию.
///
/// §243/§456 — [nameHint] (имя файла при импорте, тег записи при чтении
/// хранения, поле Tag редактора) прокидывается только в INI-ветки: у INI нет
/// собственного имени (кроме комментария под `[Peer]`, который сильнее).
/// URI-строки и JSON несут имена сами — hint игнорируют.
///
/// §404 / D-088 — [dropped] (необязательный) собирает причины ОТБРАКОВКИ
/// целых записей тела: узел был узнан и осознанно отвергнут (недостижимый
/// `dialerProxy`), а не «не распознан вовсе». Возвращаемый список узлов о
/// таких записях не рассказывает по построению — их в нём нет, — а когда
/// подписка вырождается в пустую, причина не доезжает и до
/// `nodes.first.warnings`. Параметр не меняет поведения ни одного текущего
/// вызывающего (все передают его `null`) и нужен конформанс-раннеру корпуса:
/// результат разбора контракта несёт `dropped[]` наравне с `nodes[]`.
///
/// §460 W2a — узкая общая воронка разбора: ЧЕРЕЗ НЕЁ проходят все входы
/// (тела подписок, URI-строки, sing-box/Xray JSON, INI, серверы и члены
/// папок — `ServerList`, `SourceRecord`, контроллер подписок), и здесь же
/// узел получает предупреждения реестра контракта
/// ([annotateAllWithRegistry]). Тело узла при этом не меняется — чистит
/// по-прежнему гард сборки.
///
/// §472 шаг 1 — у JSON-входа проходов ДВА, и порядок между ними значим:
///
///  1. [annotateAllFromRawBody] — санитайзер по ДОСЛОВНОЙ карте провайдера
///     (`rawSource`, §455). Он видит то, что типизированный парсер уже снял:
///     ключ вне схемы, `flow` из чёрного списка, TLS-поле, запрещённое схеме.
///     Его коды несут `path` и `value`.
///  2. [annotateAllWithRegistry] — санитайзер по `emit()` модели. Он видит
///     то, чего в дословной карте не было: значения, которые ПОСТАВИЛ разбор
///     (нормализация, дефолты `all_or_nothing`), и всё тело URI/INI-узла,
///     у которого дословной карты нет вовсе.
///
/// Первым идёт дословный: при совпадении пары `(code, path)` остаётся запись,
/// которая пришла раньше, а дословная точнее — её `value` называет то, что
/// лежало в теле, а не то, во что разбор это превратил.
///
/// Поскольку разбор идёт заново при каждой загрузке узла из хранения (узел
/// хранится текстом `rawSource`), предупреждения переживают перезагрузку по
/// построению: их никто не сериализует, они каждый раз считаются заново.
///
/// §576 п.5 / §722 — [own]: текст — источник своего сервера или члена папки.
/// Вход `singbox` (исключения реестра по входу) получает источник диалекта
/// sing-box — голое тело и документ (контракт 1.1.165, §10.1 условие 3:
/// `origin.kind == singbox`); Xray — перевод, вход `other`. Тело подписки —
/// вход `other` (`authored_scope.dart`). Диалект здесь — ветка движка того же
/// текста, по которой он и был записан в запись на входе.
List<NodeSpec> parseAll(
  DecodedBody decoded, {
  String? nameHint,
  List<NodeWarning>? dropped,
  bool own = false,
}) {
  final authored = own &&
      decoded is JsonConfig &&
      decoded.source.mapper == 'singbox';
  return withOwnSource(
      own,
      () => withAuthoredBody(
          authored, () => _parseAllAnnotated(decoded, nameHint, dropped)));
}

/// §585 — вставка sing-box JSON, которая не дала узлов обычным разбором,
/// даёт ровно один узел незнакомого приложению типа разбором как свой
/// источник. Тогда вставка становится своей записью с этим узлом; иначе
/// `null` — отказ прежний. Общий гейт импорта (`addFromInput`) и превью
/// буфера обмена.
List<NodeSpec>? acceptsOwnUnknownType(DecodedBody decoded) {
  if (decoded is! JsonConfig || decoded.source.mapper != 'singbox') {
    return null;
  }
  final own = parseAll(decoded, own: true);
  if (own.length != 1 || own.single is! UnknownTypeSpec) return null;
  return own;
}

/// Узлы вставки в папку. Член папки — свой источник, как и свой сервер, и
/// правило для незнакомого типа (§585) у них одно: рядом со знакомыми узлами
/// он принимается, сам по себе — ровно один ([acceptsOwnUnknownType]).
List<NodeSpec> parseForFolder(
  DecodedBody decoded, {
  String? nameHint,
  List<NodeWarning>? dropped,
}) {
  final nodes = parseAll(decoded, nameHint: nameHint, dropped: dropped);
  if (nodes.isEmpty) return acceptsOwnUnknownType(decoded) ?? nodes;
  if (decoded is! JsonConfig || decoded.source.mapper != 'singbox') {
    return nodes;
  }
  final own = parseAll(decoded, nameHint: nameHint, own: true);
  return own.any((n) => n is UnknownTypeSpec) ? own : nodes;
}

List<NodeSpec> _parseAllAnnotated(
  DecodedBody decoded,
  String? nameHint,
  List<NodeWarning>? dropped,
) {
  final nodes = _parseAll(decoded, nameHint: nameHint, dropped: dropped);
  // §589 — где кончаются коды РАЗБОРА у каждого узла: код схлопывания встаёт
  // в их конец, перед кодами санитайзера (контракт §99 п. 4), а санитайзер по
  // дословной карте дописывает свои раньше, чем дойдёт до дедупа.
  final parseEnd = Map<NodeSpec, int>.identity();
  for (final n in nodes) {
    parseEnd[n] = n.warnings.length;
  }

  // §477 — проход по дословной карте выносит и ВЕРДИКТ О ЗАПИСИ, а не только
  // коды полей: `on_invalid: drop_node` значит, что ядро эту запись не примет
  // и не стартует НА ВСЁМ конфиге (ровно случай #147 — одна негодная строка
  // `encryption` в одном узле подписки). Такой узел обязан исчезнуть из
  // списка здесь же, при разборе: до гарда сборки он дожил бы только затем,
  // чтобы быть снятым там, а до тех пор стоял бы в списке рабочим.
  //
  // Где это делается — тут, а не внутри прохода: `dropped[]` принадлежит
  // `parseAll`, и результат разбора контракта (D-088) различает «запись отвергли» и
  // «тело не распознано» именно этим списком.
  final byRegistry = annotateAllFromRawBody(nodes);
  if (byRegistry.isNotEmpty) {
    nodes.removeWhere(byRegistry.contains);
    // Причина — код реестра, который проход уже поставил на узел, плюс тег
    // записи: `dropped[].ref` контракта называет именно тег outbound'а
    // (corpus/README), а не человеческое имя.
    dropped?.addAll(byRegistry.map(_dropReasonOf));
  }

  // §538 — повторы снимаются ПОСЛЕ вердикта реестра: дословные карты двух
  // форм одного узла разные (`amneziawg://` и `vpn://`), и отбраковка могла
  // задеть только одну. Дедуп раньше неё оставил бы первую форму и потерял
  // годную вторую.
  _collapseDuplicates(nodes, parseEnd);

  annotateAllWithRegistry(nodes);
  return nodes;
}

/// §538 — СХЛОПЫВАНИЕ ПОВТОРОВ ВНУТРИ ОДНОГО ТЕЛА.
///
/// Живой случай — подписка rrtrg: один и тот же AWG-узел приезжает дважды,
/// строкой `amneziawg://` (§512) и сжатым контейнером `vpn://` (§450). Формы
/// разные, узел один, и в списке он стоял дважды.
///
/// Ключ — [nodeDedupSignature] (§404 / контракт D-086): отпечаток содержимого
/// узла (каноническая эмиссия без `tag` и `detour`) плюс подпись пути
/// дозвона. Второй ключ не заводится намеренно: это ТОТ ЖЕ механизм, которым
/// §480 сравнивает узлы между обновлениями подписки, и разойдись они —
/// «схлопнулось при разборе» и «тот же узел, что вчера» стали бы разными
/// вопросами. Грубый `nodeIdentityKey` (четвёрка подключения) здесь не
/// годится: он не видит ни транспорта, ни TLS, и один сервер под двумя SNI
/// схлопнулся бы в один узел — потеря записи, которую провайдер прислал
/// намеренно.
///
/// Первая запись остаётся (порядок разбора = порядок тела: автор ставит
/// осмысленную форму раньше), каждая следующая с тем же ключом схлопывается
/// в неё. §589 (контракт 1.1.102, §99) — след схлопывания живёт на ВЫЖИВШЕМ
/// узле кодом реестра `duplicates_collapsed` ([duplicatesCollapsedWarning]):
/// человек видит, какие имена слились в этот узел. В `dropped[]` схлопнутые
/// записи не попадают — они не отвергнуты, их сервер в списке есть.
///
/// Область — ОДНО ТЕЛО, один импорт: `parseAll` дальше своего входа не видит
/// по построению. Между подписками и с ручными узлами повторы не схлопываются
/// — там разные `tag_prefix`/`detour_policy`, и одинаковое содержимое ещё не
/// значит одну запись (та же граница, что у дедупа Xray-документа §404).
///
/// Узлы без подписи (группы §322 — у них нет тела) в дедупе не участвуют:
/// `emit()` группы описывает состав, а не сервер, и две группы с одинаковым
/// составом это две разные группы.
void _collapseDuplicates(
    List<NodeSpec> nodes, Map<NodeSpec, int> parseEnd) {
  if (nodes.length < 2) return;
  final seen = <String, NodeSpec>{};
  final dupes = <NodeSpec>[];
  // Выживший → имена схлопнутых в него записей, в порядке тела.
  final collapsed = Map<NodeSpec, List<String>>.identity();
  for (final node in nodes) {
    if (node.isGroup) continue;
    final String sig;
    try {
      sig = nodeDedupKey(node);
    } catch (_) {
      // Подпись считается эмиссией, а эмиссия узла теоретически может бросить.
      // Узел без подписи просто не дедупится — потерять его здесь нельзя.
      continue;
    }
    final winner = seen[sig];
    if (winner == null) {
      seen[sig] = node;
      continue;
    }
    dupes.add(node);
    (collapsed[winner] ??= <String>[]).add(node.tag);
  }
  // Снятие ПО ССЫЛКЕ: `NodeSpec.==` сравнивает `id`+`tag`, а у дубля с
  // выжившим совпадает ровно это — `removeWhere(dupes.contains)` снёс бы
  // обоих (тот же довод, по которому `sourceNodeIdentities` держит
  // `Map.identity`).
  if (dupes.isEmpty) return;
  // §772 (волна 3) — множество по identity вместо прохода по дублям на
  // каждый узел (узлы × дубли).
  final drop = Set<NodeSpec>.identity()..addAll(dupes);
  nodes.removeWhere(drop.contains);
  collapsed.forEach((survivor, names) {
    markDuplicatesCollapsed(survivor, names, at: parseEnd[survivor]);
  });
}

/// §589 — код реестра, которым узел помнит схлопнутые в него записи.
const kDuplicatesCollapsedCode = 'duplicates_collapsed';

/// §589 — сколько имён схлопнутых записей называет код; дальше `", …"`,
/// полное число — в `count` (контракт §99 п. 2).
const kMaxCollapsedNames = 10;

/// §589 (контракт 1.1.102, §99) — код `duplicates_collapsed` для выжившего
/// узла с именем [ownName], в который схлопнуты записи [collapsed] (их имена
/// в порядке тела).
///
/// `count` — сколько записей схлопнуто; `names` — их имена через `", "`: без
/// пустых, без повторов, без имени выжившего, не больше
/// [kMaxCollapsedNames], дальше `", …"`. Если называть некого (все повторы
/// под тем же именем) — имя выжившего.
RegistryWarning duplicatesCollapsedWarning(
    String ownName, List<String> collapsed) {
  final own = ownName.trim();
  final seen = <String>{own};
  final names = <String>[];
  for (final raw in collapsed) {
    final name = raw.trim();
    if (name.isEmpty || !seen.add(name)) continue;
    names.add(name);
  }
  if (names.isEmpty) names.add(own);
  var joined = names.take(kMaxCollapsedNames).join(', ');
  if (names.length > kMaxCollapsedNames) joined += ', …';
  return RegistryWarning(
    code: kDuplicatesCollapsedCode,
    params: {'count': '${collapsed.length}', 'names': joined},
  );
}

/// §589 — итог схлопывания по узлам источника для сводки: [merged] —
/// сумма `count` кодов `duplicates_collapsed`, [into] — число узлов с кодом.
({int merged, int into}) duplicatesMergedOf(Iterable<NodeSpec> nodes) {
  var merged = 0;
  var into = 0;
  for (final n in nodes) {
    for (final w in n.warnings) {
      if (w is! RegistryWarning || w.code != kDuplicatesCollapsedCode) continue;
      merged += int.tryParse(w.params['count'] ?? '') ?? 0;
      into++;
      break;
    }
  }
  return (merged: merged, into: into);
}

/// §589 итер. 2 — коды `duplicates_collapsed` с узлов источника для шторки
/// сводки: по одному на выжившего, в порядке списка, с `ownerTag` = тег
/// выжившего (шторка подписывает карточку «Entry: <тег>»).
List<NodeWarning> duplicatesCollapsedWarningsOf(Iterable<NodeSpec> nodes) {
  final out = <NodeWarning>[];
  for (final n in nodes) {
    for (final w in n.warnings) {
      if (w is! RegistryWarning || w.code != kDuplicatesCollapsedCode) continue;
      out.add(RegistryWarning(
        code: w.code,
        path: w.path,
        value: w.value,
        params: w.params,
        ownerTag: n.tag,
        applied: w.applied,
      ));
      break;
    }
  }
  return out;
}

/// §589 — поставить [survivor] код схлопывания. [at] — конец кодов разбора
/// (перед кодами санитайзера); `null` — в конец списка. Прежний код с узла
/// снимается: свежий разбор источника его заменяет.
void markDuplicatesCollapsed(NodeSpec survivor, List<String> collapsed,
    {int? at}) {
  if (collapsed.isEmpty) return;
  final w = duplicatesCollapsedWarning(survivor.tag, collapsed);
  final ws = survivor.warnings;
  ws.removeWhere((x) => x is RegistryWarning && x.code == w.code);
  final i = at == null ? ws.length : at.clamp(0, ws.length);
  ws.insert(i, w);
}

/// §477 — причина отбраковки узла реестром: код `error`, который проход по
/// дословной карте поставил на узел, с приписанным тегом записи.
///
/// Кодов `error` на узле может оказаться несколько; берётся ПЕРВЫЙ — порядок
/// их постановки и есть порядок `body.order` реестра, то есть первый говорит
/// о самом раннем поле тела. Ни одного не нашлось — вердикт пришёл, а кода
/// нет, и назвать причину нечем: тогда остаётся сам тег.
NodeWarning _dropReasonOf(NodeSpec node) {
  for (final w in node.warnings) {
    if (w is! RegistryWarning) continue;
    if (ContractRegistry.I.textFor(w.code)?.severity != 'error') continue;
    return RegistryWarning(
      code: w.code,
      path: w.path,
      value: w.value,
      params: w.params,
      ownerTag: node.tag,
    );
  }
  // §654 — код снятия не `error` (`openconnect_flavor_invalid`): тот, что
  // санитайзер поставил первым кодом снятия.
  final reason = registryDropReasonOf(node);
  if (reason != null) {
    return RegistryWarning(
      code: reason.code,
      path: reason.path,
      value: reason.value,
      params: reason.params,
      ownerTag: node.tag,
    );
  }
  return RegistryWarning(code: 'type_invalid', ownerTag: node.tag);
}

List<NodeSpec> _parseAll(
  DecodedBody decoded, {
  String? nameHint,
  List<NodeWarning>? dropped,
}) {
  return switch (decoded) {
    // §302/§454/§456 — источник узла (`rawSource`) проставляют сами парсеры:
    // для URI-строк это строка, для INI — сам INI-текст (тег — поле записи),
    // для JSON — объект outbound'а.
    UriLines(records: final rs?) => _parseRecords(rs, dropped),
    UriLines(lines: final ls) => _parseUriLines(ls, dropped),
    IniConfig(text: final t) => _parseIniConfigs([t], nameHint: nameHint, dropped: dropped),
    ProfileConfig(text: final t) => _parseProfile(t, nameHint, dropped),
    // §110 — Amnezia vpn://: каждый контейнер → INI → нода (null-skip).
    // §243 — hint с индексным суффиксом (`hint`, `hint 2`, …): фрагмент
    // теперь «собственное имя» raw, суффикс-логика addMembersToFolder до
    // таких нод не дойдёт — разводим коллизии здесь.
    AmneziaConfig(iniTexts: final ts, names: final names) => _parseIniConfigs(
        ts,
        nameHint: nameHint,
        dropped: dropped,
        indexedHint: true,
        names: names,
      ),
    JsonConfig() => _parseJson(decoded, dropped),
    // §506 — тело не опознано ВОВСЕ: раньше ветка отдавала пустой список и
    // причина декодера («vpn://: payload is neither qCompress nor JSON»,
    // «no parseable content») наружу не выходила. Пользователь видел «0
    // серверов» без единого слова о том, почему.
    //
    // Код `core_rejected` взят намеренно: его текст — «техническое сообщение:
    // {reason}», то есть ровно форма «причина от нижнего слоя, дословно». Это
    // код УРОВНЯ ЗАПИСИ, `path` у него нет — здесь записи нет вовсе, тело
    // целиком и есть запись.
    DecodeFailure(reason: final r) => _decodeFailed(r, dropped),
  };
}

/// §506 — тело не декодировано: причина декодера в `dropped[]`, узлов нет.
List<NodeSpec> _decodeFailed(String reason, List<NodeWarning>? dropped) {
  dropped?.add(RegistryWarning(code: 'core_rejected', params: {'reason': reason}));
  return const <NodeSpec>[];
}

List<NodeSpec> _parseUriLines(List<String> lines, List<NodeWarning>? dropped) {
  // §772 (волна 4) — строки большого списка уже разобраны кусками на
  // нескольких ядрах (`uri_lines_split.dart`): узлы и отбраковки в порядке
  // строк, журнал воспроизведён.
  final pre = takePreparsedUriLines(lines);
  if (pre != null) {
    dropped?.addAll(pre.dropped);
    return pre.nodes;
  }
  return parseUriLinesPart(lines, dropped);
}

/// Контракт 1.1.211 (MAPPER_ENGINE §2.2) — записи документа `label_records`
/// по порядку: принятая — узел из своей ссылки с предупреждениями записи,
/// отвергнутая — отбраковка кодом записи, владелец — исходник отказа
/// (строка начала и прочитанные строки записи).
List<NodeSpec> _parseRecords(
    List<PrintedRecord> records, List<NodeWarning>? dropped) {
  final nodes = <NodeSpec>[];
  for (final p in records) {
    final r = p.record;
    final link = p.link;
    if (link == null) {
      final field = r.field;
      dropped?.add(RegistryWarning(
        // Объект ссылкой не выразился — отказ формы, а не пропажа записи.
        code: r.code ?? 'form_unrecognized',
        params: field == null ? const {} : {'field': field},
        ownerTag: r.excerpt,
      ));
      continue;
    }
    final got = parseUriLinesPart([link], dropped);
    for (final n in got) {
      for (final w in r.warnings) {
        n.warnings.add(RegistryWarning(code: w.code, params: w.params));
      }
    }
    nodes.addAll(got);
  }
  return nodes;
}

/// Строки списка ссылок по одной, в порядке строк. Каждая строка
/// разбирается сама по себе — поэтому кусок списка можно разобрать отдельно
/// и склеить результат (`uri_lines_split.dart`).
List<NodeSpec> parseUriLinesPart(
    List<String> lines, List<NodeWarning>? dropped) {
  final nodes = <NodeSpec>[];
  for (final l in lines) {
    // §570 / контракт 1.1.80 — строка-контейнер профиля даёт все контейнеры.
    final verdicts = <XrayDropVerdict>[];
    final all = parseContainerLineAll(l, verdicts: verdicts);
    if (all != null) {
      nodes.addAll(all);
      for (var k = 0; k < verdicts.length; k++) {
        final r = verdicts[k].reason;
        if (r == null) continue;
        // §570 — владелец: строка списка и номер контейнера в ней.
        dropped?.add(withDropOwner(
            r, verdicts.length > 1 ? '${l.trim()} #${k + 1}' : l.trim()));
      }
      continue;
    }
    final verdict = XrayDropVerdict();
    // Задача 821 — обычный `http(s)://` с портом или логином — прокси.
    final n = parseUri(proxyLinkOfBareUrl(l) ?? l, dropped: verdict);
    if (n != null) {
      nodes.add(n);
    } else if (verdict.reason != null) {
      // §512 — `ref` отбраковки у СТРОКИ состава это САМА СТРОКА (corpus/
      // README: «ref — то, что видно глазами»; тег у JSON-тел, ссылка у
      // построчных). Без этого отбраковка называлась именем класса
      // предупреждения, и кейс `uri_list/service_scheme_routing_ignored`
      // сверить было нечем.
      dropped?.add(withDropOwner(verdict.reason!, l.trim()));
    }
  }
  return nodes;
}

/// §570 — запись отбраковки с владельцем [owner], если своего у неё нет.
/// Владелец есть только у [RegistryWarning] (прочие классы несут его сами).
NodeWarning withDropOwner(NodeWarning w, String owner) {
  if (owner.isEmpty || w.ownerTag.isNotEmpty || w is! RegistryWarning) {
    return w;
  }
  return RegistryWarning(
    code: w.code,
    path: w.path,
    value: w.value,
    params: w.params,
    ownerTag: owner,
  );
}

List<NodeSpec> _parseIniConfigs(
  List<String> texts, {
  String? nameHint,
  List<NodeWarning>? dropped,
  bool indexedHint = false,
  List<String?>? names,
}) {
  final nodes = <NodeSpec>[];
  for (var i = 0; i < texts.length; i++) {
    final name = names?[i];
    final hint = name ?? (indexedHint ? _indexedHint(nameHint, i) : nameHint);
    final verdict = XrayDropVerdict();
    final n = parseWireguardIni(texts[i], nameHint: hint, dropped: verdict);
    if (n != null) {
      if (name != null) n.applyRecordName(name);
      nodes.add(n);
    } else if (verdict.reason != null) {
      // §570 — запись отбраковки называет запись источника: имя контейнера
      // (подсказка с индексом), без имени — его номер в теле.
      dropped?.add(withDropOwner(
          verdict.reason!, hint ?? (texts.length > 1 ? '#${i + 1}' : '')));
    }
  }
  return nodes;
}

/// Профиль `.ovpn` — один узел либо отказ с причиной.
List<NodeSpec> _parseProfile(
    String text, String? nameHint, List<NodeWarning>? dropped) {
  final verdict = XrayDropVerdict();
  final n =
      parseProfileViaPipeline(text, nameHint: nameHint, dropped: verdict);
  if (n != null) return [n];
  if (verdict.reason != null) {
    dropped?.add(withDropOwner(verdict.reason!, nameHint ?? ''));
  }
  return const [];
}

// Суффикс — по индексу КОНТЕЙНЕРА, не произведённой ноды: при null-skip
// битого среднего контейнера в нумерации остаётся дыра («hint», «hint 3»).
// Намеренно: имя каждой ноды стабильно привязано к своему контейнеру и не
// съезжает, когда соседний контейнер перестаёт парситься.
String? _indexedHint(String? hint, int i) {
  final h = hint?.trim() ?? '';
  if (h.isEmpty) return null;
  return i == 0 ? h : '$h ${i + 1}';
}

/// §321 P2 — сколько payload-серверов описывает элемент. Служебные
/// (`freedom`/`blackhole`/`dns`) не в счёт: они есть в каждом элементе и
/// сортировку бы обнулили.
int _payloadCount(Map<String, dynamic> element) {
  final obs = element['outbounds'];
  if (obs is! List) return 0;
  const service = {'freedom', 'blackhole', 'dns', 'loopback'};
  return obs
      .whereType<Map<String, dynamic>>()
      .where((o) => !service.contains(o['protocol']?.toString() ?? ''))
      .length;
}

List<NodeSpec> _parseJson(JsonConfig j, List<NodeWarning>? out) {
  // §480 — ОБХОД ЭЛЕМЕНТОВ ВЕДЁТ РЕЕСТР. Ветка документа называет и вид
  // источника элемента (`mapper`), и путь к элементам (`elements`); движок
  // достаёт по нему группы. Прежний рукописный `switch` по форме документа
  // был второй копией того же знания: вид источника уже опознан данными, а
  // путь к его элементам оставался ветвями здесь.
  //
  // §483 — ветка есть у ЛЮБОГО опознанного документа, включая опознанный без
  // реестра (`_detectLegacySource`), и второго обхода под запасной путь
  // больше нет: формы те же, различать их незачем.
  //
  // Группами, а не плоским списком: границы конфига несут смысл для дедупа
  // (§404) и владения именем (§342).
  final source = j.source;
  final spec = source.elements;
  final mapper = source.mapper;
  // Вид без маппера узлов не даёт по определению (Clash, нераспознанный
  // JSON): ноль узлов, как и прежде.
  if (mapper == null || spec == null) return const [];

  // Форма документа не та, что объявлена веткой, — обойти нечем.
  final groups = DocumentRegistry.groupsFor(spec, j.value);
  if (groups == null || groups.isEmpty) return const [];

  return mapper == 'xray'
      ? _parseXrayDocument(groups, out)
      : parseSingboxConfigs(groups, dropped: out);
}

/// §310/§321/§342/§404 — СБОРКА ДОКУМЕНТА Xray из его элементов.
///
/// Вынесена из `switch` целиком, без правок: способ ДОБРАТЬСЯ до элементов
/// теперь называет реестр, а что с ними делать дальше — порядок узлов, дедуп,
/// владение именем — принадлежит сборке документа и остаётся кодом.
List<NodeSpec> _parseXrayDocument(
  List<Map<String, dynamic>> elements,
  List<NodeWarning>? out,
) {
      // §310 — элемент массива даёт N узлов (кроме dialer-целей), а не один
      // «main». Порядок узлов внутри элемента задаёт парсер.
      // §321 P4 / §404 D-086 — накопитель ПОДПИСЕЙ дедупа на всю подписку
      // (эмиссия узла без tag/detour + подпись пути дозвона). Между подписками
      // дедуп НЕ работает намеренно: разные источники = разные
      // tag_prefix/detour_policy, схлопывать их нельзя.
      final seen = <String>{};
      // §321 P6 — таблица синонимов копится по ВСЕЙ подписке: тег провайдера
      // → ключ ПУЛА (`nodeIdentityKey`, грубая четвёрка). §322 резолвит по ней
      // состав пула, написанный на чужих тегах (`selector: ["proxy"]`).
      // Гранулярность тут намеренно другая, чем у дедупа: `selector` называет
      // СЕРВЕР, а не конкретную запись подписки, и подпись §404 (которая
      // разводит два SNI одного сервера) растащила бы состав пула.
      final synonyms = <String, String>{};
      // §404 / D-085 / §561 — причины отбраковки записей элементов
      // (недостижимый релей, непрочитанная запись, вердикт реестра). Едут
      // наружу в `dropped[]` результата разбора и только туда: на узлы подписки они не
      // вешаются, сводка источника показывает их отдельно.
      final dropped = <NodeWarning>[];

      // §342 — ДВА прохода: «кто даёт узлу имя» и «в каком порядке узлы идут»
      // — разные задачи, и раньше они решались одной сортировкой.
      //
      // Проход 1 (черновой, узлы выбрасываются) — элементы от одиночных к
      // многоузловым, ровно как в §321 P2: право выпустить сервер достаётся
      // элементу с осмысленным `remarks` («🇩🇪⚡Германия»), а не пулу («Лучший
      // сервер» с техническими тегами). Здесь же копится таблица синонимов
      // (§321 P6). Побочно узнаём владельца каждой идентичности — `owner`.
      //
      // Проход 2 (боевой) — элементы строго в порядке файла; элемент выпускает
      // только те серверы, которые закреплены за ним в проходе 1. Имена те же,
      // что и до §342, а позиции — авторские. Раньше сортировка была
      // единственным проходом, и её побочный эффект переставлял подписку
      // целиком (на боевой 37-элементной — все 37 позиций, «🚀Авто | Лучший
      // сервер» уезжал с первого места в конец), хотя порядок часто осмыслен:
      // автор ставит рекомендуемый узел первым.
      // Сортировка обязана быть СТАБИЛЬНОЙ (спека §321: связки — в порядке
      // файла), а List.sort в Dart стабилен только до ~32 элементов (дальше
      // quicksort). Индекс в компараторе делает порядок связок детерминированно
      // авторским на подписке любого размера (боевой кейс §342 — 37 элементов).
      final indexed = elements.asMap().entries.toList()
        ..sort((a, b) {
          final byPayload =
              _payloadCount(a.value).compareTo(_payloadCount(b.value));
          return byPayload != 0 ? byPayload : a.key.compareTo(b.key);
        });
      final priming = [for (final e in indexed) e.value];
      final owner = <String, Map<String, dynamic>>{};
      // §322 — подпись → тег узла у владельца: группа, чей член схлопнут
      // владением, ссылается на выжившего (паритет с лаунчером).
      final ownerTagOf = <String, String>{};
      for (final e in priming) {
        final before = seen.toSet();
        parseXrayElement(e, seen: seen, synonyms: synonyms,
            onCollapse: (sig, node, {required kept}) {
          if (kept) {
            // §101 (1.1.104) — член группы = label выжившего, без замен.
            ownerTagOf.putIfAbsent(
                sig, () => node.label.isNotEmpty ? node.label : node.tag);
          }
        });
        for (final id in seen.difference(before)) {
          owner[id] = e;
        }
      }
      // §589 — схлопнутые правилом владения записи: выживший по подписи и
      // имена выброшенных в порядке файла (боевой проход идёт по нему).
      final survivorOf = <String, NodeSpec>{};
      final collapsed = <String, List<String>>{};
      void onCollapse(String sig, NodeSpec node, {required bool kept}) {
        if (kept) {
          survivorOf.putIfAbsent(sig, () => node);
        } else {
          (collapsed[sig] ??= <String>[]).add(node.tag);
        }
      }

      final nodes = elements
          .expand((e) => parseXrayElement(
                e,
                // `seen` этого прохода — свой: общий накопитель уже полон, и
                // дедуп-`continue` съел бы все узлы. Ownership из прохода 1
                // передаём через `ownedBy`.
                seen: <String>{},
                synonyms: synonyms,
                ownedBy: (sig) => identical(owner[sig], e),
                dropped: dropped,
                onCollapse: onCollapse,
                survivorTag: (sig) => ownerTagOf[sig],
              ))
          .toList();
      // Узлы здесь несут только коды разбора: санитайзер идёт позже, в
      // `_parseAllAnnotated`, — код встаёт в конец, как велит контракт §99.
      collapsed.forEach((sig, names) {
        final survivor = survivorOf[sig];
        if (survivor != null) markDuplicatesCollapsed(survivor, names);
      });
      // D-088 / §561 — отбраковка едет наружу ЦЕЛИКОМ: результат разбора контракта
      // различает «запись отвергли» и «тело не распознано». Прежний перенос
      // остатка на первый узел подписки (§404 P3) снят — чужая ошибка на
      // рабочем узле.
      out?.addAll(dropped);
      return nodes;
}
