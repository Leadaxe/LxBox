// §393 C6 — валидация формы цепочки (SPEC 110).
//
// ЭТО ЕДИНСТВЕННЫЙ РУБЕЖ (§393 L4). `sing-box check` НЕ ловит ошибки старта:
// конфиг с вложенной цепочкой на позиции ≥1 проверку ПРОХОДИТ и падает только на `run`. Ядро при этом
// отвергает конфиг ЦЕЛИКОМ — пользователь остаётся без VPN, а не без одного
// маршрута. Поэтому форма обязана не дать СОБРАТЬ такую цепочку, а не ловить
// последствия в рантайме.
//
// Порт `conflicts()` лаунчера (`ui/configurator/tabs/source_chain_tab.go`),
// плюс инварианты ядра из `chainEmitError` — форме они нужны РАНЬШЕ сборки.
//
// Модуль чистый: ни виджетов, ни BuildContext, ни storage. Он и есть предмет
// тестов C6 — вёрстка и тексты не тестируются (AGENTS.md).

import '../../models/direction.dart';
import '../../models/server_list.dart';
import '../../models/source_chain.dart';
import '../builder/node_link_pool.dart';
import '../builder/node_link_resolve.dart';
import 'chain_takeover.dart';
import '../l10n/locale_controller.dart';
import 'chain_hop_candidate.dart';

/// Насколько серьёзна находка формы.
enum ChainIssueLevel {
  /// Ядро не стартует / цепочка не доедет до конфига. СОХРАНЕНИЕ ЗАБЛОКИРОВАНО.
  blocking,

  /// Собрать можно, но получится не то, что нарисовано. Сохранять разрешено:
  /// «путь длиннее показанного» — это осознанный выбор пользователя, а не
  /// сломанный конфиг.
  warning,

  /// Всё работает ровно как показано, но какая-то настройка узла здесь не
  /// действует. Ни запрещать, ни пугать нечем — только сообщить.
  info,
}

/// Код находки — стабильный машинный идентификатор.
///
/// Тексты меняются, коды нет: на коды опираются тесты C6 и диагностика, и
/// сверять UI-строку с ожиданием теста значило бы ломать тест на каждой
/// правке подписи (AGENTS.md — тестов на формат строк не писать).
enum ChainIssueCode {
  /// Меньше двух позиций: ядро односкачковую цепочку отвергает.
  tooFewHops,

  /// Позиция повторяется.
  duplicateHop,

  /// Позиция ссылается на саму цепочку.
  selfReference,

  /// Позиция пуста. Формой такое не набрать (позиции выбираются из списка),
  /// но приехать может из restore / Debug API — а ядро на пустой позиции
  /// конфиг отвергает.
  emptyHop,

  /// Вложенная цепочка НЕ на позиции 0.
  nestedNotFirst,

  /// MASQUE с фиксированным `vhttp: h3` позицией ≥1: QUIC через предыдущий
  /// хоп может повиснуть без бюджета хендшейка (SPEC 074 ядра). `auto`/`h2`
  /// легальны и подсказки не получают (директива оператора 25.08).
  masqueFixedH3OnLink,

  /// WireGuard позицией ≥1 за TCP-хопом: у WG нет TCP-ноги, сервер
  /// предыдущей позиции обязан реально проксировать UDP — negative-ack в
  /// протоколах не существует, отказ выглядит чёрной дырой.
  wgBehindTcpHop,

  /// Позиция — цепочка, объявленная НИЖЕ по списку (ссылка вперёд).
  forwardChainReference,

  /// Позиция 0 со своим detour: реальный путь ДЛИННЕЕ показанного.
  detourAtEntry,

  /// Узел позиции ≥ 1 (сам или лист группы там) со своим detour, не равным
  /// позиции ниже: ядро заменяет его на путь через позицию ниже везде, не
  /// только в цепочке (доработка 29.11, LxBox#233). Одна находка на узел.
  detourReplaced,

  /// Позиции, которых больше нет среди целей.
  missingHops,

  /// Имя цепочки занято другим outbound'ом / Направлением / цепочкой.
  tagTaken,

  /// Имя цепочки пустое.
  tagEmpty,

  /// Одному узлу или группе нужен один путь: кольцо, конфликт с другой
  /// позицией или цепочкой, кольцо через detour, занятый тег хопа; к тому же
  /// коду — фиксированный локальный порт у узла позиции ≥ 1 (§761). Ядро
  /// такой конфиг не грузит, сборка цепочку выбросит; подсказка — что
  /// сделать.
  onePath,
}

