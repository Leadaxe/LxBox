part of '../home_controller.dart';

/// Выбор узла и группы на главном экране: pull-to-refresh групп, применение
/// выбранной группы, выбор члена selector-группы (§565) и смена узла (§605).
/// Вынесено `part`'ом из `home_controller.dart` (задача 740) — та же
/// библиотека и тот же `HomeController`, тела методов не менялись. Общие с
/// контроллером поля/хелперы объявлены абстрактно; реализацию даёт
/// `HomeController`.
mixin _NodeSelectionMixin on ChangeNotifier {
  // --- surface, предоставляемая HomeController ---
  HomeState get _state;
  CcChannel get _cc;
  void _emit(HomeState next);
  void _addDebug(DebugSource source, String message);
  void _applyGroups(List<CcGroup> ccGroups);
  Future<void> _pushNotificationLabels();
  bool get _isDisposed;

  /// §122/SPEC015 — ручной pull-to-refresh (свайп вниз на списке нод). Тянет
  /// свежий снапшот групп через unary `getGroups` (детерминированно, не
  /// пересоздавая screenClient как раньше). `null` (ядро не STARTED) → оставляем
  /// текущее; непустой → применяем. Закрывает остаточную гонку push'а.
  ///
  /// §795 — состав выбранного Направления перечитывается `getGroup` и
  /// дожидается: после reload по `_state.nodes` сразу планируется автопинг.
  Future<void> pullToRefresh() async {
    if (!_state.tunnelUp) {
      _applyGroups(_state.ccGroups);
      return;
    }
    _resetGroupMembers();
    final groups = await _cc.getGroups();
    if (!_state.tunnelUp) return;
    if (groups != null) {
      _applyGroups(groups);
    } else {
      _applyGroups(_state.ccGroups);
    }
    await applyGroup(_state.selectedGroup);
  }

  // ─────────── §795 — полный состав группы из getGroup ───────────
  // Ядро lx.51 (SPEC 168 §6.1) отдаёт в списке групп и кадрах подписки не
  // больше 10 узлов на группу и `itemsTotal`. Состав Направления (главный
  // список, массовый пинг, автопинг, список для автоматизации) берётся из
  // `getGroup(tag)`: один запрос, пока число узлов группы не изменилось.

  /// Тег группы → состав по последнему `getGroup` и число узлов по счёту ядра.
  final Map<String, ({int total, List<String> tags})> _groupMembers = {};
  final Map<String, Future<({int total, List<String> tags})?>> _membersInFlight =
      {};

  /// Поколение кэша: ответ, запрошенный до сброса, в кэш не пишется.
  int _membersGen = 0;

  /// Сбросить состав (новый старт туннеля, pull-to-refresh): прежний мог
  /// устареть.
  void _resetGroupMembers() {
    _groupMembers.clear();
    _membersInFlight.clear();
    _membersGen++;
  }

  Future<({int total, List<String> tags})?> _fetchMembers(String tag) {
    final gen = _membersGen;
    final pending = _membersInFlight[tag];
    if (pending != null) return pending;
    final f = () async {
      try {
        final g = await _cc.getGroup(tag);
        if (g == null || gen != _membersGen) return null;
        final m = (total: g.itemsTotal, tags: [for (final o in g.items) o.tag]);
        _groupMembers[tag] = m;
        return m;
      } finally {
        if (gen == _membersGen) _membersInFlight.remove(tag);
      }
    }();
    _membersInFlight[tag] = f;
    return f;
  }

  /// Состав группы [group] для списков: из самой группы, когда ядро отдало
  /// её целиком; иначе из `getGroup` (кэш, пока число узлов то же); если ядро
  /// не ответило — из работающего конфига. Обрезанный список не отдаётся.
  Future<List<String>> _membersOf(CcGroup group) async {
    final m = await _fetchMembers(group.tag) ?? _groupMembers[group.tag];
    return m?.tags ?? _configMembers(group.tag) ?? [for (final o in group.items) o.tag];
  }

  /// Состав без запроса к ядру: группа целиком или кэш с тем же числом узлов;
  /// `null` — нужен `getGroup`. Синхронно: применение кадра не откладывается.
  List<String>? _membersKnown(CcGroup group) {
    if (group.itemsComplete) return [for (final o in group.items) o.tag];
    final m = _groupMembers[group.tag];
    return m != null && m.total == group.itemsTotal ? m.tags : null;
  }

  /// Состав группы по работающему конфигу (`outbounds` её тела).
  List<String>? _configMembers(String tag) {
    final raw = _state.activeModel[tag]?.raw['outbounds'];
    if (raw is! List || raw.isEmpty) return null;
    return [for (final t in raw) '$t'];
  }

  Future<void> applyGroup(String? tag) async {
    if (tag == null) {
      _emit(
        _state.copyWith(
          nodes: <String>[],
          activeInGroup: null,
          highlightedNode: null,
        ),
      );
      return;
    }
    final first = _state.groupOf(tag);
    if (first == null) return;
    final known = _membersKnown(first);
    final nodes = known ?? await _membersOf(first);
    // за await могли закрыть контроллер, опустить туннель, сменить
    // Направление или прислать новый кадр (§219)
    if (known == null &&
        (_isDisposed ||
            !_state.tunnelUp ||
            _state.selectedGroup != tag ||
            _state.groupOf(tag) == null)) {
      return;
    }
    final group = _state.groupOf(tag) ?? first;
    final now = group.selected.isEmpty ? null : group.selected;
    _emit(
      _state.copyWith(
        nodes: nodes,
        activeInGroup: now,
        highlightedNode: now,
      ),
    );
    // §047 Шаг 2 — mirror в native-кеш: активная нода/группа (для condition-
    // плагина) + списки нод текущей группы и всех групп (для Spinner'а выбора
    // в edit-Activity setting-плагина). Покрывает авто-выбор URLTest.
    BoxVpnClient.I.setAutomationActiveState(
      node: _state.automationNodeOf(tag) ?? now,
      group: tag,
      nodes: nodes,
      groups: _state.groups,
    );
    // §123 — activeInGroup стал известен → обновить подтекст шторки.
    await _pushNotificationLabels();
  }

  /// §565 / задача 570 — наблюдатель выбора члена selector-группы (главный
  /// экран и экран узла): Home передаёт его в `SubscriptionController`,
  /// который запоминает выбор у своей группы (папки или подписки), чтобы он
  /// пережил перезапуск. Зовётся только после принятого ядром выбора.
  void Function(String group, String node)? onMemberSelected;

  /// §565 / задача 570 — выбрать члена [nodeTag] в selector-группе [group]
  /// вживую, не делая её выбранной группой главного экрана (экран узла).
  /// `false` — туннеля нет или ядро выбор отвергло.
  Future<bool> selectInGroup(String group, String nodeTag) async {
    if (group == _state.selectedGroup) {
      await switchNode(nodeTag);
      return _state.activeInGroup == nodeTag;
    }
    if (!_state.tunnelUp) return false;
    try {
      final ok = await _cc.selectOutbound(group, nodeTag);
      if (!ok) return false;
      final fresh = await _cc.getGroups();
      if (fresh != null) _applyGroups(fresh);
      _addDebug(DebugSource.app, 'Node selected in $group: $nodeTag');
      onMemberSelected?.call(group, nodeTag);
      return true;
    } catch (e) {
      _addDebug(DebugSource.app, 'Node switch error: $e');
      return false;
    }
  }

  /// §605 — `false` только когда ядро отвергло выбор (пойманная ошибка):
  /// automation-мост по нему шлёт `VPN_ERROR`. Ранний выход и уже активная
  /// нода — `true` (менять нечего, это не отказ).
  Future<bool> switchNode(String nodeTag) async {
    final group = _state.selectedGroup;
    if (group == null || !_state.tunnelUp) return true;
    final prevNode = _state.activeInGroup;
    // §290 — уже активна: не делать re-select и не рвать соединения группы
    // (ядро по галке Направления, §143 §9) на ровном месте. Общий путь UI + automation:
    // тап по подсвеченной ноде тоже не должен дёргать сеть. Ждущему Tasker'у
    // шлём лёгкое подтверждение (gated за State), иначе Wait Event уйдёт в
    // timeout — смены нет, поэтому НЕ ACTIVE_NODE_CHANGED.
    if (prevNode == nodeTag) {
      AutomationEventEmitter.I.emitNodeAlreadyActive(nodeTag, group);
      return true;
    }
    _emit(_state.copyWith(busy: true, highlightedNode: nodeTag));
    try {
      // §122 — выбор ноды через CommandClient `selectOutbound` (unary RPC),
      // не Clash PUT /proxies/<group>.
      final ok = await _cc.selectOutbound(group, nodeTag);
      if (!ok) throw const FormatException('selectOutbound rejected');
      // §143 §9 — обрыв соединений при смене узла делает ядро по галке
      // Направления (`interrupt_exist_connections`, SPEC 064); тумблер
      // приложения снят 01.11.2026.
      // §122/SPEC015 — после selectOutbound ТЯНЕМ свежий снапшот через
      // getGroups-pull, а не reloadProxies() поверх СТАРОГО `_state.ccGroups`
      // (там `selected` ещё прежний → горела старая нода до ручного свайпа).
      // Раньше выручал groups-push с новым `selected`, но он приходит не сразу/
      // не всегда — pull детерминирован. Оптимистично сразу подсветим выбранную
      // (highlightedNode уже = nodeTag), затем pull подтвердит `activeInGroup`.
      final fresh = await _cc.getGroups();
      if (fresh != null) {
        _applyGroups(fresh);
      } else {
        // ядро не отдало (редко) — пере-применим что есть + оптимистично выбор.
        _applyGroups(_state.ccGroups);
        _emit(_state.copyWith(activeInGroup: nodeTag));
      }
      _addDebug(DebugSource.app, 'Node selected: $nodeTag');
      onMemberSelected?.call(group, nodeTag);
      // §047 — outgoing state event (gated, default OFF). reason=user: явный
      // выбор ноды (через UI или automation SWITCH_NODE — оба идут сюда).
      AutomationEventEmitter.I
          .emitNodeChanged(prevNode, nodeTag, group, 'user');
      // §047 Шаг 2 — mirror в native-кеш для Locale condition-плагина. Выбран
      // Auto — сервер его автогруппы, если ядро его уже выбрало.
      BoxVpnClient.I.setAutomationActiveState(
          node: _state.automationNodeOf(group) ?? nodeTag, group: group);
      return true;
    } catch (e) {
      _emit(_state.copyWith(
          lastError: PrefixedMsg(ErrPrefix.switchFailed, formatUserError(e))));
      _addDebug(DebugSource.app, 'Node switch error: $e');
      return false;
    } finally {
      _emit(_state.copyWith(busy: false));
    }
  }
}
