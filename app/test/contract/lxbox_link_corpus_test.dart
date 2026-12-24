import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/lxbox_links.dart';

import '../contract_paths.dart';

/// Контракт 1.1.260, BACKUP.md §13 — корпус `corpus/lxbox_link/`: ссылки на
/// подписку и сервер. `{"action", "url", "name"?}`, `{"action", "text"}` или
/// `{"error_contains"}`.
void main() {
  final dir = Directory('$kVendorRoot/corpus/lxbox_link');
  final skip = corpusTestSkip('lxbox_link', subpath: 'corpus/lxbox_link');
  final links = dir.existsSync()
      ? (dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.link'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path)))
      : const <File>[];

  test('корпус на месте', () => expect(links, isNotEmpty), skip: skip);

  for (final f in links) {
    test(f.uri.pathSegments.last, () {
      final link = f
          .readAsLinesSync()
          .where((l) => !l.startsWith('# ') && l.isNotEmpty)
          .join('\n');
      final want = jsonDecode(File(
              f.path.replaceAll(RegExp(r'\.link$'), '.expected.json'))
          .readAsStringSync()) as Map<String, dynamic>;
      if (want['error_contains'] case final String e) {
        expect(
            () => parseLxboxLink(link),
            throwsA(isA<LxboxLinkException>()
                .having((x) => x.message, 'message', contains(e))));
        return;
      }
      switch (parseLxboxLink(link)) {
        case LxboxSubLink(:final url, :final name):
          expect(want['action'], 'sub');
          expect(url, want['url']);
          expect(name, want['name'] ?? '');
        case LxboxNodeLink(:final text):
          expect(want['action'], 'node');
          expect(text, want['text']);
      }
    }, skip: skip);
  }

  test('предел раскодированного текста', () {
    expect(
        () => parseLxboxLink(
            'lxbox://node/vless://${'a' * kLxboxLinkMaxTextBytes}'),
        throwsA(isA<LxboxLinkException>()
            .having((e) => e.message, 'message', kLxboxLinkTooLarge)));
  });
}