/// Одна находка формы.
class ChainFormIssue {
  const ChainFormIssue({
    required this.code,
    required this.level,
    required this.message,
    this.hops = const [],
  });

  final ChainIssueCode code;
  final ChainIssueLevel level;

  /// Готовый EN-текст для показа (уже локализован через [getLocalText]).
  final String message;

  /// Теги позиций, о которых речь. Пусто, если находка не про позиции.
  final List<String> hops;

  bool get blocks => level == ChainIssueLevel.blocking;
}

/// Что форма знает об окружении цепочки на момент проверки.
class ChainFormContext {
  const ChainFormContext({
    this.candidates = const {},
    this.targetsKnown = false,
    this.takenTags = const {},
    this.originalTag = '',
    this.bodies = const {},
  });

  /// §761 — узлы, группы и цепочки последнего собранного конфига: по ним
  /// форма проверяет то же, что сборка (`planChainTakeover`). Пусто —
  /// проверка не делается.
  final ChainBodies bodies;

  /// Кандидаты по тегу (см. [chainHopLookup]).
  final Map<String, ChainHopCandidate> candidates;

  /// Разобран ли снимок конфига. Пока нет, позиция, которой не видно среди
  /// кандидатов, — «ещё не знаем», а не «потеряна»: объявить рабочую цепочку
  /// битой до загрузки целей хуже, чем промолчать один раз.
  final bool targetsKnown;

  /// Занятые теги: другие цепочки, Направления, узлы. Совпадение даёт два
  /// outbound'а с одним именем — ядро отвергает такой конфиг целиком.
  final Set<String> takenTags;

  /// Имя цепочки на момент открытия формы. Совпадение с ним конфликтом не
  /// считается: цепочка занимает своё же имя.
  final String originalTag;
}

/// Снимок редактируемого состояния — ровно то, из чего складывается решение.
class ChainFormState {
  const ChainFormState({
    required this.tag,
    required this.hops,
    this.enabled = true,
  });

  /// [pool] и [lists] — показ позиций-ссылок финальными тегами (§439,
  /// `nodeLinkDisplay`): форма сверяет позиции с кандидатами собранного
  /// конфига, а они адресованы финальными тегами.
  ChainFormState.of(
    SourceChain c, {
    NodeLinkTargets? pool,
    List<ServerList> lists = const [],
  })  : tag = c.tag,
        enabled = c.enabled,
        hops = [for (final h in c.hops) nodeLinkDisplay(h, pool, lists: lists)];

  final String tag;

  /// Включена ли цепочка: выключенную сборка не эмитит, и ядро ничей
  /// `detour` не заменяет.
  final bool enabled;

  /// Позиции финальными тегами.
  final List<String> hops;
}

