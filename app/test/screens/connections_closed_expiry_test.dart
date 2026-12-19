import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/connections_screen.dart';
import 'package:lxbox/vpn/platform_channels.dart';

Map<String, Object?> _conn(String id, {DateTime? closedAt}) => {
      'id': id,
      'network': 'tcp',
      'domain': '$id.example',
      'destination': '$id.example:443',
      'createdAt': DateTime.now()
          .subtract(const Duration(minutes: 2))
          .millisecondsSinceEpoch,
      'closedAt': closedAt?.millisecondsSinceEpoch ?? 0,
    };

DateTime _ago(int ms) =>
    DateTime.now().subtract(Duration(milliseconds: ms));

void main() {
  // 605 п. 11 — «Closed kept 30s»: срок от закрытия в ядре, без новых снапшотов.
  // Подписка CcChannel на канал одна на процесс, поэтому событие кладём прямо
  // в канал, а не через sink конкретного теста.
  const channel = MethodChannel(PlatformChannels.ccConnections);

  Future<void> open(WidgetTester tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ConnectionsView())),
    );
    await tester.pump();
  }

  Future<void> send(WidgetTester tester, List<Map<String, Object?>> c) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeSuccessEnvelope(c),
      null,
    );
    await tester.pump();
    await tester.pump();
  }

  Finder row(String id) => find.textContaining('$id.example');

  // Один сценарий: потоки CcChannel живут в зоне первого теста файла, до
  // следующих testWidgets события не дошли бы.
  testWidgets('закрытое уходит через 30 с и не возвращается', (tester) async {
    await open(tester);
    final closedAt = _ago(29000);
    await send(tester, [
      _conn('live'),
      _conn('old', closedAt: _ago(40000)),
      _conn('gone', closedAt: closedAt),
    ]);
    expect(row('live'), findsWidgets);
    expect(row('old'), findsNothing, reason: 'закрыто раньше окна');
    expect(row('gone'), findsWidgets, reason: 'срок ещё идёт');

    // Срок — по настоящим часам, таймер экрана — по часам теста.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1500)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(row('gone'), findsNothing, reason: 'нового снапшота не было');
    expect(row('live'), findsWidgets);

    // Ядро отдаёт закрытое ещё 5 минут.
    await send(tester, [_conn('live'), _conn('gone', closedAt: closedAt)]);
    await tester.pump(const Duration(seconds: 1));
    expect(row('gone'), findsNothing, reason: 'строка не возвращается');

    // Режим «все»: закрытое остаётся без срока.
    await tester.tap(find.byIcon(Icons.history));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 800)),
    );
    await send(tester, [_conn('live'), _conn('old', closedAt: _ago(40000))]);
    await tester.pump(const Duration(seconds: 1));
    expect(row('old'), findsWidgets, reason: 'режим «все»');

    await tester.pumpWidget(const SizedBox());
  });
}
