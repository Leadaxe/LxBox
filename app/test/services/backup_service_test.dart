import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/source_chain.dart';
import 'package:lxbox/services/backup_service.dart';
import 'package:lxbox/services/dns/preset_full_names.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';

/// §607 — канал нативных методов VPN (зеркало тумблеров пишет и туда).
const _vpnMethods = MethodChannel('com.leadaxe.lxbox/methods');

/// §040 backup-restore — round-trip и edge cases для нового single-format
/// (`storage` + `vpn_settings` блоки).
void main() {
  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_backup_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationDocumentsDirectory' ||
          call.method == 'getApplicationDocumentsPath') {
        return tmp.path;
      }
      return null;
    });
    SettingsStorage.resetCacheForTesting();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  /// Полный snapshot который имитирует «реальное» состояние юзера в форме
  /// хранения §439: vars + rules + tun_apps + sources + dns.
  Map<String, dynamic> sampleSnapshot() => {
        'storage_version': 1,
        'vars': {
          'log_level': 'info',
          'auto_update_subs': 'true',
          'auto_record_wifi_history': 'true',
          'wifi_history':
              '[{"ssid":"Home","bssid":"aa:bb:cc:dd:ee:ff","last_seen":"2026-05-10T12:00:00Z"}]',
          'debug_enabled': 'true',
          'debug_token': 'secret-token-xyz',
          'debug_port': '9269',
        },
        'rules': [
          {
            'kind': 'inline',
            'id': 'rule-1',
            'name': 'Ru Apps',
            'enabled': true,
            'body': {
              'package_name': ['ru.tinkoff.investing', 'com.vkontakte.android'],
              'outbound': 'vpn-2',
            },
          },
        ],
        'tun_apps': {
          'mode': 'allow',
          'packages': ['com.example.app'],
        },
        'sources': [
          {
            'kind': 'subscription',
            'id': 'src-1',
            'name': 'My subs',
            'enabled': true,
            'url': 'https://example.com/sub',
            'update': {'interval_hours': 24},
          },
        ],
        'route_final': 'vpn-1',
        // §221 — directions (живая модель роутинга §125) + guard миграции.
        'directions': [
          {'tag': 'vpn-1', 'label': 'Main', 'enabled': true},
          {'tag': 'vpn-2', 'label': 'Backup', 'enabled': true},
        ],
        'directions_migrated': true,
        'enabled_groups': ['group-a'],
        'dns': {
          'servers': [
            {
              'kind': 'user',
              'tag': 'cloudflare',
              'enabled': true,
              'body': {'type': 'udp', 'server': '1.1.1.1'},
            },
          ],
        },
      };

  Future<void> seedStorage(Map<String, dynamic> snapshot) async {
    await SettingsStorage.replaceRaw(snapshot);
  }

  test('exportRaw returns deep copy of full storage', () async {
    final snap = sampleSnapshot();
    await seedStorage(snap);
    final raw = await SettingsStorage.exportRaw();
    expect(raw['vars'], isA<Map<String, dynamic>>());
    expect((raw['rules'] as List).length, 1);
    // Mutating returned map должно не аффектить storage (deep clone).
    raw['vars']['log_level'] = 'debug';
    final fresh = await SettingsStorage.exportRaw();
    expect(fresh['vars']['log_level'], 'info');
  });

  test('replaceRaw with merge=false overwrites everything', () async {
    await seedStorage(sampleSnapshot());
    await SettingsStorage.replaceRaw({
      'vars': {'log_level': 'warn'},
    });
    expect(await SettingsStorage.getVar('log_level', ''), 'warn');
    final cr = await SettingsStorage.getCustomRules();
    expect(cr, isEmpty);
  });

  // §413 — экспорт по умолчанию не несёт Debug API (токен — секрет); полная
  // замена молча гасила Debug API устройства. Ключа нет в файле → не трогать.
  test('replaceRaw merge=false keeps device Debug API keys absent in snapshot',
      () async {
    await seedStorage(sampleSnapshot());
    await SettingsStorage.replaceRaw({
      'vars': {'log_level': 'warn'},
    });
    expect(await SettingsStorage.getVar('log_level', ''), 'warn');
    expect(await SettingsStorage.getVar('debug_enabled', ''), 'true');
    expect(await SettingsStorage.getVar('debug_token', ''), 'secret-token-xyz');
    expect(await SettingsStorage.getVar('debug_port', ''), '9269');
    expect(await SettingsStorage.getVar('auto_update_subs', ''), '',
        reason: 'остальные vars заменены целиком, как и раньше');
  });

  test('replaceRaw merge=false: Debug API keys from snapshot win', () async {
    await seedStorage(sampleSnapshot());
    await SettingsStorage.replaceRaw({
      'vars': {'debug_port': '8642', 'debug_enabled': 'false'},
    });
    expect(await SettingsStorage.getVar('debug_port', ''), '8642');
    expect(await SettingsStorage.getVar('debug_enabled', ''), 'false');
    expect(await SettingsStorage.getVar('debug_token', ''), 'secret-token-xyz',
        reason: 'отсутствующий в файле ключ переносится');
  });

  // §447 — флаги стартовых промптов — свойство устройства: полная замена их
  // не сбрасывает (иначе после restore заново всплывали Add tile и Check for
  // updates?). `wizard_*` из файла не приходят (нет в allowlist).
  test('replaceRaw merge=false keeps startup prompt flags', () async {
    await seedStorage(sampleSnapshot());
    for (final k in SettingsStorage.startupPromptVarKeys) {
      await SettingsStorage.setVar(k, '1');
    }
    await SettingsStorage.replaceRaw({
      'vars': {
        'log_level': 'warn',
        SettingsStorage.addTilePromptVar: '0',
        SettingsStorage.notificationPromptVar: '0',
      },
    });
    expect(await SettingsStorage.getVar(SettingsStorage.batteryPromptVar, ''),
        '1');
    expect(await SettingsStorage.getVar(SettingsStorage.updateCheckPromptVar, ''),
        '1');
    expect(await SettingsStorage.getVar(SettingsStorage.addTilePromptVar, ''),
        '1', reason: 'wizard_* из файла не импортируется — остаётся флаг устройства');
    expect(
        await SettingsStorage.getVar(SettingsStorage.notificationPromptVar, ''),
        '1',
        reason: '§600 — флаг уведомлений обрабатывается как wizard_*');
  });

  // Ключи, которые приложение пишет в vars само, импорт своего же бэкапа
  // принимает: без этого скрытое предупреждение о цепочке после
  // восстановления возвращалось, а сводка называла его «unknown keys».
  for (final merge in [false, true]) {
    test('export → import (merge=$merge): ключи приложения не unknown',
        () async {
      const all = {
        BackupCategory.serverLists,
        BackupCategory.routing,
        BackupCategory.appSettings,
        BackupCategory.debugConfig,
      };
      await seedStorage(sampleSnapshot());
      await SettingsStorage.setDismissedChainTroubleStamp('via-test|1');
      await SettingsStorage.setVar('donate_cache_json', '{"methods":[]}');
      final svc = const BackupService();
      final exported = await svc.buildExport(include: all);
      // Получатель без отметки: при Merge своё значение получателя сильнее.
      await SettingsStorage.removeVar('dismissed_chain_trouble_stamp');
      final apply = await svc.applyImport(await svc.parseImport(exported),
          merge: merge, include: all);
      expect(apply.errors, isEmpty);
      expect(apply.droppedKeys, isEmpty);
      expect(await SettingsStorage.getDismissedChainTroubleStamp(),
          'via-test|1');
    });
  }

  // §600 — флаги стартовых промптов едут в экспорт, импорт их не применяет и
  // не считает неизвестными ключами; default-deny для чужих ключей прежний.
  group('§600 — флаги стартовых промптов при импорте', () {
    const all = {
      BackupCategory.serverLists,
      BackupCategory.routing,
      BackupCategory.appSettings,
      BackupCategory.debugConfig,
    };

    for (final merge in [false, true]) {
      test('export → import (merge=$merge): флаги не в droppedKeys, '
          'на получателе прежние', () async {
        await seedStorage(sampleSnapshot());
        for (final k in SettingsStorage.startupPromptVarKeys) {
          await SettingsStorage.setVar(k, '1');
        }
        final svc = const BackupService();
        final exported = await svc.buildExport(include: all);
        final vars = (jsonDecode(exported) as Map)['storage']['vars'] as Map;
        for (final k in SettingsStorage.startupPromptVarKeys) {
          expect(vars[k], '1', reason: '$k едет в экспорт');
        }
        // Получатель: свои значения флагов.
        for (final k in SettingsStorage.startupPromptVarKeys) {
          await SettingsStorage.setVar(k, '0');
        }
        final apply = await svc.applyImport(await svc.parseImport(exported),
            merge: merge, include: all);
        expect(apply.errors, isEmpty);
        expect(apply.droppedKeys, isEmpty);
        for (final k in SettingsStorage.startupPromptVarKeys) {
          expect(await SettingsStorage.getVar(k, ''), '0',
              reason: '$k из файла не взят');
        }
      });

      test('031F — значение не из списка с экрана не применяется '
          '(merge=$merge)', () async {
        await SettingsStorage.setVar('tun_stack', 'system');
        await SettingsStorage.setNodeSort('nameAsc', const []);
        const svc = BackupService();
        final file = jsonEncode({
          'app': 'lxbox',
          'kind': 'backup',
          'storage': {
            'storage_version': 1,
            'vars': {'tun_stack': 'lwip', 'mtu_align': 'fill'},
            'node_sort_mode': 'latency',
          },
        });
        final apply = await svc.applyImport(await svc.parseImport(file),
            merge: merge, include: all);
        expect(apply.errors, isEmpty);
        expect(apply.droppedKeys,
            unorderedEquals(['vars.tun_stack', 'node_sort_mode']));
        expect(await SettingsStorage.getVar('tun_stack', ''), 'system');
        expect(await SettingsStorage.getVar('mtu_align', ''), 'fill');
        expect((await SettingsStorage.getNodeSort()).mode, 'nameAsc');
      });

      test('чужой ключ рядом с флагами отбрасывается (merge=$merge)',
          () async {
        await seedStorage(sampleSnapshot());
        final dropped = await SettingsStorage.replaceRaw({
          'vars': {
            for (final k in SettingsStorage.startupPromptVarKeys) k: '1',
            'alien_var_600': 'x',
          },
        }, merge: merge);
        expect(dropped, ['vars.alien_var_600']);
        final raw = await SettingsStorage.exportRaw();
        expect((raw['vars'] as Map).containsKey('alien_var_600'), isFalse);
      });
    }
  });

  // §611 — ядро lx.12 удалило `urltest.passive_check`: ключ стораджа
  // `urltest_passive_check` в бэкап не пишется, из старого бэкапа молча
  // игнорируется (не в droppedKeys), значение получателя живёт до миграции §612.
  group('§611 — снятый urltest_passive_check', () {
    const all = {
      BackupCategory.serverLists,
      BackupCategory.routing,
      BackupCategory.appSettings,
      BackupCategory.debugConfig,
    };

    Future<void> seedWithPassiveCheck(bool value) async {
      await seedStorage(sampleSnapshot());
      final raw = await SettingsStorage.exportRaw()
        ..['urltest_passive_check'] = value;
      File('${tmp.path}/lxbox_settings.json')
          .writeAsStringSync(jsonEncode(raw));
      SettingsStorage.resetCacheForTesting();
      expect((await SettingsStorage.exportRaw())['urltest_passive_check'],
          value,
          reason: 'посев получателя');
    }

    for (final merge in [false, true]) {
      test('старый бэкап с ключом: импорт успешен, ключ молча мимо '
          '(merge=$merge)', () async {
        await seedWithPassiveCheck(false);
        final svc = const BackupService();
        final exported = await svc.buildExport(include: all);
        final doc = jsonDecode(exported) as Map<String, dynamic>;
        final storage = doc['storage'] as Map<String, dynamic>;
        expect(storage.containsKey('urltest_passive_check'), isFalse,
            reason: 'в экспорт снятый ключ не едет');
        storage['urltest_passive_check'] = true; // как в бэкапе до §611
        final apply = await svc.applyImport(
            await svc.parseImport(jsonEncode(doc)),
            merge: merge,
            include: all);
        expect(apply.errors, isEmpty);
        expect(apply.droppedKeys, isEmpty);
        // Значение из файла не взято, своё у получателя сохранилось (§612).
        expect((await SettingsStorage.exportRaw())['urltest_passive_check'],
            isFalse);
      });
    }
  });

  test('replaceRaw with merge=true preserves untouched keys', () async {
    await seedStorage(sampleSnapshot());
    await SettingsStorage.replaceRaw(
      {
        'vars': {'log_level': 'warn'},
      },
      merge: true,
    );
    // §633 — Merge не затирает: значение получателя остаётся.
    expect(await SettingsStorage.getVar('log_level', ''), 'info');
    expect(await SettingsStorage.getVar('auto_update_subs', ''), 'true');
    final cr = await SettingsStorage.getCustomRules();
    expect(cr.length, 1, reason: 'custom_rules must be preserved on merge');
  });

  group('BackupService.buildExport', () {
    test('full export contains storage + metadata, no vpn_settings without toggle',
        () async {
      await seedStorage(sampleSnapshot());
      final svc = const BackupService();
      final json = await svc.buildExport(include: {
        BackupCategory.serverLists,
        BackupCategory.routing,
        BackupCategory.appSettings,
        BackupCategory.debugConfig,
      });
      final parsed = jsonDecode(json) as Map<String, dynamic>;
      expect(parsed['app'], 'lxbox');
      expect(parsed['kind'], 'backup');
      expect(parsed['created_at'], isA<String>());
      expect(parsed.containsKey('version'), isFalse,
          reason: 'new format does not use schema version');
      expect(parsed['storage'], isA<Map>());
      expect(parsed.containsKey('vpn_settings'), isFalse);
      final st = parsed['storage'] as Map<String, dynamic>;
      expect(st['rules'], isA<List>());
      expect(st['storage_version'], 3);
      expect(st['tun_apps'], isA<Map>());
      expect(st['vars']['debug_token'], 'secret-token-xyz');
    });

    test('without debugConfig — debug-keys are stripped from vars', () async {
      await seedStorage(sampleSnapshot());
      final svc = const BackupService();
      final json = await svc.buildExport(include: {
        BackupCategory.serverLists,
        BackupCategory.routing,
        BackupCategory.appSettings,
      });
      final parsed = jsonDecode(json) as Map<String, dynamic>;
      final vars = (parsed['storage'] as Map<String, dynamic>)['vars']
          as Map<String, dynamic>;
      expect(vars.containsKey('debug_token'), isFalse);
      expect(vars.containsKey('debug_port'), isFalse);
      expect(vars.containsKey('debug_enabled'), isFalse);
      expect(vars['log_level'], 'info');
    });

    test('only debugConfig — keeps only debug-keys', () async {
      await seedStorage(sampleSnapshot());
      final svc = const BackupService();
      final json =
          await svc.buildExport(include: {BackupCategory.debugConfig});
      final parsed = jsonDecode(json) as Map<String, dynamic>;
      final vars = (parsed['storage'] as Map<String, dynamic>)['vars']
          as Map<String, dynamic>;
      expect(vars.keys.toSet(),
          {'debug_enabled', 'debug_token', 'debug_port'});
      expect((parsed['storage'] as Map).containsKey('rules'), isFalse);
      expect((parsed['storage'] as Map).containsKey('sources'), isFalse);
      expect((parsed['storage'] as Map)['storage_version'], 3,
          reason: 'признак формы едет при любом наборе категорий');
    });

    test('only routing — top-level routing keys + no vars', () async {
      await seedStorage(sampleSnapshot());
      final svc = const BackupService();
      final json =
          await svc.buildExport(include: {BackupCategory.routing});
      final parsed = jsonDecode(json) as Map<String, dynamic>;
      final st = parsed['storage'] as Map<String, dynamic>;
      expect(st.containsKey('rules'), isTrue);
      expect(st.containsKey('tun_apps'), isTrue);
      expect(st.containsKey('route_final'), isTrue);
      expect(st.containsKey('enabled_groups'), isTrue);
      expect(st.containsKey('dns'), isTrue);
      // Источники — категория Server lists: в routing едут только цепочки.
      expect((st['sources'] as List? ?? const []), isEmpty);
      expect(st.containsKey('vars'), isFalse);
    });

    test('§221 — ключи directions + directions_migrated экспортируются в routing',
        () async {
      await seedStorage(sampleSnapshot());
      final svc = const BackupService();
      final json = await svc.buildExport(include: {BackupCategory.routing});
      final st = (jsonDecode(json) as Map<String, dynamic>)['storage']
          as Map<String, dynamic>;
      // Регрессия: directions был в allowlist restore, но НЕ в export →
      // вся модель роутинг-Направлений §125 терялась при backup на новом устройстве.
      expect(st.containsKey('directions'), isTrue,
          reason: 'directions обязаны попадать в backup (§125 модель роутинга)');
      expect((st['directions'] as List), hasLength(2));
      expect(st.containsKey('directions_migrated'), isTrue,
          reason: 'guard миграции — иначе миграция пере-сработает поверх restore');
      // §393 A2 — легаси-пара ТОЛЬКО на restore: новый архив её не пишет.
      expect(st.containsKey('channels'), isFalse);
      expect(st.containsKey('channels_migrated'), isFalse);
    });

    // §221 — инвариант против будущих забытых ключей: КАЖДЫЙ top-level ключ из
    // allowedTopLevelKeys (restore принимает) должен экспортироваться при
    // include={all} (иначе data-loss при backup, как было с directions).
    test('§221 — allowlist ⊆ export (все категории)', () async {
      // Снапшот с непустым значением для каждого allowlist-ключа.
      final snap = <String, dynamic>{};
      for (final k in SettingsStorage.allowedTopLevelKeys) {
        snap[k] = switch (k) {
          'vars' => {'log_level': 'info'},
          'storage_version' => 1,
          'sources' => [
              {'kind': 'subscription', 'id': 's', 'name': 'n', 'url': 'http://x'},
              {'kind': 'chain', 'tag': 'c', 'hops': []},
            ],
          'dns' || 'tun_apps' || 'vpn_mode' || 'ping_options' ||
          'warp_account' || 'masque_account' =>
            {'_probe': 1},
          'directions' || 'rules' || 'node_manual_order' || 'enabled_groups' =>
            ['_probe'],
          'directions_migrated' || 'presets_migrated' ||
          'interrupt_connections_on_switch' =>
            true,
          // 031F — режим не из списка импорт не применяет.
          'node_sort_mode' => 'manual',
          _ => '_probe', // строковые: route_final, ...
        };
      }
      await seedStorage(snap);
      final svc = const BackupService();
      final json = await svc.buildExport(include: {
        BackupCategory.serverLists,
        BackupCategory.routing,
        BackupCategory.appSettings,
        BackupCategory.debugConfig,
        BackupCategory.vpnSettings,
      });
      final st = (jsonDecode(json) as Map<String, dynamic>)['storage']
          as Map<String, dynamic>;
      // §393 A2 — легаси-пары `channels`/`channels_migrated` в allowlist НЕТ:
      // их переименовывает миграция формы хранения до allowlist'а (§439),
      // симметрия §221 полная.
      final missing = SettingsStorage.allowedTopLevelKeys
          .where((k) => !st.containsKey(k))
          .toList();
      for (final k in const ['channels', 'channels_migrated']) {
        expect(st.containsKey(k), isFalse,
            reason: 'легаси-ключ $k не должен попадать в новый архив');
      }
      expect(missing, isEmpty,
          reason: 'ключи в allowlist restore, но НЕ в export → потеря при '
              'backup. Добавь в _topLevelRoutingKeys/_topLevelAppKeys '
              '(backup_service.dart): $missing');
    });

    // §349 — auto_ping_on_start был единственным var-сиротой: писался через
    // setVar, но не входил ни в allowlist, ни в template → export клал,
    // default-deny импорта дропал («1 unknown keys skipped» на свой же бэкап).
    test('§349 — auto_ping_on_start ∈ appFeatureFlagVars allowlist', () {
      expect(
          SettingsStorage.allowedVarKeys(const [])
              .contains('auto_ping_on_start'),
          isTrue,
          reason: 'настройка обязана переживать restore (§221-симметрия)');
    });

    // §279 — полный export→import round-trip сохраняет app_language.
    test('§279 — app_language переживает export→import round-trip', () async {
      await seedStorage({
        'vars': {'app_language': 'ru'},
      });
      final exported = await SettingsStorage.exportRaw();
      SettingsStorage.resetCacheForTesting();
      await SettingsStorage.replaceRaw(exported);
      expect(await SettingsStorage.getAppLanguage(), 'ru');
    });
  });

  group('BackupService.parseImport', () {
    test('rejects non-JSON', () async {
      final svc = const BackupService();
      await expectLater(svc.parseImport('not json'),
          throwsA(isA<FormatException>()));
    });

    test('rejects file without app/kind markers', () async {
      final svc = const BackupService();
      await expectLater(
          svc.parseImport(jsonEncode({'storage': {}})),
          throwsA(isA<FormatException>()));
    });

    test('rejects legacy format (no storage key)', () async {
      final svc = const BackupService();
      final legacy = {
        'app': 'lxbox',
        'kind': 'backup',
        'version': 1,
        'vars': {'log_level': 'info'},
      };
      await expectLater(
          svc.parseImport(jsonEncode(legacy)),
          throwsA(isA<FormatException>().having(
              (e) => e.message, 'message', contains('Unsupported'))));
    });

    test('parses minimal valid backup', () async {
      final svc = const BackupService();
      final raw = jsonEncode({
        'app': 'lxbox',
        'kind': 'backup',
        'created_at': '2026-05-10T12:00:00Z',
        'storage': {
          'vars': {'log_level': 'debug'},
        },
      });
      final c = await svc.parseImport(raw);
      expect(c.storage, isNotNull);
      expect(c.vpnSettings, isNull);
      expect(c.createdAt?.year, 2026);
    });
  });

  test('round-trip: export → reset → import → bytewise equal', () async {
    final original = sampleSnapshot();
    await seedStorage(original);
    final svc = const BackupService();
    final exported = await svc.buildExport(include: {
      BackupCategory.serverLists,
      BackupCategory.routing,
      BackupCategory.appSettings,
      BackupCategory.debugConfig,
    });

    // Wipe storage by replacing with empty.
    await SettingsStorage.replaceRaw({});
    expect(await SettingsStorage.getCustomRules(), isEmpty);

    // Restore.
    final contents = await svc.parseImport(exported);
    final apply = await svc.applyImport(
      contents,
      merge: false,
      include: {
        BackupCategory.serverLists,
        BackupCategory.routing,
        BackupCategory.appSettings,
        BackupCategory.debugConfig,
      },
    );
    expect(apply.errors, isEmpty);
    expect(apply.serverListsApplied, 1);

    // Compare key fields.
    final restored = await SettingsStorage.exportRaw();
    expect(restored['rules'], original['rules']);
    expect(restored['tun_apps'], original['tun_apps']);
    expect(restored['route_final'], original['route_final']);
    expect(restored['enabled_groups'], original['enabled_groups']);
    expect(restored['dns'], original['dns']);
    expect(restored['storage_version'], 3);
    expect((restored['vars'] as Map)['log_level'], 'info');
    expect((restored['vars'] as Map)['debug_token'], 'secret-token-xyz');
    expect((restored['vars'] as Map)['wifi_history'],
        original['vars']['wifi_history']);
    expect(restored['sources'], original['sources']);
  });

  test('§248 — detour-роль Направления переживает backup round-trip', () async {
    // Restore пишет raw JSON мимо UI/storage-мутаторов — поле `detour`
    // обязано пережить export→restore и прочитаться в Direction.isDetour
    // (parse-гейт fromJson валидную роль не срезает).
    await seedStorage({
      'directions': [
        {'tag': 'vpn-1', 'label': 'Main', 'enabled': true},
        {'tag': 'vpn-2', 'label': 'Relay', 'enabled': true, 'detour': true},
      ],
      'directions_migrated': true,
    });
    final svc = const BackupService();
    final exported = await svc.buildExport(include: {BackupCategory.routing});
    // Сырое поле в самом бэкапе (формат переживает и ручную правку файла).
    final st = (jsonDecode(exported) as Map<String, dynamic>)['storage']
        as Map<String, dynamic>;
    expect(((st['directions'] as List)[1] as Map)['detour'], isTrue);

    // Wipe → restore.
    await SettingsStorage.replaceRaw({});
    final contents = await svc.parseImport(exported);
    final apply = await svc.applyImport(contents,
        merge: false, include: {BackupCategory.routing});
    expect(apply.errors, isEmpty);

    final restored = await SettingsStorage.getDirections();
    final vpn2 = restored.firstWhere((c) => c.tag == 'vpn-2');
    expect(vpn2.isDetour, isTrue,
        reason: 'detour-роль не должна теряться при restore');
    expect(restored.firstWhere((c) => c.tag == 'vpn-1').isDetour, isFalse);
  });

  test('§274 — detour+include_block переживают round-trip оба', () async {
    // §274 снял взаимоисключение ролей §248: detour-Направление — валидная цель
    // правил, парс-гейт fromJson больше не коэрсит include_block у detour.
    // Оба поля обязаны пережить export→restore как есть.
    await seedStorage({
      'directions': [
        {'tag': 'vpn-1', 'label': 'Main', 'enabled': true},
        {
          'tag': 'vpn-2',
          'label': 'Relay',
          'enabled': true,
          'detour': true,
          'include_block': true,
        },
      ],
      'directions_migrated': true,
    });
    final svc = const BackupService();
    final exported = await svc.buildExport(include: {BackupCategory.routing});

    await SettingsStorage.replaceRaw({});
    final contents = await svc.parseImport(exported);
    final apply = await svc.applyImport(contents,
        merge: false, include: {BackupCategory.routing});
    expect(apply.errors, isEmpty);

    final restored = await SettingsStorage.getDirections();
    final vpn2 = restored.firstWhere((c) => c.tag == 'vpn-2');
    expect(vpn2.isDetour, isTrue);
    expect(vpn2.includeBlock, isTrue,
        reason: 'include_block у detour-Направления не должен коэрситься (§274)');
  });

  group('§159 — allowlist (default-deny) на импорте', () {
    test('replaceRaw отбрасывает чужеродный top-level ключ', () async {
      final dropped = await SettingsStorage.replaceRaw({
        'storage_version': 1,
        'vars': {'log_level': 'info'},
        'rules': [],
        'totally_random_field_12345': {'nested': 'garbage'},
        'another_alien_key': 'x',
      });
      expect(dropped, containsAll(['totally_random_field_12345', 'another_alien_key']));
      final raw = await SettingsStorage.exportRaw();
      expect(raw.containsKey('totally_random_field_12345'), isFalse,
          reason: 'чужеродный top-level ключ не должен попасть в storage');
      expect(raw.containsKey('another_alien_key'), isFalse);
      // Валидные ключи остаются.
      expect((raw['vars'] as Map)['log_level'], 'info');
    });

    test('replaceRaw отбрасывает чужой vars-подключ, оставляет известные',
        () async {
      final dropped = await SettingsStorage.replaceRaw({
        'vars': {
          'log_level': 'debug', // template-var → ok
          'auto_update_subs': 'false', // app-флаг → ok
          'haptic_enabled': 'false', // app-флаг (был не в STORAGE.md) → ok
          'alien_var_xyz': 'should_be_dropped', // чужой → drop
        },
      });
      expect(dropped, contains('vars.alien_var_xyz'));
      final raw = await SettingsStorage.exportRaw();
      final vars = raw['vars'] as Map;
      expect(vars['log_level'], 'debug');
      expect(vars['auto_update_subs'], 'false');
      expect(vars['haptic_enabled'], 'false');
      expect(vars.containsKey('alien_var_xyz'), isFalse,
          reason: 'неизвестный var отбрасывается allowlist\'ом');
    });

    test('§219 — warp_account/masque_account переживают restore', () async {
      final dropped = await SettingsStorage.replaceRaw({
        'warp_account': {'private_key': 'wp'},
        'masque_account': {'priv_key_der': 'mp', 'endpoint': 'e'},
      });
      // Ни один не должен попасть в dropped (оба в allowlist).
      expect(dropped, isNot(contains('warp_account')));
      expect(dropped, isNot(contains('masque_account')));
      final raw = await SettingsStorage.exportRaw();
      expect(raw.containsKey('warp_account'), isTrue);
      expect(raw.containsKey('masque_account'), isTrue,
          reason: 'masque_account не должен теряться при restore (§130)');
    });

    test('merge=true тоже фильтрует чужие ключи', () async {
      await seedStorage({
        'vars': {'log_level': 'warn'},
      });
      final dropped = await SettingsStorage.replaceRaw(
        {
          'vars': {'alien_var': 'x', 'auto_check_updates': 'false'},
          'bogus_top': 1,
        },
        merge: true,
      );
      expect(dropped, containsAll(['vars.alien_var', 'bogus_top']));
      final raw = await SettingsStorage.exportRaw();
      expect((raw['vars'] as Map)['log_level'], 'warn',
          reason: 'merge сохраняет существующее');
      expect((raw['vars'] as Map)['auto_check_updates'], 'false');
      expect((raw['vars'] as Map).containsKey('alien_var'), isFalse);
      expect(raw.containsKey('bogus_top'), isFalse);
    });

    test('чистый бэкап (наш) ничего не отбрасывает', () async {
      final dropped = await SettingsStorage.replaceRaw(sampleSnapshot());
      expect(dropped, isEmpty,
          reason: 'все ключи sampleSnapshot валидны → drop пуст');
    });

    test('legacy top-level ключи отбрасываются (миграции удалены §159)',
        () async {
      const deadKeys = [
        'proxy_sources',
        'app_rules',
        'enabled_rules',
        'rule_outbounds',
        'node_overrides',
      ];
      Map<String, dynamic> snapshot() => {
            'vars': {'log_level': 'info'},
            'proxy_sources': [
              {'url': 'x'}
            ],
            'app_rules': [
              {
                'packages': ['a']
              }
            ],
            'enabled_rules': ['r1'],
            'rule_outbounds': {'r1': 'vpn-1'},
            'node_overrides': {'x': 1},
          };
      // Снимок без storage_version — форма 2.23.2: мёртвые ключи удаляет
      // миграция формы (§439 §1.1) ещё до allowlist'а.
      final droppedLegacy = await SettingsStorage.replaceRaw(snapshot());
      expect(droppedLegacy, isEmpty);
      for (final k in deadKeys) {
        expect((await SettingsStorage.exportRaw()).containsKey(k), isFalse,
            reason: '$k не должен попасть в storage');
      }
      // Те же ключи в документе текущей формы — отбрасывает allowlist.
      final dropped = await SettingsStorage.replaceRaw(
          {'storage_version': 1, ...snapshot()});
      expect(dropped, containsAll(deadKeys));
      final raw = await SettingsStorage.exportRaw();
      for (final k in [
        'proxy_sources',
        'app_rules',
        'enabled_rules',
        'rule_outbounds',
        'node_overrides'
      ]) {
        expect(raw.containsKey(k), isFalse, reason: '$k должен быть отброшен');
      }
    });
  });

  test(
      'partial restore: routing-only keeps existing app vars + adds custom_rules',
      () async {
    // Seed pre-existing state.
    await seedStorage({
      'vars': {'log_level': 'warn'},
    });

    final backup = jsonEncode({
      'app': 'lxbox',
      'kind': 'backup',
      'storage': {
        'custom_rules': [
          {
            'id': 'rule-x',
            'name': 'X',
            'enabled': true,
            'kind': 'preset',
            'presetId': 'ru-direct',
          },
        ],
      },
    });
    final svc = const BackupService();
    final c = await svc.parseImport(backup);
    final apply = await svc.applyImport(c,
        merge: true, include: {BackupCategory.routing});
    expect(apply.errors, isEmpty);

    // Existing vars preserved.
    expect(await SettingsStorage.getVar('log_level', ''), 'warn');
    // New custom_rules added.
    final cr = await SettingsStorage.getCustomRules();
    expect(cr.length, 1);
    expect(cr.first.name, 'X');
  });

  // ---------------------------------------------------------------------------
  // §393 A2 — restore старого архива. Внутренний бэкап старой сборки несёт
  // легаси-пару `channels`/`channels_migrated`: имена переименовывает миграция
  // блока `storage` при разборе архива (§439, до `replaceRaw`) — легаси в
  // storage не попадает, а merge-upsert коллидирует по одному имени
  // `directions`, и архив честно побеждает живые данные (adversarial-ревью A2:
  // раньше на merge-дефолте архив молча терялся).
  // ---------------------------------------------------------------------------
  group('§393 A2 restore→migrate', () {
    /// Архив, каким его писала сборка ДО переименования ключа.
    String legacyArchive() => jsonEncode({
          'app': 'lxbox',
          'kind': 'backup',
          'storage': {
            'route_final': 'vpn-2',
            'channels': [
              {'tag': 'vpn-1', 'label': 'Main', 'enabled': true},
              {
                'tag': 'vpn-2',
                'label': 'Relay',
                'enabled': true,
                'detour': true,
                'node_filter': 'DE',
              },
            ],
            'channels_migrated': true,
          },
        });

    Future<Map<String, dynamic>> rawStorage() async =>
        await SettingsStorage.exportRaw();

    test('старый архив: Направления читаются, легаси-ключей в storage нет',
        () async {
      await SettingsStorage.replaceRaw({});
      final svc = const BackupService();
      final contents = await svc.parseImport(legacyArchive());
      final apply = await svc.applyImport(contents,
          merge: false, include: {BackupCategory.routing});
      expect(apply.errors, isEmpty);
      // Легаси-ключи прошли allowlist (не попали в droppedKeys).
      expect(apply.droppedKeys, isEmpty);

      // Направления видны БЕЗ перезапуска app'а.
      final restored = await SettingsStorage.getDirections();
      expect(restored.map((c) => c.tag), ['vpn-1', 'vpn-2']);
      expect(restored[1].isDetour, isTrue);
      expect(restored[1].nodeFilter, 'DE');
      expect(await SettingsStorage.getRouteFinal(), 'vpn-2');

      // Легаси-пары в storage не осталось — миграция их удалила.
      final raw = await rawStorage();
      expect(raw.containsKey('channels'), isFalse);
      expect(raw.containsKey('channels_migrated'), isFalse);
      expect(raw['directions_migrated'], true);
    });

    // §633 — Merge сливает Направления по тегу: живые остаются, новые теги
    // архива дописываются. Раньше (§393 A2) архив заменял список целиком;
    // суть проверки — легаси-`channels` не выбрасывается рядом с живым
    // `directions` — сохраняется: vpn-2 архива приезжает.
    test('старый архив, merge поверх ЖИВЫХ Направлений — новые теги архива '
        'дописаны, живые на месте', () async {
      // Канонический сценарий восстановления: свежая установка уже посеяла
      // (или юзер настроил) свои Направления, затем накатывается старый архив
      // в merge-дефолте UI. До нормализации имён архивный `channels` ложился
      // РЯДОМ с живым `directions` и молча выбрасывался веткой-уборщиком.
      await SettingsStorage.replaceRaw({
        'directions': [
          {'tag': 'vpn-1', 'label': 'LIVE-Home', 'enabled': true},
          {'tag': 'vpn-4', 'label': 'LIVE-Work', 'enabled': true},
        ],
        'directions_migrated': true,
      });
      final svc = const BackupService();
      final contents = await svc.parseImport(legacyArchive());
      final apply = await svc.applyImport(contents,
          merge: true, include: {BackupCategory.routing});
      expect(apply.errors, isEmpty);

      final restored = await SettingsStorage.getDirections();
      // vpn-2 архива — detour-Направление: fromJson сам помечает label
      // префиксом kDetourTagPrefix (§248), поэтому «⚙ Relay».
      expect(restored.map((c) => c.label),
          ['LIVE-Home', 'LIVE-Work', '⚙ Relay'],
          reason: 'Направления архива не теряются, свои остаются (§633)');
      final raw = await rawStorage();
      expect(raw.containsKey('channels'), isFalse);
      expect(raw.containsKey('channels_migrated'), isFalse);
    });

    test('новый архив, merge поверх живых Направлений — vpn-1 получателя, '
        'новый тег дописан (§633)', () async {
      await SettingsStorage.replaceRaw({
        'directions': [
          {'tag': 'vpn-1', 'label': 'LIVE', 'enabled': true},
        ],
        'directions_migrated': true,
      });
      final svc = const BackupService();
      final archive = jsonEncode({
        'app': 'lxbox',
        'kind': 'backup',
        'storage': {
          'directions': [
            {'tag': 'vpn-1', 'label': 'ARCHIVE-Main', 'enabled': true},
            {'tag': 'vpn-2', 'label': 'ARCHIVE-Relay', 'enabled': true},
          ],
          'directions_migrated': true,
        },
      });
      await svc.applyImport(await svc.parseImport(archive),
          merge: true, include: {BackupCategory.routing});
      expect((await SettingsStorage.getDirections()).map((c) => c.label),
          ['LIVE', 'ARCHIVE-Relay']);
    });

    test('round-trip нового архива: Направления идентичны', () async {
      await SettingsStorage.replaceRaw({
        'directions': [
          {'tag': 'vpn-1', 'label': 'Main', 'enabled': true},
          {'tag': 'vpn-2', 'label': 'Work', 'enabled': false, 'node_filter': 'NL'},
          {'tag': 'vpn-3', 'label': 'Relay', 'enabled': true, 'detour': true},
        ],
        'directions_migrated': true,
        'route_final': 'vpn-3',
      });
      final before = await SettingsStorage.getDirections();

      final svc = const BackupService();
      final exported = await svc.buildExport(include: {BackupCategory.routing});
      await SettingsStorage.replaceRaw({});
      final apply = await svc.applyImport(await svc.parseImport(exported),
          merge: false, include: {BackupCategory.routing});
      expect(apply.errors, isEmpty);
      expect(apply.droppedKeys, isEmpty);

      final after = await SettingsStorage.getDirections();
      expect(after.map((c) => c.toJson()), before.map((c) => c.toJson()));
      expect(await SettingsStorage.getRouteFinal(), 'vpn-3');
      final raw = await rawStorage();
      expect(raw['directions_migrated'], true);
      expect(raw.containsKey('channels'), isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // §599 — replace заменяет только отмеченные категории. Отмеченная категория
  // заменяется целиком содержимым файла (ключ, которого в файле нет, у
  // получателя удаляется), неотмеченная не трогается. До §599 replace
  // перезаписывал весь документ настроек и стирал неотмеченные категории.
  // ---------------------------------------------------------------------------
  group('§607 — закрепление конфига и зеркало тумблеров VPN', () {
    test('restore только App settings не ставит замок конфига', () async {
      await seedStorage(sampleSnapshot());
      final svc = const BackupService();
      final contents = await svc.parseImport(jsonEncode({
        'app': 'lxbox',
        'kind': 'backup',
        'storage': {
          'storage_version': 1,
          'vars': {'log_level': 'warn', 'config_locked_for_debug': 'true'},
        },
      }));
      for (final merge in [false, true]) {
        await svc.applyImport(contents,
            merge: merge, include: {BackupCategory.appSettings});
        expect(await SettingsStorage.getConfigLockedForDebug(), isFalse,
            reason: 'merge=$merge: замок едет категорией Debug API config');
        expect(await SettingsStorage.getVar('log_level', ''), 'warn');
      }
    });

    test('замена сохраняет native_prefs получателя, из снимка не берёт',
        () async {
      await seedStorage(sampleSnapshot());
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_vpnMethods, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(_vpnMethods, null));
      await SettingsStorage.setNativeBool(NativePrefsKeys.autoStart, true);
      final dropped = await SettingsStorage.replaceRaw({
        'storage_version': 1,
        'vars': {'log_level': 'warn'},
        'native_prefs': {NativePrefsKeys.autoStart: false},
      });
      expect(dropped, isEmpty,
          reason: 'зеркало тумблеров — не неизвестный ключ');
      expect(await SettingsStorage.getNativeBool(NativePrefsKeys.autoStart),
          isTrue);
      final raw = await SettingsStorage.exportRaw();
      expect(raw['native_prefs'], isA<Map>());
    });
  });

  group('§599 — replace по категориям', () {
    const allCategories = {
      BackupCategory.serverLists,
      BackupCategory.routing,
      BackupCategory.appSettings,
      BackupCategory.debugConfig,
    };

    /// Блок `storage` файла: свои источники, правила, DNS, vars; `tun_apps`
    /// (категория Routing) в файле нет.
    Map<String, dynamic> fileStorage() => {
          'storage_version': 1,
          'vars': {'log_level': 'debug'},
          'sources': [
            {
              'kind': 'subscription',
              'id': 'src-file',
              'name': 'File subs',
              'enabled': true,
              'url': 'https://example.org/file-sub',
              'update': {'interval_hours': 12},
            },
          ],
          'rules': [
            {
              'kind': 'inline',
              'id': 'rule-file',
              'name': 'File rule',
              'enabled': true,
              'body': {
                'domain_suffix': ['example.org'],
                'outbound': 'vpn-1',
              },
            },
          ],
          'route_final': 'vpn-2',
          'directions': [
            {'tag': 'vpn-1', 'label': 'File-Main', 'enabled': true},
            {'tag': 'vpn-2', 'label': 'File-Backup', 'enabled': true},
          ],
          'directions_migrated': true,
          'dns': {
            'servers': [
              {
                'kind': 'user',
                'tag': 'quad9',
                'enabled': true,
                'body': {'type': 'udp', 'server': '9.9.9.9'},
              },
            ],
          },
        };

    String archive() => jsonEncode({
          'app': 'lxbox',
          'kind': 'backup',
          'storage': fileStorage(),
        });

    /// Получатель: подписка, цепочка, правила, DNS, tun_apps, vars.
    Future<void> seedReceiver() async {
      await seedStorage(sampleSnapshot());
      await SettingsStorage.setChains(const [
        SourceChain(tag: 'mine', hops: [NodeLink(tag: 'a'), NodeLink(tag: 'b')])
      ]);
    }

    Future<BackupApplyResult> replace(Set<BackupCategory> include) async {
      final svc = const BackupService();
      return svc.applyImport(await svc.parseImport(archive()),
          merge: false, include: include);
    }

    test('только Routing: правила и DNS из файла, подписки и цепочка на месте',
        () async {
      await seedReceiver();
      final result = await replace({BackupCategory.routing});
      expect(result.errors, isEmpty);

      expect((await SettingsStorage.getCustomRules()).single.name, 'File rule');
      final raw = await SettingsStorage.exportRaw();
      expect(raw['dns'], fileStorage()['dns']);
      expect(raw['route_final'], 'vpn-2');
      expect((await SettingsStorage.getServerLists()).map((l) => l.id),
          ['src-1'],
          reason: 'неотмеченная Server lists не трогается');
      expect((await SettingsStorage.getChains()).map((c) => c.tag), ['mine']);
      expect((raw['vars'] as Map)['log_level'], 'info',
          reason: 'неотмеченная App settings — vars получателя');
      expect((raw['vars'] as Map)['debug_token'], 'secret-token-xyz');
    });

    test('только Server lists: sources[] из файла, правила получателя на месте',
        () async {
      await seedReceiver();
      final result = await replace({BackupCategory.serverLists});
      expect(result.errors, isEmpty);

      expect((await SettingsStorage.getServerLists()).map((l) => l.id),
          ['src-file']);
      expect(await SettingsStorage.getChains(), isEmpty,
          reason: 'в файле цепочек нет — отмеченная категория заменена '
              'целиком');
      expect((await SettingsStorage.getCustomRules()).single.name, 'Ru Apps');
      final raw = await SettingsStorage.exportRaw();
      expect(raw['dns'], sampleSnapshot()['dns']);
      expect(raw['tun_apps'], sampleSnapshot()['tun_apps']);
    });

    test('ключ отмеченной категории, которого нет в файле, удаляется',
        () async {
      await seedReceiver();
      await replace({BackupCategory.routing});
      final raw = await SettingsStorage.exportRaw();
      expect(raw.containsKey('tun_apps'), isFalse,
          reason: 'замена, а не слияние: tun_apps (Routing) в файле нет');
      expect(raw.containsKey('enabled_groups'), isFalse);
    });

    test('все категории: тот же документ, что полная замена', () async {
      await seedReceiver();
      await replace(allCategories);
      final perCategory = await SettingsStorage.exportRaw();

      SettingsStorage.resetCacheForTesting();
      await seedReceiver();
      final svc = const BackupService();
      final contents = await svc.parseImport(archive());
      await SettingsStorage.replaceRaw(contents.storage!);
      // §757 — шаг после восстановления, как в `applyImport`: архив без
      // маркера получает перезапись ссылок на теги наборов и маркер.
      await SettingsStorage.migrateRuleSetTagRefsIfNeeded(
          await TemplateLoader.load());
      await migratePresetNames(always: true);
      // 782 — тот же шаг `applyImport`: маркер узлов «все узлы» ставится.
      await SettingsStorage.markFolderAllAutoNodesMigrated();
      final whole = await SettingsStorage.exportRaw();

      expect(jsonEncode(perCategory), jsonEncode(whole));
    });
  });
}
