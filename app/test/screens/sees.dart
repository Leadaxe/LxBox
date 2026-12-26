import 'package:flutter_test/flutter_test.dart';

import '../services/ai_chat/chats_bench.dart';

/// Дождаться, что на экране будет [m], а не гадать, сколько это займёт: ответ
/// подставного сервера и запись на диск на занятой машине идут дольше.
Future<void> sees(WidgetTester tester, Finder f, Matcher m,
    {String? reason}) async {
  await soon(tester, () => m.matches(f, {}));
  expect(f, m, reason: reason);
}

/// Дождаться [ok]; не дождались — проверка ниже скажет, чего нет.
Future<void> soon(WidgetTester tester, bool Function() ok) async {
  for (var i = 0; i < 1000 && !ok(); i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

/// Начатое закончилось: чтения, опросы, письма и записи. Время теста идёт
/// вместе с настоящим — иначе начатое нажатием не кончится.
Future<void> settled(WidgetTester tester, Bench b) async {
  for (var i = 0, still = 0; i < 1000 && still < 5; i++) {
    final was = b.work;
    var saved = false;
    b.chat.saved.whenComplete(() => saved = true);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 3)));
    await tester.pump(const Duration(milliseconds: 20));
    still = saved && !b.work.$1 && b.work == was ? still + 1 : 0;
  }
}
