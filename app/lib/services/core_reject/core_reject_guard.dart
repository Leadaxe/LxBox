/// Фича 478 — автомат страховки «узел, который не приняло ядро, выключается
/// сам». Дерево ветвлений — раздел 3 спеки, дословно:
///
/// ```
/// Start
/// └─ реальный старт ядра (первый, сигнальный)
///    ├─ принято → VPN поднят → конец
///    └─ отказ
///       ├─ ошибка не про узел / без тега / тег не сопоставился → ошибка → конец
///       └─ ошибка называет узел → выключить узел + причина
///          └─ цикл check (тихо, без туннеля): пересобрать конфиг → checkConfig
///             ├─ назван узел → выключить + причина → следующий круг
///             │  └─ после 10 кругов → диалог
///             │     ├─ Keep checking → следующий круг, дальше без предела
///             │     └─ Stop → конец, VPN не поднят, выключенные остаются
///             ├─ ошибка не про узел / тот же узел повторно → ошибка → конец
///             └─ чисто → реальный старт ядра (второй, финальный)
///                ├─ принято → VPN поднят → плашка «выключено N» → конец
///                └─ отказ → ошибка → конец
///                   (названный узел выключается, но третьего старта нет)
/// ```
///
/// Реальных стартов на одно нажатие — ДВА: сигнальный и финальный. Цикл
/// конечен по построению: каждый круг выключает один НОВЫЙ узел; круг, на
/// котором выключить нечего (или назван уже выключенный узел), цикл прерывает
/// (PARSING_PRINCIPLES §9.5 запрет 3).
///
/// «Тот же узел» — по [CoreRejectNodeRef] (§503), а НЕ по строке тега: тег —
/// координата сборки и между кругами не стабилен. Два узла-тёзки получают
/// `Dup` и `Dup #2`; стоит выключить первого, и пересборка отдаёт второму
/// литеральный `Dup` — по тегу это выглядело бы как «тот же тег повторно», и
/// цикл обрывался бы на втором же негодном (ревью после v2.25.1, H1).
///
/// Автомат чистый: ядро, сборка конфига и хранение приходят в него
/// интерфейсом [CoreRejectHost]. Ни туннеля, ни контроллеров он не знает —
/// поэтому его целиком закрывают юниты на поддельном клиенте.
library;

import '../../models/core_reject_verdict.dart';
import '../../models/source_chain.dart' show kChainOutboundType;
import 'core_error_parse.dart';
import 'core_reject_chain.dart';

/// Предел кругов, после которого автомат спрашивает человека (решение
/// владельца: подписка на 500 узлов с пачкой негодных — норма, но длинный
/// старт решает человек). Число подставляется в текст диалога.
const kCoreRejectRoundLimit = 10;

/// Ответ человека на диалог предела.
enum CoreRejectPrompt {
  /// Остановить: VPN не поднимается, выключенные остаются выключенными.
  stop,

  /// Проверять дальше — предел снимается до конца этого Start.
  keepChecking,
}

/// Фаза автомата — её отдаёт Debug API и по ней UI рисует кнопку Start.
enum CoreRejectPhase {
  /// Страховка не работает.
  idle,

  /// Идёт первый (сигнальный) реальный старт.
  signalStart,

  /// Тихий цикл `checkConfig` без туннеля.
  checking,

  /// Висит вопрос человеку после предела кругов.
  awaitingPrompt,

  /// Идёт второй (финальный) реальный старт.
  finalStart,

  /// Автомат отработал.
  done,
}

/// Чем кончился прогон.
enum CoreRejectOutcome {
  /// Ядро приняло конфиг, VPN поднят. Ни одного узла не выключено.
  startedClean,

  /// VPN поднят, но по дороге выключено [CoreRejectRun.disabled] узлов —
  /// показать плашку.
  startedWithDisabled,

  /// Ошибка, как сейчас: не про узел, тег не сопоставился, тот же узел
  /// назван повторно, либо отказ финального старта. Текст — [CoreRejectRun.error].
  failed,

  /// Человек нажал Stop. VPN не поднят, выключенные остаются выключенными.
  stoppedByUser,
}

/// Один выключенный узел прогона — для плашки и Debug API.
final class DisabledNode {
  const DisabledNode({required this.tag, required this.reason, this.ref});

  /// Финальный тег собранного конфига, который назвало ядро.
  final String tag;

  /// Дословный текст ядра без префикса — он же `params.reason` вердикта.
  final String reason;

  /// Источник и ключ узла в хранилище (§503); `null` у старых прогонов.
  final CoreRejectNodeRef? ref;

  /// Выключена цепочка, а не сервер.
  bool get isChain => ref?.sourceId == kRejectedChainSource;

