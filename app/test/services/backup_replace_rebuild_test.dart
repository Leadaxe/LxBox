import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/home/bootstrap_rebuild.dart';
import 'package:lxbox/services/backup_service.dart';
import 'package:lxbox/services/config_dirty_check.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/pending_group_picks.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/services/workspaces/workspace_controller.dart';

import '../parser/engine_test_setup.dart';
import '../storage_migration/golden_harness.dart';

/// 781 (issue #237) — полная замена бэкапом без перезапуска приложения.
///
/// Дефекты: при пустом списке источников новый `HomeScreen` не пересобирал
/// конфиг (старые серверы оставались); быстрое восстановление с главной шло
/// мимо remount и флага; `configDirty` поднимался после записи, и `_save()`
/// успевал выровнять mtime старого конфига; старый контроллер мог записать
/// свой набор посреди импорта; подписки из бэкапа с `lastUpdated` не
/// скачивались.
///
/// Все входы восстановления идут через
/// `WorkspaceController.runExternalWrite`, здесь он проверяется на настоящем
/// `BackupService` (тот же вызов, что у экрана Backup, приёма с телефона и
/// быстрого восстановления с главной).
void main() {
  setUpAll(loadEngineSections);
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    LocaleController.I.setting = 'en';
    await TemplateLoader.load();
  });
  tearDownAll(() {
    TemplateLoader.invalidate();
    LocaleController.I.setting = 'system';
  });

  UserServer manual(String id, String name, String host) => UserServer(
        id: id,
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        rawBody: 'vless://11111111-1111-1111-1111-111111111111'
            '@$host:443?type=ws&security=tls#$name',
      );

  SubscriptionServers sub(String url) => SubscriptionServers(
        id: url.split('/').last,
        name: url.split('/').last,
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: url,
        // Свежий: обычный проход `appStart` такую подписку пропустил бы.
        lastUpdated: DateTime.now(),
      );

  late StorageSandbox box;
  setUp(() async {
    // Задача 811 — очередь файла пар прошлого теста сюда не тянется.
    PendingGroupPicks.resetForTesting();
    box = await StorageSandbox.create();
    ConfigDirtyCheck.resetForTesting();
    WorkspaceController.I.takePendingSubscriptionRefresh();
  });
  tearDown(() async {
    // Задача 811 — загрузка слота и внешняя запись правят файл пар;
    // дождаться очереди до снятия моков и удаления каталогов.
    await PendingGroupPicks.read();
    PendingGroupPicks.resetForTesting();
    await box.dispose();
  });

  File configFile() => File('${box.docsPath}/singbox_config.json');

  /// Файл бэкапа «другого устройства» с набором [lists]; хранилище после
  /// экспорта сбрасывается.
  Future<String> backupOf(List<ServerList> lists) async {
    await SettingsStorage.saveServerLists(lists);
    final raw = await const BackupService()
        .buildExport(include: BackupCategory.values.toSet());
    await box.dispose();
    box = await StorageSandbox.create();
    SettingsStorage.resetCacheForTesting();
    return raw;
  }

  /// Устройство до восстановления: старый ручной сервер, конфиг собран и
  /// записан (как `saveParsedConfig`), флаг снят — всё актуально.
  Future<SubscriptionController> oldDevice() async {
    await SettingsStorage.saveServerLists([manual('old', 'OldSrv', 'old.example')]);
    final c = SubscriptionController();
    await c.init();
    await c.rehydrationDone;
    final cfg = await c.generateConfig();
    expect(cfg, contains('OldSrv'));
    await configFile().writeAsString(cfg!);
    SettingsStorage.configDirty = false;
    await SettingsStorage.flushToDisk();
    // Сборка была час назад: mtime-сравнение секундное, и в одной секунде
    // «настройки новее конфига» не различить.
    final past = DateTime.now().subtract(const Duration(hours: 1));
    await configFile().setLastModified(past);
    await box.settingsFile.setLastModified(past);
    expect(await ConfigDirtyCheck.isDirty(), isFalse);
    return c;
  }

  /// Replace целиком через общий вход — как restore с экрана Backup и с
  /// пустой главной.
  Future<BackupApplyResult> restoreReplace(String raw,
      {Future<void> Function()? duringWrite}) async {
    const service = BackupService();
    final contents = await service.parseImport(raw);
    return WorkspaceController.I.runExternalWrite(() async {
      final r = await service.applyImport(contents,
          merge: false, include: contents.availableCategories());
      await duringWrite?.call();
      return r;
    });
  }

  /// Новый `HomeScreen` после remount: контроллер читает хранилище, решение
  /// бутстрапа, при `rebuild` — сборка.
  Future<({SubscriptionController c, BootstrapConfigAction action, String? cfg})>
      newHome({required bool tunnelUp}) async {
    final c = SubscriptionController();
    await c.init();
    await c.rehydrationDone;
    final action = bootstrapConfigAction(
      hasEntries: c.entries.isNotEmpty,
      emptyConfig: !configFile().existsSync(),
      tunnelUp: tunnelUp,
      dirty: c.configDirty,
    );
    final cfg = action == BootstrapConfigAction.rebuild
        ? await c.generateConfig()
        : null;
    return (c: c, action: action, cfg: cfg);
  }

  for (final tunnelUp in [false, true]) {
    final vpn = tunnelUp ? 'VPN вкл' : 'VPN выкл';

    test('$vpn: Replace ручными серверами и подпиской — старый сервер уходит '
        'из конфига, новые в нём, подписки скачиваются принудительно',
        () async {
      final raw = await backupOf([
        manual('new', 'NewSrv', 'new.example'),
        sub('http://x/newsub'),
      ]);
      final old = await oldDevice();
      final genBefore = WorkspaceController.I.generation;

      await restoreReplace(raw);

      expect(WorkspaceController.I.generation, genBefore + 1);
      expect(old.stale, isTrue);
      // Флаг поднят до записи: mtime конфига не выровнен, и после смерти
      // процесса старт тоже пересоберёт.
      expect(await ConfigDirtyCheck.isDirty(), isTrue,
          reason: 'старый конфиг на диске не выглядит свежим');
      expect(WorkspaceController.I.takePendingSubscriptionRefresh(), isTrue,
          reason: 'новый HomeScreen скачает подписки принудительно');

      final home = await newHome(tunnelUp: tunnelUp);
      expect(home.c.entries, hasLength(2));
      expect(home.action, BootstrapConfigAction.rebuild);
      expect(home.cfg, isNotNull);
      expect(home.cfg, contains('NewSrv'));
      expect(home.cfg, isNot(contains('OldSrv')));
      expect(home.c.configDirty, isFalse);
    });

    // Бэкап без серверов с экрана Backup серверы получателя не трогает
    // (§599: категория не выбрана). Пустой список после замены даёт полная
    // замена документа — `POST /backup/import` с блоком `storage`.
    test('$vpn: замена документом без источников — старый конфиг '
        'пересобирается без старых серверов', () async {
      await oldDevice();

      await WorkspaceController.I
          .runExternalWrite(() => SettingsStorage.replaceRaw({}));

      final home = await newHome(tunnelUp: tunnelUp);
      expect(home.c.entries, isEmpty);
      expect(home.action, BootstrapConfigAction.rebuild,
          reason: 'источников нет, а старый конфиг на диске есть');
      expect(home.cfg, isNotNull);
      expect(home.cfg, isNot(contains('OldSrv')));
    });
  }

  test('мутация старого контроллера посреди записи не затирает импорт',
      () async {
    final raw = await backupOf([manual('new', 'NewSrv', 'new.example')]);
    final old = await oldDevice();

    await restoreReplace(raw, duringWrite: () async {
      expect(old.stale, isTrue, reason: 'stale уже во время записи');
      await old.toggleAt(0);
    });

    await SettingsStorage.flushToDisk();
    SettingsStorage.resetCacheForTesting();
    final lists = await SettingsStorage.getServerLists();
    expect(lists.map((l) => l.id), ['new']);
    expect(lists.single.enabled, isTrue);
  });

  test('replaceRaw в обход общего входа тоже поднимает флаг до записи',
      () async {
    await oldDevice();
    await SettingsStorage.replaceRaw({});
    expect(SettingsStorage.configDirty, isTrue);
    expect(await ConfigDirtyCheck.isDirty(), isTrue);
  });

  group('bootstrapConfigAction', () {
    const a = BootstrapConfigAction.configLoadError;
    const r = BootstrapConfigAction.rebuild;
    const n = BootstrapConfigAction.none;
    // (hasEntries, emptyConfig, tunnelUp, dirty) → действие.
    const table = <(bool, bool, bool, bool, BootstrapConfigAction)>[
      (true, true, true, false, a),
      (true, true, true, true, a),
      (true, true, false, false, r),
      (true, false, false, true, r),
      (true, false, true, true, r),
      (true, false, false, false, n),
      (true, false, true, false, n),
      // 781 — замена без источников при старом конфиге.
      (false, false, false, true, r),
      (false, false, true, true, r),
      (false, false, false, false, n),
      // Первый запуск: ни источников, ни конфига.
      (false, true, false, true, n),
      (false, true, false, false, n),
      (false, true, true, true, n),
    ];
    for (final (e, empty, up, dirty, want) in table) {
      test('entries=$e emptyConfig=$empty tunnelUp=$up dirty=$dirty → '
          '${want.name}', () {
        expect(
          bootstrapConfigAction(
              hasEntries: e, emptyConfig: empty, tunnelUp: up, dirty: dirty),
          want,
        );
      });
    }
  });
}
