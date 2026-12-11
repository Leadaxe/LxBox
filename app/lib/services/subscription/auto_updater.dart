import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../controllers/subscription_controller.dart';
import '../../models/server_list.dart';
import '../../models/ui_msg.dart' show UiMsg;
import '../app_log.dart';
import '../settings_storage.dart';
import 'input_helpers.dart' show isFileSubscription;
import 'sources.dart' show FetchResult, effectiveUpdateIntervalHours;

/// Триггеры, по которым зовётся `maybeUpdateAll`. Нужны только для
/// телеметрии/логов — логика решения «пора?» одинаковая.
enum UpdateTrigger {
  appStart,      // init app
  vpnConnected,  // +2 мин после VPN connected
  periodic,      // раз в час
  vpnStopped,    // сразу по VPN disconnected
  manual,        // юзер нажал ⟳ (force=true)
  resumed,       // §291 — app вернулся из фона (periodic мог спать в Doze)
  background,    // 027F — будильник при закрытом окне (проход без окна)
}

/// Авто-обновление подписок по 6 триггерам (§027 спека):
/// appStart / vpnConnected / periodic / vpnStopped / manual / resumed.
///
/// §291 — `resumed`: `periodic` тикает только пока процесс жив; при свёрнутом
/// app с выключенным VPN Android со временем замораживает процесс и таймер
/// засыпает. Возврат из фона — бесплатный (по батарее) момент досмотреть, не
/// пора ли обновить. Не force: проходит `auto_update_subs` и весь
/// `shouldUpdatePure`-гейт. Полноценный background-fetch выгруженного app
/// (WorkManager) остаётся вне скопа.
///
/// Параметры фиксированы (в спеке документированы):
/// - `updateIntervalHours` берётся с каждой подписки (default 24, из
///   `profile-update-interval`).
/// - `minRetryInterval` = 15 мин — между повторами той же подписки.
/// - `maxFailsPerSession` = 5 — после 5 фейлов подряд подписка «парится»
///   до следующего app start.
/// - `perSubscriptionDelay` = 10 сек — между fetch'ами подписок внутри
///   одного прохода автотриггера (чтобы не нагружать провайдеров).
/// - Ручной ⟳ всех подписок (`manual`) идёт без паузы, параллельно:
///   `manualMaxParallel` = 10 загрузок всего, `manualMaxPerHost` = 4 с одного
///   хоста (§027F).
class AutoUpdater {
  AutoUpdater(this._subController);
  final SubscriptionController _subController;

  /// §323 — реакция на успешное авто-обновление. Ставит `home_screen`
  /// (`bindOnUpdateReaction`), потому что AutoUpdater создаётся ДО
  /// `HomeController` и прямой ссылки на него иметь не может.
  ///
  /// `reload = true` → после пересборки дёрнуть in-place reload ядра.
  /// Контракт: реализация сама решает, поднят ли туннель, и сама молчит, если
  /// пересборка дала конфиг, идентичный работающему (гейт §323 в
  /// `saveParsedConfig`). Не задан (тесты, headless) — режимы деградируют до
  /// `none`: ноды обновлены, `configDirty` стоит, применится обычным путём.
  Future<void> Function({required bool reload})? _onUpdateReaction;

  /// 801 — итог последнего завершённого прохода (см. [UpdatePassSummary]).
  UpdatePassSummary get lastPass => _lastPass;
  UpdatePassSummary _lastPass = const UpdatePassSummary();

  void bindOnUpdateReaction(Future<void> Function({required bool reload}) fn) {
    _onUpdateReaction = fn;
  }

  /// 801 (часть 2) — сообщение об автоматическом проходе, сменившем состав
  /// хотя бы одной подписки. [reloadCount] читается до и после реакции:
  /// разница = туннель перезапустился в ходе прохода (тогда всплывашка, а не
  /// плашка). Ручной ⟳ отчитывается своей всплывашкой и сюда не приходит.
  int Function()? _reloadCount;
  void Function({required bool reloaded})? _onAutoChanged;
  void bindAutoChangeNotice(
    int Function() reloadCount,
    void Function({required bool reloaded}) onChanged,
  ) {
    _reloadCount = reloadCount;
    _onAutoChanged = onChanged;
  }

  static const Duration minRetryInterval = Duration(minutes: 15);
  static const int maxFailsPerSession = 5;
  static const Duration perSubscriptionDelay = Duration(seconds: 10);

