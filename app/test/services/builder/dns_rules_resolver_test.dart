// §061 + §033: DNS rules resolver + applyCustomDns с unified kind set.
//
// Покрывает:
// - resolveDnsRulesList: orphan cleanup, auto-discovery, persist на изменении,
//   legacy-shape (старые kind=user/rule + поле title) — наверх не отдаётся,
//   в хранении остаётся (§439 A1)
// - applyCustomDns: kind=inline / kind=template / kind=preset / kind=srs
//   rendering, wizard-fields strip, enabled-skip, linear order

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/services/builder/if_engine.dart'
    show
        TemplateWarnings,
        collectTemplateWarnings,
        templateWarnFragmentDropped;
import 'package:lxbox/services/builder/post_steps.dart';
import 'package:lxbox/services/settings_storage.dart';

/// §604 — шаблон DNS с серверами под все теги, на которые ссылаются правила
/// этих тестов: правило на сервер вне `dns.servers` сборка теперь отбрасывает.
final dnsAll = <String, dynamic>{
  'servers': [
    for (final t in const [
      'bar', 'cf', 'cloudflare_doh', 'google_doh', 'local', 'p', 't1', 't',
      'u', 'x', 'y', 'yandex_doh', 'ru-direct:dns_ru',
    ])
      {
        'enabled': true,
        'server': {'tag': t, 'type': 'udp', 'server': '1.1.1.1'},
      },
  ],
  'rules': const [],
};

