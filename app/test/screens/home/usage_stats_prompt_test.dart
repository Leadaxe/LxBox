import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/home/usage_stats_prompt.dart';
import 'package:lxbox/services/install_source.dart';
import 'package:lxbox/services/usage_stats/usage_identity.dart';
import 'package:lxbox/services/usage_stats/usage_sender.dart';

/// Разовый вопрос о статистике: галочка по источнику установки, красный блок
/// при снятой галочке, OK применяет галочку, «назад» не включает.

class _MemStore extends UsageStatsStore {
  _MemStore() : super(Directory('/nonexistent-usage-stats'));

  UsageStatsState s = const UsageStatsState();

  @override
  Future<UsageStatsState> read() async => s;

  @override
  Future<void> write(UsageStatsState next) async => s = next;
}

final _checkbox = find.byKey(const ValueKey('usage-prompt-share'));
final _roaming = find.byKey(const ValueKey('usage-prompt-roaming'));
final _warning = find.byKey(const ValueKey('usage-prompt-warning'));
final _ok = find.widgetWithText(FilledButton, 'OK');
final _no = find.widgetWithText(TextButton, 'No, thanks');
final _send = find.widgetWithText(FilledButton, 'OK, send');

void main() {
  late _MemStore store;
  late UsageSender sender;

  setUp(() {
    store = _MemStore();
    sender = UsageSender(store: () async => store, checkOnChange: false);
  });
  tearDown(InstallSourceResolver.resetForTest);

  Future<void> open(WidgetTester tester, InstallSource source) async {
    InstallSourceResolver.setForTest(source);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => maybeShowUsageStatsPrompt(context, sender: sender),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Help improve L×Box'), findsOneWidget);
  }

  bool ticked(WidgetTester tester) =>
      tester.widget<CheckboxListTile>(_checkbox).value!;

  for (final source in [InstallSource.github, InstallSource.play]) {
    testWidgets('${source.name}: ticked, no warning; OK turns statistics on',
        (tester) async {
      await open(tester, source);
      expect(ticked(tester), isTrue);
      expect(_warning, findsNothing);
      await tester.tap(_ok);
      await tester.pumpAndSettle();
      expect(find.text('Help improve L×Box'), findsNothing);
      expect(store.s.share, isTrue);
      expect(store.s.asked, isTrue);
    });
  }

  testWidgets('unticking shows the warning and two buttons; No leaves statistics off',
      (tester) async {
    await open(tester, InstallSource.github);
    await tester.tap(_checkbox);
    await tester.pump();
    expect(ticked(tester), isFalse);
    expect(_warning, findsOneWidget);
    expect(find.textContaining('By keeping the box ticked'), findsOneWidget);
    expect(find.text('See the full list of what is sent'), findsOneWidget);
    await tester.tap(_checkbox);
    await tester.pump();
    expect(_warning, findsNothing);
    await tester.tap(_checkbox);
    await tester.pump();
    await tester.tap(_no);
    await tester.pumpAndSettle();
    expect(store.s.share, isFalse);
    expect(store.s.asked, isTrue);
    expect(shouldAskUsageStats(store.s), isFalse);
  });

  testWidgets('unticked: no OK, OK, send turns statistics on',
      (tester) async {
    await open(tester, InstallSource.github);
    expect(_no, findsNothing);
    expect(_send, findsNothing);
    await tester.tap(_checkbox);
    await tester.pump();
    expect(_ok, findsNothing);
    expect(_no, findsOneWidget);
    await tester.tap(_send);
    await tester.pumpAndSettle();
    expect(store.s.share, isTrue);
    expect(store.s.asked, isTrue);
  });

  testWidgets("Don't send while roaming: ticked by default, greyed out while "
      'the main box is unticked; its choice is saved with OK', (tester) async {
    await open(tester, InstallSource.github);
    CheckboxListTile roaming() => tester.widget<CheckboxListTile>(_roaming);
    expect(find.text("Don't send while roaming"), findsOneWidget);
    expect(roaming().value, isTrue);
    expect(roaming().onChanged, isNotNull);
    await tester.tap(_checkbox);
    await tester.pump();
    expect(roaming().onChanged, isNull);
    await tester.tap(_checkbox);
    await tester.pump();
    await tester.tap(_roaming);
    await tester.pump();
    expect(roaming().value, isFalse);
    await tester.tap(_ok);
    await tester.pumpAndSettle();
    expect(store.s.share, isTrue);
    expect(store.s.noRoaming, isFalse);
  });

  testWidgets('OK with the roaming box left ticked keeps it on',
      (tester) async {
    await open(tester, InstallSource.play);
    await tester.tap(_ok);
    await tester.pumpAndSettle();
    expect(store.s.noRoaming, isTrue);
  });

  testWidgets('back closes without turning statistics on', (tester) async {
    await open(tester, InstallSource.github);
    expect(ticked(tester), isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Help improve L×Box'), findsNothing);
    expect(store.s.share, isFalse);
    expect(store.s.asked, isTrue);
  });

  testWidgets('tap outside closes without turning statistics on',
      (tester) async {
    await open(tester, InstallSource.play);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Help improve L×Box'), findsNothing);
    expect(store.s.share, isFalse);
    expect(store.s.asked, isTrue);
  });

  testWidgets('fdroid: unticked, warning at once; No leaves statistics off',
      (tester) async {
    await open(tester, InstallSource.fdroid);
    expect(ticked(tester), isFalse);
    expect(_warning, findsOneWidget);
    expect(find.textContaining('By ticking the box'), findsOneWidget);
    await tester.tap(_no);
    await tester.pumpAndSettle();
    expect(store.s.share, isFalse);
    expect(store.s.asked, isTrue);
  });

  testWidgets('fdroid: ticking the box and OK turns statistics on',
      (tester) async {
    await open(tester, InstallSource.fdroid);
    await tester.tap(_checkbox);
    await tester.pump();
    expect(_warning, findsNothing);
    await tester.tap(_ok);
    await tester.pumpAndSettle();
    expect(store.s.share, isTrue);
    expect(store.s.asked, isTrue);
  });

  // Экран полного списка ходит в канал VPN (в widget-тесте виснет), поэтому
  // поверх окна кладётся простой экран: проверяется, что окно под ним живо.
  testWidgets('back from a screen over the dialog keeps the box unticked',
      (tester) async {
    await open(tester, InstallSource.github);
    await tester.tap(_checkbox);
    await tester.pump();
    Navigator.of(tester.element(_checkbox)).push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('full list'))));
    await tester.pumpAndSettle();
    expect(find.text('full list'), findsOneWidget);
    Navigator.of(tester.element(find.text('full list'))).pop();
    await tester.pumpAndSettle();
    expect(ticked(tester), isFalse);
    expect(_warning, findsOneWidget);
    await tester.tap(_no);
    await tester.pumpAndSettle();
    expect(store.s.share, isFalse);
  });

  testWidgets('small screen, large font: content scrolls, No reachable',
      (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, InstallSource.fdroid);
    expect(tester.takeException(), isNull);
    await tester.tap(_no);
    await tester.pumpAndSettle();
    expect(store.s.asked, isTrue);
  });

  testWidgets('not shown again once answered', (tester) async {
    await open(tester, InstallSource.github);
    await tester.tap(_checkbox);
    await tester.pump();
    await tester.tap(_no);
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Help improve L×Box'), findsNothing);
  });
}
