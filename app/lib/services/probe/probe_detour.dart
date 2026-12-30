/// §730 — detour источника в «Тесте серверов» (probe-сессия без VPN).
///
/// Боевая сборка ведёт узлы источника через `DetourPolicy.overrideDetour`
/// (ссылка D-112, разрешается вторым проходом сборки), а probe-конфиг
/// собирается без политики. Здесь — чистая классификация: по источнику и
/// списку всех источников решить для каждого тестируемого узла, можно ли
/// пройти тот же путь в пробе.
///
/// Правило владельца (15.11.2026): статический detour (ссылка на конкретный
/// узел) учитываем; динамический (Направление и его `-auto`, служебный
/// outbound шаблона, цепочка, узел-группа) не учитываем и явно пишем это на
/// экране. Один уровень: цель, у которой свой override, — «не учтён».
///
/// Помощник WARP (`handshake_detour`) — строже: узел без него вышел бы со
/// своей страной, поэтому помощник, который в пробе не воспроизвести, —
/// [ProbeDetourKind.needsVpn]: узел не проверяется вовсе, не напрямую.
///
/// Индекс плана = индекс [ProbeController.probeNodesOf]: у папки — члены
/// (без фильтра enabled), у подписки и сервера — `nodes`.
library;

import '../../models/node_link.dart';
import '../../models/node_spec.dart';
import '../../models/server_list.dart';
import '../../models/tls_policy.dart';
import '../builder/handshake_detour.dart';
import '../builder/server_list_build.dart' show FolderDetourPlan;
import '../node_hash.dart' show sourceDisableKeys;
import '../node_link_address.dart' show containerRawTags;
import '../tag_resolver.dart';

/// Исход для одного узла.
enum ProbeDetourKind {
  /// detour не задан (или снят `useDetourServers=false` без replace).
  none,

  /// Узел в пробе идёт через цель — как в туннеле.
  applied,

  /// detour задан, но в пробе не воспроизводится: узел проверяется напрямую.
  unapplied,

  /// Узел WARP с помощником, которого в пробе нет: проверка только при VPN.
  needsVpn,
}

/// Маршрут одного узла в пробе.
final class ProbeDetourRoute {
  const ProbeDetourRoute.none()
      : kind = ProbeDetourKind.none,
        target = null,
        replace = false,
        targetSkipChain = false,
        targetTls = const TlsLayers(),
        targetLabel = '',
        targetVia = null,
        handshake = false;

  const ProbeDetourRoute.unapplied()
      : kind = ProbeDetourKind.unapplied,
        target = null,
        replace = false,
        targetSkipChain = false,
        targetTls = const TlsLayers(),
        targetLabel = '',
        targetVia = null,
        handshake = false;

  const ProbeDetourRoute.needsVpn()
      : kind = ProbeDetourKind.needsVpn,
        target = null,
        replace = false,
        targetSkipChain = false,
        targetTls = const TlsLayers(),
        targetLabel = '',
        targetVia = null,
        handshake = true;

  const ProbeDetourRoute.applied({
    required NodeSpec this.target,
    required this.replace,
    required this.targetLabel,
    this.targetSkipChain = false,
    this.targetTls = const TlsLayers(),
    this.handshake = false,
    this.targetVia,
  }) : kind = ProbeDetourKind.applied;

  final ProbeDetourKind kind;

  /// Цель — помощник WARP: узел только открывает через неё туннель.
  final bool handshake;

  /// Узел, через который идёт сам помощник; только у помощника
  /// ([handshake]). `null` — помощник идёт напрямую.
  final NodeSpec? targetVia;

  /// Цель (только [ProbeDetourKind.applied]).
  final NodeSpec? target;

  /// REPLACE (§073): родная цепочка узла не эмитится; иначе APPEND — цель
  /// хвостом родной цепочки.
  final bool replace;

  /// У источника цели `useDetourServers=false`: её родная цепочка в боевой
  /// сборке снята — снимаем и в пробе.
  final bool targetSkipChain;

  /// §636 — уровни TLS-политики цели (как у её источника в туннеле).
  final TlsLayers targetTls;

