import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show visibleForTesting, setEquals;

import '../models/custom_rule.dart';
import '../models/parser_config.dart';
import '../models/preset_rule_set.dart';
import 'app_log.dart';
import 'rule_set_downloader.dart';
import 'storage_migration/rule_set_cache_ids.dart';
import 'settings_storage.dart';
import 'template_loader.dart';

/// Триггеры авто-обновления rule-set'ов (§366). Нужны для логов — решение
/// «пора?» одинаковое.
enum RuleSetUpdateTrigger {
  /// Через [RuleSetAutoUpdater.appStartDelay] после запуска приложения.
  appStart,

  /// Через [RuleSetAutoUpdater.postVpnConnectedDelay] после подъёма туннеля.
  vpnConnected,

  /// Повтор после неудачного прохода, через [RuleSetAutoUpdater.retryDelay].
  retry,

  /// Сеть сменилась или вернулась после неудачного прохода.
  networkChanged,
}

/// Один кандидат на обновление: `.srs`, чей кэш протух по своему TTL.
class _Candidate {
  const _Candidate({
    required this.cacheId,
    required this.url,
    required this.label,
    this.presetId,
    this.tag,
    this.dueAt,
  });

  /// Ключ в дисковом кэше: `CustomRule.id` либо `preset__<presetId>__<tag>`.
  final String cacheId;
  final String url;

  /// Для логов.
  final String label;

  final String? presetId;
  final String? tag;

  /// 027F — когда набор станет «пора» (`null` — никогда: Never).
  final DateTime? dueAt;
}

/// Авто-обновление кэшированных rule-set'ов по устареванию (§366, gh#39).
///
/// **Почему не таймер.** Постоянный фоновый таймер отвергнут: рулсеты живут
/// неделями, а будильник раз в час стоит батареи каждый день. Вместо него два
/// естественных момента, когда приложение и так проснулось и сеть заведомо
/// нужна: запуск приложения и подъём туннеля.
///
/// **Контракт:**
/// - `appStart` — через 30 с после старта (не сразу: старт и так занят
///   загрузкой конфига, подписками и подъёмом UI).
/// - `vpnConnected` — через 30 с после connected, даёт туннелю устояться.
/// - Неудача → ровно один повтор через 20 с. Дальше ждём следующего старта
///   VPN или смены сети ([networkChanged]): подписка на неё живёт только пока
///   есть что докачать, таймеров нет.
/// - **Успешный проход (или «обновлять нечего») усыпляет механику до
///   перезапуска процесса** — [_sessionDone]. Пользователь просил именно так:
///   раз в сессию проверили и больше не трогаем. Исключение — включённое
///   правило совсем без файла (добавили помощница или API): его файл проход
///   после подъёма туннеля докачивает.
/// - Только на переднем плане: уход в фон отменяет запланированную попытку.
///   Ничего не делаем за спиной у свёрнутого приложения.
///
/// Само скачивание — условным GET (`If-None-Match`), так что типичная
/// еженедельная проверка стоит одного 304-ответа без тела.
///
/// Что НЕ делаем при неудаче: не удаляем старый `.srs` и не выключаем
/// правило — даже на 404. Устаревший рабочий список лучше выключенного.
class RuleSetAutoUpdater {
  RuleSetAutoUpdater({
    @visibleForTesting Stream<List<ConnectivityResult>> Function()? networks,
    @visibleForTesting Future<List<ConnectivityResult>> Function()? networkNow,
  })  : _networks = networks ?? (() => Connectivity().onConnectivityChanged),
        _networkNow = networkNow ?? (() => Connectivity().checkConnectivity());

  final Stream<List<ConnectivityResult>> Function() _networks;
  final Future<List<ConnectivityResult>> Function() _networkNow;

  /// Задержка перед проходом после смены сети: ей нужно устояться.
  static const Duration networkDelay = Duration(seconds: 5);