  /// Ручной ⟳ всех подписок: одновременных загрузок не больше 10 всего и не
  /// больше 4 с одного хоста (решение владельца, §027F).
  static const int manualMaxParallel = 10;
  static const int manualMaxPerHost = 4;
  static const Duration postVpnConnectedDelay = Duration(minutes: 2);
  static const Duration periodicInterval = Duration(hours: 1);

  Timer? _periodicTimer;
  Timer? _postVpnTimer;
  bool _running = false;

  /// §515 — «идущий проход обязан прекратиться». Ставит [halt], проход
  /// проверяет между подписками и перед каждой записью. `dispose()` снимал
  /// только таймеры: уже запущенный `maybeUpdateAll` продолжал идти, а между
  /// подписками у него [perSubscriptionDelay] (10 с ± 2 с) — окно в десятки
  /// секунд, в котором подписки ПРЕЖНЕГО слота уезжали в сцену нового.
  bool _halted = false;

  /// §515 — идёт ли проход. Для тестов и диагностики.
  @visibleForTesting
  bool get runningForTesting => _running;

  /// Счётчики фейлов только в памяти; сбрасываются при перезапуске app.
  final Map<String, int> _failCounts = {};

  /// Для dedup'а параллельных запусков одной и той же подписки.
  final Set<String> _inFlight = {};

  /// Вызвать один раз при init приложения (из `SubscriptionController.init`
  /// или `main.dart`). Запускает trigger #1 и взводит periodic-таймер.
  ///
  /// 781 — [forceFirstPass]: первый проход принудительный (как ручной ⟳),
  /// а не `appStart`. Так стартует главная после восстановления бэкапа:
  /// узлов в бэкапе нет, а `lastUpdated` из файла заставил бы `appStart`
  /// пропустить подписку.
  void start({bool forceFirstPass = false}) {
    _periodicTimer ??= Timer.periodic(periodicInterval, (_) {
      unawaited(maybeUpdateAll(UpdateTrigger.periodic));
    });
    unawaited(forceFirstPass
        ? maybeUpdateAll(UpdateTrigger.manual, force: true)
        : maybeUpdateAll(UpdateTrigger.appStart));
  }

  /// Зовёт `HomeController` на transition → `connected`.
  /// Планирует попытку через 2 минуты (не сразу — даёт туннелю устояться).
  void onVpnConnected() {
    _postVpnTimer?.cancel();
    _postVpnTimer = Timer(postVpnConnectedDelay, () {
      unawaited(maybeUpdateAll(UpdateTrigger.vpnConnected));
    });
  }

  /// Зовёт `HomeController` на transition → `disconnected`.
  void onVpnStopped() {
    _postVpnTimer?.cancel();
    unawaited(maybeUpdateAll(UpdateTrigger.vpnStopped));
  }

  void dispose() {
    _halted = true;
    _periodicTimer?.cancel();
    _postVpnTimer?.cancel();
    _periodicTimer = null;
    _postVpnTimer = null;
  }

  /// §515 — прервать апдейтер перед переключением пространства Workspaces.
  /// Снимает таймеры (как [dispose]) и выставляет флаг отмены: идущий проход
  /// выходит на ближайшей проверке — между подписками (вместо 10-секундной
  /// паузы) и перед реакцией на обновление.
  ///
  /// Не дожидается `_running == false`: летящий HTTP может висеть до таймаута,
  /// а переключение слота ждать его не должно. Сам факт «ответ пришёл в чужой
  /// слот» закрыт барьером поколения в `SubscriptionController._persist`
  /// (§515) — `halt` лишь сводит штатное окно к нулю.
  void halt() {
    _halted = true;
    _periodicTimer?.cancel();
    _postVpnTimer?.cancel();
    _periodicTimer = null;
    _postVpnTimer = null;
    if (_running) {
      AppLog.I.info('AutoUpdater: halt requested — run will stop');
    }
  }

  /// Manual force refresh одной подписки — сбрасывает `failCount`,
  /// пропускает min-retry cap. Зовётся из `SubscriptionController.updateAt`.
  void resetFailCount(String url) => _failCounts.remove(url);

  /// Manual force refresh всех подписок (кнопка ⟳ на Servers).
  void resetAllFailCounts() => _failCounts.clear();

