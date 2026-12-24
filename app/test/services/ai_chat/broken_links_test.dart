// 802 — испорченная ссылка не останавливает разговор: скрытие ключей на ней не
// падает, а упади оно — ссылка прячется целиком.
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/url_mask.dart';

import '../../contract_paths.dart';

const _d = '⟦testtest⟧';
const _uuid = '11111111-2222-4333-8444-555555555555';

void main() {
  setUpAll(loadTestRegistry);

  /// Всё, что делает с текстом разговор. Сработал предохранитель — это тоже
  /// ошибка разбора.
  void through(String s) {
    AppLog.I.clear();
    final l = AiSecretLabels(delimiter: _d);
    final m = l.maskText(s, message: true);
    expect(l.restoreBody(m), s, reason: jsonEncode(s));
    l
      ..usesOf('/subs?u=${Uri.encodeQueryComponent(m)}', {'input': m})
      ..restoreApi('/subs?u=$m')
      ..maskText('GET $s 200')
      ..mask({'kind': 'subscription', 'name': 'P', 'url': s, 'raw': s, 'x': s})
      ..collectSubscriptionNode('P', {'type': 'vless', 'server': s}, s);
    shownSubscriptionUrl(s);
    expect(AppLog.I.entries, isEmpty, reason: jsonEncode(s));
  }

  test('без пути, без хоста, битые %-коды', () {
    for (final s in [
      'https://site#text', 'https://site?x', 'http://1.2.3.4:80#a', //
      'https://', 'https:///a/b', 'https://#a', 'https://?x', 'http://[::1',
      'https://пример.рф/путь?a=б#я', 'https://пример.рф#я', 'http://a:b/x',
      'https://a/%', 'https://a/%zz?%', 'https://a/%FF?u=%FF', 'https://u:p@',
      'https://github.com/%FF?token=%FF', 'https://github.com?u=%zz',
      'https://github.com/a?u=https%3A%2F%2F%FF', 'https://github.com?a=%C3',
      'vless://', 'vless://%@h', 'vless://%FF@h:1?pbk=%FF#%FF', 'vmess://%',
      'ss://#a', 'ss://%FF@h:1', 'trojan://p@[::1', 'vpn://x', 'socks://%FF',
      'vless://$_uuid@h.example.com:443?sni=%FF#%FF',
      'vless://$_uuid@h.example.com:443?sni=%zz&type=tcp#a',
      'trojan://p%FFw@h.example.com:443?sni=a.io', 'socks5://p@h.example.com:1%FF',
      'tg://proxy?secret=%FF', 'vless%3A%2F%2F%FF@h', '%3A%2F%2F%FF',
    ]) {
      through(s);
    }
  });

  test('случайные сочетания', () {
    final r = Random(7);
    const parts = [
      'https://', 'vless://', 'ss://', 'vmess://', 'trojan://', 'tg://', //
      'wireguard://', 'vpn://', 'hysteria2://', 'github.com', 'site.ru',
      'пример.рф', '1.2.3.4', '[::1]', '[', ':80', ':', '@', '/', '?', '#', '&',
      '=', 'token=', 'password=', '%', '%zz', '%FF', '%2F', '%3A%2F%2F', ' ',
      '\n', '"', '{', 'YTpiQGMuZDoxMjM=', '⟦', '\\', ';', ',', '😀', 'pbk=',
    ];
    for (var n = 0; n < 1500; n++) {
      through([
        for (var i = 0; i < 1 + r.nextInt(8); i++)
          parts[r.nextInt(parts.length)],
      ].join());
    }
  });

  test('разбор упал: ссылка — метка целиком, известный ключ тоже', () {
    AppLog.I.clear();
    final l = AiSecretLabels(delimiter: _d)..collect({'token': 'KN0WNKEY'});
    AiSecretLabels.debugBreak = (_) => throw StateError('S3CRET');
    addTearDown(() => AiSecretLabels.debugBreak = null);
    const text = 'вот https://p.example/s3cret и KN0WNKEY, что тут';
    final m = l.maskText(text, message: true);
    expect(m, startsWith('вот $_d'));
    expect(m, endsWith(', что тут'));
    expect(m, allOf(isNot(contains('s3cret')), isNot(contains('KN0WNKEY'))));
    expect(l.restoreBody(m), text);
    final j = l.mask({
      'kind': 'subscription', 'url': 'https://p.example/s3cret', 'n': 5, //
    }) as Map;
    expect([j['url'], j['n']], [startsWith(_d), 5]);
    expect([for (final e in AppLog.I.entries) e.message].join(),
        allOf(contains('hiding of keys failed'), isNot(contains('S3CRET'))));
  });
}
