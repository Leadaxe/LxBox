part of '../subscription_controller.dart';

/// Копия контроллера для пробы правки на [SettingsDraft]: те же источники и
/// разобранные узлы, но записи свои. Правка из API или AI-чата идёт через неё
/// обычными методами, окна её не видят.
extension SubscriptionDraftOps on SubscriptionController {
  SubscriptionController forkDraft() {
    final d = SubscriptionController()
      .._draftOf = _draftOf ?? [for (final e in _entries) e.list]
      .._entries = [for (final e in _entries) e._fork()]
      .._usageFirstOrigin = _usageFirstOrigin
      .._groupDefaultsPending = _groupDefaultsPending
      .._copyBuildFrom(this);
    d._rehydrated.complete();
    return d;
  }

  void _copyBuildFrom(SubscriptionController o) {
    _lastTagMap = o._lastTagMap;
    _lastGroupTagMap = o._lastGroupTagMap;
    _lastBuildWarningsByTag = o._lastBuildWarningsByTag;
    _lastSourceBuildCodes = o._lastSourceBuildCodes;
    _lastConfigBeforeMixins = o._lastConfigBeforeMixins;
    _lastGeneratedConfig = o._lastGeneratedConfig;
    _lastBuildQuiet = o._lastBuildQuiet;
    _lastFatalIssues = o._lastFatalIssues;
    _lastError = o._lastError;
    _directionsWithoutNodes = o._directionsWithoutNodes;
    _directionsWithoutNodesStamp = o._directionsWithoutNodesStamp;
    _droppedRuleTargets = o._droppedRuleTargets;
    _routeFinalMissing = o._routeFinalMissing;
    _droppedDnsDetours = o._droppedDnsDetours;
    _capturedTargets = o._capturedTargets;
    _ruleTargetsStamp = o._ruleTargetsStamp;
    _templateWarnings = o._templateWarnings;
    _templateWarningsStamp = o._templateWarningsStamp;
  }

  /// Источники те же, с которых снята копия [d].
  bool canAdoptDraft(SubscriptionController d) {
    final base = d._draftOf;
    if (base == null || stale || base.length != _entries.length) return false;
    for (var i = 0; i < base.length; i++) {
      if (!identical(_entries[i].list, base[i])) return false;
    }
    return true;
  }

  /// Конфиг, собранный на копии, дословно тот, что соберут настоящие
  /// настройки. Имена каталогов узлов Tailscale проба не знает.
  bool get draftConfigIsFinal =>
      !hasTailscaleNodes([for (final e in _entries) e.list]);

  /// Источники копии [d] становятся своими; записи, которые уже показывает
  /// экран, остаются теми же объектами. [withBuild] — и итоги её последней
  /// сборки. Без `await`: см. [SettingsDraft.commit].
  void adoptDraft(SubscriptionController d, {required bool withBuild}) {
    final own = {for (final e in _entries) e.id: e};
    _entries = [
      for (final e in d._entries) (own[e.id]?.._takeFrom(e)) ?? e,
    ];
    _usageFirstOrigin = d._usageFirstOrigin;
    if (withBuild) {
      _copyBuildFrom(d);
      _groupDefaultsPending = d._groupDefaultsPending;
      _buildRecordsGen++;
    }
    _scheduleNodeBudgetRebalance();
    notifyListeners();
  }

  /// Серверы, которые сейчас идут в конфиг, по адресу «источник и ключ».
  Set<CoreRejectNodeRef> get activeNodeRefs => {
        for (final e in _entries)
          if (e.enabled)
            for (final key in _activeNodeKeys(e.list))
              CoreRejectNodeRef(sourceId: e.id, nodeKey: key),
      };
}

Iterable<String> _activeNodeKeys(ServerList list) => switch (list) {
      SubscriptionServers() => sourceNodeIdentities(list.nodes)
          .values
          .where((k) => !list.disabledHashes.containsKey(k)),
      FolderServers() => () {
          final keys = folderMemberKeys(list);
          return [
            for (final m in list.members)
              if (m.enabled)
                if (m.node case final n?) keys[n] ?? m.nameHint,
          ];
        }(),
      UserServer() => [for (final n in list.nodes) n.tag],
    };
