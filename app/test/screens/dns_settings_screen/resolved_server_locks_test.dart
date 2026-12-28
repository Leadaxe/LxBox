import 'package:flutter_test/flutter_test.dart';

import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/screens/dns_settings_screen/dns_server_delete.dart';
import 'package:lxbox/services/dns/dns_server_resolver.dart';
import 'package:lxbox/services/dns/resolved_server.dart';
import 'package:lxbox/services/dns/dns_server_holds.dart'
    show dnsServerFirstHolds;

/// §680 — локи «used by» по ссылкам из самого списка: член группы,
/// DNS Final, Default Domain Resolver, `domain_resolver` другого сервера.
void main() {
  Map<String, dynamic> wrap(String desc, Map<String, dynamic> server,
          {bool enabled = true, List<Map<String, dynamic>>? vars}) =>
      {
        'description': desc,
        'enabled': enabled,
        'vars': ?vars,
        'server': server,
      };

  final templateByTag = <String, Map<String, dynamic>>{
    'google_udp': wrap('Google DNS (direct)',
        {'type': 'udp', 'tag': 'google_udp', 'server': '8.8.8.8'}),
    'google_doh': wrap('Google DoH',
        {'type': 'https', 'tag': 'google_doh', 'server': '8.8.8.8'}),
    'opendns_udp': wrap('OpenDNS UDP (direct)',
        {'type': 'udp', 'tag': 'opendns_udp', 'server': '208.67.222.222'}),
    'safe_dns_dot': wrap(
      'Safe DNS (DoT)',
      {
        'type': 'tls',
        'tag': 'safe_dns_dot',
        'server': '9.9.9.9',
        'domain_resolver': '@dom_resolver',
      },
      enabled: false,
      vars: [
        {
          'name': 'dom_resolver',
          'type': 'dns_servers',
          'default_value': 'google_udp',
        },
      ],
    ),
    'dns_shield': wrap('Shield DNS', {
      'type': 'group',
      'tag': 'dns_shield',
      'mode': 'fastest',
      'servers': ['google_doh', 'opendns_udp'],
    }),
  };

  DnsServerTemplate t(String tag, {bool enabled = true}) =>
      DnsServerTemplate(enabled: enabled, tag: tag);

  ResolvedServer find(List<ResolvedServer> list, String tag) =>
      list.firstWhere((s) => s.tag == tag);

  List<ResolvedServer> resolve(
    List<DnsServerRef> servers, {
    String dnsFinal = '',
    String defaultResolver = '',
    Map<String, String> ruleRefsByTag = const {},
  }) =>
      resolveDisplayedServers(servers, templateByTag, const {},
          ruleRefsByTag: ruleRefsByTag,
          dnsFinal: dnsFinal,
          defaultResolver: defaultResolver);

  test('член группы залочен описанием группы; вне группы — свободен', () {
    final list = resolve([
      t('google_udp'),
      t('google_doh'),
      t('opendns_udp'),
      t('dns_shield'),
    ]);
    final doh = find(list, 'google_doh');
    expect(doh.locked, isTrue);
    expect(doh.forceIncluded, isFalse);
    expect(doh.lockedByLabel, 'Shield DNS');
    expect(canDeleteDnsServer(doh), isFalse);
    final udp = find(list, 'google_udp');
    expect(udp.locked, isFalse);
    expect(canDeleteDnsServer(udp), isTrue);
  });

  // §695 итерация 4 (лаунчер SPEC 212) — членство в группе держит
  // удаление, но не выключение; другой держатель называется в подсказке.
  test('член группы выключается, удаление залочено; Final держит', () {
    final list = resolve([
      t('google_doh'),
      t('opendns_udp'),
      t('dns_shield'),
    ], dnsFinal: 'opendns_udp');
    final doh = find(list, 'google_doh');
    expect(doh.disableLocked, isFalse);
    expect(doh.locked, isTrue);
    expect(canDeleteDnsServer(doh), isFalse);
    final udp = find(list, 'opendns_udp');
    expect(udp.disableLocked, isTrue);
    expect(udp.disableLockedByLabel, 'DNS Final');
    expect(udp.lockedByLabel, 'Shield DNS, DNS Final');
  });

  // §695 итерация 4 — ⚠ ровно тогда, когда сборка группу не выпустит.
  test('⚠ у включённой группы без эмитируемых членов, с вложенной', () {
    final off = resolve([
      t('google_doh', enabled: false),
      t('opendns_udp', enabled: false),
      t('dns_shield'),
      const DnsServerInline(enabled: true, tag: 'outer',
          body: {'type': 'group', 'servers': ['dns_shield']}),
    ]);
    expect(find(off, 'dns_shield').emptiedInBuild, isTrue);
    expect(find(off, 'outer').emptiedInBuild, isTrue);
    // Член с DNS-опцией правила эмитится — ⚠ нет.
    final forced = resolve([
      t('google_doh', enabled: false),
      t('opendns_udp', enabled: false),
      t('dns_shield'),
    ], ruleRefsByTag: const {'opendns_udp': 'My rule'});
    expect(find(forced, 'dns_shield').emptiedInBuild, isFalse);
    // Выключенная группа пометку не получает.
    final groupOff = resolve([
      t('google_doh', enabled: false),
      t('dns_shield', enabled: false),
    ]);
    expect(find(groupOff, 'dns_shield').emptiedInBuild, isFalse);
  });

  test('группы нет в списке — члены свободны', () {
    final list = resolve([t('google_doh'), t('opendns_udp')]);
    expect(find(list, 'google_doh').locked, isFalse);
    expect(find(list, 'opendns_udp').locked, isFalse);
  });

  test('DNS Final и Default Domain Resolver — две метки через запятую', () {
    final list = resolve([t('google_doh'), t('dns_shield')],
        dnsFinal: 'dns_shield', defaultResolver: 'dns_shield');
    final shield = find(list, 'dns_shield');
    expect(shield.locked, isTrue);
    expect(shield.lockedByLabel, 'DNS Final, Default Domain Resolver');
  });

  test('domain_resolver шаблонного сервера (var dom_resolver) держит цель',
      () {
    final list = resolve([t('google_udp'), t('safe_dns_dot')]);
    final udp = find(list, 'google_udp');
    expect(udp.locked, isTrue);
    expect(udp.lockedByLabel, 'Safe DNS (DoT)');
    // safe_dns_dot удалён → google_udp свободен.
    expect(find(resolve([t('google_udp')]), 'google_udp').locked, isFalse);
  });

  // §695 правило 3 (§680 как было) — держит любая запись, включённая или
  // нет.
  test('выключенный safe_dns_dot держит google_udp', () {
    final list = resolve([t('google_udp'), t('safe_dns_dot', enabled: false)]);
    final udp = find(list, 'google_udp');
    expect(udp.locked, isTrue);
    expect(udp.lockedByLabel, 'Safe DNS (DoT)');
    expect(canDeleteDnsServer(udp), isFalse);
  });

  test('выключенная группа держит членов', () {
    final list = resolve([
      t('google_doh'),
      t('opendns_udp'),
      t('dns_shield', enabled: false),
    ]);
    for (final tag in ['google_doh', 'opendns_udp']) {
      expect(find(list, tag).locked, isTrue, reason: tag);
      expect(find(list, tag).lockedByLabel, 'Shield DNS', reason: tag);
      expect(canDeleteDnsServer(find(list, tag)), isFalse, reason: tag);
    }
  });

  // §695 правило 6 — пикеры не форсируют: лок есть, force-include нет.
  test('группа под пикерами: лок пикерами, не forced; члены — лок группой',
      () {
    final list = resolve(
      [t('google_doh'), t('opendns_udp'), t('google_udp'), t('dns_shield')],
      dnsFinal: 'dns_shield',
      defaultResolver: 'dns_shield',
    );
    final shield = find(list, 'dns_shield');
    expect(shield.forceIncluded, isFalse);
    expect(shield.locked, isTrue);
    expect(shield.lockedByLabel, 'DNS Final, Default Domain Resolver');
    expect(find(list, 'google_doh').forceIncluded, isFalse);
    expect(find(list, 'google_doh').lockedByLabel, 'Shield DNS');
    expect(find(list, 'google_udp').locked, isFalse);
  });

  // §695 правило 1 — override шаблонной записи: inline с тем же тегом.
  test('override шаблонной группы: inline/Overridden, тело своё, локи по '
      'тегу', () {
    final list = resolve(
      [
        t('google_doh'),
        t('opendns_udp'),
        const DnsServerInline(
          enabled: true,
          tag: 'dns_shield',
          body: {
            'type': 'group',
            'mode': 'fastest',
            'servers': ['google_doh'],
          },
        ),
      ],
      dnsFinal: 'dns_shield',
    );
    final shield = find(list, 'dns_shield');
    expect(shield.kind, ServerKind.inline);
    expect(shield.isOverridden, isTrue);
    expect(shield.overrides, ServerKind.template);
    expect(shield.description, 'Shield DNS');
    expect(shield.groupMembersInList, 1);
    expect(shield.lockedByLabel, 'DNS Final');
    expect(find(list, 'google_doh').lockedByLabel, 'Shield DNS');
    // Член, снятый из состава override, свободен.
    expect(find(list, 'opendns_udp').locked, isFalse);
  });

  test('override шаблонной записи сортируется на месте шаблона', () {
    final list = resolve([
      const DnsServerInline(
          enabled: true, tag: 'mine', body: {'type': 'udp', 'server': 'x'}),
      t('google_doh'),
      const DnsServerInline(enabled: true, tag: 'dns_shield',
          body: {'type': 'group', 'servers': ['google_doh']}),
      t('opendns_udp'),
    ]);
    expect([for (final s in list) s.tag],
        ['google_doh', 'dns_shield', 'opendns_udp', 'mine']);
  });

  test('выключенный член с DNS-опцией правила считается живым', () {
    final list = resolve(
      [
        t('google_doh'),
        t('opendns_udp', enabled: false),
        t('dns_shield', enabled: false),
      ],
      ruleRefsByTag: const {'opendns_udp': 'My rule'},
    );
    expect(find(list, 'google_doh').locked, isTrue);
    expect(find(list, 'dns_shield').groupLiveMembers, 2);
  });

  test('включённая группа держит членов, в т.ч. выключенных', () {
    final list = resolve([
      t('google_doh', enabled: false),
      t('opendns_udp'),
      t('dns_shield'),
    ]);
    expect(find(list, 'google_doh').lockedByLabel, 'Shield DNS');
    expect(find(list, 'opendns_udp').lockedByLabel, 'Shield DNS');
  });

  test('счётчики членов группы — по списку', () {
    final list = resolve([
      t('google_doh', enabled: false),
      t('dns_shield', enabled: false),
    ]);
    final shield = find(list, 'dns_shield');
    expect(shield.groupMembersInList, 1);
    expect(shield.groupLiveMembers, 0);
    expect(shield.enableBlockedEmptyGroup, isTrue);
    // Член включён — группу включить можно.
    final ok = find(
        resolve([t('google_doh'), t('dns_shield', enabled: false)]),
        'dns_shield');
    expect(ok.groupLiveMembers, 1);
    expect(ok.enableBlockedEmptyGroup, isFalse);
    // Включённую пустую группу выключить можно.
    expect(find(resolve([t('dns_shield')]), 'dns_shield')
        .enableBlockedEmptyGroup, isFalse);
  });

  test('inline domain_resolver (строка и {server}) держит цель', () {
    final list = resolve([
      t('google_udp'),
      t('opendns_udp'),
      const DnsServerInline(
        enabled: true,
        tag: 'my-doh',
        body: {
          'type': 'https',
          'server': 'dns.example',
          'domain_resolver': 'google_udp',
        },
      ),
      const DnsServerInline(
        enabled: true,
        tag: 'my-dot',
        description: 'My DoT',
        body: {
          'type': 'tls',
          'server': 'dot.example',
          'domain_resolver': {'server': 'opendns_udp'},
        },
      ),
    ]);
    expect(find(list, 'google_udp').lockedByLabel, 'my-doh');
    expect(find(list, 'opendns_udp').lockedByLabel, 'My DoT');
  });

  // §699 п. 6 — сервер из ключа `hosts` группы держится, как член.
  test('сервер hosts группы залочен описанием группы, в т.ч. выключенный', () {
    final servers = <DnsServerRef>[
      t('google_doh'),
      const DnsServerInline(
        enabled: false,
        tag: 'local_hosts',
        description: 'Home names',
        body: {
          'type': 'hosts',
          'predefined': {
            'wg.home': ['203.0.113.10'],
          },
        },
      ),
      const DnsServerInline(
        enabled: true,
        tag: 'my_group',
        description: 'My group',
        body: {
          'type': 'group',
          'servers': ['google_doh'],
          'hosts': ['local_hosts'],
        },
      ),
    ];
    final list = resolve(servers);
    final hosts = find(list, 'local_hosts');
    expect(hosts.locked, isTrue);
    expect(hosts.lockedByLabel, 'My group');
    expect(canDeleteDnsServer(hosts), isFalse);
    // Ссылка hosts — не член: счётчик членов прежний.
    expect(find(list, 'my_group').groupMembersInList, 1);
    // Бэкап: used_by = group:<tag>, словарь контракта не расширяется.
    expect(
        dnsServerFirstHolds(
          servers: servers,
          dnsRules: const [],
          templateByTag: templateByTag,
        )['local_hosts']
            ?.usedBy,
        'group:my_group');
  });

  test('больше двух источников — первые два и «+N»', () {
    final list = resolve(
      [t('google_doh'), t('opendns_udp'), t('dns_shield')],
      dnsFinal: 'google_doh',
      defaultResolver: 'google_doh',
      ruleRefsByTag: const {'google_doh': 'My rule'},
    );
    final doh = find(list, 'google_doh');
    expect(doh.lockedBySources,
        ['My rule', 'Shield DNS', 'DNS Final', 'Default Domain Resolver']);
    expect(doh.lockedByLabel, 'My rule, Shield DNS +2');
    // Правило — force-include сборки; лок списка — нет.
    expect(doh.forceIncluded, isTrue);
  });

  test('удаление: template без ссылок — да, preset — нет', () {
    final list = resolve([t('opendns_udp')]);
    expect(canDeleteDnsServer(find(list, 'opendns_udp')), isTrue);
    final preset = resolveDisplayedServers(
      const [DnsServerPreset(enabled: true, tag: 'ru:yandex')],
      templateByTag,
      const {
        'ru:yandex': {'type': 'udp', 'tag': 'ru:yandex', 'server': '77.88.8.8'},
      },
    );
    expect(canDeleteDnsServer(preset.single), isFalse);
  });

  test('enabledServerTags: выключенный, залоченный только списком, — вне '
      'пикеров (сборка его не форсирует)', () {
    final list = resolve([
      t('google_doh', enabled: false),
      t('opendns_udp'),
      t('dns_shield'),
    ]);
    expect(find(list, 'google_doh').locked, isTrue);
    expect(enabledServerTags(list), ['opendns_udp', 'dns_shield']);
  });

  // §695 правило 2 — без исключения для force-include.
  test('enabledServerTags: выключенный сервер правила (forced) — вне '
      'пикеров', () {
    final list = resolve(
      [t('google_doh', enabled: false), t('opendns_udp')],
      ruleRefsByTag: const {'google_doh': 'My rule'},
    );
    expect(find(list, 'google_doh').forceIncluded, isTrue);
    expect(enabledServerTags(list), ['opendns_udp']);
  });

  test('больше 32 серверов: порядок человека цел', () {
    final servers = [
      for (var i = 0; i < 60; i++)
        DnsServerInline(
            enabled: true,
            tag: 'mine-$i',
            body: {'type': 'udp', 'server': '192.0.2.$i'}),
    ];
    final shown = resolveDisplayedServers(
        [...servers, t('google_udp')], templateByTag, const {});
    expect([for (final s in shown) s.tag],
        ['google_udp', for (final s in servers) s.tag]);
  });
}