/// §393 C6 — всё, что форма нашла в [state], в порядке показа.
///
/// Блокирующие идут ПЕРВЫМИ: сначала то, из-за чего кнопка «сохранить»
/// заперта, потом то, о чём стоит знать. Порядок внутри уровня — от инварианта
/// ядра к обстоятельствам окружения.
List<ChainFormIssue> validateChainForm(
  ChainFormState state,
  ChainFormContext ctx,
) {
  final blocking = <ChainFormIssue>[];
  final soft = <ChainFormIssue>[];
  final hops = state.hops;

  // ── инварианты ядра (`protocol/chain/chain.go:85-100`) ───────────────────
  // Каждый из них не даёт стартовать ВСЕМУ конфигу.

  if (hops.length < 2) {
    blocking.add(ChainFormIssue(
      code: ChainIssueCode.tooFewHops,
      level: ChainIssueLevel.blocking,
      message: getLocalText.s("At least two positions are needed: the core rejects a single-hop chain."),
    ));
  }

  // Пустая позиция. Формой её не набрать, но она приезжает из restore или
  // Debug API, и `chainEmitError` уронил бы на ней ВСЮ цепочку уже на сборке.
  // Показать её здесь — единственный способ дать пользователю починить то,
  // что он в форме даже не видит как проблему.
  final empties = <int>[
    for (var i = 0; i < hops.length; i++)
      if (hops[i].trim().isEmpty) i + 1,
  ];
  if (empties.isNotEmpty) {
    blocking.add(ChainFormIssue(
      code: ChainIssueCode.emptyHop,
      level: ChainIssueLevel.blocking,
      message: getLocalText.s(
          "Positions %s are empty — remove them: the core rejects a chain with a blank position.",
          empties.join(', ')),
    ));
  }

  // Самоссылка — до дублей: «позиция ссылается на саму цепочку» точнее, чем
  // «позиция повторяется», если пользователь вписал тег дважды.
  final selfRefs = [
    for (final h in hops)
      if (h == state.tag && h.isNotEmpty) h,
  ];
  if (selfRefs.isNotEmpty) {
    blocking.add(ChainFormIssue(
      code: ChainIssueCode.selfReference,
      level: ChainIssueLevel.blocking,
      message: getLocalText.s("Position %s references this chain itself — the core rejects that.", _list(selfRefs.toSet().toList())),
      hops: selfRefs.toSet().toList(),
    ));
  }

  final dupes = <String>[];
  final seen = <String>{};
  for (final h in hops) {
    if (!seen.add(h) && !dupes.contains(h)) dupes.add(h);
  }
  if (dupes.isNotEmpty) {
    blocking.add(ChainFormIssue(
      code: ChainIssueCode.duplicateHop,
      level: ChainIssueLevel.blocking,
      message: getLocalText.s("Position %s is used more than once — the core rejects a chain with repeats.", _list(dupes)),
      hops: dupes,
    ));
  }

  // Вложенная цепочка законна ТОЛЬКО позицией 0: звено — это «узел через
  // предыдущую позицию», а цепочка не узел и под чужой диалер не
  // пересобирается (`protocol/chain/chain.go:279`).
  final nested = <String>[];
  for (var i = 1; i < hops.length; i++) {
    if (ctx.candidates[hops[i]]?.kind == ChainHopKind.chain) {
      nested.add(hops[i]);
    }
  }
  if (nested.isNotEmpty) {
    blocking.add(ChainFormIssue(
      code: ChainIssueCode.nestedNotFirst,
      level: ChainIssueLevel.blocking,
      message: getLocalText.s("A nested chain (%s) is only allowed at the first position — "
        "move it to the top or remove it.", _list(nested)),
      hops: nested,
    ));
  }

  // Ссылка «вперёд»: сборка разрешает цепочку-позицию, только если та
  // объявлена ВЫШЕ по списку, — этим порядком исключены циклы между
  // цепочками. Позиция ниже деградирует всю цепочку на сборке
  // (`chain_hop_missing`), и узнать об этом здесь дешевле.
  final forward = <String>[];
  for (final h in hops) {
    final c = ctx.candidates[h];
    if (c != null && c.kind == ChainHopKind.chain && c.below) forward.add(h);
  }
  if (forward.isNotEmpty) {
    blocking.add(ChainFormIssue(
      code: ChainIssueCode.forwardChainReference,
      level: ChainIssueLevel.blocking,
      message: getLocalText.s("Chains %s are declared below this one — a chain may only reference "
        "chains above it. Move them up, or this chain will not build.", _list(forward)),
      hops: forward,
    ));
  }

  // §761 — один путь на узел или группу: то, что сборка не разведёт копиями.
  final onePath = _onePathIssue(state, ctx);
  if (onePath != null) blocking.add(onePath);

  // Имя: пустое или занятое — два outbound'а с одним тегом ядро не принимает.
  final tag = state.tag.trim();
  if (tag.isEmpty) {
    blocking.add(ChainFormIssue(
      code: ChainIssueCode.tagEmpty,
      level: ChainIssueLevel.blocking,
      message: getLocalText.s("A chain needs a name — it becomes its tag in the config."),
    ));
  } else if (tag != ctx.originalTag && ctx.takenTags.contains(tag)) {
    blocking.add(ChainFormIssue(
      code: ChainIssueCode.tagTaken,
      level: ChainIssueLevel.blocking,
      message: getLocalText.s("The name \"%s\" is already taken by another node, direction or chain — "
        "two outbounds with one tag cannot coexist.", tag),
    ));
  }

  // ── мягкие находки ───────────────────────────────────────────────────────

  // Потерянные позиции. НЕ блокирующие: тег мог исчезнуть, пока подписка
  // обновлялась, и запереть форму значило бы не дать пользователю починить
  // ровно ту цепочку, которую он пришёл чинить. Сборка её всё равно
  // деградирует (`chain_hop_missing`) — здесь важно ПОКАЗАТЬ, что пропало.
  //
  // Только при готовом снимке целей: пока он не разобран, «позиций больше
  // нет» было бы приговором рабочей цепочке.
  if (ctx.targetsKnown) {
    final missing = [
      for (final h in hops)
        if (h.isNotEmpty && !ctx.candidates.containsKey(h) && h != state.tag) h,
    ];
    if (missing.isNotEmpty) {
      soft.add(ChainFormIssue(
        code: ChainIssueCode.missingHops,
        level: ChainIssueLevel.warning,
        message: getLocalText.s("These positions are no longer among the available targets: %s. "
        "A chain with such a reference will not reach the config.", _list(missing)),
        hops: missing,
      ));
    }
  }

  // T7 — узел со своим detour. Что произойдёт, зависит от ПОЗИЦИИ, и сказать
  // одно и то же про обе значило бы соврать про одну из них (проверено на
  // ядре 1.14.0-lx.27-rc.5):
  //
  //   позиция 0 (вход) — узел идёт в сеть как есть, вместе со своим детуром.
  //     Реальный путь ДЛИННЕЕ показанного: перед первым хопом добавляется ещё
  //     один, которого в списке нет → ПРЕДУПРЕЖДЕНИЕ (маршрут не тот, что
  //     нарисован), но не запрет: он работает, и пользователь вправе его
  //     хотеть;
  //   позиции ≥1 (звенья) — detour перезаписывается безусловно
  //     (`protocol/chain/transform.go:110`): поле одно, и именно им цепочка
  //     выражает «через предыдущий хоп». Путь ровно такой, как нарисован →
  //     СПРАВКА. Советовать «уберите detour» бессмысленно, он и так не
  //     применяется.
  if (hops.isNotEmpty && (ctx.candidates[hops[0]]?.detour ?? false)) {
    soft.add(ChainFormIssue(
      code: ChainIssueCode.detourAtEntry,
      level: ChainIssueLevel.warning,
      message: getLocalText.s("The first position (%s) dials through its own detour — the real path "
        "is longer than shown: one more hop precedes it that is not in this list.", hops[0]),
      hops: [hops[0]],
    ));
  }
  // Доработка 29.11 — detour, который ядро заменит путём через позицию ниже
  // везде, а не только в цепочке. Только у цепочки, которая соберётся:
  // включена, без блокирующих находок и потерянных позиций.
  final replaced = blocking.isEmpty &&
          state.enabled &&
          !soft.any((i) => i.code == ChainIssueCode.missingHops)
      ? chainFormDetourOverrides(state, ctx.bodies,
          originalTag: ctx.originalTag)
      : const <ChainDetourOverride>[];
  for (final o in replaced) {
    soft.add(ChainFormIssue(
      code: ChainIssueCode.detourReplaced,
      level: ChainIssueLevel.warning,
      message: chainDetourOverrideMessage(o),
      hops: [o.via],
    ));
  }

  // §393/SPEC 074 — грабли живых прогонов 24-25.08, ловим до запуска.
  // TCP-транспортные протоколы, через которые UDP-туннелю ехать некуда,
  // если сервер не проксирует UDP. Направления/группы/цепочки предыдущей
  // позицией — молчим: их фактический выход переменный.
  const tcpHops = {
    'vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http',
    'anytls', 'naive', 'shadowtls',
  };
  for (var i = 1; i < hops.length; i++) {
    final c = ctx.candidates[hops[i]];
    if (c == null) continue;
    if (c.masqueVhttp == 'h3') {
      soft.add(ChainFormIssue(
        code: ChainIssueCode.masqueFixedH3OnLink,
        level: ChainIssueLevel.warning,
        message: getLocalText.s(
            "Position %s is MASQUE with fixed h3: QUIC through the previous "
            "hop may hang. Set vhttp: auto (or h2) on the node.", hops[i]),
        hops: [hops[i]],
      ));
    }
    final prev = ctx.candidates[hops[i - 1]];
    if (c.outboundType == 'wireguard' &&
        prev != null &&
        tcpHops.contains(prev.outboundType)) {
      soft.add(ChainFormIssue(
        code: ChainIssueCode.wgBehindTcpHop,
        level: ChainIssueLevel.warning,
        message: getLocalText.s(
            "Position %s is WireGuard behind a TCP hop: the previous server "
            "must actually proxy UDP, otherwise the handshake goes nowhere.",
            hops[i]),
        hops: [hops[i]],
      ));
    }
  }

  return [...blocking, ...soft];
}

