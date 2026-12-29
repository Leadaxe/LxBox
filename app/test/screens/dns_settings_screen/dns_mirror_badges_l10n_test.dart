import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/dns_settings_screen/widgets/dns_badge.dart';
import 'package:lxbox/screens/dns_settings_screen/widgets/dns_mirror_group_card.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';

// Плашки источника и строка «правил нет» группы From routing rules — на языке
// приложения; на узком экране с крупным шрифтом плашка стоит в одну строку.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const words = {
    'en': ('preset', 'node', 'rule', '(no DNS rules emitted)'),
    'ru': ('пресет', 'узел', 'правило', '(DNS-правил нет)'),
    'zh': ('预设', '节点', '规则', '（没有 DNS 规则）'),
  };

  for (final MapEntry(key: lang, value: (preset, node, rule, none))
      in words.entries) {
    testWidgets('$lang, шрифт ×2, ширина 320', (tester) async {
      await tester.runAsync(() => LocaleController.I.bootstrap(lang));
      addTearDown(LocaleController.I.resetForTesting);
      addTearDown(tester.view.reset);
      tester.view.physicalSize = const Size(320, 2000);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
              size: Size(320, 2000), textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: SingleChildScrollView(
                child: DnsMirrorGroupCard(dragIndex: null, children: [
              for (final kind in ['preset', 'node'])
                DnsMirrorTile(
                  title: 'A long name of a source of DNS rules',
                  previewBodies: const [],
                  sourceKind: kind,
                  enabled: true,
                  onToggle: (_) {},
                ),
              const DnsRuleAspectsTile(
                title: 'A long name of a routing rule',
                fixedIpRow: DnsAspectRow(body: {}, enabled: true),
              ),
            ])),
          ),
        ),
      ));

      expect(tester.takeException(), isNull, reason: 'ничего не вылезло');
      expect(find.text(none), findsNWidgets(2));
      for (final word in [preset, node, rule]) {
        final text =
            find.descendant(of: find.byType(DnsBadge), matching: find.text(word));
        expect(text, findsOneWidget, reason: word);
        expect(tester.getSize(text).height, 24, reason: 'одна строка: $word');
        expect(tester.getRect(find.byType(DnsBadge).first).right,
            lessThanOrEqualTo(320));
      }
    });
  }
}
