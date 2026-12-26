/// Контракт 1.1.254 — новая форма узла (`body.successor` протокола): другой
/// тип и другая секция конфига для ядра не младше порога.
///
/// Запись пользователя остаётся старой, форму меняет только сборка: ядро с
/// `v1.15.0-lx.1-rc.9` не знает типа `masque` и отвергло бы конфиг целиком.
/// Правила перевода — данные реестра; здесь их чтение, перевод одного тела
/// ([promoteBody]) и отказ узлу, который таблицей не выразить
/// ([successorRefusal]). Перевод собранного конфига —
/// `builder/node_successor.dart`. Зеркало `nodeflow/successor.go` лаунчера.
library;

import 'dart:convert';
import 'dart:io' show InternetAddress, InternetAddressType;

import '../core_duration.dart';
import 'body_sanitizer.dart' show coreKnownAtLeast;
import 'node_core_gate.dart' show CoreRefusal;
import 'registry.dart';

/// Таблица перевода протокола в новую форму.
final class Successor {
  const Successor({
    required this.type,
    required this.kind,
    required this.minCore,
    required this.fields,
    this.onUnsupported,
    this.set = const {},
    this.require = const [],
  });

  final String type;

  /// Секция новой формы: `endpoint`.
  final String kind;

  /// Первая версия ядра, которой пишется новая форма.
  final String minCore;

  /// Что делать с узлом, который таблицей не выразить.
  final CoreUnsupported? onUnsupported;

  /// Путь старого поля → правило.
  final Map<String, SuccessorRule> fields;

  /// Поля, которые новая форма получает всегда: путь → значение.
  final Map<String, dynamic> set;

  /// Пути, без которых ядро новую форму не примет.
  final List<String> require;

  /// [dialer] — поля общей суб-схемы: ключ `__dialer` таблицы значит «все они
  /// переносятся как есть».
  static Successor? tryParse(Object? raw, {required List<String> dialer}) {
    if (raw is! Map) return null;
    final type = raw['type'], kind = raw['kind'], minCore = raw['min_core'];
    final fields = raw['fields'];
    if (type is! String ||
        kind is! String ||
        minCore is! String ||
        fields is! Map) {
      return null;
    }
    final own = <String, SuccessorRule>{
      for (final e in fields.entries)
        if (e.key != '__dialer' && e.value is Map)
          e.key as String: SuccessorRule((e.value as Map).cast()),
    };
    return Successor(
      type: type,
      kind: kind,
      minCore: minCore,
      onUnsupported: CoreUnsupported.tryParse(raw['on_unsupported']),
      set: (raw['set'] as Map?)?.cast() ?? const {},
      require: [for (final e in (raw['require'] as List?) ?? const []) '$e'],
      fields: {
        if (fields.containsKey('__dialer'))
          for (final k in dialer) k: const SuccessorRule({}),
        ...own,
      },
    );
  }

  /// Поле, чей срок новая форма берёт из конфига, и путь в нём
  /// (`idle_timeout` → `lx.masque.idle_timeout`); `null` — такого нет.
  ({String field, String path})? get configRule {
    for (final e in fields.entries) {
      final path = e.value.config;
      if (path != null) return (field: e.key, path: path);
    }
    return null;
  }

  bool _hasNested(String path) =>
      fields.keys.any((p) => p.startsWith('$path.'));
}

/// Правило одного поля. Без атрибутов — поле переносится как есть.
extension type const SuccessorRule(Map<String, dynamic> raw) {
  /// Новое имя поля.
  String? get to => raw['to'] as String?;

  /// Поле не пишется, узел остаётся; вместе с [values] или [positive] — только
  /// при значении, которое им не по силам.
  bool get drop => raw['drop'] == true;

  /// Код предупреждения о заданном поле, которое не пишется.
  String? get code => raw['code'] as String?;

  /// Прежнее имя поля: заданное основное сильнее, иначе значение судится
  /// правилом основного.
  String? get aliasOf => raw['alias_of'] as String?;

  /// Значение берётся из конфига, а не из узла.
  String? get config => raw['config'] as String?;

  /// Поле-срок: ноль — «не задано», меньше нуля новой форме не выразить.
  bool get positive => raw['positive'] == true;

  /// Список, в который поле дописывается адресом семейства [family].
  String? get appendTo => raw['append_to'] as String?;
  int? get family => raw['family'] as int?;

  /// Значение поля → что пишет новая форма (путь → значение).
  Map<String, dynamic>? get values => (raw['values'] as Map?)?.cast();

  /// Адрес `https://` → пути authority и пути запроса.
  Map<String, dynamic>? get uri => (raw['uri'] as Map?)?.cast();

  /// Правило действует, пока соседнее поле не равно значению; иначе — `action`:
  /// `drop` (поле не пишется), `keep` (под тем же именем), `refuse` (узел
  /// снимается).
  Map<String, dynamic>? get unless => (raw['unless'] as Map?)?.cast();
}