  Map<String, dynamic> toJson() => {
    'tag': tag,
    'reason': reason,
    if (ref != null) ...ref!.toParams(),
  };

  @override
  String toString() => 'DisabledNode($tag: $reason)';
}

/// Итог прогона.
final class CoreRejectRun {
  const CoreRejectRun({
    required this.outcome,
    this.disabled = const [],
    this.error = '',
    this.rounds = 0,
    this.rebuildFailed = false,
  });

  final CoreRejectOutcome outcome;

  /// Узлы, выключенные ЭТИМ прогоном, в порядке отказов ядра.
  final List<DisabledNode> disabled;

  /// Текст ошибки для показа человеку; пусто у успеха.
  final String error;

  /// Сколько кругов `checkConfig` отработано.
  final int rounds;

  /// Задача 791 ч. 7 — круг `checkConfig` не начался: пересобрать конфиг
  /// после выключения узла не удалось ([CoreRejectHost.rebuild] вернул
  /// `null`). Тогда [outcome] — [CoreRejectOutcome.failed] без текста.
  final bool rebuildFailed;

  bool get started =>
      outcome == CoreRejectOutcome.startedClean ||
      outcome == CoreRejectOutcome.startedWithDisabled;
}

/// Исход одной попытки ядра — реального старта либо `checkConfig`.
final class CoreAttempt {
  const CoreAttempt.accepted() : ok = true, error = '', bridgeDown = false;

  const CoreAttempt.rejected(this.error) : ok = false, bridgeDown = false;

  /// Моста нет (юнит, старый native, таймаут): ответить нечем. Автомат
  /// деградирует консервативно — обычная ошибка, без автоматики.
  const CoreAttempt.unavailable() : ok = false, error = '', bridgeDown = true;

  final bool ok;
  final String error;
  final bool bridgeDown;
}

/// Один пересобранный конфиг: текст для ядра и теги для сопоставления.
final class RebuiltConfig {
  /// Только набор тегов, без порядка массивов: форма декодирования (§653)
  /// узла по такому конфигу не назовёт.
  RebuiltConfig({required this.configJson, required Set<String> tags})
    : configTags = CoreConfigTags(all: tags);

  /// Набор тегов вместе с порядком `outbounds[]`/`endpoints[]` (§653).
  const RebuiltConfig.withConfigTags({
    required this.configJson,
    required this.configTags,
  });

  final String configJson;

  /// Теги собранного конфига: финальные (против них проверяются кандидаты
  /// разбора, PARSING_PRINCIPLES §9.2 шаг 3) и записи в порядке массивов
  /// (индекс формы декодирования → тег, §653).
  final CoreConfigTags configTags;

  /// Финальные теги собранного конфига.
  Set<String> get tags => configTags.all;
}

/// Всё, что автомату нужно снаружи. Реализуется контроллером; в тестах —
/// поддельным клиентом ядра.
abstract interface class CoreRejectHost {
  /// Реальный старт ядра. Результат — принято/отказ с текстом.
  Future<CoreAttempt> realStart();

  /// Пересобрать конфиг из текущего состояния (узлы уже выключены) и отдать
  /// его текст вместе с финальными тегами.
  Future<RebuiltConfig?> rebuild();

  /// Тихая проверка ядром без туннеля (`Libbox.checkConfig`).
  Future<CoreAttempt> check(String configJson);

  /// Выключить узел или цепочку с тегом [tag] и записать рядом вердикт
  /// [reason].
  /// `null` — узла по этому тегу нет (служебная запись приложения) либо
  /// выключить его нечем: автоматики нет, цикл прерывается.
  Future<CoreRejectNodeRef?> disableNode(String tag, String reason);

  /// Спросить человека после предела кругов. Реализация без UI (§428,
  /// сторож, плитка QS) возвращает [CoreRejectPrompt.stop] — диалога там
  /// нет, и предел остаётся пределом.
  Future<CoreRejectPrompt> askKeepChecking(int disabledCount);

  /// Уведомить о смене фазы: кнопка Start, плашка и Debug API. Выключенные
  /// отдаются СПИСКОМ, а не счётчиком — Debug API показывает теги с
  /// причинами, и по числу их не восстановить.
  void onProgress(
    CoreRejectPhase phase,
    int round, {
    List<DisabledNode> disabledNodes,
  });
}

/// Прогон страховки на одно нажатие Start.
final class CoreRejectGuard {
  CoreRejectGuard(this._host, {this.roundLimit = kCoreRejectRoundLimit});

  final CoreRejectHost _host;
  final int roundLimit;

  final _disabled = <DisabledNode>[];

