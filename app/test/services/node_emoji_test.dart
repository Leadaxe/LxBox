import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/services/node_emoji.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';

import '../parser/engine_test_setup.dart';

/// §090 G2b — unit tests для эмодзи-тегов (палитра / hasEmoji / дефолт по
/// протоколу / вставка в rawBody с round-trip через парсер).
void main() {
  // §480 — разбор исполняет секции реестра; без них конвейера нет вовсе
  // (критерий 7 спеки 480).
  setUpAll(loadEngineSections);

  NodeSpec parse(String uri) => parseUri(uri)!;

  WireguardSpec wg({String server = '5.6.7.8', String tag = 'wg-node'}) =>
      WireguardSpec(
        id: '1',
        tag: tag,
        label: 'wg',
        server: server,
        port: 51820,
        rawSource: '',
        privateKey: 'k',
        localAddresses: const [],
        peers: const [],
      );

  group('hasEmoji', () {
    test('detects pictographic + flags, false для plain', () {
      expect(hasEmoji('🏠 Home'), isTrue);
      expect(hasEmoji('⚡ Fast'), isTrue);
      expect(hasEmoji('🇷🇺 RU'), isTrue); // regional-indicator pair
      expect(hasEmoji('PlainName'), isFalse);
      expect(hasEmoji('M1-2'), isFalse);
    });
  });

  group('defaultEmojiFor — приоритет local → WG → UDP → TCP', () {
    test('tuic (UDP/QUIC) → 🚀', () {
      expect(
          defaultEmojiFor(parse(
              'tuic://11111111-1111-1111-1111-111111111111:p@h.example:443?congestion_control=bbr&alpn=h3&sni=h.example#TUIC')),
          '🚀');
    });
    test('§025 WARP (тег WARP) → 🔥☁️ (приоритет над WireguardSpec)', () {
      // Реальный путь: toWireguardUri даёт wireguard://…#WARP → parseUri.
      final warp = parse(
          'wireguard://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaA=@engage.cloudflareclient.com:2408'
          '?publickey=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbA=&address=172.16.0.2/32&reserved=12,34,56#WARP');
      expect(warp, isA<WireguardSpec>());
      expect(warp.tag, 'WARP');
      expect(defaultEmojiFor(warp), '🔥☁️');
    });
    test('§025 WARP+ → 🔥☁️', () {
      expect(defaultEmojiFor(wg(tag: 'WARP+')), '🔥☁️');
    });
    test('§130 MASQUE (тег без эмодзи) → 🎭', () {
      final masque = parse(
          'masque://PRIV=@162.159.198.2:443?publickey=PUB=&address=172.16.0.2/32'
          '&network=h3#plain-masque');
      expect(masque, isA<MasqueSpec>());
      expect(defaultEmojiFor(masque), '🎭');
    });
    test('обычный WireGuard (не WARP) остаётся 🏠', () {
      expect(defaultEmojiFor(wg()), '🏠'); // тег wg-node, не WARP
    });
    // §514 / контракт 1.1.52 — цель `127.0.0.1` / `localhost` / `::1` больше
    // НЕ ПРИЕЗЖАЕТ ссылкой: `parseUri` судит её баннером провайдера и даёт
    // null (кейс ниже это закрепляет). Поэтому приоритет «локальное > протокол»
    // проверяется на спеке, собранной напрямую, а не через разбор URI: ветка
    // 🔁 в defaultEmojiFor жива и нужна — узел с таким адресом попадает в
    // состав не из подписки, а руками (SOCKS-форма, свой конфиг).
    test('local 127.0.0.1 → 🔁 (приоритет над протоколом)', () {
      expect(defaultEmojiFor(wg(server: '127.0.0.1')), '🔁'); // local > WG
    });
    // Сторож нормы, а не эмодзи: кейс выше раньше кормил 🔁 ссылкой на
    // `127.0.0.1`, и «починка» упавшего теста возвратом такой ссылки тихо
    // отменила бы отбраковку баннеров (§514). Если ссылка снова начнёт давать
    // узел — падает здесь, с названной причиной.
    test('§514 — ссылка на loopback есть баннер провайдера, а не узел', () {
      final dropped = XrayDropVerdict();
      final node = parseUri(
          'vless://11111111-1111-1111-1111-111111111111@127.0.0.1:443'
          '?security=none#Subscription expired',
          dropped: dropped);
      expect(node, isNull);
      expect(dropped.explicit, isTrue);
      expect(dropped.reason?.code, 'provider_banner_link');
      // message_from: fragment — ремарка после `#` есть то самое сообщение,
      // ради которого запись существует.
      expect(dropped.reason?.params['message'], 'Subscription expired');
      expect(dropped.reason?.value, '127.0.0.1');
    });
  });

  group('withDefaultEmoji / prependEmojiToRawBody — round-trip через парсер', () {
    test('URI без имени → имя по умолчанию — значок (re-parse подтверждает)', () {
      const uri = 'vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443?security=none';
      final node = parse(uri);
      final out = withDefaultEmoji(uri, node);
      expect(out, isNot(uri)); // изменился
      expect(parse(out).tag, '⚡');
    });

    test('URI с явным именем после # → без изменений, имя буква в букву', () {
      const uri = 'vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443?security=none#warp-v6';
      expect(withDefaultEmoji(uri, parse(uri)), uri);
      expect(parse(uri).tag, 'warp-v6');
    });

    test('JSON с явным tag → без изменений; без tag → значок', () {
      const named = '{"type":"vless","tag":"warp-v6","server":"1.2.3.4",'
          '"server_port":443,"uuid":"00000000-0000-0000-0000-000000000000"}';
      // Узел — любой без эмодзи: решает имя в тексте.
      final node = parse('vless://u@1.2.3.4:443?security=none');
      expect(withDefaultEmoji(named, node), named);
      const bare = '{"type":"vless","server":"1.2.3.4",'
          '"server_port":443,"uuid":"00000000-0000-0000-0000-000000000000"}';
      expect(withDefaultEmoji(bare, node), contains('"tag":"⚡"'));
    });

    test('rawBodyHasOwnName: пустой фрагмент и пустой tag — имени нет', () {
      expect(rawBodyHasOwnName('vless://u@h:1#'), isFalse);
      expect(rawBodyHasOwnName('vless://u@h:1#%20'), isFalse);
      expect(rawBodyHasOwnName('vless://u@h:1#A'), isTrue);
      expect(rawBodyHasOwnName('{"type":"vless","tag":""}'), isFalse);
      expect(rawBodyHasOwnName('[{"type":"vless","tag":"x"}]'), isTrue);
    });

    test('URI уже с эмодзи в имени → без изменений', () {
      const uri = 'vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443?security=none#${'🏠'} Home';
      final node = parse(uri);
      expect(withDefaultEmoji(uri, node), uri);
    });

    test('JSON-outbound: tag получает эмодзи', () {
      const json =
          '{"type":"vless","tag":"JNode","server":"1.2.3.4","server_port":443,'
          '"uuid":"00000000-0000-0000-0000-000000000000"}';
      final out = prependEmojiToRawBody(json, '🔁');
      expect(out.contains('🔁 JNode'), isTrue);
    });

    test('JSON уже с эмодзи → без изменений', () {
      const json = '{"type":"vless","tag":"🏠 J","server":"1.2.3.4",'
          '"server_port":443,"uuid":"00000000-0000-0000-0000-000000000000"}';
      expect(prependEmojiToRawBody(json, '⚡'), json);
    });

    test('idempotent: повторная вставка не дублирует', () {
      const uri = 'vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443?security=none';
      final once = withDefaultEmoji(uri, parse(uri));
      final twice = withDefaultEmoji(once, parse(once));
      expect(twice, once);
    });
  });

  test('каждый эмодзи палитры распознаётся hasEmoji (иначе выбор не сработает)',
      () {
    for (final e in kEmojiPalette) {
      expect(hasEmoji(e), isTrue, reason: 'палитра-эмодзи не матчит _emojiRe: $e');
    }
  });
}
