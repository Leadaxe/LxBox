import 'package:flutter/material.dart';

import '../controllers/subscription_controller.dart';
import '../models/body_address.dart';
import '../models/direction.dart';
import '../models/link_group.dart';
import '../models/node_link.dart';
import '../models/node_spec.dart';
import '../models/protocol_names.dart';
import '../models/server_list.dart';
import '../models/source_chain.dart';
import '../models/source_replace.dart';
import '../services/builder/handshake_detour.dart' show takesHandshakeDetour;
import '../services/builder/node_link_pool.dart' show computeNodeLinkPool;
import '../services/builder/server_list_build.dart' show FolderDetourPlan;
import '../services/link_groups/link_group_graph.dart';
import '../services/node_link_address.dart';
import '../services/selector_info.dart';
import '../services/tag_resolver.dart';
import '../services/l10n/locale_controller.dart';
import 'picker_search.dart';
import 'urltest_mode_picker.dart' show urltestModeLabel;

/// §239 — выбранная цель detour-пикера.
class DetourTarget {
  const DetourTarget({required this.link, required this.display});

  /// Что сохранять (D-112): свободный сервер и Направление — корневая
  /// `{tag}` (финальный тег сервера, тег Направления); член ТЕКУЩЕЙ папки —
  /// пара `{id папки, сырой тег}` (финальный тег считает сборка, ссылка
  /// переживает смену префикса папки).
  final NodeLink link;

  /// Человекочитаемая подпись (для сообщений/подсветки).
  final String display;

  /// Сентинел «без detour».
  static const none = DetourTarget(link: NodeLink.none, display: '');
}

/// Сабстрока узла в пикере: `TYPE · server:port`; у безадресных (§435 —
/// группа §322, Tailscale) адреса нет — только тип, без `:0`.
String detourNodeSubline(NodeSpec n) {
  final addr = addressText(n.server, n.port);
  return [protocolCaps(n.protocol), if (addr.isNotEmpty) addr].join(' · ');
}

/// §248 — подпись сохранённого detour-значения: тег detour-Направления (или его
/// auto-двойника) → `⚙ <label>`; Направление не найден → значение как хранится
/// (сырой тег). Интра-приоритет омонимов (bare-тег члена СВОЕЙ папки
/// побеждает Направление-тёзку, зеркало `FolderDetourPlan`) — забота вызывающего:
/// он знает контекст папки, здесь только lookup по Направлениям.
/// §251 — текущий выбор Направления дописывается в скобках (`⚙ <label> (<node>)`),
/// когда известен (туннель up); видно, куда сейчас поедет трафик.
String detourDirectionDisplay(String stored, List<Direction> directions) {
  if (stored.isEmpty) return stored;
  for (final c in directions) {
    if (stored == c.tag || stored == c.autoTag) {
      final selected = SelectorInfo.I.selectedOf(stored);
      final pick = (selected != null && selected.isNotEmpty)
          ? ' ($selected)'
          : '';
      return '${c.displayLabel}$pick'; // §274 — ⚙ централизован в displayLabel
    }
  }
  return stored;
}

/// §439 — подпись сохранённой detour-ссылки [link]: корневая — через
/// [detourDirectionDisplay] (Направление → `⚙ <label>`, прочее — тег); член
/// папки [folder] (контекст экрана) — его сырой тег; узел другого контейнера
/// — финальная форма тега по источнику из [controller] (префикс + сырой тег),
/// без контроллера — сырой тег.
String detourLinkDisplay(
  NodeLink link, {
  required List<Direction> directions,
  SubscriptionController? controller,
  FolderServers? folder,
}) {
  if (link.isEmpty) return '';
  if (link.isRoot) return detourDirectionDisplay(link.tag, directions);
  if (folder != null && folder.id == link.folderId) return link.tag;
  for (final e in controller?.entries ?? const <SubscriptionEntry>[]) {
    if (e.list.id == link.folderId) {
      return containerFinalForm(e.list, link.tag);
    }
  }
  return link.tag;
}