/// Почему узел схемы [scheme] с телом [body] не попадёт в конфиг ядра версии
/// [coreVersion]: оно знает только новую форму, а таблицей узел не выразить.
/// `null` — попадёт. Версия неизвестна — старая форма, отказа нет.
CoreRefusal? successorRefusal(
  String scheme,
  Map<String, dynamic> body,
  String coreVersion,
) {
  final s = ContractRegistry.I.schemaFor(scheme)?.successor;
  final gate = s?.onUnsupported;
  if (s == null ||
      gate == null ||
      !gate.dropsNode ||
      !coreKnownAtLeast(coreVersion, s.minCore)) {
    return null;
  }
  final reason = promoteBody(s, body).reason;
  if (reason == null) return null;
  return CoreRefusal(
    code: gate.code,
    reason: 'sing-box core ${coreVersion.trim()}: $reason',
  );
}

/// Поле, без которого узел переведён: путь старого тела и код реестра.
typedef SuccessorLoss = ({String path, String code});

/// Итог перевода одного тела: новое тело с полями, которых в нём нет, или
/// причина (EN), по которой узел таблицей не выразить.
typedef Promoted = ({
  Map<String, dynamic>? body,
  List<SuccessorLoss> lost,
  String? reason,
});

/// Перевод одного тела по таблице. Вход не меняется.
Promoted promoteBody(Successor s, Map<String, dynamic> body) {
  Promoted no(String reason) => (body: null, lost: const [], reason: reason);
  final lost = <SuccessorLoss>[];

  final out = <String, dynamic>{
    'type': s.type,
    if (body.containsKey('tag')) 'tag': body['tag'],
  };
  // Незаданное поле — значение "" таблицы values.
  for (final e in s.fields.entries) {
    final unset = e.value.values?[''];
    if (unset is! Map || lookupPath(body, e.key).found) continue;
    for (final to in unset.entries) {
      _putPath(out, to.key as String, to.value);
    }
  }
  for (final path in _leafPaths(s, body)) {
    var rule = s.fields[path];
    if (rule == null) return no('no counterpart for $path');
    final v = lookupPath(body, path).value;
    final unset = v == false || _valueKey(v).isEmpty;
    final code = rule.code;
    void drop() {
      if (code != null && !unset) lost.add((path: path, code: code));
    }

    var name = path;
    final main = rule.aliasOf;
    if (main != null) {
      final own = lookupPath(body, main).value;
      if (unset || (own != false && _valueKey(own).isNotEmpty)) continue;
      name = main;
      rule = s.fields[main];
      if (rule == null) return no('no counterpart for $path');
    }
    final unless = rule.unless;
    if (unless != null) {
      final other = unless['path'] as String;
      if (_valueKey(lookupPath(body, other).value) == unless['value']) {
        final action = unless['action'];
        if (action == 'drop') {
          drop();
          continue;
        }
        if (unset) continue;
        if (action != 'keep') {
          return no('no counterpart for $path with $other ${unless['value']}');
        }
        rule = const SuccessorRule({});
      }
    }
    if (rule.config != null) continue;

    final uri = rule.uri;
    if (uri != null) {
      final text = v is String ? v.trim() : '';
      if (text.isEmpty || _trimSlash(text) == uri['default']) continue;
      final parts = _splitUri(text);
      if (parts == null ||
          !_putPath(out, uri['authority'] as String, parts.authority) ||
          !_putPath(out, uri['path'] as String, parts.path)) {
        return no('no counterpart for this value of $path');
      }
      continue;
    }

    final values = rule.values;
    if (values != null) {
      final set = values[_valueKey(v)];
      if (set is! Map && rule.drop) {
        drop();
        continue;
      }
      if (set is! Map) return no('no counterpart for this value of $path');
      for (final to in set.entries) {
        if (!_putPath(out, to.key as String, to.value)) {
          return no('$path conflicts with another field');
        }
      }
      continue;
    }

    final list = rule.appendTo;
    if (list != null) {
      final text = v is String ? v.trim() : '';
      if (text.isEmpty) continue;
      final prefix = _prefix(text, rule.family);
      if (prefix == null) return no('$path is not an IPv${rule.family} address');
      (out.putIfAbsent(list, () => <dynamic>[]) as List<dynamic>).add(prefix);
      continue;
    }

    if (rule.drop && !rule.positive) {
      drop();
      continue;
    }
    var value = v;
    if (rule.positive) {
      final ns = v is String ? parseCoreDurationNanos(v.trim()) : null;
      if (ns != null && ns < 0 && rule.drop) {
        drop();
        continue;
      }
      if (ns == null || ns < 0) {
        return no('no counterpart for this value of $path');
      }
      if (ns == 0) continue; // не задано: действует умолчание
    }
    final to = rule.to ?? name;
    // Место уже заняло прежнее имя поля, а здесь пусто.
    if (_valueKey(v).isEmpty && lookupPath(out, to).found) continue;
    // Два имени одного переключателя: включён хотя бы одним.
    final old = lookupPath(out, to).value;
    if (old is bool && value is bool && old != value) {
      _removePath(out, to);
      value = true;
    }
    if (!_putPath(out, to, value)) {
      return no('$path conflicts with another field');
    }
  }
  // Пара могла сложиться только здесь, из плоского и вложенного имени.
  final tls = out['tls'];
  if (tls is Map &&
      bothTlsFragments(tls['fragment'], tls['record_fragment'])) {
    tls.remove('fragment');
  }
  for (final e in s.set.entries) {
    if (!_putPath(out, e.key, e.value)) {
      return no('${e.key} conflicts with another field');
    }
  }
  for (final need in s.require) {
    if (!lookupPath(out, need).found) return no('no $need');
  }
  return (body: out, lost: lost, reason: null);
}

