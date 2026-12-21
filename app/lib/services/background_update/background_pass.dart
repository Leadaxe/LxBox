import 'package:flutter/widgets.dart';

import '../../controllers/subscription_controller.dart';
import '../app_log.dart';
import '../build_records_store.dart' show BuildRecordsStore;
import '../pending_group_picks.dart';
import '../contract/registry.dart';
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
  BackgroundUpdateBridge.attachPass(() {
    halted = true;
    updater?.halt();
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

    // Запись конфига — как у окна, без проверки ядром (решение владельца
    // 11.12: «если не поднялось — остановить и всё»). Ядро, не принявшее
    // конфиг при перезапуске или старте с плитки, закрывает туннель с
    // причиной в уведомлении и плашкой при открытии окна.
    var reloaded = false;
    if (rebuild && !halted) {
      final config = await sub.generateConfig();
      if (config != null) {
        // Пары выбора групп без VPN — под этот текст до его записи.
        await PendingGroupPicks.configSaving(config,
            fromBuild: BuildRecordsStore.isStaged(config));
        final saved = await BackgroundUpdateBridge.saveConfig(config);
        // Записи сборки — рядом с конфигом, как у окна.
        if (saved.ok) await BuildRecordsStore.configSaved(config);
        if (saved.ok &&
            saved.changed &&
            wantReload &&
            !halted &&
            await BackgroundUpdateBridge.tunnelUp()) {
          reloaded = await BackgroundUpdateBridge.reloadVpn();
        }
      } else {
        // Сборка не удалась или конфиг закреплён (Debug API): настройки
        // новее конфига, окно пересоберёт при открытии и покажет причину.
        AppLog.I.warning('background update: config not built — left to the window');
      }
    }

    // Перезапущенный VPN уже на новом составе: плашка «применится при
    // старте» была бы неправдой (у окна в этом случае — короткая
    // всплывашка, которую без окна показать некому).
    if ((subsChanged || rs.changed) && !reloaded) {
      await BackgroundUpdateBridge.setNotice(
        servers: subsChanged
            ? sub.entries
                .where((e) => e.enabled)
                .fold<int>(0, (n, e) => n + e.nodeCount)
            : null,
        ruleSets: rs.changed,
      );
    }
    summary = 'pass done — subscriptions changed: '
        '${u.lastPass.changed}, failed: ${u.lastPass.failed}; '
        'rule sets changed: ${rs.changed}; reloaded: $reloaded'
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
