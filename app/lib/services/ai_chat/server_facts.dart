import '../../controllers/subscription_controller.dart';
import '../../models/config_node.dart';
import '../../models/core_reject_verdict.dart';
import '../../models/node_spec.dart';
import '../../models/node_warning.dart';
import '../../models/server_list.dart';
import '../node_hash.dart';
import '../tag_resolver.dart';

/// Сервер из настроек и что с ним на деле: включён ли, попал ли в конфиг.
class AiServerFact {
  AiServerFact({
    required this.node,
    required this.source,
    required this.selfOn,
    this.verdict,
  });

  final NodeSpec node;
  final SubscriptionEntry source;
  ServerList get list => source.list;

  /// Включён сам; источник смотрят отдельно.
  final bool selfOn;

  /// Почему его выключило приложение; `null` — выключил человек.
  final StoredWarning? verdict;

  bool get enabled => selfOn && list.enabled;
  bool get own => list is! SubscriptionServers;
}

/// Все серверы настроек, и выключенные члены папок тоже: [ServerList.nodes]
/// их не отдаёт. Порядок: включённые, потом выключенные; в каждой части
/// сначала добавленные самим человеком, потом подписки.
List<AiServerFact> aiServerFacts(SubscriptionController sub) {
  final all = [
    for (final e in sub.entries) ..._factsOf(e),
  ];
  return [
    for (final on in const [true, false])
      for (final own in const [true, false])
        ...all.where((f) => f.enabled == on && f.own == own),
  ];
}

Iterable<AiServerFact> _factsOf(SubscriptionEntry e) sync* {
  final list = e.list;
  StoredWarning? verdict(Iterable<StoredWarning>? w) =>
      w?.where((x) => x.isCoreRejected).firstOrNull;
  switch (list) {
    case UserServer():
      for (final n in list.nodes) {
        yield AiServerFact(
            node: n, source: e, selfOn: true, verdict: verdict(list.warnings));
      }
    case FolderServers():
      for (final m in list.members) {
        if (m.node case final n?) {
          yield AiServerFact(
              node: n,
              source: e,
              selfOn: m.enabled,
              verdict: verdict(m.warnings));
        }
      }
    case SubscriptionServers():
      final ids = sourceDisableKeys(list.nodes);
      for (final n in list.nodes) {
        final id = ids[n];
        yield AiServerFact(
            node: n,
            source: e,
            selfOn: id == null || !list.disabledHashes.containsKey(id),
            verdict: verdict(list.nodeWarnings[id]));
      }
  }
}

/// Что из настроек вошло в собранный конфиг.
class AiBuiltConfig {
  AiBuiltConfig(SubscriptionController sub, ParsedConfig? config)
      : stale = sub.configDirty,
        _warnings = sub.lastBuildWarningsByTag,
        _tags = config == null || config.byTag.isEmpty
            ? null // конфига ещё не собирали
            : config.byTag {
    // Звено цепочки ведёт к тому же узлу: его собственный тег — последним.
    for (final e in sub.lastEmittedTagMap.entries) {
      _tagOf[e.value] = e.key;
    }
    for (final e in sub.lastEmittedGroupMap.entries) {
      _tagOf[e.value] = e.key;
    }
  }

  /// Настройки новее конфига.
  final bool stale;
  final Map<String, ConfigNode>? _tags;
  final Map<String, List<NodeWarning>> _warnings;
  final _tagOf = Map<NodeSpec, String>.identity();

  /// Поля состояния одного сервера.
  Map<String, Object?> stateOf(AiServerFact f) {
    final built = _tagOf[f.node];
    final tag = built ?? TagResolver.displayTag(f.list.tagPrefix, f.node.tag);
    final present = _tags?.containsKey(tag);
    // Нет в конфиге, а настройки уже новее: войдёт ли, покажет сборка.
    final inConfig =
        present == false && f.enabled && stale ? null : present;
    final reason = f.verdict?.reason ?? '';
    final noted = _warnings[tag] ?? const [];
    final why = noted.isEmpty ? f.node.warnings : noted;
    return {
      'enabled': f.enabled,
      if (!f.enabled)
        'off_by': f.list is UserServer || f.list.enabled
            ? 'server'
            : f.selfOn
                ? 'source'
                : 'both',
      if (!f.enabled && f.verdict != null)
        'off_reason': reason.isEmpty ? 'rejected by the core' : reason,
      'in_config': inConfig,
      if (f.enabled && inConfig == false && why.isNotEmpty)
        'not_in_config_because': [for (final w in why) w.renderEn()],
    };
  }
}
