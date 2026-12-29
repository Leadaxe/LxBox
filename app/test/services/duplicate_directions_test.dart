import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/direction.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/storage_migration/duplicate_directions.dart';
import 'package:lxbox/services/settings_storage_keys.dart';
import 'package:lxbox/services/template_loader.dart';

import '../storage_migration/golden_harness.dart';

/// Направление, записанное дважды (2.27.4), остаётся одно: в настройках, в
/// рабочем пространстве (то же чтение с диска) и в восстановленной копии.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(TemplateLoader.load);

  const v1 = Direction(tag: 'vpn-1', label: 'VPN ①');
  final fresh = Direction(tag: 'vpn-4', label: defaultLabelForTag('vpn-4'));
  final filtered = fresh.copyWith(nodeFilter: 'DE');

  Map<String, dynamic> doc(List<Direction> list) => {
        'storage_version': kStorageVersion,
        'directions': [for (final d in list) d.toJson()],
      };

  List<Object?> after(List<Direction> list) {
    final d = doc(list);
    dropDuplicateDirectionsIn(d);
    return d['directions'] as List;
  }

  group('какая запись остаётся', () {
    test('та, что человек настраивал, где бы она ни стояла', () {
      expect(after([v1, filtered, fresh]), [v1.toJson(), filtered.toJson()]);
      expect(after([v1, fresh, filtered]), [v1.toJson(), filtered.toJson()]);
    });
    test('настройки важнее имени, имя важнее нового', () {
      final named = fresh.copyWith(label: 'Мой');
      expect(after([fresh, named]), [named.toJson()]);
      // Правки разошлись по записям: целы обе.
      final both = filtered.copyWith(label: 'Мой');
      expect(after([named, filtered]), [both.toJson()]);
      expect(after([filtered, named]), [both.toJson()]);
    });
    test('настроены обе — первая: её правит редактор', () {
      final other = fresh.copyWith(nodeFilter: 'NL');
      expect(after([filtered, other]), [filtered.toJson()]);
    });
    test('дублей нет — документ не тронут', () {
      final d = doc([v1, fresh]);
      final was = jsonEncode(d);
      expect(dropDuplicateDirectionsIn(d), isEmpty);
      expect(jsonEncode(d), was);
    });
  });

  group('хранилище', () {
    late StorageSandbox box;
    setUp(() async => box = await StorageSandbox.create());
    tearDown(() => box.dispose());

    Future<List<String>> stored() async =>
        [for (final d in await SettingsStorage.getDirections()) d.tag];

    test('чтение оставляет одну, записывает и просит пересобрать конфиг',
        () async {
      box.settingsFile
          .writeAsStringSync(jsonEncode(doc([v1, filtered, fresh])));
      SettingsStorage.resetCacheForTesting();
      SettingsStorage.configDirty = false;
      expect(await stored(), ['vpn-1', 'vpn-4']);
      expect((await SettingsStorage.getDirections()).last.nodeFilter, 'DE');
      expect(SettingsStorage.configDirty, isTrue);
      final onDisk = jsonDecode(box.settingsFile.readAsStringSync()) as Map;
      expect(onDisk['directions'], hasLength(2));
    });

    test('имя перешло из второй записи — Направление видно сразу', () async {
      box.settingsFile.writeAsStringSync(
          jsonEncode(doc([v1, filtered, fresh.copyWith(label: 'Мой')])));
      SettingsStorage.resetCacheForTesting();
      final last = (await SettingsStorage.getDirections()).last;
      expect((last.tag, last.label, last.nodeFilter), ('vpn-4', 'Мой', 'DE'));
    });

    for (final merge in [false, true]) {
      test('копия с дублем: merge=$merge', () async {
        await SettingsStorage.replaceRaw(doc([v1, fresh, filtered]),
            merge: merge);
        expect(await stored(), ['vpn-1', 'vpn-4']);
        expect((await SettingsStorage.getDirections()).last.nodeFilter, 'DE');
      });
    }
  });
}
