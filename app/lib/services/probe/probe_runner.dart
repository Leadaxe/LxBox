import 'dart:async';

import '../../models/core_reject_verdict.dart';
import '../../models/node_spec.dart';
import '../../models/node_warning.dart';
import '../../models/tls_policy.dart';
import '../../vpn/box_vpn_client.dart';
import '../../vpn/cc_channel.dart';
import '../app_log.dart';
import '../settings_storage.dart';
import '../builder/core_chain_capability.dart';
import '../core_reject/core_error_parse.dart';
import 'probe_config.dart';
import 'probe_detour.dart';
import 'probe_lifecycle.dart';

/// §236 — маркер, что тест не запустился из-за активного VPN. UI ловит его
/// (равенством) и показывает попап-гейт с кнопкой Stop VPN вместо ошибки.
/// Не человеко-читаемый текст: наружу как сообщение не идёт.
const kProbeVpnRunning = '__vpn_running__';

/// §723 — сколько узлов прогон вынимает по отказу ядра на старте пробы.
/// Каждый вынутый узел — ещё один `probeStart`; предел не даёт списку из
/// сплошь негодных узлов превратить пинг в десятки перезапусков.
const kProbeMaxCoreRejects = 16;

/// §723 — префикс текста вердикта узла, который отвергло ядро.
const kProbeCoreRejectedPrefix = 'core rejected: ';

/// §236 — вердикт теста одного члена папки.
enum ProbeStatus {
  /// Тест ещё не дошёл (или отменён до старта).
  pending,

  /// Успех: [ProbeResult.delayMs] валиден (0мс — тоже успех, Variant B).
  ok,

  /// Ядро вернуло ошибку/таймаут — нода недоступна.
  failed,

  /// raw члена не парсится (нода битая) — тесту не подлежит.
  broken,

  /// emit ноды упал — конфиг из неё не собрать.
  invalid,

  /// §336 — узел-группа (§322): своего замера нет, члены тестируются
  /// поштучно. Не ошибка — нейтральный вердикт.
  group,

  /// Узел WARP с помощником (`handshake_detour`), которого в пробе нет: без
  /// VPN не проверяется. Не ошибка — нейтральный вердикт.
  needsVpn,
}

class ProbeResult {
  const ProbeResult(this.status, {this.delayMs = 0, this.message = ''});

  final ProbeStatus status;
  final int delayMs;
  final String message;
}

/// §236/§296 — прогон теста по списку нод (общий для всей подсистемы
/// ServerList: папки/подписки/серверы).
///
/// Тест возможен только при выключенном VPN: probe-сессия — временный
/// CommandServer без tun (два CommandServer на процесс невозможны). При живом
/// туннеле `probeStart` вернёт «VPN is running…» → возвращаем [kProbeVpnRunning],
/// UI показывает гейт-попап (Stop VPN). Через боевое ядро НЕ тестируем: замер
/// шёл бы поверх активного детура/цепочки, а не по чистой ноде, и выключенные
/// ноды выпадали бы из конфига — вводило в заблуждение (§236 UI-rework).
class ProbeRunner {
  /// §713 — `concurrency` задаёт параллельность прогона напрямую (тесты,
  /// Debug API); без него берётся `SettingsStorage.getPingConcurrency()`.
  ProbeRunner({CcChannel? cc, int? concurrency})
      : _cc = cc ?? CcChannel.instance,
        _concurrencyOverride = concurrency;

  final int? _concurrencyOverride;

  final CcChannel _cc;
  bool _cancelled = false;

  /// §669 — владелец текущей probe-сессии этого прогона (0 — сессии нет).
  /// Все probe-вызовы несут его: `finally` старого прогона не закроет сессию,
  /// которую уже поднял новый.
  int _runId = 0;

