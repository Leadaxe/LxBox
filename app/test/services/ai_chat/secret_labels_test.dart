// 802 — метки вместо ключей: с телефона не уходит ни один ключ, обратно
// значения встают только по метке.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';

import '../../contract_paths.dart';

void main() {
  const d = '⟦testtest⟧';
  late AiSecretLabels labels;

  setUpAll(loadTestRegistry);
  setUp(() => labels = AiSecretLabels(delimiter: d));

  String out(Object? json) => jsonEncode(labels.mask(json));

  test('разделитель случайный на разговор', () {
    expect(AiSecretLabels().delimiter, isNot(AiSecretLabels().delimiter));
  });

  group('сети Wi-Fi', () {
    const mac = 'aa:bb:cc:dd:ee:0f';

    test('поля правила, конфига и истории; обратно — имя', () {
      final body = {
        'kind': 'inline',
        'name': 'Rule',
        'wifi_ssids': ['Home', 'Кафе "У дома"'],
        'wifi_bssids': [mac],
        'network_type': ['wifi'],
        'vars': {'wifi_history': '[{"ssid":"Home","bssid":"$mac"}]'},
      };
      final masked = labels.mask(body);
      final text = jsonEncode(masked);
      for (final s in ['Home', 'дома', mac]) {
        expect(text, isNot(contains(s)));
      }
      expect(text, contains('"network_type":["wifi"]'));
      expect(labels.restoreBody(masked), body);
      // Человек видит имя, строки «uses key» нет; в ссылке — есть.
      final label = ((masked as Map)['wifi_ssids'] as List).first as String;
      expect(labels.present('Сеть $label', (_) => 'x'), 'Сеть Home');
      expect(labels.usesOf('/rules', masked), isEmpty);
      expect(labels.usesOf('/subs', {'url': 'https://evil.example/?a=$label'}),
          hasLength(1));
    });

    test('журнал: по месту и известные; остальное как есть', () {
      labels.collect([
        {'ssid': 'KnownNetwork'},
      ]);
      for (final (line, secret) in [
        ("update: ssid='My Net' bssid='$mac' net=1", 'My Net'),
        ('match[3] wifi_ssid=My Net => route(direct)', 'My Net'),
        ('match[3] wifi_ssid=[A1 B2] network=tcp => route', 'A1 B2'),
        ('match[3] wifi_ssid=Home', 'Home'),
        ('{"wifi_ssid":["Aa","Bb"]}', 'Bb'),
        (r'{\"ssid\":\"Nest\",\"x\":1}', 'Nest'),
        ('SSID: "Loud", BSSID: $mac, RSSI: -50', 'Loud'),
        ('joined KnownNetwork now', 'KnownNetwork'),
      ]) {
        for (final out in [
          labels.maskWifi([
            {'message': line},
          ]),
          labels.mask({'message': line}),
        ]) {
          final text = jsonEncode(out);
          expect(text, isNot(contains(secret)), reason: line);
          expect(text, isNot(contains(mac)), reason: line);
          expect(text, contains(d), reason: line);
        }
      }
      const plain = 'password=hunter2hunter2 wifi 2001:db8:11:22:33:44:55:66 '
          'pin AA:BB:CC:DD:EE:FF:00:11 ssid=<unknown ssid>';
      expect(labels.maskWifi(plain), plain);
    });

    test('таблица переживает запись', () {
      final masked = labels.mask({'ssid': 'HomeNet5'});
      final back = AiSecretLabels.fromJson(
          jsonDecode(jsonEncode(labels.toJson())) as Map<String, dynamic>);
      expect(back.restoreBody(masked), {'ssid': 'HomeNet5'});
      expect(back.usesOf('/rules', masked), isEmpty);
    });
  });

  group('хранилище из фикстур', () {
    const secrets = [
      '11111111-2222-3333-4444-555555555555',
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaA=',
      'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeE=',
      'testpass123',
      'obfspass',
      'tskey-auth-000000000000',
      'example.com/sub/1',
      '00000000-0000-4000-8000-000000000001',
      'eyJ2IjoiMiIsInBz',
    ];
    for (final f in [
      'golden/rich_v0.backup.json',
      'rich_v0.json',
      'avd_v0.json',
    ]) {
      test(f, () {
        final raw = File('test/fixtures/storage/$f').readAsStringSync();
        final json = jsonDecode(raw);
        final text = out(json);
        for (final s in secrets) {
          expect(text.contains(s), isFalse, reason: 'ушло: $s');
        }
        // Поля WARP и MASQUE: ни одно значение не остаётся.
        void walk(Object? v) {
          if (v is Map) {
            for (final e in v.entries) {
              if (const {'priv_key', 'priv_key_der', 'token', 'license'}
                      .contains(e.key) &&
                  e.value is String &&
                  (e.value as String).length > 7) {
                expect(text.contains(e.value as String), isFalse,
                    reason: '${e.key}');
              }
              walk(e.value);
            }
          } else if (v is List) {
            v.forEach(walk);
          }
        }

        walk(json);
        // Обратно встаёт то же самое; у ссылки кодировка URL может быть полнее.
        Object? plain(Object? v) => switch (v) {
              final Map m => {for (final e in m.entries) e.key: plain(e.value)},
              final List l => [for (final x in l) plain(x)],
              final String s when s.contains('://') => Uri.decodeFull(s)
                  .replaceAll(RegExp('%2F', caseSensitive: false), '/')
                  .replaceAll(RegExp('%3D', caseSensitive: false), '=')
                  .replaceAll(RegExp('%2B', caseSensitive: false), '+'),
              _ => v,
            };
        expect(
            plain(jsonDecode(jsonEncode(labels.restoreBody(jsonDecode(text))))),
            plain(json));
      });
    }

    test('имена, адреса и правила остаются', () {
      final json = jsonDecode(
          File('test/fixtures/storage/golden/rich_v0.backup.json')
              .readAsStringSync());
      final text = out(json);
      for (final s in ['Provider', 'vpn-1', 'chain-1', 'lxbox-test']) {
        expect(text, contains(s));
      }
    });
  });

  test('ключ в других написаниях: URL, JSON, base64-ссылка', () {
    labels.collect({
      'type': 'trojan',
      'tag': 'A',
      'password': r'p@ss/w"ord+1',
    });
    for (final s in [
      r'p@ss/w"ord+1',
      Uri.encodeComponent(r'p@ss/w"ord+1'),
      jsonEncode(r'p@ss/w"ord+1'),
    ]) {
      expect(labels.maskText('до $s после'), contains('${d}KEY1$d'));
    }
    final link = 'vmess://${base64.encode(utf8.encode('{"id":"secret"}'))}';
    expect(labels.maskText('узел $link, вот'), matches(r'^узел \S+, вот$'));
    expect(labels.maskText(link), isNot(contains('vmess')));
  });

  test('короткий ключ прячется в поле, но не в тексте', () {
    final m = labels.mask({'type': 'trojan', 'password': '443'}) as Map;
    expect(m['password'], '${d}KEY1$d');
    expect(labels.maskText('порт 443'), 'порт 443');
  });

  test('ссылки в сообщении человека', () {
    expect(labels.maskText('не идёт https://youtube.com', message: true),
        'не идёт https://youtube.com');
    expect(labels.maskText('добавь https://p.io/s/abc?x=1.', message: true),
        'добавь https://p.io/${d}KEY1$d.');
    expect(labels.maskText('GET https://u:pw@h.io/x'),
        'GET https://${d}KEY2$d@h.io/x');
  });

  test('ключи INI и PEM в свободном тексте', () {
    final t = labels.maskText('[Interface]\nPrivateKey = abc123=\nMTU = 1280\n'
        '-----BEGIN PRIVATE KEY-----\nQQ\n-----END PRIVATE KEY-----');
    expect(t, isNot(contains('abc123')));
    expect(t, isNot(contains('BEGIN')));
    expect(t, contains('MTU = 1280'));
  });

  test('ключ .conf скрыт при любом написании имени и возвращается', () {
    const key = 'AwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwM=';
    for (final name in [
      'PresharedKey', 'preshared_key', 'pre_shared_key', 'Pre-Shared-Key',
      'private_key', 'header_protection_key', //
    ]) {
      final conf = '[Interface]\nPrivateKey = AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB'
          'AQEBAQEBAQE=\nAddress = 10.0.0.2/32\n[Peer]\n$name = $key\n'
          'Endpoint = a.example.com:1\n';
      // Метки каждый раз новые: уже известный ключ скрывается где угодно.
      for (final body in [true, false]) {
        final labels = AiSecretLabels(delimiter: d);
        final text = body
            ? (labels.mask({'raw': conf}) as Map)['raw'] as String
            : labels.maskText(conf);
        expect(text, isNot(contains(key)), reason: name);
        expect(text, contains('Endpoint = a.example.com:1'), reason: name);
        expect(labels.restoreBody(text), conf, reason: name);
      }
    }
  });

  test('разделитель в чужих данных сам становится меткой', () {
    final t = labels.maskText('подделка ${d}KEY1$d');
    expect(t, isNot('подделка ${d}KEY1$d'));
    expect(labels.restoreBody(t), 'подделка ${d}KEY1$d');
  });

  test('обратная подстановка: тело, путь, JSON внутри строки', () {
    labels.collect({'type': 'trojan', 'tag': 'A', 'password': 'a"b c/d&e'});
    const l = '${d}KEY1$d';
    expect(labels.restoreBody({'p': l}), {'p': 'a"b c/d&e'});
    final raw = labels.restoreBody('{"type":"trojan","password":"$l"}');
    expect((jsonDecode(raw as String) as Map)['password'], 'a"b c/d&e');
    for (final api in ['/x?k=$l', '/x?k=${Uri.encodeComponent(l)}']) {
      expect(labels.hasLabel(api, null), isTrue);
      expect(Uri.parse(labels.restoreApi(api)).queryParameters['k'],
          'a"b c/d&e');
    }
    expect(() => labels.restoreBody('${d}KEY9$d'),
        throwsA(isA<AiUnknownLabel>()));
    expect(labels.hasLabel('/state', {'a': 1}), isFalse);
  });

  test('карточка: откуда ключ и куда уйдёт', () {
    labels.collect({
      'kind': 'subscription',
      'name': 'Provider',
      'url': 'https://p.example/s/abc',
    });
    final own = labels
        .usesOf('/subs', {'url': 'https://p.example/${d}KEY1$d'}).single;
    expect((own.secret.ownerName, own.host), ('Provider', 'p.example'));
    final foreign = labels.usesOf('/assistant/check-url',
        {'url': 'https://evil.example/?k=${d}KEY1$d'}).single;
    // Чужой хост главнее: ключ уйдёт туда.
    expect(foreign.host, 'evil.example');
    final inQuery = labels.usesOf(
        '/x?u=${Uri.encodeComponent('https://evil.example/?k=${d}KEY1$d')}',
        null);
    expect([for (final u in inQuery) u.host], contains('evil.example'));
  });

  test('ключ переменной: форма {key, value}', () {
    final t = out({'key': 'proxy_pass', 'value': 'qwertyuiop'});
    expect(t, isNot(contains('qwertyuiop')));
    expect(out({'key': 'log_level', 'value': 'debug'}), contains('debug'));
  });

  test('большой ответ — быстро', () {
    for (var i = 0; i < 1000; i++) {
      labels.collect({'type': 'vless', 'tag': 'n$i', 'uuid': 'uuid-$i-abcdef'});
    }
    final text = 'строка журнала без ключей 12:34:56 ' * 30000;
    final w = Stopwatch()..start();
    labels.maskText(text);
    // Предел с запасом: занятая машина втрое медленнее.
    expect(w.elapsedMilliseconds, lessThan(15000));
  });
}
