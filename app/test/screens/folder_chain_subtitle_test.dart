import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/subscriptions_screen/widgets/subscription_entry_subtitle.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';

/// Подпись папки в общем списке считает и её цепочки: папка, где лежит
/// только цепочка, не «Empty folder».
void main() {
  setUpAll(() => LocaleController.I.setting = 'en');
  tearDownAll(() => LocaleController.I.setting = 'system');

  Future<void> pump(WidgetTester tester, int chains) async {
    final entry = SubscriptionEntry(
      list: FolderServers(
        id: 'F1',
        name: 'Work',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
      ),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) =>
              buildSubscriptionEntrySubtitle(
                  context, entry, SubscriptionController(),
                  folderChains: chains) ??
              const SizedBox.shrink(),
        ),
      ),
    ));
  }

  testWidgets('папка без серверов и цепочек — Empty folder', (tester) async {
    await pump(tester, 0);
    expect(find.textContaining('Empty folder'), findsOneWidget);
  });

  testWidgets('папка с одной цепочкой не пуста', (tester) async {
    await pump(tester, 1);
    expect(find.textContaining('Empty folder'), findsNothing);
    expect(find.textContaining('1 hop chain'), findsOneWidget);
  });

  testWidgets('две цепочки — число цепочек', (tester) async {
    await pump(tester, 2);
    expect(find.textContaining('2 hop chains'), findsOneWidget);
  });
}
