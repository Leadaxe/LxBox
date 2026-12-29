import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../app_log.dart';
import '../contract/registry.dart';
import '../parser/mappers/uri_pipeline.dart' show pipelineSchemes;
import '../url_mask.dart' show publicLinkKeys;
import 'link_secrets.dart';

/// Откуда взят ключ — для строки «uses key: …» на карточке изменений.
/// [link] — ссылка, которую человек велел вырезать из сообщения: метка у неё
/// своя, `URL1`.
/// [wifi] — имя или адрес сети Wi-Fi: не ключ, но с телефона не уходит.
enum AiSecretOrigin {
  named,
  warp,
  debugApi,
  localProxy,
  message,
  other,
  link,
  wifi,
}

final class AiSecret {
  const AiSecret(this.number, this.value, this.origin, this.ownerName,
      [this.home = const {}, this.keyNo = 0, this.created = false]);
  final int number;
  final String value;
  final AiSecretOrigin origin;

  /// Имя сервера или подписки; пусто, если ключ не из них.
  final String ownerName;

  /// Адреса ссылки, в которой ключ прислал человек.
  final Set<String> home;

  /// Который ключ подписки [ownerName]: на один ключ бывает много серверов, и
  /// имя одного из них сбивает. 0 — ключ не из её серверов.
  final int keyNo;

  /// Ключ создало приложение по просьбе помощника (`/diagnostics/keys`): нигде
  /// больше его нет, поэтому человек видит его целиком, а сервер — метку.
  final bool created;
}

/// Кусок текста, на месте которого встанет метка.
typedef _Span = ({int start, int end, String value, Set<String> home});

/// Все адреса в тексте: имена, IPv4, IPv6.
Set<String> aiAddressesIn(String text) =>
    {for (final m in _addressRe.allMatches(text)) m[0]!.toLowerCase()};

final _addressRe = RegExp(
    r'(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}(?![a-z0-9-])'
    r'|\d{1,3}(?:\.\d{1,3}){3}'
    r'|(?:[0-9a-f]{0,4}:){2,}[0-9a-f]{0,4}',
    caseSensitive: false);

/// Ключ, который вызов получит при выполнении. [host] — адрес, на который он
/// уйдёт, если значение стоит в ссылке.
typedef AiSecretUse = ({AiSecret secret, String host});

/// Вызов назвал метку, которой в этом разговоре не было.
final class AiUnknownLabel implements Exception {
  const AiUnknownLabel(this.label);
  final String label;
  @override
  String toString() => 'unknown secret label: $label';
}

/// Имена полей с ключами вне тел узлов: хранилище приложения и его API.
const Set<String> _kStorageSecretKeys = {
  'priv_key',
  'priv_key_der',
  'private_key_der',
  'token',
  'license',
  'client_id',
  'account_id',
  'device_id',
  'hwid',
  'x-hwid',
  'debug_token',
  'proxy_pass',
  'proxy_password',
  'proxy_in_password',
  'clash_secret',
};

/// Поля с именем и адресом сети Wi-Fi: правила, конфиг ядра, история, снимок.
const Set<String> _kWifiKeys = {
  'wifi',
  'ssid',
  'bssid',
  'wifi_ssid',
  'wifi_bssid',
  'wifi_ssids',
  'wifi_bssids',
};

/// Имена, которые реестр называет ключом только внутри тела узла: в других
/// местах то же слово значит другое (`key` переменной, `user` правила).
const Set<String> _kNodeOnlyKeys = {'key', 'user', 'auth', 'obfs'};

/// Ключ короче не ищется в свободном тексте: пострадали бы порты и даты.
const int _kMinPlainLength = 8;

/// Таблица меток одного разговора. Хранится на телефоне вместе с разговором
/// ([toJson], папка `no_backup`): всё, что уходит с
/// телефона, проходит через [mask]/[maskText], обратно значения ставят
/// [restoreApi]/[restoreBody] — только в одобренной человеком пачке.
class AiSecretLabels {
  AiSecretLabels({Random? random, String? delimiter})
      : delimiter = delimiter ?? _randomDelimiter(random ?? Random.secure()) {
    _names = {..._kStorageSecretKeys, ..._kWifiKeys, ..._registryNames()};
    _index(this.delimiter, () => _register(this.delimiter));
  }

  /// Таблица сохранённого разговора: номера меток прежние.
  /// Ключа своей модели в файле нет, только его место: [ownKey] — из хранилища
  /// модели, а удалённый не вернётся ([_forgotten]).
  factory AiSecretLabels.fromJson(Map<String, dynamic> j, {String? ownKey}) {
    final l = AiSecretLabels(delimiter: j['delimiter'] as String);
    if (j['open'] case final List open) l._open.addAll(open.cast<String>());
    for (final s in (j['secrets'] as List).cast<List>()) {
      final value = s[0];
      // Прежние сборки ключ писали; удалённый узнаётся по виду.
      final own = value == null ? s.length > 1 : value == ownKey;
      if (own && ownKey != null && ownKey.isNotEmpty) {
        l.hadOwnKey |= value != null;
        l._ownKeys.add(ownKey);
        l._register(ownKey);
        continue;
      }
      if (value == null || own || _googleKeyRe.hasMatch('$value')) {
        l.hadOwnKey |= value != null;
        l._all.add(_forgotten(l._all.length + 1));
        continue;
      }
      l._register(s[0] as String,
          AiSecretOrigin.values.byName(s[1] as String), s[2] as String,
          s.length > 3 ? {...(s[3] as List).cast<String>()} : const {},
          s.length > 4 ? s[4] as int : 0);
      if (s.length > 5 && s[5] == true) l.addCreated(s[0] as String);
    }
    return l;
  }

  static final _googleKeyRe = RegExp(r'^(?:AIza[\w-]{30,}|AQ\.[\w.-]{30,})$');

  /// Место ключа, которого больше нет: номера остальных меток прежние.
  static AiSecret _forgotten(int number) =>
      AiSecret(number, '', AiSecretOrigin.other, '');

