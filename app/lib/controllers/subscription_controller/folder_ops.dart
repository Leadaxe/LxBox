part of '../subscription_controller.dart';

/// Операции над папками и их членами (§234 и далее), генератор WARP-узлов
/// (§284) и включение узлов подписки по одному. Вынесено `part`'ом из
/// `subscription_controller.dart` (задача 740) — та же библиотека и тот же
/// `SubscriptionController`, тела методов не менялись. Форма — миксин, а не
/// extension: контроллер подклассят в тестах, публичные методы должны
/// диспатчиться виртуально. Общие с контроллером поля/хелперы объявлены
/// абстрактно; реализацию даёт `SubscriptionController`. Публичные статики
/// доступны как `SubscriptionController.x` через однострочные делегаты в классе.
mixin _FolderOpsMixin on ChangeNotifier {
  // --- surface, предоставляемая SubscriptionController ---
  List<SubscriptionEntry> get _entries;
  set _busy(bool value);
  List<RemovedLink> get _lastRemovedLinks;
  set _lastRemovedLinks(List<RemovedLink> value);
  http.Client? get httpClientForTesting;
  List<ServerList> _lists();
  Future<void> _persist();
  Future<void> _persistAccount(Future<void> Function() write);
  void _warnAccountDropped(String kind);
  Map<String, AutoSelectSpec> get lastEmittedGroupMap;
  String? storedGroupMember(String groupTag);
  Future<NodeLinkChange?> _relink(
    List<ServerList> before, {
    Map<NodeSpec, NodeSpec> renamed = const {},
    Set<String> goneContainers = const {},
    NodeLinkSubject? subject,
  });

  Future<UiMsg?> updateConnectionAt(int index, List<String> connections,
      {String? nameHint, SourceDialect? dialect});
  Future<List<String>> serverTargetTagsAt(int index, {Set<int>? members});
  Future<List<String>> replaceTagsAt(int index);
  Future<void> _dropReplaceIncludes(List<String> names);
  Future<void> _checkReplacement(List<String> targets, String to);
  Future<void> _retargetDeleted(List<String> targets, String to);

  // ──────────────── Имя своего сервера одно на всех (NODE_LINK §3) ────────

  /// Занятые имена. [except] — узлы, которые имени не занимают.
  /// [subscriptions] — для автоматического выбора имени: заняты ещё и
  /// итоговые теги узлов подписок (контракт 1.1.246), посчитанные по
  /// [subscriptionsOf] (по умолчанию — текущие источники).
  Future<ServerNames> _serverNames({
    bool Function(ServerList list, NodeSpec node)? except,
    bool subscriptions = false,
    List<ServerList>? subscriptionsOf,
  }) async => (await _serverNamesNow(
    subscriptions: subscriptions,
    subscriptionsOf: subscriptionsOf,
  ))(except);

  /// Занятые имена для Find & replace папки: предпросмотр пересчитывается на
  /// каждую правку правила, корневые имена читаются один раз.
  Future<ServerNamesWithout> folderEditNames() async {
    final names = await _serverNamesNow();
    return (edited) => names((_, n) => edited.contains(n));
  }

  Future<ServerNames Function(bool Function(ServerList, NodeSpec)? except)>
  _serverNamesNow({
    bool subscriptions = false,
    List<ServerList>? subscriptionsOf,
  }) async {
    final directions = await SettingsStorage.getDirections();
    final groups = await SettingsStorage.getLinkGroups();
    final tags = [
      for (final c in await SettingsStorage.getChains()) c.tag,
      for (final g in groups) g.tag,
    ];
    return (except) {
      final lists = _lists();
      final names = ServerNames.of(
        lists,
        rootNames: ServerNames.rootNamesOf(
          directions: directions,
          tags: tags,
          lists: lists,
        ),
        except: except,
      );
      if (!subscriptions) return names;
      return names.withSubscriptionTags(
        subscriptionFinalTags(
          subscriptionsOf ?? lists,
          directions: directions,
          linkGroupTags: [
            for (final g in groups)
              if (g.enabled) g.tag,
          ],
        ),
      );
    };
  }

  /// Отказ сохранить узел [node] в контейнере [at]: его имя уже носит другой.
  Future<ServerNameTaken?> _nameTaken(ServerList at, NodeSpec node,
      {required bool Function(ServerList list, NodeSpec node) except}) async {
    final names = await _serverNames(except: except);
    final holder = names.holder(at, node.tag);
    return holder == null
        ? null
        : ServerNameTaken(holder,
            suggested: names.suggest(at, node.tag),
            holderOf: (raw) => names.holder(at, raw));
  }

  /// Серверы, которых на их месте в [before] не было (добавлены, перенесены,
  /// правлены пачкой), получают свободные имена: `X #2`, `X #3`…. Здешние держат
  /// своё. Ссылки внутри добавленного идут за именем; на прежних местах их
  /// переводит `_relink` по возвращённой карте «узел → переименованный».
  Future<Map<NodeSpec, NodeSpec>> _freeNewNames(List<ServerList> before) async {
    final was = <String, Set<NodeSpec>>{
      for (final l in before)
        if (l is! SubscriptionServers)
          l.id: Set.identity()..addAll(containerNodes(l)),
    };
    bool isNew(ServerList l, NodeSpec n) =>
        !n.isGroup && !(was[l.id]?.contains(n) ?? false);
    final renamed = Map<NodeSpec, NodeSpec>.identity();
    if (!_lists().any((l) =>
        l is! SubscriptionServers && containerNodes(l).any((n) => isNew(l, n)))) {
      return renamed;
    }
    // Узлы подписок — по состоянию до операции: новые не сдвигают их теги.
    final names = await _serverNames(
      except: isNew,
      subscriptions: true,
      subscriptionsOf: before,
    );
    // Имена самих новых: суффикс не должен попасть в чужое.
    final wanted = {
      for (final l in _lists())
        if (l is! SubscriptionServers)
          for (final n in containerNodes(l))
            if (isNew(l, n)) containerFinalForm(l, n.tag),
    };
    for (final e in _entries) {
      final l = e.list;
      switch (l) {
        case SubscriptionServers():
          break;
        case UserServer():
          final tags = <int, String>{};
          for (final (i, n) in l.nodes.indexed) {
            if (n.tag.isEmpty || !isNew(l, n)) continue;
            final name = names.claim(l, n.tag, avoid: wanted);
            if (name != n.tag) tags[i] = name;
          }
          if (tags.isEmpty) break;
          final next = _renamedServer(l, tags);
          if (next.nodes.length == l.nodes.length) {
            for (final (i, n) in l.nodes.indexed) {
              if (!identical(n, next.nodes[i])) renamed[n] = next.nodes[i];
            }
          }
          e._replaceList(next);
        case FolderServers():
          final members = [...l.members];
          final moves = <NodeLink, NodeLink>{};
          for (final (i, m) in l.members.indexed) {
            final n = m.node;
            if (n == null || n.tag.isEmpty || !isNew(l, n)) continue;
            final name = names.claim(l, n.tag, avoid: wanted);
            if (name == n.tag) continue;
            final next = m.copyWith(nameHint: name);
            if (next.node == null) continue;
            members[i] = next;
            renamed[n] = next.node!;
            moves.putIfAbsent(NodeLink(folderId: l.id, tag: n.tag),
                () => NodeLink(folderId: l.id, tag: name));
          }
          if (moves.isEmpty) break;
          // Тёзка среди новых, оставшийся при своём имени, держит и ссылки.
          for (final (i, m) in members.indexed) {
            if (m.node case final n? when isNew(l, l.members[i].node!)) {
              moves.remove(NodeLink(folderId: l.id, tag: n.tag));
            }
          }
          NodeLink follow(NodeLink link) => moves[link] ?? link;
          for (final (i, m) in members.indexed) {
            final source = l.members[i].node;
            if (source == null || (was[l.id]?.contains(source) ?? false)) {
              continue;
            }
            members[i] = _followLinks(m, follow);
          }
          e._replaceList(l.copyWith(
            members: members,
            detourPolicy: was.containsKey(l.id)
                ? null
                : l.detourPolicy.copyWith(
                    overrideDetour: follow(l.detourPolicy.overrideDetour)),
          ));
      }
    }
    return renamed;
  }

  /// Папка [entry] после смены префикса (NODE_LINK §3, контракт 1.1.236):
  /// сервер, чьё финальное имя занято вне её ([names]), получает свободное,
  /// остальные своих имён не меняют. Ссылки переводит `_relink` по
  /// возвращённой карте «узел → переименованный».
  Map<NodeSpec, NodeSpec> _freePrefixedNames(
      SubscriptionEntry entry, FolderServers folder, ServerNames names) {
    final renamed = Map<NodeSpec, NodeSpec>.identity();
    // Имена самой папки: суффикс не должен попасть в соседа.
    final own = {
      for (final n in containerNodes(folder)) containerFinalForm(folder, n.tag),
    };
    final members = [...folder.members];
    for (final (i, m) in folder.members.indexed) {
      final n = m.node;
      if (n == null || n.isGroup || n.tag.isEmpty) continue;
      // Узлы подписок повода менять имя не дают, но новое имя их итоговых
      // тегов не берёт (контракт 1.1.246).
      if (names.withoutSubscriptions.holder(folder, n.tag) == null) continue;
      final next =
          m.copyWith(nameHint: names.claim(folder, n.tag, avoid: own));
      if (next.node == null) continue;
      members[i] = next;
      renamed[n] = next.node!;
    }
    if (renamed.isNotEmpty) {
      entry._replaceList(folder.copyWith(members: members));
    }
    return renamed;
  }

  /// Карта [renamed] «прежний узел → новый», продолженная до узлов, которым
  /// [_freeNewNames] дал имя.
  static Map<NodeSpec, NodeSpec> _throughFreed(
          Map<NodeSpec, NodeSpec> renamed, Map<NodeSpec, NodeSpec> freed) =>
      Map.identity()
        ..addAll(freed)
        ..addAll({
          for (final e in renamed.entries) e.key: freed[e.value] ?? e.value,
        });

  /// [_freeNewNames] и запись: добавление, где ссылок на новое ещё нет.
  Future<void> _persistAdded(List<ServerList> before) async {
    await _freeNewNames(before);
    await _persist();
  }

  /// [m] со ссылками, переведёнными [follow]; у группы — явный состав.
  static FolderMember _followLinks(
      FolderMember m, NodeLink Function(NodeLink link) follow) {
    final g = m.node;
    if (g is! AutoSelectSpec) {
      return m.copyWith(
          detour: follow(m.detour),
          handshakeDetour: follow(m.handshakeDetour));
    }
    final membership = g.membership;
    if (membership is! ExplicitMembers) return m;
    return FolderMember.auto(
      g.copyWith(
          membership:
              ExplicitMembers([for (final l in membership.members) follow(l)])),
      enabled: m.enabled,
      warnings: m.warnings,
    );
  }

  /// Сервер [u] с новыми именами узлов [tags] (место → имя). Первый узел носит
  /// имя записи, текст источника не меняется. Имена прочих живут в тексте:
  /// строка ссылки или запись JSON-документа. Текст, из которого новые имена не
  /// читаются (`vpn://` с несколькими узлами), остаётся прежним.
  static UserServer _renamedServer(UserServer u, Map<int, String> tags) {
    final record = tags[0] ?? u.nodes.first.tag;
    List<NodeSpec>? read(String raw) {
      final nodes = SubscriptionController._ownNodesOf(raw);
      if (nodes.length != u.nodes.length) return null;
      nodes.first.applyRecordName(record);
      return nodes;
    }

    if (tags.keys.any((i) => i > 0)) {
      final raw = _withNodeNames(u, tags);
      final nodes = read(raw);
      if (nodes != null &&
          tags.entries.every((t) => nodes[t.key].tag == t.value)) {
        return u.copyWith(rawBody: raw, nodes: nodes);
      }
    }
    if (tags[0] == null) return u;
    // Текст, который читается иначе, остаётся при своём имени.
    final nodes = read(u.rawBody);
    return nodes == null ? u : u.copyWith(nodes: nodes);
  }

  /// Текст записи [u] с именами [tags] у узлов после первого.
  static String _withNodeNames(UserServer u, Map<int, String> tags) {
    if (u.dialect.isJson) {
      try {
        final doc = jsonDecode(jsonSourceText(u.rawBody));
        if (doc is! Map<String, dynamic>) return u.rawBody;
        for (final t in tags.entries) {
          if (t.key == 0) continue;
          renameNodeInDocument(doc, u.dialect, t.value,
              oldTag: u.nodes[t.key].tag);
        }
        return const JsonEncoder.withIndent('  ').convert(doc);
      } catch (_) {
        return u.rawBody;
      }
    }
    final lines = u.rawBody.split('\n');
    var at = 0;
    for (final (i, n) in u.nodes.indexed) {
      final source = n.rawSource.trim();
      final line = lines.indexWhere((l) => l.trim() == source, at);
      if (line < 0) continue;
      if (i > 0 && tags[i] != null) {
        lines[line] = rawWithName(lines[line], tags[i]!);
      }
      at = line + 1;
    }
    return lines.join('\n');
  }

  // ──────────────────────── §234 — Server folders ────────────────────────

  /// §456 — имя члена папки, хранимое полем записи: имя узла у любого вида
  /// источника (у группы — пусто, её запись пишется отдельно).
  static String memberNameHintFor(NodeSpec n) => n.isGroup ? '' : n.tag;

  /// 791 — текст члена папки из узла [n]. Запись узла не ссылается на
  /// соседей по документу — `rawSource` байт в байт. Ссылается (Xray
  /// `streamSettings.sockopt.dialerProxy`, sing-box `detour`) — маленький
  /// документ того же диалекта: владелец первым, за ним записи, через
  /// которые он звонит, по цепочке, каждая как есть в источнике. Иначе член
  /// при перечитывании не находит цель и узел снимается
  /// (`dialer_proxy_unusable`). Источник — `sourceExtended` узла, иначе
  /// [document] (тело корневого сервера при переносе). Документа нет, цель
  /// не найдена, цель — группа sing-box — `rawSource`, как прежде.
  static String memberRawFor(NodeSpec n, {String? document}) {
    final raw = n.rawSource;
    if (n.isGroup) return raw;
    try {
      return _memberDocument(raw, n.sourceExtended ?? document) ?? raw;
    } catch (_) {
      return raw;
    }
  }

  /// §439 — члены-группы разобранного входа (sing-box-конфиг с
  /// `urltest`/`selector`) → члены `kind: auto` папки [folderId]. [added]
  /// выровнен с [nodes] 1:1. Ссылка группы на сырой тег члена входа
  /// (`sourceNodeRawTags`) становится парой `{id папки, тег узла члена}`;
  /// член, не ставший узлом папки, из состава уходит.
  static List<FolderMember> _bindAutoMembers(
    List<FolderMember> added,
    List<NodeSpec> nodes,
    String folderId,
  ) {
    if (nodes.length != added.length || !nodes.any((n) => n.isGroup)) {
      return added;
    }
    final rawTags = sourceNodeRawTags(nodes);
    final memberTag = <String, String>{};
    for (var i = 0; i < nodes.length; i++) {
      final raw = rawTags[nodes[i]];
      final tag = added[i].node?.tag ?? '';
      if (!nodes[i].isGroup && raw != null && tag.isNotEmpty) {
        memberTag[raw] = tag;
      }
    }
    return [
      for (var i = 0; i < added.length; i++)
        switch (nodes[i]) {
          final AutoSelectSpec g => FolderMember.auto(
              g.copyWith(
                membership: switch (g.membership) {
                  ExplicitMembers(:final members) => ExplicitMembers([
                      for (final l in members)
                        if (memberTag[l.tag] case final t?)
                          NodeLink(folderId: folderId, tag: t),
                    ]),
                  final RuleMembers m => m,
                },
              ),
              enabled: added[i].enabled,
            ),
          _ => added[i],
        },
    ];
  }

  /// §439 — член-группа, перенесённая в папку [toId]: её явный состав
  /// адресовал узлы папки [fromId], а группа не выходит за свой контейнер.
  /// Пары переезжают на новую папку с теми же тегами — как до §439 ключи
  /// состава искались среди членов папки, куда группа легла.
  static FolderMember _rehomeAutoMember(
      FolderMember m, String fromId, String toId) {
    final g = m.node;
    if (g is! AutoSelectSpec) return m;
    final membership = g.membership;
    if (membership is! ExplicitMembers) return m;
    return FolderMember.auto(
      g.copyWith(
        membership: ExplicitMembers([
          for (final l in membership.members)
            l.isRoot || l.folderId == fromId
                ? NodeLink(folderId: toId, tag: l.tag)
                : l,
        ]),
      ),
      enabled: m.enabled,
    );
  }

  /// Есть ли у raw собственное имя (URI-фрагмент `#name` / JSON `tag`).
  static bool _rawHasOwnName(String raw) {
    final t = raw.trim();
    if (t.startsWith('{')) return t.contains('"tag"');
    return !t.contains('\n') && t.contains('://') && t.contains('#');
  }

  /// Проставить имя в raw-фрагмент: URI → `#fragment`, JSON → `tag`.
  /// Многострочные формы (INI) остаются как есть — caller передаёт `toUri()`.
  /// §455 — публичный: экран узла ставит тег ссылке при Save вкладки Source.
  static String rawWithName(String raw, String name) {
    final t = raw.trim();
    if (t.startsWith('{')) {
      try {
        final m = jsonDecode(t);
        if (m is Map<String, dynamic>) {
          m['tag'] = name;
          return jsonEncode(m);
        }
      } catch (_) {}
      return raw;
    }
    if (t.contains('\n') || !t.contains('://')) return raw;
    final hash = t.indexOf('#');
    final base = hash >= 0 ? t.substring(0, hash) : t;
    return '$base#${Uri.encodeComponent(name)}';
  }

  /// Одиночный сервер из [member] (для ungroup / delete-с-выносом).
  /// §237 — личный detour члена переезжает в overrideDetour одиночного.
  static UserServer _memberToUserServer(FolderMember m) => UserServer(
        id: newUuidV4(),
        name: '',
        enabled: m.enabled,
        tagPrefix: '',
        detourPolicy: m.detour.isEmpty
            ? DetourPolicy.defaults
            : DetourPolicy.defaults.copyWith(overrideDetour: m.detour),
        // Узел тот же объект: реестр ссылок узнаёт в нём бывшего члена.
        origin: UserSource.manual,
        rawBody: m.raw,
        dialect: m.dialect, // §722 — вид едет с текстом
        // §578/§656 — поля записи едут с узлом.
        skipTailscalePresets: m.skipTailscalePresets,
        allowLocal: m.allowLocal,
        allowLan: m.allowLan,
        allowGateway: m.allowGateway,
        ownRoutes: m.ownRoutes,
        directViaDetour: m.directViaDetour,
        disableTaildropCommands: m.disableTaildropCommands, // §707 итер. 9
        disableTaildropAutosave: m.disableTaildropAutosave,
        stateDirId: m.stateDirId, // §707 1.1.160 — тот же узел, имя то же
        handshakeDetour: m.handshakeDetour,
        warpProfile: m.warpProfile,
        tls: m.tls, // §636 — узловая политика едет с узлом
        nodes: [if (m.node != null) m.node!],
      );

  /// Создать пустую папку.
  Future<void> addFolder(String name) async {
    _entries.add(SubscriptionEntry(
      list: FolderServers(
        id: newUuidV4(),
        name: name,
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
      ),
      nodeCount: 0,
    ));
    await _persist();
    notifyListeners();
    AppLog.I.info('Folder created: $name');
  }

  /// §284 — имя папки-генератора WARP-узлов. Повторный GENERATE её пересоздаёт.
  static const kScanFolderName = 'WARP GENERATOR';

  /// §284 — заметка о последней генерации (напр. почему пропал MASQUE).
  /// Показывается снеком в визарде. null = без замечаний.
  String? lastScanNote;

  /// §284 — WARP GENERATOR: собирает [seedCount] случайных узлов (Монте-Карло по
  /// {IP × port × protocol{AWG,h3,h2} × SNI × приманка}) поверх ОДНОЙ
  /// регистрации, кладёт в (пере)созданную папку «WARP GENERATOR». Пробы НЕ
  /// гоняет и мёртвые НЕ удаляет — пользователь сам тестирует штатной кнопкой
  /// Test в папке. Возвращает индекс папки в [entries] (для навигации) или null.
  ///
  /// [rng]/[client] инъектируются для тестов.
  Future<int?> generateWarp({
    int seedCount = 100,
    Random? rng,
    WarpClient? client,
    // §305 — override пула из JSON-окна эксперимента. null → bundled asset.
    ScanPool? poolOverride,
  }) async {
    lastScanNote = null;
    final pool = poolOverride ?? (await WarpEndpointPicker.load()).scan;
    if (pool == null) return null;

    // Аккаунты: кеш → или регистрация один раз (обоих типов — для смешанного
    //   посева). Кешированный аккаунт (ручной MASQUE §130) переиспользуем без
    //   реги. Регистрация может частично не удаться — используем что есть.
    final warp = client ?? WarpClient();
    ScanNodeBuilder builder;
    try {
      final now = DateTime.now().toUtc().toIso8601String();
      var warpAcc = await SettingsStorage.getWarpAccount();
      warpAcc ??= await _tryRegisterWarp(warp, now);
      var masqueAcc = await SettingsStorage.getMasqueAccount();
      masqueAcc ??= await _tryRegisterMasque(warp, now);
      if (warpAcc == null && masqueAcc == null) return null;
      // §313 — keepalive для WG/AWG-узлов берётся из того же пула, что CIDR/
      // порты/SNI (правится JSON-окном эксперимента без пересборки).
      builder = ScanNodeBuilder(
        warp: warpAcc,
        masque: masqueAcc,
        wgKeepalive: pool.wgKeepalive,
      );
    } finally {
      if (client == null) warp.close();
    }

    // Посев → URI-узлы (пропускаем протоколы без аккаунта) → папка.
    // §305 — v6-кандидаты только если у сети устройства есть IPv6 (иначе
    // мёртвы); галка Enable IPv6 — об адресе туннеля, не о сети.
    final allowV6 = await DeviceIpv6.available();
    final gen = CandidateGenerator(pool, rng: rng, allowV6: allowV6);
    final seedUris = _candidatesToUris(gen.seed(seedCount), builder);
    if (seedUris.isEmpty) return null;
    return _recreateScanFolder(seedUris);
  }

  /// WARP quick start — folder of the kept nodes (view: auto-select).
  static const kQuickStartFolderName = 'WARP';

  /// Срок Test папки с серверами через шлюз NAT64. WireGuard повторяет
  /// потерянное рукопожатие через 5 с, а обычный срок Test — те же 5 с: живой
  /// сервер показывал err.
  static const kQuickStartTestTimeoutMs = 12000;

  /// Имя авто-узла этой папки: «WARP auto».
  static const kQuickStartAutoSuffix = 'auto';

  /// WARP quick start — caches a fresh registration (P20) under the scene
  /// guard. Throws [StaleSceneOwnerError] when the controller is stale.
  Future<void> saveQuickStartWarpAccount(WarpAccount acc) =>
      _persistAccount(() => SettingsStorage.setWarpAccount(acc));
  Future<void> saveQuickStartMasqueAccount(MasqueAccount acc) =>
      _persistAccount(() => SettingsStorage.setMasqueAccount(acc));

  /// WARP quick start — adds the kept nodes in one write. Each node gets
  /// [baseTag] or ` 2`, ` 3`… when the tag is taken anywhere in the server
  /// list; [uriFor] renders the node with that tag. Target folder: the one with
  /// [folderId] (an earlier add of the same run, `Try again`), else a NEW
  /// folder [kQuickStartFolderName] with the auto-select view — ` 2`, ` 3`…
  /// when the name is taken by a folder, a group name or a node tag. Existing
  /// folders, the user's `WARP` included, are never touched.
  Future<({String folderId, String folderName, List<String?> tags})>
      addWarpQuickStartNodes(
    List<WarpQuickNode> nodes, {
    String? folderId,
  }) async {
    // Disabled folder members count too: enabling one later must not clash.
    final taken = <String>{};
    for (final l in _lists()) {
      if (l is FolderServers) {
        for (final m in l.members) {
          if (m.node != null) taken.add(m.node!.tag);
        }
      } else {
        for (final n in l.nodes) {
          taken.add(n.tag);
        }
      }
    }
    taken.addAll((await _serverNames()).all);
    int? idx;
    for (var i = 0; i < _entries.length; i++) {
      final l = _entries[i].list;
      if (l is FolderServers && folderId != null && l.id == folderId) idx = i;
    }
    final old = idx == null ? null : _entries[idx].list as FolderServers;
    final id = old?.id ?? newUuidV4();

    final tags = <String?>[];
    final finalTag = <String, String>{};
    for (final n in nodes) {
      var tag = n.baseTag;
      for (var i = 2; taken.contains(tag); i++) {
        tag = '${n.baseTag} $i';
      }
      taken.add(tag);
      tags.add(tag);
      finalTag[n.baseTag] = tag;
    }
    // A server without the one it goes through would exit with its own country:
    // it is not added at all.
    NodeLink? linkTo(String? to) {
      if (to == null) return NodeLink.none;
      final tag = finalTag[to] ??
          (old?.members.any((m) => m.node?.tag == to) == true ? to : null);
      return tag == null ? null : NodeLink(folderId: id, tag: tag);
    }

    final members = <FolderMember>[];
    final manual = <NodeLink>{};
    for (final (i, n) in nodes.indexed) {
      final tag = tags[i]!;
      final detour = linkTo(n.detour), handshake = linkTo(n.handshake);
      if (detour == null || handshake == null) {
        tags[i] = null;
        continue;
      }
      final m = FolderMember(
        raw: n.uriFor(tag),
        nameHint: tag,
        detour: detour,
        handshakeDetour: handshake,
      );
      if (m.node == null) throw StateError('node for "$tag" did not parse');
      members.add(m);
      if (!n.inAuto) manual.add(NodeLink(folderId: id, tag: tag));
    }

    FolderServers folder;
    if (old != null) {
      folder = old.copyWith(members: [...old.members, ...members]);
    } else {
      final names = <String>{
        ...taken,
        ...sourceReplaceNames(_lists()),
        for (final l in _lists())
          if (l is FolderServers) l.name,
      };
      var name = kQuickStartFolderName;
      for (var i = 2; names.contains(name); i++) {
        name = '$kQuickStartFolderName $i';
      }
      folder = FolderServers(
        id: id,
        name: name,
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: members,
        replace: SourceReplace(mode: ReplaceMode.auto, tag: name),
      );
    }
    folder = _withQuickAuto(folder, members, manual, taken);
    if (idx != null) {
      final entry = _entries[idx];
      entry._replaceList(folder);
      entry.nodeCount = folder.nodes.length;
    } else {
      _entries.add(
          SubscriptionEntry(list: folder, nodeCount: folder.nodes.length));
    }
    await _persist();
    notifyListeners();
    return (folderId: folder.id, folderName: folder.name, tags: tags);
  }

  /// Auto-select of a quick-start folder that leaves [manual] out. The "Auto"
  /// view takes every server of the folder, so with such servers the folder
  /// becomes a "Manual" group whose first (default) choice is an auto node with
  /// the rest. A folder without them keeps the "Auto" view; an auto node that is
  /// already there gets the [added] servers. The view the user has chosen is
  /// not touched.
  FolderServers _withQuickAuto(FolderServers folder, List<FolderMember> added,
      Set<NodeLink> manual, Set<String> taken) {
    final auto = '${folder.name} $kQuickStartAutoSuffix';
    List<NodeLink> linksOf(Iterable<FolderMember> ms) => [
          for (final m in ms)
            if (m.node case final n? when !n.isGroup)
              if (NodeLink(folderId: folder.id, tag: n.tag) case final l
                  when !manual.contains(l))
                l,
        ];
    final at = folder.members.indexWhere((m) =>
        m.node is AutoSelectSpec &&
        m.node!.tag == auto &&
        (m.node! as AutoSelectSpec).membership is ExplicitMembers);
    if (at >= 0) {
      final group = folder.members[at].node! as AutoSelectSpec;
      final has = (group.membership as ExplicitMembers).members;
      final members = [...folder.members];
      members[at] = FolderMember.auto(
          group.copyWith(
              membership: ExplicitMembers([...has, ...linksOf(added)])),
          enabled: members[at].enabled,
          warnings: members[at].warnings);
      return folder.copyWith(members: members);
    }
    if (manual.isEmpty || folder.replace?.mode != ReplaceMode.auto) {
      return folder;
    }
    var tag = auto;
    for (var i = 2; taken.contains(tag); i++) {
      tag = '$auto $i';
    }
    return folder.copyWith(
      members: [
        FolderMember.auto(AutoSelectSpec(
          id: newUuidV4(),
          tag: tag,
          label: tag,
          membership: ExplicitMembers(linksOf(folder.members)),
        )),
        ...folder.members,
      ],
      // The direct servers are detours of the gateway ones: without this the
      // folder would hide them from the group.
      detourPolicy: folder.detourPolicy.copyWith(registerDetourServers: true),
      pingTimeoutMs: folder.pingTimeoutMs ?? kQuickStartTestTimeoutMs,
      replace: SourceReplace(mode: ReplaceMode.manual, tag: folder.replace!.tag),
    );
  }

  Future<WarpAccount?> _tryRegisterWarp(WarpClient warp, String now) async {
    try {
      final acc = await warp.register(nowIso8601: now);
      await _persistAccount(() => SettingsStorage.setWarpAccount(acc));
      return acc;
    } on StaleSceneOwnerError {
      _warnAccountDropped('WARP');
      return null;
    } catch (e) {
      AppLog.I.warning('generateWarp: WARP register failed: $e');
      return null;
    }
  }

  Future<MasqueAccount?> _tryRegisterMasque(WarpClient warp, String now) async {
    try {
      final acc = await warp.registerMasque(nowIso8601: now);
      await _persistAccount(() => SettingsStorage.setMasqueAccount(acc));
      return acc;
    } on StaleSceneOwnerError {
      _warnAccountDropped('MASQUE');
      return null;
    } catch (e) {
      AppLog.I.warning('generateWarp: MASQUE register failed: $e');
      lastScanNote = 'MASQUE (h3/h2) unavailable: registration failed — $e';
      return null;
    }
  }

  List<String> _candidatesToUris(List<ScanCandidate> cs, ScanNodeBuilder b) =>
      [for (final c in cs) b.uriFor(c)].whereType<String>().toList();

  /// Индекс папки «WARP GENERATOR» в [_entries] или null.
  int? _scanFolderIndex() {
    for (var i = 0; i < _entries.length; i++) {
      final l = _entries[i].list;
      if (l is FolderServers && l.name == kScanFolderName) return i;
    }
    return null;
  }

  /// §284 — DNS-независимый ping-URL для папки «WARP GENERATOR»: HTTP через сам
  /// тестируемый узел на IP-литерал (без резолва). Кладётся в саму папку
  /// (FolderServers.pingUrl) — Test в папке идёт по нему.
  static const kScanProbeUrl = 'https://1.1.1.1/cdn-cgi/trace';

  /// Пересоздаёт папку «WARP GENERATOR» с заданными узлами. Возвращает её индекс.
  /// Папка несёт свой ping-URL (IP, без DNS) в собственном объекте — при
  /// пересоздании/удалении опции уходят вместе с ней.
  Future<int> _recreateScanFolder(List<String> uris) async {
    final old = _scanFolderIndex();
    if (old != null) _entries.removeAt(old);
    final before = _lists();
    _entries.add(SubscriptionEntry(
      list: FolderServers(
        id: newUuidV4(),
        name: kScanFolderName,
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [for (final u in uris) FolderMember(raw: u)],
        pingUrl: kScanProbeUrl,
        pingTimeoutMs: 3000,
      ),
      nodeCount: uris.length,
    ));
    await _persistAdded(before);
    notifyListeners();
    return _entries.length - 1;
  }

  /// Удалить папку. [keepServers] = вынести членов одиночными серверами на
  /// место папки (порядок и per-member enabled сохраняются). Авто-узлы
  /// удаляются и при [keepServers]: текста у группы нет, одиночным сервером
  /// она стала бы пустой записью, а её пул — узлы этой папки.
  /// Правила и DNS на удаляемых серверах переходят на цель замены [to]
  /// (задача 790).
  Future<void> deleteFolderAt(int index,
      {required bool keepServers, String to = 'vpn-1'}) async {
    // До чтения папки: ожидание между чтением и записью потеряло бы правку.
    final replaceTags = await replaceTagsAt(index);
    final targets =
        keepServers ? replaceTags : await serverTargetTagsAt(index);
    await _checkReplacement(targets, to);
    if (index < 0 || index >= _entries.length) return;
    final list = _entries[index].list;
    if (list is! FolderServers) return;
    final before = _lists();
    // Запись перед папкой в общем списке (может быть цепочкой): вынесенные
    // серверы встают на диске за неё, на место папки.
    final diskKeys = await SettingsStorage.getSourceKeys();
    final folderAt = diskKeys.indexOf(sourceKeyForIdOf(list.id));
    final prevKey = folderAt > 0 ? diskKeys[folderAt - 1] : null;
    _entries.removeAt(index);
    final keptIds = <String>[];
    if (keepServers) {
      _entries.insertAll(
        index,
        list.members.where((m) => m.node?.isGroup != true).map((m) {
          final us = _memberToUserServer(m);
          keptIds.add(us.id);
          return SubscriptionEntry(list: us, nodeCount: us.nodes.length);
        }),
      );
    }
    final freed = await _freeNewNames(before);
    await _retargetDeleted(targets, to);
    await _dropReplaceIncludes(replaceTags);
    // §439 — при `keepServers` члены остаются одиночными серверами: ссылки
    // на них переписываются с пары на корневой адрес (D-113). Без
    // keepServers уходит вся папка — ссылки на её членов гаснут (D-114).
    await _relink(
      before,
      renamed: freed,
      goneContainers: {if (!keepServers) list.id},
      subject: NodeLinkSubject.of(list),
    );
    await _persist();
    if (folderAt >= 0) await _placeOnDiskAfterKey(prevKey, keptIds);
    notifyListeners();
    AppLog.I.info(
        'Folder deleted: ${list.name} (${keepServers ? 'servers kept' : 'servers removed'})');
  }

  /// Новые записи `_persist` пишет в конец общего списка `sources[]` (там же
  /// цепочки), хотя в `_entries` они стоят на своём месте: после перезапуска
  /// запись уезжала вниз. Ставит записи [ids] на диске сразу за записью
  /// [anchorId].
  Future<void> _placeOnDiskAfter(String anchorId, List<String> ids) =>
      _placeOnDiskAfterKey(sourceKeyForIdOf(anchorId), ids);

  /// То же за записью с ключом [anchorKey] любого рода (`chain:` тоже);
  /// `null` — в начало списка.
  Future<void> _placeOnDiskAfterKey(String? anchorKey, List<String> ids) async {
    if (ids.isEmpty) return;
    final keys = await SettingsStorage.getSourceKeys();
    final moved = [for (final id in ids) sourceKeyForIdOf(id)];
    if (anchorKey != null && !keys.contains(anchorKey)) return;
    keys.removeWhere(moved.contains);
    keys.insertAll(anchorKey == null ? 0 : keys.indexOf(anchorKey) + 1, moved);
    await SettingsStorage.reorderSources(keys);
  }

  // ─────────── Duplicate у сервера (решение владельца 21.12.2026) ───────────
  // Копия «в списке копируется»: сразу под оригиналом, ВЫКЛЮЧЕНА (иначе сразу
  // встала бы во все Направления и группы), с именем «X #2» ([copyNodeName]).
  // Каталог Tailscale не копируется. Ссылки на оригинал не меняются.

  // Своё имя копии — только через API (`POST /nodes/{tag}/copy`); занятое —
  // [CopyNameTaken].

  static String _copyName(
      ServerNames names, ServerList at, String raw, String? want) {
    if (want == null) {
      return copyNodeName(raw, (n) => names.holder(at, n) != null);
    }
    final holder = names.holder(at, want);
    if (holder == null) return want;
    throw CopyNameTaken(
        ServerNameTaken(holder,
            suggested: names.suggest(at, want),
            holderOf: (raw) => names.holder(at, raw)));
  }

  /// Копия одиночного сервера [index] сразу под ним. Возвращает имя копии.
  Future<String?> duplicateServerAt(int index, {String? name}) async {
    if (index < 0 || index >= _entries.length) return null;
    final src = _entries[index].list;
    if (src is! UserServer || src.nodes.isEmpty) return null;
    final names = await _serverNames(subscriptions: true);
    name = _copyName(names, src, src.nodes.first.tag, name);
    // Через запись хранения: копия несёт все поля сервера, имя — полем `tag`.
    final rec = sourceToRecord(src)
      ..['id'] = newUuidV4()
      ..['enabled'] = false
      ..['tag'] = name
      ..remove('state_dir_id');
    final copy = sourceFromRecord(rec).value;
    if (copy is! UserServer) return null;
    final at = _entries.indexWhere((e) => identical(e.list, src));
    if (at < 0) return null;
    final before = _lists();
    _entries.insert(
        at + 1, SubscriptionEntry(list: copy, nodeCount: copy.nodes.length));
    await _persistAdded(before);
    await _placeOnDiskAfter(src.id, [copy.id]);
    notifyListeners();
    AppLog.I.info('Server duplicated: $name');
    return name;
  }

  /// Копия члена [memberIndex] папки [index] следующей строкой той же папки.
  /// Авто-узел и битый член не копируются. Возвращает имя копии.
  Future<String?> duplicateMemberAt(int index, int memberIndex,
      {String? name}) async {
    if (index < 0 || index >= _entries.length) return null;
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return null;
    if (memberIndex < 0 || memberIndex >= folder.members.length) return null;
    final m = folder.members[memberIndex];
    final node = m.node;
    if (node == null || node.isGroup) return null;
    final names = await _serverNames(subscriptions: true);
    if (!identical(entry.list, folder) || !_entries.contains(entry)) return null;
    name = _copyName(names, folder, node.tag, name);
    final copy = m.copyWith(enabled: false, nameHint: name, stateDirId: '');
    final before = _lists();
    final members = [...folder.members]..insert(memberIndex + 1, copy);
    entry._replaceList(folder.copyWith(members: members));
    entry.nodeCount = entry.list.nodes.length;
    await _persistAdded(before);
    notifyListeners();
    AppLog.I.info('Folder "${folder.name}": server duplicated as $name');
    return name;
  }

  /// Копия узла [node] подписки [index] — одиночным сервером сразу под
  /// подпиской (её состав принадлежит провайдеру). Это снимок источника
  /// узла: обновление подписки его не трогает. Возвращает имя копии.
  Future<String?> duplicateSubscriptionNode(int index, NodeSpec node,
      {String? name}) async {
    if (index < 0 || index >= _entries.length) return null;
    final src = _entries[index].list;
    if (src is! SubscriptionServers || node.rawSource.trim().isEmpty) {
      return null;
    }
    // Задача 824 — копия станет своим сервером.
    final stored = withoutOwnOnlyFields(storedSourceOf(node.rawSource));
    final nodes = parseAll(decode(stored), own: true);
    if (nodes.isEmpty) return null;
    final server = UserServer(
      id: newUuidV4(),
      name: '',
      enabled: false,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      origin: UserSource.manual,
      rawBody: stored,
      dialect: sourceDialectOf(stored),
      nodes: nodes,
    );
    final names = await _serverNames(subscriptions: true);
    name = _copyName(names, server, node.tag, name);
    nodes.first.applyRecordName(name);
    final at = _entries.indexWhere((e) => identical(e.list, src));
    if (at < 0) return null;
    final before = _lists();
    _entries.insert(
        at + 1, SubscriptionEntry(list: server, nodeCount: nodes.length));
    await _persistAdded(before);
    await _placeOnDiskAfter(src.id, [server.id]);
    notifyListeners();
    AppLog.I.info('Subscription node duplicated as server: $name');
    return name;
  }

  /// 806 — копия папки [index] с её серверами под именем [name] сразу после
  /// оригинала. Копия выключена (иначе её серверы сразу встали бы во все
  /// Направления и группы рядом с оригиналом). Ссылки внутри папки (личный
  /// detour члена, detour папки, явный состав авто-узла) переводятся на
  /// копию, внешние остаются. Не копируются: свёртка в группу (имя группы в
  /// конфиге одно), цепочки (своя запись со своим именем) и `state_dir_id`
  /// (общий каталог сделал бы два узла Tailscale одной машиной). Возвращает
  /// индекс копии или null.
  ///
  /// [tagPrefix] — префикс тегов копии (окно подставляет
  /// [nextFolderCopyPrefix]: «X» → «X #2», решение владельца 21.12.2026);
  /// не задан — как у оригинала. С новым префиксом имена серверов копии
  /// свободны и остаются как у оригинала.
  Future<int?> duplicateFolderAt(int index, String name,
      {String? tagPrefix}) async {
    if (index < 0 || index >= _entries.length) return null;
    final src = _entries[index].list;
    if (src is! FolderServers) return null;
    final newId = newUuidV4();
    NodeLink remap(NodeLink l) =>
        l.folderId == src.id ? NodeLink(folderId: newId, tag: l.tag) : l;
    final members = [
      for (final m in src.members)
        switch (m.node) {
          final AutoSelectSpec g => FolderMember.auto(
              g.copyWith(
                membership: switch (g.membership) {
                  ExplicitMembers(:final members) =>
                    ExplicitMembers([for (final l in members) remap(l)]),
                  final other => other,
                },
              ),
              enabled: m.enabled,
              warnings: m.warnings,
            ),
          _ => FolderMember(
              raw: m.raw,
              dialect: m.dialect,
              enabled: m.enabled,
              warnings: m.warnings,
              detour: remap(m.detour),
              handshakeDetour: remap(m.handshakeDetour),
              warpProfile: m.warpProfile,
              nameHint: m.nameHint,
              skipTailscalePresets: m.skipTailscalePresets,
              allowLocal: m.allowLocal,
              allowLan: m.allowLan,
              allowGateway: m.allowGateway,
              ownRoutes: m.ownRoutes,
              directViaDetour: m.directViaDetour,
              disableTaildropCommands: m.disableTaildropCommands,
              disableTaildropAutosave: m.disableTaildropAutosave,
              tls: m.tls,
            ),
        },
    ];
    final copy = FolderServers(
      id: newId,
      name: name,
      enabled: false,
      tagPrefix: tagPrefix?.trim() ?? src.tagPrefix,
      detourPolicy: src.detourPolicy
          .copyWith(overrideDetour: remap(src.detourPolicy.overrideDetour)),
      tls: src.tls,
      members: members,
      pingUrl: src.pingUrl,
      pingTimeoutMs: src.pingTimeoutMs,
    );
    final before = _lists();
    _entries.insert(
        index + 1, SubscriptionEntry(list: copy, nodeCount: copy.nodes.length));
    await _persistAdded(before);
    await _placeOnDiskAfter(src.id, [newId]);
    notifyListeners();
    AppLog.I.info('Folder duplicated: ${src.name} → $name '
        '(${members.length} servers)');
    return index + 1;
  }

  /// Члены папки из одного текста вставки и их имена, как записаны в нём.
  ({List<FolderMember> members, List<String> tags, UiMsg? refusal}) _membersOf(
      FolderServers folder, String input,
      {required String? nameFallback, required Set<String> usedNames}) {
    List<NodeSpec> nodes;
    // §506 — причины отбраковки записей: без них «серверов не найдено» не
    // отличалось от пустого ввода.
    final dropped = <NodeWarning>[];
    var records = false;
    try {
      // §243 — INI-ноды получают имя файла прямо во фрагмент синтетического
      // URI (rawSource) — фолбэк-цикл ниже до них не дойдёт (_rawHasOwnName).
      final decoded = decode(input.trim());
      records = (decoded is UriLines && decoded.records != null) ||
          decoded is ProfileConfig;
      nodes = parseForFolder(decoded, nameHint: nameFallback, dropped: dropped);
    } catch (e) {
      return (members: const [], tags: const [], refusal: humanizeError(e));
    }
    if (nodes.isEmpty) {
      final sorted = maskSecretDropWarnings(sortedDropWarnings(dropped));
      if (sorted.isEmpty) {
        return (
          members: const [],
          tags: const [],
          refusal: const ErrMsg(ErrKey.noServersFoundInInput)
        );
      }
      final refusal = ParseInputRejectedMsg(
        ErrKey.noServersFoundInInput,
        dropped: sorted,
        sourceLabel: inputSourceLabel(input),
        // Контракт 1.1.214 / 1.1.251 — документ записей и профиль: фраза —
        // текст кода отказа.
        refusalText: records,
      );
      return (members: const [], tags: const [], refusal: refusal);
    }

    // §741 (контракт 1.1.172) — голое тело JSON с комментариями — один член
    // с текстом как набран: пометки автора остаются в его источнике. Прочие
    // формы — источник узла (§454), как прежде.
    String? typed;
    if (nodes.length == 1 && uncommentedJson(input.trim()) != null) {
      final c = classifySource(input);
      if (!c.wasArray &&
          c.items.length == 1 &&
          c.items.first.dialect.isJson &&
          !c.items.first.isDocument) {
        typed = c.items.first.text;
      }
    }

    final added = <FolderMember>[];
    for (final n in nodes) {
      if (typed != null) {
        added.add(FolderMember(raw: typed, nameHint: memberNameHintFor(n)));
        continue;
      }
      // §456 — источник члена = источник узла как есть (§454); INI несёт имя
      // через `nameHint`, JSON — в теле. Фолбэк имени файла — только ссылке
      // без своего фрагмента. §439 — группе имя не раздаётся (`kind: auto`).
      // 791 — запись со ссылкой на соседа едет с целями дозвона.
      var raw = memberRawFor(n, document: input);
      var name = memberNameHintFor(n);
      if (!n.isGroup &&
          nameFallback != null &&
          nameFallback.isNotEmpty &&
          sourceDialectOf(raw) == SourceDialect.uri &&
          !_rawHasOwnName(raw)) {
        var candidate = nameFallback;
        var i = 2;
        while (!usedNames.add(candidate)) {
          candidate = '$nameFallback ${i++}';
        }
        raw = rawWithName(raw, candidate);
        name = candidate;
      }
      added.add(FolderMember(raw: raw, nameHint: name));
    }
    added.setAll(0, _bindAutoMembers(added, nodes, folder.id));
    return (
      members: added,
      tags: [for (final n in nodes) n.tag],
      refusal: null,
    );
  }

  /// Добавить вход (paste / тело файла) в папку. Вход сплитится на членов
  /// 1:1 по нодам. [nameFallback] — имя для нод без собственного (имя
  /// файла); коллизии внутри вызова получают суффикс « 2», « 3»…
  /// Возвращает '' при успехе, иначе текст ошибки.
  Future<UiMsg?> addMembersToFolder(int index, String input,
      {String? nameFallback}) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return const ErrMsg(ErrKey.notAFolder);

    final links = resolvePastedLinks(input);
    _lastRemovedLinks = links.removed;
    final added = <FolderMember>[];
    final tags = <String>[]; // имена как во вставке, до разведения тёзок
    final usedNames = <String>{};
    UiMsg? refusal;
    Future<int?> take(String text) async {
      final r = _membersOf(folder, text,
          nameFallback: nameFallback, usedNames: usedNames);
      if (r.refusal != null) {
        refusal ??= r.refusal;
        return null;
      }
      added.addAll(r.members);
      tags.addAll(r.tags);
      return added.length - r.members.length;
    }

    for (final t in links.texts) {
      await take(t);
    }
    final warps = <(int, PastedWarp)>[];
    for (final w in links.linked) {
      final at = await take(w.text);
      if (at != null) warps.add((at, w));
    }
    for (final (_, w) in warps) {
      if (!tags.contains(w.helper) && w.helperText != null) {
        await take(w.helperText!);
      }
    }
    if (added.isEmpty) return refusal;
    final before = _lists();
    entry._replaceList(folder.copyWith(members: [...folder.members, ...added]));
    entry.nodeCount = entry.list.nodes.length;
    await _persistAdded(before);
    for (final (at, w) in warps) {
      final helper = tags.indexOf(w.helper);
      final now = entry.list;
      if (now is! FolderServers) break;
      final to = helper < 0
          ? null
          : folderMemberAddress(now, folder.members.length + helper);
      if (to == null) {
        _lastRemovedLinks = [
          ..._lastRemovedLinks,
          (tag: tags[at], field: 'handshake_detour', target: w.helper),
        ];
      } else {
        await setMemberHandshakeDetour(
            _entries.indexOf(entry), folder.members.length + at, to);
      }
    }
    notifyListeners();
    AppLog.I.info('Folder "${folder.name}": +${added.length} servers');
    return null;
  }

  /// Одноразовый импорт в папку по ссылке: fetch → parse → статичные члены.
  /// Снапшот: meta/auto-update не сохраняются, URL не хранится.
  Future<UiMsg?> addUrlSnapshotToFolder(int index, String url) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    final entry = _entries[index];
    if (entry.list is! FolderServers) return const ErrMsg(ErrKey.notAFolder);
    _busy = true;
    notifyListeners();
    try {
      final result = await parseFromSource(UrlSource(url.trim()),
          client: httpClientForTesting);
      if (result.nodes.isEmpty) {
        // §506 — причины из `dropped[]` разбора доезжают и сюда.
        final sorted = maskSecretDropWarnings(sortedDropWarnings(result.dropped));
        if (sorted.isEmpty) return const ErrMsg(ErrKey.noServersFoundAtUrl);
        return ParseInputRejectedMsg(
          ErrKey.noServersFoundAtUrl,
          dropped: sorted,
          sourceLabel: inputSourceLabel(url),
        );
      }
      // Guard после await: entry могли удалить/подменить.
      final cur = entry.list;
      if (cur is! FolderServers || !_entries.contains(entry)) {
        return const ErrMsg(ErrKey.folderNotFound);
      }
      final added = _bindAutoMembers(
          result.nodes
              .map((n) => FolderMember(
                  // Задача 824 — член станет своим сервером.
                  raw: withoutOwnOnlyFields(memberRawFor(n)),
                  // Как у узла подписки: включает человек.
                  enabled: !arrivesOff(n),
                  nameHint: memberNameHintFor(n)))
              .toList(),
          result.nodes,
          cur.id);
      final before = _lists();
      entry._replaceList(cur.copyWith(members: [...cur.members, ...added]));
      entry.nodeCount = entry.list.nodes.length;
      await _persistAdded(before);
      AppLog.I.info(
          'Folder "${cur.name}": +${added.length} servers (URL snapshot)');
      return null;
    } catch (e) {
      return humanizeError(e);
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// §283 — вкл/выкл одной ноды подписки. Ключ — идентичность узла (§400:
  /// тег, уникализированный внутри источника, node_hash.dart): переживает
  /// refresh/рестарт и ротацию адреса под тем же именем; переименование ноды
  /// провайдером отметку теряет — имя и есть идентичность. Дубли одного
  /// сервера под РАЗНЫМИ именами — разные узлы, гасятся раздельно. При
  /// выключении lastSeen = now (старт TTL-отсчёта, GC — на успешном сетевом
  /// refresh в _fetchEntryByRef).
  Future<void> toggleSubscriptionNode(int index, NodeSpec node) async {
    if (index < 0 || index >= _entries.length) return;
    final entry = _entries[index];
    final list = entry.list;
    if (list is! SubscriptionServers) return;
    // §400 — идентичность берём из карты источника: она зависит от соседей
    // (тёзки нумеруются `X`, `X #2`). Группа из тела (§322) — по сырому тегу
    // (sourceDisableKeys); безымянного узла выключить нельзя.
    final hash = sourceDisableKeys(list.nodes)[node];
    if (hash == null) return;
    final next = Map<String, DateTime>.from(list.disabledHashes);
    final enabling = next.containsKey(hash);
    if (enabling) {
      next.remove(hash);
    } else {
      next[hash] = DateTime.now();
    }
    // Фича 478 / PARSING_PRINCIPLES §9.4 — человек включил узел обратно: вердикт ядра
    // стирается, следующий старт проверит узел заново. Выключение рукой
    // вердикта не ставит (его ставит только страховка).
    var nextList = list.copyWith(disabledHashes: next);
    if (enabling) {
      nextList = clearSubscriptionVerdict(nextList, hash);
      unstampCoreRejected(node);
    }
    entry._replaceList(nextList);
    await _persist();
    notifyListeners();
  }

  /// §332 — вкл/выкл ВСЕХ нод подписки разом (кнопка на вкладке Nodes).
  ///
  /// enable: карта отметок очищается целиком — ручные (§283),
  /// правило-отметки (§302) и TTL-хвосты ушедших узлов. DISABLE-правила при
  /// следующем refresh поставят свои отметки заново (правило — источник
  /// истины). disable: merge поверх существующих — TTL-отметки временно
  /// отсутствующих узлов не теряются, GC доделает своё.
  Future<void> setAllSubscriptionNodes(int index,
      {required bool enabled}) async {
    if (index < 0 || index >= _entries.length) return;
    final entry = _entries[index];
    final list = entry.list;
    if (list is! SubscriptionServers) return;
    final Map<String, DateTime> next;
    if (enabled) {
      if (list.disabledHashes.isEmpty) return;
      next = const {};
      // Фича 478 — «включить все» снимает и вердикты: узлы проверятся заново.
      entry._replaceList(list.copyWith(
          disabledHashes: const {}, nodeWarnings: const {}));
      await _persist();
      notifyListeners();
      return;
    } else {
      if (list.nodes.isEmpty) return;
      final now = DateTime.now();
      next = {
        ...list.disabledHashes,
        // Узлы и группы из тела (§322); безымянные отметки не получают —
        // их в карте попросту нет.
        for (final id in sourceDisableKeys(list.nodes).values) id: now,
      };
    }
    entry._replaceList(list.copyWith(disabledHashes: next));
    await _persist();
    notifyListeners();
  }

  /// §388 — вкл/выкл ПАЧКИ нод подписки (bulk-действия по результатам probe:
  /// «Disable unreachable» / «Disable slower than…»). Отметки — та же карта
  /// ручных §283 (identity-хеш, TTL + GC на успешном refresh); ENABLE-правила
  /// фильтров при следующем refresh снимут их (§332 — правило источник
  /// истины), экран предупреждает до действия.
  Future<void> setSubscriptionNodesEnabled(int index, Iterable<NodeSpec> nodes,
      {required bool enabled}) async {
    if (index < 0 || index >= _entries.length) return;
    final entry = _entries[index];
    final list = entry.list;
    if (list is! SubscriptionServers) return;
    // §400 — идентичности от ПОЛНОГО списка источника, а не от переданной
    // пачки: уникализация тёзок считается по соседям, и подмножество дало бы
    // другие номера.
    final identities = sourceDisableKeys(list.nodes);
    final hashes = {for (final n in nodes) ?identities[n]};
    if (hashes.isEmpty) return;
    final Map<String, DateTime> next;
    if (enabled) {
      next = Map<String, DateTime>.from(list.disabledHashes)
        ..removeWhere((h, _) => hashes.contains(h));
    } else {
      final now = DateTime.now();
      next = {...list.disabledHashes, for (final h in hashes) h: now};
    }
    entry._replaceList(list.copyWith(disabledHashes: next));
    await _persist();
    notifyListeners();
  }

  /// Вкл/выкл одного члена папки.
  Future<void> toggleMemberAt(int index, int memberIndex) async {
    if (index < 0 || index >= _entries.length) return;
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return;
    if (memberIndex < 0 || memberIndex >= folder.members.length) return;
    final members = [...folder.members];
    final on = !members[memberIndex].enabled;
    members[memberIndex] = members[memberIndex].copyWith(
      enabled: on,
      // Фича 478 — ручное включение снимает вердикт ядра.
      warnings: on ? dropVerdict(members[memberIndex].warnings) : null,
    );
    entry._replaceList(folder.copyWith(members: members));
    entry.nodeCount = entry.list.nodes.length;
    await _persist();
    notifyListeners();
  }

  /// Правка raw-фрагмента члена. Новый raw обязан парситься ≥1 ноды, иначе
  /// откат (возврат текста ошибки, старый член не трогается).
  /// §456 — [nameHint]: имя для INI-текста (поле Tag редактора).
  ///
  /// §722 — [dialect]: вид нового текста из классификации входа
  /// (`prepareNodeDocumentForSave`); не задан — вход, вид определяет движок.
  ///
  /// Имя занято — [ServerNameTaken], как у `updateConnectionAt`.
  Future<UiMsg?> updateMemberAt(int index, int memberIndex, String newRaw,
      {String? nameHint, SourceDialect? dialect}) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return const ErrMsg(ErrKey.notAFolder);
    if (memberIndex < 0 || memberIndex >= folder.members.length) {
      return const ErrMsg(ErrKey.serverNotFound);
    }
    final edited = _editedMember(folder.members[memberIndex], newRaw,
        nameHint: nameHint, dialect: dialect);
    if (edited == null) return const ErrMsg(ErrKey.memberParseKeepCurrent);
    final self = folder.members[memberIndex].node;
    final refused = await _nameTaken(folder, edited.node!,
        except: (_, n) => identical(n, self));
    if (refused != null) return refused;
    // Пока читались занятые имена, папку могли изменить.
    if (!identical(entry.list, folder) || !_entries.contains(entry)) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    final before = _lists();
    final members = [...folder.members];
    final previous = members[memberIndex].node;
    members[memberIndex] = edited;
    final current = edited.node;
    entry._replaceList(folder.copyWith(members: members));
    entry.nodeCount = entry.list.nodes.length;
    // §439 (D-113) — правка тела могла сменить тег: ссылки идут за узлом.
    await _relink(before, renamed: {
      if (previous != null && current != null) previous: current,
    });
    await _persist();
    notifyListeners();
    return null;
  }

  /// Член [previous] с новым текстом [newRaw], без записи; `null` — текст не
  /// дал узла. §575 — секции из документа в запись не пишутся; прежние секции
  /// записи остаются как были.
  FolderMember? _editedMember(FolderMember previous, String newRaw,
      {String? nameHint, SourceDialect? dialect}) {
    // §722 — источник члена в своём диалекте; Save другим диалектом меняет
    // вид записи.
    final trimmed = storedSourceOf(newRaw.trim());
    // §456 — имя записи: явное переименование, иначе новое имя из текста,
    // иначе прежнее.
    final hint = nameHint ??
        nameWrittenByEdit(previous.raw, trimmed) ??
        previous.node?.tag ??
        previous.nameHint;
    final next = previous.copyWith(
      raw: trimmed,
      dialect: dialect ?? sourceDialectOf(trimmed),
      nameHint: hint,
    );
    if (next.node == null) return null;
    // Фича 478 / PARSING_PRINCIPLES §9.4 п. 1 — человек правил тело в редакторе: вердикт
    // ядра привязан к ТЕЛУ, и на изменённом теле он недействителен. Запись
    // стирается И узел включается обратно — тем же составом полей, что у
    // ручного включения (`toggleMemberAt`). Тело то же (правка имени, пробелы)
    // → вердикт держится.
    if (verdictDroppedByEdit(
        warnings: next.warnings, before: previous.node, after: next.node)) {
      return next.copyWith(enabled: true, warnings: dropVerdict(next.warnings));
    }
    return next;
  }

  /// 031F — папка [folder] после правки текста и `enabled` члена
  /// [memberIndex], без записи: по ней проверяется detour того же запроса
  /// ([memberDetourRefusal]). Личные detour соседей на переименованный член
  /// идут за ним, как при записи. `null` — текст не дал узла.
  FolderServers? folderWithMemberEdit(FolderServers folder, int memberIndex,
      {String? raw, bool? enabled}) {
    final previous = folder.members[memberIndex];
    var next = raw == null ? previous : _editedMember(previous, raw);
    if (next == null) return null;
    if (enabled != null) next = next.copyWith(enabled: enabled);
    final was = folderMemberAddress(folder, memberIndex);
    final members = [...folder.members]..[memberIndex] = next;
    final edited = folder.copyWith(members: members);
    final now = folderMemberAddress(edited, memberIndex);
    if (was == null || now == null || was == now) return edited;
    // Прежний тег носит ещё и тёзка — ссылки остаются за ним.
    if (containerRawTagSet(edited).contains(was.tag)) return edited;
    return edited.copyWith(members: [
      for (final m in members)
        m.detour == was || m.handshakeDetour == was
            ? m.copyWith(
                detour: m.detour == was ? now : null,
                handshakeDetour: m.handshakeDetour == was ? now : null)
            : m,
    ]);
  }

  /// Задача 804 — Find & replace папки: план [query] считается заново по
  /// папке на момент вызова и пишется одной записью: правка тела — как
  /// [updateMemberAt] (вердикт ядра снимается, ссылки идут за новым именем —
  /// один `_relink` на все переименования), Enable/Disable — как
  /// [toggleMemberAt]. Возвращает применённый план (`null` — не папка).
  Future<FolderEditPlan?> applyFolderEdit(
      int index, List<ImportRule> rules) async {
    if (index < 0 || index >= _entries.length) return null;
    final entry = _entries[index];
    if (entry.list is! FolderServers) return null;
    final names = await folderEditNames();
    // Папка — на момент записи, не до чтения имён.
    final folder = entry.list as FolderServers;
    final plan = planFolderEdit(folder, rules, names: names);
    if (plan.changes == 0) return plan;
    final before = _lists();
    final members = [...folder.members];
    final renamed = <NodeSpec, NodeSpec>{};
    for (final item in plan.items) {
      if (item.status != FolderEditStatus.change) continue;
      final m = members[item.memberIndex];
      final on = item.enabledAfter;
      if (item.newRaw == null) {
        if (on == null) continue;
        members[item.memberIndex] = m.copyWith(
          enabled: on,
          warnings: on ? dropVerdict(m.warnings) : null,
        );
        continue;
      }
      final previous = m.node;
      var next = m.copyWith(
        raw: item.newRaw,
        // Правка полей профиля `.ovpn` заменяет его телом узла: вид — по
        // новому тексту.
        dialect: sourceDialectOf(item.newRaw!),
        nameHint: item.newName,
      );
      if (verdictDroppedByEdit(
          warnings: next.warnings, before: previous, after: next.node)) {
        next = next.copyWith(enabled: true, warnings: dropVerdict(next.warnings));
      }
      // Явное Enable / Disable в правилах сильнее автовключения после правки.
      if (on != null) {
        next = next.copyWith(
          enabled: on,
          warnings: on ? dropVerdict(next.warnings) : null,
        );
      }
      members[item.memberIndex] = next;
      if (previous != null && next.node != null) {
        renamed[previous] = next.node!;
      }
    }
    entry._replaceList(folder.copyWith(members: members));
    entry.nodeCount = entry.list.nodes.length;
    if (renamed.isNotEmpty) await _relink(before, renamed: renamed);
    await _persist();
    notifyListeners();
    AppLog.I.info('Folder "${folder.name}": find & replace, '
        '${plan.changes} changed, ${plan.stays} stayed as is');
    return plan;
  }

  /// §439 — добавить в папку узел автовыбора (член `kind: auto`). Члены
  /// группы — ссылки на узлы этой же папки, их собирает редактор.
  Future<UiMsg?> addAutoMemberToFolder(int index, AutoSelectSpec group) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return const ErrMsg(ErrKey.notAFolder);
    entry._replaceList(folder.copyWith(
        members: [...folder.members, FolderMember.auto(group)]));
    entry.nodeCount = entry.list.nodes.length;
    await _persist();
    notifyListeners();
    AppLog.I.info('Folder "${folder.name}": +1 auto node');
    return null;
  }

  /// §439 — заменить группу члена-группы [memberIndex]; `enabled` члена
  /// остаётся, если не задан [enabled] (§686 — Save вкладки Source пишет
  /// запись целиком, `enabled` в ней тоже).
  Future<UiMsg?> updateAutoMemberAt(
      int index, int memberIndex, AutoSelectSpec group, {bool? enabled}) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return const ErrMsg(ErrKey.notAFolder);
    if (memberIndex < 0 || memberIndex >= folder.members.length) {
      return const ErrMsg(ErrKey.serverNotFound);
    }
    final before = _lists();
    final members = [...folder.members];
    final previous = members[memberIndex].node;
    members[memberIndex] =
        FolderMember.auto(group,
            enabled: enabled ?? members[memberIndex].enabled);
    entry._replaceList(folder.copyWith(members: members));
    entry.nodeCount = entry.list.nodes.length;
    // §439 (D-113) — переименование группы переписывает ссылки на неё.
    await _relink(before, renamed: {?previous: group});
    await _persist();
    notifyListeners();
    await _pendingPickAfterEdit(previous, group);
    return null;
  }

  /// Задача 811 — «Selected server» ручной группы сменился в редакторе (с
  /// VPN или без): ядро
  /// на старте держит члена из `cache.db`, поэтому выбор ждёт старта ядра
  /// парой «группа → член» ([PendingGroupPicks]). Группа ищется в карте
  /// последней сборки (тот же тег и `id`); новой или переименованной группы
  /// там нет — пары нет, ядро возьмёт `default` новой сборки.
  Future<void> _pendingPickAfterEdit(
      NodeSpec? previous, AutoSelectSpec group) async {
    if (previous is! AutoSelectSpec || !group.isManual) return;
    if (previous.isManual && previous.manualDefault == group.manualDefault) {
      return;
    }
    String? groupTag;
    for (final e in lastEmittedGroupMap.entries) {
      if (e.value == group) groupTag = e.key;
    }
    if (groupTag == null) return;
    final member = storedGroupMember(groupTag);
    await (member == null
        ? PendingGroupPicks.awaitBuild(groupTag)
        : PendingGroupPicks.picked(groupTag, member));
  }

  /// Удалить члена из папки (совсем).
  /// Правила и DNS на удаляемых серверах переходят на цель замены [to]
  /// (задача 790).
  Future<void> removeMemberAt(int index, int memberIndex,
      {String to = 'vpn-1'}) async {
    // До чтения папки: ожидание между чтением и записью потеряло бы правку.
    final targets = await serverTargetTagsAt(index, members: {memberIndex});
    await _checkReplacement(targets, to);
    if (index < 0 || index >= _entries.length) return;
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return;
    if (memberIndex < 0 || memberIndex >= folder.members.length) return;
    final before = _lists();
    final gone = folder.members[memberIndex];
    final members = [...folder.members]..removeAt(memberIndex);
    entry._replaceList(folder.copyWith(members: members));
    entry.nodeCount = entry.list.nodes.length;
    await _retargetDeleted(targets, to);
    // §439 (D-114) — ссылки на удалённого члена гаснут; тёзка, чей сырой тег
    // сдвинулся (`X #2` → `X`), уносит свои ссылки с собой.
    await _relink(before, subject: NodeLinkSubject.member(folder, gone));
    await _persist();
    notifyListeners();
  }

  /// Ручной порядок членов внутри папки (drag-reorder).
  Future<void> reorderMember(int index, int from, int to) async {
    if (index < 0 || index >= _entries.length) return;
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return;
    if (from < 0 || from >= folder.members.length) return;
    if (to < 0 || to >= folder.members.length) return;
    final before = _lists();
    final members = [...folder.members];
    final m = members.removeAt(from);
    members.insert(to, m);
    entry._replaceList(folder.copyWith(members: members));
    // §439 — перестановка тёзок меняет их сырые теги (`X`/`X #2`).
    await _relink(before);
    await _persist();
    notifyListeners();
  }

  /// Вынести члена из папки в одиночный сервер (вставляется сразу после
  /// папки). Личные prefix/policy папки НЕ наследуются — дефолты. Авто-узел
  /// не выносится (no-op): см. [deleteFolderAt].
  Future<void> ungroupMemberAt(int index, int memberIndex) async {
    if (index < 0 || index >= _entries.length) return;
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return;
    if (memberIndex < 0 || memberIndex >= folder.members.length) return;
    final member = folder.members[memberIndex];
    if (member.node?.isGroup == true) return;
    final before = _lists();
    final members = [...folder.members]..removeAt(memberIndex);
    entry._replaceList(folder.copyWith(members: members));
    entry.nodeCount = entry.list.nodes.length;
    final us = _memberToUserServer(member);
    _entries.insert(
        index + 1, SubscriptionEntry(list: us, nodeCount: us.nodes.length));
    // §439 (D-113) — член стал корневым узлом: пара → корневой адрес.
    await _relink(before, renamed: await _freeNewNames(before));
    await _persist();
    await _placeOnDiskAfter(folder.id, [us.id]);
    notifyListeners();
  }

  /// §237/§239 — личный detour члена: ссылка на узел (D-112) — сосед по
  /// папке парой с `id` этой папки, прочее — как выбрано в пикере. Отклоняет
  /// self и ребро, замыкающее интра-цикл. Возвращает null при успехе, иначе
  /// ошибку.
  Future<UiMsg?> setMemberDetour(
      int index, int memberIndex, NodeLink detour) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return const ErrMsg(ErrKey.notAFolder);
    if (memberIndex < 0 || memberIndex >= folder.members.length) {
      return const ErrMsg(ErrKey.serverNotFound);
    }

    final refusal = await memberDetourRefusal(folder, memberIndex, detour);
    if (refusal != null) return refusal;
    final members = [...folder.members];
    members[memberIndex] = members[memberIndex].copyWith(detour: detour);
    entry._replaceList(folder.copyWith(members: members));
    await _persist();
    notifyListeners();
    return null;
  }

  /// Помощник WARP (`handshake_detour`) члена папки; отказы — как у
  /// [setMemberDetour]. Возвращает null при успехе.
  Future<UiMsg?> setMemberHandshakeDetour(
      int index, int memberIndex, NodeLink helper) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return const ErrMsg(ErrKey.notAFolder);
    if (memberIndex < 0 || memberIndex >= folder.members.length) {
      return const ErrMsg(ErrKey.serverNotFound);
    }
    final refusal =
        await memberDetourRefusal(folder, memberIndex, helper, handshake: true);
    if (refusal != null) return refusal;
    final members = [...folder.members];
    members[memberIndex] =
        members[memberIndex].copyWith(handshakeDetour: helper);
    entry._replaceList(folder.copyWith(members: members));
    await _persist();
    notifyListeners();
    return null;
  }

  /// Помощник WARP одиночного сервера [index]. Возвращает null при успехе.
  Future<UiMsg?> setServerHandshakeDetour(int index, NodeLink helper) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.serverNotFound);
    }
    final entry = _entries[index];
    final server = entry.list;
    if (server is! UserServer) return const ErrMsg(ErrKey.serverNotFound);
    final next = server.copyWith(handshakeDetour: helper);
    final refusal = await mainDirectionDetourCheck(next, [helper]);
    if (refusal != null) return refusal;
    entry._replaceList(next);
    await _persist();
    notifyListeners();
    return null;
  }

  /// Официальный формат WARP: выбор человека для сервера [index] или члена
  /// папки [memberIndex]; `null` возвращает умолчание приложения. Возвращает
  /// null при успехе.
  Future<UiMsg?> setWarpProfile(int index, int? memberIndex, bool? on) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.serverNotFound);
    }
    final entry = _entries[index];
    switch (entry.list) {
      case final UserServer server:
        entry._replaceList(server.copyWith(warpProfile: () => on));
      case final FolderServers folder
          when memberIndex != null &&
              memberIndex >= 0 &&
              memberIndex < folder.members.length:
        final members = [...folder.members];
        members[memberIndex] =
            members[memberIndex].copyWith(warpProfile: () => on);
        entry._replaceList(folder.copyWith(members: members));
      default:
        return const ErrMsg(ErrKey.serverNotFound);
    }
    await _persist();
    notifyListeners();
    return null;
  }

  /// Прогрев прямой линии узла WARP: включён по умолчанию, поэтому пишется
  /// только выключенным. Ключ живёт в теле узла, и запись, хранившая ссылку,
  /// с ним хранит тело. [memberIndex] — член папки. Возвращает null при успехе.
  Future<UiMsg?> setHandshakeWarmup(
          int index, int? memberIndex, HandshakeWarmup to) =>
      _editNodeText(
          index,
          memberIndex,
          (raw, node) => handshakeWarmupOf(node) == to
              ? null
              : _withHandshakeKey(raw, node, kHandshakeWarmupKey, to.body));

  /// Режим Handshake detour узла WARP; хранится там же, где прогрев. Возвращает
  /// null при успехе.
  Future<UiMsg?> setHandshakeMode(
          int index, int? memberIndex, HandshakeMode to) =>
      _editNodeText(
          index,
          memberIndex,
          (raw, node) => handshakeModeOf(node) == to
              ? null
              : _withHandshakeKey(raw, node, kHandshakeModeKey, to.body));

  /// Текст узла с плоским ключом [key]; блок `handshake` автора раскладывается:
  /// рядом с ним плоский ключ не действует.
  String _withHandshakeKey(
      String raw, NodeSpec node, String key, Object? value) {
    var text = sourceKindOf(raw) == SourceKind.singboxOutbound
        ? raw
        : jsonEncode(node.emit(TemplateVars.empty).map);
    final body = jsonDecode(jsonSourceText(text)) as Map<String, dynamic>;
    if (unfoldHandshake(body)) text = jsonEncode(body);
    return withBodyFields(text, {key: value});
  }

  /// Имя SNI узла WARP по MASQUE; пустое снимает ключ. Возвращает null при
  /// успехе.
  Future<UiMsg?> setMasqueSni(int index, int? memberIndex, String sni) =>
      _editNodeText(
          index,
          memberIndex,
          (raw, node) =>
              masqueSniOf(node) == sni ? null : withMasqueSni(raw, node, sni));

  /// Версия HTTP узла WARP по MASQUE. Возвращает null при успехе.
  Future<UiMsg?> setMasqueHttp(int index, int? memberIndex, MasqueHttp to) =>
      _editNodeText(
          index,
          memberIndex,
          (raw, node) => masqueHttpOf(node) == to
              ? null
              : withMasqueHttp(raw, node, to));

  /// Адрес и порт сервера WARP одной правкой. Возвращает null при успехе.
  Future<UiMsg?> setWarpServer(
          int index, int? memberIndex, String host, int port) =>
      _editNodeText(
          index,
          memberIndex,
          (raw, node) => warpServerOf(node) == (host: host, port: port)
              ? null
              : withWarpServer(raw, node, host, port));

  /// Правка текста узла: одиночный сервер или член папки [memberIndex].
  /// [edit] отдаёт новый текст; `null` — менять нечего.
  Future<UiMsg?> _editNodeText(int index, int? memberIndex,
      String? Function(String raw, NodeSpec node) edit) async {
    final list = index < 0 || index >= _entries.length
        ? null
        : _entries[index].list;
    final (NodeSpec? node, String raw) = switch (list) {
      FolderServers(:final members)
          when memberIndex != null &&
              memberIndex >= 0 &&
              memberIndex < members.length =>
        (members[memberIndex].node, members[memberIndex].raw),
      UserServer() => (list.nodes.firstOrNull, list.rawBody),
      _ => (null, ''),
    };
    if (node == null) return const ErrMsg(ErrKey.serverNotFound);
    final text = edit(raw, node);
    if (text == null) return null;
    return list is FolderServers
        ? updateMemberAt(index, memberIndex!, text)
        : updateConnectionAt(index, [text]);
  }

  /// Отказ личного detour [detour] члена [memberIndex] папки [folder] (как она
  /// есть или после правки — [folderWithMemberEdit]): сам на себя, петля внутри
  /// папки, главное Направление без серверов. `null` — сохранять можно.
  ///
  /// [handshake] — та же проверка для помощника WARP: рёбра одни.
  Future<UiMsg?> memberDetourRefusal(
      FolderServers folder, int memberIndex, NodeLink detour,
      {bool handshake = false}) async {
    if (detour.isNotEmpty) {
      // Интра-цикл: ребро member→target замыкает петлю, если из target по
      // существующим интра-рёбрам достижим сам member.
      final raw = <String, int>{};
      for (var k = 0; k < folder.members.length; k++) {
        final a = folderMemberAddress(folder, k);
        if (a != null) raw.putIfAbsent(a.tag, () => k);
      }
      int? intra(NodeLink l) => l.folderId == folder.id ? raw[l.tag] : null;
      final target = intra(detour);
      if (target == memberIndex) {
        return const ErrMsg(ErrKey.detourSelf);
      }
      if (target != null) {
        int? edgeOf(int k) {
          if (k == memberIndex) return target; // новое ребро
          final m = folder.members[k];
          final j = intra(m.detour) ??
              (m.node != null && takesHandshakeDetour(m.node!)
                  ? intra(m.handshakeDetour)
                  : null);
          return (j != null && j != k) ? j : null;
        }

        final seen = <int>{};
        int? cur = target;
        while (cur != null && seen.add(cur)) {
          if (cur == memberIndex) {
            return const ErrMsg(ErrKey.detourLoopInFolder);
          }
          cur = edgeOf(cur);
        }
      }
    }

    final members = [...folder.members];
    members[memberIndex] = handshake
        ? members[memberIndex].copyWith(handshakeDetour: detour)
        : members[memberIndex].copyWith(detour: detour);
    return mainDirectionDetourCheck(
        folder.copyWith(members: members), [detour]);
  }

  /// Отказ сохранения detour'а на главное Направление: источник с id
  /// [proposed] заменён на [proposed], одна из ссылок [targets] — главное
  /// Направление, и оно осталось бы без серверов
  /// (`mainDirectionDetourRefusal`). null — сохранять можно. Направления,
  /// цепочки и группы из ссылок — из хранилища.
  Future<UiMsg?> mainDirectionDetourCheck(
      ServerList proposed, Iterable<NodeLink> targets) async {
    if (!targets.any((l) => l.isRoot && l.isNotEmpty)) return null;
    final after = [
      for (final l in _lists()) l.id == proposed.id ? proposed : l,
    ];
    return mainDirectionDetourRefusal(
      targets: targets,
      lists: after,
      directions: await SettingsStorage.getDirections(),
      chains: await SettingsStorage.getChains(),
      linkGroups: await SettingsStorage.getLinkGroups(),
    );
  }

  /// §636 — узловая TLS-политика члена папки. Возвращает null при успехе,
  /// иначе ошибку.
  Future<UiMsg?> setMemberTls(int index, int memberIndex, TlsPolicy tls) async {
    if (index < 0 || index >= _entries.length) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return const ErrMsg(ErrKey.notAFolder);
    if (memberIndex < 0 || memberIndex >= folder.members.length) {
      return const ErrMsg(ErrKey.serverNotFound);
    }
    if (folder.members[memberIndex].tls == tls) return null;
    final members = [...folder.members];
    members[memberIndex] = members[memberIndex].copyWith(tls: tls);
    entry._replaceList(folder.copyWith(members: members));
    await _persist();
    notifyListeners();
    return null;
  }

  /// §236 — массовый toggle членов (Disable slower than N ms и т.п.).
  Future<void> setMembersEnabled(
      int index, Set<int> memberIndexes, bool enabled) async {
    if (index < 0 || index >= _entries.length) return;
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return;
    var changed = false;
    final members = [...folder.members];
    for (final i in memberIndexes) {
      if (i < 0 || i >= members.length) continue;
      if (members[i].enabled == enabled) continue;
      final node = members[i].node;
      members[i] = members[i].copyWith(
        enabled: enabled,
        // Фича 478 — включение человеком снимает вердикт ядра.
        warnings: enabled ? dropVerdict(members[i].warnings) : null,
      );
      if (enabled && node != null) unstampCoreRejected(node);
      changed = true;
    }
    if (!changed) return;
    entry._replaceList(folder.copyWith(members: members));
    entry.nodeCount = entry.list.nodes.length;
    await _persist();
    notifyListeners();
  }

  /// §236 — массовое удаление членов (Delete unreachable).
  /// Правила и DNS на удаляемых серверах переходят на цель замены [to]
  /// (задача 790).
  Future<void> removeMembersAt(int index, Set<int> memberIndexes,
      {String to = 'vpn-1'}) async {
    // До чтения папки: ожидание между чтением и записью потеряло бы правку.
    final targets = await serverTargetTagsAt(index, members: memberIndexes);
    await _checkReplacement(targets, to);
    if (index < 0 || index >= _entries.length) return;
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return;
    final members = <FolderMember>[
      for (var i = 0; i < folder.members.length; i++)
        if (!memberIndexes.contains(i)) folder.members[i],
    ];
    if (members.length == folder.members.length) return;
    final before = _lists();
    final gone = [
      for (var i = 0; i < folder.members.length; i++)
        if (memberIndexes.contains(i)) folder.members[i],
    ];
    entry._replaceList(folder.copyWith(members: members));
    entry.nodeCount = entry.list.nodes.length;
    await _retargetDeleted(targets, to);
    // §439 (D-114) — как одиночное удаление члена, только пачкой.
    await _relink(
      before,
      subject: gone.length == 1
          ? NodeLinkSubject.member(folder, gone.single)
          : NodeLinkSubject.servers(gone.length),
    );
    await _persist();
    notifyListeners();
  }

  /// §236 — применить перестановку членов (Sort by ping). [order] — список
  /// старых индексов в новом порядке; обязан быть полной перестановкой.
  Future<void> applyMembersOrder(int index, List<int> order) async {
    if (index < 0 || index >= _entries.length) return;
    final entry = _entries[index];
    final folder = entry.list;
    if (folder is! FolderServers) return;
    if (order.length != folder.members.length) return;
    if (order.toSet().length != order.length) return;
    if (order.any((i) => i < 0 || i >= folder.members.length)) return;
    final before = _lists();
    entry._replaceList(folder.copyWith(
        members: [for (final i in order) folder.members[i]]));
    // §439 — перестановка тёзок меняет их сырые теги (`X`/`X #2`).
    await _relink(before);
    await _persist();
    notifyListeners();
  }

  /// Перенести члена из папки [fromIndex] в папку [toIndex].
  Future<UiMsg?> moveMemberToFolder(
      int fromIndex, int memberIndex, int toIndex) async {
    if (fromIndex < 0 || fromIndex >= _entries.length) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    if (toIndex < 0 || toIndex >= _entries.length) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    if (fromIndex == toIndex) return null;
    final fromEntry = _entries[fromIndex];
    final toEntry = _entries[toIndex];
    final from = fromEntry.list;
    final to = toEntry.list;
    if (from is! FolderServers || to is! FolderServers) {
      return const ErrMsg(ErrKey.notAFolder);
    }
    if (memberIndex < 0 || memberIndex >= from.members.length) {
      return const ErrMsg(ErrKey.serverNotFound);
    }
    final before = _lists();
    final moved = from.members[memberIndex];
    final member = _rehomeAutoMember(moved, from.id, to.id);
    final fromMembers = [...from.members]..removeAt(memberIndex);
    fromEntry._replaceList(from.copyWith(members: fromMembers));
    fromEntry.nodeCount = fromEntry.list.nodes.length;
    toEntry._replaceList(to.copyWith(members: [...to.members, member]));
    toEntry.nodeCount = toEntry.list.nodes.length;
    // §439 (D-113) — перенос: `folder_id` меняется, ссылки идут за узлом
    // (группа пересоздаётся с составом на новую папку — узел сопоставляется
    // явно).
    await _relink(before, renamed: _throughFreed({
      if (moved.node != null && member.node != null && moved.node != member.node)
        moved.node!: member.node!,
    }, await _freeNewNames(before)));
    await _persist();
    notifyListeners();
    return null;
  }

  /// Перенести одиночный сервер в папку. rawBody сплитится на членов 1:1 по
  /// нодам; личные tag_prefix/detour_policy сервера отбрасываются — действуют
  /// папочные (осознанный trade-off §234). Одиночная запись удаляется.
  Future<UiMsg?> moveServerToFolder(int serverIndex, int folderIndex) async {
    if (serverIndex < 0 || serverIndex >= _entries.length) {
      return const ErrMsg(ErrKey.serverNotFound);
    }
    if (folderIndex < 0 || folderIndex >= _entries.length) {
      return const ErrMsg(ErrKey.folderNotFound);
    }
    final serverEntry = _entries[serverIndex];
    final folderEntry = _entries[folderIndex];
    final server = serverEntry.list;
    final folder = folderEntry.list;
    if (server is! UserServer) {
      return const ErrMsg(ErrKey.onlySingleServersCanBeMoved);
    }
    if (folder is! FolderServers) return const ErrMsg(ErrKey.notAFolder);

    final before = _lists();
    // §237 — личный detour одиночного (overrideDetour) переезжает в члена;
    // прочая политика (register-флаги и т.п.) заменяется папочной.
    final personalDetour = server.detourPolicy.useDetourServers
        ? server.detourPolicy.overrideDetour
        : NodeLink.none;
    final added = server.nodes.isEmpty
        // Битый/пустой raw — переносим как есть (член будет виден и правим).
        ? [
            FolderMember(
                raw: server.rawBody,
                dialect: server.dialect, // §722
                enabled: server.enabled,
                detour: personalDetour,
                handshakeDetour: server.handshakeDetour,
                warpProfile: server.warpProfile,
                // §578/§656 — поля записи едут с узлом.
                skipTailscalePresets: server.skipTailscalePresets,
                allowLocal: server.allowLocal,
                allowLan: server.allowLan,
                allowGateway: server.allowGateway,
                ownRoutes: server.ownRoutes,
                directViaDetour: server.directViaDetour,
                // §707 итер. 9
                disableTaildropCommands: server.disableTaildropCommands,
                disableTaildropAutosave: server.disableTaildropAutosave,
                stateDirId: server.stateDirId, // §707 1.1.160
                tls: server.tls), // §636
          ]
        : _bindAutoMembers([
            for (final (i, n) in server.nodes.indexed)
              FolderMember(
                  raw: memberRawFor(n, document: server.rawBody),
                  nameHint: memberNameHintFor(n),
                  enabled: server.enabled,
                  detour: personalDetour,
                  handshakeDetour: server.handshakeDetour,
                  warpProfile: server.warpProfile,
                  // §578/§656 — поля записи едут с узлами.
                  skipTailscalePresets: server.skipTailscalePresets,
                  allowLocal: server.allowLocal,
                  allowLan: server.allowLan,
                  allowGateway: server.allowGateway,
                  ownRoutes: server.ownRoutes,
                  directViaDetour: server.directViaDetour,
                  // §707 итер. 9
                  disableTaildropCommands: server.disableTaildropCommands,
                  disableTaildropAutosave: server.disableTaildropAutosave,
                  // §707 1.1.160 — имя каталога одно на узел: только первому,
                  // иначе у членов совпадёт.
                  stateDirId: i == 0 ? server.stateDirId : '',
                  tls: server.tls), // §636
          ], server.nodes, folder.id);
    folderEntry._replaceList(
        folder.copyWith(members: [...folder.members, ...added]));
    folderEntry.nodeCount = folderEntry.list.nodes.length;
    _entries.remove(serverEntry);
    // §439 (D-113) — узлы сервера стали членами папки: корневой адрес →
    // пара. Член разбирает свой текст заново, узел сопоставляется по месту.
    await _relink(before, renamed: _throughFreed({
      for (var k = 0; k < server.nodes.length && k < added.length; k++)
        server.nodes[k]: ?added[k].node,
    }, await _freeNewNames(before)));
    await _persist();
    notifyListeners();
    AppLog.I.info(
        'Server moved to folder "${folder.name}" (+${added.length})');
    return null;
  }
}

