import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart' show initializeDateFormatting;
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/home_screen.dart';
import 'services/app_log.dart';
import 'services/background_update/background_pass.dart';
import 'services/background_update/background_update_bridge.dart';
import 'widgets/app_theme_seed.dart';
import 'services/l10n/locale_controller.dart';
import 'services/assistant/assistant_gateway.dart';
import 'services/automation/automation_dispatcher.dart';
import 'services/automation/automation_sync.dart';
import 'services/clash_log_pump.dart';
import 'services/contract/registry.dart';
import 'services/parser/engine/section_loader.dart';
import 'services/parser/mappers/draft_sections.dart';
import 'services/crash_banner_state.dart';
import 'services/install_source.dart';
import 'services/oom_reports.dart';
import 'services/stderr_reader.dart';
import 'services/subscription/subscription_identity.dart';
import 'services/debug/bootstrap.dart' as debug_bootstrap;
import 'services/dns/preset_full_names.dart';
import 'widgets/home_return_observer.dart';
import 'services/nudges/nudge_nav.dart' show kAiChatRouteName;
import 'services/settings_storage.dart';
import 'services/taildrop_tags_sync.dart' show migrateLegacyTaildropPrefs;
import 'services/template_loader.dart';
import 'services/url_launcher.dart';
import 'services/usage_stats/usage_counters.dart';
import 'services/usage_stats/usage_events.dart';
import 'services/version_info.dart';
import 'services/snapshots/snapshot_service.dart';
import 'services/snapshots/snapshot_store.dart';
import 'services/workspaces/workspace_controller.dart';
import 'services/workspaces/workspace_store.dart';
import 'services/startup_timing.dart';
import 'services/wifi_history_listener.dart';
import 'widgets/mouse_drag_scroll_behavior.dart';
import 'widgets/dpad_text_field_exit.dart';
import 'widgets/dpad_traversal.dart';
import 'widgets/key_focus_style.dart';

/// 027F — точка входа прохода обновления без окна (будильник
/// `BackgroundUpdateJobService` поднимает движок без Activity).
@pragma('vm:entry-point')
Future<void> backgroundUpdateMain() => runBackgroundUpdatePass();

