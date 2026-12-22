import 'dart:convert';
import 'dart:math';

import '../contract/registry.dart';
import '../parser/mappers/uri_pipeline.dart' show pipelineSchemes;

/// Откуда взят ключ — для строки «uses key: …» на карточке изменений.
enum AiSecretOrigin { named, warp, debugApi, localProxy, message, other }

final class AiSecret {
  const AiSecret(this.number, this.value, this.origin, this.ownerName);
  final int number;
  final String value;
  final AiSecretOrigin origin;

  /// Имя сервера или подписки; пусто, если ключ не из них.
  final String ownerName;
}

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
    _names = {..._kStorageSecretKeys, ..._registryNames()};
    _index(this.delimiter, () => _register(this.delimiter));
  }

  /// Таблица сохранённого разговора: номера меток прежние.
  factory AiSecretLabels.fromJson(Map<String, dynamic> j) {
    final l = AiSecretLabels(delimiter: j['delimiter'] as String);
    for (final s in (j['secrets'] as List).cast<List>()) {
      l._register(s[0] as String,
          AiSecretOrigin.values.byName(s[1] as String), s[2] as String);
    }
    return l;
  }

  Map<String, Object?> toJson() => {
        'delimiter': delimiter,
        'secrets': [
          for (final s in _all) [s.value, s.origin.name, s.ownerName],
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

  late final RegExp _labelRe = RegExp(
      '${RegExp.escape(delimiter)}KEY(\\d+)${RegExp.escape(delimiter)}');
  late final String _encodedDelimiter = Uri.encodeComponent(delimiter);
  late final RegExp _encodedLabelRe = RegExp(
      '${RegExp.escape(_encodedDelimiter)}KEY(\\d+)'
      '${RegExp.escape(_encodedDelimiter)}',
      caseSensitive: false);

  String _label(AiSecret s) => '${delimiter}KEY${s.number}$delimiter';

  // ─── сбор ───

  /// Запомнить все ключи документа: хранилища приложения или ответа API.
  void collect(Object? json) =>
      _walk(json, null, AiSecretOrigin.other, '', _CollectVisitor(this));

  AiSecret _register(String value,
      [AiSecretOrigin origin = AiSecretOrigin.other, String owner = '']) {
    final known = _byValue[value];
    if (known != null) {
      // Ключ, впервые увиденный без хозяина, получает его при первой находке.
      if (known.ownerName.isNotEmpty || owner.isEmpty) return known;
      final named = AiSecret(known.number, value, AiSecretOrigin.named, owner);
      _byValue[value] = named;
      _all[known.number - 1] = named;
      return named;
    }
    final s = AiSecret(_all.length + 1, value, origin, owner);
    _all.add(s);
    _byValue[value] = s;
    if (value.length >= _kMinPlainLength) {
      AiSecret resolve() => _byValue[value]!;
      _index(value, resolve);
      _index(Uri.encodeComponent(value), resolve);
      _index(Uri.encodeQueryComponent(value), resolve);
      final escaped = jsonEncode(value);
      _index(escaped.substring(1, escaped.length - 1), resolve);
    }
    return s;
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
  /// или параметрами в нём может быть подпиской и тоже прячется.
  String maskText(String text, {bool message = false}) {
    if (text.isEmpty) return text;
    final origin = message ? AiSecretOrigin.message : AiSecretOrigin.other;
    final spans = _spans(text, message)
      ..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : b.$2 - a.$2);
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
      while (next < spans.length && spans[next].$1 < i) {
        next++;
      }
      if (next < spans.length && spans[next].$1 == i) {
        final end = spans[next].$2;
        put(end, _register(text.substring(i, end), origin));
        continue;
      }
      final hit = _hitAt(text, i);
      if (hit != null) {
        put(i + hit.$1.length, hit.$2());
        continue;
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

  static final _urlRe = RegExp(r'''[A-Za-z][A-Za-z0-9+.\-]*://[^\s"'<>`]+''');

  /// Знаки после ссылки в тексте — уже не ссылка.
  static final _urlTailRe = RegExp(r'[.,;:!?)\]}»\\]+$');
  static final _userInfoRe = RegExp(r'^https?://([^/?#\s@]+)@');
  static final _iniKeyRe = RegExp(
      r'(?:PrivateKey|PresharedKey|HeaderProtectionKey)\s*=\s*(\S+)',
      caseSensitive: false);
  static final _pemRe = RegExp(
      r'-----BEGIN [A-Z0-9 ]*(?:PRIVATE KEY|Static key)[A-Z0-9 ]*-----'
      r'[\s\S]*?-----END [^-]*-----',
      caseSensitive: false);
  static final _jsonPairRe =
      RegExp(r'"([A-Za-z_\-]+)"\s*:\s*"((?:[^"\\]|\\.)+)"');
  static final _base64Re = RegExp(r'^[A-Za-z0-9+/_\-\s]{40,}={0,2}\s*$');

  /// Куски текста, которые прячутся целиком: ссылки с ключами, ключи INI и
  /// JSON, PEM.
  List<(int, int)> _spans(String text, bool message) {
    final out = <(int, int)>[];
    if (_isEncodedLinks(text)) return [(0, text.length)];
    if (text.contains('://')) {
      for (final m in _urlRe.allMatches(text)) {
        final url = m[0]!.replaceFirst(_urlTailRe, '');
        final end = m.start + url.length;
        final scheme = url.substring(0, url.indexOf('://')).toLowerCase();
        if (scheme != 'http' && scheme != 'https') {
          if (_isProxyScheme(scheme)) out.add((m.start, end));
          continue;
        }
        if (message) {
          final u = Uri.tryParse(url);
          if (u == null || u.path.length > 1 || u.hasQuery) {
            out.add((m.start, end));
            continue;
          }
        }
        final info = _userInfoRe.firstMatch(url);
        if (info != null) {
          final at = m.start + url.indexOf('://') + 3;
          out.add((at, at + info[1]!.length));
        }
      }
    }
    if (text.contains('=')) {
      for (final m in _iniKeyRe.allMatches(text)) {
        out.add((m.end - m[1]!.length, m.end));
      }
    }
    if (text.contains('-----BEGIN')) {
      for (final m in _pemRe.allMatches(text)) {
        out.add((m.start, m.end));
      }
    }
    if (text.contains('":') || text.contains('" :')) {
      for (final m in _jsonPairRe.allMatches(text)) {
        if (!_isSecretName(m[1]!)) continue;
        out.add((m.end - 1 - m[2]!.length, m.end - 1));
      }
    }
    return out;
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

  AiSecret _byLabel(String number) {
    final n = int.tryParse(number) ?? 0;
    if (n < 1 || n > _all.length) throw AiUnknownLabel('KEY$number');
    return _all[n - 1];
  }

  /// Путь вызова с настоящими ключами (в кодировке URL).
  String restoreApi(String api) {
    String value(Match m) => Uri.encodeComponent(_byLabel(m[1]!).value);
    return api
        .replaceAllMapped(_labelRe, value)
        .replaceAllMapped(_encodedLabelRe, value);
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
    if (!s.contains(delimiter)) return s;
    final t = s.trimLeft();
    if (t.startsWith('{') || t.startsWith('[')) {
      // JSON внутри строки (`raw` узла): ключ ставится с экранированием.
      try {
        return jsonEncode(restoreBody(jsonDecode(s)));
      } on FormatException {
        // Не JSON — обычная замена.
      }
    }
    return s.replaceAllMapped(_labelRe, (m) => _byLabel(m[1]!).value);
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
  /// хоста самого ключа: ключ уйдёт туда.
  static String _hostAround(String s, Match m, AiSecret secret) {
    for (final u in _urlRe.allMatches(s)) {
      if (m.start < u.start || m.end > u.end) continue;
      final rest = u[0]!.substring(u[0]!.indexOf('://') + 3);
      final authority = rest.split(RegExp(r'[/\\?#]')).first;
      return authority.substring(authority.lastIndexOf('@') + 1);
    }
    if (!secret.value.contains('://')) return '';
    // У `vmess://<base64>` на месте хоста сам ключ — его не показываем.
    final host = Uri.tryParse(secret.value)?.host ?? '';
    return host.contains('.') || host.contains(':') ? host : '';
  }

  /// Текст с метками → текст для экрана: метка заменена на [name].
  String present(String text, String Function(AiSecret) name) =>
      text.replaceAllMapped(_labelRe, (m) {
        final n = int.parse(m[1]!);
        return n < 1 || n > _all.length ? m[0]! : name(_all[n - 1]);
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
          (isSubscription && key == 'url') ||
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
      } else if (key == 'raw' && value is String) {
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

  /// Исходный текст узла: тело sing-box прячет только ключи, любой другой
  /// текст (ссылка, INI, base64) — одна метка на всё значение.
  Object? _raw(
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
    return visit.secret(value, origin, owner);
  }

  static AiSecretOrigin _originOf(String key, AiSecretOrigin inherited) =>
      switch (key) {
        'warp' || 'warp_account' || 'masque_account' => AiSecretOrigin.warp,
        'debug_token' => AiSecretOrigin.debugApi,
        'proxy_pass' ||
        'proxy_password' ||
        'proxy_in_password' =>
          AiSecretOrigin.localProxy,
        _ => inherited,
      };
}

abstract class _Visitor {
  Object? secret(Object value, AiSecretOrigin origin, String owner);
  String text(String s);
}

/// Пустое, булево строкой и уже скрытое приложением ключом не считается.
bool _isRealSecret(String s) =>
    s.isNotEmpty &&
    s != 'true' &&
    s != 'false' &&
    s != 'null' &&
    !s.startsWith('file:') &&
    !RegExp(r'^\*+$').hasMatch(s);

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
  String text(String s) => labels.maskText(s);
}