  /// Узлы, уже выключенные этим прогоном, — по идентичности (§503), не по
  /// тегу: тег между кругами переезжает к тёзке.
  final _seenRefs = <CoreRejectNodeRef>{};
  var _phase = CoreRejectPhase.idle;
  var _round = 0;
  var _unlimited = false;
  var _cancelled = false;

  /// Последний текст отказа ядра этого прогона — сигнального старта или
  /// круга `checkConfig` (задача 791 ч. 7: Stop на пределе кругов).
  var _lastCoreError = '';

  CoreRejectPhase get phase => _phase;
  int get round => _round;
  List<DisabledNode> get disabled => List.unmodifiable(_disabled);

  /// Отмена доступна всегда (спека раздел 3). Круг доигрывает до конца, но
  /// следующий не начинается.
  void cancel() => _cancelled = true;

  void _to(CoreRejectPhase p) {
    _phase = p;
    _host.onProgress(p, _round, disabledNodes: List.unmodifiable(_disabled));
  }

  CoreRejectRun _finish(
    CoreRejectOutcome outcome, {
    String error = '',
    bool rebuildFailed = false,
  }) {
    _to(CoreRejectPhase.done);
    return CoreRejectRun(
      outcome: outcome,
      disabled: List.unmodifiable(_disabled),
      error: error,
      rounds: _round,
      rebuildFailed: rebuildFailed,
    );
  }

  Future<CoreRejectRun> run() async {
    // ── реальный старт ядра (первый, сигнальный) ────────────────────────
    _to(CoreRejectPhase.signalStart);
    final first = await _host.realStart();
    if (first.ok) return _finish(CoreRejectOutcome.startedClean);
    if (first.bridgeDown) return _finish(CoreRejectOutcome.failed);

    _lastCoreError = first.error;
    // Ошибка называет узел?
    final hit = await _consume(first.error);
    if (hit == null) {
      return _finish(CoreRejectOutcome.failed, error: first.error);
    }

    final stopped = await _checkLoop();
    if (stopped != null) return stopped;

    // ── реальный старт ядра (второй, финальный) ─────────────────────────
    if (_cancelled) return _finish(CoreRejectOutcome.stoppedByUser);
    _to(CoreRejectPhase.finalStart);
    final last = await _host.realStart();
    if (last.ok) {
      return _finish(
        _disabled.isEmpty
            ? CoreRejectOutcome.startedClean
            : CoreRejectOutcome.startedWithDisabled,
      );
    }
    // Редкая ошибка, которую check пропускает, а старт ловит: названный узел
    // тоже выключается с причиной, но ТРЕТЬЕГО старта нет — следующее
    // нажатие Start начнёт заново и уже пройдёт дальше.
    if (!last.bridgeDown) await _consume(last.error);
    return _finish(CoreRejectOutcome.failed, error: last.error);
  }

  /// Тихий цикл `checkConfig` после первого отказа, узел которого уже
  /// выключен. `null` — конфиг чист (или проверять нечем): можно поднимать
  /// ядро; иначе — итог прогона.
  Future<CoreRejectRun?> _checkLoop() async {
    _to(CoreRejectPhase.checking);
    while (true) {
      if (_cancelled) return _finish(CoreRejectOutcome.stoppedByUser);

      // Предел: спросить человека. `Keep checking` снимает предел до конца
      // этого Start; `Stop` — конец, VPN не поднят.
      if (!_unlimited && _round >= roundLimit) {
        _to(CoreRejectPhase.awaitingPrompt);
        // Число в диалоге — ИЗ КОНСТАНТЫ ПРЕДЕЛА (спека раздел 3): тексты
        // владельца говорят «10 servers disabled», и счётчик выключенных
        // (на единицу больше — узел сигнального старта) их бы расходил.
        final answer = await _host.askKeepChecking(roundLimit);
        if (answer == CoreRejectPrompt.stop) {
          // Задача 791 ч. 7 — ответ Stop: человеку показывают последний
          // отказ ядра. Отмена кнопкой (в т.ч. пока висит вопрос) — другое
          // действие, без текста.
          return _finish(
            CoreRejectOutcome.stoppedByUser,
            error: _cancelled ? '' : _lastCoreError,
          );
        }
        _unlimited = true;
        _to(CoreRejectPhase.checking);
      }

      final built = await _host.rebuild();
      if (built == null) {
        // Пересобрать нечем — дальше проверять нечего.
        return _finish(CoreRejectOutcome.failed, rebuildFailed: true);
      }

      _round++;
      final verdict = await _host.check(built.configJson);
      _host.onProgress(
        CoreRejectPhase.checking,
        _round,
        disabledNodes: List.unmodifiable(_disabled),
      );

      if (_cancelled) return _finish(CoreRejectOutcome.stoppedByUser);

      if (verdict.ok) break; // чисто

      if (verdict.bridgeDown) {
        // Моста нет: проверять нечем. Финальный старт всё равно даём —
        // узлы уже выключены, и ядро скажет своё слово само.
        break;
      }

      _lastCoreError = verdict.error;
      final next = await _consume(verdict.error, sent: built);
      if (next == null) {
        return _finish(CoreRejectOutcome.failed, error: verdict.error);
      }
    }
    return null;
  }

