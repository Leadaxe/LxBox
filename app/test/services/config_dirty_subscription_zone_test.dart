import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/settings_storage.dart';

/// 801 — флаг «настройки новее конфига», поднятый загрузкой подписки, тихий:
/// гейты пересборки видят [SettingsStorage.configDirty], плашка — только
/// [SettingsStorage.configDirtyVisible].
void main() {
  setUp(() => SettingsStorage.configDirty = false);
  tearDown(() => SettingsStorage.configDirty = false);

  test('подъём из загрузки подписки — dirty, но не видимый', () async {
    await SettingsStorage.asSourceContentUpdate(() async {
      await Future<void>.delayed(Duration.zero); // async-цепочка в зоне
      SettingsStorage.configDirty = true;
    });
    expect(SettingsStorage.configDirty, isTrue);
    expect(SettingsStorage.configDirtyVisible, isFalse);
  });

  test('правка вне зоны делает видимым и поверх тихого', () async {
    await SettingsStorage.asSourceContentUpdate(
        () async => SettingsStorage.configDirty = true);
    SettingsStorage.markConfigDirty();
    expect(SettingsStorage.configDirtyVisible, isTrue);
    // Последующая загрузка подписки видимость не снимает.
    await SettingsStorage.asSourceContentUpdate(
        () async => SettingsStorage.configDirty = true);
    expect(SettingsStorage.configDirtyVisible, isTrue);
  });

  test('успешная пересборка гасит оба признака', () {
    SettingsStorage.markConfigDirty();
    SettingsStorage.configDirty = false;
    expect(SettingsStorage.configDirty, isFalse);
    expect(SettingsStorage.configDirtyVisible, isFalse);
  });

  test('записи самой сборки видимость не поднимают', () async {
    await SettingsStorage.withoutDirtyBump(
        () async => SettingsStorage.configDirty = true);
    expect(SettingsStorage.configDirtyVisible, isFalse);
  });

  test('revealConfigDirty: сбой сборки делает тихий флаг видимым', () async {
    await SettingsStorage.asSourceContentUpdate(
        () async => SettingsStorage.configDirty = true);
    SettingsStorage.revealConfigDirty();
    expect(SettingsStorage.configDirtyVisible, isTrue);
    // На чистом флаге — ничего.
    SettingsStorage.configDirty = false;
    SettingsStorage.revealConfigDirty();
    expect(SettingsStorage.configDirtyVisible, isFalse);
  });

  test('подъём подпиской двигает поколение (гейт пересборки как прежде)',
      () async {
    final before = SettingsStorage.configDirtyGeneration;
    await SettingsStorage.asSourceContentUpdate(
        () async => SettingsStorage.configDirty = true);
    expect(SettingsStorage.configDirtyGeneration, before + 1);
  });
}