/// §252 — разворот сохранённой detour-ссылки в цепочку хопов «как пакет
/// пойдёт», В ПОРЯДКЕ ПАКЕТА: самый глубокий транспорт (вплотную к телефону)
/// первым, прямой detour ноды — последним (§245: detour — входной; сама
/// экспансия идёт «цель → её detour → …», результат разворачивается).
/// Хоп-виды:
///  - член папки (пара, D-112) → дальше по его личному `member.detour` в
///    контексте его папки;
///  - detour-Направление (tag/autoTag) → терминальный хоп `⚙ label (выбор)` —
///    за Направлением выбор динамический;
///  - свободная одиночка (корневая ссылка финальным тегом) → дальше по её
///    `overrideDetour`;
///  - узел подписки и неизвестная цель — терминальный хоп.
/// Storage может содержать цикл до сборки (сборка роняет его участников) —
/// гейт visited + потолок 6 хопов. Превью best-effort: сложные политики
/// (append/replace, register) не разворачиваем — это про ЛИЧНУЮ ось цели.
List<String> detourPathHops(
  NodeLink stored, {
  required SubscriptionController controller,
  required List<Direction> directions,
  FolderServers? folder,
}) {
  final hops = <String>[];
  final visited = <NodeLink>{};
  var current = stored;
  var folderCtx = folder;
  while (current.isNotEmpty && hops.length < 6 && visited.add(current)) {
    // 1) Член папки: пара с `id` папки.
    if (!current.isRoot) {
      FolderServers? owner =
          folderCtx != null && folderCtx.id == current.folderId ? folderCtx : null;
      if (owner == null) {
        for (final e in controller.entries) {
          final l = e.list;
          if (l is FolderServers && l.id == current.folderId) {
            owner = l;
            break;
          }
        }
      }
      FolderMember? member;
      if (owner != null) {
        for (var k = 0; k < owner.members.length; k++) {
          if (folderMemberAddress(owner, k) == current) {
            member = owner.members[k];
            break;
          }
        }
      }
      hops.add(detourLinkDisplay(current,
          directions: directions, controller: controller, folder: folder));
      if (member == null) break; // узел подписки / неизвестная цель
      current = member.detour; // цепочка продолжается в папке члена
      folderCtx = owner;
      continue;
    }
    // 2) Detour-Направление — терминальный (его выбор показываем в скобках).
    final directionText = detourDirectionDisplay(current.tag, directions);
    if (directionText != current.tag) {
      hops.add(directionText);
      break;
    }
    // 3) Свободная одиночка по финальному тегу → её личный detour.
    UserServer? owner;
    for (final e in controller.entries) {
      final l = e.list;
      if (l is! UserServer || !l.enabled) continue;
      for (final n in l.nodes) {
        if (TagResolver.displayTag(l.tagPrefix, n.tag) == current.tag) {
          owner = l;
          break;
        }
      }
      if (owner != null) break;
    }
    hops.add(current.tag);
    if (owner == null) break; // неизвестная цель — дальше не разворачиваем
    current = owner.detourPolicy.overrideDetour;
    folderCtx = null;
  }
  // Экспансия шла «цель → её detour → …» (вглубь); физически пакет идёт
  // из глубины наружу — разворачиваем в порядок пакета.
  return hops.reversed.toList();
}

/// §251 — заголовок Направления в секции Directions пикера: `⚙ <label>` + текущий
/// выбор селектора в скобках, когда известен.
String _directionTitle(Direction c) {
  final selected = SelectorInfo.I.selectedOf(c.tag);
  final pick =
      (selected != null && selected.isNotEmpty) ? ' ($selected)' : '';
  return '${c.displayLabel}$pick'; // §274 — ⚙ централизован в displayLabel
}

/// §248 — Направления для секции Directions пикера: enabled && isDetour. Омонимия:
/// Направление, чей tag совпадает с bare-тегом распарсенного члена [currentFolder],
/// скрыт — такое значение резолвится в члена (интра побеждает, приоритет
/// bareIndex в FolderDetourPlan), однозначно закодировать выбор Направления
/// нельзя. Члены без enabled-фильтра: у выключенного тёзки достаточно
/// включиться, чтобы ссылка молча сменила смысл — коллизию не создаём вовсе.
List<Direction> visibleDetourDirections(
    List<Direction> directions, FolderServers? currentFolder) {
  final memberBareTags = <String>{
    if (currentFolder != null)
      for (final m in currentFolder.members)
        if (m.node != null) m.node!.tag,
  };
  return [
    for (final c in directions)
      if (c.enabled && c.isDetour && !memberBareTags.contains(c.tag)) c,
  ];
}

/// Задача 756 — группа свёртки источника как цель detour.
typedef ReplaceGroupTarget = ({String tag, ReplaceMode mode, String source});