/// Можно ли сохранять: ни одной блокирующей находки.
///
/// Предупреждения и справки сохранению не мешают — они про маршрут, который
/// ядро примет; запрещать пользователю осознанный выбор форма не вправе.
bool chainFormCanSave(List<ChainFormIssue> issues) =>
    !issues.any((i) => i.blocks);

String _list(List<String> tags) => tags.join(', ');

/// §761 — проверка сборки по последнему собранному конфигу [bodies]:
/// цепочка [state] встаёт последней, прочие цепочки конфига держат свои
/// места. Отказ — кольцо, конфликт и прочее, из-за чего сборка цепочку
/// выбросит; `null` — цепочка собирается. [originalTag] — прежний тег
/// цепочки: её же экземпляр в конфиге не считается чужим.
///
/// Одна проверка на редактор и на плашку главного экрана
/// (`chain_trouble_state.dart`).
ChainTakeoverFailure? chainOnePathFailure(
  ChainFormState state,
  ChainBodies bodies, {
  String originalTag = '',
}) {
  if (bodies.isEmpty || state.hops.length < 2) return null;
  final (:tag, :local, :chains) = _withFormChain(state, bodies, originalTag);
  return checkChainTakeover(local, chains)
      .where((f) => f.chain == tag)
      .firstOrNull;
}

