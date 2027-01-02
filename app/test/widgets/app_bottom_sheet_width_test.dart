import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/widgets/app_bottom_sheet.dart';

/// Шторка из коротких строк занимает всю ширину экрана, а не сжимается до
/// ширины текста по центру (окно Ping устройства Tailscale).
void main() {
  testWidgets('a sheet with short text takes the whole width', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppBottomSheet<void>(
              context: context,
              builder: (_) => const Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Text('140 ms')],
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(BottomSheet)).width, 400);
    expect(tester.getTopLeft(find.text('140 ms')).dx, 0);
  });
}