  /// Конкурентность пула: ядро меряет по одной ноде synchronous+stateless
  /// (SPEC 014), мультиплекс на одном клиенте — как mass-ping §209.
  /// §713 — значение общее с mass ping (`ping_options.concurrency`, дефолт
  /// 10; до §713 здесь была константа 6). Storage недоступен (тесты без
  /// path_provider) → дефолт.
  Future<int> _resolveConcurrency() async {
    if (_concurrencyOverride != null) return _concurrencyOverride;
    try {
      return await SettingsStorage.getPingConcurrency();
    } catch (_) {
      return SettingsStorage.pingConcurrencyDefault;
    }
  }

  /// Отмена прогона. §669 — кроме флага рвёт начатые замеры в ядре
  /// (`probeCancel`, образец §175): до шести параллельных dial'ов возвращаются
  /// сразу, а не по таймауту замера. Синхронная — её зовёт и
  /// [ProbeLifecycle.haltAll].
  void cancel() {
    _cancelled = true;
    final id = _runId;
    if (id != 0) {
      unawaited(_cc.probeCancel(id).catchError((Object e) {
        AppLog.I.warning('Probe cancel failed: $e');
      }));
    }
  }

  /// Прогоняет тест по всем [nodes] (null-слот → вердикт 'broken', индекс
  /// сохраняется). Результаты отдаются по мере готовности в [onResult]
  /// (index, result). Возвращает '' или текст фатальной ошибки (не пер-нодной).
  ///
  /// §296 — вызывающий приводит свой домен к `List<NodeSpec?>`: папка передаёт
  /// `folder.members.map((m)=>m.node)` (nullable, unfiltered — НЕ `folder.nodes`,
  /// тот отфильтрован); подписка/сервер — `list.nodes` (disabled §283 → null).
  ///
  /// [skip] — позиции, которые не тестируются вовсе и вердикта не получают
  /// («Test enabled only»: выключенные узлы). Индексы остальных не сдвигаются.
  Future<String> run(
    List<NodeSpec?> nodes, {
    Set<int> skip = const {},
    required String url,
    required int timeoutMs,
    required void Function(int index, ProbeResult result) onResult,
    Map<int, TlsLayers> tlsByIndex = const {},
    ProbeDetourPlan? detourPlan,
  }) async {
    _cancelled = false;
    // §286 — регистрируем отмену в общем реестре: stop VPN / смерть туннеля /
    // сворадивание дёрнут ProbeLifecycle.haltAll() → cancel() здесь, и sweep
    // прекратится, даже если экран деталей папки не в фокусе. Снимаем в finally.
    final canceller = ProbeLifecycle.I.register(cancel);
    try {
      // §518/§523 — конфигов может быть несколько: дорогие по памяти узлы
      // гейтятся по kProbeMaxNaivePerConfig (naive — Chromium-движок на узел)
      // и kProbeMaxWireguardPerConfig (WG/AWG — ≈17.5 МБ предвыделенных пулов
      // на endpoint; проба = дайл, ядро будит ВСЕ endpoint'ы конфига). Десяток
      // в одном конфиге = OOM всего процесса. Батчи прогоняются
      // ПОСЛЕДОВАТЕЛЬНО, каждый своей probe-сессией: `ProbeSession.start`
      // поверх живой сессии — рестарт (`ProbeSession.kt`), а `probeStop` ниже
      // зовётся после каждого батча, так что движки/пулы предыдущего батча
      // освобождаются до старта следующего. Без naive и WG батч один, и прогон
      // дословно как до §518.
      // §546 — гард реестра в probe судит `min_core` по той же версии ядра,
      // что и боевая сборка (`CoreVersionCache`, кэш на сессию).
      final coreVersion = await CoreVersionCache.ensure(
          () => BoxVpnClient().getCoreVersion());
      // §606 — anti-DPI туннеля (фрагментация, mixed-case SNI) и в пробе.
      final vars = await loadProbeVars();
      // §723 — узел, который ядро уже отвергло (вердикт страховки 478 на
      // `NodeSpec.warnings`), в пробный конфиг не идёт: ядро откажет на нём
      // же и уронит сессию для всего списка. Вердикт отдаётся сразу.
      // `pending` — слоты, которым ещё предстоит сборка/замер; измеренные и
      // вынутые обнуляются, поэтому пересборка после отказа ядра берёт
      // только остаток.
      final pending = [...nodes];
      for (final i in skip) {
        if (i >= 0 && i < pending.length) pending[i] = null;
      }
      for (var i = 0; i < pending.length; i++) {
        final reason = _storedCoreReject(pending[i]);
        if (reason == null) continue;
        pending[i] = null;
        onResult(i, _coreRejected(reason));
      }
      bool isPending(int i) => pending[i] != null;

      var batches = buildProbeBatches(pending,
          coreVersion: coreVersion,
          vars: vars,
          tlsByIndex: tlsByIndex,
          detourPlan: detourPlan);

      // Битые/несобираемые/группы — вердикт сразу, без ядра. Вердикты лежат
      // в первом батче (§518 `_assemble`), покрывают весь список целиком.
      // Слоты, обнулённые выше, свой вердикт уже получили.
      final broken = batches.isEmpty
          ? buildProbeConfig(pending,
                  coreVersion: coreVersion,
                  vars: vars,
                  detourPlan: detourPlan)
              .brokenByIndex
          : batches.first.brokenByIndex;
      broken.forEach((i, why) {
        if (skip.contains(i)) return;
        if (nodes[i] != null && !isPending(i)) return;
        onResult(
            i,
            ProbeResult(
              switch (why) {
                'broken' => ProbeStatus.broken,
                'group' => ProbeStatus.group, // §336
                kProbeNeedsVpn => ProbeStatus.needsVpn,
                _ => ProbeStatus.invalid,
              },
              message: why,
            ));
      });

      var rejects = 0;
      var b = 0;
      while (b < batches.length) {
        final cfg = batches[b];
        if (_cancelled) return '';
        if (cfg.configJson == null) {
          b++;
          continue;
        }
        final started = await _cc.probeStart(cfg.configJson!);
        if (!started.ok) {
          final err = started.error;
          // VPN активен → probe-сессию не поднять. UI гейтит тест ещё до run()
          // (getVpnStatus), но между проверкой и probeStart VPN мог стартовать —
          // ловим здесь маркером, не боевой веткой.
          if (_looksLikeVpnRunning(err)) return kProbeVpnRunning;
          // §723 — ядро назвало узел: вынимаем его и собираем остаток заново
          // (образец — страховка туннеля 478). Проба ничего не сохраняет:
          // вердикт живёт только в этом прогоне.
          final owner = rejects < kProbeMaxCoreRejects
              ? _rejectedOwner(err, cfg)
              : null;
          if (owner == null) {
            AppLog.I.warning('Probe session failed to start: $err');
            return err;
          }
          rejects++;
          AppLog.I.warning(
              'Probe: core rejected node "${owner.tag}", skipped: ${owner.reason}');
          pending[owner.index] = null;
          onResult(owner.index, _coreRejected(owner.reason));
          batches = buildProbeBatches(pending,
              coreVersion: coreVersion,
              vars: vars,
              tlsByIndex: tlsByIndex,
              detourPlan: detourPlan);
          b = 0;
          continue;
        }
        final runId = started.runId;
        _runId = runId;
        try {
          // §669 — Stop пришёл, пока сессия поднималась: замеров не начинаем.
          if (_cancelled) return '';
          await _runPool(
            cfg.tagByIndex,
            test: (tag) => _cc.probeUrlTest(tag,
                runId: runId, link: url, timeoutMs: timeoutMs),
            onResult: onResult,
          );
        } finally {
          // Сессию гасим ПОСЛЕ каждого батча, а не в конце прогона: иначе
          // движки naive-узлов и WG-пулы (§523) предыдущего батча жили бы до
          // конца sweep'а и гейт не давал бы ничего.
          _runId = 0;
          await _cc.probeStop(runId);
        }
        // §723 — батч измерен: при пересборке после отказа ядра в следующем
        // батче эти узлы второй раз не гоняются.
        for (final i in cfg.tagByIndex.keys) {
          pending[i] = null;
        }
        b++;
      }
      return '';
    } finally {
      ProbeLifecycle.I.deregister(canceller);
    }
  }