  /// Ключи своей модели, нынешний и прежние: значения живут только в памяти.
  final Set<String> _ownKeys = {};

  /// В прочитанном файле лежал ключ: файл пора переписать.
  bool hadOwnKey = false;

  /// Ключ своей модели: прячется, как любой секрет, но на диск не пишется.
  void hideOwnKey(String key) {
    if (key.isEmpty) return;
    collect({'token': key});
    _ownKeys.add(key);
  }

  /// Текст для диска: ключ, который человек вставил в сообщение, — звёздочками.
  String withoutOwnKeys(String text) {
    var out = text;
    for (final k in _ownKeys) {
      if (k.length >= _kMinPlainLength) out = out.replaceAll(k, '***');
    }
    return out;
  }

  /// [ownKey] — нынешний ключ своей модели: по нему место узнают при чтении.
  Map<String, Object?> toJson({String? ownKey}) => {
        'delimiter': delimiter,
        // Ссылка с ключом своей модели — как и сам ключ, не на диск.
        if (_open.isNotEmpty)
          'open': [
            for (final l in _open)
              if (!_ownKeys.any(l.contains)) l,
          ],
        'secrets': [
          for (final s in _all)
            if (s.value.isEmpty || _ownKeys.contains(s.value))
              [null, if (s.value.isNotEmpty && s.value == ownKey) 'own']
            else
              [
                s.value,
                s.origin.name,
                s.ownerName,
                if (s.home.isNotEmpty || s.keyNo > 0 || s.created) [...s.home],
                if (s.keyNo > 0 || s.created) s.keyNo,
                // Прошлая сборка этого поля не читает и показывает имя.
                if (s.created) true,
              ],
        ],
      };

  static String _randomDelimiter(Random r) {
    const abc = 'abcdefghijkmnpqrstuvwxyz23456789';
    return '⟦${[for (var i = 0; i < 8; i++) abc[r.nextInt(abc.length)]].join()}⟧';
  }

  final String delimiter;
  late final Set<String> _names;
  final Map<String, AiSecret> _byValue = {};
  final List<AiSecret> _all = [];

  /// Первые символы искомой строки → сами строки, длинные раньше.
  final Map<String, List<(String, AiSecret Function())>> _needles = {};
  final Set<String> _indexed = {};

  late final RegExp _labelRe = RegExp('${RegExp.escape(delimiter)}'
      '((?:KEY|URL)\\d+)${RegExp.escape(delimiter)}');
  late final String _encodedDelimiter = Uri.encodeComponent(delimiter);
  late final RegExp _encodedLabelRe = RegExp(
      '${RegExp.escape(_encodedDelimiter)}((?:KEY|URL)\\d+)'
      '${RegExp.escape(_encodedDelimiter)}',
      caseSensitive: false);

  String _label(AiSecret s) {
    final url = _links.indexOf(s.number) + 1;
    return '$delimiter${url > 0 ? 'URL$url' : 'KEY${s.number}'}$delimiter';
  }

  /// Вырезанные ссылки по порядку: номера их ключей.
  final List<int> _links = [];

  /// Ссылки, которые человек разрешил отправить.
  final Set<String> _open = {};

  bool _isCut(String link) => _byValue[link]?.origin == AiSecretOrigin.link;

  /// Ссылки слов человека, о которых его надо спросить: в них есть что
  /// скрывать, и приложение их ещё не знает.
  List<String> linksToAsk(String text) => {
        for (final l in _linksIn(text))
          if (_needsAsk(text.substring(l.start, l.end), l.node))
            text.substring(l.start, l.end),
      }.toList();

  bool _needsAsk(String link, bool node) {
    if (_isCut(link) || _open.contains(link)) return false;
    if (!node) {
      // Не [_webKeys]: он запоминает ссылку как известную.
      return !_webSecrets.contains(link) &&
          (_userInfoRe.hasMatch(link) ||
              _hasMore(link) && (publicLinkKeys(link)?.isNotEmpty ?? true));
    }
    final keys = _nodeKeys(link);
    return keys == null
        ? !_known(link)
        : keys.any((k) => !_byValue.containsKey(k.value));
  }

  /// Ответ человека о [links]: отправить как есть или вырезать.
  void decide(Iterable<String> links, {required bool send}) {
    for (final l in links) {
      send ? _open.add(l) : _register(l, AiSecretOrigin.link);
    }
  }

  /// Ссылка, ключи которой по местам не найти, несёт уже известный ключ.
  bool _known(String link) =>
      _byValue.containsKey(link) ||
      aiLinkSecrets(link).any(_byValue.containsKey);

  /// У веб-ссылки есть путь или параметры.
  static bool _hasMore(String link) {
    final u = Uri.tryParse(link);
    return u == null || u.path.length > 1 || u.hasQuery;
  }

  // ─── сбор ───

  /// Запомнить все ключи документа: хранилища приложения или ответа API.
  void collect(Object? json) =>
      _walk(json, null, AiSecretOrigin.other, '', _CollectVisitor(this));

  /// Последний номер ключа у подписки с этим именем.
  final Map<String, int> _keyNos = {};

  /// Ключи сервера подписки [name]: у каждого разного ключа свой номер по
  /// порядку находок, он не меняется до конца разговора. То же ключ в другом
  /// виде ([raw]: пара в base64, ссылка целиком) получает номер самого ключа.
  void collectSubscriptionNode(String name, Object? body, String raw) {
    final found = _GatherVisitor();
    _walk(body, null, AiSecretOrigin.other, '', found);
    var no = 0;
    AiSecret put(String value) {
      final known = _byValue[value];
      if (known != null && known.ownerName.isNotEmpty) return known;
      final n = no > 0 ? no : (_keyNos[name] ?? 0) + 1;
      return _register(value, AiSecretOrigin.named, name, const {}, n);
    }

    var first = 0;
    for (final v in found.values) {
      final s = put(v);
      if (first == 0 && s.ownerName == name) first = s.keyNo;
    }
    if (raw.isEmpty) return;
    found.values.clear();
    _raw(raw, AiSecretOrigin.other, '', found);
    no = first;
    found.values.forEach(put);
  }

