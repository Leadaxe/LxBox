import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/screens/custom_rule_edit/edit_controller.dart';
import 'package:lxbox/screens/custom_rule_edit_screen.dart';
import 'package:lxbox/widgets/outbound_picker.dart';

// Список «IP version» на вкладке DNS окна правила (как в лаунчере) и
// автогалка Block HTTPS/SVCB при переходе ответа Default → Dedicated server.
// Уровень контроллера; доступность списка в режиме Fixed IP — виджетом.

CustomRuleEditController _ctrl(CustomRule initial) => CustomRuleEditController(
      initial: initial,
      preset: null,
      existingNames: const {},
    );

CustomRuleTree _rule({RuleDns? dns, RuleResolve? resolve}) =>
    CustomRuleTree.flat(
      id: 'r1',
      name: 'r',
      domainSuffixes: const ['example.com'],
      outbound: 'direct-out',
      dns: dns,
      resolve: resolve,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('IP version: запись', () {
    test('IPv4 only пишет resolve.strategy ipv4_only и dns.forceIpv4', () {
      final c = _ctrl(_rule());
      expect(c.ipVersion, '');
      c.setIpVersion('ipv4_only');
      expect(c.ipVersion, 'ipv4_only');
      final s = c.snapshot();
      expect(s.resolve!.strategy, 'ipv4_only');
      expect(s.resolve!.only, isFalse, reason: 'resolve перед правилом');
      expect(s.dns!.forceIpv4, isTrue);
    });

    for (final v in ['ipv6_only', 'prefer_ipv4', 'prefer_ipv6']) {
      test('$v пишет стратегию и снимает forceIpv4', () {
        final c = _ctrl(_rule(dns: const RuleDns(forceIpv4: true)));
        expect(c.ipVersion, 'ipv4_only');
        c.setIpVersion(v);
        final s = c.snapshot();
        expect(s.resolve!.strategy, v);
        expect(s.dns?.forceIpv4 ?? false, isFalse);
        expect(s.dns, isNull, reason: 'пустой dns не хранится');
      });
    }

    test('сохранённая галка forceIpv4 без стратегии показывается как IPv4 only',
        () {
      final c = _ctrl(_rule(dns: const RuleDns(forceIpv4: true)));
      expect(c.ipVersion, 'ipv4_only');
      // Открыли и закрыли без правки: запись не меняется.
      final s = c.snapshot();
      expect(s.dns!.forceIpv4, isTrue);
      expect(s.resolve, isNull);
    });

    test('стратегия сильнее галки: ipv6_only + forceIpv4 читается ipv6_only',
        () {
      final c = _ctrl(_rule(
          dns: const RuleDns(forceIpv4: true),
          resolve: const RuleResolve(strategy: 'ipv6_only')));
      expect(c.ipVersion, 'ipv6_only');
    });
  });

  group('IP version: «Not set»', () {
    test('resolve, созданный списком, снимается целиком', () {
      final c = _ctrl(_rule());
      c.setIpVersion('ipv6_only');
      expect(c.resolve, isNotNull);
      c.setIpVersion('');
      expect(c.ipVersion, '');
      final s = c.snapshot();
      expect(s.resolve, isNull);
      expect(s.dns, isNull);
    });

    test('сохранённый resolve только со стратегией снимается целиком', () {
      final c = _ctrl(_rule(resolve: const RuleResolve(strategy: 'prefer_ipv6')));
      c.setIpVersion('');
      expect(c.snapshot().resolve, isNull);
    });

    test('сохранённый resolve с сервером остаётся, без стратегии', () {
      final c = _ctrl(_rule(
          resolve: const RuleResolve(
              strategy: 'ipv4_only', serverTag: 'google_udp')));
      c.setIpVersion('');
      final r = c.snapshot().resolve!;
      expect(r.strategy, '');
      expect(r.serverTag, 'google_udp');
    });

    test('Resolve before routing, включённый руками, остаётся', () {
      final c = _ctrl(_rule());
      c.setResolveFirst(true);
      c.setIpVersion('ipv4_only');
      c.setIpVersion('');
      final s = c.snapshot();
      expect(s.resolve, isNotNull);
      expect(s.resolve!.strategy, '');
      expect(s.dns?.forceIpv4 ?? false, isFalse);
    });

    test('заполненное поле Advanced оставляет resolve', () {
      final c = _ctrl(_rule());
      c.setIpVersion('ipv4_only');
      c.resolveTtlCtrl.text = '60';
      c.setIpVersion('');
      final r = c.snapshot().resolve!;
      expect(r.strategy, '');
      expect(r.rewriteTtl, 60);
    });

    test('опция Advanced, выставленная после выбора версии, оставляет resolve',
        () {
      final c = _ctrl(_rule());
      c.setIpVersion('prefer_ipv4');
      c.updateResolve((r) => r.copyWith(disableCache: true));
      c.setIpVersion('');
      final r = c.snapshot().resolve!;
      expect(r.strategy, '');
      expect(r.disableCache, isTrue);
    });

    test('сохранённая галка forceIpv4 снимается «Not set»', () {
      final c = _ctrl(_rule(dns: const RuleDns(forceIpv4: true)));
      c.setIpVersion('');
      final s = c.snapshot();
      expect(s.dns, isNull);
      expect(s.resolve, isNull);
    });
  });

  group('Block HTTPS/SVCB при переходе Default → Dedicated', () {
    test('ставится сама', () {
      final c = _ctrl(_rule());
      expect(c.dnsAnswerMode, DnsAnswerMode.defaultDns);
      expect(c.dns?.blockHttps ?? false, isFalse);
      c.setDnsAnswerMode(DnsAnswerMode.dedicated);
      expect(c.dns!.blockHttps, isTrue);
      expect(c.snapshot().dns!.blockHttps, isTrue);
    });

    test('снятая руками не возвращается, пока ответ остаётся Dedicated', () {
      final c = _ctrl(_rule());
      c.setDnsAnswerMode(DnsAnswerMode.dedicated);
      c.setBlockHttps(false);
      c.setDnsServerTag('google_udp');
      c.setDnsAnswerMode(DnsAnswerMode.dedicated);
      expect(c.snapshot().dns!.blockHttps, isFalse);
    });

    test('у сохранённого правила с Dedicated при открытии не меняется', () {
      final c = _ctrl(_rule(
          dns: const RuleDns(enabled: true, serverTag: 'google_udp')));
      expect(c.dnsAnswerMode, DnsAnswerMode.dedicated);
      expect(c.snapshot().dns!.blockHttps, isFalse);
    });

    test('Fixed IP → Dedicated галку не ставит', () {
      final c = _ctrl(_rule(
          dns: const RuleDns(
              serverTag: 'google_udp', fixedIps: ['192.168.1.10'])));
      expect(c.dnsAnswerMode, DnsAnswerMode.fixedIp);
      c.setDnsAnswerMode(DnsAnswerMode.dedicated);
      expect(c.snapshot().dns!.blockHttps, isFalse);
    });

    test('без условия по домену не ставится', () {
      final c = _ctrl(CustomRuleTree.flat(
          id: 'r2', name: 'ip', ipCidrs: const ['10.0.0.0/8'],
          outbound: 'direct-out'));
      c.setDnsAnswerMode(DnsAnswerMode.dedicated);
      expect(c.snapshot().dns?.blockHttps ?? false, isFalse);
    });
  });

  group('IP version в окне', () {
    Future<void> open(WidgetTester tester, CustomRule initial) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openCustomRuleEditor(
                context,
                initial: initial,
                outboundOptions: const [
                  OutboundOption(value: 'direct-out', label: 'direct-out'),
                ],
                existingNames: const {},
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, 'DNS'));
      await tester.pumpAndSettle();
    }

    Finder ipList() => find.byWidgetPredicate((w) =>
        w is DropdownButton<String> &&
        (w.items ?? const []).any((i) => i.value == 'ipv6_only'));
    Finder radio(DnsAnswerMode m) => find.byWidgetPredicate(
        (w) => w is RadioListTile<DnsAnswerMode> && w.value == m);

    testWidgets('Fixed IP делает список недоступным, Dedicated — доступным',
        (tester) async {
      await open(
          tester,
          _rule(
              dns: const RuleDns(
                  serverTag: 'google_udp', fixedIps: ['192.168.1.10'])));
      expect(ipList(), findsOneWidget);
      expect(tester.widget<DropdownButton<String>>(ipList()).onChanged,
          isNull);

      await tester.tap(radio(DnsAnswerMode.dedicated));
      await tester.pumpAndSettle();
      expect(tester.widget<DropdownButton<String>>(ipList()).onChanged,
          isNotNull);
    });

    testWidgets('сохранённая галка forceIpv4 выбрана в списке как IPv4 only',
        (tester) async {
      await open(tester, _rule(dns: const RuleDns(forceIpv4: true)));
      expect(tester.widget<DropdownButton<String>>(ipList()).value,
          'ipv4_only');
    });

    testWidgets('без условия по домену сохранённую версию можно только снять',
        (tester) async {
      await open(
          tester,
          CustomRuleTree.flat(
            id: 'r1',
            name: 'r',
            packages: const ['org.example.app'],
            outbound: 'direct-out',
            dns: const RuleDns(forceIpv4: true),
          ));
      DropdownButton<String> list() => tester
          .widget(find.byWidgetPredicate((w) =>
              w is DropdownButton<String> &&
              '${w.key}'.contains('ip-version-')));
      expect([for (final i in list().items!) i.value], ['', 'ipv4_only']);
      expect(list().onChanged, isNotNull);

      list().onChanged!('');
      await tester.pumpAndSettle();
      expect(list().value, '');
      expect(list().onChanged, isNull, reason: 'задать новую нельзя');
    });
  });
}