  /// Пройтись по всем подпискам и обновить те, которым пора.
  /// Автотриггеры — последовательно, с задержкой 10 с между подписками;
  /// ручной ⟳ (`manual`) — параллельно, см. [_runParallel].
  ///
  /// §603 — `true`: проход состоялся (в том числе без кандидатов); `false`:
  /// пропущен (уже идёт другой проход, апдейтер остановлен, автообновление
  /// выключено) или прерван [halt]. Ручной «Update all» по `false` не
  /// пересобирает конфиг и не рапортует об успехе.
  Future<bool> maybeUpdateAll(UpdateTrigger trigger,
      {bool force = false}) async {
    if (_running) {
      AppLog.I.debug('AutoUpdater: skip ${trigger.name} — already running');
      return false;
    }
    // §515 — после `halt`/`dispose` новых проходов не начинаем: экран уже
    // отдаёт сцену другому слоту, а `unawaited(maybeUpdateAll(...))` летит из
    // `resumed`/`vpnStopped` и легко попадает в это окно.
    if (_halted) {
      AppLog.I.debug('AutoUpdater: skip ${trigger.name} — halted');
      return false;
    }
    // Global toggle: `auto_update_subs` в App Settings → Subscriptions.
    // Manual refresh (юзер нажал ⟳) и любой force обходят флаг — юзер
    // явно запросил, не наше дело блокировать.
    if (trigger != UpdateTrigger.manual && !force) {
      final enabled = await SettingsStorage.getAutoUpdateSubs();
      if (!enabled) {
        AppLog.I.debug('AutoUpdater: skip ${trigger.name} — auto-update disabled');
        return false;
      }
    }
    // §337 — глобальная галка «обновлять выключенные подписки». Читаем один
    // раз за проход и передаём в pure-гейт параметром.
    final updateDisabled = await SettingsStorage.getAutoUpdateDisabledSubs();
    // §338 — галка «автоперезапуск при смене настроек» перекрывает
    // per-subscription выбор: всё применяем сразу.
    final autoReload = await SettingsStorage.getAutoReloadOnChange();
    _running = true;
    AppLog.I.info('AutoUpdater: trigger=${trigger.name}${force ? ' force' : ''}');

    try {
      final candidates = <SubscriptionEntry>[];
      for (final entry in _subController.entries) {
        if (!_shouldUpdate(entry,
            force: force,
            updateDisabled: updateDisabled,
            background: trigger == UpdateTrigger.background)) {
          continue;
        }
        candidates.add(entry);
      }
      if (candidates.isEmpty) {
        _lastPass = const UpdatePassSummary();
        AppLog.I.debug('AutoUpdater: no candidates');
        return true;
      }
      AppLog.I.info('AutoUpdater: ${candidates.length} to refresh');

      // §323 — реакции копим за весь проход и применяем ОДИН раз в конце.
      // Иначе три обновившиеся подписки дали бы три пересборки (и до трёх
      // reload'ов) подряд, каждый со своим 3-секундным разрывом туннеля.
      // `reload` побеждает `rebuild`: если хотя бы одна подписка просит
      // применить немедленно, применяем — она всё равно уже в общем конфиге.
      final reaction = _PassReaction();

      // §603 (§027F) — один URL за проход запрашивается один раз. Ответ
      // первого успешного фетча отдаём остальным записям того же URL (разбор
      // локально, каждая своими правилами); неудачный фетч — остальные записи
      // этого URL в проходе пропускаем.
      final fetchedThisPass = <String, FetchResult>{};
      final attemptedThisPass = <String>{};

      final completed = trigger == UpdateTrigger.manual
          ? await _runParallel(candidates,
              trigger: trigger,
              autoReload: autoReload,
              reaction: reaction,
              fetchedThisPass: fetchedThisPass,
              attemptedThisPass: attemptedThisPass)
          : await _runSequential(candidates,
              trigger: trigger,
              autoReload: autoReload,
              reaction: reaction,
              fetchedThisPass: fetchedThisPass,
              attemptedThisPass: attemptedThisPass);
      if (!completed) return false;

      // §331 — ручной ⟳ больше НЕ исключён. Прежняя логика («юзер сам на
      // экране, сам применит») на практике читалась как сломанная настройка:
      // выбрал «пересобрать и перезагрузить», нажал ⟳ — ничего. Настройка
      // называется «При обновлении», а не «При автообновлении».
      final reloadsBefore = _reloadCount?.call() ?? 0;
      if (reaction.rebuild) await applyReaction(reload: reaction.reload);
      if (trigger != UpdateTrigger.manual && reaction.changed > 0) {
        try {
          _onAutoChanged?.call(
              reloaded: (_reloadCount?.call() ?? 0) != reloadsBefore);
        } catch (e) {
          AppLog.I.warning('AutoUpdater: change notice failed: $e');
        }
      }
      _lastPass = UpdatePassSummary(
          changed: reaction.changed, failed: reaction.failed);
      return true;
    } finally {
      _running = false;
    }
  }