  AiSecret _register(String value,
      [AiSecretOrigin origin = AiSecretOrigin.other,
      String owner = '',
      Set<String> home = const {},
      int keyNo = 0]) {
    if (keyNo > (_keyNos[owner] ?? 0)) _keyNos[owner] = keyNo;
    final known = _byValue[value];
    if (known != null) {
      // Ключ, впервые увиденный без хозяина, получает его при первой находке.
      // Имя сети — не ключ правила, в котором оно стоит.
      final named = known.ownerName.isEmpty &&
          owner.isNotEmpty &&
          known.origin != AiSecretOrigin.wifi &&
          origin != AiSecretOrigin.wifi;
      if (!named && known.home.containsAll(home)) return known;
      final next = AiSecret(
          known.number,
          value,
          named && known.origin != AiSecretOrigin.link
              ? AiSecretOrigin.named
              : known.origin,
          named ? owner : known.ownerName,
          {...known.home, ...home},
          named ? keyNo : known.keyNo,
          known.created);
      _byValue[value] = next;
      _all[known.number - 1] = next;
      return next;
    }
    final s = AiSecret(_all.length + 1, value, origin, owner, home, keyNo);
    _all.add(s);
    if (origin == AiSecretOrigin.link) _links.add(s.number);
    _byValue[value] = s;
    if (value.length >= _kMinPlainLength) {
      AiSecret resolve() => _byValue[value]!;
      _index(value, resolve);
      _index(Uri.encodeComponent(value), resolve);
      _index(Uri.encodeQueryComponent(value), resolve);
      _index(
          Uri.encodeComponent(value).replaceAllMapped(
              RegExp('%[0-9A-F]{2}'), (m) => m[0]!.toLowerCase()),
          resolve);
      final escaped = jsonEncode(value);
      _index(escaped.substring(1, escaped.length - 1), resolve);
    }
    return s;
  }

  /// Ключ [value] только что создан: признак остаётся и когда ключ поставят в
  /// сервер, метка — та же.
  void addCreated(String value) {
    final s = _register(value);
    _byValue[value] = _all[s.number - 1] = AiSecret(
        s.number, value, s.origin, s.ownerName, s.home, s.keyNo, true);
  }

  void _index(String needle, AiSecret Function() secret) {
    if (needle.length < _kMinPlainLength || !_indexed.add(needle)) return;
    final list =
        _needles.putIfAbsent(needle.substring(0, _kMinPlainLength), () => []);
    list.add((needle, secret));
    list.sort((a, b) => b.$1.length.compareTo(a.$1.length));
  }

  // ─── исходящее ───

  /// Копия [json] с метками вместо ключей. Новые ключи запоминаются.
  Object? mask(Object? json) {
    collect(json);
    return _walk(json, null, AiSecretOrigin.other, '', _MaskVisitor(this));
  }

  /// Текст с метками. [message] — текст написал человек: веб-ссылка с путём
  /// или параметрами в нём может быть подпиской и тоже прячется, пока он не
  /// ответил иначе ([linksToAsk], [decide]). [open] — разрешил все: видно
  /// всё, кроме известных ключей. [links] — как у человека, для текста,
  /// который написал не он.
  /// Не разобралось — ссылки прячутся целиком ([_whenBroken]).
  String maskText(String text,
      {bool message = false, bool links = false, bool open = false}) {
    if (text.isEmpty) return text;
    final origin = message ? AiSecretOrigin.message : AiSecretOrigin.other;
    try {
      debugBreak?.call(text);
      // Разрешённая без вопроса — разрешена и в журнале.
      if (open) decide(linksToAsk(text), send: true);
      return _render(text, _spans(text, message || links), origin, '');
    } catch (e) {
      return _whenBroken(text, origin, e);
    }
  }

  /// Ошибка в разборе: у теста — нарочно.
  @visibleForTesting
  static void Function(String text)? debugBreak;

  static final _anyLinkRe =
      RegExp(r'\S*(?::|%3A)(?:/|%2F){2}\S*', caseSensitive: false);

  /// Разбор упал: разговор из-за этого не останавливается. Каждая ссылка — одна
  /// метка, известные ключи — тоже; не вышло и так — метка на весь текст.
  String _whenBroken(String text, AiSecretOrigin origin, Object error) {
    AppLog.I.error('[ai-chat] hiding of keys failed (${error.runtimeType}): '
        'the links are hidden whole');
    try {
      final found = _Spans();
      for (final m in _anyLinkRe.allMatches(text)) {
        found.keys.add(
            (start: m.start, end: m.end, value: m[0]!, home: const {}));
      }
      return _render(text, found, origin, '');
    } catch (_) {
      return _label(_register(text, origin));
    }
  }

  String _render(
      String text, _Spans found, AiSecretOrigin origin, String owner) {
    final spans = found.keys
      ..sort((a, b) =>
          a.start != b.start ? a.start - b.start : b.end - a.end);
    final out = StringBuffer();
    var i = 0;
    var kept = 0; // начало ещё не записанного обычного текста
    var next = 0;
    void put(int end, AiSecret secret) {
      out
        ..write(text.substring(kept, i))
        ..write(_label(secret));
      i = kept = end;
    }

    while (i < text.length) {
      while (next < spans.length && spans[next].start < i) {
        next++;
      }
      if (next < spans.length && spans[next].start == i) {
        final s = spans[next];
        if (!_isHidden(s.value)) {
          put(s.end, _register(s.value, origin, owner, s.home));
        } else {
          i = s.end;
        }
        continue;
      }
      final hit = _hitAt(text, i);
      if (hit != null) {
        final secret = hit.$2();
        // Разобранная ссылка: ключи в ней уже найдены по месту. Прежняя метка
        // на всю ссылку и пароль, равный хосту, её не прячут.
        final open = found.open.any((r) => i >= r.$1 && i < r.$2);
        if (!open ||
            !_isLink(secret.value) &&
                !secret.value.contains('\n') &&
                !aiIsAddress(secret.value)) {
          put(i + hit.$1.length, secret);
          continue;
        }
      }
      i++;
    }
    if (kept == 0) return text;
    out.write(text.substring(kept));
    return out.toString();
  }