  static bool _looksLikeVpnRunning(String err) =>
      err.toLowerCase().contains('vpn is running');

  static ProbeResult _coreRejected(String reason) => ProbeResult(
        ProbeStatus.invalid,
        message: '$kProbeCoreRejectedPrefix$reason',
      );

  /// §723 — причина хранимого вердикта `core_rejected` узла; `null` — вердикта
  /// нет. Вердикт уровня узла: без `path` (`stampNodeWarnings`).
  static String? _storedCoreReject(NodeSpec? node) {
    if (node == null) return null;
    for (final w in node.warnings) {
      if (w is RegistryWarning && w.code == kCoreRejectedCode && w.path == null) {
        return w.params[kCoreRejectedReasonParam] ?? '';
      }
    }
    return null;
  }

  /// §723 — узел, который ядро назвало в отказе старта пробы. Разбор тот же,
  /// что у страховки туннеля (PARSING_PRINCIPLES §9.2, §653); `null` — узел
  /// не назван либо тег не принадлежит узлу списка (`direct`).
  static ({int index, String tag, String reason})? _rejectedOwner(
      String err, ProbeConfig cfg) {
    final rejection = parseCoreRejection(
      err,
      CoreConfigTags.fromConfigJson(cfg.configJson!,
          all: cfg.ownerByTag.keys.toSet()),
    );
    if (rejection == null) return null;
    final index = cfg.ownerByTag[rejection.tag];
    if (index == null) return null;
    return (index: index, tag: rejection.tag, reason: rejection.reason);
  }

