import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/stop_reason.dart';

// §279 Phase 0 — разбор строкового native-протокола stop-событий в typed
// StopReason. Инвариант миграции: message() воспроизводит дословно те же
// English-строки, что собирались в HomeController до §279.
void main() {
  group('StopReason.fromEvent', () {
    test('revoked → StopRevoked (errorReason игнорируется)', () {
      final r = StopReason.fromEvent(revoked: true, errorReason: 'whatever');
      expect(r, isA<StopRevoked>());
      expect(
        r!.renderEn(),
        'Another VPN app took the system VPN slot (e.g. an always-on VPN). '
        'Start again to reconnect.',
      );
    });

    test('alert:permission_location:<perms> → typed payload + verbatim render',
        () {
      final r = StopReason.fromEvent(
        revoked: false,
        errorReason: 'alert:permission_location:fine,background',
      );
      expect(r, isA<StopPermissionLocation>());
      expect((r as StopPermissionLocation).permissions, 'fine,background');
      // Debug API lastStartError — та же строка, что до §279.
      expect(r.renderEn(),
          'Stopped: alert:permission_location:fine,background');
    });

    test('прочий errorReason → StopError passthrough', () {
      final r = StopReason.fromEvent(
          revoked: false, errorReason: 'create service: bind failed');
      expect(r, isA<StopError>());
      expect(r!.renderEn(), 'Stopped: create service: bind failed');
    });

    test('чистый user-stop (errorReason null) → null', () {
      expect(StopReason.fromEvent(revoked: false, errorReason: null), isNull);
    });

    // Ядро отвергло DNS-правило с набором из одних IP-адресов. Строка
    // приходит в обёртке Kotlin (локализованный префикс) — ищется по
    // вхождению.
    const dnsRaw = 'Failed to start service: start service: '
        'initialize dns router: validate dns rule[1]: Legacy Address Filter '
        'Fields in DNS rules is deprecated in sing-box 1.14.0 and will be '
        'removed in sing-box 1.16.0';

    test('отказ DNS-правила с IP-набором → StopDnsRuleIpOnly с индексом', () {
      final r = StopReason.fromEvent(revoked: false, errorReason: dnsRaw);
      expect(r, isA<StopDnsRuleIpOnly>());
      final d = r! as StopDnsRuleIpOnly;
      expect(d.index, 1);
      expect(d.ruleName, isNull);
      expect(
        d.renderEn(),
        'A rule with DNS options uses a rule-set of IP addresses only, so the '
        'VPN cannot start. Turn off DNS options in rules whose rule-set lists '
        'IP addresses only. ($dnsRaw)',
      );
    });

    test('с именем правила текст называет правило', () {
      final d = (StopReason.fromEvent(revoked: false, errorReason: dnsRaw)!
              as StopDnsRuleIpOnly)
          .withRuleName('Chinese IP');
      expect(
        d.renderEn(),
        'Rule “Chinese IP” stops the VPN from starting: its DNS options use a '
        'rule-set of IP addresses only. Turn off DNS options in this rule. '
        '($dnsRaw)',
      );
      expect(d == d.withRuleName('Chinese IP'), isTrue);
      expect(d == StopDnsRuleIpOnly.parse(dnsRaw), isFalse);
    });

    test('строка ядра в скобках — без локализованной обёртки', () {
      const core = 'start or reload service: initialize dns router: '
          'validate dns rule[1]: Legacy Address Filter Fields in DNS rules';
      final d = StopReason.fromEvent(
          revoked: false,
          errorReason: 'Не удалось запустить сервис: $core',
          coreError: core)! as StopDnsRuleIpOnly;
      expect(d.raw, core);
      expect(d.renderEn(), endsWith('($core)'));
    });

    test('другие ошибки DNS-роутера остаются StopError', () {
      final r = StopReason.fromEvent(
          revoked: false,
          errorReason: 'initialize dns router: dns rule[0]: unknown server');
      expect(r, isA<StopError>());
    });
  });
}