  (String, AiSecret Function())? _hitAt(String text, int i) {
    if (i + _kMinPlainLength > text.length) return null;
    final list = _needles[text.substring(i, i + _kMinPlainLength)];
    if (list == null) return null;
    for (final n in list) {
      if (text.startsWith(n.$1, i)) return n;
    }
    return null;
  }

  // ─── Wi-Fi ───

  /// Адрес точки доступа; длинные отпечатки и IPv6 — не он.
  static final _macRe = RegExp(
      r'(?<![0-9A-Fa-f]|[0-9A-Fa-f]{2}:)(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}'
      r'(?!:?[0-9A-Fa-f])');

  /// `ssid='Имя'`, `"ssid":"Имя"`, в том числе внутри вложенного JSON.
  static final _ssidQuotedRe = RegExp(
      r'''ssid\\*"?\s*[=:]\s*\\*(["'])(.*?)\\*\1''',
      caseSensitive: false);

  /// Список имён: `"wifi_ssid":["A","B"]`.
  static final _ssidListRe = RegExp(
      r'''ssids?\\*"\s*:\s*\[([^\]]*)\]''',
      caseSensitive: false);
  static final _quotedRe = RegExp(r'\\*"((?:[^"\\]|\\[^"])+)\\*"');

  /// Правило ядра словами: `wifi_ssid=Имя => route`, `wifi_ssid=[A B]`.
  static final _ssidRuleRe = RegExp(
      r'''wifi_ssid=(?!["'\\])(\[[^\]\n]*\]|[^\n]+?)(?=\s*=>|\s+[a-z_]+=|\s*$)''',
      multiLine: true);

  /// Имена и адреса сетей Wi-Fi в тексте: по месту и уже известные.
  List<_Span> _wifiSpans(String text) {
    final out = <_Span>[];
    void add(int start, int end) {
      final value = text.substring(start, end);
      if (!_isRealSecret(value) || value.contains(delimiter)) return;
      _register(value, AiSecretOrigin.wifi);
      out.add((start: start, end: end, value: value, home: const {}));
    }

    for (final m in _macRe.allMatches(text)) {
      add(m.start, m.end);
    }
    if (text.toLowerCase().contains('ssid')) {
      for (final m in _ssidQuotedRe.allMatches(text)) {
        final end = m.end - RegExp(r'\\*.$').firstMatch(m[0]!)![0]!.length;
        add(end - m[2]!.length, end);
      }
      for (final list in _ssidListRe.allMatches(text)) {
        final from = list.end - 1 - list[1]!.length;
        for (final m in _quotedRe.allMatches(list[1]!)) {
          final at = from + m.start + m[0]!.indexOf('"') + 1;
          add(at, at + m[1]!.length);
        }
      }
      for (final m in _ssidRuleRe.allMatches(text)) {
        add(m.end - m[1]!.length, m.end);
      }
    }
    return out;
  }

  /// Журнал уходит как есть, кроме сетей Wi-Fi: их имена и адреса — метками.
  Object? maskWifi(Object? json) => switch (json) {
        final Map m => {
            for (final e in m.entries)
              '${e.key}': _kWifiKeys.contains(e.key) && e.value is String
                  ? _MaskVisitor(this)
                      .secret(e.value as String, AiSecretOrigin.wifi, '')
                  : maskWifi(e.value),
          },
        final List l => [for (final x in l) maskWifi(x)],
        final String s => _maskWifiText(s),
        _ => json,
      };

  String _maskWifiText(String text) {
    final spans = _wifiSpans(text);
    for (final s in _all) {
      if (s.origin != AiSecretOrigin.wifi ||
          s.value.length < _kMinPlainLength) {
        continue;
      }
      for (var i = text.indexOf(s.value); i >= 0;) {
        final end = i + s.value.length;
        spans.add((start: i, end: end, value: s.value, home: const {}));
        i = text.indexOf(s.value, end);
      }
    }
    if (spans.isEmpty) return text;
    spans.sort((a, b) =>
        a.start != b.start ? a.start - b.start : b.end - a.end);
    final out = StringBuffer();
    var kept = 0;
    for (final s in spans) {
      if (s.start < kept) continue;
      out
        ..write(text.substring(kept, s.start))
        ..write(_label(_byValue[s.value]!));
      kept = s.end;
    }
    out.write(text.substring(kept));
    return out.toString();
  }

  static final _urlRe = RegExp(r'''[A-Za-z][A-Za-z0-9+.\-]*://[^\s"'<>`]+''');

  /// Знаки после ссылки в тексте — уже не ссылка.
  static final _urlTailRe = RegExp(r'[.,;:!?)\]}»\\]+$');
  static final _userInfoRe = RegExp(r'^https?://([^/?#\s@]+)@');

  /// Ссылка на сервер может нести кавычку в пароле — до пробела она одна.
  static final _nodeLinkRe = RegExp(r'[^\s"<>]*');
  static final _nodeTailRe = RegExp(r'''[.,;:!?)\]}»\\'`]+$''');
  static final _encodedLinkRe =
      RegExp(r'([A-Za-z][A-Za-z0-9+.\-]*)%3A(?:%2F%2F[^\s"<>&]+|//[^\s"<>]+)',
          caseSensitive: false);
  static final _iniRe =
      RegExp(r'^\s*\[Interface\]', caseSensitive: false, multiLine: true);
  static final _endpointRe = RegExp(r'^\s*Endpoint\s*=\s*(\S+)',
      caseSensitive: false, multiLine: true);
  static final _iniKeyRe = RegExp(
      r'(?:Private[_-]?Key|Pre[_-]?Shared[_-]?Key|Header[_-]?Protection[_-]?Key)'
      r'\s*=\s*(\S+)',
      caseSensitive: false);
  static final _pemRe = RegExp(
      r'-----BEGIN [A-Z0-9 ]*(?:PRIVATE KEY|Static key)[A-Z0-9 ]*-----'
      r'[\s\S]*?-----END [^-]*-----',
      caseSensitive: false);
  static final _jsonPairRe =
      RegExp(r'"([A-Za-z_\-]+)"\s*:\s*"((?:[^"\\]|\\.)+)"');
  static final _base64Re = RegExp(r'^[A-Za-z0-9+/_\-\s]{40,}={0,2}\s*$');