  /// Тег цели для пометки «Tested through %s.» (префикс источника + сырой
  /// тег; уникализацию сборки не воспроизводим).
  final String targetLabel;
}

/// План по индексам пробы. Узлы без detour в карте отсутствуют.
final class ProbeDetourPlan {
  const ProbeDetourPlan(this.byIndex);

  static const empty = ProbeDetourPlan({});

  /// План одного узла (диагностика узла: в пробе он под индексом 0).
  factory ProbeDetourPlan.single(ProbeDetourRoute route) =>
      ProbeDetourPlan(route.kind == ProbeDetourKind.none ? const {} : {0: route});

  final Map<int, ProbeDetourRoute> byIndex;

  ProbeDetourRoute at(int i) => byIndex[i] ?? const ProbeDetourRoute.none();

  /// Ни у одного узла detour не задан — пометки нет, проба прежняя. Узел,
  /// который без VPN не проверяется, пометки не требует: у него свой вердикт.
  bool get isEmpty =>
      byIndex.values.every((r) => r.kind == ProbeDetourKind.needsVpn);

  int get appliedCount =>
      byIndex.values.where((r) => r.kind == ProbeDetourKind.applied).length;

  int get unappliedCount =>
      byIndex.values.where((r) => r.kind == ProbeDetourKind.unapplied).length;

  /// Различные цели учтённых узлов, в порядке первого появления.
  List<String> get appliedLabels => [
        ...{
          for (final r in byIndex.values)
            if (r.kind == ProbeDetourKind.applied) r.targetLabel,
        },
      ];
}

/// Политика активна так же, как в боевой сборке (`server_list_build.dart`):
/// REPLACE применяет ссылку и при `useDetourServers=false`, прочие режимы — нет.
/// Политика узла — уже после `DetourPolicy.forNode`.
bool _linkActive(DetourPolicy p) =>
    p.overrideDetour.isNotEmpty &&
    (p.useDetourServers || p.replaceDetourChain);

/// План для источника [source]; [all] — все источники (как
/// `SubscriptionController.entries`), среди них ищется цель ссылки.
ProbeDetourPlan probeDetourPlanOf(ServerList source, List<ServerList> all) {
  final out = <int, ProbeDetourRoute>{};
  switch (source) {
    case FolderServers(:final members):
      if (source.detourPolicy.overrideDetour.isEmpty &&
          members.every((m) =>
              m.detour.isEmpty &&
              (m.node == null || !_hasHelper(m.node!, m.handshakeDetour)))) {
        break;
      }
      // Эффективная политика члена — та же, что у боевой сборки
      // (`FolderDetourPlan.policyFor`: личный detour, exempt, папочный
      // replace). Проба тестирует и выключенных членов, поэтому план
      // считается над папкой «как если бы все были включены»: индекс
      // плана = порядковый номер среди членов с узлом.
      final whole = source.copyWith(members: [
        for (final m in members) m.enabled ? m : m.copyWith(enabled: true),
      ]);
      final plan = FolderDetourPlan(whole);
      var k = 0;
      for (var i = 0; i < members.length; i++) {
        final node = members[i].node;
        if (node == null) continue;
        final policy = plan.policyFor(k++, source.detourPolicy);
        final r = _routeFor(node, policy, all, members[i].handshakeDetour);
        if (r.kind != ProbeDetourKind.none) out[i] = r;
      }
    default:
      final policy = source.detourPolicy;
      final helper =
          source is UserServer ? source.handshakeDetour : NodeLink.none;
      for (var i = 0; i < source.nodes.length; i++) {
        final r = _routeFor(source.nodes[i], policy, all, helper);
        if (r.kind != ProbeDetourKind.none) out[i] = r;
      }
  }
  return ProbeDetourPlan(out);
}