  /// Автотриггеры: подписки по одной, между загрузками пауза
  /// [perSubscriptionDelay] (10 с ± 2 с), чтобы не нагружать провайдеров.
  /// `false` — проход прерван [halt].
  Future<bool> _runSequential(
    List<SubscriptionEntry> candidates, {
    required UpdateTrigger trigger,
    required bool autoReload,
    required _PassReaction reaction,
    required Map<String, FetchResult> fetchedThisPass,
    required Set<String> attemptedThisPass,
  }) async {
    for (var i = 0; i < candidates.length; i++) {
      // §515 — проверка ПЕРЕД подпиской: `halt` мог прийти во время фетча
      // предыдущей или во время паузы между ними. Реакцию (пересборку) при
      // отмене тоже не применяем — конфиг собирал бы уже чужой экран.
      if (_halted) {
        AppLog.I.info('AutoUpdater: run halted after $i of '
            '${candidates.length} subscriptions');
        return false;
      }
      final entry = candidates[i];
      final url = (entry.list as SubscriptionServers).url;
      final reuse = fetchedThisPass[url];
      if (reuse == null && attemptedThisPass.contains(url)) {
        AppLog.I.debug('AutoUpdater: skip ${entry.displayName} — '
            'same URL failed earlier in this pass');
        continue;
      }
      if (_inFlight.contains(url)) continue;
      attemptedThisPass.add(url);
      await _refreshOne(entry, url,
          trigger: trigger,
          autoReload: autoReload,
          reaction: reaction,
          prefetched: reuse,
          onFetched: (f) => fetchedThisPass[url] = f);

      // §603 — перед записью, которая возьмёт готовый ответ того же URL (или
      // будет пропущена), пауза не нужна: к провайдеру она не идёт.
      final nextUrl = i < candidates.length - 1
          ? (candidates[i + 1].list as SubscriptionServers).url
          : null;
      if (nextUrl != null && !attemptedThisPass.contains(nextUrl)) {
        // 10с ± джиттер ±2с — чтобы два app'а не стучали в одну миллисекунду.
        final jitter = Random().nextInt(4000) - 2000;
        await _sleepInterruptibly(
            perSubscriptionDelay + Duration(milliseconds: jitter));
      }
    }
    return true;
  }

