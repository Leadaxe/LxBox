// 802 — раскрытый шаг: начало длинного ответа и файлы ответов на диске.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/step_answer.dart';

void main() {
  test('начало ответа: по строкам, по знакам, короткий — целиком', () {
    final short = aiAnswerHead(aiAnswerFull({'a': 1}));
    expect([short.head, short.cut, short.lines], ['{\n  "a": 1\n}', false, 3]);
    final many = aiAnswerHead([for (var i = 0; i < 50; i++) 'l$i'].join('\n'));
    expect([many.shown, many.lines, many.cut, many.head.split('\n').last],
        [20, 50, true, 'l19']);
    final exact = aiAnswerHead([for (var i = 0; i < 20; i++) 'l$i'].join('\n'));
    expect([exact.shown, exact.cut], [20, false]);
    final wide = aiAnswerHead('x' * 9000);
    expect([wide.head.length, wide.shown, wide.lines, wide.cut],
        [kAiAnswerChars, 1, 1, true]);
    // Журнал — текстом, а не строкой JSON.
    expect(aiAnswerFull('a\nb'), 'a\nb');
  });

  test('файлы: туда и обратно, чужие разговоры стираются', () async {
    final dir = await Directory.systemTemp.createTemp('answers_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final files = AiAnswerFiles(dir);
    final big = '[{"status":200,"body":"${'x' * 200000}"}]';
    await files.write('c_1', 'b/1', big);
    await files.write('c_2', 'b/1', '[1]');
    expect(((await files.read('c_1', 'b/1'))!.single as Map)['status'], 200);
    await files.keepOnly('c_2');
    expect(await files.read('c_1', 'b/1'), isNull);
    expect(await files.read('c_2', 'b/1'), [1]);
    // Нет своего шага — файл не нужен.
    await files.write('c_2', 'b/2', '[2]');
    await files.keepOnly('c_2', runs: {'b/2'});
    expect([await files.read('c_2', 'b/1'), await files.read('c_2', 'b/2')],
        [null, [2]]);
    await files.keepOnly(null);
    expect(Directory('${dir.path}/answers').existsSync(), isFalse);
  });
}