void main() async {
  // Задача 772 — строка времени холодного старта: отсчёт от первой строки.
  StartupTiming.I.start();
  WidgetsFlutterBinding.ensureInitialized();

  // §141 P1.9b — error boundary ставим ПЕРВЫМ делом, до init-await'ов. Раньше
  // он стоял после 4 await (VersionInfo/Identity/AppLog/...): брось любой из
  // них — краш до установки boundary, ошибка нигде не залогирована. Теперь
  // boundary активен с самого старта. AppLog.I пишет в in-memory ring и до
  // initPersistent, так что логирование здесь безопасно.
  //
  // Top-level error boundary (night T2-1). Любой uncaught Flutter-error
  // (build/layout/paint) и async error роутятся в AppLog как error-entry,
  // чтобы были видны на DebugScreen и в /logs endpoint'е. Red-screen
  // заменён на компактный fallback чтобы юзер видел описание, а не голый
  // stacktrace.
  final prevOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    AppLog.I.error(
      'Flutter error: ${details.exceptionAsString()}'
      '${details.context != null ? " @ ${details.context}" : ""}',
    );
    if (kDebugMode) prevOnError?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    // Статистика использования: необработанное исключение (1400).
    usageEvent(1400, split: true);
    AppLog.I.error('Uncaught async: $error');
    return true;
  };
  ErrorWidget.builder = (details) => _FallbackErrorWidget(details: details);

  // §141 P1.9b — init-await'ы обёрнуты: краш одного из них больше не валит
  // запуск целиком. Логируем и продолжаем best-effort — UI поднимется и
  // покажет диагностику (лучше частично-инициализированного app, чем чёрный
  // экран). Порядок сохранён (зависимости: Identity ← VersionInfo).
  try {
    // 027F — до первого чтения хранилища: идущий проход обновления без окна
    // останавливается, окно ждёт его конца; его итог — плашкой.
    await BackgroundUpdateBridge.awaitIdle();
    await BackgroundUpdateBridge.restoreNotice();
    // VersionInfo загружает PackageInfo → sync доступ к версии для About /
    // UpdateChecker (см. §066). Раньше версия дублировалась hardcoded const'ом
    // в AboutScreen — поднимать вручную легко забыть (произошло на v1.8.0).
    await VersionInfo.I.init();
    // §460 — реестр контракта (схема тела узла + тексты кодов) из assets.
    // Своим try/catch: сбой загрузки не должен ронять старт — без реестра
    // санитайзер сборки просто пропускает записи, приложение работает как до
    // §460. До runApp, потому что первая же сборка конфига идёт с гардом.
    try {
      await ContractRegistry.I.load();
    } catch (e) {
      AppLog.I.warning('Contract registry not loaded: $e');
    }
    // §480 — ЧЕРНОВЫЕ секции-мапперы. Загружаются ПОСЛЕ реестра: секция
    // берётся из контракта, если она там исполняемая, и только иначе из
    // черновика. Своим try/catch по той же причине — сбой не роняет старт;
    // схема без секции идёт прежним рукописным маппером.
    try {
      await MapperSections.I.loadDrafts(files: kDraftFiles);
    } catch (e) {
      AppLog.I.warning('Draft mapper sections not loaded: $e');
    }
    // §390 — Канал установки (GitHub / Play / F-Droid). До runApp: от него
    // зависит адрес «где взять новую версию», а снек об апдейте показывается
    // на первом кадре. Резолв дешёвый — dart-define, иначе один native-вызов.
    await InstallSourceResolver.init();
    // §038 — подгружаем persistent warning+error entries предыдущей сессии
    // (из обоих файлов applog.txt + corelog.txt — §043) до runApp, чтобы
    // Debug-экран сразу видел pre-crash JVM-events. ДО recover ниже: его
    // warning запишет applog.txt одной текущей сессией, и записи сессии,
    // убитой посреди загрузки, пропали бы до чтения.
    await AppLog.I.initPersistent();
    // §417 — доводка загрузки workspace, убитой посреди копирования (журнал
    // `pending` в workspaces.json). ДО первого чтения SettingsStorage (в том
    // числе SubscriptionIdentity.init): `_load` кладёт сцену в кэш и там же
    // мигрирует форму хранения (§439), так что прочитанная раньше старая
    // сцена первым же сохранением легла бы поверх доведённого слота.
    // Без справочника — один exists(). Порядок держит
    // test/contract/startup_order_contract_test.dart.
    final workspaceRecovered = await WorkspaceStore.I.recover();
    // §447 — доведённая загрузка слота: конфиг от прежнего слота. Флаг явно,
    // mtime-признак первые же записи бутстрапа ниже выровняли бы.
    // Возврат снапшота, убитый посреди файлов, — тоже до чтения настроек.
    final snapshotDirty = await SnapshotStore.I.recover();
    if (workspaceRecovered || (snapshotDirty ?? false)) {
      SettingsStorage.markConfigDirty();
    }
    // §118 — идентичность фетча подписок (UA override + HWID + device-meta).
    // После VersionInfo (UA дефолт зависит от версии) и recover (читает
    // SettingsStorage), до runApp — `_fetch` читает значения синхронно.
    await SubscriptionIdentity.init();
    // §189 — native_prefs: первый старт seed'ит JSON из native (bootstrap),
    // последующие — sync JSON⇒native (диск-истина перезаливает оперативку).
    // ДО UI (UI читает native-тумблеры из JSON-зеркала) и ДО возможного
    // авто-старта VPN. best-effort: ошибка не валит запуск (try выше).
    // §707 итер. 9 H — старые файлы prefs rc.3 удаляются без переноса
    // (контракт 1.1.159: умолчание новых полей — «включено»).
    await migrateLegacyTaildropPrefs();
    await SettingsStorage.bootstrapAndSyncNativePrefs();
    // §707 итер. 9 — тема из хранилища (перенос из SharedPreferences один
    // раз) ДО первого кадра.
    await themeNotifier.load();
    SettingsStorage.nativePrefsGeneration
        .addListener(() => unawaited(applyAllowRotationSetting()));
    // §279 — язык приложения: применить сохранённую настройку ДО runApp
    // (первый кадр локализован) и ДО seed-миграций ниже (seed-time метки
    // резолвятся через активную локаль — TemplateLoader.load() кладёт кэш
    // под effectiveTag). Observer ловит смену языка устройства при
    // setting=='system' (didChangeLocales). best-effort (try выше).
    await LocaleController.I.bootstrap(await SettingsStorage.getAppLanguage());
    WidgetsBinding.instance.addObserver(LocaleController.I);
    // §279 Phase 5 — intl date-symbols для ru (format_utils.formatTime и др.
    // используют DateFormat под Intl.defaultLocale). ДО первого кадра, чтобы
    // DateFormat('ru') не бросил до того, как flutter_localizations прогреет
    // локаль сам. best-effort (try выше).
    await initializeDateFormatting('ru');
    // §125 F0 — one-shot миграция enabled_groups[] → directions[] (seed состава
    // Направлений из template на первом запуске). Идемпотентна. ДО первого билда
    // конфига, чтобы билдер (после F1) читал directions[] как source-of-truth.
    // best-effort: ошибка не валит запуск (try выше).
    final directionsTemplate = await TemplateLoader.load();
    await SettingsStorage.migrateDirectionsIfNeeded(
      directionsTemplate.groupTemplates,
      // §327 — `@urltest_*` в шаблоне auto-Направления резолвятся по default_value.
      varDefaults: {
        for (final v in directionsTemplate.vars) v.name: v.defaultValue,
      },
    );
    // §644 — первый seed дефолтных пресетов шаблона (`default: true`), один
    // раз на установку, ДО первого билда: Connect без открытия Routing.
    await SettingsStorage.seedDefaultPresets(directionsTemplate);
    // §612 — one-shot: passive_check (§611) true/отсутствует → автовыбор
    // least_test становится failover. ПОСЛЕ seed Направлений (чистая
    // установка получает failover и у засеянных) и ДО первого билда.
    await SettingsStorage.migrateUrltestModeIfNeeded();
    // §143 §9 — one-shot: снятый тумблер interrupt-on-switch → галки
    // Направлений. ПОСЛЕ seed Направлений и ДО первого билда.
    await SettingsStorage.migrateInterruptOnSwitchIfNeeded();
    // §757 — one-shot: рукописные ссылки rule_set на прежние теги наборов
    // правил → теги контракта 1.1.182. ПОСЛЕ seed пресетов и ДО первого билда.
    await SettingsStorage.migrateRuleSetTagRefsIfNeeded(directionsTemplate);
    // One-shot: короткие имена серверов и наборов пресета → полные. ДО
    // первого билда: сборка коротких не понимает.
    await migratePresetNames();
    // 782 — one-shot: узлы автовыбора папок «все узлы» удаляются (решение
    // владельца 01.12.2026). ДО первого билда.
    await SettingsStorage.migrateFolderAllAutoNodesIfNeeded();
    // §229 — вызов one-shot ремапа preset_id (§228) убран: миграция удалена,
    // отработала у всех, кто обновлялся начиная с v2.10.0.
    // §043 — pump sing-box logs из Kotlin EventChannel "lxbox/coreLog" в
    // AppLog как DebugSource.core. Идемпотентно (повторный attach no-op).
    ClashLogPump.I.attach();
    // §051 Phase 3 — register handler для native `onWifiSeen` events.
    // Если `auto_record_wifi_history` ON в storage — sync'нёт state с
    // native observer'ом (start callback). Default OFF, no-op до toggle.
    unawaited(WifiHistoryListener.I.init());
    // §047 — register incoming automation-intent dispatcher (native
    // LxBoxIntentReceiver → этот handler → shared action-handlers). Пассивен
    // пока receiver disabled. Подгружаем emit-gates из storage (default OFF).
    registerAutomationBridge();
    // §750 — шлюз ассистента к Debug API (native `assistantCall`). Только
    // приём вызова: на старте ничего не считается.
    registerAssistantGatewayBridge();
    // 027F — будильник обновления при закрытом окне: ставится при уходе
    // окна в фон, просьбу будильника о проходе выполняет окно.
    BackgroundUpdateWindowObserver.I.attach();
    // §605 — вместе с гейтами выставляем receiver'ы по сохранённому тумблеру:
    // бэкап/набор прошлых версий могли развести их с системой.
    unawaited(syncAutomationFromStorage());
    // §316 — краш-репорты ядра. Ротация архива (ядро только докладывает
    // файлы и размер папки не ограничивает) + проверка «падало ли в прошлый
    // раз» для плашки на главном. Не блокируем старт: обе операции —
    // чтение/удаление файлов, к первому кадру отношения не имеют.
    unawaited(CrashReports.prune().then((removed) {
      if (removed > 0) AppLog.I.info('Pruned $removed old crash report(s)');
      return CrashBannerState.I.refresh();
    }));
    // §318 — OOM-снимки ядра. Ядро не ограничивает их ни числом, ни
    // размером (один снимок ~750 КБ), и на тест-устройстве папка доросла до
    // 427 МБ. Чистим на старте по той же причине, что и краши: в
    // Diagnostics пользователь может не заходить годами. Баннера тут нет —
    // OOM-снимок штатен и внимания не требует (§318 §3).
    unawaited(OomReports.prune().then((removed) {
      if (removed > 0) AppLog.I.info('Pruned $removed old OOM report(s)');
    }));
    // Первый read `appStartedAt` фиксирует момент старта для /device и /ping.
    // ignore: unused_local_variable
    final _ = debug_bootstrap.appStartedAt;
  } catch (e, st) {
    AppLog.I.error('Startup init failed (continuing best-effort): $e\n$st');
  }

  // §220 — ориентация: default портрет (как всегда было), toggle «Allow
  // rotation» в App Settings → General снимает фиксацию. Планшетный фидбэк.
  await applyAllowRotationSetting();
  // §541 — тумблер двух колонок списка узлов: поднять в notifier до первого
  // кадра, чтобы главный экран не мигал раскладкой по умолчанию.
  try {
    await SettingsStorage.getNodeListTwoColumns();
  } catch (_) {
    // Storage недоступен — остаётся дефолт (true).
  }
  // §748 — сцену пересоздаёт импорт бэкапа: экраны поверх корня держат
  // контроллеры прежнего HomeScreen (устаревший список, правки молча не
  // пишутся), поэтому закрываются до пересоздания.
  WorkspaceController.I.onExternalRemount =
      () => _rootNavigatorKey.currentState?.popUntil((r) => r.isFirst);
  // Возврат снапшота: по той же причине, но чат остаётся — он контроллеров
  // главного экрана не держит, а откатывает изменения именно он.
  WorkspaceController.I.onSceneRestored = () => _rootNavigatorKey.currentState
      ?.popUntil((r) => r.isFirst || r.settings.name == kAiChatRouteName);
  // Статистика использования — начало суточного счёта (пишется один раз,
  // без ожидания: старт не задерживает).
  unawaited(() async {
    try {
      await (await UsageCounterFiles.locate())?.ensureSince(DateTime.now());
    } catch (_) {}
  }());
  StartupTiming.I.mark('runApp');
  runApp(const LxBoxApp());
  unawaited(SnapshotService.I.finishPending().catchError((Object e) {
    AppLog.I.error('snapshot: unfinished restore: $e');
  }));
}

