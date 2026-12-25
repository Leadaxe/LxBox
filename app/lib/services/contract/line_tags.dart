/// Контракт 1.1.271 — строка из тегов `<имя аргумент>` (`line_tags` поля:
/// `i1`–`i5` AmneziaWG).
///
/// Одна строка, которую ядро не прочтёт, роняет весь конфиг. Запись узла не
/// меняется: тег, незнакомый этому ядру, может знать следующее. Зеркало
/// `nodeflow/line_tags.go` лаунчера; `old_cores` (предел длины на Windows и iOS)
/// здесь не нужен.
library;

import 'body_sanitizer.dart' show coreKnownAtLeast;

typedef _Tag = ({String? arg, Map<String, String> since});

final class LineTags {
  const LineTags._(
      this._tags, this._maxLength, this.invalidCode, this.removedCode);

  final Map<String, _Tag> _tags;
  final int _maxLength;

  /// Код узла: строку не примет ни одно ядро.
  final String invalidCode;

  /// Код отчёта сборки: строка снята под это ядро.
  final String removedCode;

  static LineTags? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final tags = raw['tags'], max = raw['max_length'];
    final invalid = raw['invalid_code'], removed = raw['removed_code'];
    if (tags is! Map || max is! int || invalid is! String || removed is! String) {
      return null;
    }
    return LineTags._({
      for (final e in tags.entries)
        if (e.value case final Map<dynamic, dynamic> t)
          '${e.key}': (
            arg: t['arg'] as String?,
            since: {
              for (final s in ((t['since'] as Map?) ?? const {}).entries)
                '${s.key}': '${s.value}',
            },
          ),
    }, max, invalid, removed);
  }

  /// Первый тег строки [value], который ядро [coreVersion] не примет; `null` —
  /// примет всё. [coreVersion] `null` — судить без ядра: негодно лишь то, чего
  /// не примет ни одно.
  String? badTag(Object? value, {String? coreVersion}) {
    if (value is! String) return null; // не строка — дело типа поля
    // Устройство читает настройки построчно: остаток стал бы другой настройкой.
    if (value.contains('\n')) return r'\n';
    var rest = value;
    while (true) {
      final open = rest.indexOf('<');
      if (open < 0) return null;
      rest = rest.substring(open + 1);
      final close = rest.indexOf('>');
      if (close < 0) return _short('<$rest');
      final inner = rest.substring(0, close);
      if (!_fits(inner.trim().split(_spaces), coreVersion)) {
        return _short('<$inner>');
      }
      rest = rest.substring(close + 1);
    }
  }

  bool _fits(List<String> words, String? core) {
    final tag = _tags[words.first];
    if (tag == null || (core != null && !_known(core, tag.since))) return false;
    final arg = words.length > 1 ? words[1] : '';
    return switch (tag.arg) {
      'none' => arg.isEmpty,
      'hex' => _hex.hasMatch(arg),
      'length' => switch (_int.hasMatch(arg) ? int.tryParse(arg) : null) {
          final int n => n >= 0 && n <= _maxLength,
          null => false,
        },
      _ => true,
    };
  }

  /// Знает ли ядро [version] то, что появилось в версиях [since]: линия ядра
  /// (`1.15`) → первая версия этой линии. Линия новее всех названных знает, не
  /// названная старше и неизвестная версия — нет: ошибиться значит оставить
  /// человека без VPN.
  static bool _known(String version, Map<String, String> since) {
    if (since.isEmpty) return true;
    final line = _line.firstMatch(version.trim())?.group(1);
    if (line == null) return false;
    final first = since[line];
    if (first != null) return coreKnownAtLeast(version, first);
    return since.values.every((v) => coreKnownAtLeast(version, v));
  }

  static String _short(String s) {
    final r = s.runes;
    return r.length > 24 ? '${String.fromCharCodes(r.take(24))}…' : s;
  }

  static final _spaces = RegExp(r'\s+');
  static final _hex = RegExp(r'^(?:0x)?(?:[0-9a-fA-F]{2})+$');
  static final _int = RegExp(r'^[+-]?\d+$');
  static final _line = RegExp(r'^v?(\d+\.\d+)\.');
}
