/// Настройки сервера, которые открывают это устройство: удалённый вход,
/// запуск программы, запись в свою папку. Список — поля `own_only` контракта
/// (TASKS_LXBOX §294). О них спрашивают, когда сервер пришёл текстом: вставка,
/// QR, файл, ссылка `lxbox://`, помощник.
library;

import 'dart:convert';

import 'contract/registry.dart';
import 'lxbox_links.dart';
import 'parser/json_comments.dart';

enum OwnAccess { remoteLogin, runsProgram, ownFolder }

const _kinds = {
  'ssh_server': OwnAccess.remoteLogin,
  'csd': OwnAccess.runsProgram,
  'hip': OwnAccess.runsProgram,
  'tncc': OwnAccess.runsProgram,
};

/// Без реестра.
const _kFolders = {'state_directory', 'taildrop_directory'};

int _generation = -1;
Map<String, OwnAccess> _fields = const {};
RegExp _names = RegExp('');

Map<String, OwnAccess> _ownAccessFields() {
  final reg = ContractRegistry.I;
  if (_generation == reg.generation) return _fields;
  _generation = reg.generation;
  _fields = {
    ..._kinds,
    for (final name in {..._kFolders, ...reg.ownOnlyFieldNames})
      name.toLowerCase(): _kinds[name] ?? OwnAccess.ownFolder,
  };
  _names = RegExp('["\'](${_fields.keys.join('|')})["\']\\s*:',
      caseSensitive: false);
  return _fields;
}

/// Какие из этих настроек включает [value] — текст (документ, ссылка, base64)
/// или уже прочитанный JSON. Имена сравниваются без учёта регистра, как в
/// ядре; выключенная настройка (`enabled: false`, пустая) не считается.
Set<OwnAccess> findOwnAccess(Object? value) {
  _ownAccessFields();
  final seen = <OwnAccess>{};
  _walk(value, seen, 0);
  return seen;
}

/// То же по именам в строках [value]: путь `endpoints[0].ssh_server` называет
/// поле, а не держит его ключом.
Set<OwnAccess> ownAccessNamedIn(Object? value) {
  final fields = _ownAccessFields();
  final word = RegExp(
      '(?<![A-Za-z0-9_])(${fields.keys.join('|')})(?![A-Za-z0-9_])',
      caseSensitive: false);
  final out = <OwnAccess>{};
  void walk(Object? v) {
    if (v is Map) return v.values.forEach(walk);
    if (v is Iterable) return v.forEach(walk);
    if (v is! String) return;
    for (final m in word.allMatches(v)) {
      out.add(fields[m[1]!.toLowerCase()]!);
    }
  }

  walk(value);
  return out;
}

const _kMaxDepth = 32;

void _walk(Object? v, Set<OwnAccess> seen, int depth) {
  if (depth > _kMaxDepth || seen.length == OwnAccess.values.length) return;
  switch (v) {
    case Map():
      for (final e in v.entries) {
        final kind = _fields['${e.key}'.toLowerCase().replaceAll('ſ', 's')];
        if (kind != null && !_switchedOff(e.value)) seen.add(kind);
        _walk(e.value, seen, depth + 1);
      }
    case List():
      for (final x in v) {
        _walk(x, seen, depth + 1);
      }
    case String():
      _text(v, seen, depth);
  }
}

bool _switchedOff(Object? v) => switch (v) {
      null || false => true,
      final String s => s.trim().isEmpty,
      final Map m => m.isEmpty || m['enabled'] == false,
      final List l => l.isEmpty,
      _ => false,
    };

final _link = RegExp(r'lxbox:\S+', caseSensitive: false);

void _text(String s, Set<OwnAccess> seen, int depth) {
  if (s.length < 3) return;
  if (s.contains('{') || s.contains('[')) {
    _documents(s, seen, depth);
  } else if (depth < _kMaxDepth) {
    final packed = s
        .replaceAll(RegExp(r'\s'), '')
        .replaceAll('-', '+')
        .replaceAll('_', '/')
        .replaceAll(RegExp(r'=+$'), '');
    if (packed.length % 4 != 1 && !packed.contains(':')) {
      try {
        final raw = utf8.decode(
            base64.decode(packed.padRight((packed.length + 3) ~/ 4 * 4, '=')));
        _walk(raw, seen, depth + 1);
      } on FormatException {
        // Не base64.
      }
    }
  }
  for (final m in _link.allMatches(s)) {
    try {
      if (parseLxboxLink(m[0]!) case LxboxNodeLink(:final text) when text != s) {
        _walk(text, seen, depth + 1);
      }
    } on LxboxLinkException {
      // Не ссылка на сервер.
    }
  }
}

/// Документы внутри текста, где бы они ни начинались. Не прочитался (обрывок,
/// чужая запись) — судят имена ключей.
void _documents(String s, Set<OwnAccess> seen, int depth) {
  final text = jsonSourceText(s);
  try {
    return _walk(jsonDecode(text), seen, depth + 1);
  } on FormatException {
    // Документ стоит среди другого текста.
  }
  var from = 0;
  while (true) {
    final at = text.indexOf(RegExp(r'[{\[]'), from);
    if (at < 0) return;
    final end = _documentEnd(text, at);
    if (end > 0) {
      try {
        _walk(jsonDecode(jsonSourceText(text.substring(at, end))), seen,
            depth + 1);
        from = end;
        continue;
      } on FormatException {
        // Ниже — по именам.
      }
    }
    for (final m in _names.allMatches(text, at)) {
      seen.add(_fields[m[1]!.toLowerCase()]!);
    }
    return;
  }
}

/// Конец объекта или массива, который начинается в [at]; `-1` — не закрыт.
int _documentEnd(String s, int at) {
  var level = 0, quoted = false;
  for (var i = at; i < s.length; i++) {
    final c = s[i];
    if (quoted) {
      if (c == r'\') {
        i++;
      } else if (c == '"') {
        quoted = false;
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == '{' || c == '[') {
      level++;
    } else if ((c == '}' || c == ']') && --level == 0) {
      return i + 1;
    }
  }
  return -1;
}
