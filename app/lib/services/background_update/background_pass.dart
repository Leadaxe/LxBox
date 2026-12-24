import 'package:flutter/widgets.dart';

import '../../controllers/subscription_controller.dart';
import '../app_log.dart';
import '../build_records_store.dart' show BuildRecordsStore;
import '../pending_group_picks.dart';
import '../../vpn/box_vpn_client.dart' show CoreCheck;
import '../contract/registry.dart';
import '../core_reject/core_reject_guard.dart';
import '../core_reject/core_reject_runner.dart';
import '../core_reject/core_reject_state.dart';
import '../debug/debug_registry.dart';
import '../install_source.dart';
import '../l10n/locale_controller.dart';
import '../parser/engine/section_loader.dart';
import '../parser/mappers/draft_sections.dart';
import '../settings_storage.dart';
import '../subscription/auto_updater.dart';
import '../subscription/subscription_identity.dart';
import '../usage_stats/usage_events.dart';
import '../usage_stats/usage_sender.dart';
import '../version_info.dart';
import '../workspaces/workspace_store.dart';
import 'background_update_bridge.dart';
import 'start_repair.dart';

/// 027F — проход обновления без окна. Его запускает будильник
/// (`BackgroundUpdateJobService`) в движке без окна, только когда срок
/// подписки или набора правил уже вышел.
///
/// Инициализация — подмножество `main()` в том же порядке, ровно то, что
/// нужно скачиванию и разбору. Конец — всегда [BackgroundUpdateBridge.passDone]:
/// по нему Android закрывает движок.
Future<void> runBackgroundUpdatePass() async {
  WidgetsFlutterBinding.ensureInitialized();
  var halted = false;
  String? summary;
  AutoUpdater? updater;
  var repairing = false;
  BackgroundUpdateBridge.attachPass(() {
    halted = true;
    updater?.halt();
    // Служба VPN больше не ждёт починки старта: прервать и тихий цикл.
    if (repairing) CoreRejectState.I.cancelRun();
  });
  try {
    await VersionInfo.I.init();
    try {
      await ContractRegistry.I.load();
    } catch (e) {
      AppLog.I.warning('background update: contract registry not loaded: $e');
    }
    try {
      await MapperSections.I.loadDrafts(files: kDraftFiles);
    } catch (e) {
      AppLog.I.warning('background update: draft sections not loaded: $e');
    }
    await AppLog.I.initPersistent();
    // Загрузку слота Workspaces, оборванную посреди копирования, доводит
    // окно: после неё конфиг от прежнего слота, решать это не фону.
    if (await WorkspaceStore.I.recover()) {
      SettingsStorage.markConfigDirty();
      AppLog.I.info('background update: workspace recovered — left to the window');
      return;
    }
    await SubscriptionIdentity.init();
    final reasons = await BackgroundUpdateBridge.passReasons();
    SubscriptionController? subCache;
    Future<SubscriptionController> subs() async {
      final s = subCache;
      if (s != null) return s;
      final c = subCache = SubscriptionController();
      await c.init();
      await c.rehydrationDone;
      return c;
    }

    // Ядро отвергло старт VPN без окна: только починка, обновления — своим
    // будильником. Отметка для плашки — до ответа службе и конца прохода:
    // окно, открытое посреди починки, ждёт его и сразу её увидит.
    final repair = reasons.repair;
    if (repair != null) {
      repairing = true;
      final r = halted
          ? null
          : await repairRefusedStart(
              sub: await subs(),
              error: repair,
              check: BackgroundUpdateBridge.checkConfig,
              matchesFile: BackgroundUpdateBridge.configMatchesFile,
              save: (config) async {
                await PendingGroupPicks.configSaving(config,
                    fromBuild: BuildRecordsStore.isStaged(config));
                final saved = await BackgroundUpdateBridge.saveConfig(config);
                if (saved.ok) await BuildRecordsStore.configSaved(config);
                return saved.ok;
              },
              halted: () => halted,
            );
      if (r != null && r.disabled.isNotEmpty) {
        await BackgroundUpdateBridge.setNotice(
            disabled: r.disabled, onStart: true);
      }
      await BackgroundUpdateBridge.repairDone(
          ok: r?.ok ?? false, error: r?.error ?? '');
      summary = 'start repair — ok: ${r?.ok ?? false}, '
          'nodes disabled by the core: ${r?.disabled.length ?? 0}'
          '${halted ? ' (halted)' : ''}';
      return;
    }

    // Статистика (809, проверка без окна): та же проверка и отправка, что у
    // окна. Сводку собирают те же данные: язык приложения, канал установки,
    // узлы подписок.
    String? usageLine;
    if (reasons.usage && !halted) {
      try {
        await LocaleController.I.bootstrap(await SettingsStorage.getAppLanguage());
        await InstallSourceResolver.init();
        DebugRegistry.I.sub = await subs();
        // Окно открыли, пока шла подготовка: проверку сделает окно (его
        // запуск ждёт конца прохода). Идущий запрос не прерывается — до 20 с.
        final r = halted ? null : await usageBackgroundCheck(due: true);
        usageLine = 'usage check: ${r?.name ?? 'left to the window'}';
      } catch (e) {
        usageLine = 'usage check failed: $e';
      }
      AppLog.I.info('background update: $usageLine');
    }

    // Подписки — только когда пора им: проход, разбуженный одной
    // статистикой, их не трогает.
    if (!reasons.subs) {
      summary = usageLine;
      return;
    }
    if (!await SettingsStorage.getAutoUpdateSubs()) return;
    AppLog.I.info('background update: pass started');
    usageEvent(710); // статистика: фоновый проход обновления подписок

    final sub = await subs();
    if (halted) return;
    final u = updater = AutoUpdater(sub);
    // Реакция прохода — как у окна: подписка с режимом «пересобрать» или
    // «пересобрать и перезапустить» (с учётом Auto-restart VPN) просит
    // пересборку; сама пересборка — одна, в конце прохода.
    var rebuild = false;
    var wantReload = false;
    u.bindOnUpdateReaction(({required bool reload}) async {
      rebuild = true;
      if (reload) wantReload = true;
    });
    await u.maybeUpdateAll(UpdateTrigger.background);
    final subsChanged = u.lastPass.changed > 0;

    var rs = (changed: false, failed: false);
    if (!halted) {
      rs = await BackgroundUpdateBridge.runRuleSetsIfAllowed(
              halted: () => halted) ??
          rs;
    }

    // Наборы правил: пересобрать всегда, перезапускать — только по
    // Auto-restart VPN (как окно: рвать туннель ради списка блокировок не
    // стоит).
    if (rs.changed) {
      rebuild = true;
      if (await SettingsStorage.getAutoReloadOnChange()) wantReload = true;
    }

    // Запись конфига — как у окна. Перед перезапуском живого VPN — проба
    // ядром (задача 818, решение владельца 22.12.2026): узлы, которые ядро
    // отвергает, выключаются тем же циклом, что у перезапуска из окна; отказ
    // не про узел или молчание ядра — конфиг не пишется и не применяется, VPN
    // остаётся на прежнем, причину покажет окно при открытии.
    var reloaded = false;
    var disabled = const <DisabledNode>[];
    String? refusal;
    var withheld = false;
    if (rebuild && !halted) {
      var config = await sub.generateConfig();
      var reloadNow = config != null &&
          wantReload &&
          !halted &&
          await BackgroundUpdateBridge.tunnelUp();
      if (config != null && reloadNow) {
        final verdict = await checkBeforeBackgroundReload(
          sub: sub,
          config: config,
          check: BackgroundUpdateBridge.checkConfig,
        );
        disabled = verdict.disabled;
        refusal = verdict.refusal;
        config = verdict.config;
        if (config == null) {
          reloadNow = false;
          withheld = true;
          AppLog.I.warning('background update: restart skipped, '
              '${refusal != null ? 'the core refused the config: $refusal' : 'no answer from the core'}');
        }
      }
      if (config != null) {
        // Пары выбора групп без VPN — под этот текст до его записи.
        await PendingGroupPicks.configSaving(config,
            fromBuild: BuildRecordsStore.isStaged(config));
        final saved = await BackgroundUpdateBridge.saveConfig(config);
        // Записи сборки — рядом с конфигом, как у окна.
        if (saved.ok) await BuildRecordsStore.configSaved(config);
        if (saved.ok && saved.changed && reloadNow && !halted) {
          reloaded = await BackgroundUpdateBridge.reloadVpn();
        }
      } else if (withheld) {
        // Проба ядром не пустила конфиг: настройки новее конфига, окно
        // пересоберёт при открытии.
      } else {
        // Сборка не удалась или конфиг закреплён (Debug API): настройки
        // новее конфига, окно пересоберёт при открытии и покажет причину.
        AppLog.I.warning('background update: config not built — left to the window');
      }
    }

    // Перезапущенный VPN уже на новом составе: плашка «применится при
    // старте» была бы неправдой (у окна в этом случае — короткая
    // всплывашка, которую без окна показать некому).
    final notice = (subsChanged || rs.changed) && !reloaded;
    if (notice || disabled.isNotEmpty || refusal != null) {
      await BackgroundUpdateBridge.setNotice(
        servers: notice && subsChanged
            ? sub.entries
                .where((e) => e.enabled)
                .fold<int>(0, (n, e) => n + e.nodeCount)
            : null,
        ruleSets: notice && rs.changed,
        disabled: disabled,
        refusal: refusal,
      );
    }
    summary = 'pass done — subscriptions changed: '
        '${u.lastPass.changed}, failed: ${u.lastPass.failed}; '
        'rule sets changed: ${rs.changed}; reloaded: $reloaded'
        '${disabled.isNotEmpty ? '; nodes disabled by the core: ${disabled.length}' : ''}'
        '${refusal != null ? '; core refused: $refusal' : ''}'
        '${halted ? ' (halted)' : ''}'
        '${usageLine != null ? '; $usageLine' : ''}';
    AppLog.I.info('background update: $summary');
  } catch (e) {
    summary = 'pass error: $e';
    AppLog.I.warning('background update: $summary');
  } finally {
    await BackgroundUpdateBridge.reschedule();
    await BackgroundUpdateBridge.passDone(summary);
  }
}