/// §220 — применяет сохранённый `allow_rotation`-флаг к preferred
/// orientations. OFF (default) — жёсткий portraitUp, прежнее поведение.
/// ON — пустой список = «нет предпочтений»: ориентацию решает система по
/// своему auto-rotate (уважает системный rotation-lock). Вызывается на
/// старте (до runApp) и из App Settings при переключении toggle'а —
/// применяется мгновенно, рестарт не нужен.
///
/// §679 — на TV фиксации нет никогда, флаг не читается и не пишется. Признак
/// TV ждём до `setPreferredOrientations`: на старте вызов идёт до runApp,
/// поэтому портретной колонки на TV не бывает и на первом кадре.
Future<void> applyAllowRotationSetting() async {
  final tv = await UrlLauncher.isTelevision();
  var allow = false;
  if (!tv) {
    try {
      allow = await SettingsStorage.getAllowRotation();
    } catch (_) {
      // Storage недоступен — безопасный дефолт (портрет).
    }
  }
  await SystemChrome.setPreferredOrientations(
    preferredOrientationsFor(allowRotation: allow, isTelevision: tv),
  );
}

/// §220/§679 — список предпочтений ориентации: пустой (решает система) на TV
/// и при включённом «Allow rotation», иначе portraitUp.
@visibleForTesting
List<DeviceOrientation> preferredOrientationsFor({
  required bool allowRotation,
  required bool isTelevision,
}) =>
    isTelevision || allowRotation
        ? const <DeviceOrientation>[]
        : const [DeviceOrientation.portraitUp];