  /// Ручной ⟳ всех подписок (`UpdateTrigger.manual`): загрузки параллельно,
  /// без паузы, не больше [manualMaxParallel] одновременно и не больше
  /// [manualMaxPerHost] с одного хоста. Каждый URL грузится один раз
  /// (§603). Применение — по одной, в порядке подписок: запись источников,
  /// префиксы тегов и бюджет узлов зависят от соседних записей, порядок
  /// результата от скорости хостов зависеть не должен.
  ///
  /// §515 — [halt] останавливает проход: загрузки из очереди не стартуют,
  /// ни одна запись после halt не применяется. `false` — проход прерван.
  Future<bool> _runParallel(
    List<SubscriptionEntry> candidates, {
    required UpdateTrigger trigger,
    required bool autoReload,
    required _PassReaction reaction,
    required Map<String, FetchResult> fetchedThisPass,
    required Set<String> attemptedThisPass,
  }) async {
    final limiter = _FetchLimiter(
        maxTotal: manualMaxParallel, maxPerHost: manualMaxPerHost);
    // Загрузка на URL (первая запись этого URL) и пометки строк «загрузка».
    final downloads = <String, Future<FetchResult>>{};
    final marked = <SubscriptionEntry, UiMsg?>{};
    for (final entry in candidates) {
      final list = entry.list as SubscriptionServers;
      final url = list.url;
      // §129 — файловая подписка в сеть не ходит: разбирает свой снапшот.
      if (downloads.containsKey(url) ||
          isFileSubscription(url) ||
          _inFlight.contains(url)) {
        continue;
      }
      final download = limiter.run(subscriptionHostKey(url), () {
        if (_halted) throw const _PassHalted();
        marked[entry] = _subController.markFetching(entry);
        return _subController.fetchSubscriptionBody(list);
      });
      // Ответ может так и не понадобиться (halt, ранний выход записи): без
      // слушателя его ошибка ушла бы в необработанные.
      download.ignore();
      downloads[url] = download;
    }

    try {
      for (var i = 0; i < candidates.length; i++) {
        final entry = candidates[i];
        final url = (entry.list as SubscriptionServers).url;
        final download = attemptedThisPass.contains(url) ? null : downloads[url];
        if (download != null) {
          // Ждём ответ этой записи до применения; ошибка загрузки — дело
          // обычного пути неудачи внутри refreshEntry.
          try {
            await download;
          } catch (_) {}
        }
        // §515 — перед каждой записью.
        if (_halted) {
          AppLog.I.info('AutoUpdater: run halted after $i of '
              '${candidates.length} subscriptions');
          return false;
        }
        final reuse = fetchedThisPass[url];
        if (reuse == null && attemptedThisPass.contains(url)) {
          AppLog.I.debug('AutoUpdater: skip ${entry.displayName} — '
              'same URL failed earlier in this pass');
          continue;
        }
        if (_inFlight.contains(url)) continue;
        attemptedThisPass.add(url);
        await _refreshOne(entry, url,
            trigger: trigger,
            autoReload: autoReload,
            reaction: reaction,
            prefetched: reuse,
            pending: reuse == null ? download : null,
            onFetched: (f) => fetchedThisPass[url] = f);
      }
      return true;
    } finally {
      for (final m in marked.entries) {
        _subController.restoreFetchingStatus(m.key, m.value);
      }
    }
  }

  /// Одна запись прохода: обновить, посчитать неудачу, накопить реакцию.
  Future<void> _refreshOne(
    SubscriptionEntry entry,
    String url, {
    required UpdateTrigger trigger,
    required bool autoReload,
    required _PassReaction reaction,
    FetchResult? prefetched,
    Future<FetchResult>? pending,
    required void Function(FetchResult) onFetched,
  }) async {
    _inFlight.add(url);
    try {
      final compositionChanged = await _subController.refreshEntry(entry,
          trigger: trigger,
          prefetched: prefetched,
          pending: pending,
          // §323 — реакцию применяет проход, один раз в конце.
          reactHere: false,
          onFetched: onFetched);
      final fresh = entry.list;
      if (fresh is SubscriptionServers &&
          fresh.lastUpdateStatus == UpdateStatus.ok) {
        _failCounts.remove(url);
        if (compositionChanged && fresh.enabled) reaction.changed++;
        // §331 (ревью) — реакция ТОЛЬКО при изменившемся составе, как на
        // ручном пути. Без гейта подписка, отдающая тот же список раз в
        // час, гоняла бы пересборку (а в режиме reload — и reload-попытку)
        // на каждом тике впустую.
        // §337 — реакцию берём только с ВКЛЮЧЁННЫХ подписок. Выключенная
        // в конфиг не попадает: её новый состав итоговый конфиг не меняет,
        // пересобирать и (в режиме reload) рвать туннель незачем.
        if (compositionChanged && fresh.enabled) {
          switch (effectiveOnUpdateAction(fresh, autoReload: autoReload)) {
            case SubscriptionOnUpdateAction.reload:
              reaction.reload = true;
              reaction.rebuild = true;
            case SubscriptionOnUpdateAction.rebuild:
              reaction.rebuild = true;
            case SubscriptionOnUpdateAction.none:
              break;
          }
        }
      } else {
        _failCounts[url] = (_failCounts[url] ?? 0) + 1;
        reaction.failed++;
      }
    } catch (e) {
      _failCounts[url] = (_failCounts[url] ?? 0) + 1;
      reaction.failed++;
      AppLog.I.warning('AutoUpdater: ${entry.displayName} fail: $e');
    } finally {
      _inFlight.remove(url);
    }
  }

  /// §515 — пауза между подписками, прерываемая [halt]. Один `Future.delayed`
  /// на 10 с держал окно, в котором переключение пространства уже случилось, а
  /// проход ещё шёл; нарезка по 250 мс сводит реакцию на отмену к четверти
  /// секунды, не меняя суммарной задержки для провайдера.
  static const Duration _sleepSlice = Duration(milliseconds: 250);