/// Задача 756 — группы свёртки (фича 565, «Replace with a group») для секции
/// Replace groups пикера: включённые источники, все режимы. Имя свёртки —
/// корневая цель ссылок (`computeNodeLinkPool`), у `both` целью идёт
/// селектор, двойник `<tag>-auto` отдельно не предлагается (как у
/// Направлений). Скрыты: группа источника [selfSourceId] (узел не ходит через
/// группу, в которой состоит), пустое имя и имя, совпавшее с тегом
/// Направления или его двойника — такая ссылка разрешилась бы в Направление
/// (`replace_tag_conflict`).
List<ReplaceGroupTarget> visibleReplaceGroups(
  List<SubscriptionEntry> entries, {
  List<Direction> directions = const [],
  String selfSourceId = '',
}) {
  final taken = <String>{
    for (final d in directions) ...[d.tag, d.autoTag],
  };
  final out = <ReplaceGroupTarget>[];
  for (final e in entries) {
    final list = e.list;
    final r = list.replace;
    if (r == null || !list.enabled) continue;
    if (selfSourceId.isNotEmpty && list.id == selfSourceId) continue;
    final tag = r.tag.trim();
    if (tag.isEmpty || !taken.add(tag)) continue;
    out.add((tag: tag, mode: r.mode, source: e.displayName));
  }
  return out;
}

/// Фича 033 (задача 782 W3) — группа из ссылок [groupTag] как detour носителя
/// [holder] (сам узел; у политики источника — все его узлы) замыкает
/// кольцо: от группы путь (члены, раскрытые контейнеры, вложенные группы,
/// цепочки) приходит в носителя. Пикер такую группу не предлагает, а
/// сохранённый detour на неё показывается с ⚠ (кольцо возникло позже —
/// группа изменилась). Сборка в этом случае снимает член группы
/// (`group_member_dropped`).
bool detourGroupLoops(
  String groupTag, {
  required List<NodeLink> holder,
  required List<ServerList> lists,
  List<Direction> directions = const [],
  List<LinkGroup> linkGroups = const [],
  List<SourceChain> chains = const [],
}) {
  if (holder.isEmpty || !linkGroups.any((g) => g.tag == groupTag)) {
    return false;
  }
  return detourGroupLoopCheck(
    holder: holder,
    lists: lists,
    directions: directions,
    linkGroups: linkGroups,
    chains: chains,
  )(groupTag);
}

/// Проверка кольца для набора групп одним пулом и графом (пикер зовёт её
/// на каждую группу секции).
bool Function(String groupTag) detourGroupLoopCheck({
  required List<NodeLink> holder,
  required List<ServerList> lists,
  List<Direction> directions = const [],
  List<LinkGroup> linkGroups = const [],
  List<SourceChain> chains = const [],
}) {
  if (holder.isEmpty || linkGroups.isEmpty) return (_) => false;
  final pool = computeNodeLinkPool(lists,
      directions: directions,
      linkGroupTags: [
        for (final g in linkGroups)
          if (g.enabled) g.tag,
      ]);
  // Detour носителя в граф не берётся: проверяется именно он.
  final graph =
      linkGroupGraph(groups: linkGroups, chains: chains, pool: pool);
  final tags = [for (final h in holder) pool.finalOf(h) ?? h.tag];
  return (g) => linkGroupLoopsForHolder(g, tags, graph);
}

/// Ссылка, которую политика [p] даёт узлу как detour на сборке (зеркало
/// `ServerListBuild.build`): override при Replace или при «использовать
/// detour» с непустым override; иначе — нет.
NodeLink _effectiveDetour(DetourPolicy p) {
  final link = p.overrideDetour;
  if (link.isEmpty) return NodeLink.none;
  if (p.replaceDetourChain || p.useDetourServers) return link;
  return NodeLink.none;
}