  /// Ссылки текста: где стоят и на сервер ли они ведут (не веб-адрес).
  static Iterable<({int start, int end, bool node})> _linksIn(
      String text) sync* {
    if (!text.contains('://')) return;
    for (final m in _urlRe.allMatches(text)) {
      final scheme = m[0]!.substring(0, m[0]!.indexOf('://')).toLowerCase();
      if (scheme == 'http' || scheme == 'https') {
        final url = m[0]!.replaceFirst(_urlTailRe, '');
        yield (start: m.start, end: m.start + url.length, node: false);
      } else if (_isProxyScheme(scheme)) {
        final link = _nodeLinkRe
            .matchAsPrefix(text, m.start)![0]!
            .replaceFirst(_nodeTailRe, '');
        yield (start: m.start, end: m.start + link.length, node: true);
      }
    }
  }

  /// Адреса подписок: прячутся и в тексте, где о подписке не сказано.
  final Set<String> _webSecrets = {};

  /// Ключи веб-ссылки [url]: пароль перед хостом и, у подписки, всё после
  /// хоста. Подписка на открытом сайте и ссылка в словах человека видны
  /// целиком, кроме ключей в параметрах ([publicLinkKeys]).
  List<_Span> _webKeys(String url, {required bool secret}) {
    final from = url.indexOf('://') + 3;
    final home = aiAddressesIn(url);
    final info = _userInfoRe.firstMatch(url);
    final public = secret ? publicLinkKeys(url) : null;
    var tail = secret && public == null
        ? url.indexOf(RegExp('[/?]'), from)
        : -1;
    if (tail >= 0) tail++;
    if (public != null && public.isNotEmpty) _webSecrets.add(url);
    if (tail > 0 && tail < url.length) {
      _webSecrets.add(url);
      _index(Uri.encodeComponent(url), () => _register(url));
    }
    return [
      if (info != null)
        (start: from, end: from + info[1]!.length, value: info[1]!, home: home),
      if (tail > 0 && tail < url.length)
        (start: tail, end: url.length, value: url.substring(tail), home: home),
      for (final k in public ?? const <({int start, int end})>[])
        (
          start: k.start,
          end: k.end,
          value: url.substring(k.start, k.end),
          home: home,
        ),
    ];
  }

  /// Разобранные ссылки на серверы: тысячи узлов читают не раз.
  final Map<String, List<AiLinkKey>?> _nodeLinks = {};

  List<AiLinkKey>? _nodeKeys(String link) {
    if (_nodeLinks.length > 20000) _nodeLinks.clear();
    return _nodeLinks.putIfAbsent(link, () => aiLinkKeys(link));
  }

  /// Куски текста, на место которых встают метки: ключи внутри ссылок, ключи
  /// INI и JSON, PEM.
  _Spans _spans(String text, bool message) {
    final out = _Spans();
    void add(int start, int end,
            {String? value, Set<String> home = const {}}) =>
        out.keys.add((
          start: start,
          end: end,
          value: value ?? text.substring(start, end),
          home: message ? home : const {},
        ));
    if (_isEncodedLinks(text)) return out..keys.add(_whole(text));
    for (final l in _linksIn(text)) {
      final link = text.substring(l.start, l.end);
      if (_isCut(link)) {
        add(l.start, l.end);
        continue;
      }
      // Человек разрешил: скрываются только известные ключи, и в журнале тоже.
      if (_open.contains(link) && !_webSecrets.contains(link)) {
        if (l.node) {
          final keys = _nodeKeys(link);
          if (keys == null && _known(link)) {
            add(l.start, l.end, home: _homeOf(link));
            continue;
          }
          for (final k in keys ?? const <AiLinkKey>[]) {
            if (!_byValue.containsKey(k.value)) continue;
            add(l.start + k.start, l.start + k.end, value: k.value);
          }
        }
        out.open.add((l.start, l.end));
        continue;
      }
      if (!l.node) {
        final secret =
            _webSecrets.contains(link) || message && _hasMore(link);
        final keys = _webKeys(link, secret: secret);
        if (secret) out.open.add((l.start, l.end));
        for (final k in keys) {
          add(l.start + k.start, l.start + k.end, home: k.home);
        }
        continue;
      }
      final keys = _nodeKeys(link);
      if (keys == null) {
        add(l.start, l.end, home: _homeOf(link));
        continue;
      }
      out.open.add((l.start, l.end));
      final home = message ? _homeOf(link) : const <String>{};
      for (final k in keys) {
        add(l.start + k.start, l.start + k.end, value: k.value, home: home);
      }
    }
    if (text.contains(RegExp('%3A(?:%2F|/)', caseSensitive: false))) {
      for (final m in _encodedLinkRe.allMatches(text)) {
        if (_isProxyScheme(m[1]!.toLowerCase())) add(m.start, m.end);
      }
    }
    if (text.contains('=')) {
      for (final m in _iniKeyRe.allMatches(text)) {
        // `presharedkey=` в ссылке — её параметр, он уже найден.
        if (out.open.any((r) => m.start >= r.$1 && m.start < r.$2)) continue;
        add(m.end - m[1]!.length, m.end);
      }
    }
    if (text.contains('-----BEGIN')) {
      for (final m in _pemRe.allMatches(text)) {
        add(m.start, m.end);
      }
    }
    if (text.contains('":') || text.contains('" :')) {
      for (final m in _jsonPairRe.allMatches(text)) {
        if (!_isSecretName(m[1]!)) continue;
        add(m.end - 1 - m[2]!.length, m.end - 1);
      }
    }
    out.keys.addAll(_wifiSpans(text));
    return out;
  }

