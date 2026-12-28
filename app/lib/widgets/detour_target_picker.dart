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
import '../services/detour_loops.dart';
import '../services/node_link_address.dart';
import '../services/rule_target_servers.dart' show replaceTargets;
import '../services/selector_info.dart';
import '../services/tag_resolver.dart';
import '../services/l10n/locale_controller.dart';
import 'outbound_picker_servers.dart' show RuleTargetKindLabel, ruleTargetKindText;
import 'picker_search.dart';
import 'urltest_mode_picker.dart' show urltestModeLabel;

export '../services/detour_loops.dart'
    show detourGroupLoopCheck, detourGroupLoops, detourNodeLoopCheck;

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
  return [protocolCaps(n.shownProtocol), if (addr.isNotEmpty) addr].join(' · ');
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
  if (link.isRoot) {
    final direction = detourDirectionDisplay(link.tag, directions);
    return direction != link.tag
        ? direction
        : _replacedSourceTitle(link.tag, controller) ?? link.tag;
  }
  if (folder != null && folder.id == link.folderId) return link.tag;
  for (final e in controller?.entries ?? const <SubscriptionEntry>[]) {
    if (e.list.id == link.folderId) {
      return containerFinalForm(e.list, link.tag);
    }
  }
  return link.tag;
}

/// 790 — имя папки или подписки, группа которой зовётся [tag] (как в окне
/// выбора и в цели правила); `null` — такой группы сборка не выпустит.
String? _replacedSourceTitle(String tag, SubscriptionController? controller) {
  for (final e in controller?.entries ?? const <SubscriptionEntry>[]) {
    if (e.list.enabled && e.list.replace?.tag.trim() == tag) {
      return e.displayName;
    }
  }
  return null;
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
    // 790 — группа источника: выбор в ней динамический, дальше не идём.
    if (_replacedSourceTitle(current.tag, controller) case final title?) {
      hops.add(title);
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
typedef ReplaceGroupTarget = ({
  String tag,
  ReplaceMode mode,
  String source,
  String sourceId,
});

/// Задача 756 — группы свёртки (фича 565, «Replace with a group») для веток
/// источников пикера (790, 27.12.2026: строка папки сама — цель): включённые источники, все режимы. Имя свёртки —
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
    out.add((tag: tag, mode: r.mode, source: e.displayName, sourceId: list.id));
  }
  return out;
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
///  - задача 756, 790 — чужой источник, заменённый группой: выбирается сама
///    строка его ветки (см. [visibleReplaceGroups]); [selfSourceId] — источник, которому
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
  // поиска (🔍 в шапке, [PickerWindow]).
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
  // Вид группы — той же подписью, что в окне цели правила.
  final replaceKinds = {
    for (final t in replaceTargets([for (final e in controller.entries) e.list],
        groups: linkGroups, directions: directions))
      t.folderId: t,
  };
  // Группа, из которой путь ведёт обратно к носителю, — приглушена.
  bool replaceLoops(ReplaceGroupTarget g) {
    if (holder.isEmpty) return false;
    for (final e in controller.entries) {
      final l = e.list;
      if (l.id != g.sourceId) continue;
      return containerRawTags(l)
          .values
          .any((t) => nodeLoops(NodeLink(folderId: l.id, tag: t)));
    }
    return false;
  }

  void pickReplace(BuildContext ctx, ReplaceGroupTarget g) => Navigator.pop(
      ctx, DetourTarget(link: NodeLink(tag: g.tag), display: g.tag));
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
  // Ветка на источник, в порядке списка: папка с серверами, заменённая папка
  // (выбирается сама) или заменённая подписка (только группа).
  final folderItems = [
    for (final e in controller.entries)
      if ((
        otherFolders.where((b) => b.folder.id == e.list.id).firstOrNull,
        replaceGroups.where((g) => g.sourceId == e.list.id).firstOrNull,
      )
          case (final b, final g) when b != null || g != null)
        (
          title: g?.source ?? '${b!.name} (${b.rows.length})',
          group: g,
          loops: g != null && replaceLoops(g),
          items: [
            for (final (k, r) in (b?.rows ?? const []).indexed)
              PickerItem(
                search: [r.bare, r.display, detourNodeSubline(r.node)],
                build: (ctx) => nodeTile(ctx,
                    key: ValueKey('detour-folder-${b!.folder.id}-$k'),
                    title: r.bare,
                    node: r.node,
                    loops: r.loops,
                    padding: const EdgeInsets.only(left: 32, right: 16),
                    target: DetourTarget(link: r.link, display: r.display)),
              ),
          ],
        ),
  ];
  Widget branch(BuildContext ctx,
          ({
            String title,
            ReplaceGroupTarget? group,
            bool loops,
            List<PickerItem> items,
          }) f,
          {bool withItems = true}) =>
      PickerBranch(
        title: f.title,
        subtitle: f.loops
            ? getLocalText.s("leads back here")
            : f.group != null && f.group!.tag != f.group!.source
                ? f.group!.tag
                : null,
        trailing: switch (replaceKinds[f.group?.sourceId]) {
          final k? => RuleTargetKindLabel(k, fontSize: 15),
          null => null,
        },
        enabled: !f.loops,
        onPick: f.group == null ? null : () => pickReplace(ctx, f.group!),
        children: [
          if (withItems)
            for (final i in f.items) i.build(ctx),
        ],
      );
  final thisFolder = folder == null
      ? null
      : getLocalText.s("This folder (%d)", members.length);

  return showPickerWindow<DetourTarget>(
    context: context,
    builder: (ctx) {
      final muted = Theme.of(ctx).colorScheme.onSurfaceVariant;
      return PickerWindow(
        title: title ?? getLocalText.s("Detour server"),
        sections: [
          PickerSection(items: [noneItem]),
          if (thisFolder != null)
            PickerSection(title: thisFolder, items: memberItems),
          PickerSection(
              title: getLocalText.s("Directions"), items: directionItems),
          PickerSection(title: getLocalText.s("Auto groups"), items: groupItems),
          PickerSection(
              title: getLocalText.s("Standalone servers"), items: freeItems),
          for (final f in folderItems)
            PickerSection(title: f.title, items: [
              if (f.group case final g?)
                PickerItem(
                  search: [
                    g.source,
                    g.tag,
                    if (replaceKinds[g.sourceId] case final k?)
                      ruleTargetKindText(k),
                  ],
                  build: (ctx) => branch(ctx, f, withItems: false),
                ),
              ...f.items,
            ]),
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
          for (final f in folderItems) branch(ctx, f),
          const SizedBox(height: 8),
        ],
      );
    },
  );
}