  Future<void> _runPool(
    Map<int, String> tags, {
    required Future<CcDelayResult> Function(String tag) test,
    required void Function(int index, ProbeResult result) onResult,
  }) async {
    final queue = tags.entries.toList();
    var next = 0;
    Future<void> worker() async {
      while (true) {
        if (_cancelled) return;
        if (next >= queue.length) return;
        final entry = queue[next++];
        final r = await test(entry.value);
        if (_cancelled) return;
        // §669 — сессию перехватил другой прогон (новый probeStart её
        // закрыл): этот прогон вытеснен, вердикт «stale run» узлу не пишем.
        if (r.error == kProbeStaleRun) {
          _cancelled = true;
          return;
        }
        onResult(
          entry.key,
          r.ok
              ? ProbeResult(ProbeStatus.ok, delayMs: r.delay)
              : ProbeResult(ProbeStatus.failed, message: r.error),
        );
      }
    }

    final concurrency = await _resolveConcurrency();
    await Future.wait([
      for (var w = 0; w < concurrency; w++) worker(),
    ]);
  }
}

/// §236 — пороги цветовой шкалы (мс). Дефолты — из запроса NeoCat (4PDA).
class ProbeThresholds {
  const ProbeThresholds({
    this.greenMs = 250,
    this.yellowMs = 500,
    this.orangeMs = 700,
  });

  /// §296 — единственный источник дефолтов (был триплет 250/500/700,
  /// скопированный в folder_detail 3×).
  static const defaults = ProbeThresholds();

  final int greenMs;
  final int yellowMs;
  final int orangeMs;

  /// 0=зелёный, 1=жёлтый, 2=оранжевый, 3=красный.
  int bandOf(int delayMs) {
    if (delayMs <= greenMs) return 0;
    if (delayMs <= yellowMs) return 1;
    if (delayMs <= orangeMs) return 2;
    return 3;
  }
}
