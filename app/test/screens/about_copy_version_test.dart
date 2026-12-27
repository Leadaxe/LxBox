import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/about_screen.dart';
import 'package:lxbox/services/version_info.dart';

void main() {
  testWidgets('a long press on the version copies it with the install source',
      (tester) async {
    String? copied;
    final m = tester.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
        () => m.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(const MaterialApp(home: AboutScreen()));
    await tester.pump();

    final version = 'v${VersionInfo.I.version}';
    await tester.longPress(find.text(version));
    await tester.pump();
    expect(copied, '$version · Installed from GitHub');
    expect(find.text('Copied: $copied'), findsOneWidget);
    // Срок ожидания версии ядра и показ сообщения.
    await tester.pump(const Duration(seconds: 30));
  });
}
