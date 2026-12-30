part of '../box_vpn_client.dart';

// -----------------------------------------------------------------------------
// Method-name константы — централизованный контракт с `VpnPlugin.kt`.
// Зеркало `case "X" in handleMethodCall(...)` Kotlin handler'а. Опечатки в
// одном месте поймаются при review, не silently break MethodChannel.
//
// Вынесено `part`'ом — та же библиотека, тот же приватный доступ из
// [BoxVpnClient]. Имена методов идентичны исходнику.
// -----------------------------------------------------------------------------

class _Methods {
  const _Methods._();

  // Config
  static const saveConfig = 'saveConfig';
  static const getConfig = 'getConfig';
  /// §316 — native `Context.filesDir` (краш-репорты и stderr ядра лежат там,
  /// а НЕ в Dart-овском `getApplicationDocumentsDirectory()` = `app_flutter`).
  static const getFilesDir = 'getFilesDir';
  /// §768 — конфиг на диске собран прошлой версией приложения.
  static const isConfigFromOtherVersion = 'isConfigFromOtherVersion';
  /// §768 — забрать пометку «фоновый старт ждёт пересборки».
  static const takeStartAfterRebuild = 'takeStartAfterRebuild';

  // VPN lifecycle
  static const startVPN = 'startVPN';
  /// Задача 372 — системный запрос разрешения VPN сейчас на экране.
  static const isVpnConsentOpen = 'isVpnConsentOpen';
  // §165 — headless-старт (Debug API/automation, без Activity/consent).
  static const startVpnHeadless = 'startVpnHeadless';
  static const stopVPN = 'stopVPN';
  // §129 — force-stop при зависшем-вхолостую ядре (fire-and-forget).
  static const forceStopVPN = 'forceStopVPN';
  /// Debug API — срок старта и перезапуска ядра в процессе VPN (мс, 0 — по
  /// формуле).
  static const setCoreHangLimit = 'setCoreHangLimit';
  static const getVpnStatus = 'getVpnStatus';
  // Активен ли VPN другого приложения (для диалога «переключиться?» перед стартом).
  static const isForeignVpnActive = 'isForeignVpnActive';
  // Наш туннель остановлен, а сеть приложения идёт через VPN (чужой или
  // наш осиротевший) — быстрый старт WARP не проверяет кандидатов.
  static const isVpnHoldingNetwork = 'isVpnHoldingNetwork';
  // §187 — прошедшие мс с реального старта туннеля (переживает swipe).
  static const getTunnelUptimeMs = 'getTunnelUptimeMs';
  static const getReloadsDone = 'getReloadsDone';

  // Notification + auto-start
  static const setNotificationTitle = 'setNotificationTitle';
  static const setNotificationText = 'setNotificationText';
  static const setAutoStart = 'setAutoStart';
  static const getAutoStart = 'getAutoStart';
  static const setKeepOnExit = 'setKeepOnExit';
  static const getKeepOnExit = 'getKeepOnExit';
  static const getLastCoreStop = 'getLastCoreStop';
  static const clearLastCoreStop = 'clearLastCoreStop';
  // §707 итер. 9 — кнопки уведомления (зеркало native_prefs).
  static const setNotificationStop = 'setNotificationStop';
  static const getNotificationStop = 'getNotificationStop';
  static const setNotificationRestart = 'setNotificationRestart';
  static const getNotificationRestart = 'getNotificationRestart';
  static const setNotificationSend = 'setNotificationSend';
  static const getNotificationSend = 'getNotificationSend';
  // §707 итер. 9 — производные множества выключенных тегов Taildrop и удаление файлов rc.3.
  static const setTaildropTags = 'setTaildropTags';
  static const deleteLegacyPrefs = 'deleteLegacyPrefs';

  // §043 core logs forwarding toggle
  static const setCoreLogsEnabled = 'setCoreLogsEnabled';
  static const getCoreLogsEnabled = 'getCoreLogsEnabled';

  // §345 verbose core logs (live, снимает TRACE/DEBUG-фильтр)
  static const setCoreLogsVerbose = 'setCoreLogsVerbose';
  static const getCoreLogsVerbose = 'getCoreLogsVerbose';
  static const quitApp = 'quitApp';

  // §049 F15 — VPN bypass opt-in
  static const setAllowBypass = 'setAllowBypass';
  static const getAllowBypass = 'getAllowBypass';
  // Разрешение SSH-сервера Tailscale; хранит Kotlin (SecurityFeatures).
  static const setAllowTailscaleSsh = 'setAllowTailscaleSsh';
  static const getAllowTailscaleSsh = 'getAllowTailscaleSsh';
  // §189 — auto_redirect (§124 root-only tproxy); зеркало native_prefs.
  static const setAutoRedirect = 'setAutoRedirect';
  static const getAutoRedirect = 'getAutoRedirect';
  // §192 — has_tun (производное от vpn_mode); гейтит VpnService.prepare().
  // Только set: native читает has_tun напрямую (BootReceiver.hasTun), не через
  // method-channel — getHasTun-handler не нужен.
  static const setHasTun = 'setHasTun';
  // §069 — runtime applied value of allowBypass
  static const getCurrentSessionAllowBypass = 'getCurrentSessionAllowBypass';