/// Конфиг [bodies] с цепочкой формы [state] последней: прочие цепочки
/// держат свои места, прежний экземпляр ([originalTag]) снят.
({String tag, ChainBodies local, List<String> chains}) _withFormChain(
  ChainFormState state,
  ChainBodies bodies,
  String originalTag,
) {
  final tag = state.tag.trim().isEmpty ? originalTag : state.tag.trim();
  final local = <String, ({String section, Map<String, dynamic> body})>{
    for (final e in bodies.entries)
      if (e.key != originalTag && e.key != tag) e.key: e.value,
  };
  local[tag] = (
    section: 'outbounds',
    body: {'tag': tag, 'type': 'chain', 'outbounds': [...state.hops]},
  );
  final others = [
    for (final e in local.entries)
      if (e.value.body['type'] == 'chain' && e.key != tag) e.key,
  ];
  return (tag: tag, local: local, chains: [...others, tag]);
}

/// Доработка 29.11 — узлы цепочки формы [state], которым ядро заменит
/// собственный `detour` ([chainDetourOverrides] по [bodies] с этой
/// цепочкой последней). Выключенная цепочка — пусто.
List<ChainDetourOverride> chainFormDetourOverrides(
  ChainFormState state,
  ChainBodies bodies, {
  String originalTag = '',
}) {
  if (!state.enabled || bodies.isEmpty || state.hops.length < 2) {
    return const [];
  }
  final (:tag, :local, :chains) = _withFormChain(state, bodies, originalTag);
  return [
    for (final o in chainDetourOverrides(local, chains))
      if (o.chain == tag) o,
  ];
}

/// Строка редактора: узел, его собственный `detour` и позиция ниже, через
/// которую он пойдёт. Позиции — с 1.
String chainDetourOverrideMessage(ChainDetourOverride o) => o.viaGroup
    ? getLocalText.s(
        "\"%s\" in \"%s\" has its own detour \"%s\"; in this chain it goes through position %d (\"%s\") instead.",
        o.node, o.via, o.detour!, o.position, o.prev)
    : getLocalText.s(
        "\"%s\" has its own detour \"%s\"; in this chain it goes through position %d (\"%s\") instead.",
        o.node, o.detour!, o.position, o.prev);

