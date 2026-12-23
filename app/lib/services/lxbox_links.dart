/// Задача 819 — ссылки `lxbox://<действие>/<данные>`: подписка (`sub`) и
/// сервер (`node`).
///
/// Норма — контракт, BACKUP.md §13; корпус `corpus/lxbox_link/`. Ссылку на
/// правила (`rules`) читает `rule_links.dart`, запись у неё общая —
/// [splitLxboxLink]. Внутренние ссылки ленты подсказок (`nudge_nav.dart`) сюда
/// не относятся и снаружи не открываются.
library;

import 'dart:convert';

const String kLxboxActionSub = 'sub';
const String kLxboxActionNode = 'node';
const String kLxboxActionRules = 'rules';

/// Предел раскодированного текста, как у файла правил.
const int kLxboxLinkMaxTextBytes = 5 * 1024 * 1024;

const String kLxboxLinkDamaged = 'This link is empty or damaged';
const String kLxboxLinkNoAddress = 'This link has no subscription address';
const String kLxboxLinkNodeIsSub =
    'This link has a subscription address instead of a server';
const String kLxboxLinkTooLarge = 'This link is too large';
const String kLxboxLinkNotSupported =
    'This link is not supported by this app version';

/// Отказ прочесть ссылку; [message] — английский текст, перевод у
/// вызывающего.
class LxboxLinkException implements Exception {
  const LxboxLinkException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Прочитанная ссылка.
sealed class LxboxLink {
  const LxboxLink();
}

/// Подписка: адрес без имени и имя для показа (пусто — имени нет).
final class LxboxSubLink extends LxboxLink {
  const LxboxSubLink(this.url, this.name);
  final String url;
  final String name;
}

/// Сервер или несколько: текст для разбора вставки.
final class LxboxNodeLink extends LxboxLink {
  const LxboxNodeLink(this.text);
  final String text;
}

/// Действие (строчными) и данные ссылки, `null` — текст не ссылка `lxbox`.
/// Читаются записи `lxbox://X/…`, `lxbox://X:…` и `lxbox:X:…`.
({String action, String data})? splitLxboxLink(String text) {
  var s = text.trim();
  if (!s.toLowerCase().startsWith('lxbox:')) return null;
  s = s.substring('lxbox:'.length);
  if (s.startsWith('//')) s = s.substring(2);
  final i = s.indexOf(RegExp('[/:]'));
  return i < 0
      ? (action: s.toLowerCase(), data: '')
      : (action: s.substring(0, i).toLowerCase(), data: s.substring(i + 1).trim());
}

/// Ссылка ли это на подписку или сервер.
bool isLxboxServerLink(String text) {
  final action = splitLxboxLink(text)?.action;
  return action == kLxboxActionSub || action == kLxboxActionNode;
}

/// Читает ссылку на подписку или сервер. Бросает [LxboxLinkException].
LxboxLink parseLxboxLink(String text) {
  final link = splitLxboxLink(text);
  if (link == null) throw const LxboxLinkException(kLxboxLinkDamaged);
  if (link.action != kLxboxActionSub && link.action != kLxboxActionNode) {
    throw const LxboxLinkException(kLxboxLinkNotSupported);
  }
  final body = _decode(link.data);
  if (link.action == kLxboxActionNode) {
    if (body.split('\n').any((l) => _http.hasMatch(l.trim()))) {
      throw const LxboxLinkException(kLxboxLinkNodeIsSub);
    }
    return LxboxNodeLink(body);
  }
  final hash = body.indexOf('#');
  var url = (hash < 0 ? body : body.substring(0, hash))
      .replaceAll(RegExp(r'\s+'), '');
  final uri = Uri.tryParse(url);
  if (!_http.hasMatch(url) || uri == null || uri.host.isEmpty) {
    throw const LxboxLinkException(kLxboxLinkNoAddress);
  }
  // Схема — строчными: разбор вставки сравнивает её побуквенно.
  url = uri.scheme.toLowerCase() + url.substring(uri.scheme.length);
  var name = hash < 0
      ? ''
      : body.substring(hash + 1).replaceAll(RegExp(r'[\r\n\t]'), '').trim();
  try {
    name = Uri.decodeComponent(name).trim();
  } catch (_) {
    // Битые проценты: имя остаётся как есть.
  }
  return LxboxSubLink(url, name);
}

final _http = RegExp('^https?://', caseSensitive: false);
final _scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.\-]*://');

/// Данные ссылки → текст (BACKUP.md §13 «Данные»): открытые, процентные,
/// base64url.
String _decode(String raw) {
  var data = raw.trim();
  if (_scheme.hasMatch(data)) return _limited(data);
  final hash = data.indexOf('#');
  final outer = hash < 0 ? '' : data.substring(hash + 1);
  if (hash >= 0) data = data.substring(0, hash);
  String? text;
  if (data.contains('%')) {
    try {
      data = Uri.decodeComponent(data).trim();
    } catch (_) {
      throw const LxboxLinkException(kLxboxLinkDamaged);
    }
    if (_scheme.hasMatch(data)) text = data;
  }
  text ??= _decodeBase64(data);
  if (text.trim().isEmpty) throw const LxboxLinkException(kLxboxLinkDamaged);
  final single = text.trim();
  if (outer.isNotEmpty &&
      !text.contains('#') &&
      !single.contains('\n') &&
      _scheme.hasMatch(single)) {
    text = '$single#$outer';
  }
  return _limited(text);
}

String _decodeBase64(String data) {
  final s = data
      .replaceAll(RegExp(r'\s'), '')
      .replaceAll('+', '-')
      .replaceAll('/', '_')
      .replaceAll(RegExp(r'=+$'), '');
  final pad = (4 - s.length % 4) % 4;
  if (pad == 3) throw const LxboxLinkException(kLxboxLinkDamaged);
  try {
    return utf8.decode(base64Url.decode(s + '=' * pad));
  } on FormatException {
    throw const LxboxLinkException(kLxboxLinkDamaged);
  }
}

String _limited(String text) {
  if (text.length > kLxboxLinkMaxTextBytes ||
      utf8.encode(text).length > kLxboxLinkMaxTextBytes) {
    throw const LxboxLinkException(kLxboxLinkTooLarge);
  }
  return text;
}
