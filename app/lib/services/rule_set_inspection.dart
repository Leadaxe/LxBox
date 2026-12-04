import 'dart:convert';

import 'package:intl/intl.dart' show NumberFormat;

import '../vpn/box_vpn_client.dart';
import 'l10n/locale_controller.dart';

export '../vpn/box_vpn_client.dart' show RuleSetInspectResult;

/// Задача 792 — вызов ядра для окна просмотра: экран не ходит в мост сам.
Future<RuleSetInspectResult> inspectRuleSetFile(String path) =>
    BoxVpnClient.I.inspectRuleSet(path);

/// Задача 792 — сводка набора правил от ядра (`Libbox.inspectRuleSet`, ядро
/// SPEC 174 §3) и её подача в окне просмотра. Разбора самого набора здесь
/// нет: читает только ядро (решение владельца 03.12.2026).
class RuleSetInspection {
  RuleSetInspection._({
    required this.format,
    required this.version,
    required this.rulesTotal,
    required this.counts,
    required this.compound,
    required this.compoundRules,
    required this.compoundTotal,
    required this.tree,
  });

  /// `binary` (`.srs`) или `source` (исходный JSON) — по содержимому файла.
  final String format;
  final int version;
  final int rulesTotal;

  /// Точные счётчики по видам условий во всём наборе, в порядке ответа.
  final Map<String, int> counts;

  /// Вердикт ядра: `compound` — хоть одно правило требует нескольких условий.
  final bool compound;
  final List<CompoundRule> compoundRules;
  final int compoundTotal;

  /// Набор в форме исходного JSON с обрезанными списками и `<ключ>_total`.
  final Object? tree;

  /// Разбор ответа ядра; кривой ответ — [FormatException].
  factory RuleSetInspection.parse(String json) {
    final m = jsonDecode(json);
    if (m is! Map<String, dynamic>) {
      throw const FormatException('not an object');
    }
    int asInt(Object? v) => v is num ? v.toInt() : 0;
    final counts = <String, int>{};
    final c = m['counts'];
    if (c is Map) {
      for (final e in c.entries) {
        counts['${e.key}'] = asInt(e.value);
      }
    }
    final rules = <CompoundRule>[];
    final cr = m['compound_rules'];
    if (cr is List) {
      for (final r in cr) {
        if (r is! Map) continue;
        final g = r['groups'];
        rules.add(CompoundRule(
          rule: asInt(r['rule']),
          reason: '${r['reason'] ?? ''}',
          groups: g is List ? [for (final x in g) '$x'] : const [],
        ));
      }
    }
    return RuleSetInspection._(
      format: '${m['format'] ?? ''}',
      version: asInt(m['version']),
      rulesTotal: asInt(m['rules_total']),
      counts: counts,
      compound: m['verdict'] == 'compound',
      compoundRules: rules,
      compoundTotal: asInt(m['compound_total']),
      tree: m['tree'],
    );
  }

  /// [tree] для поля: у каждого обрезанного списка последний элемент —
  /// `"… N more"` (N = полная длина − оставленные), ключ `<ключ>_total`
  /// убран. Значение-скаляр (список из одного) не трогается.
  String treeText() =>
      const JsonEncoder.withIndent('  ').convert(withMoreMarkers(tree));

  /// Сторона ядра маркер не ставит (SPEC 174 §3): его ставит приложение.
  static Object? withMoreMarkers(Object? node) {
    if (node is List) return [for (final x in node) withMoreMarkers(x)];
    if (node is! Map) return node;
    final out = <String, Object?>{};
    for (final e in node.entries) {
      final key = '${e.key}';
      if (key.endsWith('_total')) {
        final base = key.substring(0, key.length - '_total'.length);
        final list = node[base];
        // `_total` рядом со списком — длина обрезанного списка; иначе это
        // обычное поле, оставить как есть.
        if (list is List) continue;
      }
      var v = withMoreMarkers(e.value);
      final total = node['${key}_total'];
      if (v is List && total is num && total.toInt() > v.length) {
        v = [...v, moreMarker(total.toInt() - v.length)];
      }
      out[key] = v;
    }
    return out;
  }

  /// Данные внутри JSON, не строка словаря: поле показывает набор как есть.
  // Маркер английский — и разряды в нём английские, не по языку интерфейса.
  // l10n-exempt: marker inside the rule-set JSON, not UI text
  static String moreMarker(int n) =>
      '… ${NumberFormat.decimalPattern('en').format(n)} more';

