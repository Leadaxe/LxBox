// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/rule_set_auto_updater.dart';

/// 004-ROUTING · P10 — расписание автообновления наборов: проход
/// планируется через 30 с после старта приложения или подъёма туннеля и
/// только на переднем плане; уход в фон отменяет запланированное.
/// Сам проход (`_run`) здесь не запускается — время не доматывается до
/// срабатывания таймера, сеть и диск не трогаются.
void main() {
  Duration? onlyTimer(FakeAsync async) {
    final timers = async.pendingTimers.toList();
    if (timers.isEmpty) return null;
    expect(timers, hasLength(1), reason: 'одна запланированная попытка');
    return timers.single.duration;
  }

  test('старт приложения → одна попытка через 30 с', () {
    fakeAsync((async) {
      final u = RuleSetAutoUpdater()..start();
      expect(onlyTimer(async), RuleSetAutoUpdater.appStartDelay);
      expect(RuleSetAutoUpdater.appStartDelay, const Duration(seconds: 30));
      u.dispose();
    });
  });

  test('подъём туннеля → одна попытка через 30 с', () {
    fakeAsync((async) {
      final u = RuleSetAutoUpdater()..onVpnConnected();
      expect(onlyTimer(async), RuleSetAutoUpdater.postVpnConnectedDelay);
      expect(RuleSetAutoUpdater.postVpnConnectedDelay,
          const Duration(seconds: 30));
      u.dispose();
    });
  });

  test('повторный триггер не плодит таймеры, а перепланирует', () {
    fakeAsync((async) {
      final u = RuleSetAutoUpdater()
        ..start()
        ..onVpnConnected();
      expect(onlyTimer(async), RuleSetAutoUpdater.postVpnConnectedDelay);
      u.dispose();
    });
  });

  test('уход в фон отменяет запланированную попытку', () {
    fakeAsync((async) {
      final u = RuleSetAutoUpdater()..start();
      u.onAppPaused();
      expect(onlyTimer(async), isNull);
      u.dispose();
    });
  });

  test('в фоне триггеры ничего не планируют; после возврата — планируют', () {
    fakeAsync((async) {
      final u = RuleSetAutoUpdater()..onAppPaused();
      u.start();
      u.onVpnConnected();
      expect(onlyTimer(async), isNull);

      u.onAppResumed();
      u.onVpnConnected();
      expect(onlyTimer(async), RuleSetAutoUpdater.postVpnConnectedDelay);
      u.dispose();
    });
  });

  test('dispose снимает таймер', () {
    fakeAsync((async) {
      final u = RuleSetAutoUpdater()..start();
      u.dispose();
      expect(onlyTimer(async), isNull);
    });
  });

  group('не скачалось — ждать другую сеть', () {
    const wifi = ConnectivityResult.wifi, none = ConnectivityResult.none;
    const mobile = ConnectivityResult.mobile, vpn = ConnectivityResult.vpn;

    void run(
        List<ConnectivityResult> failedOn,
        void Function(FakeAsync async, RuleSetAutoUpdater u,
                void Function(List<ConnectivityResult>) network)
            body) {
      fakeAsync((async) {
        var now = failedOn;
        final events =
            StreamController<List<ConnectivityResult>>.broadcast(sync: true);
        final u = RuleSetAutoUpdater(
            networks: () => events.stream, networkNow: () async => now);
        unawaited(u.waitForNetwork(null));
        async.flushMicrotasks();
        expect(onlyTimer(async), isNull, reason: 'сама сеть — не повод');
        body(async, u, (r) {
          now = r;
          events.add(r);
          async.flushMicrotasks();
        });
        u.dispose();
        async.flushMicrotasks();
        expect(events.hasListener, isFalse);
      });
    }

    test('сети не было и появилась → попытка через 5 с', () {
      run([none], (async, u, network) {
        network([wifi]);
        expect(onlyTimer(async), RuleSetAutoUpdater.networkDelay);
      });
    });
    test('та же сеть и свой туннель — не повод; пропала и вернулась — повод',
        () {
      run([wifi], (async, u, network) {
        network([wifi]);
        network([wifi, vpn]);
        expect(onlyTimer(async), isNull);
        network([none]);
        expect(onlyTimer(async), isNull);
        network([wifi]);
        expect(onlyTimer(async), RuleSetAutoUpdater.networkDelay);
      });
    });
    test('сеть сменилась в фоне → попытка после возврата', () {
      run([wifi], (async, u, network) {
        u.onAppPaused();
        network([mobile]);
        expect(onlyTimer(async), isNull);
        u.onAppResumed();
        async.flushMicrotasks();
        expect(onlyTimer(async), RuleSetAutoUpdater.networkDelay);
        // Свернули до попытки — она не теряется.
        u.onAppPaused();
        expect(onlyTimer(async), isNull);
        u.onAppResumed();
        async.flushMicrotasks();
        expect(onlyTimer(async), RuleSetAutoUpdater.networkDelay);
      });
    });
  });
}