/// Что не так и что сделать — для находки формы и для плашки главного
/// экрана. `null` — отказ, который форма называет своей находкой (повтор,
/// вложенная цепочка): на плашку он не идёт.
///
/// Обе цепочки называются по тегу — одинаково в редакторе и на плашке.
///
/// [directionLabel] — подпись Направления по его тегу (или тегу двойника),
/// null — не Направление: место конфликта, где узел стоит не позицией, а
/// внутри Направления или группы, называет и её, а не выдаёт узел за позицию.
String? chainOnePathMessage(ChainTakeoverFailure f,
    {String? Function(String tag)? directionLabel}) {
  final p = f.position + 1;
  final op = f.otherPosition + 1;
  final hint = f.copyHint;
  return switch (f.fault) {
    ChainTakeoverFault.ring when hint != null && hint.position == 0 =>
      getLocalText.s(
          "\"%s\" at position %d is also inside \"%s\" at the entry — make a copy of \"%s\" without \"%s\" for the entry.",
          f.tag, p, hint.group, hint.group, f.tag),
    ChainTakeoverFault.ring when hint != null => getLocalText.s(
        "\"%s\" is the entry and also inside \"%s\" at position %d — make a copy of \"%s\" without \"%s\" for this position.",
        f.tag, hint.group, hint.position + 1, hint.group, f.tag),
    ChainTakeoverFault.twoPositions when hint != null => getLocalText.s(
        "\"%s\" is at positions %d and %d — make a copy of \"%s\" without \"%s\" for position %d.",
        f.tag, op, p, hint.group, f.tag, hint.position + 1),
    ChainTakeoverFault.otherChain => getLocalText.s(
        "\"%s\" is used in chain \"%s\" (%s) and in chain \"%s\" (%s) — make a copy of \"%s\" (and its nodes; WireGuard copies need other keys) for one of them.",
        f.tag,
        f.otherChain,
        _chainPlace(op, f.otherVia, f.tag, directionLabel),
        f.chain,
        _chainPlace(p, f.via, f.tag, directionLabel),
        f.tag),
    ChainTakeoverFault.detourRing => getLocalText.s(
        "In chain \"%s\" the detour of \"%s\" at the entry leads to \"%s\", which the chain takes over higher up — remove that detour or take \"%s\" out of the chain.",
        f.chain, f.tag, f.via, f.via),
    ChainTakeoverFault.localPort when f.via == f.tag => getLocalText.s(
        "\"%s\" at position %d of chain \"%s\" has a fixed local port (%s) — remove the port from the node, or put a copy of the node without the port at this position.",
        f.tag, p, f.chain, f.fields.join(', ')),
    ChainTakeoverFault.localPort => getLocalText.s(
        "\"%s\" inside \"%s\" at position %d of chain \"%s\" has a fixed local port (%s) — remove the port from the node, or use a copy of the node without the port in \"%s\".",
        f.tag, f.via, p, f.chain, f.fields.join(', '), f.via),
    ChainTakeoverFault.handshakeDetour when f.via == f.tag => getLocalText.s(
        "\"%s\" at position %d of chain \"%s\" has a handshake detour, so it would bypass the positions before it — put it first, or use a copy of the node without the handshake detour.",
        f.tag, p, f.chain),
    ChainTakeoverFault.handshakeDetour => getLocalText.s(
        "\"%s\" inside \"%s\" at position %d of chain \"%s\" has a handshake detour, so it would bypass the positions before it — use a copy of the node without the handshake detour in \"%s\".",
        f.tag, f.via, p, f.chain, f.via),
    ChainTakeoverFault.hopTagTaken => getLocalText.s(
        "The tag \"%s\" is taken by a node or group; the chain needs it for its hop — rename that node.",
        f.tag),
    // Повтор и вложенную цепочку форма называет своими находками выше;
    // кольцо без группы (узел стоит позицией дважды) — тот же повтор.
    _ => null,
  };
}

/// Место узла [tag] в цепочке: позиция [position] (с 1), а если узел стоит
/// там не сам, а внутри [via] — и кто его туда приводит.
String _chainPlace(int position, String via, String tag,
    String? Function(String tag)? directionLabel) {
  if (via.isEmpty || via == tag) {
    return getLocalText.s("position %d", position);
  }
  final label = directionLabel?.call(via);
  return label != null
      ? getLocalText.s("position %d (direction \"%s\" includes \"%s\")",
          position, label, tag)
      : getLocalText.s(
          "position %d (group \"%s\" includes \"%s\")", position, via, tag);
}

/// Подписи Направлений для [chainOnePathMessage]: тег и тег двойника →
/// [Direction.displayLabel].
String? Function(String tag) directionLabelLookup(
    Iterable<Direction> directions) {
  final map = {
    for (final d in directions) ...{
      d.tag: d.displayLabel,
      d.autoTag: d.displayLabel,
    },
  };
  return (tag) => map[tag];
}

ChainFormIssue? _onePathIssue(ChainFormState state, ChainFormContext ctx) {
  final f =
      chainOnePathFailure(state, ctx.bodies, originalTag: ctx.originalTag);
  if (f == null) return null;
  final message = chainOnePathMessage(f, directionLabel: (tag) {
    final c = ctx.candidates[tag];
    return c != null && c.kind == ChainHopKind.direction
        ? c.displayLabel
        : null;
  });
  if (message == null) return null;
  return ChainFormIssue(
    code: ChainIssueCode.onePath,
    level: ChainIssueLevel.blocking,
    message: message,
    hops: [
      for (final h in {f.via, f.otherVia, f.tag})
        if (state.hops.contains(h)) h,
    ],
  );
}