  /// Строка счётчиков: «1 rule · 99 domains · 840 suffixes · 2 domain regex».
  String countsLine() {
    final parts = <String>[
      counted(rulesTotal, getLocalText.plural('%d rules', rulesTotal),
          getLocalText.s('1 rule')),
    ];
    for (final e in counts.entries) {
      parts.add(_countLabel(e.key, e.value));
    }
    return parts.join(' · ');
  }

  /// Число окна с разделителями разрядов по языку интерфейса.
  static String groupDigits(int n) =>
      NumberFormat.decimalPattern(LocaleController.I.effectiveTag).format(n);

  /// Счётчик окна: [plural] — форма словаря; у английского ключа форм нет,
  /// поэтому при 1 берётся [one]. Число — с разделителями разрядов.
  static String counted(int n, String plural, String one) =>
      (n == 1 && LocaleController.I.effectiveTag == 'en' ? one : plural)
          .replaceFirst('$n', groupDigits(n));

  // Ключи словаря — литералами в вызовах `getLocalText`: по ним ui_check
  // находит использование строки.
  static String _countLabel(String kind, int n) => switch (kind) {
        'domain' => counted(n, getLocalText.plural('%d domains', n),
            getLocalText.s('1 domain')),
        'domain_suffix' => counted(n, getLocalText.plural('%d suffixes', n),
            getLocalText.s('1 suffix')),
        'domain_keyword' => counted(n, getLocalText.plural('%d keywords', n),
            getLocalText.s('1 keyword')),
        'domain_regex' => counted(n, getLocalText.plural('%d domain regex', n),
            getLocalText.plural('%d domain regex', n)),
        'ip_cidr' => counted(
            n, getLocalText.plural('%d cidrs', n), getLocalText.s('1 cidr')),
        'port' => counted(
            n, getLocalText.plural('%d ports', n), getLocalText.s('1 port')),
        'package_name' => counted(
            n, getLocalText.plural('%d apps', n), getLocalText.s('1 app')),
        'package_name_regex' => counted(
            n,
            getLocalText.plural('%d package regex', n),
            getLocalText.plural('%d package regex', n)),
        'adguard_domain' => counted(
            n,
            getLocalText.plural('%d AdGuard rules', n),
            getLocalText.s('1 AdGuard rule')),
        // Имя поля набора — слово ядра, не текст UI (как типы сети).
        _ => '$kind: ${groupDigits(n)}',
      };

  /// Вердикт одной строкой.
  String verdictLine() => compound
      ? getLocalText
          .s('Compound — some rules need several conditions at once (AND)')
      : getLocalText.s('Flat list — any entry matches (OR)');

  /// Для составного набора — по строке на правило из ответа и «ещё N».
  List<String> compoundLines() {
    if (!compound) return const [];
    final lines = [
      for (final r in compoundRules)
        getLocalText.s('Rule %d: %s', r.rule + 1, r.describe()),
    ];
    final rest = compoundTotal - compoundRules.length;
    if (rest > 0) {
      lines.add(counted(rest, getLocalText.plural('and %d more rules', rest),
          getLocalText.s('and 1 more rule')));
    }
    return lines;
  }
}

/// Составное правило из ответа ядра (SPEC 174 §4).
class CompoundRule {
  const CompoundRule(
      {required this.rule, required this.reason, required this.groups});

  /// Номер правила верхнего уровня с нуля.
  final int rule;

  /// `groups`, `invert`, `logical_and`, `nested`.
  final String reason;
  final List<String> groups;

  String describe() => switch (reason) {
        'groups' => groups.map(_groupLabel).join(' + '),
        'invert' => getLocalText.s('inverted'),
        'logical_and' => getLocalText.s('logical AND'),
        'nested' => getLocalText.s('compound rule inside logical OR'),
        _ => reason,
      };

  static String _groupLabel(String g) => switch (g) {
        'destination_address' => getLocalText.s('destination address'),
        'source_address' => getLocalText.s('source address'),
        'destination_port' => getLocalText.s('destination port'),
        'source_port' => getLocalText.s('source port'),
        // Своя группа у каждого прочего условия — имя поля ядра.
        _ => g,
      };
}