  static Set<String> _homeOf(String link) => {
        ...aiAddressesIn(aiWithoutNames(link)),
        aiHostName(aiLinkHost(link)),
      }..remove('');

  /// Значение метки — сама ссылка, а не ключ из неё.
  static bool _isLink(String value) {
    final i = value.indexOf('://');
    if (i <= 0) return false;
    final scheme = value.substring(0, i).toLowerCase();
    return scheme == 'http' || scheme == 'https' || _isProxyScheme(scheme);
  }

  static _Span _whole(String text) =>
      (start: 0, end: text.length, value: text, home: const {});

  /// Ключи значения, которое целиком — ссылка или INI; `null` — вырезать
  /// нельзя, прячется всё.
  _Spans? _parts(String value) {
    final link = value.trim();
    final sep = link.indexOf('://');
    if (sep > 0 && !link.contains('\n')) {
      final scheme = link.substring(0, sep).toLowerCase();
      final at = value.indexOf(link);
      final out = _Spans()..open.add((0, value.length));
      if (scheme == 'http' || scheme == 'https') {
        if (link.contains(RegExp(r'\s'))) return null;
        for (final k in _webKeys(link, secret: true)) {
          out.keys.add((
            start: at + k.start,
            end: at + k.end,
            value: k.value,
            home: const {},
          ));
        }
        return out;
      }
      if (!_isProxyScheme(scheme)) return null;
      final keys = _nodeKeys(link);
      if (keys == null) return null;
      for (final k in keys) {
        out.keys.add((
          start: at + k.start,
          end: at + k.end,
          value: k.value,
          home: const {},
        ));
      }
      return out;
    }
    if (_iniRe.hasMatch(value) && _iniKeyRe.hasMatch(value)) {
      return _spans(value, false)..open.add((0, value.length));
    }
    return null;
  }

  static bool _isProxyScheme(String scheme) =>
      scheme == 'vpn' || pipelineSchemes().contains(scheme);

  /// Тело подписки или ссылка `vmess` без схемы: base64, под которым ссылки.
  static bool _isEncodedLinks(String text) {
    if (text.length < 40 || !_base64Re.hasMatch(text)) return false;
    try {
      final raw = text
          .replaceAll(RegExp(r'\s'), '')
          .replaceAll('-', '+')
          .replaceAll('_', '/');
      final bytes = base64.decode(base64.normalize(raw));
      return utf8.decode(bytes, allowMalformed: true).contains('://');
    } on FormatException {
      return false;
    }
  }

  // ─── входящее ───

  /// Есть ли в вызове метка — в любом написании.
  bool hasLabel(String api, Object? body) {
    final text = '$api${body == null ? '' : jsonEncode(body)}';
    final lower = text.toLowerCase();
    if (text.contains(delimiter) ||
        lower.contains(_encodedDelimiter.toLowerCase())) {
      return true;
    }
    // Код символа вместо самого символа внутри вложенного JSON.
    final core = delimiter.substring(1, delimiter.length - 1);
    return text.contains(core);
  }

  /// [name] — `KEY1` или `URL1`; в адресе вызова буквы бывают и строчными.
  AiSecret _byLabel(String name) {
    var n = int.tryParse(name.substring(3)) ?? 0;
    if (name.substring(0, 3).toUpperCase() == 'URL') {
      n = n < 1 || n > _links.length ? 0 : _links[n - 1];
    }
    if (n < 1 || n > _all.length || _all[n - 1].value.isEmpty) {
      throw AiUnknownLabel(name);
    }
    return _all[n - 1];
  }

  /// Путь вызова с настоящими ключами (в кодировке URL).
  String restoreApi(String api) {
    if (!hasLabel(api, null)) return api;
    // Метка в параметре может стоять внутри ссылки: у ключа тогда своя
    // кодировка, у параметра — своя.
    final safe = api.replaceAllMapped(
        _labelRe, (m) => Uri.encodeComponent(m[0]!));
    final q = safe.indexOf('?');
    String value(Match m) => Uri.encodeComponent(_byLabel(m[1]!).value);
    final path = (q < 0 ? safe : safe.substring(0, q))
        .replaceAllMapped(_encodedLabelRe, value);
    if (q < 0) return path;
    String part(String p) {
      if (!hasLabel(p, null)) return p;
      final eq = p.indexOf('=') + 1;
      try {
        return p.substring(0, eq) +
            Uri.encodeComponent(
                _restoreString(Uri.decodeQueryComponent(p.substring(eq))));
      } on AiUnknownLabel {
        rethrow;
      } catch (_) {
        // `%zz` — ArgumentError, `%FF` — FormatException.
        return p.replaceAllMapped(_encodedLabelRe, value);
      }
    }

    return '$path?${safe.substring(q + 1).split('&').map(part).join('&')}';
  }

  /// Тело вызова с настоящими ключами.
  Object? restoreBody(Object? body) => switch (body) {
        final Map m => {
            for (final e in m.entries)
              _restoreString('${e.key}'): restoreBody(e.value),
          },
        final List l => [for (final x in l) restoreBody(x)],
        final String s => _restoreString(s),
        _ => body,
      };

  String _restoreString(String s) {
    if (!s.contains(_labelRe) && !s.contains(_encodedLabelRe)) return s;
    final t = s.trimLeft();
    if (t.startsWith('{') || t.startsWith('[')) {
      // JSON внутри строки (`raw` узла): ключ ставится с экранированием.
      try {
        return jsonEncode(restoreBody(jsonDecode(s)));
      } on FormatException {
        // Не JSON — обычная замена.
      }
    }
    String put(String text, String Function(String) as) {
      String value(Match m) => as(_byLabel(m[1]!).value);
      return text
          .replaceAllMapped(_labelRe, value)
          .replaceAllMapped(_encodedLabelRe, value);
    }

    // Внутри ссылки на сервер ключ стоит в кодировке URL.
    final out = StringBuffer();
    var i = 0;
    for (final l in _linksIn(s)) {
      if (!l.node || l.start < i) continue;
      out
        ..write(put(s.substring(i, l.start), (v) => v))
        ..write(put(s.substring(l.start, l.end),
            (v) => _isLink(v) ? v : Uri.encodeComponent(v)));
      i = l.end;
    }
    out.write(put(s.substring(i), (v) => v));
    return out.toString();
  }

