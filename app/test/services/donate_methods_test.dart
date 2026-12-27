import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/services/donate_methods.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../storage_migration/golden_harness.dart';

/// §362 — разбор способов поддержки (`app/assets/donate.json`).
void main() {
  group('DonateMethod.fromJson', () {
    test('crypto: адрес обязателен, note опционален', () {
      final m = DonateMethod.fromJson({
        'id': 'usdt-trc20',
        'kind': 'crypto',
        'title': 'USDT · TRON (TRC20)',
        'address': 'TBBEANE',
        'url': 'https://link.trustwallet.com/send?coin=195',
      })!;
      expect(m.isCrypto, true);
      expect(m.address, 'TBBEANE');
      expect(m.note, isNull);
    });

    test('link: без адреса — валиден', () {
      final m = DonateMethod.fromJson({
        'id': 'donate-page',
        'kind': 'link',
        'title': 'Donate page',
        'url': 'https://example.org/donate',
        'note': 'Карты, СБП',
      })!;
      expect(m.isCrypto, false);
      expect(m.note, 'Карты, СБП');
    });

    test('битые записи отбрасываются', () {
      // crypto без адреса — показывать нечего.
      expect(
          DonateMethod.fromJson({
            'id': 'x',
            'kind': 'crypto',
            'title': 'X',
            'url': 'https://x',
          }),
          isNull);
      // нет обязательных полей.
      expect(DonateMethod.fromJson({'id': 'x', 'title': 'X'}), isNull);
      expect(DonateMethod.fromJson({'kind': 'link', 'url': 'https://x'}), isNull);
      expect(DonateMethod.fromJson('garbage'), isNull);
      expect(DonateMethod.fromJson(null), isNull);
    });

    test('kind по умолчанию — link', () {
      final m = DonateMethod.fromJson(
          {'id': 'x', 'title': 'X', 'url': 'https://x'})!;
      expect(m.kind, 'link');
      expect(m.isCrypto, false);
    });
  });

  group('рублёвые способы — тем, кто читает по-русски', () {
    late StorageSandbox box;
    late String? net; // null — сети нет
    setUp(() async {
      box = await StorageSandbox.create();
      net = File('assets/donate.json').readAsStringSync();
      DonateMethods.I
        ..resetCacheForTesting()
        ..httpClientForTesting = MockClient((_) async => net == null
            ? throw const SocketException('x')
            : http.Response.bytes(utf8.encode(net!), 200,
                headers: {'content-type': 'text/plain; charset=utf-8'}));
    });
    tearDown(() async {
      LocaleController.I.resetForTesting();
      DonateMethods.I
        ..resetCacheForTesting()
        ..phoneLanguagesForTesting = null
        ..httpClientForTesting = null;
      await box.dispose();
    });

    Future<List<String>> ids(String lang) async {
      LocaleController.I.setting = lang;
      return [for (final m in await DonateMethods.I.load()) m.id];
    }

    String file({Object? ru}) => jsonEncode({
          'methods': [
            {'id': 'a', 'title': 'A', 'url': 'https://a'},
          ],
          'methods_ru': ?ru,
        });

    test('файл приложения: ru — сначала они, en и zh — только прежние',
        () async {
      const roubles = ['sbp-ru', 'sbp-ru-1500', 'telegram-ru'];
      final en = await ids('en');
      expect(en, isNotEmpty);
      expect(en, isNot(anyElement(isIn(roubles))));
      // Язык сменили, не закрывая приложение: файл уже прочитан.
      expect(await ids('ru'), [...roubles, ...en]);
      expect(await ids('zh'), en);
      LocaleController.I.setting = 'ru';
      final m = (await DonateMethods.I.load()).take(3).toList();
      expect([for (final x in m) (x.title, x.url, x.kind)], [
        ('Оплата СБП из РФ · 500 ₽', 'https://pay.banka.bot/dNFHBF7', 'link'),
        ('Оплата СБП из РФ · 1500 ₽', 'https://pay.banka.bot/dTN1JKM', 'link'),
        ('Через бота в Telegram', 'https://t.me/singbox_launcher/340/7882', 'link'),
      ]);
      // Вышедшие версии читают только `methods`.
      final old = (jsonDecode(net!) as Map)['methods'] as List;
      expect([for (final x in old) (x as Map)['id']], en);
    });

    test('русский среди языков телефона: рубли есть и без русского интерфейса',
        () async {
      for (final (app, phone, roubles) in [
        ('ru', ['en'], true),
        ('en', ['en', 'ru'], true),
        ('en', ['en'], false),
        ('zh', ['zh', 'ru'], true),
      ]) {
        net = file(ru: [
          {'id': 'r', 'title': 'R', 'url': 'https://r'},
        ]);
        DonateMethods.I
          ..resetCacheForTesting()
          ..phoneLanguagesForTesting = () async => phone;
        expect(await ids(app), [if (roubles) 'r', 'a'], reason: '$app $phone');
      }
      // Система языков не отдала — решает язык приложения.
      DonateMethods.I.phoneLanguagesForTesting = () => throw StateError('x');
      expect(await ids('en'), ['a']);
    });

    test('подпись по-русски — только при русском; нет её — общая', () async {
      LocaleController.I.setting = 'ru';
      final m = (await DonateMethods.I.load())
          .firstWhere((x) => x.id == 'github-sponsors');
      expect([for (final t in ['ru', 'en', 'zh']) m.noteFor(t)], [
        'Оплата картой, ежемесячно или разово',
        'Card payment, monthly or one-time',
        'Card payment, monthly or one-time',
      ]);
      for (final ru in [null, '', 5]) {
        final x = DonateMethod.fromJson({
          'id': 'x', 'title': 'X', 'url': 'https://x', 'note': 'N', //
          'note_ru': ?ru,
        })!;
        expect(x.noteFor('ru'), 'N', reason: '$ru');
      }
    });

    test('без нового ключа, с негодным, запись без url', () async {
      for (final (ru, want) in <(Object?, List<String>)>[
        (null, ['a']),
        ('x', ['a']),
        (
          [
            {'id': 'bad', 'title': 'Без адреса'},
            {'id': 'ok', 'title': 'B', 'url': 'https://b'},
          ],
          ['ok', 'a']
        ),
      ]) {
        net = file(ru: ru);
        DonateMethods.I.resetCacheForTesting();
        expect(await ids('ru'), want, reason: '$ru');
      }
    });

    test('сети нет: сохранённый прежней версией файл читается', () async {
      net = null;
      await SettingsStorage.setVar('donate_cache_json', file());
      expect(await ids('ru'), ['a']);
    });
  });
}
