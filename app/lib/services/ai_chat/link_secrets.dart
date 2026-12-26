import 'dart:convert';

import '../../models/template_vars.dart';
import '../contract/registry.dart';
import '../parser/engine/section.dart' show MapperParam;
import '../parser/engine/section_loader.dart' show MapperSections;
import '../parser/mappers/uri_pipeline.dart';
import '../parser/uri_parsers.dart';

/// Ключ внутри ссылки: где стоит и каков он без кодировки URL.
typedef AiLinkKey = ({int start, int end, String value});

/// Где в ссылке на сервер её ключи. `null` — вырезать их по отдельности
/// нельзя (не разобралась, внутри base64 и хост): прячется вся ссылка.
///
/// Ключ ищется по месту поля, а не поиском строки: короткий пароль поиском не
/// взять, а совпавший с именем или хостом испортил бы ссылку.
List<AiLinkKey>? aiLinkKeys(String link) {
  try {
    return _linkKeys(link);
  } catch (_) {
    return null; // ссылка не по правилам — спрятать целиком
  }
}

/// Ключи узла из ссылки, которую [aiLinkKeys] по местам не разобрал.
Set<String> aiLinkSecrets(String link) {
  try {
    final type = registrySchemeType(link.substring(0, link.indexOf('://')));
    final body = type == null ? null : _bodyOf(link);
    return body == null ? const {} : {..._secretsOf(type!, body)};
  } catch (_) {
    return const {};
  }
}

List<AiLinkKey>? _linkKeys(String link) {
  final sep = link.indexOf('://');
  if (sep < 0) return null;
  final type = registrySchemeType(link.substring(0, sep));
  if (type == null) return null;
  final body = _bodyOf(link);
  if (body == null) return null;

  final from = sep + 3;
  final hash = link.indexOf('#', from);
  final end = hash < 0 ? link.length : hash;
  final q = link.indexOf('?', from);
  final question = q < 0 || q > end ? end : q;
  final secrets = _secretsOf(type, body);
  final keys = <AiLinkKey>[];
  void add(int start, int end) {
    if (end > start) {
      keys.add((
        start: start,
        end: end,
        value: Uri.decodeComponent(link.substring(start, end)),
      ));
    }
  }

  // userinfo
  final at = link.lastIndexOf('@', question - 1);
  if (at >= from) {
    final colon = link.indexOf(':', from);
    if (colon < 0 ||
        colon > at ||
        secrets.contains(Uri.decodeComponent(link.substring(from, at)))) {
      add(from, at);
    } else {
      final name = Uri.decodeComponent(link.substring(from, colon));
      if (name != body['method']) add(from, colon);
      add(colon + 1, at);
    }
  }

  // параметры
  final (secretParams, plainParams) = _paramsOf(type);
  for (var i = question + 1; i < end;) {
    var stop = link.indexOf('&', i);
    if (stop < 0 || stop > end) stop = end;
    final eq = link.indexOf('=', i);
    if (eq >= 0 && eq < stop) {
      final name = Uri.decodeComponent(link.substring(i, eq)).toLowerCase();
      final value = Uri.decodeComponent(link.substring(eq + 1, stop));
      if (secretParams.contains(name) ||
          !plainParams.contains(name) && _nameRe.hasMatch(name) ||
          _innerRe.hasMatch(value) ||
          value.length >= _kLong &&
              // SNI и хост, равные паролю, остаются видны.
              (!aiIsAddress(value) || !plainParams.contains(name)) &&
              secrets.any((s) => _same(s, value))) {
        add(eq + 1, stop);
      }
    }
    i = stop + 1;
  }

  // Каждый ключ узла должен быть найден; остаток — без них и без второй
  // ссылки. Хост виден как есть: у base64-форм его в ссылке нет.
  bool found(String s) => keys.any((k) {
        if (_same(s, k.value)) return true;
        final pair = _unpacked(k.value);
        return pair != null && (pair.startsWith('$s:') || pair.endsWith(':$s'));
      });
  if (!secrets.every(found)) return null;
  final rest = StringBuffer();
  var i = 0;
  for (final k in keys) {
    rest.write('${link.substring(i, k.start)} ');
    i = k.end;
  }
  rest.write(link.substring(i));
  final open = _decoded('$rest');
  if (_schemeRe.allMatches(open).skip(1).any((m) => _isProxy(m[1]!))) {
    return null;
  }
  final server = '${body['server'] ?? _peerHost(body)}'.toLowerCase();
  if (server.isEmpty || !open.toLowerCase().contains(server)) return null;
  for (final k in [...secrets, for (final k in keys) k.value]) {
    if (k.length >= _kLong && !aiIsAddress(k) && open.contains(k)) {
      return null;
    }
  }

  // Обратно ключ встанет в кодировке URL: узел должен выйти тем же.
  final back = StringBuffer();
  i = 0;
  for (final k in keys) {
    back
      ..write(link.substring(i, k.start))
      ..write(Uri.encodeComponent(k.value));
    i = k.end;
  }
  back.write(link.substring(i));
  if ('$back' != link && jsonEncode(_bodyOf('$back')) != jsonEncode(body)) {
    return null;
  }
  return keys;
}

