// Задача 822 — «правило не проверено» в чате: причина доходит до помощника, имя
// сети Wi-Fi — нет. Путь настоящий: исполнитель пачек, маршрут, метки.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/data_kinds.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/ai_chat/secret_sources.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/vpn/platform_channels.dart';

import '../../contract_paths.dart';
import '../assistant/assistant_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestRegistry);

  test('причина на месте, имени сети нет', () async {
    await setUpTempStorage();
    const methods = MethodChannel(PlatformChannels.methods);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    DebugRegistry.I
      ..home = HomeController()
      ..sub = SubscriptionController();
    addTearDown(() {
      messenger.setMockMethodCallHandler(methods, null);
      DebugRegistry.I.home?.dispose();
      DebugRegistry.I.sub?.dispose();
      DebugRegistry.I
        ..home = null
        ..sub = null;
    });
    const reason = 'the domain of the connection is unknown';
    for (final rule in [
      'wifi_ssid=SecretHomeNet',
      'wifi_ssid=[SecretHomeNet Office] rule_set=Video',
    ]) {
      messenger.setMockMethodCallHandler(
          methods,
          (c) async => switch (c.method) {
                'getVpnStatus' => 'Started',
                'ccMatchRoute' => {
                    'rule_index': -1, 'rule': 'final', 'action': 'route',
                    'outbound': 'direct-out', 'chain': ['direct-out'],
                    'not_evaluated': [
                      {'rule_index': 0, 'rule': rule, 'reason': reason},
                    ],
                  },
                _ => null,
              });
      final labels = AiSecretLabels();
      final r = await AiBatchRunner(
        labels: labels,
        collectSecrets: AiSecretCollector(labels).collect,
      ).run([
        AiCall(
            method: 'POST', api: '/diagnostics/route', body: const {'url': 'x.com'}),
      ], consent: {...AiDataKind.values}, approved: false);
      final sent = jsonEncode(r.single.toJson());
      expect(r.single.status, 200);
      expect(sent, contains('rule_not_evaluated: $reason: '));
      expect(sent, isNot(contains('SecretHomeNet')), reason: rule);
    }
  });
}