  /// Задержка перед проходом на старте приложения.
  static const Duration appStartDelay = Duration(seconds: 30);

  /// Задержка перед проходом после подъёма туннеля.
  static const Duration postVpnConnectedDelay = Duration(seconds: 30);

  /// Повтор после неудачного прохода — один раз.
  static const Duration retryDelay = Duration(seconds: 20);

  /// Пауза между рулсетами внутри прохода, чтобы не бить в провайдера пачкой.
  static const Duration perRuleSetDelay = Duration(seconds: 2);

  Timer? _timer;
  bool _running = false;

  /// Проход завершился без единой неудачи → до перезапуска процесса больше
  /// не проверяем.
  bool _sessionDone = false;

  /// Приложение на переднем плане. Фон = попыток нет.
  bool _foreground = true;

  /// Реакция на реально изменившийся кэш: конфиг надо пересобрать. Ставит
  /// `home_screen` — по образцу `AutoUpdater.bindOnUpdateReaction` (§323).
  /// Не привязана (тесты, headless) — проход просто отработает молча, а
  /// новый `.srs` подхватится обычным путём при следующей сборке.
  Future<void> Function()? _onChanged;

  void bindOnChanged(Future<void> Function() fn) => _onChanged = fn;

  /// Виден ли снаружи как «уже отработал за эту сессию» (для тестов и логов).
  bool get sessionDone => _sessionDone;

  /// Старт приложения — планирует первую проверку.
  void start() => _schedule(RuleSetUpdateTrigger.appStart, appStartDelay);

  /// Туннель поднялся. Зовёт `HomeController` на transition → connected.
  void onVpnConnected() =>
      _schedule(RuleSetUpdateTrigger.vpnConnected, postVpnConnectedDelay);

  /// Приложение ушло в фон — отменяем запланированное.
  void onAppPaused() {
    _foreground = false;
    _timer?.cancel();
    _timer = null;
  }

  void onAppResumed() {
    _foreground = true;
    // В фоне смену сети пропустили.
    if (_networkSub != null) unawaited(_lookAtNetwork());
  }

  StreamSubscription<List<ConnectivityResult>>? _networkSub;

  /// Сеть, на которой не скачалось; свой туннель сетью не считается.
  Set<ConnectivityResult>? _failedOn;

  static Set<ConnectivityResult> _real(List<ConnectivityResult> r) =>
      {...r}..removeAll(const [ConnectivityResult.none, ConnectivityResult.vpn]);

  Future<Set<ConnectivityResult>?> _networkOrNull() async {
    try {
      return _real(await _networkNow());
    } catch (e) {
      AppLog.I.warning('RuleSetAutoUpdater: network state not read: $e');
      return null;
    }
  }

  /// Проход и его повтор не удались на сети [on] — ждать другую. Сменилась,
  /// пока шёл проход, — это уже она.
  @visibleForTesting
  Future<void> waitForNetwork(Set<ConnectivityResult>? on) async {
    final now = await _networkOrNull();
    if (now == null) return;
    _failedOn = on ?? now;
    _networkSub ??= _networks().listen((r) => _onNetwork(_real(r)),
        onError: (Object e) =>
            AppLog.I.warning('RuleSetAutoUpdater: network watch failed: $e'));
    _onNetwork(now);
  }

  Future<void> _lookAtNetwork() async {
    final now = await _networkOrNull();
    if (now != null) _onNetwork(now);
  }

  /// Та же сеть — не повод: сервер списка не ответил на ней. Пропала —
  /// запомнить, чтобы возвращение той же считалось сменой. В фоне не смотрим:
  /// сеть сверит [onAppResumed].
  void _onNetwork(Set<ConnectivityResult> real) {
    if (_networkSub == null || !_foreground || setEquals(real, _failedOn)) {
      return;
    }
    if (real.isEmpty) {
      _failedOn = real;
    } else {
      _schedule(RuleSetUpdateTrigger.networkChanged, networkDelay);
    }
  }

