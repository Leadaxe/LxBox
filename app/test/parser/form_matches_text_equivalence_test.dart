// §772 (волна 3) — `formMatchesText` без копий документа судит так же, как
// прежняя форма (копия пэйлоада, `toLowerCase` и `replaceAll(\s+)` целиком).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/parser/engine/interpreter.dart';

/// Прежняя реализация (develop до волны 3), без ветки `ini`: предикаты с
/// `ini` здесь не сверяются, их код не менялся. Пейлоад — после `схема://`
/// в НАЧАЛЕ текста: `://` в середине документа (адрес в комментарии профиля)
/// текст над собой не прячет.
bool _old(Map<String, dynamic>? d, String text) {
  if (d == null || d['default'] == true) return true;
  final m = RegExp(r'[A-Za-z0-9+.\-]+://').matchAsPrefix(text.trimLeft());
  final payload = m == null ? text : text.trimLeft().substring(m.end);
  final schemeIn = (d['scheme_in'] as List?)?.cast<String>();
  if (schemeIn != null) {
    final colon = text.indexOf(':');
    final scheme = colon > 0 ? text.substring(0, colon).toLowerCase() : '';
    if (!schemeIn.any((s) => s.toLowerCase() == scheme)) return false;
  }
  final re = d['regex'] as String?;
  if (re != null && !RegExp(re).hasMatch(payload)) return false;
  final txt = (d['text'] as Map?)?.cast<String, dynamic>();
  if (txt != null) {
    final prefix = txt['prefix_fold'] as String?;
    if (prefix != null) {
      final p = prefix.toLowerCase();
      if (!payload.toLowerCase().startsWith(p) &&
          !text.toLowerCase().startsWith(p)) {
        return false;
      }
    }
    final contains = txt['contains'] as String?;
    if (contains != null &&
        !payload.contains(contains) &&
        !text.contains(contains)) {
      return false;
    }
    final prefixTrim = txt['prefix_trim'] as String?;
    if (prefixTrim != null && !payload.trimLeft().startsWith(prefixTrim)) {
      return false;
    }
    final minLen = (txt['min_len'] as num?)?.toInt();
    if (minLen != null &&
        payload.replaceAll(RegExp(r'\s+'), '').length < minLen) {
      return false;
    }
  }
  final not = d['not'];
  if (not is Map && _old(not.cast<String, dynamic>(), text)) return false;
  final all = d['all'];
  if (all is List) {
    for (final sub in all) {
      if (sub is! Map) continue;
      if (!_old(sub.cast<String, dynamic>(), text)) return false;
    }
  }
  final any = d['any'];
  if (any is List && any.isNotEmpty) {
    var hit = false;
    for (final sub in any) {
      if (sub is! Map) continue;
      if (_old(sub.cast<String, dynamic>(), text)) {
        hit = true;
        break;
      }
    }
    if (!hit) return false;
  }
  return true;
}

bool _hasIni(Object? d) {
  if (d is Map) {
    if (d.containsKey('ini')) return true;
    return d.values.any(_hasIni);
  }
  if (d is List) return d.any(_hasIni);
  return false;
}

void _collect(Object? o, List<Map<String, dynamic>> out) {
  if (o is Map) {
    for (final k in const ['detect', 'requires_after_unwrap']) {
      final d = o[k];
      if (d is Map && !_hasIni(d)) out.add(d.cast<String, dynamic>());
    }
    for (final v in o.values) {
      _collect(v, out);
    }
  } else if (o is List) {
    for (final v in o) {
      _collect(v, out);
    }
  }
}

void main() {
  test('предикаты текста: прежний и новый судят одинаково', () {
    final preds = <Map<String, dynamic>>[];
    _collect(jsonDecode(File('contract/registry/source_kinds.json')
        .readAsStringSync()), preds);
    for (final f in Directory('assets/contract_draft')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))) {
      _collect(jsonDecode(f.readAsStringSync()), preds);
    }
    // Синтетические: каждая ветка `text` по отдельности.
    for (final p in ['vpn://', 'VPN://', 'İx', 'ss']) {
      preds.add({
        'text': {'prefix_fold': p},
      });
    }
    for (final n in [0, 1, 4, 16, 40]) {
      preds.add({
        'text': {'min_len': n},
      });
    }
    for (final t in ['{', '[', 'x']) {
      preds.add({
        'text': {'prefix_trim': t},
      });
    }
    preds.add({
      'text': {'contains': '://'},
    });
    expect(preds.length, greaterThan(20));

    const spaces = [
      '\t', '\n', '\v', '\f', '\r', ' ', '\u0085', '\u00a0', '\u1680',
      '\u2000', '\u200a', '\u2028', '\u2029', '\u202f', '\u205f', '\u3000',
      '\ufeff', '\u180e', '\u200b',
    ];
    final texts = <String>[
      '',
      'vless://u@h:1#n',
      'VPN://AAAA',
      'vpn://abc\nvless://x@y:1',
      'İVPN://x',
      'ss://YWVzOnB3@h:1#🇩🇪',
      '  {"a":1}',
      'abc://  [1]',
      for (final s in spaces) ...[
        '${s}vpn://x',
        'vless://$s{"a":1}',
        'QUJD${s}REVG${s}R0hJ${s}SktM',
        '${s * 20}abcd',
      ],
      'QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVo=',
      'QUJD\uD83DREVG',
      'x://\uD83D\uDE00${'a' * 30}',
    ];
    for (final f in Directory('test/fixtures/public_subscriptions/bodies')
        .listSync()
        .whereType<File>()) {
      final bytes = f.path.endsWith('.gz')
          ? gzip.decode(f.readAsBytesSync())
          : f.readAsBytesSync();
      final t = utf8.decode(bytes, allowMalformed: true);
      texts.add(t);
      texts.add(t.split('\n').first);
    }
    var n = 0;
    for (final d in preds) {
      for (final t in texts) {
        expect(formMatchesText(d, t), _old(d, t),
            reason: '${jsonEncode(d)} on ${jsonEncode(t.length > 60 ? t.substring(0, 60) : t)}');
        n++;
      }
    }
    expect(n, greaterThan(1000));
  });
}
