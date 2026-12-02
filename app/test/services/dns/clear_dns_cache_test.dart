import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/dns/clear_dns_cache.dart';

void main() {
  group('runClearDnsCache', () {
    test('VPN off: the core is not called', () async {
      var calls = 0;
      final r = await runClearDnsCache(running: false, clear: () async => calls++);
      expect(r, ClearDnsCacheResult.notRunning);
      expect(calls, 0);
    });

    test('VPN on: one core call, cleared', () async {
      var calls = 0;
      final r = await runClearDnsCache(running: true, clear: () async => calls++);
      expect(r, ClearDnsCacheResult.cleared);
      expect(calls, 1);
    });

    Future<ClearDnsCacheResult> failWith(String code) => runClearDnsCache(
          running: true,
          clear: () async =>
              throw PlatformException(code: code, message: 'rpc error: raw core text'),
        );

    test('tunnel went down meanwhile: not running', () async {
      expect(await failWith('not_running'), ClearDnsCacheResult.notRunning);
      expect(await failWith('failed_precondition'), ClearDnsCacheResult.notRunning);
    });

    test('core without the call: unsupported', () async {
      expect(await failWith('unimplemented'), ClearDnsCacheResult.unsupported);
    });

    test('any other refusal: failed', () async {
      expect(await failWith('unavailable'), ClearDnsCacheResult.failed);
      expect(await failWith('error'), ClearDnsCacheResult.failed);
    });
  });
}
