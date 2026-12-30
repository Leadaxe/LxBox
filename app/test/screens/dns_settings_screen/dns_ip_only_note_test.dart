// ignore_for_file: depend_on_referenced_packages
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/dns_ref.dart';
import 'package:lxbox/screens/dns_settings_screen/widgets/dns_ip_only_note.dart';
import 'package:lxbox/screens/dns_settings_screen/widgets/dns_mirror_group_card.dart';
import 'package:lxbox/screens/dns_settings_screen/widgets/dns_rule_tile.dart';
import 'package:lxbox/screens/dns_settings_tab.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/rule_set_contents.dart';
import 'package:lxbox/services/rule_set_downloader.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/template_loader.dart';
import 'package:lxbox/vpn/box_vpn_client.dart' show RuleSetInspectResult;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../../parser/engine_test_setup.dart';

// 692 — вкладка DNS: у правила, чей список состоит из одних IP-адресов, стоит
// причина; у смешанного и доменного её нет.

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const ccStatus = MethodChannel('lxbox/cc/status');
  const ccGroups = MethodChannel('lxbox/cc/groups');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(loadEngineSections);
  tearDownAll(unloadEngineSections);

  late Directory tempDir;
  late SubscriptionController sub;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dns_ip_only_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
    RuleSetDownloader.resetCacheForTesting();
    // Вместо ядра: файл набора в тесте — сами счётчики условий.
    ruleSetInspector = (path) async =>
        RuleSetInspectResult.ok(await File(path).readAsString());
    sub = SubscriptionController();
    await TemplateLoader.load();
    await SettingsStorage.getAllVars();
  });

  tearDown(() async {
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    SettingsStorage.resetCacheForTesting();
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  final boundary = GlobalKey();
  var restoreErrors = () {};

  Future<void> openScreen(WidgetTester tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1.0;
    // Вёрстка вкладки здесь не проверяется: шрифт теста шире настоящего, и
    // тесные места (кнопки у своего правила, строка списка) переполняются и
    // без причины под превью.
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!'${d.exception}'.contains('overflowed by')) {
        onError?.call(d);
      }
    };
    restoreErrors = () {
      FlutterError.onError = onError;
    };
    addTearDown(restoreErrors);
    final home = HomeController();
    addTearDown(home.dispose);
    await tester.pumpWidget(RepaintBoundary(key: boundary, child: MaterialApp(
      debugShowCheckedModeBanner: false,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: LocaleController.supportedLocales,
      home: Scaffold(
        body: DnsSettingsTab(subController: sub, homeController: home),
      ),
    )));
    // Загрузка экрана читает шаблон и хранилище — настоящая зона.
    for (var i = 0;
        i < 50 && find.byKey(const ValueKey('dns_optimistic')).evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    // Состав наборов приходит после загрузки вкладки.
    for (var i = 0;
        i < 50 &&
            !find
                .byType(DnsRuleAspectsTile)
                .evaluate()
                .any((e) => (e.widget as DnsRuleAspectsTile).ipOnly);
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  /// Экран закрывается, таймеры экрана прокручиваются до конца теста.
  Future<void> close(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    restoreErrors();
  }

  Future<void> seed({bool own = true}) async {
    final dir = Directory('${tempDir.path}/docs/rule_sets')..createSync();
    void put(String id, Map<String, int> counts) =>
        File('${dir.path}/$id.srs')
            .writeAsStringSync(jsonEncode({'counts': counts}));
    DnsRuleSrs srs(String name) => DnsRuleSrs(
          name: name,
          id: name,
          srsUrl: 'https://example.com/$name.srs',
          server: 'google_doh',
        );
    CustomRuleTree routing(String name) => CustomRuleTree.flat(
          id: name,
          name: name,
          srsUrl: 'https://example.com/$name.srs',
          dns: const RuleDns(enabled: true, serverTag: 'google_doh'),
        );
    final rules = [routing('Routing geoip'), routing('Routing mixed')];
    put('geoip', {'ip_cidr': 5});
    put('mixed', {'domain_suffix': 3, 'ip_cidr': 5});
    put(rules[0].cacheIds.single, {'ip_cidr': 5});
    put(rules[1].cacheIds.single, {'domain_suffix': 3, 'ip_cidr': 5});
    await SettingsStorage.saveCustomRules(rules);
    await SettingsStorage.saveDnsRulesList([
      srs('geoip'),
      srs('mixed'),
      if (own) ...const [
        DnsRuleInline(name: 'raw ip', rule: {
          'ip_cidr': ['203.0.113.0/24'],
          'server': 'google_doh',
        }),
        DnsRuleInline(name: 'raw domain', rule: {
          'domain_suffix': ['example.org'],
          'server': 'google_doh',
        }),
      ],
    ]);
  }

  testWidgets('строки из правила маршрутизации — для чтения, без крестика',
      (tester) async {
    await tester.runAsync(() => SettingsStorage.saveCustomRules([
          CustomRuleTree.flat(
            id: 'fixed',
            name: 'Fixed',
            domainSuffixes: const ['nas.home'],
            dns: const RuleDns(fixedIps: ['192.168.1.10'], blockHttps: true),
          ),
          CustomRuleTree.flat(
            id: 'v4',
            name: 'V4',
            domainSuffixes: const ['example.com'],
            dns: const RuleDns(
                enabled: true, serverTag: 'google_doh', forceIpv4: true),
          ),
        ]));
    await openScreen(tester);
    final tiles = find.byType(DnsRuleAspectsTile);
    expect(tiles, findsNWidgets(2));
    Finder within(Finder f) => find.descendant(of: tiles, matching: f);
    for (final row in [
      'Fixed IP', 'Block HTTPS/SVCB records', 'Server', 'IPv4 only', //
    ]) {
      expect(within(find.text(row)), findsOneWidget, reason: row);
    }
    expect(within(find.byType(IconButton)), findsNothing);
    expect(within(find.byIcon(Icons.close)), findsNothing);
    expect(within(find.byType(Switch)), findsOneWidget,
        reason: 'свитч только у Server');
    await close(tester);
  });

  testWidgets('причина стоит только у правил из одних адресов',
      (tester) async {
    await tester.runAsync(seed);
    await openScreen(tester);
    final noted = [
      for (final e in find.byType(DnsRuleTile).evaluate())
        if ((e.widget as DnsRuleTile).ipOnly)
          (e.widget as DnsRuleTile).entry.kind,
    ];
    expect(noted, ['srs', 'inline']);
    expect([
      for (final e in find.byType(DnsRuleAspectsTile).evaluate())
        if ((e.widget as DnsRuleAspectsTile).ipOnly)
          (e.widget as DnsRuleAspectsTile).title,
    ], ['Routing geoip']);
    expect(find.byType(DnsIpOnlyNote), findsNWidgets(3));
    await close(tester);
  });

  testWidgets('нет сервера или набора — причина в строке правила',
      (tester) async {
    await tester.runAsync(() async {
      await SettingsStorage.saveCustomRules([
        CustomRulePreset(name: 'RU', presetId: 'ru-direct'),
      ]);
      await SettingsStorage.saveDnsRulesList(const [
        DnsRuleInline(name: 'server', rule: {
          'domain': ['example.org'],
          'server': 'gone_doh',
        }),
        DnsRuleInline(name: 'set', rule: {
          'rule_set': 'gone-set',
          'server': 'google_doh',
        }),
        // Полное имя сервера пресета — живое.
        DnsRuleInline(name: 'full', rule: {
          'domain': ['example.org'],
          'server': 'ru-direct:dns_ru',
        }),
      ]);
    });
    await openScreen(tester);
    expect([
      for (final w in tester.widgetList<DnsRuleNote>(find.byType(DnsRuleNote)))
        w.text,
    ], [
      'DNS server "gone_doh" is off or missing, so the rule does not work.',
      'Rule set "gone-set" is off, not downloaded or missing, '
          'so the rule does not work.',
    ]);
    await close(tester);
  });

  // Снимки 400 в ширину: DNS_IP_SHOTS=<папка> ROBOTO=<папка со шрифтами>.
  final shots = Platform.environment['DNS_IP_SHOTS'];
  for (final lang in ['en', 'ru', 'zh']) {
    testWidgets('снимки $lang', (tester) async {
      await tester.runAsync(() async {
        for (final (family, files) in [
          ('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf']),
          ('monospace', ['Roboto-Regular.ttf']),
          ('MaterialIcons', ['MaterialIcons-Regular.otf']),
        ]) {
          final loader = FontLoader(family);
          for (final f in files) {
            final b =
                File('${Platform.environment['ROBOTO']}/$f').readAsBytesSync();
            loader.addFont(Future.value(ByteData.sublistView(b)));
          }
          await loader.load();
        }
        await LocaleController.I.bootstrap(lang);
        await seed(own: false);
      });
      addTearDown(LocaleController.I.resetForTesting);
      await openScreen(tester);
      tester.view.physicalSize = const Size(400, 6000);
      await tester.pump();
      final top =
          tester.getTopLeft(find.byType(DnsRuleTile).first).dy - 40;
      final bottom =
          tester.getBottomLeft(find.byType(DnsRuleAspectsTile).last).dy + 20;
      await tester.runAsync(() async {
        final r = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final img = await (r.debugLayer! as OffsetLayer)
            .toImage(Rect.fromLTRB(0, top, 400, bottom), pixelRatio: 2);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$shots/dns-ip-$lang.png')
            .writeAsBytesSync(png!.buffer.asUint8List());
      });
      await close(tester);
    }, skip: shots == null);
  }
}
