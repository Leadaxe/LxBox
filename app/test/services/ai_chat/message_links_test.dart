// 802 — ссылка в сообщении человека: отправить как есть или вырезать (URL1).
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';

import '../../parser/engine_test_setup.dart';

const _d = '⟦testtest⟧';
const _uuid = 'b1f0c6a2-0d53-4a0e-9a57-5b8e6d4b1c11';

void main() {
  setUpAll(loadEngineSections);
  late AiSecretLabels labels;
  setUp(() => labels = AiSecretLabels(delimiter: _d));
  String said(String s, {bool open = false}) =>
      labels.maskText(s, message: true, open: open);

  const sub = 'https://sub.example.com/api/k3yk3yk3y';
  const node = 'vless://$_uuid@node.example.com:443?security=tls#N';

  test('о чём спрашивают', () {
    for (var i = 0; i < 2; i++) {
      // И после закрытого окна.
      expect(labels.linksToAsk('вот $sub, и $node. и $sub'), [sub, node]);
    }
    for (final t in [
      'не идёт https://youtube.com',
      'https://github.com/Leadaxe/LxBox/blob/main/README.md',
      'tg://proxy?server=a.example&secret=ee12',
      'без ссылок',
    ]) {
      expect(labels.linksToAsk(t), isEmpty, reason: t);
    }
  });

  test('уже известные — без вопроса, и при «отправлять всё» скрыты', () {
    labels.mask({'kind': 'subscription', 'name': 'P', 'url': sub});
    labels.mask({'type': 'vless', 'uuid': _uuid});
    expect(labels.linksToAsk('$sub $node'), isEmpty);
    final t = said('$sub $node', open: true);
    expect(t, isNot(contains('k3yk3yk3y')));
    expect(t, isNot(contains(_uuid)));
    expect(t, contains('@node.example.com:443'));
  });

  test('отправить с ней — дословно, и дальше без вопроса', () {
    labels.decide([sub, node], send: true);
    expect(said('вот $sub, и $node'), 'вот $sub, и $node');
    expect(labels.linksToAsk('$sub $node'), isEmpty);
    // О другой — снова спросить.
    expect(labels.linksToAsk('${sub}2'), ['${sub}2']);
  });

  test('всегда — тоже дословно, без ответа о каждой', () {
    expect(said('вот $sub и $node', open: true), 'вот $sub и $node');
  });

  test('вырезать: URL1, URL2; добавить по метке можно; переживает перезапуск',
      () {
    labels.mask({'token': 'tok-0123456789abcdef'}); // KEY1 занят
    labels.decide([sub, node], send: false);
    expect(said('добавь $sub, потом $node.'),
        'добавь ${_d}URL1$_d, потом ${_d}URL2$_d.');
    // И в журнале, и в ответе.
    expect(labels.maskText('GET $sub 200'), 'GET ${_d}URL1$_d 200');
    for (final l in [labels, AiSecretLabels.fromJson(labels.toJson())]) {
      expect(l.restoreBody({'input': '${_d}URL1$_d'}), {'input': sub});
      expect(l.restoreBody({'input': '${_d}URL2$_d'}), {'input': node});
      expect(l.restoreBody('${_d}KEY1$_d'), 'tok-0123456789abcdef');
      expect(l.restoreApi('/x?u=${_d}URL1$_d'),
          '/x?u=${Uri.encodeComponent(sub)}');
      expect(() => l.restoreBody('${_d}URL3$_d'),
          throwsA(isA<AiUnknownLabel>()));
      expect(l.hasLabel('/x', '${_d}URL1$_d'), isTrue);
    }
    // Подписку добавили: она известна, метка прежняя.
    labels.mask({'kind': 'subscription', 'name': 'P', 'url': sub});
    expect(said('обнови $sub'), 'обнови ${_d}URL1$_d');
    expect(labels.usesOf('/subs', {'input': '${_d}URL1$_d'}).single.host,
        'sub.example.com');
  });

  test('на экране: ключ — именем, вырезанная ссылка — самой ссылкой', () {
    labels.mask({'token': 'tok-0123456789abcdef'});
    labels.decide([sub], send: false);
    expect(
        labels.present('a ${_d}KEY1$_d b ${_d}URL1$_d c ${_d}URL9$_d', (_) => '[k]'),
        'a [k] b $sub c ${_d}URL9$_d');
  });

  test('разрешённая не прячется после журнала и после перезапуска', () {
    for (final always in [false, true]) {
      final l = AiSecretLabels(delimiter: _d);
      if (!always) l.decide([sub, node], send: true);
      final text = 'вот $sub и $node';
      expect(l.maskText(text, message: true, open: always), text);
      expect(l.maskText('GET $sub 404; dial $node'), 'GET $sub 404; dial $node');
      l.maskText(sub, links: true);
      final again = AiSecretLabels.fromJson(l.toJson());
      for (final x in [l, again]) {
        expect(x.linksToAsk(text), isEmpty);
        expect(x.maskText(text, message: true, open: always), text);
      }
    }
  });

  test('не ответил — скрыта, как раньше', () {
    expect(said(sub), startsWith('https://sub.example.com/$_d'));
  });
}
