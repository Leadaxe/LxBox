// 802 — ссылка на сервер у помощника: метка только на ключе, хост виден, а
// исправленная ссылка снова рабочая.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/template_vars.dart';
import 'package:lxbox/services/ai_chat/link_secrets.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';

import '../../contract_paths.dart';

const _d = '⟦testtest⟧';
const _uuid = '11111111-2222-4333-8444-555555555555';
const _wg = 'YAnz5TF+lXXJte14tji3zlMNftft3/YjyNqLKLpRTkg=';
const _pub = 'xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=';

/// Пароль со всеми знаками, у которых в ссылке свой смысл.
const _odd = r'p@s:s/w#o%r+d?&=1';
final _oddUrl = Uri.encodeComponent(_odd);

Map<Object?, Object?> _body(String link) =>
    parseUri(link)!.emit(TemplateVars.empty).map;

String _decode(String s) {
  for (var i = 0; i < 3; i++) {
    try {
      s = Uri.decodeComponent(s);
    } on ArgumentError {
      break;
    }
  }
  return s;
}

void main() {
  late AiSecretLabels labels;
  setUpAll(loadTestRegistry);
  setUp(() => labels = AiSecretLabels(delimiter: _d));

  /// Ссылка, её ключи: у этих видов виден хост.
  final open = <String, (String, List<String>)>{
    'vless': (
      'vless://$_uuid@node.example.com:443?security=reality&pbk=$_pub'
          '&sid=ab12&sni=cover.example.org&type=tcp#Мой%20сервер',
      [_uuid]
    ),
    'trojan': (
      'trojan://$_oddUrl@node.example.com:8443?sni=cover.example.org#T',
      [_odd]
    ),
    'anytls': ('anytls://$_oddUrl@node.example.com:8443#A', [_odd]),
    'hysteria2': (
      'hysteria2://$_oddUrl@node.example.com:8443?obfs=salamander'
          '&obfs-password=obfs%2Fsecret1&sni=cover.example.org#H',
      [_odd, 'obfs/secret1']
    ),
    'tuic': (
      'tuic://$_uuid:$_oddUrl@node.example.com:8443?sni=cover.example.org#U',
      [_uuid, _odd]
    ),
    'naive': (
      'naive+https://loginname:$_oddUrl@node.example.com:8443#N',
      ['loginname', _odd]
    ),
    'http': (
      'proxy+https://loginname:$_oddUrl@node.example.com:8443#P',
      ['loginname', _odd]
    ),
    'socks': (
      'socks5://loginname:$_oddUrl@node.example.com:1080#S',
      ['loginname', _odd]
    ),
    'ssh': (
      'ssh://loginname:$_oddUrl@node.example.com:2222'
          '?private_key_passphrase=pass%2Bphrase#S',
      ['loginname', _odd, 'pass+phrase']
    ),
    'ss': (
      'ss://${base64.encode(utf8.encode('aes-256-gcm:testpass123'))}'
          '@node.example.com:8388#SS',
      ['testpass123', base64.encode(utf8.encode('aes-256-gcm:testpass123'))]
    ),
    'ss без base64': (
      'ss://2022-blake3-aes-256-gcm:$_oddUrl@node.example.com:8388#SS',
      [_odd]
    ),
    'socks, логин и пароль в base64': (
      'socks5://${base64.encode(utf8.encode('loginname:testpass123'))}'
          '@node.example.com:1080#S',
      ['testpass123', base64.encode(utf8.encode('loginname:testpass123'))]
    ),
    'wireguard': (
      'wireguard://${Uri.encodeComponent(_wg)}@node.example.com:51820'
          '?publickey=${Uri.encodeComponent(_pub)}&address=10.0.0.2/32'
          '&presharedkey=${Uri.encodeComponent(_wg.replaceFirst('Y', 'Z'))}#W',
      [_wg, _wg.replaceFirst('Y', 'Z')]
    ),
  };

  /// Внутри base64 и хост — метка на всю ссылку.
  final whole = <String, String>{
    'vmess': 'vmess://${base64.encode(utf8.encode(jsonEncode({
          'v': '2',
          'ps': 'V',
          'add': 'node.example.com',
          'port': '443',
          'id': _uuid,
          'net': 'tcp',
        })))}',
    'ss, внутри base64 и хост': 'ss://${base64.encode(utf8.encode(
        'aes-256-gcm:testpass123@node.example.com:8388'))}#SS',
    'hysteria2 в обёртке': 'hysteria2://${base64.encode(utf8.encode(
        '$_uuid@node.example.com:443?sni=a.example.com'))}',
    'не разбирается': 'vless://$_uuid@',
  };

  void noKeys(String sent, List<String> keys) {
    for (final k in keys) {
      for (final s in [k, Uri.encodeComponent(k), Uri.encodeQueryComponent(k)]) {
        expect(sent.contains(s), isFalse, reason: 'ушло: $s');
      }
      expect(_decode(sent).contains(k), isFalse, reason: 'ушло: $k');
    }
  }

  for (final MapEntry(key: name, value: (link, keys)) in open.entries) {
    test('$name: виден хост, ключей нет, обратно — тот же узел', () {
      // Человек вставил ссылку, приложение видит её впервые.
      final typed = labels.maskText('вот $link, замени', message: true);
      noKeys(typed, keys);
      expect(typed, contains('node.example.com:'));
      expect(typed, startsWith('вот ${link.substring(0, link.indexOf('://'))}'));
      expect(typed, endsWith(', замени'));
      // Ответ /nodes/link и исходник узла в хранилище.
      for (final json in [
        {'link': link},
        {'kind': 'server', 'name': 'X', 'raw': link},
      ]) {
        final m = labels.mask(json) as Map;
        final sent = '${m['link'] ?? m['raw']}';
        noKeys(sent, keys);
        final back = labels.restoreBody(sent) as String;
        expect(_body(back), _body(link));
        // Домен заменили на IP — ключ прежний.
        final moved = _body(labels.restoreBody(
            sent.replaceFirst('node.example.com', '192.0.2.7')) as String);
        final want = jsonEncode(_body(link))
            .replaceAll('node.example.com', '192.0.2.7');
        expect(jsonEncode(moved), want);
      }
      // Ссылка в параметре пути закодирована ещё раз.
      final masked = labels.maskText(link);
      final api = labels.restoreApi('/x?u=${Uri.encodeComponent(masked)}&b=1');
      final q = Uri.parse(api).queryParameters;
      expect(_body(q['u']!), _body(link));
      expect(q['b'], '1');
    });
  }

  for (final MapEntry(key: name, value: link) in whole.entries) {
    test('$name: метка на всю ссылку', () {
      final sent = labels.maskText('узел $link.', message: true);
      expect(sent, 'узел ${_d}KEY1$_d.');
      expect(labels.restoreBody('${_d}KEY1$_d'), link);
    });
  }

  test('ссылка целиком в URL-кодировке', () {
    final (link, keys) = open['vless']!;
    noKeys(labels.maskText('/x?u=${Uri.encodeComponent(link)}&a=1'), keys);
  });

  test('ссылки одной строкой и в кавычках: чужой ключ не остаётся', () {
    final (a, ka) = open['vless']!;
    final (b, kb) = open['trojan']!;
    for (final sep in [',', ';', '|', "','", '\n', r'\n', ' ']) {
      noKeys(labels.maskText("'$a$sep$b'", message: true), [...ka, ...kb]);
    }
    noKeys(labels.maskText("trojan://pa'ss`word1@h.example.com:443#x"),
        ["ss`word1", "pa'ss"]);
  });

  test('короткий пароль и пароль, равный хосту или SNI', () {
    final short = labels.maskText('trojan://443@h.example.com:443?sni=a.io#443');
    expect(short, 'trojan://${_d}KEY1$_d@h.example.com:443?sni=a.io#443');
    final same = labels.maskText(
        'trojan://cover.example.org@h.example.com:443?sni=cover.example.org#x');
    expect(same,
        'trojan://${_d}KEY2$_d@h.example.com:443?sni=cover.example.org#x');
  });

  test('ключ в имени и в неизвестном параметре не остаётся', () {
    noKeys(
        labels.maskText('vless://$_uuid@h.example.com:443?type=tcp#n-$_uuid'),
        [_uuid]);
    noKeys(
        labels.maskText('vless://$_uuid@h.example.com:443?type=tcp'
            '&password=other-secret&plugin=x%3Bpassword%3Dthird-secret#n'),
        [_uuid, 'other-secret', 'third-secret']);
  });

  test('редкие написания', () {
    // Пароль — слово, которое в поле настроек ключом не бывает.
    expect(labels.maskText('trojan://true@h.example.com:443#x'),
        'trojan://${_d}KEY1$_d@h.example.com:443#x');
    // Пароль в виде домена в параметре, где адреса не бывает.
    noKeys(
        labels.maskText('trojan://pw.example.org@h.example.com:443'
            '?foo=pw.example.org#x'),
        ['pw.example.org']);
    // Проценты строчными.
    labels.maskText('trojan://pass%2Fword123@h.example.com:443#x');
    expect(labels.maskText('see pass%2fword123'), isNot(contains('word123')));
    noKeys(
        labels.maskText('hysteria2%3A//pass12345@h.example.com:443'
            '?obfs=salamander&obfs-password=abc12345 end'),
        ['pass12345', 'abc12345']);
    const link = 'trojan://abc%3A%2F%2Fdef-1@h.example.com:443#x';
    expect(_body(labels.restoreBody(labels.maskText(link)) as String),
        _body(link));
  });

  test('карточка: vmess целиком и INI с двумя пирами', () {
    final vmess = whole['vmess']!;
    labels.maskText(vmess, message: true);
    final use = labels.usesOf('/subs', {'input': '${_d}KEY1$_d'}).single;
    expect([use.host, use.secret.home],
        ['node.example.com:443', {'node.example.com'}]);
    String psk(String c) => '${c * 42}A=';
    final sent = labels.maskText('[Interface]\nPrivateKey = $_wg\n'
        '[Peer]\nPresharedKey = ${psk('b')}\nEndpoint = a.example.com:1\n'
        '[Peer]\nEndpoint = b.example.com:2\nPresharedKey = ${psk('c')}\n');
    expect([for (final u in labels.usesOf('/subs', {'input': sent})) u.host],
        ['a.example.com:1, b.example.com:2', 'a.example.com:1', 'b.example.com:2']);
  });

  test('два сервера с одним ключом — одна метка, хосты разные', () {
    final sent = labels.maskText('vless://$_uuid@a.example.com:443#A\n'
        'vless://$_uuid@b.example.com:443#B');
    expect(sent, 'vless://${_d}KEY1$_d@a.example.com:443#A\n'
        'vless://${_d}KEY1$_d@b.example.com:443#B');
    final uses = labels.usesOf('/subs', {'input': sent});
    expect([for (final u in uses) u.host],
        ['a.example.com:443', 'b.example.com:443']);
  });

  test('карточка: хост тот, который прочтёт разбор', () {
    labels.maskText('vless://$_uuid@a.example.com:443#A', message: true);
    String host(String link) =>
        labels.usesOf('/subs', {'input': link}).single.host;
    const k = '${_d}KEY1$_d';
    expect(host('vless://$k@evil.example.net:443#a.example.com'),
        'evil.example.net:443');
    expect(host('vless://$k@evil:443?x=@a.example.com'), 'evil:443');
    final enc = Uri.encodeComponent(k);
    expect(host('vless://$enc@evil.example.net:443#A'), 'evil.example.net:443');
    expect(
        _body(labels.restoreBody('vless://$enc@a.example.com:443#A') as String)[
            'uuid'],
        _uuid);
  });

  test('INI: метки на ключах, Endpoint виден', () {
    const ini = '[Interface]\nPrivateKey = $_wg\nAddress = 10.0.0.2/32\n'
        'Jc = 4\n\n[Peer]\nPublicKey = $_pub\n'
        'PresharedKey = $_wg\nEndpoint = node.example.com:51820\n';
    final sent = (labels.mask({'name': 'W', 'kind': 'server', 'raw': ini})
        as Map)['raw'] as String;
    noKeys(sent, [_wg]);
    for (final s in ['Jc = 4', _pub, 'Endpoint = node.example.com:51820']) {
      expect(sent, contains(s));
    }
    expect(labels.restoreBody(sent), ini);
    expect(labels.usesOf('/subs', {'input': sent}).single.host,
        'node.example.com:51820');
  });

  test('подписка: виден хост, путь с параметрами — одна метка', () {
    const url = 'https://p.example.com/s/abc?token=x1#my';
    final m = labels.mask({'kind': 'subscription', 'name': 'P', 'url': url})
        as Map;
    expect(m['url'], 'https://p.example.com/${_d}KEY1$_d');
    expect(labels.restoreBody(m['url']), url);
    // И там, где о подписке не сказано, в любом написании.
    expect(labels.maskText('GET $url 200'),
        'GET https://p.example.com/${_d}KEY1$_d 200');
    expect(labels.maskText('u=${Uri.encodeComponent(url)}'),
        isNot(contains('abc')));
    expect(labels.maskText('https://p.example.com/help'),
        'https://p.example.com/help');
    expect(labels.maskText('https://q.io?t=abc', message: true),
        'https://q.io?${_d}KEY3$_d');
  });

  test('ссылка на открытый сайт видна целиком, кроме ключа в параметрах', () {
    const raw = 'https://raw.githubusercontent.com/who/repo/main/list.txt';
    for (final url in [
      raw,
      'https://github.com/who/repo/blob/main/a.md?plain=1#L10',
      'https://who.github.io/subs/list.json',
      'https://ru.wikipedia.org/wiki/VPN?action=raw',
      'https://www.wikipedia.org/a',
      'https://github.com#text',
      'https://t.me/singbox_launcher/4317',
      'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      'http://m.youtube.com/watch?v=dQw4w9WgXcQ',
    ]) {
      expect(labels.maskText('смотри $url, вот', message: true),
          'смотри $url, вот', reason: url);
      // И когда это адрес подписки.
      final m = labels.mask({'kind': 'subscription', 'name': 'P', 'url': url});
      expect((m as Map)['url'], url);
      expect(labels.maskText('GET $url 200'), 'GET $url 200');
    }

    // `?token=` открывает закрытый репозиторий.
    var sent = labels.maskText('$raw?token=GHSAT0AAAA&x=1', message: true);
    expect(sent, '$raw?token=${_d}KEY1$_d&x=1');
    expect(labels.restoreBody(sent), '$raw?token=GHSAT0AAAA&x=1');
    // Известная ссылка — и в журнале, а незнакомая там видна, как раньше.
    expect(labels.maskText('Fetch $raw?token=GHSAT0AAAA&x=1'),
        'Fetch $raw?token=${_d}KEY1$_d&x=1');
    final log = AiSecretLabels(delimiter: _d);
    for (final s in [
      'GET $raw?token=GHSAT0BBBB',
      'GET https://who.github.io/conv?url=https://sub.example/k3yk3y',
    ]) {
      expect(log.maskText(s), s);
      expect(log.mask({'error': s}), {'error': s});
    }
    log.mask({'kind': 'subscription', 'name': 'P', 'url': '$raw?token=ab12'});
    expect(log.maskText('GET $raw?token=ab12 404'),
        'GET $raw?token=${_d}KEY1$_d 404');

    // Имя параметра — по целому слову.
    for (final q in ['author=Leadaxe12', 'keyword=x', 'design=y', 'monkey=z', //
        'encode=a', 'passage=b', 'codec=c']) {
      expect(labels.maskText('https://github.com/a/commits?$q', message: true),
          'https://github.com/a/commits?$q');
    }
    for (final q in ['access_token', 'api-key', 'apikey', 'authToken', //
        'X-Amz-Signature', 'KEY', 'private_token', 'accesskey', 'key2',
        '%74ok%zzen']) {
      expect(labels.maskText('$raw?$q=S3CR', message: true),
          startsWith('$raw?$q=$_d'), reason: q);
    }
    // Ссылки Telegram на прокси секретом не считаются.
    for (final url in [
      'https://t.me/proxy?server=a.io&port=1&secret=ee12',
      'http://t.me/socks?server=a.io&port=1&user=u&pass=p4ss',
      'tg://proxy?server=a.io&port=1&secret=dd34',
      'tg://resolve?domain=lxbox',
      'https://t.me/share/url?url=tg://proxy?server=a.io%26secret=dd34',
      'https://t.me/share/url?url=https%3A%2F%2Ft.me%2Fproxy%3Fsecret%3Dee12',
    ]) {
      expect(labels.maskText('вот $url', message: true), 'вот $url');
      expect(labels.maskText('GET $url'), 'GET $url');
    }
    // Чужая ссылка внутри открытой.
    const own = 'https://sub.example/k3yk3y';
    for (final inner in [own, Uri.encodeComponent(own)]) {
      sent = labels.maskText('https://who.github.io/conv?url=$inner&x=1',
          message: true);
      expect(sent, startsWith('https://who.github.io/conv?url=$_d'));
      expect(sent, allOf(endsWith('&x=1'), isNot(contains('k3yk3y'))));
      expect(labels.restoreBody(sent),
          'https://who.github.io/conv?url=$inner&x=1');
    }
    // Имя и сам параметр в %-коде, пароль во вложенной, ключ перед ней.
    for (final tail in [
      '%74oken=S3CR',
      'u=a%3Ftoken%3DS3CR',
      'u=https://me:S3CR@github.com/a',
      'key=S3CR,https://sub.example/S3CR',
      'token=%ZZS3CR',
    ]) {
      sent = labels.maskText('$raw?$tail&x=1', message: true);
      expect(sent, allOf(startsWith('$raw?'), endsWith('&x=1')), reason: tail);
      expect(sent, isNot(contains('S3CR')), reason: tail);
      expect(labels.restoreBody(sent), '$raw?$tail&x=1');
    }
    // Ссылка без пути, с якорем: разбор не падает.
    expect(labels.maskText('https://p.example.com#a/b', message: true),
        'https://p.example.com#a/b');
    const open = 'https://who.github.io/conv?url=https://github.com/a/b';
    expect(labels.maskText(open, message: true), open);
    sent = labels.maskText('https://me:pa55word@github.com/a/b', message: true);
    expect(sent, allOf(endsWith('@github.com/a/b'), isNot(contains('pa55'))));

    // Прочие и похожие на открытые — как раньше.
    for (final url in [
      'https://p.example.com/s/abc',
      'https://github.com.evil.example/s/abc',
      'https://github.com@evil.example/s/abc',
      'https://notgithub.com/s/abc',
      'https://github.io/s/abc',
      'https://gist.github.com/s/abc',
      'https://gist.githubusercontent.com/s/abc/raw/x.txt',
    ]) {
      expect(labels.maskText(url, message: true), isNot(contains('s/abc')),
          reason: url);
    }
  });

  test('прежний разговор: метка на всю ссылку работает', () {
    final (link, keys) = open['trojan']!;
    final old = AiSecretLabels.fromJson({
      'delimiter': _d,
      'secrets': [
        [link, 'named', 'Node'],
        ['https://p.example.com/s/abc', 'named', 'P'],
      ],
    });
    expect(old.restoreBody({'input': '${_d}KEY1$_d'}), {'input': link});
    expect(old.usesOf('/subs', {'input': '${_d}KEY1$_d'}).single.host,
        'node.example.com:8443');
    expect(old.restoreBody('${_d}KEY2$_d'), 'https://p.example.com/s/abc');
    // Новое — уже по частям.
    final sent = old.maskText(link);
    noKeys(sent, keys);
    expect(sent, contains('node.example.com'));
    // Сохранить и прочесть: адреса ссылки человека при ключе.
    old.maskText('vless://$_uuid@h.example.com:443', message: true);
    final again = AiSecretLabels.fromJson(
        jsonDecode(jsonEncode(old.toJson())) as Map<String, dynamic>);
    expect(again.toJson(), old.toJson());
    final use = again.usesOf('/x', {
      'a': old.maskText('vless://$_uuid@h.example.com:443'),
    }).single;
    expect(use.secret.home, {'h.example.com'});
  });

  test('все ссылки контракта: ключ не ушёл, узел собирается обратно', () {
    var parts = 0;
    for (final f in Directory('$kVendorRoot/corpus/uri')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.uri'))) {
      for (final link in f.readAsLinesSync()) {
        if (link.startsWith('#') || link.trim().isEmpty) continue;
        final node = parseUri(link);
        if (node == null) continue;
        final l = AiSecretLabels(delimiter: _d);
        final sent = (l.mask({'raw': link}) as Map)['raw'] as String;
        expect(_body(l.restoreBody(sent) as String), _body(link), reason: link);
        if (sent == '${_d}KEY1$_d') continue;
        parts++;
        expect(sent, contains(node.server), reason: link);
        void walk(Object? v) {
          if (v is Map) {
            for (final e in v.entries) {
              final x = e.value;
              if (const {'uuid', 'password', 'private_key', 'pre_shared_key',
                    'username'}.contains(e.key) &&
                  x is String && x.length > 7 && !aiIsAddress(x)) {
                expect(_decode(sent).contains(x), isFalse, reason: link);
              }
              walk(x);
            }
          } else if (v is List) {
            v.forEach(walk);
          }
        }

        walk(_body(link));
      }
    }
    expect(parts, greaterThan(250));
  }, skip: corpusTestSkip('ai_chat_link_labels'));

  test('тысячи серверов — быстро', () {
    final list = [
      for (var i = 0; i < 3000; i++)
        {
          'raw': 'vless://${'$i'.padLeft(8, '0')}-2222-4333-8444-555555555555'
              '@h$i.example.com:443?security=tls&sni=a.example.com#n$i',
        },
    ];
    final w = Stopwatch()..start();
    labels.mask(list);
    labels.mask(list);
    // Предел с запасом: занятая машина втрое медленнее.
    expect(w.elapsedMilliseconds, lessThan(20000));
    printOnFailure('${w.elapsedMilliseconds}');
  });
}