/// 791 — ссылка записи на соседа по документу: Xray
/// `streamSettings.sockopt.dialerProxy`, sing-box `detour`. `null` — нет.
String? _memberDialRef(Map entry, SourceDialect dialect) {
  final Object? ref;
  if (dialect == SourceDialect.xray) {
    final stream = entry['streamSettings'];
    final sockopt = stream is Map ? stream['sockopt'] : null;
    ref = sockopt is Map ? sockopt['dialerProxy'] : null;
  } else {
    ref = entry['detour'];
  }
  return ref is String && ref.isNotEmpty ? ref : null;
}

/// 791 — документ члена: владелец [raw] и записи его цепочки дозвона из
/// [source]. `null` — оставить `rawSource` (ссылки нет, документа нет,
/// владелец или цель в нём не найдены, цель — группа sing-box).
String? _memberDocument(String raw, String? source) {
  if (source == null || source.trim().isEmpty) return null;
  // Ссылка и INI ссылок на соседей не несут — без классификации.
  if (!raw.trimLeft().startsWith('{')) return null;
  final dialect = sourceDialectOf(raw);
  final List<String> containers;
  switch (dialect) {
    case SourceDialect.xray:
      containers = const ['outbounds'];
    case SourceDialect.singbox:
      containers = const ['outbounds', 'endpoints'];
    default:
      return null;
  }
  final owner = jsonDecode(jsonSourceText(raw));
  if (owner is! Map || _memberDialRef(owner, dialect) == null) return null;
  const pretty = JsonEncoder.withIndent('  ');
  final ownerText = pretty.convert(owner);

  final decoded = jsonDecode(jsonSourceText(source));
  // Массив конфигов (тело корневого сервера) — элемент, где лежит владелец.
  for (final doc in decoded is List ? decoded : [decoded]) {
    if (doc is! Map) continue;
    // Первый с таким тегом побеждает — как у парсера и у ядра.
    final byTag = <String, (String, Map)>{};
    (String, Map)? ownerAt;
    for (final c in containers) {
      final list = doc[c];
      if (list is! List) continue;
      for (final e in list) {
        if (e is! Map) continue;
        final tag = e['tag'];
        if (tag is String && tag.isNotEmpty) {
          byTag.putIfAbsent(tag, () => (c, e));
        }
        if (ownerAt == null && pretty.convert(e) == ownerText) {
          ownerAt = (c, e);
        }
      }
    }
    if (ownerAt == null) continue;
    final ownerContainer = ownerAt.$1;

    final picked = <(String, Map)>[ownerAt];
    final ownerTag = ownerAt.$2['tag'];
    final seen = <String>{
      if (ownerTag is String && ownerTag.isNotEmpty) ownerTag,
    };
    var ref = _memberDialRef(ownerAt.$2, dialect);
    // Кольцо (a → b → a): обход стоит на повторном теге.
    while (ref != null && seen.add(ref)) {
      final target = byTag[ref];
      if (target == null) return null;
      // Группа sing-box целью detour — вне задачи: текст как прежде.
      if (dialect == SourceDialect.singbox &&
          const {'selector', 'urltest'}.contains(target.$2['type'])) {
        return null;
      }
      picked.add(target);
      ref = _memberDialRef(target.$2, dialect);
    }
    // Контейнер владельца первым; записи — в порядке дозвона.
    final order = [
      ownerContainer,
      ...containers.where((c) => c != ownerContainer),
    ];
    return pretty.convert({
      for (final c in order)
        if (picked.any((p) => p.$1 == c))
          c: [for (final p in picked) if (p.$1 == c) p.$2],
    });
  }
  return null;
}
