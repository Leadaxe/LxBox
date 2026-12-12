import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/subscription_meta.dart';
import 'package:lxbox/services/rule_set_auto_updater.dart';
import 'package:lxbox/services/rule_set_downloader.dart';
import 'package:lxbox/services/subscription/auto_updater.dart';

// 027F — будильник при закрытом окне поднимает движок только с ближайшего
// срока. Срок обязан совпадать с правилом «пора ли» прохода: раньше —
// впустую поднятый движок, позже — пропущенное обновление.

SubscriptionServers _sub({
  bool enabled = true,
  DateTime? lastUpdated,
  DateTime? lastUpdateAttempt,
  int updateIntervalHours = 24,
  int? serverIntervalHours,
  int consecutiveFails = 0,
}) =>
    SubscriptionServers(
      id: 'x',
      name: 'x',
      enabled: enabled,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      url: 'https://example.com/sub',
      lastUpdated: lastUpdated,
      lastUpdateAttempt: lastUpdateAttempt,
      updateIntervalHours: updateIntervalHours,
      consecutiveFails: consecutiveFails,
      meta: serverIntervalHours == null
          ? null
          : SubscriptionMeta(updateIntervalHours: serverIntervalHours),
    );

void main() {
  final t0 = DateTime(2026, 12, 11, 12);

  group('nextAutoUpdateAt ↔ shouldUpdatePure', () {
    final cases = <String, SubscriptionServers>{
      'never fetched': _sub(),
      'fresh success': _sub(lastUpdated: t0, lastUpdateAttempt: t0),
      'success long ago, recent failed try': _sub(
          lastUpdated: t0.subtract(const Duration(days: 3)),
          lastUpdateAttempt: t0),
      'server interval (As subscription)': _sub(
          updateIntervalHours: 0,
          serverIntervalHours: 6,
          lastUpdated: t0,
          lastUpdateAttempt: t0),
    };
    for (final MapEntry(key: name, value: list) in cases.entries) {
      test(name, () {
        final due = nextAutoUpdateAt(list)!;
        // Срок — первый момент, когда проход возьмёт подписку.
        for (final dt in [
          const Duration(minutes: -1),
          Duration.zero,
          const Duration(seconds: 1),
        ]) {
          final at = due.add(dt);
          if (at.isBefore(DateTime.fromMillisecondsSinceEpoch(1))) continue;
          expect(
            AutoUpdater.shouldUpdatePure(
                list: list, force: false, fails: 0, now: at),
            !dt.isNegative,
            reason: 'at due$dt',
          );
        }
      });
    }

    test('never auto: disabled, interval ≤ 0, failure cap', () {
      expect(nextAutoUpdateAt(_sub(enabled: false)), isNull);
      expect(nextAutoUpdateAt(_sub(updateIntervalHours: -1)), isNull);
      expect(nextAutoUpdateAt(_sub(consecutiveFails: 5)), isNull);
    });

    test('disabled subscription counts with "Update disabled subscriptions"',
        () {
      expect(nextAutoUpdateAt(_sub(enabled: false), updateDisabled: true),
          isNotNull);
    });
  });

  test('background failure cap uses the stored count', () {
    expect(backgroundFails(_sub(consecutiveFails: 5), 0), 5);
    expect(backgroundFails(_sub(consecutiveFails: 1), 3), 3);
    expect(
      AutoUpdater.shouldUpdatePure(
          list: _sub(consecutiveFails: 5),
          force: false,
          fails: backgroundFails(_sub(consecutiveFails: 5), 0),
          now: t0),
      isFalse,
    );
  });

  group('RuleSetAutoUpdater.dueAtPure ↔ shouldUpdatePure', () {
    test('no metadata → due at once', () {
      final due = RuleSetAutoUpdater.dueAtPure(
          meta: const RuleSetMeta(), intervalHours: 168)!;
      expect(due.isAfter(t0), isFalse);
    });

    test('Never → no due', () {
      expect(
          RuleSetAutoUpdater.dueAtPure(
              meta: RuleSetMeta(lastUpdated: t0), intervalHours: 0),
          isNull);
    });

    test('boundary matches', () {
      final meta = RuleSetMeta(lastUpdated: t0);
      final due = RuleSetAutoUpdater.dueAtPure(meta: meta, intervalHours: 168)!;
      expect(due, t0.add(const Duration(hours: 168)));
      expect(
          RuleSetAutoUpdater.shouldUpdatePure(
              meta: meta,
              intervalHours: 168,
              now: due.subtract(const Duration(seconds: 1))),
          isFalse);
      expect(
          RuleSetAutoUpdater.shouldUpdatePure(
              meta: meta, intervalHours: 168, now: due),
          isTrue);
    });
  });
}