/// Включены оба метода фрагментации: ядро 1.15 берёт только один.
/// `fragment` включён и строкой-методом ядра 1.15 (`"segment"`, `"record"`).
bool bothTlsFragments(Object? fragment, Object? record) =>
    record == true &&
    (fragment == true || (fragment is String && fragment.isNotEmpty));

/// Значение по пути через точку; `found` — ключ есть (в том числе с `null`).
({bool found, Object? value}) lookupPath(Object? root, String path) {
  Object? cur = root;
  for (final key in path.split('.')) {
    if (cur is! Map || !cur.containsKey(key)) {
      return (found: false, value: null);
    }
    cur = cur[key];
  }
  return (found: true, value: cur);
}

/// Заданные поля тела, кроме `tag` и `type`, по алфавиту (причина отказа не
/// зависит от порядка ключей). Объект, у которого есть правила для вложенных
/// полей, раскрывается, прочие судятся целиком.
List<String> _leafPaths(Successor s, Map<String, dynamic> body) {
  final out = <String>[];
  void walk(String prefix, Map<dynamic, dynamic> m) {
    for (final e in m.entries) {
      final path = '$prefix${e.key}';
      if (path == 'tag' || path == 'type') continue;
      final v = e.value;
      if (v is Map && s.fields[path] == null && s._hasNested(path)) {
        walk('$path.', v);
      } else {
        out.add(path);
      }
    }
  }

  walk('', body);
  return out..sort();
}

/// Значение поля ключом таблицы `values`.
String _valueKey(Object? v) => switch (v) {
      null => '',
      final String s => s.trim().toLowerCase(),
      final bool b => '$b',
      final List<dynamic> l => ([for (final e in l) _valueKey(e)]..sort())
          .join(','),
      _ => jsonEncode(v),
    };

String _trimSlash(String s) =>
    s.endsWith('/') ? s.substring(0, s.length - 1) : s;

/// Authority и путь адреса https вместе с запросом; логин и фрагмент новой
/// форме хранить негде.
({String authority, String path})? _splitUri(String text) {
  final u = Uri.tryParse(text);
  if (u == null ||
      u.scheme != 'https' ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty ||
      u.hasFragment) {
    return null;
  }
  // Из текста, а не из `Uri`: тот меняет написание хоста и пути.
  final rest = text.substring('https://'.length);
  final end = rest.indexOf(RegExp('[/?]'));
  if (end < 0) return (authority: rest, path: '/');
  final path = rest.substring(end);
  return (
    authority: rest.substring(0, end),
    path: path.startsWith('?') ? '/$path' : path,
  );
}

/// Адрес с маской: без неё ядро новой формы адрес не принимает.
String? _prefix(String text, int? family) {
  final slash = text.indexOf('/');
  final host = slash < 0 ? text : text.substring(0, slash);
  final max = family == 4 ? 32 : 128;
  final bits = slash < 0 ? max : int.tryParse(text.substring(slash + 1));
  final want =
      family == 4 ? InternetAddressType.IPv4 : InternetAddressType.IPv6;
  if (bits == null ||
      bits < 0 ||
      bits > max ||
      host.contains('%') ||
      InternetAddress.tryParse(host)?.type != want) {
    return null;
  }
  return '$host/$bits';
}

/// Пишет значение; `false` — место занято другим значением.
bool _putPath(Map<String, dynamic> root, String path, Object? v) {
  final keys = path.split('.');
  var m = root;
  for (final k in keys.take(keys.length - 1)) {
    final next = m.putIfAbsent(k, () => <String, dynamic>{});
    if (next is! Map<String, dynamic>) return false;
    m = next;
  }
  final last = keys.last;
  if (m.containsKey(last) && jsonEncode(m[last]) != jsonEncode(v)) return false;
  m[last] = v;
  return true;
}

/// Снимает поле и опустевшие над ним объекты.
void _removePath(Map<String, dynamic> m, String path) {
  final dot = path.indexOf('.');
  if (dot < 0) {
    m.remove(path);
    return;
  }
  final head = path.substring(0, dot);
  final inner = m[head];
  if (inner is! Map<String, dynamic>) return;
  _removePath(inner, path.substring(dot + 1));
  if (inner.isEmpty) m.remove(head);
}