  /// Какие ключи получит вызов и на какие хосты — для карточки. Один ключ
  /// в ссылках на разные хосты — столько же записей.
  List<AiSecretUse> usesOf(String api, Object? body) {
    final out = <(int, String), AiSecretUse>{};
    void scan(String s) {
      for (final re in [_labelRe, _encodedLabelRe]) {
        for (final m in re.allMatches(s)) {
          final secret = _byLabel(m[1]!);
          final host = _hostAround(s, m, secret);
          // Имя сети в правиле — не ключ; в ссылке оно ушло бы наружу.
          if (secret.origin == AiSecretOrigin.wifi && host.isEmpty) continue;
          out[(secret.number, host)] = (secret: secret, host: host);
        }
      }
    }

    void walk(Object? v) {
      if (v is Map) {
        for (final e in v.entries) {
          scan('${e.key}');
          walk(e.value);
        }
      } else if (v is List) {
        v.forEach(walk);
      } else if (v is String) {
        scan(v);
      }
    }

    scan(api);
    // Ссылка в параметре пути закодирована — хост виден только в значении.
    Uri.tryParse(api)?.queryParametersAll.values.forEach((v) => v.forEach(scan));
    walk(body);
    final withHost = {
      for (final k in out.keys)
        if (k.$2.isNotEmpty) k.$1,
    };
    return [
      for (final e in out.entries)
        if (e.key.$2.isNotEmpty || !withHost.contains(e.key.$1)) e.value,
    ];
  }

  /// Хост ссылки, в которой стоит метка. Чужая ссылка вокруг метки главнее
  /// хоста самого ключа: ключ уйдёт туда. У ссылки на сервер хост — тот,
  /// который прочтёт разбор, а не который виден глазом.
  String _hostAround(String s, Match m, AiSecret secret) {
    for (final l in _linksIn(s)) {
      if (m.start < l.start || m.end > l.end) continue;
      final link = s.substring(l.start, l.end);
      if (l.node) {
        final host = aiLinkHost(_restoreString(link));
        if (host.isNotEmpty) return host;
      }
      final rest = link.substring(link.indexOf('://') + 3);
      final authority = rest.split(RegExp(r'[/\\?#]')).first;
      return authority.substring(authority.lastIndexOf('@') + 1);
    }
    if (_iniRe.hasMatch(s)) {
      // Ключ пира уходит на адрес своего пира, ключ узла — на все.
      final from = s.lastIndexOf(RegExp(r'\[\w+\]'), m.start);
      final peer = from >= 0 && s.startsWith(RegExp(r'\[peer\]', caseSensitive: false), from);
      final next = peer ? s.indexOf(RegExp(r'\[\w+\]'), from + 1) : -1;
      final part = !peer ? s : s.substring(from, next < 0 ? s.length : next);
      return {for (final e in _endpointRe.allMatches(part)) e[1]!}.join(', ');
    }
    if (!_isLink(secret.value)) return '';
    final node = aiLinkHost(secret.value);
    if (node.isNotEmpty) return node;
    // У `vmess://<base64>` на месте хоста сам ключ — его не показываем.
    final host = Uri.tryParse(secret.value)?.host ?? '';
    return host.contains('.') || host.contains(':') ? host : '';
  }

  /// Метка ключа [value]; `null` — в этой таблице его нет.
  String? labelOf(String value) => switch (_byValue[value]) {
        final s? => _label(s),
        null => null,
      };

  /// Созданные ключи, метки которых стоят в [text].
  Set<String> createdIn(String text) => {
        for (final m in _labelRe.allMatches(text))
          if (_all.where((s) => s.created && _label(s) == m[0]).firstOrNull
              case final s?)
            s.value,
      };

  /// Текст с метками → текст для экрана: метка заменена на [name]. Созданный
  /// ключ виден целиком; [created] `false` — и он именем.
  String present(String text, String Function(AiSecret) name,
          {bool created = true}) =>
      text.replaceAllMapped(_labelRe, (m) {
        final AiSecret s;
        try {
          s = _byLabel(m[1]!);
        } on AiUnknownLabel {
          return m[0]!;
        }
        // Вырезанная ссылка — слова самого человека, сеть — его сеть: видны
        // целиком.
        return s.origin == AiSecretOrigin.link ||
                s.origin == AiSecretOrigin.wifi ||
                created && s.created
            ? s.value
            : name(s);
      });

  // ─── обход ───

  static Set<String> _registryNames() {
    final out = <String>{};
    void walk(Map<String, FieldSchema>? fields) {
      if (fields == null) return;
      for (final e in fields.entries) {
        if (_schemaSecret(e.value)) out.add(e.key);
        walk(e.value.fields);
        walk(e.value.items?.fields);
        e.value.variants?.values.forEach((v) => walk(v.fields));
      }
    }

    final reg = ContractRegistry.I;
    for (final p in reg.protocolNames) {
      walk(reg.schemaFor(p)?.fields);
    }
    walk(reg.sharedSchema('tls')?.fields);
    return out..removeAll(_kNodeOnlyKeys);
  }

  static bool _schemaSecret(FieldSchema f) =>
      f.secret || f.role == 'credential' || f.role == 'private_key';

  bool _isSecretName(String key) => _names.contains(key.toLowerCase());

