import 'dart:async';

import 'package:flutter/material.dart';

import '../controllers/subscription_controller.dart';
import '../services/l10n/locale_controller.dart';
import '../services/outside_edits.dart';
import '../services/settings_storage.dart';

/// §085 R4 / §076 / §107 — общая lazy write-on-exit машинерия для
/// editing-экранов.
///
/// **Контракт §107** (staging):
/// - [markDirty] вызывается **синхронно** на каждую mutation — ставит
///   `configDirty=true` сразу и стартует [stageChanges]: буфер экрана
///   уезжает в in-memory `SettingsStorage._cache` в ближайших микротасках
///   (заведомо до следующего жеста юзера). Любой читатель — rebuild на
///   возврате к home, гейт на Start, bootstrap — видит свежие данные, не
///   дожидаясь dispose.
/// - Дисковая запись deferred до `dispose()` (Navigator.pop) или
///   `AppLifecycleState.paused` (app backgrounded) — один атомарный
///   `SettingsStorage.flushToDisk()` (§072).
/// - `configDirty` **не** сбрасывается здесь — его очищает успешный rebuild.
///
/// История: §076 предполагал, что flush-on-dispose успевает раньше, чем
/// home-handler прочитает storage. Предпосылка была неверна — `didPop`
/// стреляет в момент pop'а, а dispose — после exit-анимации (~300 мс
/// позже); конфиг собирался из состояния «до последней правки»
/// (см. docs/spec/tasks/107).
///
/// Применение:
/// ```dart
/// class _FooState extends State<Foo>
///     with WidgetsBindingObserver, LazyPersistMixin<Foo> {
///   @override
///   SubscriptionController get lazyController => widget.subController;
///   @override
///   Future<void> stageChanges() async {
///     await SettingsStorage.saveX(_cfg, flush: false);
///   }
///   // на mutation: markDirty();
/// }
/// ```
mixin LazyPersistMixin<T extends StatefulWidget>
    on State<T>, WidgetsBindingObserver {
  bool _lazyPending = false;

  /// §338 — staging-future последней мутации. `_flush` ждёт ЕГО, а не зовёт
  /// [stageChanges] заново: typed-саверы внутри staging зовут
  /// `markConfigDirty`, и повторный вызов на dispose ПЕРЕподнимал флаг уже
  /// после того, как rebuild на возврате к home его погасил. Гонка: быстрая
  /// пересборка (< ~300мс exit-анимации) успевала сбросить флаг ДО flush'а —
  /// и синяя плашка оставалась висеть при актуальном конфиге. Медленная —
  /// затирала подъём, потому баг стрелял «иногда».
  Future<void>? _stagingInFlight;

  /// True если есть не записанные на диск изменения (для тестов / условной
  /// логики).
  bool get hasPendingChanges => _lazyPending;

  /// Разделы хранилища, которые пишет [stageChanges]. Пусто — экран пишет как
  /// есть, без сверки с правками мимо него.
  List<String> get stagedSections => const [];

  /// Перечитать буферы экрана из хранилища: настройки сменили мимо экрана.
  /// Перед заменой буферов — проверить [rereadOutdated].
  Future<void> rereadBuffers() async {}

  /// Правки буфера: сколько сделано, сколько записано и с какой начато
  /// перечитывание.
  int _edits = 0;
  int _staged = 0;
  int _rereadAt = 0;
  bool _rereading = false;

  /// Пока перечитывали, человек поправил буфер: заменять его нельзя, его
  /// правка ляжет на свежие настройки сама.
  bool get rereadOutdated => _edits != _rereadAt;

  /// Буферы читаются заново с этого места.
  @protected
  void beginReread() {
    if (!_rereading) _rereadAt = _edits;
  }

  /// Перечитать буферы, в которых записаны правки до [edits] включительно.
  Future<void> _reread(int edits) async {
    _rereadAt = edits;
    _rereading = true;
    try {
      if (mounted && !rereadOutdated) await rereadBuffers();
    } finally {
      _rereading = false;
    }
  }

  /// Запись последней правки, вместе со сверкой.
  Future<void>? get staging => _stagingInFlight;

  /// Записанное, с которым экран показан: от него считается правка человека.
  Map<String, Object?>? _stored;

  /// То же для окна поверх экрана: взять при открытии и отдать в [markDirty]
  /// вместе с его правкой, она могла начаться со старой записи.
  Map<String, Object?>? get storedNow => _stored;

  /// Буферы экрана прочитаны из хранилища; [only] — только эти разделы.
  /// [read] — разделы, снятые [readStored] перед чтением буферов.
  Future<void> rememberStored(
      {List<String>? only, Map<String, Object?>? read}) async {
    if (stagedSections.isEmpty) return;
    final now = read ?? await SettingsStorage.sections(only ?? stagedSections);
    _stored = only == null ? now : {...?_stored, ...now};
  }

  Future<Map<String, Object?>> readStored() =>
      SettingsStorage.sections(stagedSections);

  Future<void> _turn = Future.value();
  int _turns = 0;

  /// Записи и перечитывания идут по одной.
  Future<void> _inTurn(Future<void> Function() body) {
    final before = _turns++ == 0 ? null : _turn;
    return _turn = () async {
      try {
        if (before != null) {
          try {
            await before;
          } catch (_) {
            // О сбое знает тот, кто его ждёт.
          }
        }
        await body();
      } finally {
        _turns--;
      }
    }();
  }

  /// Записать правку экрана [write] поверх свежих настроек.
  Future<void> stageOver(Future<void> Function() write,
          {Map<String, Object?>? since}) =>
      _inTurn(() async {
        final base = since ?? _stored;
        if (stagedSections.isEmpty || base == null) {
          final edits = _edits;
          await write();
          _staged = edits;
          return;
        }
        final theirs = await SettingsStorage.sections(stagedSections);
        final edits = _edits;
        await write();
        _staged = edits;
        final mine = await SettingsStorage.sections(stagedSections);
        if (sameStored(base, theirs)) {
          _stored = mine;
          return;
        }
        final lost = <String>[];
        final merged = mergeSections(base, mine, theirs,
            onLost: (r) => lost.add('${r['name'] ?? r['label'] ?? r['tag']}'));
        if (!sameStored(merged, mine)) {
          await SettingsStorage.putSections(merged);
          _stored = merged;
          await _reread(edits);
          if (rereadOutdated) _stored = mine;
        } else {
          _stored = mine;
        }
        lost.forEach(tellGone);
      });

  bool _followSoon = false;

  /// Настройки записал кто угодно, и этот экран тоже: свою запись
  /// [followOutside] узнаёт по [_stored] и ничего не делает.
  void _onWritten() {
    if (_followSoon) return;
    _followSoon = true;
    scheduleMicrotask(() {
      _followSoon = false;
      if (!mounted || _stored == null) return;
      // Идёт своя запись: сверка встанет за ней.
      if (_turns == 0 && _listInHand) {
        _followLater = true;
      } else if (_turns == 0 && _dropping) {
        Timer(_drop, () => unawaited(followOutside()));
      } else {
        unawaited(followOutside());
      }
    });
  }

  bool _followLater = false;
  bool _listInHand = false;
  DateTime? _releasedAt;

  /// Отпущенная строка ещё едет на место, и новый порядок придёт номерами
  /// прежнего списка.
  static const _drop = Duration(milliseconds: 400);
  bool get _dropping =>
      _releasedAt != null && DateTime.now().difference(_releasedAt!) < _drop;

  /// Строку списка тащат: пока её держат, список не меняется.
  set listInHand(bool v) {
    _listInHand = v;
    if (v) return;
    _releasedAt = DateTime.now();
    if (!_followLater) return;
    _followLater = false;
    Timer(_drop, () => unawaited(followOutside()));
  }

  /// Настройки сменили мимо экрана — показать их.
  ///
  /// Есть незаписанная правка — ничего: её запись встала следом и сведёт обе.
  Future<void> followOutside() => _inTurn(() async {
        final base = _stored;
        final edits = _edits;
        if (!mounted || base == null || edits != _staged) return;
        final now = await SettingsStorage.sections(stagedSections);
        if (sameStored(base, now) || !mounted) return;
        await _reread(edits);
        _stored = rereadOutdated ? base : now;
      });

  /// Правка записи, которой больше нет: не сохранена.
  void tellGone(String name) {
    if (mounted) tellRecordGone(context, name);
  }

  /// Controller, чей `configDirty` помечается на mutation.
  SubscriptionController get lazyController;

  /// Screen-specific staging (§107): переносит локальный буфер экрана в
  /// in-memory `SettingsStorage._cache` через `setX(..., flush: false)` —
  /// без диска. Вызывается mixin'ом на каждую mutation ([markDirty]) и ещё
  /// раз перед дисковым flush'ем (safety-net, идемпотентно).
  Future<void> stageChanges();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (stagedSections.isNotEmpty) {
      SettingsStorage.configWrites.addListener(_onWritten);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SettingsStorage.configWrites.removeListener(_onWritten);
    // write-on-exit: Navigator.pop → dispose → flush. dispose не await'ит —
    // unawaited; write атомарен (§072), corrupt-state невозможен.
    if (_lazyPending) unawaited(_flush());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // safety-net: app backgrounded → flush (OS может убить process). Только
    // `paused` — `inactive` слишком часто (transient).
    if (state == AppLifecycleState.paused && _lazyPending) {
      unawaited(_flush());
    }
  }

  /// Sync mark на каждую mutation: pending + `configDirty` сразу; staging
  /// буфера в `_cache` стартует тут же (без диска).
  ///
  /// [since] — [storedNow] на момент, когда открыли окно с этой правкой.
  void markDirty({Map<String, Object?>? since}) {
    SettingsStorage.editObserver?.call();
    _edits++;
    _lazyPending = true;
    lazyController.configDirty = true; // sync — race-safe для home observer
    _stagingInFlight = stageOver(stageChanges, since: since);
    unawaited(_stagingInFlight);
  }

  /// Запись на диск сейчас, не дожидаясь ухода с экрана: для явного Save
  /// во вложенном редакторе (окно правила) — человек нажал Save и остался
  /// на экране; убитый до ухода процесс не должен терять сохранённое.
  /// Нет несохранённого — ничего не делает.
  Future<void> flushNow() => _flush();

  Future<void> _flush() async {
    if (!_lazyPending) return; // idempotent: already flushed
    _lazyPending = false;
    // §338 — дождаться последнего staging'а, НЕ перезапуская его: данные в
    // `_cache` кладёт мутация, здесь нужна только гарантия завершения перед
    // дисковым flush'ем. Повторный stageChanges() снова поднял бы configDirty
    // через typed-саверы (см. поле [_stagingInFlight]).
    await _stagingInFlight;
    await SettingsStorage.flushToDisk();
  }
}

/// Правили запись, которой в настройках уже нет: правка не сохранена.
void tellRecordGone(BuildContext context, String name) =>
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(getLocalText.s(
                "“%s” was deleted. The change is not saved.", name))));