/// Fallback-widget для UI-ошибок (replace Flutter's red screen).
/// Показывает краткое описание + подсказку открыть Debug → Logs.
class _FallbackErrorWidget extends StatelessWidget {
  final FlutterErrorDetails details;
  const _FallbackErrorWidget({required this.details});

  @override
  Widget build(BuildContext context) {
    // В release сборке showDialog недоступен из ErrorWidget.builder
    // (context может быть без Material ancestor). Рендерим minimal UI.
    return Container(
      color: const Color(0xFF2A1515),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, color: Colors.white70, size: 40),
          const SizedBox(height: 12),
          // getLocalText (не Localizations.of): ErrorWidget.builder может
          // рендерить без Localizations-ancestor'а (краш до/вне MaterialApp).
          Text(
            getLocalText.s("Something went wrong in this section.\nCheck Debug → Logs."),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 14),
          ),
          if (kDebugMode) ...[
            const SizedBox(height: 12),
            Text(
              details.exceptionAsString(),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}

/// Global theme notifier — allows changing theme from anywhere.
///
/// §707 итер. 9 — тема хранится ключом `native_prefs.app_theme_mode`
/// (`lxbox_settings.json`, едет в бэкапе; в зеркало `boxvpn_boot` не идёт).
/// [load] зовётся на старте после загрузки хранилища; дальше тема
/// перечитывается по [SettingsStorage.nativePrefsGeneration] — после импорта
/// бэкапа и смены Workspaces, без перезапуска.
///
/// §735 — опция «System colors» (var `dynamic_color`, default off): seed
/// схемы берётся из системной палитры Android 12+ ([UrlLauncher.systemAccentColor]).
/// Акцент перечитывается при возврате приложения на передний план — обои
/// могли смениться.
class ThemeNotifier extends ChangeNotifier with WidgetsBindingObserver {
  ThemeMode _mode = ThemeMode.system;
  ThemeMode get mode => _mode;
  bool _hooked = false;

  bool _dynamicColor = false;
  Color? _systemAccent;

  /// Опция «System colors» включена пользователем.
  bool get dynamicColor => _dynamicColor;

  /// Устройство отдаёт системную палитру — переключатель показывается.
  bool get dynamicColorAvailable => _systemAccent != null;

  /// Seed светлой и тёмной схемы.
  Color get seed =>
      appThemeSeed(dynamicColor: _dynamicColor, systemAccent: _systemAccent);

  /// Ключ прежнего места — `FlutterSharedPreferences` (до итерации 9).
  static const _legacyKey = 'app_theme_mode';

  static ThemeMode _fromWire(String v) => switch (v) {
        AppThemeModeSetting.light => ThemeMode.light,
        AppThemeModeSetting.dark => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  static String _toWire(ThemeMode m) => switch (m) {
        ThemeMode.light => AppThemeModeSetting.light,
        ThemeMode.dark => AppThemeModeSetting.dark,
        ThemeMode.system => AppThemeModeSetting.system,
      };

  /// Перенос один раз: ключа в хранилище нет, а в SharedPreferences есть —
  /// значение переезжает, ключ из prefs удаляется. Затем чтение хранилища.
  Future<void> load() async {
    if (!_hooked) {
      _hooked = true;
      SettingsStorage.nativePrefsGeneration.addListener(_reload);
      WidgetsBinding.instance.addObserver(this);
    }
    if (!await SettingsStorage.hasNativeThemeMode()) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final old = prefs.getString(_legacyKey);
        if (old != null) {
          await SettingsStorage.setNativeThemeMode(old);
          await prefs.remove(_legacyKey);
        }
      } catch (_) {
        // prefs недоступны — остаётся значение по умолчанию.
      }
    }
    _systemAccent = await UrlLauncher.systemAccentColor();
    await _reload(force: true);
  }

  /// Перечитать тему из хранилища (поколение `native_prefs` выросло:
  /// импорт бэкапа, смена Workspaces).
  Future<void> _reload({bool force = false}) async {
    final mode = _fromWire(await SettingsStorage.getNativeThemeMode());
    final dyn = await SettingsStorage.getDynamicColor();
    if (!force && mode == _mode && dyn == _dynamicColor) return;
    _mode = mode;
    _dynamicColor = dyn;
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _dynamicColor) {
      unawaited(_refreshAccent());
    }
  }