  Future<void> _sleepInterruptibly(Duration total) async {
    var left = total;
    while (left > Duration.zero && !_halted) {
      final slice = left < _sleepSlice ? left : _sleepSlice;
      await Future<void>.delayed(slice);
      left -= slice;
    }
  }

  /// §331 — применить реакцию подписки (см. [SubscriptionOnUpdateAction]).
  /// Публичный: ручной ⟳ идёт через `SubscriptionController.updateAt` →
  /// `_fetchEntryByRef`, минуя `maybeUpdateAll`, и зовёт этот метод напрямую.
  ///
  /// No-throw: реакция не должна ронять ни проход апдейтера (он в `unawaited`),
  /// ни UI-обработчик кнопки. Не привязана (тесты, headless) — режимы
  /// деградируют до `none`: ноды на диске свежие, обычный путь догонит.
  Future<void> applyReaction({required bool reload}) async {
    final react = _onUpdateReaction;
    if (react == null) {
      AppLog.I.debug('AutoUpdater: no reaction bound — skip (acts as none)');
      return;
    }
    AppLog.I.info('AutoUpdater: reaction rebuild${reload ? ' + reload' : ''}');
    try {
      await react(reload: reload);
    } catch (e) {
      AppLog.I.warning('AutoUpdater: reaction failed: $e');
    }
  }

  /// §338 — эффективное действие при обновлении подписки. Галка
  /// «автоперезапуск при смене настроек» перекрывает per-subscription выбор
  /// (§323): глобальное «применять всё сразу» строже любого из трёх режимов, и
  /// при включённой галке строка «При обновлении» в подписке скрыта.
  ///
  /// Поле `list.onUpdateAction` при этом НЕ переписывается — выключение галки
  /// возвращает сохранённый выбор юзера.
  static SubscriptionOnUpdateAction effectiveOnUpdateAction(
    SubscriptionServers list, {
    required bool autoReload,
  }) =>
      autoReload
          ? SubscriptionOnUpdateAction.reload
          : list.onUpdateAction;

  bool _shouldUpdate(SubscriptionEntry entry,
      {required bool force,
      bool updateDisabled = false,
      bool background = false}) {
    final list = entry.list;
    if (list is! SubscriptionServers) return false;
    return shouldUpdatePure(
      list: list,
      force: force,
      fails: background
          ? backgroundFails(list, _failCounts[list.url] ?? 0)
          : _failCounts[list.url] ?? 0,
      now: DateTime.now(),
      updateDisabled: updateDisabled,
    );
  }

  /// Pure-function вариант `_shouldUpdate` — testable без SubscriptionController
  /// и системного времени (night T4-1). Та же логика §027: fail-cap,
  /// min-retry, updateIntervalHours. Принимает `now` и `fails` явно.
  static bool shouldUpdatePure({
    required SubscriptionServers list,
    required bool force,
    required int fails,
    required DateTime now,
    bool updateDisabled = false,
  }) {
    // §337 — выключенная подписка обновляется только при снятой галке
    // «Update disabled subscriptions». Гейт стоит ВЫШЕ `force` намеренно:
    // restore-backup и «обновить все» не должны размораживать выключенные,
    // если юзер галку не ставил.
    if (!list.enabled && !updateDisabled) return false;

    // Fail-cap: после 5 фейлов подписка замораживается до следующего app start.
    if (!force && fails >= maxFailsPerSession) return false;

    if (force) return true;

    // §129/§685 — действующий интервал ≤ 0 = «не обновлять автоматически»
    // (`-1` пользователя, файловые подписки, сервер прислал 0). Ручной Update
    // (force) выше уже вернул true; авто-триггеры подписку пропускают.
    final hours = effectiveUpdateIntervalHours(
        list.updateIntervalHours, list.meta?.updateIntervalHours);
    if (hours <= 0) return false;

    // Min-retry: не пытаться чаще 15 мин, даже если `updateIntervalHours`
    // прошёл. Защищает от fail-шторма на каждом триггере.
    final lastTry = list.lastUpdateAttempt;
    if (lastTry != null && now.difference(lastTry) < minRetryInterval) {
      return false;
    }

    // Основное: пора по успешному времени?
    final lastOk = list.lastUpdated;
    if (lastOk == null) return true;
    final interval = Duration(hours: hours);
    return now.difference(lastOk) >= interval;
  }
}

