import '../../controllers/subscription_controller.dart';
import '../../models/config_node.dart';
import '../../models/core_reject_verdict.dart';
import '../../models/node_spec.dart';
import '../../models/node_warning.dart';
import '../../models/server_list.dart';
import '../node_hash.dart';
import '../subscription/network_nodes.dart' show arrivesOff;
import '../tag_resolver.dart';
import '../url_mask.dart' show publicLinkKeys;

/// Сервер из настроек и что с ним на деле: включён ли, попал ли в конфиг.
class AiServerFact {
  AiServerFact({
    required this.node,
    required this.source,
    required this.selfOn,
    this.verdict,
    this.offByDefault = false,
  });

  final NodeSpec node;
  final SubscriptionEntry source;
  ServerList get list => source.list;

  /// Включён сам; источник смотрят отдельно.
  final bool selfOn;

  /// Почему его выключило приложение; `null` — выключил человек.
  final StoredWarning? verdict;

  /// Выключенный узел подписки, который входит в сеть провайдера: такие
  /// приходят выключенными, включает человек.
  final bool offByDefault;

  bool get enabled => selfOn && list.enabled;
}

/// Подписка с открытого сайта (GitHub и другие из [publicLinkKeys]): её ссылка
/// видна, а сами серверы сервер чата берёт из файла. С ключом в параметрах
/// файл ему не открыть — это обычная подписка.
bool aiPublicSource(SubscriptionServers l) =>
    publicLinkKeys(l.url)?.isEmpty ?? false;

/// Ссылка длинного списка: открыта вся, кроме имени и пароля в адресе.
String aiOpenListUrl(String url) =>
    url.replaceFirst(RegExp(r'://[^/?#\s]*@'), '://***@');

/// Все серверы настроек, и выключенные члены папок тоже: [ServerList.nodes]
/// их не отдаёт. Порядок владельца, 25.12: отдельные серверы, папки,
/// автогруппы, подписки; внутри вида сначала включённые.
List<AiServerFact> aiServerFacts(SubscriptionController sub) {
  final all = [
    for (final e in sub.entries) ..._factsOf(e),
  ];
  int rank(AiServerFact f) => switch (f.list) {
        SubscriptionServers() => 3,
        _ when f.node is AutoSelectSpec => 2,
        FolderServers() => 1,
        UserServer() => 0,
      };
  return [
    for (var i = 0; i < 4; i++)
      for (final on in const [true, false])
        ...all.where((f) => f.enabled == on && rank(f) == i),
  ];
}

/// Подписки, чьи узлы ещё не прочитаны из кэша: после запуска и отката
/// читаются только включённые. Сколько в них серверов, говорит `lastNodeCount`.
List<(SubscriptionEntry, int)> aiNotLoaded(SubscriptionController sub) => [
      for (final e in sub.entries)
        if (e.list case final SubscriptionServers l
            when l.nodes.isEmpty && l.lastNodeCount > 0)
          (e, l.lastNodeCount),
    ];

/// Сколько всего серверов в настройках, прочитаны их узлы или нет.
int aiServerTotal(SubscriptionController sub) =>
    aiServerFacts(sub).length +
    aiNotLoaded(sub).fold(0, (n, x) => n + x.$2);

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
        final on = id == null || !list.disabledHashes.containsKey(id);
        yield AiServerFact(
            node: n,
            source: e,
            selfOn: on,
            offByDefault: !on && arrivesOff(n),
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
    // `null` — конфига ещё не собирали.
    final inConfig = _tags?.containsKey(tag);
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
        'off_reason': reason.isEmpty ? 'rejected by the core' : reason
      else if (f.offByDefault)
        'off_reason': 'off by default: it joins a private network run by the '
            "subscription's provider; on only when the user asks for it",
      'in_config': inConfig,
      if (f.enabled && inConfig == false && (stale || why.isNotEmpty))
        'not_in_config_because': [
          for (final w in why) w.renderEn(),
          // Включили или добавили после сборки: войдёт ли, покажет следующая.
          if (stale)
            'the settings are newer than the config: the next build decides',
        ],
    };
  }
}