  Future<void> _refreshAccent() async {
    final accent = await UrlLauncher.systemAccentColor();
    if (accent == _systemAccent) return;
    _systemAccent = accent;
    notifyListeners();
  }

  Future<void> setMode(ThemeMode mode) async {
    _mode = mode;
    notifyListeners();
    await SettingsStorage.setNativeThemeMode(_toWire(mode));
  }

  Future<void> setDynamicColor(bool enabled) async {
    _dynamicColor = enabled;
    notifyListeners();
    await SettingsStorage.setDynamicColor(enabled);
    if (enabled) await _refreshAccent();
  }
}

final themeNotifier = ThemeNotifier();

/// §748 — корневой навигатор: [WorkspaceController.onExternalRemount]
/// закрывает экраны поверх `HomeScreen`.
final _rootNavigatorKey = GlobalKey<NavigatorState>();

/// Задача 372 — стрелки пульта доходят до кнопок внутри строк.
final _traversal = DpadTraversalPolicy();

class LxBoxApp extends StatelessWidget {
  const LxBoxApp({super.key});

  @override
  Widget build(BuildContext context) {
    // §279 — merged Listenable: смена локали = механизм themeNotifier
    // (rebuild единственного MaterialApp, без remount и подъёма контроллеров).
    return AnimatedBuilder(
      animation: Listenable.merge(
        [
          themeNotifier,
          LocaleController.I,
          WorkspaceController.I,
          KeyFocusMode.I,
        ],
      ),
      builder: (context, _) {
        // §285 — getLocalText отслеживает применяемую локаль через
        // LocaleController._applyLocale (dict-reload на каждую смену); отдельного
        // per-build присваивания активного локализатора не требуется.
        return MaterialApp(
          navigatorKey: _rootNavigatorKey,
          title: 'L×Box',
          theme: withKeyFocusRing(ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: themeNotifier.seed),
            useMaterial3: true,
          )),
          darkTheme: withKeyFocusRing(ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: themeNotifier.seed,
              brightness: Brightness.dark,
            ),
            useMaterial3: true,
          )),
          themeMode: themeNotifier.mode,
          // §736 — списки тянутся и указателем-«мышью» (пульт TV, issue #220).
          scrollBehavior: const MouseDragScrollBehavior(),
          // §746 — пульт TV уходит из любого текстового поля стрелками, когда
          // каретка на краю; слой глубже DefaultTextEditingShortcuts.
          builder: (context, child) => FocusTraversalGroup(
            policy: _traversal,
            child: DpadTextFieldExit(child: child ?? const SizedBox.shrink()),
          ),
          // §279 — ВСЕГДА подаём явную локаль (effective уже резолвит
          // 'system' по языку устройства через PlatformDispatcher). Ранее
          // 'system' давал locale: null, и Flutter полагался на собственный
          // резолв null-локали; при runtime-переходе явная→null (напр. ru →
          // «как в системе» на устройстве с English) Localizations не
          // пересчитывал локаль — UI застревал на прежнем русском. Явное
          // значение форсит пересборку Localizations на каждую смену.
          locale: LocaleController.I.effective,
          supportedLocales: LocaleController.supportedLocales,
          // §285 — только Flutter-встроенные делегаты (Material/Widgets/
          // Cupertino chrome). Строки приложения идут через getLocalText,
          // не через Localizations-делегат.
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          // §076: global observer срабатывает на возврат на home (root)
          // — auto-rebuild config'а если configDirty.
          navigatorObservers: [homeReturnObserver],
          // §417 — смена generation после загрузки workspace пересоздаёт
          // HomeScreen со всеми контроллерами, которыми он владеет: это и
          // есть «перечитать всё» без перезапуска процесса.
          home: HomeScreen(key: ValueKey(WorkspaceController.I.generation)),
        );
      },
    );
  }
}
