import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/debug_entry.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/error_humanize.dart';
import 'package:lxbox/vpn/box_vpn_client.dart';
import 'package:lxbox/vpn/slow_calls_log.dart';


void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.leadaxe.lxbox/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  List<String> lines(DebugLevel level) => [
        for (final e in AppLog.I.entries)
          if (e.level == level) e.message,
      ];

  setUp(() {
    AppLog.I.clear();
    SlowCallsLog.I.resetForTest();
    // Android молчит.
    messenger.setMockMethodCallHandler(
        channel, (_) => Completer<Object?>().future);
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('серия служебных задержек — одна обычная строка', (tester) async {
    final vpn = BoxVpnClient();
    unawaited(vpn.getVpnStatus());
    unawaited(vpn.getCoreVersion());
    unawaited(vpn.saveConfig('{}'));
    await tester.pump(const Duration(seconds: 5));
    expect(lines(DebugLevel.info), isEmpty);
    await tester.pump(SlowCallsLog.quiet);
    expect(lines(DebugLevel.error), isEmpty);
    expect(lines(DebugLevel.info).single,
        startsWith('The VPN service was slow to answer: 3 requests in '));
    // Какие именно — в debug.
    expect(lines(DebugLevel.debug).where((l) => l.contains('timed out')),
        hasLength(3));

    unawaited(vpn.getVpnStatus());
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(SlowCallsLog.quiet);
    expect(lines(DebugLevel.info).first,
        startsWith('The VPN service was slow to answer: 1 request in '));
    await tester.pump(const Duration(seconds: 1)); // уведомление журнала
  });

  testWidgets('не остановленный VPN — ошибка', (tester) async {
    unawaited(BoxVpnClient().stopVPN());
    await tester.pump(const Duration(seconds: 10));
    expect(lines(DebugLevel.error).single, contains('stopVPN timed out'));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('начатая серия чужого теста не мешает', (tester) async {
    SlowCallsLog.I.add('getVpnStatus', const Duration(seconds: 3));
    SlowCallsLog.I.resetForTest();
    unawaited(BoxVpnClient().getCoreVersion());
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(SlowCallsLog.quiet);
    expect(lines(DebugLevel.info).single,
        startsWith('The VPN service was slow to answer: 1 request in '));
    await tester.pump(const Duration(seconds: 1));
  });

  test('без связи и отказ сервера — разное', () {
    expect(isNoConnection(const SocketException('Failed host lookup')), isTrue);
    expect(isNoConnection(TimeoutException('x')), isTrue);
    expect(isNoConnection(const HttpException('HTTP 404')), isFalse);
    expect(isNoConnection(const HandshakeException('CERTIFICATE_VERIFY_FAILED')),
        isFalse);
  });
}