void main() {
  late Directory tmp;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('lxbox_dns_test_');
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

  // Сырые записи `dns.rules` в файл хранения формы 1.0 — для форм, которые
  // кодек не читает (репозиторий их не пишет).
  void seedRawRules(List<Map<String, dynamic>> rules) {
    File('${tmp.path}/lxbox_settings.json').writeAsStringSync(jsonEncode({
      'storage_version': 1,
      'dns': {'rules': rules},
    }));
  }

  // Файл хранения формы 2.23.2 (`dns_options.rules`): его разбирает миграция
  // в `_load` (§439).
  void seedLegacyRules(List<Map<String, dynamic>> rules) {
    File('${tmp.path}/lxbox_settings.json').writeAsStringSync(jsonEncode({
      'dns_options': {'rules': rules},
    }));
  }

  Future<List<dynamic>> rawRules() async {
    final raw = await SettingsStorage.exportRaw();
    return (raw['dns'] as Map)['rules'] as List;
  }

  group('resolveDnsRulesList (§061 + §033)', () {
    test('первый запуск: storage пуст → preset перед template (default order)', () async {
      final templateRules = [
        {'name': 'Default → Google DoH', 'enabled_default': true, 'server': 'google_doh'},
      ];

      final resolved = await resolveDnsRulesList(
        templateRules: templateRules,
        activePresetIdsWithDnsRule: {'ru-direct'},
      );

      expect(resolved, hasLength(2));
      // Order: preset first (auto-discovery вставляет ПЕРЕД template-блоком),
      // потом template.
      expect(resolved[0], const DnsRulePreset(presetId: 'ru-direct'));
      expect(resolved[1],
          const DnsRuleTemplate(name: 'Default → Google DoH', enabled: true));

      final stored = await SettingsStorage.getDnsRulesList();
      expect(stored, hasLength(2));
    });

    test('новый preset post-install: вставляется ПЕРЕД первой template-записью', () async {
      // Stored: один template и один inline (user)
      await SettingsStorage.saveDnsRulesList([
        const DnsRuleInline(name: 'My U', rule: {'server': 'u'}),
        const DnsRuleTemplate(name: 'T1', enabled: true),
      ]);

      final resolved = await resolveDnsRulesList(
        templateRules: [
          {'name': 'T1', 'enabled_default': true, 'server': 't1'},
        ],
        activePresetIdsWithDnsRule: {'new-preset-id'},
      );

      // Ожидаем: [inline, NEW_PRESET, T1] — preset вставлен ПЕРЕД template.
      expect(resolved, hasLength(3));
      expect(resolved[0], isA<DnsRuleInline>());
      expect((resolved[1] as DnsRulePreset).presetId, 'new-preset-id');
      expect((resolved[2] as DnsRuleTemplate).name, 'T1');
    });

    test('orphan cleanup: kind=template/preset с unknown identifier выбрасываются', () async {
      await SettingsStorage.saveDnsRulesList([
        const DnsRuleTemplate(name: 'Orphan template', enabled: true),
        const DnsRulePreset(presetId: 'orphan-preset'),
        const DnsRuleInline(name: 'My user', rule: {'server': 'cf'}),
      ]);

      final resolved = await resolveDnsRulesList(
        templateRules: const [],
        activePresetIdsWithDnsRule: const {},
      );

      expect(resolved, hasLength(1));
      expect((resolved.single as DnsRuleInline).name, 'My user');
    });

    test('inline и srs всегда сохраняются, даже без template/preset', () async {
      await SettingsStorage.saveDnsRulesList([
        const DnsRuleInline(
          name: 'Disabled inline',
          rule: {'rule_set': 'foo', 'server': 'bar'},
          enabled: false,
        ),
        const DnsRuleSrs(
          id: 'ds_123',
          name: 'CN sites',
          srsUrl: 'https://example.com/cn.srs',
          server: 'cf_doh',
        ),
      ]);

      final resolved = await resolveDnsRulesList(
        templateRules: const [],
        activePresetIdsWithDnsRule: const {},
      );

      expect(resolved, hasLength(2));
      expect(resolved[0], isA<DnsRuleInline>());
      expect(resolved[1], isA<DnsRuleSrs>());
    });

    test('reorder сохраняется: stored entries в storage-order, новые в правильных местах', () async {
      // Юзер уже видел template, перетащил выше preset
      await SettingsStorage.saveDnsRulesList([
        const DnsRuleTemplate(name: 'A', enabled: true),
        const DnsRulePreset(presetId: 'p-id'),
      ]);

      final resolved = await resolveDnsRulesList(
        templateRules: [
          {'name': 'A', 'enabled_default': true, 'server': 'x'},
          {'name': 'NEW', 'enabled_default': true, 'server': 'y'},
        ],
        activePresetIdsWithDnsRule: {'p-id', 'new-p-id'},
      );

      expect(resolved, hasLength(4));
      // Новый preset new-p-id вставляется ПЕРЕД первой template-записью (A).
      // §117 (решение №6): kind:preset записи — атомарная mirror-группа,
      // компактятся к позиции первой → p-id подтягивается к new-p-id,
      // standalone A не может стоять внутри группы. NEW — в конец.
      expect((resolved[0] as DnsRulePreset).presetId, 'new-p-id');
      expect((resolved[1] as DnsRulePreset).presetId, 'p-id');
      expect((resolved[2] as DnsRuleTemplate).name, 'A');
      expect((resolved[3] as DnsRuleTemplate).name, 'NEW');
    });

    test('enabled_default: false → новый template-default добавляется выключенным', () async {
      final resolved = await resolveDnsRulesList(
        templateRules: [
          {'name': 'OptIn', 'enabled_default': false, 'server': 'x'},
        ],
        activePresetIdsWithDnsRule: const {},
      );

      expect(resolved, hasLength(1));
      expect(resolved.single.enabled, false);
    });
  });

  group('§033 запись, которую кодек не читает: наверх не отдаётся, в хранении остаётся', () {
    test('legacy kind=user', () async {
      final legacy = {
        'enabled': true,
        'kind': 'user',
        'title': 'Legacy user',
        'rule': {'server': 'cf'},
      };
      seedRawRules([legacy]);

      final resolved = await resolveDnsRulesList(
        templateRules: const [],
        activePresetIdsWithDnsRule: const {},
      );

      expect(resolved, isEmpty, reason: 'kind=user не распознан');
      expect(await rawRules(), [legacy]);
    });

    test('legacy kind=rule (даже с валидным presetId)', () async {
      final legacy = {'enabled': true, 'kind': 'rule', 'presetId': 'ru-direct'};
      seedRawRules([legacy]);

      final resolved = await resolveDnsRulesList(
        templateRules: const [],
        activePresetIdsWithDnsRule: const {'ru-direct'},
      );

      // kind=rule не распознан → наверх не отдаётся. Auto-discovery видит,
      // что для presetId 'ru-direct' нет записи, и создаёт fresh kind=preset.
      expect(resolved,
          [const DnsRulePreset(presetId: 'ru-direct')]);
      expect(await rawRules(), [
        legacy,
        {'kind': 'preset', 'ref': 'ru-direct', 'enabled': true},
      ]);
    });

    test('legacy template с title (не name) → auto-discovery добавляет fresh', () async {
      final legacy = {'enabled': false, 'kind': 'template', 'title': 'Old default'};
      seedRawRules([legacy]);

      final resolved = await resolveDnsRulesList(
        templateRules: [
          {'name': 'Old default', 'enabled_default': true, 'server': 'x'},
        ],
        activePresetIdsWithDnsRule: const {},
      );

      // Legacy запись имеет title не name → не распознана.
      // Auto-discovery создаёт fresh с enabled_default=true (юзер потерял
      // свой OFF-toggle, ожидаемо при no-migration policy).
      expect(resolved,
          [const DnsRuleTemplate(name: 'Old default', enabled: true)]);
      expect(await rawRules(), [
        legacy,
        {'kind': 'template', 'name': 'Old default', 'enabled': true},
      ]);
    });
  });

  group('applyCustomDns (§033)', () {
    test('kind=template: copy without name/enabled_default wizard fields', () async {
      await SettingsStorage.saveDnsRulesList([
        const DnsRuleTemplate(name: 'Default → Google', enabled: true),
      ]);

      final config = <String, dynamic>{};
      await applyCustomDns(
        config,
        {
          'servers': [{'tag': 'google_doh', 'type': 'https', 'server': 'dns.google'}],
          'rules': [
            {'name': 'Default → Google', 'enabled_default': true, 'server': 'google_doh'},
          ],
        },
      );

      expect(config['dns'], isA<Map>());
      final dns = config['dns'] as Map<String, dynamic>;
      expect(dns['rules'], [
        {'server': 'google_doh'},
      ]);
    });

    test('kind=inline: rule body берётся из самой записи', () async {
      await SettingsStorage.saveDnsRulesList([
        const DnsRuleInline(
          name: 'My CF',
          rule: {'domain_suffix': ['example.com'], 'server': 'cloudflare_doh'},
        ),
      ]);

      final config = <String, dynamic>{};
      await applyCustomDns(config, dnsAll);

      final dns = config['dns'] as Map<String, dynamic>;
      expect(dns['rules'], [
        {'domain_suffix': ['example.com'], 'server': 'cloudflare_doh'},
      ]);
    });

    test('kind=preset: body из extraDnsRulesByPresetId', () async {
      await SettingsStorage.saveDnsRulesList([
        const DnsRulePreset(presetId: 'ru-direct'),
      ]);

      final config = <String, dynamic>{};
      await applyCustomDns(
        config,
        dnsAll,
        extraDnsRulesByPresetId: const {
          // §253: пресет может нести несколько правил — legacy-ветка
          // (без dnsMirrors) эмитит ВСЕ, в порядке шаблона.
          'ru-direct': [
            {'rule_set': 'ru-domains', 'action': 'predefined', 'rcode': 'NOERROR'},
            {'rule_set': 'ru-domains', 'server': 'yandex_doh'},
          ],
        },
        activePresetIdsWithDnsRule: const {'ru-direct'},
      );

      final dns = config['dns'] as Map<String, dynamic>;
      expect(dns['rules'], [
        {'rule_set': 'ru-domains', 'action': 'predefined', 'rcode': 'NOERROR'},
        {'rule_set': 'ru-domains', 'server': 'yandex_doh'},
      ]);
    });

    test('kind=srs: cached path резолвится → rule_set добавляется в route + DNS rule эмитится', () async {
      await SettingsStorage.saveDnsRulesList([
        const DnsRuleSrs(
          id: 'ds_test',
          name: 'CN sites',
          srsUrl: 'https://example.com/cn.srs',
          server: 'cloudflare_doh',
        ),
      ]);

      final config = <String, dynamic>{};
      await applyCustomDns(
        config,
        dnsAll,
        dnsSrsCachedPaths: const {'ds_test': '/tmp/cn.srs'},
      );

      final dns = config['dns'] as Map<String, dynamic>;
      expect(dns['rules'], [
        {'rule_set': 'CN sites', 'server': 'cloudflare_doh'},
      ]);
      // rule_set зарегистрирован как local в route
      expect(config['route'], isA<Map>());
      final route = config['route'] as Map<String, dynamic>;
      expect(route['rule_set'], [
        {'type': 'local', 'tag': 'CN sites', 'format': 'binary', 'path': '/tmp/cn.srs'},
      ]);
    });

    test(
        '§439 A1: inline без ключа enabled и srs формы §294 (server и условия '
        'в body) из файла 2.23.2 эмитятся', () async {
      seedLegacyRules([
        {
          'kind': 'inline',
          'name': 'Local',
          'rule': {'domain_suffix': ['lan'], 'server': 'local'},
        },
        {
          'kind': 'srs',
          'id': 'ds_body',
          'name': 'Body form',
          'body': {'server': 'cloudflare_doh', 'query_type': ['A']},
        },
      ]);

      final config = <String, dynamic>{};
      await applyCustomDns(
        config,
        dnsAll,
        dnsSrsCachedPaths: const {'ds_body': '/tmp/body.srs'},
      );

      final dns = config['dns'] as Map<String, dynamic>;
      expect(dns['rules'], [
        {'domain_suffix': ['lan'], 'server': 'local'},
        {
          'rule_set': 'Body form',
          'server': 'cloudflare_doh',
          'query_type': ['A'],
        },
      ]);
    });

    test('kind=srs без cached path: правило выпадает с '
        'template_fragment_dropped (§588)', () async {
      await SettingsStorage.saveDnsRulesList([
        const DnsRuleSrs(
          id: 'ds_test',
          name: 'CN sites',
          srsUrl: 'https://example.com/cn.srs',
          server: 'cloudflare_doh',
        ),
      ]);

      final config = <String, dynamic>{};
      final tw = TemplateWarnings();
      await collectTemplateWarnings(
        tw,
        () => applyCustomDns(
          config,
          dnsAll,
          // dnsSrsCachedPaths empty → набор не в конфиге
        ),
      );

      final dns = config['dns'] as Map<String, dynamic>?;
      // dns.rules должен либо отсутствовать, либо быть пустым
      expect(dns?['rules'], anyOf(isNull, isEmpty));
      expect([for (final w in tw.items) [w.code, w.params]], [
        [
          templateWarnFragmentDropped,
          {'owner': 'CN sites', 'kind': 'dns.rules', 'reason': 'rule_set'}
        ],
      ]);
    });

    group('§588: своё DNS-правило с висячим rule_set', () {
      Map<String, dynamic> configWithSets(List<String> tags) => {
            'route': {
              'rule_set': [
                for (final t in tags)
                  {'type': 'inline', 'tag': t, 'rules': const []},
              ],
            },
          };

      test('все ссылки висячие → правила нет, код с owner = name', () async {
        await SettingsStorage.saveDnsRulesList([
          const DnsRuleInline(
            name: 'X via Y',
            rule: {'rule_set': 'x', 'server': 'y'},
          ),
        ]);
        final config = configWithSets(const []);
        final tw = TemplateWarnings();
        await collectTemplateWarnings(tw,
            () => applyCustomDns(config, dnsAll));

        final dns = config['dns'] as Map<String, dynamic>;
        expect(dns['rules'], anyOf(isNull, isEmpty));
        expect([for (final w in tw.items) [w.code, w.params]], [
          [
            templateWarnFragmentDropped,
            {'owner': 'X via Y', 'kind': 'dns.rules', 'reason': 'rule_set'}
          ],
        ]);
      });

      test('безымянное правило → owner dns_options', () async {
        await SettingsStorage.saveDnsRulesList([
          const DnsRuleInline(
            name: '',
            rule: {'rule_set': ['x'], 'server': 'y'},
          ),
        ]);
        final config = configWithSets(const ['z']);
        final tw = TemplateWarnings();
        await collectTemplateWarnings(tw,
            () => applyCustomDns(config, dnsAll));

        expect((config['dns'] as Map)['rules'], anyOf(isNull, isEmpty));
        expect(tw.items.single.params['owner'], 'dns_options');
      });

      test('висячее имя рядом с живым убирается, правило остаётся', () async {
        await SettingsStorage.saveDnsRulesList([
          const DnsRuleInline(
            name: 'XZ',
            rule: {
              'rule_set': ['x', 'z'],
              'server': 'y',
            },
          ),
        ]);
        final config = configWithSets(const ['z']);
        final tw = TemplateWarnings();
        await collectTemplateWarnings(tw,
            () => applyCustomDns(config, dnsAll));

        expect((config['dns'] as Map)['rules'], [
          {
            'rule_set': ['z'],
            'server': 'y',
          },
        ]);
        expect(tw.items, isEmpty);
      });

      test('локальный тег пресета жив: его перепишет healPresetTagPrefix',
          () async {
        await SettingsStorage.saveDnsRulesList([
          const DnsRuleInline(
            name: 'RU',
            rule: {'rule_set': 'ru-domains', 'server': 'y'},
          ),
        ]);
        final config = configWithSets(const ['ru-direct:ru-domains']);
        final tw = TemplateWarnings();
        await collectTemplateWarnings(tw,
            () => applyCustomDns(config, dnsAll));

        expect((config['dns'] as Map)['rules'], [
          {'rule_set': 'ru-domains', 'server': 'y'},
        ]);
        expect(tw.items, isEmpty);
      });
    });

    group('§604: своё правило на сервер вне dns.servers', () {
      test('inline на отсутствующий сервер выпадает с reason server; '
          'живой и serverless — эмитятся', () async {
        await SettingsStorage.saveDnsRulesList([
          const DnsRuleInline(
            name: 'Gone',
            rule: {'domain_suffix': ['a.example'], 'server': 'deleted_dns'},
          ),
          const DnsRuleInline(
            name: 'Live',
            rule: {'domain_suffix': ['b.example'], 'server': 'y'},
          ),
          const DnsRuleInline(
            name: 'Block',
            rule: {'domain_suffix': ['c.example'], 'action': 'reject'},
          ),
        ]);
        final config = <String, dynamic>{};
        final tw = TemplateWarnings();
        await collectTemplateWarnings(
            tw, () => applyCustomDns(config, dnsAll));

        expect((config['dns'] as Map)['rules'], [
          {'domain_suffix': ['b.example'], 'server': 'y'},
          {'domain_suffix': ['c.example'], 'action': 'reject'},
        ]);
        expect([for (final w in tw.items) [w.code, w.params]], [
          [
            templateWarnFragmentDropped,
            {'owner': 'Gone', 'kind': 'dns.rules', 'reason': 'server'}
          ],
        ]);
      });

      test('свой сервер главнее, выключенный — не подменяется, общее имя двух '
          'пресетов не угадывается', () {
        bool live(Set<String> on, Set<String> listed) =>
            isLiveServerRef('doh', on, listed: listed);
        expect(live({'a:doh'}, {'a:doh'}), isTrue);
        expect(live({'doh', 'a:doh'}, {'doh', 'a:doh'}), isTrue);
        expect(live({'a:doh'}, {'doh', 'a:doh'}), isFalse);
        expect(live({'a:doh', 'b:doh'}, {'a:doh', 'b:doh'}), isFalse);
        expect(live({'a:doh'}, {'a:doh', 'b:doh'}), isFalse);

        Object? server(List<String> tags) {
          final config = <String, dynamic>{
            'dns': <String, dynamic>{
              'servers': [
                for (final t in tags) <String, dynamic>{'tag': t},
              ],
              'rules': [
                <String, dynamic>{'server': 'doh'},
              ],
            },
          };
          healPresetTagPrefix(config);
          return (config['dns'] as Map)['rules'].single['server'];
        }

        expect(server(['a:doh']), 'a:doh');
        expect(server(['doh', 'a:doh']), 'doh');
      });

      test('короткое имя сервера пресета — живая ссылка', () async {
        const rule = {'domain_suffix': ['a.example'], 'server': 'dns_ru'};
        await SettingsStorage.saveDnsRulesList(
            [const DnsRuleInline(name: 'Short', rule: rule)]);
        final config = <String, dynamic>{};
        await applyCustomDns(config, dnsAll);
        expect((config['dns'] as Map)['rules'], [rule]);
        healPresetTagPrefix(config);
        expect((config['dns'] as Map)['rules'].single['server'],
            'ru-direct:dns_ru');
      });

      test('srs со скачанным файлом, но без server — выпадает с кодом',
          () async {
        await SettingsStorage.saveDnsRulesList([
          const DnsRuleSrs(
            id: 'ds_ns',
            name: 'No server',
            srsUrl: 'https://example.com/a.srs',
          ),
          const DnsRuleSrs(
            id: 'ds_gone',
            name: 'Gone server',
            srsUrl: 'https://example.com/b.srs',
            server: 'deleted_dns',
          ),
        ]);
        final config = <String, dynamic>{};
        final tw = TemplateWarnings();
        await collectTemplateWarnings(
          tw,
          () => applyCustomDns(config, dnsAll, dnsSrsCachedPaths: const {
            'ds_ns': '/tmp/a.srs',
            'ds_gone': '/tmp/b.srs',
          }),
        );

        expect((config['dns'] as Map)['rules'], anyOf(isNull, isEmpty));
        expect(config['route'], isNull,
            reason: 'набор выпавшего правила в route.rule_set не попадает');
        expect([for (final w in tw.items) w.params['reason']],
            ['server', 'server']);
      });
    });

    test('enabled=false: правило пропускается', () async {
      await SettingsStorage.saveDnsRulesList([
        const DnsRuleInline(name: 'Off', rule: {'server': 'x'}, enabled: false),
        const DnsRuleInline(name: 'On', rule: {'server': 'y'}),
      ]);

      final config = <String, dynamic>{};
      await applyCustomDns(config, dnsAll);

      final dns = config['dns'] as Map<String, dynamic>;
      expect(dns['rules'], [
        {'server': 'y'},
      ]);
    });

    test('linear order: storage порядок == финальный dns.rules порядок', () async {
      await SettingsStorage.saveDnsRulesList([
        const DnsRulePreset(presetId: 'p-id'),
        const DnsRuleInline(name: 'U', rule: {'server': 'u'}),
        const DnsRuleTemplate(name: 'T', enabled: true),
      ]);

      final config = <String, dynamic>{};
      await applyCustomDns(
        config,
        {
          'servers': dnsAll['servers'],
          'rules': [
            {'name': 'T', 'server': 't'},
          ],
        },
        extraDnsRulesByPresetId: const {
          'p-id': [
            {'server': 'p'},
          ],
        },
        activePresetIdsWithDnsRule: const {'p-id'},
      );

      final dns = config['dns'] as Map<String, dynamic>;
      expect(dns['rules'], [
        {'server': 'p'},
        {'server': 'u'},
        {'server': 't'},
      ]);
    });
  });
}