/// 027F — предел неудач для прохода без окна. Счётчик в памяти у каждого
/// фонового запуска начинается с нуля, поэтому решает сохранённый
/// `consecutiveFails` (сбрасывается первым успехом и ручным обновлением):
/// подписка, упавшая 5 раз подряд, в фоне не запрашивается, пока окно не
/// обновит её успешно или человек не нажмёт ⟳.
int backgroundFails(SubscriptionServers list, int inMemory) =>
    list.consecutiveFails > inMemory ? list.consecutiveFails : inMemory;

/// 027F — ближайший момент, когда автоматический проход возьмёт подписку
/// [list], или `null` — автоматически её не возьмёт никогда (выключена без
/// галки «обновлять выключенные», интервал ≤ 0, предел неудач). Те же
/// правила, что у [AutoUpdater.shouldUpdatePure]: `shouldUpdatePure(now: t)`
/// истинно ровно при `t >= nextAutoUpdateAt`.
DateTime? nextAutoUpdateAt(
  SubscriptionServers list, {
  bool updateDisabled = false,
}) {
  if (!list.enabled && !updateDisabled) return null;
  if (backgroundFails(list, 0) >= AutoUpdater.maxFailsPerSession) return null;
  final hours = effectiveUpdateIntervalHours(
      list.updateIntervalHours, list.meta?.updateIntervalHours);
  if (hours <= 0) return null;
  final lastOk = list.lastUpdated;
  var due = lastOk == null
      ? DateTime.fromMillisecondsSinceEpoch(0)
      : lastOk.add(Duration(hours: hours));
  final lastTry = list.lastUpdateAttempt;
  if (lastTry != null) {
    final retry = lastTry.add(AutoUpdater.minRetryInterval);
    if (retry.isAfter(due)) due = retry;
  }
  return due;
}

/// Реакция `onUpdateAction`, накопленная за проход (§323): применяется один
/// раз в конце. `reload` побеждает `rebuild`.
class _PassReaction {
  bool rebuild = false;
  bool reload = false;
  // 801 — итог прохода для всплывашки ручного ⟳.
  int changed = 0;
  int failed = 0;
}

/// 801 — итог последнего завершённого прохода: сколько подписок сменили
/// состав и сколько не загрузилось. Читает экран Servers после ручного ⟳.
class UpdatePassSummary {
  final int changed;
  final int failed;
  const UpdatePassSummary({this.changed = 0, this.failed = 0});
}

/// Загрузка из очереди не стартовала: проход остановлен [AutoUpdater.halt].
class _PassHalted implements Exception {
  const _PassHalted();
  @override
  String toString() => 'subscription update pass halted';
}

/// Хост подписки для лимита одновременных загрузок: host из URL без порта и
/// пути, в нижнем регистре. Без хоста — сам URL (такой источник ни с кем
/// лимит не делит).
@visibleForTesting
String subscriptionHostKey(String url) {
  final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  return host.isEmpty ? url : host;
}

/// Одна очередь с двумя лимитами: всего [maxTotal] и [maxPerHost] на хост.
/// Освободившийся слот берёт первая в очереди загрузка, чей хост ещё не
/// упёрся в лимит: десять подписок одного хоста не держат общие слоты, пока
/// подписки других хостов ждут.
class _FetchLimiter {
  _FetchLimiter({required this.maxTotal, required this.maxPerHost});

  final int maxTotal;
  final int maxPerHost;
  int _active = 0;
  final Map<String, int> _perHost = {};
  final List<({String host, Completer<void> start})> _queue = [];

  Future<T> run<T>(String host, Future<T> Function() task) async {
    final start = Completer<void>();
    _queue.add((host: host, start: start));
    _pump();
    await start.future;
    try {
      return await task();
    } finally {
      _active--;
      _perHost[host] = _perHost[host]! - 1;
      _pump();
    }
  }

  void _pump() {
    var i = 0;
    while (_active < maxTotal && i < _queue.length) {
      final next = _queue[i];
      if ((_perHost[next.host] ?? 0) >= maxPerHost) {
        i++;
        continue;
      }
      _queue.removeAt(i);
      _active++;
      _perHost[next.host] = (_perHost[next.host] ?? 0) + 1;
      next.start.complete();
    }
  }
}
