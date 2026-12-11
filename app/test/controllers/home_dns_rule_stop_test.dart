// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/models/home_state.dart';
import 'package:lxbox/services/builder/rule_origins.dart';
import 'package:lxbox/services/haptic_service.dart';
import 'package:lxbox/services/rule_hits.dart' show RuleOriginsStore;
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/vpn/cc_channel.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempRoot);
  final String tempRoot;
  @override
  Future<String?> getApplicationDocumentsPath() async => tempRoot;
  @override
  Future<String?> getApplicationSupportPath() async => tempRoot;
}

/// Ядро отвергло DNS-правило с набором из одних IP-адресов: всплывающая
/// строка называет правило вкладки Rules, которое эту запись выпустило.
/// Экран, показав строку, сразу зовёт `clearError` — имя обязано дойти и
/// после этого (на эмуляторе оно не доходило: проверка «причина та же»
/// видела обнулённый `stopReason`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('com.leadaxe.lxbox/methods');
  const ccStatus = MethodChannel('lxbox/cc/status');
  const ccGroups = MethodChannel('lxbox/cc/groups');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempDir;
  late HomeController controller;

  const coreLine = 'Failed to start service: start or reload service: '
      'initialize dns router: validate dns rule[1]: Legacy Address Filter '
      'Fields in DNS rules is deprecated in sing-box 1.14.0';

  final config = <String, dynamic>{
    'dns': {
      'rules': [
        {'query_type': ['HTTPS'], 'action': 'reject'},
        {'rule_set': ['QA geoip:geoip-cn'], 'server': 'dns-cn'},
      ],
    },
    'route': {
      'rules': [
        {'rule_set': ['QA geoip:geoip-cn'], 'outbound': 'direct-out'},
      ],
    },
  };

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dns_rule_stop_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    HapticService.I.enabled = false;
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, (call) async => null);
    }
    controller = HomeController();
  });

  tearDown(() async {
    controller.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final ch in [methods, ccStatus, ccGroups]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> seed() async {
    await SettingsStorage.saveCustomRules(
        [CustomRuleTree(id: 'rule-qa', name: 'QA geoip', enabled: true)]);
    await RuleOriginsStore.save(
      config,
      const RuleOrigins(
        route: [RuleOrigin(owner: 'rule-qa', type: 'default', verb: 'route')],
        dns: [
          RuleOrigin(type: 'default', verb: 'reject'),
          RuleOrigin(owner: 'rule-qa', type: 'default', verb: 'route'),
        ],
      ),
    );
    controller.debugSetConfigRaw(jsonEncode(config));
  }

  TunnelStatusEvent event(TunnelStatus status, {String? reason}) =>
      TunnelStatusEvent(
        status: status,
        raw: status == TunnelStatus.connecting ? 'Starting' : 'Stopped',
        errorReason: reason,
      );

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      if (controller.state.lastStartError.contains('QA geoip')) return;
    }
  }

  test('имя правила доходит и после clearError экрана', () async {
    await seed();
    controller.debugHandleStatusEvent(event(TunnelStatus.connecting));
    controller.debugHandleStatusEvent(
        event(TunnelStatus.disconnected, reason: coreLine));
    // Экран показал общий текст и сразу сбросил ошибку.
    controller.clearError();
    await settle();

    expect(controller.state.stopReason, isA<StopDnsRuleIpOnly>());
    expect(
      controller.state.lastError?.renderEn(),
      startsWith('Rule “QA geoip” stops the VPN from starting'),
    );
    expect(controller.state.lastStartError, contains('($coreLine)'));
  });

  test('новый старт во время поиска — имя не ставится', () async {
    await seed();
    controller.debugHandleStatusEvent(event(TunnelStatus.connecting));
    controller.debugHandleStatusEvent(
        event(TunnelStatus.disconnected, reason: coreLine));
    controller.debugHandleStatusEvent(event(TunnelStatus.connecting));
    await settle();

    expect(controller.state.lastStartError, isNot(contains('QA geoip')));
  });
}
