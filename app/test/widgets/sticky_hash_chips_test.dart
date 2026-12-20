// Чип «domain» балансировщика и галочка «+» под чипами (решение владельца
// 21.12.2026): с галочкой чип читается «domain+» и пишет
// base_domain|process|dest_ip, без неё — «domain» и base_domain.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/widgets/sticky_hash_chips.dart';

void main() {
  late Set<StickyHashKey> keys;

  Future<void> pump(WidgetTester tester, Set<StickyHashKey> initial) async {
    keys = initial;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => StickyHashChips(
            keys: keys,
            onChanged: (v) => setState(() => keys = v),
          ),
        ),
      ),
    ));
  }

  final plus = find.byKey(const ValueKey('sticky-site-plus'));
  final siteChip = find.byKey(const ValueKey('sticky-chip-base_domain'));

  testWidgets('domain+ по умолчанию: галочка стоит, снимается и ставится',
      (tester) async {
    await pump(tester, {StickyHashKey.process, StickyHashKey.siteChain});
    expect(find.text('domain+'), findsOneWidget);
    expect(find.text('+ = |process|dest_ip'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);

    await tester.tap(plus);
    await tester.pump();
    expect(keys, {StickyHashKey.process, StickyHashKey.baseDomain});
    expect(find.text('domain'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);

    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    expect(keys, {StickyHashKey.process, StickyHashKey.siteChain});
  });

  testWidgets('чип domain выключен — галочки нет; включённый — с «+»',
      (tester) async {
    await pump(tester, {StickyHashKey.process});
    expect(plus, findsNothing);
    expect(find.text('domain'), findsOneWidget);

    await tester.tap(siteChip);
    await tester.pump();
    expect(keys, {StickyHashKey.process, StickyHashKey.siteChain});
    expect(plus, findsOneWidget);

    await tester.tap(siteChip);
    await tester.pump();
    expect(keys, {StickyHashKey.process});
    expect(plus, findsNothing);
  });

  testWidgets('прежний domain: чип включён без «+», галочка ставит domain+',
      (tester) async {
    await pump(tester, {StickyHashKey.domain});
    expect(find.text('domain'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await tester.tap(plus);
    await tester.pump();
    expect(keys, {StickyHashKey.siteChain});
  });
}
