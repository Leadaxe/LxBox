/// ПРОСТРАНСТВО ИСТОЧНИКОВ `directives` (контракт 1.1.251, MAPPER_ENGINE
/// §4c): текст «одна строка — одна директива» с блоками `<имя>…</имя>` в
/// дерево, которое записи секции читают обычными путями `json.<директива>.…`.
///
/// Узел директивы:
///
/// ```
/// set          true — директива в тексте есть
/// args, text   аргументы ПОСЛЕДНЕЙ строки списком и через пробел
/// all, texts   то же по каждой строке, в порядке текста
/// keyed        у директив `keyed`: первый аргумент → второй
/// block        строки блока без изменений; block_text — они же текстом
/// nested       у `nested_blocks`: дерево на каждый блок
/// ```
///
/// **Правила разбора не зашиты здесь.** Комментарии, снимаемую приставку,
/// вложенные блоки и необязательные директивы называет `directive_dialect`
/// секции ([DirectiveDialect]); имён директив в этом файле нет.
library;

import 'section.dart';

/// Итог разбора: дерево либо строка, на которой текст испорчен.
///
/// `optional` — имена, встреченные только с приставкой `optional_prefix`: о
/// незнакомости такой директивы не говорят, автор сам назвал её
/// необязательной.
typedef DirectiveDoc = ({
  Map<String, dynamic> tree,
  Set<String> optional,
  int? brokenLine,
});

/// Разобрать [text] по диалекту [d].
DirectiveDoc parseDirectiveSpace(String text, DirectiveDialect d) {
  var t = text;
  if (t.startsWith('\uFEFF')) t = t.substring(1);
  t = t.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final reader = _Reader(d);
  final broken = reader.read(t.split('\n'), 0);
  return (
    tree: reader.tree,
    optional: {
      for (final n in reader.tree.keys)
        if (!reader.plain.contains(n)) n,
    },
    brokenLine: broken,
  );
}

final class _Reader {
  _Reader(this.d);

  final DirectiveDialect d;
  final Map<String, dynamic> tree = {};

  /// Имена, встреченные без приставки необязательности.
  final Set<String> plain = {};

  /// `null` — прочитано; иначе номер (с единицы) строки, где открыт и не
  /// закрыт блок либо кавычка. [base] — сколько строк текста перед [lines].
  int? read(List<String> lines, int base) {
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || _isComment(line)) continue;

      final tag = _blockTag(line);
      if (tag != null) {
        final end = _blockEnd(lines, i + 1, tag);
        if (end < 0) return base + i + 1;
        final inner = lines.sublist(i + 1, end);
        final node = _node(tag);
        plain.add(tag);
        if (d.nestedBlocks.contains(tag)) {
          final sub = _Reader(d);
          final broken = sub.read(inner, base + i + 1);
          if (broken != null) return broken;
          (node['nested'] ??= <dynamic>[]).add(sub.tree);
        } else {
          node['block'] = <dynamic>[...inner];
          node['block_text'] = inner.join('\n');
        }
        i = end;
        continue;
      }

      final words = _words(line);
      if (words == null) return base + i + 1;
      _directive(words);
    }
    return null;
  }

  Map<String, dynamic> _node(String name) => (tree[name] ??=
      <String, dynamic>{'set': true}) as Map<String, dynamic>;

  void _directive(List<String> words) {
    final optional = _hasOptionalPrefix(words);
    if (optional) words = words.sublist(d.optionalPrefix.length);
    if (words.isEmpty) return;
    var name = words.first;
    if (d.stripPrefix.isNotEmpty && name.startsWith(d.stripPrefix)) {
      name = name.substring(d.stripPrefix.length);
    }
    if (name.isEmpty) return;
    if (!optional) plain.add(name);

    final args = words.sublist(1);
    final text = args.join(' ');
    final node = _node(name);
    node['args'] = <dynamic>[...args];
    node['text'] = text;
    (node['all'] ??= <dynamic>[]).add(<dynamic>[...args]);
    (node['texts'] ??= <dynamic>[]).add(text);
    if (d.keyed.contains(name) && args.length > 1) {
      (node['keyed'] ??= <String, dynamic>{})[args[0]] = args[1];
    }
  }

  bool _hasOptionalPrefix(List<String> words) {
    final p = d.optionalPrefix;
    if (p.isEmpty || words.length <= p.length) return false;
    for (var i = 0; i < p.length; i++) {
      if (words[i] != p[i]) return false;
    }
    return true;
  }

  bool _isComment(String rest) => d.commentPrefixes.any(rest.startsWith);

  /// Имя открывающей строки блока `<имя>`; `null` — строка не она.
  static String? _blockTag(String line) {
    if (line.length < 3 || !line.startsWith('<') || !line.endsWith('>')) {
      return null;
    }
    final name = line.substring(1, line.length - 1);
    if (name.startsWith('/') || name.contains(_notInTag)) return null;
    return name;
  }

  static final RegExp _notInTag = RegExp(r'[ \t<>]');

  static int _blockEnd(List<String> lines, int from, String name) {
    final close = '</$name>';
    for (var i = from; i < lines.length; i++) {
      if (lines[i].trim() == close) return i;
    }
    return -1;
  }

  /// Слова строки: пробелы и табы делят, кавычки обоих видов держат слово
  /// целым, `\` вне одинарных кавычек берёт следующий знак буквально,
  /// комментарий начинается только между словами. `null` — кавычка не
  /// закрыта.
  List<String>? _words(String line) {
    final out = <String>[];
    final word = StringBuffer();
    var open = false;
    var quote = '';
    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      if (quote.isNotEmpty && c == quote) {
        quote = '';
      } else if (quote == "'") {
        word.write(c);
      } else if (c == r'\' && i + 1 < line.length) {
        open = true;
        word.write(line[++i]);
      } else if (quote.isNotEmpty) {
        word.write(c);
      } else if (c == '"' || c == "'") {
        quote = c;
        open = true;
      } else if (c == ' ' || c == '\t') {
        if (!open) continue;
        out.add(word.toString());
        word.clear();
        open = false;
      } else if (!open && _isComment(line.substring(i))) {
        return out;
      } else {
        open = true;
        word.write(c);
      }
    }
    if (quote.isNotEmpty) return null;
    if (open) out.add(word.toString());
    return out;
  }
}
