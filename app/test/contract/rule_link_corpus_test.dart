import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/services/rule_links.dart';
import 'package:lxbox/services/rule_transfer.dart';

import '../contract_paths.dart';

/// Контракт 1.1.242, BACKUP.md §12 — корпус `corpus/rule_link/`: каждая
/// `.link` читается в `rules_file.expected.json` (как JSON), `{"url": …}` —
/// адрес файла, `{"error_contains": …}` — отказ с этой подстрокой.
/// `<case>.import.json` — сколько записей переносится в получателя без
/// своих правил и DNS, с целями `direct-out` и `reject`.
/// Данные корпуса сжаты третьей реализацией (Python zlib).
void main() {
  final dir = Directory('$kVendorRoot/corpus/rule_link');
  final skip = corpusTestSkip('rule_link', subpath: 'corpus/rule_link');

  List<File> links() => dir.existsSync()
      ? (dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.link'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path)))
      : const [];

  String linkText(File f) => f
      .readAsLinesSync()
      .where((l) => !l.startsWith('#') && l.trim().isNotEmpty)
      .join('\n');

  Map<String, dynamic> expectation(File link) {
    final own = File(link.path.replaceAll(RegExp(r'\.link$'), '.expected.json'));
    final f = own.existsSync()
        ? own
        : File('${dir.path}/rules_file.expected.json');
    return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  }

  /// Чтение так, как его делает приложение: ссылка → данные → файл правил.
  Object read(String text) {
    final p = parseRulesLink(text);
    return switch (p) {
      RulesLinkAddress(:final uri) => uri,
      RulesLinkInline(:final json) => () {
          parseRulesImport(json); // нормы обёртки (§12)
          return jsonDecode(json) as Object;
        }(),
    };
  }

  /// Импорт так, как его делает экран Routing: санация DNS-секций, затем
  /// правил; получатель пуст, Направлений нет.
  Map<String, int> importCounts(String json) {
    final contents = parseRulesImport(json);
    final template = WizardTemplate.fromJson(const {});
    final servers = [
      for (final e in contents.rawDnsServers)
        sanitizeImportedDnsServer(e,
            existingTags: const {},
            templateServerTags: const {},
            format: contents.format),
    ];
    final dnsRules = [
      for (final e in contents.rawDnsRules)
        sanitizeImportedDnsRule(e,
            existingRules: const [],
            template: template,
            format: contents.format),
    ];
    final serverTags = {
      for (final it in servers)
        if (it.item case final s?) s.tag,
    };
    final names = <String>{};
    var rules = 0, warnings = 0, disabled = 0;
    for (final e in contents.rawRules) {
      final it = sanitizeImportedRule(e,
          directionTags: const {},
          dnsServerTags: serverTags,
          template: template,
          existingNames: names,
          format: contents.format);
      if (!it.importable) continue;
      names.add(it.rule!.name);
      rules++;
      warnings += it.warnings.length;
      if (it.warnings.any((w) =>
          w.kind == ImportRuleWarningKind.outboundEmpty ||
          w.kind == ImportRuleWarningKind.outboundMissing)) {
        disabled++;
      }
    }
    return {
      'rules': rules,
      'dns_servers': servers.where((i) => i.importable).length,
      'dns_rules': dnsRules.where((i) => i.importable).length,
      'warnings': warnings,
      'disabled': disabled,
    };
  }

  test('корпус не пуст', () {
    expect(links(), isNotEmpty);
  }, skip: skip);

  for (final f in links()) {
    final name = f.uri.pathSegments.last;
    test(name, () {
      final exp = expectation(f);
      final text = linkText(f);
      if (exp['error_contains'] case final String needle) {
        Object? error;
        try {
          read(text);
        } on RulesLinkException catch (e) {
          error = e.message;
        } on FormatException catch (e) {
          error = e.message;
        }
        expect(error, isNotNull, reason: 'ссылка должна быть отвергнута');
        expect(error.toString().toLowerCase(), contains(needle.toLowerCase()));
      } else if (exp['url'] case final String url) {
        expect(read(text).toString(), url);
      } else {
        expect(read(text), exp);
      }
      final imp =
          File(f.path.replaceAll(RegExp(r'\.link$'), '.import.json'));
      if (imp.existsSync()) {
        final want = (jsonDecode(imp.readAsStringSync()) as Map)
            .cast<String, dynamic>();
        want.putIfAbsent('disabled', () => 0);
        final p = parseRulesLink(text) as RulesLinkInline;
        expect(importCounts(p.json), want);
      }
    }, skip: skip);
  }
}