  Object? _walk(
    Object? v,
    Map<String, FieldSchema>? fields,
    AiSecretOrigin origin,
    String owner,
    _Visitor visit,
  ) {
    if (v is List) {
      return [for (final x in v) _walk(x, fields, origin, owner, visit)];
    }
    if (v is String) return visit.text(v);
    if (v is! Map) return v;

    final type = v['type'];
    final own = type is String && ContractRegistry.I.isLoaded
        ? ContractRegistry.I.schemaFor(type)?.fields
        : null;
    final schema = own ?? fields;
    for (final k in const ['name', 'tag', 'label']) {
      final n = v[k];
      if (n is String && n.isNotEmpty &&
          (v['kind'] != null || v['url'] is String || own != null)) {
        owner = n;
        origin = AiSecretOrigin.named;
        break;
      }
    }
    final isSubscription =
        v['kind'] == 'subscription' || v['type'] == 'subscription';
    // `{key: имя, value: значение}` — ответ чтения одной переменной.
    final varIsSecret = v['key'] is String && _isSecretName('${v['key']}');

    final out = <String, Object?>{};
    for (final e in v.entries) {
      final key = '${e.key}';
      final value = e.value;
      final f = schema?[key];
      final from = _originOf(key, origin);
      final secret = (f != null && _schemaSecret(f)) ||
          _isSecretName(key) ||
          (varIsSecret && key == 'value');
      final outKey = visit.text(key);
      if (secret && (value is String || value is num)) {
        out[outKey] = visit.secret(value, from, owner);
      } else if (secret && value is List) {
        out[outKey] = [
          for (final x in value)
            x is String
                ? visit.secret(x, from, owner)
                : _walk(x, f?.items?.fields, from, owner, visit),
        ];
      } else if (value is String &&
          (key == 'raw' || isSubscription && key == 'url')) {
        out[outKey] = _raw(value, from, owner, visit);
      } else {
        final by = f?.discriminator;
        final variants = f?.variants;
        Map<String, FieldSchema>? variant;
        if (value is Map && by != null && variants != null) {
          variant = variants['${value[by]}']?.fields;
        }
        out[outKey] = _walk(value, variant ?? f?.fields ?? f?.items?.fields,
            from, owner, visit);
      }
    }
    return out;
  }

  /// Исходный текст узла или адрес подписки: прячутся ключи, остальное видно.
  /// Что по частям не разобрать (base64), — одна метка на всё значение.
  Object? _raw(
      String value, AiSecretOrigin origin, String owner, _Visitor visit) {
    try {
      debugBreak?.call(value);
      return _rawParts(value, origin, owner, visit);
    } catch (e) {
      AppLog.I.error('[ai-chat] hiding of keys failed (${e.runtimeType}): '
          'the value is hidden whole');
      return visit.secret(value, origin, owner);
    }
  }

  Object? _rawParts(
      String value, AiSecretOrigin origin, String owner, _Visitor visit) {
    if (value.trimLeft().startsWith('{')) {
      try {
        final body = jsonDecode(value);
        if (body is Map &&
            body['type'] is String &&
            ContractRegistry.I.isLoaded &&
            ContractRegistry.I.schemaFor('${body['type']}') != null) {
          return jsonEncode(_walk(body, null, origin, owner, visit));
        }
      } on FormatException {
        // Не JSON — прячется целиком.
      }
    }
    final parts = _parts(value);
    return parts == null
        ? visit.secret(value, origin, owner)
        : visit.parts(value, parts, origin, owner);
  }

  static AiSecretOrigin _originOf(String key, AiSecretOrigin inherited) =>
      switch (key) {
        'warp' || 'warp_account' || 'masque_account' => AiSecretOrigin.warp,
        'debug_token' => AiSecretOrigin.debugApi,
        _ when _kWifiKeys.contains(key) => AiSecretOrigin.wifi,
        'proxy_pass' ||
        'proxy_password' ||
        'proxy_in_password' =>
          AiSecretOrigin.localProxy,
        _ => inherited,
      };
}

abstract class _Visitor {
  Object? secret(Object value, AiSecretOrigin origin, String owner);
  String parts(String text, _Spans keys, AiSecretOrigin origin, String owner);
  String text(String s);
}

/// Что скрыть в тексте и где в нём ссылки, разобранные по частям.
final class _Spans {
  final List<_Span> keys = [];
  final List<(int, int)> open = [];
}

/// Уже скрытое приложением.
bool _isHidden(String s) => RegExp(r'^\**$').hasMatch(s);

/// Пустое, булево строкой и уже скрытое приложением ключом не считается.
bool _isRealSecret(String s) =>
    s.isNotEmpty &&
    s != 'true' &&
    s != 'false' &&
    s != 'null' &&
    s != '<unknown ssid>' &&
    !s.startsWith('file:') &&
    !_isHidden(s);

final class _CollectVisitor extends _Visitor {
  _CollectVisitor(this.labels);
  final AiSecretLabels labels;

  @override
  Object? secret(Object value, AiSecretOrigin origin, String owner) {
    final s = '$value';
    if (_isRealSecret(s)) labels._register(s, origin, owner);
    return value;
  }

  @override
  String parts(String text, _Spans keys, AiSecretOrigin origin, String owner) {
    for (final k in keys.keys) {
      if (!_isHidden(k.value)) labels._register(k.value, origin, owner);
    }
    return text;
  }

  @override
  String text(String s) => s;
}

/// Только собрать значения ключей, по порядку.
final class _GatherVisitor extends _Visitor {
  final List<String> values = [];

  @override
  Object? secret(Object value, AiSecretOrigin origin, String owner) {
    if (_isRealSecret('$value')) values.add('$value');
    return value;
  }

  @override
  String parts(String text, _Spans keys, AiSecretOrigin origin, String owner) {
    values.addAll([
      for (final k in keys.keys)
        if (!_isHidden(k.value)) k.value,
    ]);
    return text;
  }

  @override
  String text(String s) => s;
}

final class _MaskVisitor extends _Visitor {
  _MaskVisitor(this.labels);
  final AiSecretLabels labels;

  @override
  Object? secret(Object value, AiSecretOrigin origin, String owner) {
    final s = '$value';
    if (!_isRealSecret(s)) return value;
    return labels._label(labels._register(s, origin, owner));
  }

  @override
  String parts(
          String text, _Spans keys, AiSecretOrigin origin, String owner) =>
      labels._render(text, keys, origin, owner);

  @override
  String text(String s) => labels.maskText(s);
}
