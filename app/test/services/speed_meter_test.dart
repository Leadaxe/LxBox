import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/format_utils.dart';
import 'package:lxbox/services/speed_meter.dart';

void main() {
  final t0 = DateTime(2026, 12, 8, 12);
  DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

  test('speed is the change of totals over a window of at least 1 s', () {
    final m = SpeedMeter();
    expect(m.add(at(0), 1000, 5000), isFalse);
    // shorter than the window — nothing yet (Stats ticks every 0.1 s)
    expect(m.add(at(500), 1500, 9000), isFalse);
    expect(m.upload, 0);
    expect(m.add(at(2000), 3000, 25000), isTrue);
    expect(m.upload, 1000); // 2000 B over 2 s
    expect(m.download, 10000);
  });

  test('a gap over 3 s restarts the window and keeps the shown speed', () {
    final m = SpeedMeter()
      ..add(at(0), 0, 0)
      ..add(at(1000), 100, 200);
    expect(m.upload, 100);
    expect(m.add(at(60000), 999999, 999999), isFalse);
    expect(m.upload, 100);
    expect(m.add(at(61000), 999999 + 50, 999999), isTrue);
    expect(m.upload, 50);
    expect(m.download, 0);
  });

  test('a total that went down (new core session) gives 0', () {
    final m = SpeedMeter()
      ..add(at(0), 5000, 5000)
      ..add(at(1000), 10, 20);
    expect(m.upload, 0);
    expect(m.download, 0);
  });

  test('reset clears the speed', () {
    final m = SpeedMeter()
      ..add(at(0), 0, 0)
      ..add(at(1000), 100, 100)
      ..reset();
    expect(m.upload, 0);
    expect(m.add(at(1500), 200, 200), isFalse);
  });

  test('formatSpeed', () {
    expect(formatSpeed(0), '0 B/s');
    expect(formatSpeed(131072), '128.0 KB/s');
  });
}