/// Задача 818 — проба ядром перед перезапуском из прохода без окна. Тот же
/// прогон, что у перезапуска из окна ([healReloadRefusal]): узел, названный
/// ядром, выключается с причиной, конфиг пересобирается и проверяется снова,
/// предел кругов тот же. Вопроса человеку нет (окна нет): на его месте Stop.
///
/// `config` итога — чистый конфиг для записи и перезапуска; `null` — не
/// применять: [refusal] — за что ядро отказало, `null` при нём — ядро не
/// ответило. [disabled] — узлы для плашки «N disabled» (только у чистого).
///
/// [restart] `false` — тот же прогон чинит отвергнутый старт
/// ([repairRefusedStart]).
Future<({String? config, List<DisabledNode> disabled, String? refusal})>
    checkBeforeBackgroundReload({
  required SubscriptionController sub,
  required String config,
  required Future<CoreCheck?> Function(String config) check,
  Future<({bool clean, String error})> Function(
    String error,
    Future<String?> Function() rebuild,
  )? heal,
  bool restart = true,
}) async {
  final doHeal = heal ??
      (error, rebuild) => healReloadRefusal(
            home: null,
            sub: sub,
            error: error,
            rebuildAndSave: rebuild,
            askPrompt: (_) async => CoreRejectPrompt.stop,
            checkConfig: check,
            restart: restart,
          );
  var current = config;
  var healed = false;
  var disabled = const <DisabledNode>[];
  while (true) {
    final r = await check(current);
    if (r == null) return (config: null, disabled: disabled, refusal: null);
    if (r.ok) return (config: current, disabled: disabled, refusal: null);
    if (healed) {
      return (config: null, disabled: const <DisabledNode>[], refusal: r.error);
    }
    healed = true;
    AppLog.I.warning(
        '${restart ? 'background update: the core refused the config before restart' : 'start repair: the core refused the config'}: ${r.error}');
    String? rebuilt;
    final h = await doHeal(r.error, () async => rebuilt = await sub.generateConfig());
    if (!h.clean) {
      return (
        config: null,
        disabled: const <DisabledNode>[],
        refusal: h.error.isNotEmpty ? h.error : r.error,
      );
    }
    disabled = CoreRejectState.I.bannerNodes;
    final next = rebuilt;
    if (next == null) {
      return (config: null, disabled: const <DisabledNode>[], refusal: r.error);
    }
    current = next;
  }
}