/// Задача 239 (update 11.12.2026) — кольцо через узлы: путь detour от
/// кандидата (по текущим настройкам каждого источника — личный detour,
/// политика папки с exempt, override подписки или сервера) приходит в
/// одного из узлов носителя [holder]. Сборка такое кольцо роняет целиком,
/// поэтому пикер приглушает кандидата «leads back here». Выключенные
/// источники и члены в конфиг не идут — путь через них обрывается (цель
/// недоступна, `detour_unavailable`), кольца нет. Направления, группы и
/// свёртки — терминальные хопы (их выбор динамический).
///
/// Помощник WARP (`handshakeDetour`) — такое же ребро: кольцо через него
/// сборка тоже роняет.
bool Function(NodeLink candidate) detourNodeLoopCheck({
  required List<NodeLink> holder,
  required List<ServerList> lists,
}) {
  if (holder.isEmpty) return (_) => false;
  final next = <NodeLink, NodeLink>{};
  NodeLink orHelper(NodeLink detour, NodeSpec node, NodeLink helper) =>
      detour.isEmpty && takesHandshakeDetour(node) ? helper : detour;
  final subs = <String, SubscriptionServers>{};
  for (final l in lists) {
    if (!l.enabled) continue;
    switch (l) {
      case UserServer():
        for (final n in l.nodes) {
          final a = nodeAddressIn(l, n);
          if (a == null) continue;
          next.putIfAbsent(
              a,
              () => orHelper(_effectiveDetour(l.detourPolicy.forNode(n)), n,
                  l.handshakeDetour));
        }
      case FolderServers():
        final plan = FolderDetourPlan(l);
        final raw = containerRawTags(l);
        final nodes = l.nodes;
        final helpers = l.nodeHandshakeDetours;
        for (var i = 0; i < nodes.length; i++) {
          final a = nodeAddressIn(l, nodes[i], raw: raw);
          if (a == null) continue;
          next.putIfAbsent(
              a,
              () => orHelper(
                  _effectiveDetour(
                      plan.policyFor(i, l.detourPolicy).forNode(nodes[i])),
                  nodes[i],
                  helpers[i]));
        }
      case SubscriptionServers():
        // Узлы подписки целью пикера не бывают, а их тысячи: карту по ним
        // не строим — путь заходит в подписку только по чужой ссылке, тогда
        // сырые теги считаются лениво.
        subs[l.id] = l;
    }
  }
  final subNodes = <String, Map<String, NodeSpec>>{};
  NodeLink nextOf(NodeLink cur) {
    final known = next[cur];
    if (known != null) return known;
    final sub = cur.isRoot ? null : subs[cur.folderId];
    if (sub == null) return NodeLink.none;
    final node = subNodes.putIfAbsent(
        sub.id,
        () => {
              for (final e in containerRawTags(sub).entries) e.value: e.key,
            })[cur.tag];
    return node == null
        ? NodeLink.none
        : _effectiveDetour(sub.detourPolicy.forNode(node));
  }

  final target = holder.toSet();
  return (candidate) {
    final seen = <NodeLink>{};
    var cur = candidate;
    while (cur.isNotEmpty && seen.add(cur)) {
      if (target.contains(cur)) return true;
      cur = nextOf(cur);
    }
    return false;
  };
}

/// Ветка пикера — члены другой папки (задача 239, update 11.12.2026).
typedef OtherFolderDetourRow = ({
  String bare,
  NodeLink link,
  NodeSpec node,
  String display,
  bool loops,
});

/// Члены других включённых папок для пикера detour, по папке в порядке
/// источников: включённые разобранные члены с тегом, кроме узлов автовыбора
/// (§322) и самого носителя [holder]; папка [currentFolder] (своя) — нет,
/// она в «This folder». Папка без таких членов не попадает в выдачу.
/// [loops] — кольцо по [detourNodeLoopCheck].
List<({FolderServers folder, String name, List<OtherFolderDetourRow> rows})>
    otherFolderDetourBranches(
  List<SubscriptionEntry> entries, {
  FolderServers? currentFolder,
  List<NodeLink> holder = const [],
  bool Function(NodeLink)? loops,
}) {
  final self = holder.toSet();
  final out =
      <({FolderServers folder, String name, List<OtherFolderDetourRow> rows})>[];
  for (final e in entries) {
    final f = e.list;
    if (f is! FolderServers || !f.enabled) continue;
    if (currentFolder != null && f.id == currentFolder.id) continue;
    final raw = containerRawTags(f);
    final rows = <OtherFolderDetourRow>[];
    for (final m in f.members) {
      final n = m.node;
      if (!m.enabled || n == null || n.tag.isEmpty || n.isGroup) continue;
      final rawTag = raw[n];
      if (rawTag == null) continue;
      final link = NodeLink(folderId: f.id, tag: rawTag);
      if (self.contains(link)) continue;
      rows.add((
        bare: n.tag,
        link: link,
        node: n,
        display: containerFinalForm(f, rawTag),
        loops: loops?.call(link) ?? false,
      ));
    }
    if (rows.isNotEmpty) {
      out.add((folder: f, name: e.displayName, rows: rows));
    }
  }
  return out;
}

