import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/group_check_text.dart';
import 'package:lxbox/services/l10n/get_local_text.dart';
import 'package:lxbox/vpn/cc_channel.dart';

/// Задача 795 — подписи состояния проверки авто-группы (английский рендер).
void main() {
  const en = GetLocalText.en;
  CcGroupCheckStatus st({
    int last = 1000,
    int interval = 180,
    bool running = false,
    bool forced = false,
    bool urgent = false,
  }) =>
      CcGroupCheckStatus(
        tolerance: 50,
        hold: false,
        intervalSeconds: interval,
        checkRunning: running,
        checkForced: forced,
        checkUrgent: urgent,
        lastCheckTime: last,
      );

  group('Last check', () {
    test('до первой проверки — Never', () {
      expect(lastCheckText(5000, st(last: 0), t: en), 'Never');
    });
    test('секунды, минуты, часы', () {
      expect(lastCheckText(1003, st(), t: en), 'just now');
      expect(lastCheckText(1045, st(), t: en), '45 s ago');
      expect(lastCheckText(1000 + 150, st(), t: en), '2 min ago');
      expect(lastCheckText(1000 + 7300, st(), t: en), '2h ago');
    });
    test('часы ядра впереди — just now', () {
      expect(lastCheckText(990, st(), t: en), 'just now');
    });
  });

  group('Next check', () {
    test('проверки не было и она не идёт — строки нет', () {
      expect(nextCheckText(5000, st(last: 0), t: en), isNull);
    });
    test('идёт проверка — Checking… с пометкой', () {
      expect(nextCheckText(1, st(last: 0, running: true), t: en), 'Checking…');
      expect(nextCheckText(1, st(running: true, forced: true), t: en),
          'Checking… · forced');
      expect(
          nextCheckText(1, st(running: true, forced: true, urgent: true), t: en),
          'Checking… · urgent switch');
    });
    test('обратный отсчёт: минуты вверх, секунды под минуту', () {
      expect(nextCheckText(1000, st(), t: en), 'in 3 min');
      expect(nextCheckText(1000 + 61, st(), t: en), 'in 2 min');
      expect(nextCheckText(1000 + 135, st(), t: en), 'in 45 s');
      expect(nextCheckText(1000 + 185, st(), t: en), 'in 0 s');
    });
    test('опоздание до 30 с — in 0 s', () {
      expect(nextCheckText(1000 + 180 + 30, st(), t: en), 'in 0 s');
    });
    test('опоздание больше 30 с — Overdue без срока', () {
      // было: «in 3 min» — выдуманный срок (ещё один интервал)
      expect(nextCheckText(1000 + 180 + 31, st(), t: en), 'Overdue');
      expect(nextCheckText(1000 + 360 + 31, st(), t: en), 'Overdue');
      // жалоба 11.12: 15 мин с прошлой проверки при интервале 15 мин и дольше
      expect(nextCheckText(1000 + 1800, st(interval: 900), t: en), 'Overdue');
    });
  });

  group('штрафы', () {
    test('0 — нет строки; 1; N; с 3 — ⚠', () {
      expect(penaltiesText(0, t: en), isNull);
      expect(penaltiesText(1, t: en), '1 penalty');
      expect(penaltiesText(2, t: en), '2 penalties');
      expect(penaltiesText(3, t: en), '⚠ 3 penalties');
    });
  });

  test('устаревший замер — старше двух интервалов', () {
    expect(isStaleTest(1000, 0, 180), isFalse);
    expect(isStaleTest(1000, 700, 180), isFalse);
    expect(isStaleTest(1000, 600, 180), isTrue);
  });

  group('CcGroup.fromMap', () {
    test('лёгкий список: 10 из 12, без состояния', () {
      final g = CcGroup.fromMap({
        'tag': 'a',
        'type': 'urltest',
        'items': [
          for (var i = 0; i < 10; i++) {'tag': 'n$i', 'penalties': 0}
        ],
        'itemsTotal': 12,
        'intervalSeconds': 0,
      });
      expect(g.itemsComplete, isFalse);
      expect(g.itemsTotal, 12);
      expect(g.status, isNull);
    });
    test('getGroup: состояние и штрафы', () {
      final g = CcGroup.fromMap({
        'tag': 'a',
        'type': 'urltest',
        'items': [
          {'tag': 'n1', 'penalties': 4, 'urlTestDelay': 120, 'urlTestTime': 9}
        ],
        'itemsTotal': 1,
        'intervalSeconds': 180,
        'checkRunning': true,
        'checkForced': true,
        'lastCheckTime': 77,
        'hold': true,
      });
      expect(g.itemsComplete, isTrue);
      expect(g.status!.intervalSeconds, 180);
      expect(g.status!.checkRunning, isTrue);
      expect(g.status!.checkForced, isTrue);
      expect(g.status!.hold, isTrue);
      expect(g.status!.lastCheckTime, 77);
      expect(g.items.single.penalties, 4);
    });
    test('без ключа itemsTotal (старый native) — полный список', () {
      final g = CcGroup.fromMap({'tag': 'a', 'items': [{'tag': 'n'}]});
      expect(g.itemsComplete, isTrue);
      expect(g.itemsTotal, 1);
    });
  });

  group('hold: время проверки', () {
    CcGroup grp({required bool hold, int last = 1000, int heldTest = 1500}) =>
        CcGroup(
          tag: 'auto',
          type: 'urltest',
          selectable: false,
          selected: 'a',
          isExpand: true,
          items: [
            CcOutbound(
                tag: 'a', type: 'vless', urlTestDelay: 90, urlTestTime: heldTest),
            const CcOutbound(
                tag: 'b', type: 'vless', urlTestDelay: 80, urlTestTime: 2000),
          ],
          status: CcGroupCheckStatus(
            tolerance: 0,
            hold: hold,
            intervalSeconds: 60,
            checkRunning: false,
            checkForced: false,
            checkUrgent: false,
            lastCheckTime: last,
          ),
        );

    test('hold — замер удерживаемого узла сдвигает Last check', () {
      expect(groupCheckStatus(grp(hold: true))!.lastCheckTime, 1500);
      // замер другого узла не считается
      expect(groupCheckStatus(grp(hold: true, heldTest: 900))!.lastCheckTime,
          1000);
    });

    test('не hold — время ядра как есть', () {
      expect(groupCheckStatus(grp(hold: false))!.lastCheckTime, 1000);
      expect(groupCheckStatus(null), isNull);
    });
  });
}