  void _stopWaiting() {
    unawaited(_networkSub?.cancel());
    _networkSub = null;
    _failedOn = null;
  }

  void dispose() {
    _stopWaiting();
    _timer?.cancel();
    _timer = null;
  }

  void _schedule(RuleSetUpdateTrigger trigger, Duration delay) {
    if (_running || !_foreground) return;
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(_run(trigger)));
  }

  @visibleForTesting
  Future<void> runForTesting() => _run(RuleSetUpdateTrigger.vpnConnected);

  /// Один проход. No-throw: зовётся из таймера через `unawaited`.
  Future<void> _run(RuleSetUpdateTrigger trigger) async {
    if (_running) return;
    // Момент срабатывания — последняя точка, где фон ещё можно поймать:
    // между планированием и выстрелом приложение могли свернуть.
    if (!_foreground) return;
    _running = true;
    try {
      final network = await _networkOrNull();
      final candidates = await _collectCandidates();
      if (_sessionDone) {
        final missing = <_Candidate>[
          for (final c in candidates)
            if (!await RuleSetDownloader.isCached(c.cacheId)) c,
        ];
        candidates
          ..clear()
          ..addAll(missing);
      }
      if (candidates.isEmpty) {
        // «Обновлять нечего» — тоже успех: спим до перезапуска.
        _sessionDone = true;
        _stopWaiting();
        AppLog.I.debug('RuleSetAutoUpdater: ${trigger.name} — nothing stale');
        return;
      }
      AppLog.I.info(
          'RuleSetAutoUpdater: ${trigger.name} — ${candidates.length} stale');

      var failed = 0;
      var changed = false;
      for (var i = 0; i < candidates.length; i++) {
        // Свернули посреди прохода — останавливаемся, недокачанное догоним
        // на следующем триггере (проход не помечаем успешным).
        if (!_foreground) {
          failed++;
          break;
        }
        final c = candidates[i];
        final res = await RuleSetDownloader.fetch(c.cacheId, c.url,
            conditional: true);
        switch (res.outcome) {
          case DownloadOutcome.downloaded:
            changed = true;
            AppLog.I.info('RuleSetAutoUpdater: updated ${c.label}');
          case DownloadOutcome.notModified:
            AppLog.I.debug('RuleSetAutoUpdater: ${c.label} up to date (304 or same bytes)');
          case DownloadOutcome.failed:
            failed++;
            AppLog.I.warning('RuleSetAutoUpdater: ${c.label} failed');
        }
        if (i < candidates.length - 1) {
          await Future<void>.delayed(perRuleSetDelay);
        }
      }

      if (changed) await _notifyChanged();

      if (failed == 0) {
        _sessionDone = true;
        _stopWaiting();
        AppLog.I.info('RuleSetAutoUpdater: pass complete — sleeping until restart');
      } else if (trigger != RuleSetUpdateTrigger.retry) {
        // Один повтор за триггер. После него — следующий старт VPN или другая
        // сеть.
        AppLog.I.info('RuleSetAutoUpdater: $failed failed — retry in 20s');
        _running = false; // иначе `_schedule` отобьёт собственный повтор
        _schedule(RuleSetUpdateTrigger.retry, retryDelay);
        return;
      } else {
        _running = false;
        await waitForNetwork(network);
      }
    } catch (e) {
      AppLog.I.warning('RuleSetAutoUpdater: pass error: $e');
    } finally {
      _running = false;
    }
  }

  /// 027F — проход без окна (будильник при закрытом окне). Отдельный вход:
  /// флаги окна «только на экране» и «раз за сессию» не трогает и не
  /// проверяет. [halted] — просьба остановиться (открыли окно, срок задачи).
  /// `changed` — хотя бы один набор скачан заново (конфиг пересобрать);
  /// `failed` — хотя бы один не скачался (следующая фоновая попытка наборов —
  /// не раньше чем через сутки, см. `BackgroundUpdateBridge`). No-throw.
  static Future<({bool changed, bool failed})> runBackgroundPass({
    required bool Function() halted,
  }) async {
    var changed = false;
    var failed = false;
    try {
      final candidates = await _candidatesFor(await SettingsStorage.getCustomRules());
      if (candidates.isEmpty) return (changed: false, failed: false);
      AppLog.I.info('RuleSetAutoUpdater: background — ${candidates.length} stale');
      for (var i = 0; i < candidates.length; i++) {
        if (halted()) break;
        final c = candidates[i];
        final res = await RuleSetDownloader.fetch(c.cacheId, c.url,
            conditional: true);
        switch (res.outcome) {
          case DownloadOutcome.downloaded:
            changed = true;
            AppLog.I.info('RuleSetAutoUpdater: background updated ${c.label}');
          case DownloadOutcome.notModified:
            break;
          case DownloadOutcome.failed:
            failed = true;
            AppLog.I.warning('RuleSetAutoUpdater: background ${c.label} failed');
        }
        if (i < candidates.length - 1) {
          await Future<void>.delayed(perRuleSetDelay);
        }
      }
    } catch (e) {
      AppLog.I.warning('RuleSetAutoUpdater: background pass error: $e');
      failed = true;
    }
    return (changed: changed, failed: failed);
  }

  /// 027F — будильник при свёрнутом окне скачал новые наборы: та же
  /// реакция, что у прохода окна (пересборка, плашка). No-throw.
  Future<void> reactToBackgroundChange() => _notifyChanged();

  /// No-throw: реакция не должна ронять проход.
  Future<void> _notifyChanged() async {
    final fn = _onChanged;
    if (fn == null) {
      AppLog.I.debug('RuleSetAutoUpdater: no reaction bound — skip rebuild');
      return;
    }
    try {
      await fn();
    } catch (e) {
      AppLog.I.warning('RuleSetAutoUpdater: reaction failed: $e');
    }
  }

  Future<List<_Candidate>> _collectCandidates() async =>
      _candidatesFor(await SettingsStorage.getCustomRules());

  /// §601 — `cacheId` наборов, которые проход взял бы в работу для [rules].
  /// Включённое правило без файла («ждёт скачивания» на экране Routing) —
  /// кандидат: файла нет → метаданных нет → «пора».
  @visibleForTesting
  static Future<List<String>> candidateCacheIdsFor(
    List<CustomRule> rules, {
    WizardTemplate? template,
    Map<String, String>? userVars,
  }) async =>
      [
        for (final c in await _candidatesFor(rules,
            template: template, userVars: userVars))
          c.cacheId,
      ];

  /// Собрать протухшие рулсеты: свои правила с наборами (§757 — `refs`
  /// дерева) + remote-рулсеты пресетов. Выключенные правила пропускаем — их
  /// `.srs` в конфиг не идёт, качать его незачем. Включённое правило без файла берём (§601).
  static Future<List<_Candidate>> _candidatesFor(
    List<CustomRule> rules, {
    WizardTemplate? template,
    Map<String, String>? userVars,
  }) async {
    final now = DateTime.now();
    return [
      for (final c in await _trackedFor(rules,
          template: template, userVars: userVars))
        if (c.dueAt != null && !now.isBefore(c.dueAt!)) c,
    ];
  }

  /// 027F — ближайший срок среди наборов правил [rules] (`null` — ни один
  /// автоматически не обновится). Те же правила, что у прохода.
  static Future<DateTime?> nextDueAt(List<CustomRule> rules) async {
    DateTime? best;
    for (final c in await _trackedFor(rules)) {
      final d = c.dueAt;
      if (d != null && (best == null || d.isBefore(best))) best = d;
    }
    return best;
  }

  /// Все наборы, которые проход отслеживает, со сроком каждого.
  static Future<List<_Candidate>> _trackedFor(
    List<CustomRule> rules, {
    WizardTemplate? template,
    Map<String, String>? userVars,
  }) async {
    final out = <_Candidate>[];
    // §757 — старые позиционные имена файлов кэша — в имена по ссылке.
    await migrateRuleSetCacheIds(rules);

    // Шаблон и §534 userVars (гейт наборов на ref-переменной, §265) читаем
    // лениво, один раз на проход.
    for (final r in rules) {
      if (!r.enabled) continue;

      if (r is CustomRuleTree) {
        // ## 12 / §757 — кандидат на каждый набор дерева, у каждого свой кэш
        // (по ссылке) и свои метаданные; TTL общий (поле правила).
        final refs = r.allRefs;
        for (var i = 0; i < refs.length; i++) {
          final cacheId = CustomRuleTree.cacheIdFor(r.id, refs[i]);
          final meta = await RuleSetDownloader.readMeta(cacheId);
          out.add(_Candidate(
            cacheId: cacheId,
            url: refs[i],
            label: i == 0 ? r.name : '${r.name} #${i + 1}',
            dueAt: dueAtPure(meta: meta, intervalHours: r.updateIntervalHours),
          ));
        }
        continue;
      }

      if (r is CustomRulePreset) {
        // Шаблон грузим лениво — у юзера может не быть ни одного пресета
        // с remote-рулсетами.
        template ??= await TemplateLoader.load();
        userVars ??= await SettingsStorage.getAllVars();
        SelectableRule? preset;
        for (final sr in template.selectableRules) {
          if (sr.presetId == r.presetId) {
            preset = sr;
            break;
          }
        }
        if (preset == null) continue; // пресета нет в шаблоне
        // С `rule` — уважаем гейт набора (`#enable` §107, легаси `enabled`
        // §045; семантика билдера — §534): выключенный rule_set в конфиг не
        // попадает, обновлять его незачем.
        for (final rs in remoteRuleSetsOfPreset(preset, r, userVars)) {
          final meta =
              await RuleSetDownloader.readMetaForPreset(r.presetId, rs.tag);
          out.add(_Candidate(
            cacheId: RuleSetDownloader.presetCacheId(r.presetId, rs.tag),
            url: rs.url,
            label: '${r.name}/${rs.tag}',
            presetId: r.presetId,
            tag: rs.tag,
            // §757 (§180) — период записи пресета главнее шаблонного.
            dueAt: dueAtPure(
                meta: meta,
                intervalHours: r.updateIntervalHours ?? rs.updateIntervalHours),
          ));
        }
      }
    }
    return out;
  }

  /// Пора ли обновлять — pure, тестируется без файловой системы и часов.
  ///
  /// - `intervalHours <= 0` — «никогда» (юзер выбрал Never): не обновляем.
  /// - Нет `lastUpdated` — кэш скачан до §366 (метаданных не было) либо
  ///   вообще не скачан: считаем протухшим, первая же проверка заведёт
  ///   метаданные.
  /// - Иначе — по возрасту.
  ///
  /// Отдельного min-retry (как у подписок) нет: попыток за сессию и так
  /// максимум две, шторм невозможен.
  static bool shouldUpdatePure({
    required RuleSetMeta meta,
    required int intervalHours,
    required DateTime now,
  }) {
    final due = dueAtPure(meta: meta, intervalHours: intervalHours);
    return due != null && !now.isBefore(due);
  }

  /// 027F — момент, с которого [shouldUpdatePure] истинно; `null` — никогда.
  static DateTime? dueAtPure({
    required RuleSetMeta meta,
    required int intervalHours,
  }) {
    if (intervalHours <= 0) return null;
    final last = meta.lastUpdated;
    if (last == null) return DateTime.fromMillisecondsSinceEpoch(0);
    return last.add(Duration(hours: intervalHours));
  }
}