ProbeDetourRoute _routeFor(
  NodeSpec node,
  DetourPolicy sourcePolicy,
  List<ServerList> all,
  NodeLink helper,
) {
  final policy = sourcePolicy.forNode(node);
  if (_hasHelper(node, helper)) return _helperRouteFor(node, policy, all, helper);
  if (!_linkActive(policy)) return const ProbeDetourRoute.none();
  // Узел, который проба не тестирует (группа §336, Tailscale §435), пометки
  // не требует: вердикт у него свой.
  if (node.isGroup || node is TailscaleSpec) {
    return const ProbeDetourRoute.none();
  }
  final found = _findTarget(policy.overrideDetour, all);
  if (found == null) return const ProbeDetourRoute.unapplied();
  final (:target, :source, :index, :label) = found;
  if (identical(target, node)) return const ProbeDetourRoute.unapplied();
  if (target.isGroup || target is TailscaleSpec) {
    return const ProbeDetourRoute.unapplied();
  }
  // Цель, которой нет в туннеле, — боевая сборка уронит узлы (fail-closed),
  // проба через неё вводила бы в заблуждение.
  if (!_targetEnabled(source, target, index)) {
    return const ProbeDetourRoute.unapplied();
  }
  // Цель сама открывается через помощника — тот же второй уровень.
  if (_hasHelper(target, _helperOf(source, index))) {
    return const ProbeDetourRoute.unapplied();
  }
  // Прокси за прокси — один уровень (решение владельца 15.11.2026).
  final targetPolicy = _effectivePolicy(source, index).forNode(target);
  if (_linkActive(targetPolicy)) return const ProbeDetourRoute.unapplied();
  return ProbeDetourRoute.applied(
    target: target,
    replace: policy.replaceDetourChain,
    targetLabel: label,
    targetSkipChain: !targetPolicy.useDetourServers,
    targetTls: _tlsOf(source, index),
  );
}

/// Узел или звено его цепочки открывается через помощника.
bool _hasHelper(NodeSpec node, NodeLink helper) {
  if (takesHandshakeDetour(node) && helper.isNotEmpty) return true;
  for (NodeSpec? n = node; n != null; n = n.chained) {
    if (sourceHandshakeDetourOf(n) != null) return true;
  }
  return false;
}

/// Маршрут узла WARP с помощником: та же цель и те же пределы, что у detour,
/// но любой отказ — «не проверять», а не «напрямую».
ProbeDetourRoute _helperRouteFor(
  NodeSpec node,
  DetourPolicy policy,
  List<ServerList> all,
  NodeLink helper,
) {
  const no = ProbeDetourRoute.needsVpn();
  if (!takesHandshakeDetour(node) ||
      helper.isEmpty ||
      _linkActive(policy) ||
      (node.chained != null && policy.useDetourServers)) {
    return no;
  }
  final found = _findTarget(helper, all);
  if (found == null) return no;
  final (:target, :source, :index, :label) = found;
  if (identical(target, node) ||
      target.isGroup ||
      target is TailscaleSpec ||
      _hasHelper(target, _helperOf(source, index)) ||
      !_targetEnabled(source, target, index)) {
    return no;
  }
  final targetPolicy = _effectivePolicy(source, index).forNode(target);
  NodeSpec? via;
  if (_linkActive(targetPolicy)) {
    via = _helperVia(target, targetPolicy.overrideDetour, all);
    if (via == null || identical(via, node)) return no;
  }
  return ProbeDetourRoute.applied(
    target: target,
    targetVia: via,
    replace: !policy.useDetourServers,
    targetLabel: label,
    targetSkipChain: !targetPolicy.useDetourServers,
    targetTls: _tlsOf(source, index),
    handshake: true,
  );
}

/// Узел, через который идёт помощник [helper]: обычный включённый сервер без
/// своих переходов. Дальше проба не идёт — `null`.
NodeSpec? _helperVia(NodeSpec helper, NodeLink link, List<ServerList> all) {
  if (helper.chained != null) return null;
  final found = _findTarget(link, all);
  if (found == null) return null;
  final (:target, :source, :index, label: _) = found;
  if (identical(target, helper) ||
      target.isGroup ||
      target is TailscaleSpec ||
      target.chained != null ||
      _hasHelper(target, _helperOf(source, index)) ||
      !_targetEnabled(source, target, index) ||
      _linkActive(_effectivePolicy(source, index).forNode(target)) ||
      !_tlsOf(source, index).isEmpty) {
    return null;
  }
  return target;
}