/// Адрес ссылки без имени после `#`: имя узла никуда не ведёт, а написать в
/// нём можно любой адрес.
String aiWithoutNames(String text) => text.replaceAllMapped(
    _namedRe, (m) => _isProxy(m[2]!) ? m[1]! : m[0]!);

final _namedRe = RegExp(r'(([A-Za-z][A-Za-z0-9+.\-]*)://[^\s"<>#]*)#[^"\n]*');

/// Сервер, на который ссылка [link] поведёт на деле; пусто — не разобралась.
String aiLinkHost(String link) {
  try {
    final node = parseUri(link);
    if (node == null || node.server.isEmpty) return '';
    final host = node.server.contains(':') ? '[${node.server}]' : node.server;
    return '$host:${node.port}';
  } catch (_) {
    return '';
  }
}

/// Схема ссылки на сервер, а не веб-адреса.
bool _isProxy(String scheme) =>
    scheme.toLowerCase() == 'vpn' ||
    pipelineSchemes().contains(scheme.toLowerCase());

final _schemeRe = RegExp(r'([A-Za-z][A-Za-z0-9+.\-]*)://');

/// Имя или IP из `хост:порт`.
String aiHostName(String hostPort) {
  final h = hostPort.toLowerCase();
  if (h.startsWith('[')) return h.substring(1).split(']').first;
  return h.indexOf(':') == h.lastIndexOf(':') ? h.split(':').first : h;
}

const _kLong = 8;

final _addressRe = RegExp(
    r'^(?:(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}'
    r'|\d{1,3}(?:\.\d{1,3}){3}|(?:[0-9a-f]{0,4}:){2,}[0-9a-f]{0,4})$',
    caseSensitive: false);

/// Похоже на домен или IP: ключ с таким видом в тексте не ищется.
bool aiIsAddress(String s) => _addressRe.hasMatch(s);

/// Параметр, которого реестр у этой схемы не знает, а имя — ключа.
final _nameRe = RegExp(r'pass|secret|token|private|psk|preshared|^auth|^key$|uuid');

/// Ключ внутри значения параметра: `plugin=…;password=…`, вложенный JSON.
final _innerRe = RegExp(
    r'''(?:pass(?:word|wd)?|secret|token|private_?key|uuid)["']?\s*[=:]''',
    caseSensitive: false);

/// `метод:пароль` или `логин:пароль`, записанные в base64 перед хостом.
String? _unpacked(String s) {
  try {
    final text = utf8.decode(base64.decode(base64.normalize(
        s.replaceAll('-', '+').replaceAll('_', '/'))));
    return text.contains(':') ? text : null;
  } on FormatException {
    return null;
  }
}