/// §239 — единый пикер цели detour. Дисциплина владения:
///  - «свободные» одиночные серверы (enabled UserServer) — всегда;
///  - члены [currentFolder] — только если она задана (member/override
///    самой папки); секция сворачиваемая (ExpansionTile);
///  - члены ДРУГИХ включённых папок — веткой на папку после Standalone
///    (update 11.12.2026, [otherFolderDetourBranches]); ссылка — пара
///    «папка + сырой тег»;
///  - §248 — detour-Направления ([directions] с enabled && isDetour) — секцией
///    Directions выше Standalone; вызывающий грузит SettingsStorage.getDirections
///    перед показом;
///  - задача 756 — группы свёртки чужих источников секцией Replace groups
///    (см. [visibleReplaceGroups]); [selfSourceId] — источник, которому
///    назначают detour, в контексте папки — она сама.
///
/// Фича 033 — корневые группы из ссылок ([linkGroups], включённые) секцией
/// Auto groups (решение владельца 01.12.2026, паритет с лаунчером); узел
/// автовыбора в папке по-прежнему не цель (006 · P12). Группа, в составе
/// которой носитель [holder] уже есть (напрямую, через раскрытие контейнера,
/// вложенную группу или цепочку из [chains]), видна приглушённой с
/// «leads back here» и не выбирается ([detourGroupLoops]).
///
/// [selfBareTag] — исключить сам настраиваемый узел (по голому тегу для
/// членов текущей папки и по display-form для свободных, см. вызовы).
///
/// [title], [noneLabel] — тот же список для помощника WARP (Handshake detour).
///
/// Возвращает null при отмене, [DetourTarget.none] при «None».
Future<DetourTarget?> showDetourTargetPicker(
  BuildContext context, {
  required SubscriptionController controller,
  List<Direction> directions = const [],
  FolderServers? currentFolder,
  String selfBareTag = '',
  String selfDisplayTag = '',
  String selfSourceId = '',
  List<LinkGroup> linkGroups = const [],
  List<SourceChain> chains = const [],
  List<NodeLink> holder = const [],
  String? title,
  String? noneLabel,
}) {
  final none = noneLabel ?? getLocalText.s("None (direct)");
  // Фича 033 — группы из ссылок: включённые; кольцо — приглушено.
  final loops = detourGroupLoopCheck(
    holder: holder,
    lists: [for (final e in controller.entries) e.list],
    directions: directions,
    linkGroups: linkGroups,
    chains: chains,
  );
  final groupRows = [
    for (final g in linkGroups)
      if (g.enabled) (group: g, loops: loops(g.tag)),
  ];

  // Кольцо через узлы (одиночки и члены других папок) — приглушено.
  final nodeLoops = detourNodeLoopCheck(
    holder: holder,
    lists: [for (final e in controller.entries) e.list],
  );

  final holderSet = holder.toSet();

  // Свободные одиночки (display-form, §080).
  final free = <(String display, NodeSpec node)>[];
  for (final e in controller.entries) {
    final list = e.list;
    if (list is! UserServer) continue;
    if (!list.enabled) continue; // disabled не эмитит outbounds (§080)
    for (final n in list.nodes) {
      if (n.tag.isEmpty) continue;
      // §322 — узел автовыбора целью detour быть не может: цепочка через
      // ротирующийся пул непредсказуема (какой хоп сработает — решает ядро).
      if (n.isGroup) continue;
      final display = TagResolver.displayTag(list.tagPrefix, n.tag);
      if (selfDisplayTag.isNotEmpty && display == selfDisplayTag) continue;
      // Сам носитель — не цель (и не «кольцо»): его в списке нет.
      if (holderSet.contains(NodeLink(tag: display))) continue;
      free.add((display, n));
    }
  }

  // Члены текущей папки (голые теги для показа, адрес-пара для записи;
  // битые и self исключены).
  final members = <(String bare, NodeLink link, NodeSpec node)>[];
  final folder = currentFolder;
  if (folder != null) {
    final raw = containerRawTags(folder);
    for (final m in folder.members) {
      final n = m.node;
      if (n == null || n.tag.isEmpty) continue;
      if (n.isGroup) continue; // §322 — см. выше
      if (selfBareTag.isNotEmpty && n.tag == selfBareTag) continue;
      final rawTag = raw[n];
      if (rawTag == null) continue;
      members.add((n.tag, NodeLink(folderId: folder.id, tag: rawTag), n));
    }
  }

  // Члены других включённых папок — по ветке на папку.
  final otherFolders = otherFolderDetourBranches(
    controller.entries,
    currentFolder: folder,
    holder: holder,
    loops: nodeLoops,
  );

  // §248 — detour-Направления (фильтрация — см. [visibleDetourDirections]).
  final detourDirections = visibleDetourDirections(directions, folder);

  // Задача 756 — группы свёртки источников.
  final replaceGroups = visibleReplaceGroups(
    controller.entries,
    directions: directions,
    selfSourceId: selfSourceId.isNotEmpty ? selfSourceId : (folder?.id ?? ''),
  );

  // Строки пикера: одна плитка на строку и без поиска, и в результатах
  // поиска (🔍 в шапке, [SearchablePickerSheet]).
  TextStyle sub(BuildContext ctx) => TextStyle(
      fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant);
  final noneItem = PickerItem(
    search: [none],
    build: (ctx) => ListTile(
      leading: const Icon(Icons.block_flipped, size: 20),
      title: Text(none),
      onTap: () => Navigator.pop(ctx, DetourTarget.none),
    ),
  );
  final memberItems = [
    for (final (bare, link, n) in members)
      PickerItem(
        search: [bare, detourNodeSubline(n)],
        build: (ctx) => ListTile(
          contentPadding: const EdgeInsets.only(left: 32, right: 16),
          title: Text(bare, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(detourNodeSubline(n), style: sub(ctx)),
          onTap: () =>
              Navigator.pop(ctx, DetourTarget(link: link, display: bare)),
        ),
      ),
  ];
  final directionItems = [
    for (final c in detourDirections)
      PickerItem(
        search: [_directionTitle(c), c.tag, getLocalText.s("Switchable detour direction")],
        build: (ctx) => ListTile(
          // §251 — текущий выбор Направления в скобках (когда туннель up
          // и группы известны): видно, куда СЕЙЧАС поедет трафик.
          title: Text(_directionTitle(c),
              maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(getLocalText.s("Switchable detour direction"),
              style: sub(ctx)),
          onTap: () => Navigator.pop(ctx,
              DetourTarget(link: NodeLink(tag: c.tag), display: c.displayLabel)),
        ),
      ),
  ];
  String replaceSub(ReplaceGroupTarget g) => [
        switch (g.mode) {
          ReplaceMode.manual => getLocalText.s("Manual"),
          ReplaceMode.auto => getLocalText.s("Auto"),
          ReplaceMode.both => getLocalText.s("Both"),
        },
        if (g.source.isNotEmpty && g.source != g.tag) g.source,
      ].join(' · ');
  final replaceItems = [
    for (final g in replaceGroups)
      PickerItem(
        search: [g.tag, replaceSub(g)],
        build: (ctx) => ListTile(
          title: Text(g.tag, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(replaceSub(g),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: sub(ctx)),
          onTap: () => Navigator.pop(
              ctx, DetourTarget(link: NodeLink(tag: g.tag), display: g.tag)),
        ),
      ),
  ];
  String groupSub(LinkGroup group, bool loops) => loops
      ? getLocalText.s("leads back here")
      : getLocalText.plural(
          "Auto group · %2\$s %3\$s · %1\$d members",
          group.members.length,
          urltestModeEmoji(group.params.mode),
          urltestModeLabel(group.params.mode));
  final groupItems = [
    for (final (:group, :loops) in groupRows)
      PickerItem(
        search: [group.tag, groupSub(group, loops)],
        build: (ctx) {
          final cs = Theme.of(ctx).colorScheme;
          return ListTile(
            key: ValueKey('detour-group-${group.tag}'),
            enabled: !loops,
            title: Text(group.tag,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(groupSub(group, loops),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    color: loops ? cs.error : cs.onSurfaceVariant)),
            onTap: loops
                ? null
                : () => Navigator.pop(
                    ctx,
                    DetourTarget(
                        link: NodeLink(tag: group.tag), display: group.tag)),
          );
        },
      ),
  ];
  // Строка узла: кольцо — приглушена «leads back here», не выбирается.
  Widget nodeTile(BuildContext ctx,
      {required String title,
      required NodeSpec node,
      required bool loops,
      required DetourTarget target,
      Key? key,
      EdgeInsetsGeometry? padding}) {
    final cs = Theme.of(ctx).colorScheme;
    return ListTile(
      key: key,
      contentPadding: padding,
      enabled: !loops,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
          loops ? getLocalText.s("leads back here") : detourNodeSubline(node),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: 12, color: loops ? cs.error : cs.onSurfaceVariant)),
      onTap: loops ? null : () => Navigator.pop(ctx, target),
    );
  }

  final freeItems = [
    for (final (display, n) in free)
      PickerItem(
        search: [display, detourNodeSubline(n)],
        build: (ctx) => nodeTile(ctx,
            title: display,
            node: n,
            loops: nodeLoops(NodeLink(tag: display)),
            target: DetourTarget(link: NodeLink(tag: display), display: display)),
      ),
  ];
  final folderItems = [
    for (final b in otherFolders)
      (
        title: '${b.name} (${b.rows.length})',
        items: [
          for (final (k, r) in b.rows.indexed)
            PickerItem(
              search: [r.bare, r.display, detourNodeSubline(r.node)],
              build: (ctx) => nodeTile(ctx,
                  key: ValueKey('detour-folder-${b.folder.id}-$k'),
                  title: r.bare,
                  node: r.node,
                  loops: r.loops,
                  padding: const EdgeInsets.only(left: 32, right: 16),
                  target: DetourTarget(link: r.link, display: r.display)),
            ),
        ],
      ),
  ];
  final thisFolder = folder == null
      ? null
      : getLocalText.s("This folder (%d)", members.length);

  return showPickerSheet<DetourTarget>(
    context: context,
    builder: (ctx) {
      final muted = Theme.of(ctx).colorScheme.onSurfaceVariant;
      return SearchablePickerSheet(
        title: title ?? getLocalText.s("Detour server"),
        sections: [
          PickerSection(items: [noneItem]),
          if (thisFolder != null)
            PickerSection(title: thisFolder, items: memberItems),
          PickerSection(
              title: getLocalText.s("Directions"), items: directionItems),
          PickerSection(
              title: getLocalText.s("Replace groups"), items: replaceItems),
          PickerSection(title: getLocalText.s("Auto groups"), items: groupItems),
          PickerSection(
              title: getLocalText.s("Standalone servers"), items: freeItems),
          for (final f in folderItems)
            PickerSection(title: f.title, items: f.items),
        ],
        idle: [
          noneItem.build(ctx),
          if (thisFolder != null)
            ExpansionTile(
              leading: const Icon(Icons.folder_outlined, size: 20),
              title: Text(thisFolder),
              subtitle: Text(
                getLocalText.s("Chains inside the folder get the folder detour appended"),
                style: TextStyle(fontSize: 12, color: muted),
              ),
              children: memberItems.isEmpty
                  ? [
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(getLocalText.s("No other servers in this folder"),
                            style: TextStyle(color: muted)),
                      ),
                    ]
                  : [for (final i in memberItems) i.build(ctx)],
            ),
          // §248 — переключаемые прослойки; секция выше Standalone,
          // пустая (нет подходящих Направлений) — не показывается.
          if (directionItems.isNotEmpty) ...[
            pickerSectionHeader(ctx, getLocalText.s("Directions")),
            for (final i in directionItems) i.build(ctx),
          ],
          if (replaceItems.isNotEmpty) ...[
            pickerSectionHeader(ctx, getLocalText.s("Replace groups")),
            for (final i in replaceItems) i.build(ctx),
          ],
          if (groupItems.isNotEmpty) ...[
            pickerSectionHeader(ctx, getLocalText.s("Auto groups")),
            for (final i in groupItems) i.build(ctx),
          ],
          if (freeItems.isNotEmpty) ...[
            pickerSectionHeader(ctx, getLocalText.s("Standalone servers")),
            for (final i in freeItems) i.build(ctx),
          ] else
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(getLocalText.s("No standalone servers available"),
                  style: TextStyle(color: muted)),
            ),
          // Члены других папок — свёрнутая ветка на папку (как This folder).
          for (final f in folderItems)
            ExpansionTile(
              leading: const Icon(Icons.folder_outlined, size: 20),
              title: Text(f.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              children: [for (final i in f.items) i.build(ctx)],
            ),
          const SizedBox(height: 8),
        ],
      );
    },
  );
}