NodeLink _helperOf(ServerList source, int index) => switch (source) {
      final UserServer u => u.handshakeDetour,
      final FolderServers f =>
        _memberAt(f, index)?.handshakeDetour ?? NodeLink.none,
      _ => NodeLink.none,
    };

/// Цель ссылки [link]: узел, его источник, индекс в `containerNodes`
/// источника (у папки — среди членов с узлом), тег для пометки. `null` —
/// ссылка не на конкретный узел или неоднозначна.
({NodeSpec target, ServerList source, int index, String label})? _findTarget(
  NodeLink link,
  List<ServerList> all,
) {
  if (link.isRoot) {
    // Корневая ссылка: финальный тег. Конкретный узел — только узел
    // одиночного сервера; иначе это Направление, служебный outbound,
    // цепочка — динамика.
    ({NodeSpec target, ServerList source, int index, String label})? hit;
    var count = 0;
    for (final l in all) {
      if (l is! UserServer) continue;
      for (var i = 0; i < l.nodes.length; i++) {
        final n = l.nodes[i];
        if (TagResolver.displayTag(l.tagPrefix, n.tag) != link.tag) continue;
        count++;
        hit = (target: n, source: l, index: i, label: link.tag);
      }
    }
    return count == 1 ? hit : null;
  }
  final container = all.where((l) => l.id == link.folderId).firstOrNull;
  if (container == null || container is UserServer) return null;
  final raw = containerRawTags(container);
  final nodes = _containerNodes(container);
  for (var i = 0; i < nodes.length; i++) {
    if (raw[nodes[i]] == link.tag) {
      return (
        target: nodes[i],
        source: container,
        index: i,
        label: TagResolver.displayTag(container.tagPrefix, link.tag),
      );
    }
  }
  return null;
}

/// Узлы контейнера в порядке, к которому привязан индекс цели: у папки —
/// члены с узлом (выключенные тоже), иначе `nodes`.
List<NodeSpec> _containerNodes(ServerList l) => switch (l) {
      FolderServers(:final members) => [
          for (final m in members)
            if (m.node != null) m.node!,
        ],
      _ => l.nodes,
    };

FolderMember? _memberAt(FolderServers f, int index) {
  var k = 0;
  for (final m in f.members) {
    if (m.node == null) continue;
    if (k++ == index) return m;
  }
  return null;
}

bool _targetEnabled(ServerList source, NodeSpec target, int index) {
  if (!source.enabled) return false;
  return switch (source) {
    SubscriptionServers(:final disabledHashes, :final nodes) =>
      !disabledHashes.containsKey(sourceDisableKeys(nodes)[target]),
    FolderServers f => _memberAt(f, index)?.enabled ?? false,
    _ => true,
  };
}

/// Эффективная политика узла-цели в его источнике (у члена папки —
/// `FolderDetourPlan.policyFor` по индексу среди включённых членов).
DetourPolicy _effectivePolicy(ServerList source, int index) {
  if (source is! FolderServers) return source.detourPolicy;
  // Индекс среди включённых членов (выровнен с `FolderServers.nodes`);
  // цель здесь всегда включена — её проверил `_targetEnabled`.
  var enabledIndex = -1;
  var seen = 0;
  var k = 0;
  for (final m in source.members) {
    if (m.node == null) continue;
    if (k == index) {
      enabledIndex = seen;
      break;
    }
    if (m.enabled) seen++;
    k++;
  }
  if (enabledIndex < 0) return source.detourPolicy;
  return FolderDetourPlan(source).policyFor(enabledIndex, source.detourPolicy);
}

TlsLayers _tlsOf(ServerList source, int index) => switch (source) {
      FolderServers f =>
        TlsLayers(node: _memberAt(f, index)?.tls ?? TlsPolicy.none, source: f.tls),
      UserServer(:final tls) => TlsLayers(node: tls),
      _ => TlsLayers(source: source.tls),
    };
