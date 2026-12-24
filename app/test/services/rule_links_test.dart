import 'dart:convert';
import 'dart:io' show ZLibCodec;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/services/rule_links.dart';
import 'package:lxbox/services/rule_transfer.dart';

/// Задача 819 — правила ссылкой: запись, снисходительное чтение, адресная
/// форма, ошибки, скачивание.
void main() {
  const json =
      '{"app":"lxbox","kind":"rules","format":2,"rules":[{"name":"Ads","x":"кириллица"}]}';

  group('ссылка с правилами внутри', () {
    test('запись → чтение возвращает тот же JSON', () {
      final link = encodeRulesLink(json);
      expect(link, startsWith(kRulesLinkPrefix));
      final data = link.substring(kRulesLinkPrefix.length);
      expect(data, matches(RegExp(r'^[A-Za-z0-9_-]+$')));
      final p = parseRulesLink(link);
      expect(p, isA<RulesLinkInline>());
      expect((p as RulesLinkInline).json, json);
      // и разбор как у файла
      expect(parseRulesImport(p.json).rawRules, hasLength(1));
    });

    test('обычный base64 с = и несжатый JSON читаются', () {
      final plain = base64.encode(utf8.encode(json));
      expect((parseRulesLink('$kRulesLinkPrefix$plain') as RulesLinkInline).json,
          json);
      final zlib = base64.encode(ZLibCodec().encode(utf8.encode(json)));
      expect((parseRulesLink('$kRulesLinkPrefix$zlib') as RulesLinkInline).json,
          json);
    });

    test('перенос строки внутри данных не мешает', () {
      final link = encodeRulesLink(json);
      final broken =
          '${link.substring(0, 30)}\n${link.substring(30)}';
      expect((parseRulesLink(broken) as RulesLinkInline).json, json);
    });

    test('битые данные — понятная ошибка', () {
      for (final bad in [
        kRulesLinkPrefix,
        '${kRulesLinkPrefix}AAAA',
        '$kRulesLinkPrefix!!!',
        '${kRulesLinkPrefix}a',
      ]) {
        expect(
            () => parseRulesLink(bad),
            throwsA(isA<RulesLinkException>()
                .having((e) => e.message, 'message', kRulesLinkDamaged)),
            reason: bad);
      }
    });

    test('распакованные данные больше 5 МБ — отказ, а не трата памяти', () {
      final bomb = ZLibCodec(raw: true, level: 9)
          .encode(List<int>.filled(kRulesLinkMaxDownloadBytes + 1024, 0x20));
      final link = '$kRulesLinkPrefix${base64Url.encode(bomb)}';
      expect(link.length, lessThan(kRulesLinkMaxLength * 4));
      expect(
          () => parseRulesLink(link),
          throwsA(isA<RulesLinkException>()
              .having((e) => e.message, 'message', kRulesLinkTooLarge)));
    });

    test('читается ссылка любой длины: предел — только при создании', () {
      final long = jsonEncode({
        'app': 'lxbox',
        'kind': 'rules',
        'format': 2,
        'rules': [
          for (var i = 0; i < 1500; i++)
            {'name': 'r$i', 'v': ((i * 2654435761) & 0xffffffff).toRadixString(36)}
        ],
      });
      final link = encodeRulesLink(long);
      expect(link.length, greaterThan(kRulesLinkMaxLength));
      expect((parseRulesLink(link) as RulesLinkInline).json, long);
    });

    test('ссылка с одним правилом заметно короче предела', () {
      final rule = jsonEncode({
        'app': 'lxbox',
        'kind': 'rules',
        'format': 2,
        'source_app_version': '2.27.0+123',
        'rules': [
          {
            'id': '0f8fad5b-d9cb-469f-a165-70867728950e',
            'name': 'Block ads',
            'enabled': true,
            'kind': 'srs',
            'url':
                'https://raw.githubusercontent.com/example/lists/main/ads.srs',
            'outbound': 'block',
          }
        ],
      });
      expect(encodeRulesLink(rule).length, lessThan(kRulesLinkMaxLength ~/ 4));
    });
  });

  group('адресная форма', () {
    test('lxbox://rules:https://… и голый https', () {
      final a = parseRulesLink('${kRulesLinkPrefix}https://example.com/r.json');
      expect((a as RulesLinkAddress).uri.toString(), 'https://example.com/r.json');
      final b = parseRulesLink(' https://example.com/r.json ');
      expect((b as RulesLinkAddress).uri.host, 'example.com');
      final c = parseRulesLink(
          '${kRulesLinkPrefix}https%3A%2F%2Fexample.com%2Fr.json');
      expect((c as RulesLinkAddress).uri.path, '/r.json');
    });

    test('битые проценты в адресе — отказ, а не падение', () {
      expect(
          () => parseRulesLink('${kRulesLinkPrefix}https%3A%2F%2Fx.y%ZZ'),
          throwsA(isA<RulesLinkException>()
              .having((e) => e.message, 'message', kRulesLinkDamaged)));
    });

    test('http отвергается', () {
      expect(
          () => parseRulesLink('${kRulesLinkPrefix}http://example.com/r.json'),
          throwsA(isA<RulesLinkException>()
              .having((e) => e.message, 'message', kRulesLinkHttpsOnly)));
    });

    test('другие действия lxbox:// не исполняются', () {
      expect(
          () => parseRulesLink('lxbox://route:routing'),
          throwsA(isA<RulesLinkException>()
              .having((e) => e.message, 'message', kRulesLinkNotSupported)));
    });

    test('схема и действие — без учёта регистра', () {
      final link = encodeRulesLink(json)
          .replaceFirst(kRulesLinkPrefix, 'LXBOX://Rules:');
      expect((parseRulesLink(link) as RulesLinkInline).json, json);
      expect(isRulesLink('LxBox://RULES:x'), isTrue);
    });

    test('looksLikeRulesLink', () {
      expect(looksLikeRulesLink('lxbox://rules:abc'), isTrue);
      expect(looksLikeRulesLink('HTTPS://x.y/z'), isTrue);
      expect(looksLikeRulesLink('vless://x'), isFalse);
    });
  });

  group('скачивание', () {
    test('текст файла и ход загрузки', () async {
      final progress = <int>[];
      final dl = RulesDownload(Uri.parse('https://example.com/r.json'),
          client: MockClient(
              (_) async => http.Response.bytes(utf8.encode(json), 200)),
          onProgress: (r, _) => progress.add(r));
      expect(await dl.start(), json);
      expect(progress, isNotEmpty);
    });

    test('HTTP-ошибка — исключение с кодом', () async {
      final dl = RulesDownload(Uri.parse('https://example.com/r.json'),
          client: MockClient((_) async => http.Response('no', 404)));
      expect(
          dl.start(),
          throwsA(isA<RulesLinkException>()
              .having((e) => e.message, 'message', 'HTTP 404')));
    });

    test('слишком большой файл', () async {
      final big = 'x' * (kRulesLinkMaxDownloadBytes + 1);
      final dl = RulesDownload(Uri.parse('https://example.com/r.json'),
          client: MockClient((_) async => http.Response(big, 200)));
      expect(
          dl.start(),
          throwsA(isA<RulesLinkException>()
              .having((e) => e.message, 'message', kRulesLinkTooLarge)));
    });

    test('переадресация на http — отказ, на https — идёт следом', () async {
      final toHttp = RulesDownload(Uri.parse('https://example.com/r.json'),
          client: MockClient((req) async => http.Response('', 302,
              headers: {'location': 'http://example.com/r.json'})));
      expect(
          toHttp.start(),
          throwsA(isA<RulesLinkException>()
              .having((e) => e.message, 'message', kRulesLinkHttpsOnly)));
      final toHttps = RulesDownload(Uri.parse('https://example.com/r.json'),
          client: MockClient((req) async => req.url.path == '/r.json'
              ? http.Response('', 301, headers: {'location': '/v2/r.json'})
              : http.Response.bytes(utf8.encode(json), 200)));
      expect(await toHttps.start(), json);
    });

    test('отмена — null', () async {
      final dl = RulesDownload(Uri.parse('https://example.com/r.json'),
          client: MockClient((_) async {
        await Future<void>.delayed(const Duration(seconds: 5));
        return http.Response(json, 200);
      }));
      final f = dl.start();
      dl.cancel();
      expect(await f, isNull);
    });
  });
}