  /// Задача 818 — перезапуск живого VPN. Ядро уже отказало конфигу на
  /// проверке перед перезапуском ([firstError]); реального старта тут нет:
  /// работающий экземпляр не трогается, пока конфиг не станет чистым. Дерево
  /// то же, что у Start, без сигнального и финального стартов: узел из
  /// [firstError] выключается, дальше тот же тихий цикл с тем же пределом.
  /// [CoreRejectOutcome.startedWithDisabled] — конфиг чист и сохранён,
  /// перезапуск за вызывающим; [CoreRejectOutcome.failed] — как раньше,
  /// перезапуска нет.
  Future<CoreRejectRun> runAfterRefusal(String firstError) async {
    _to(CoreRejectPhase.checking);
    _lastCoreError = firstError;
    final hit = await _consume(firstError, checked: true);
    if (hit == null) {
      return _finish(CoreRejectOutcome.failed, error: firstError);
    }
    final stopped = await _checkLoop();
    if (stopped != null) return stopped;
    if (_cancelled) return _finish(CoreRejectOutcome.stoppedByUser);
    return _finish(CoreRejectOutcome.startedWithDisabled);
  }

  /// Разобрать строку отказа и выключить названный узел.
  ///
  /// `null` — автоматики нет: ошибка не про узел, тег не сопоставился, узел
  /// назван ПОВТОРНО (PARSING_PRINCIPLES §9.5 запрет 3 — иначе цикл перестаёт быть
  /// конечным) либо выключить узел нечем.
  ///
  /// Повтор судится по [CoreRejectNodeRef], который отдаёт `disableNode`, —
  /// после выключения, потому что узел за тегом знает только хост. Повторный
  /// `disableNode` того же узла безвреден: вердикт замещается тем же
  /// (`upsertVerdict`), а цикл тут же прерывается.
  /// [sent] — отвергнутый конфиг; у сигнального старта своего нет — берём его
  /// пересборкой (узлы ещё не выключены, конфиг тот же). [checked] — отказ дала
  /// проверка ядром, а не работающая служба.
  Future<DisabledNode?> _consume(
    String error, {
    RebuiltConfig? sent,
    bool checked = false,
  }) async {
    final built = sent ?? await _host.rebuild();
    if (built == null) return null;
    final named = parseCoreRejection(error, built.configTags);
    if (named == null) return null;
    final hit = await _blame(named, built, checked: checked || sent != null);
    final ref = await _host.disableNode(hit.tag, hit.reason);
    if (ref == null) return null;
    if (!_seenRefs.add(ref)) return null; // тот же узел повторно
    final d = DisabledNode(tag: hit.tag, reason: hit.reason, ref: ref);
    _disabled.add(d);
    _host.onProgress(
      _phase,
      _round,
      disabledNodes: List.unmodifiable(_disabled),
    );
    return d;
  }

  /// Кто виноват: сам узел или цепочка, которая его переписывает
  /// ([chainOver]). Ядро спрашивают о том же конфиге без цепочки: узел отвергнут
  /// снова — дело в нём, иначе в ней. Отказ службы ([checked] `false`) одного
  /// `detour` цепочки обвинению мало — нужен `rewrite` для типа узла; он же
  /// решает, когда спросить нечем.
  Future<CoreRejection> _blame(
    CoreRejection hit,
    RebuiltConfig built, {
    required bool checked,
  }) async {
    if (hit.type == kChainOutboundType) return hit;
    final over = chainOver(built.configJson, hit.tag);
    if (over == null || !checked && !over.rewrites) return hit;
    final clean = withoutChain(built.configJson, over.chain);
    final verdict = await _host.check(clean);
    if (verdict.bridgeDown) {
      if (!over.rewrites) return hit;
    } else if (!verdict.ok) {
      final again = parseCoreRejection(verdict.error,
          CoreConfigTags.fromConfigJson(clean, all: built.tags));
      if (again?.tag == hit.tag) return hit;
    }
    return CoreRejection(
      kind: 'outbound',
      index: -1,
      type: kChainOutboundType,
      tag: over.chain,
      reason: '${hit.tag}: ${hit.reason}',
    );
  }
}