/// base64 с разным написанием — один ключ.
bool _same(String a, String b) => a == b || _plain(a) == _plain(b);
String _plain(String s) => s
    .replaceAll('-', '+')
    .replaceAll('_', '/')
    .replaceAll(' ', '+')
    .replaceAll('=', '');

String _decoded(String s) {
  for (var n = 0; n < 3 && s.contains('%'); n++) {
    final next = s.replaceAllMapped(RegExp(r'(?:%[0-9A-Fa-f]{2})+'), (m) {
      final hex = m[0]!.split('%').skip(1);
      return utf8.decode([for (final h in hex) int.parse(h, radix: 16)],
          allowMalformed: true);
    });
    if (next == s) break;
    s = next;
  }
  return s;
}

Map<String, dynamic>? _bodyOf(String link) =>
    parseUri(link)?.emit(TemplateVars.empty).map.cast<String, dynamic>();

String _peerHost(Map<String, dynamic> body) {
  final peers = body['peers'];
  final p = peers is List && peers.isNotEmpty ? peers.first : null;
  return p is Map ? '${p['address'] ?? p['server'] ?? ''}' : '';
}

bool _isSecret(FieldSchema f) =>
    f.secret || f.role == 'credential' || f.role == 'private_key';

Map<String, FieldSchema> _fieldsOf(String type) =>
    ContractRegistry.I.schemaFor(type)?.fields ?? const {};

/// Значения ключей в теле узла.
Set<String> _secretsOf(String type, Map<String, dynamic> body) {
  final out = <String>{};
  void walk(Object? v, Map<String, FieldSchema>? fields) {
    if (v is List) {
      for (final x in v) {
        walk(x, fields);
      }
    } else if (v is Map) {
      for (final e in v.entries) {
        final f = fields?['${e.key}'];
        if (f == null) continue;
        final value = e.value;
        if (_isSecret(f)) {
          for (final x in value is List ? value : [value]) {
            if ('$x'.isNotEmpty) out.add('$x');
          }
          continue;
        }
        Map<String, FieldSchema>? variant;
        final by = f.discriminator, variants = f.variants;
        if (value is Map && by != null && variants != null) {
          variant = variants['${value[by]}']?.fields;
        }
        walk(value, variant ?? f.fields ?? f.items?.fields);
      }
    }
  }

  walk(body, _fieldsOf(type));
  return out;
}

Object? _paramsFor;
final Map<String, (Set<String>, Set<String>)> _params = {};

/// Имена параметров ссылки по реестру: с ключами и остальные.
(Set<String>, Set<String>) _paramsOf(String type) {
  final now = schemeRouteToken();
  if (!identical(now, _paramsFor)) {
    _params.clear();
    _paramsFor = now;
  }
  return _params[type] ??= () {
    final names = <String>{};
    void walk(Map<String, FieldSchema>? fields) {
      for (final e in (fields ?? const <String, FieldSchema>{}).entries) {
        if (_isSecret(e.value)) names.add(e.key);
        walk(e.value.fields);
        walk(e.value.items?.fields);
        e.value.variants?.values.forEach((v) => walk(v.fields));
      }
    }

    walk(_fieldsOf(type));
    final secret = <String>{}, plain = <String>{};
    final params = MapperSections.I.sectionFor('uri', type)?.params.values;
    for (final p in params ?? const <MapperParam>[]) {
      final into = (p.mapsTo ?? '').split('.').last.replaceAll('[]', '');
      final sources = [
        ...p.source,
        for (final s in p.sourceByForm.values) ...s,
      ];
      for (final s in sources) {
        if (!s.startsWith('query.')) continue;
        (names.contains(into) ? secret : plain)
            .add(s.substring('query.'.length).toLowerCase());
      }
    }
    return (secret, plain.difference(secret));
  }();
}