  // App enumeration
  static const getInstalledApps = 'getInstalledApps';
  static const getAppIcon = 'getAppIcon';
  static const getAppInfo = 'getAppInfo';

  // System settings
  static const isIgnoringBatteryOptimizations = 'isIgnoringBatteryOptimizations';
  static const getUsageDeviceFacts = 'getUsageDeviceFacts';
  static const getPhoneLanguages = 'getPhoneLanguages';
  static const getNetworkFacts = 'getNetworkFacts';
  static const getPermissionFacts = 'getPermissionFacts';
  static const openBatteryOptimizationSettings = 'openBatteryOptimizationSettings';
  static const openAppDetailsSettings = 'openAppDetailsSettings';
  static const areNotificationsEnabled = 'areNotificationsEnabled';
  static const openNotificationSettings = 'openNotificationSettings';
  static const openVpnSettings = 'openVpnSettings';

  // Background mode
  static const getBackgroundMode = 'getBackgroundMode';
  static const setBackgroundMode = 'setBackgroundMode';

  // Memory limit (§271)
  static const getMemoryLimit = 'getMemoryLimit';
  static const setMemoryLimit = 'setMemoryLimit';

  // §279 — app language mirror (boxvpn_boot) + relabel нативных поверхностей.
  static const setAppLanguage = 'setAppLanguage';
  // §279 Phase 6 — снимок per-app-локалей (33+) для reconciliation (§6.4).
  static const getAppLanguageState = 'getAppLanguageState';

  // Quick Connect
  static const requestAddTile = 'requestAddTile';

  // Diagnostics / introspection
  static const getCoreVersion = 'getCoreVersion';
  static const getMemoryInfo = 'getMemoryInfo';

  /// §324 — каноническая форма конфига через `Libbox.formatConfig()`: тот же
  /// парсер и энкодер, которыми ядро делает снапшот работающего конфига
  /// (kernel SPEC 037 §3). Статический метод, живой сервис не нужен.
  static const formatConfig = 'formatConfig';

  /// §455 — проверка тела узла ядром (`Libbox.checkConfig()`): ворота Save у
  /// узла с JSON-источником, уходящего в конфиг дословно.
  static const checkConfig = 'checkConfig';

  /// Задача 792 — сводка файла набора правил (`Libbox.inspectRuleSet()`,
  /// ядро SPEC 174): статический метод, живой сервис не нужен.
  static const inspectRuleSet = 'inspectRuleSet';

  /// Задача 822 — DNS-запрос серверу сети телефона мимо туннеля.
  static const systemDnsQuery = 'systemDnsQuery';

  // Recovery actions (specs 030, 031)
  static const reloadVPN = 'reloadVPN';
  static const resetNetwork = 'resetNetwork';
  // §341 — диагностические env-ручки quic-go (GSO/ECN) через static Libbox.
  static const setQuicKnob = 'setQuicKnob';

  // §047 Automation API — Dart → native control + outgoing emit.
  static const setAutomationEnabled = 'setAutomationEnabled';
  static const sendAutomationBroadcast = 'sendAutomationBroadcast';
  // Автосмена узла считается в `:bg` (`AutoSwitch.kt`): гейт событий State и
  // теги автогрупп Направлений — зеркала в `boxvpn_boot`.
  static const setAutomationEmitState = 'setAutomationEmitState';
  static const setDirectionAutoTags = 'setDirectionAutoTags';
  // §721 — тумблер Android AppFunctions (зеркало + состояние функций).
  static const setAppFunctionsEnabled = 'setAppFunctionsEnabled';
  // §750 — операции ассистента над работающим ядром (native → ответ
  // Map/List; ошибка — `{"error":{...}}`); индекс — аргументом `index`.
  static const assistantOverview = 'assistantOverview';
  static const assistantListExits = 'assistantListExits';
  static const assistantCheckUrl = 'assistantCheckUrl';
  static const assistantCheckExit = 'assistantCheckExit';
  static const assistantFindApps = 'assistantFindApps';
  static const assistantAppRoute = 'assistantAppRoute';
  static const assistantSelectExit = 'assistantSelectExit';
  // §047 Шаг 2 — mirror активной ноды/группы для Locale condition-плагина.
  static const setAutomationActiveState = 'setAutomationActiveState';

  // §047 — native → Dart incoming intent dispatch (handled on this same
  // MethodChannel via setMethodCallHandler).
  static const automationAction = 'automationAction';
  // §750 — native → Dart: шлюз ассистента к Debug API
  // (`{method, path, body?}` → `{status, body}`).
  static const assistantCall = 'assistantCall';

  // §207 — обобщённый pprof-снимок через libbox PProfServer. Один метод на
  // все профили (goroutine/profile/heap/allocs/block/mutex/threadcreate).
  static const pprofProfile = 'pprofProfile';
}
