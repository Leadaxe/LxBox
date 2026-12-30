/// Узлы, которые делают устройство участником чужой сети (Tailscale,
/// OpenConnect): новый такой узел подписка приносит выключенным, включает его
/// человек (контракт 1.1.298–1.1.300, признак `off_in_subscription`). Сервер,
/// который дозванивается через такое звено, приходит выключенным тоже.
///
/// Выключение — обычная отметка `SubscriptionServers.disabledHashes`. Память
/// `SubscriptionServers.networkNodes` держит имена таких узлов, о которых
/// решение уже есть: они были до этой версии либо приехали выключенными.
/// Дальше отметку ставят и снимают человек и правила импорта.
library;

import '../../models/node_spec.dart';
import '../../models/node_warning.dart';
import '../../models/server_list.dart';
import '../contract/registry.dart';
import '../node_hash.dart';

/// Код предупреждения такого узла, пока он выключен. Производный: в записи не
/// хранится, с включением узла пропадает.
const String kOffByDefaultCode = 'off_by_default';

/// Реестр не загружен — решает этот список, а не «таких узлов нет».
const _kWithoutRegistry = {'tailscale', 'openconnect'};

bool _joinsNetwork(NodeSpec node) {
  // Правило импорта могло сменить тип в самом теле.
  final type = '${node.patchedJson?['type'] ?? node.protocol}';
  final reg = ContractRegistry.I;
  return reg.isLoaded
      ? reg.schemaFor(type)?.offInSubscription ?? false
      : _kWithoutRegistry.contains(type);
}

/// Узел приходит из подписки выключенным: он сам такого вида или звено на его
/// пути дозвона.
bool arrivesOff(NodeSpec node) {
  for (NodeSpec? hop = node; hop != null; hop = hop.chained) {
    if (!hop.isGroup && _joinsNetwork(hop)) return true;
  }
  return false;
}

/// Выключить в [disabled] новые узлы такого вида из [nodes] и обновить память
/// [known].
///
/// [known] `null` — запись прежней версии: имеющимися считаются узлы
/// [previous]. [keepOn] — имена, которые включило правило импорта.
///
/// Узел другого вида под тем же именем память стирает: вернётся прежний вид —
/// он снова новый. Менять нечего — возвращаются те же карты.
({Map<String, DateTime> disabled, Map<String, DateTime> known})
    admitNetworkNodes({
  required List<NodeSpec> nodes,
  required Map<String, DateTime> disabled,
  required Map<String, DateTime>? known,
  required DateTime now,
  List<NodeSpec> previous = const [],
  Set<String> keepOn = const {},
}) {
  final before = known ??
      (previous.any(arrivesOff)
          ? {
              for (final e in sourceDisableKeys(previous).entries)
                if (arrivesOff(e.key)) e.value: now,
            }
          : const <String, DateTime>{});
  if (before.isEmpty && !nodes.any(arrivesOff)) {
    return (disabled: disabled, known: before);
  }
  final nextKnown = Map<String, DateTime>.from(before);
  final nextDisabled = Map<String, DateTime>.from(disabled);
  var changed = false;
  for (final MapEntry(key: node, value: id) in sourceDisableKeys(nodes).entries) {
    if (!arrivesOff(node)) {
      changed = nextKnown.remove(id) != null || changed;
      continue;
    }
    if (nextKnown.containsKey(id)) continue;
    nextKnown[id] = now;
    changed = true;
    if (!keepOn.contains(id)) nextDisabled[id] = now;
  }
  return changed
      ? (disabled: nextDisabled, known: nextKnown)
      : (disabled: disabled, known: before);
}

/// Узлы подписки [list], у которых стоит код [kOffByDefaultCode].
Set<NodeSpec> offByDefaultNodes(SubscriptionServers list) {
  final out = Set<NodeSpec>.identity();
  if (list.disabledHashes.isEmpty) return out;
  for (final MapEntry(key: node, value: id)
      in sourceDisableKeys(list.nodes).entries) {
    if (list.disabledHashes.containsKey(id) && arrivesOff(node)) out.add(node);
  }
  return out;
}

/// Почему выключен узел [node] с именем [id]: код предупреждения или
/// `switched_off` — человек либо правило импорта (кто из них, запись не
/// помнит).
String nodeOffReason(SubscriptionServers list, NodeSpec node, String id) {
  final verdicts = list.nodeWarnings[id] ?? const [];
  if (verdicts.any((w) => w.isCoreRejected)) return 'core_rejected';
  return arrivesOff(node) ? kOffByDefaultCode : 'switched_off';
}

const NodeWarning offByDefaultWarning =
    RegistryWarning(code: kOffByDefaultCode);
