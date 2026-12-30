/// Вызовы помощника, после которых сервер открывает вход на телефон или
/// запускает на нём программу. О них спрашивают всегда, и при Bypass: имя узла
/// или объявление провайдера, прочитанные моделью, не должны это включать.
library;

import 'dart:convert';

import '../parser/body_decoder.dart';
import '../parser/parse_all.dart';
import 'batch_runner.dart';

const Set<String> _kKeys = {
  'ssh_server',
  'csd',
  'hip',
  'tncc',
  'wrapper_path',
};

/// Ключ JSON в тексте, который разобрать не вышло (комментарии, обрывок).
final RegExp _quoted = RegExp(
    '["\'](?:${_kKeys.join('|')})["\']\\s*:',
    caseSensitive: false);

/// Имя поля в пути миксина: `endpoints[0].ssh_server`.
final RegExp _inPath = RegExp(
    '(?<![A-Za-z0-9_])(?:${_kKeys.join('|')})(?![A-Za-z0-9_])',
    caseSensitive: false);

bool aiAsksRemoteAccess(AiCall call) {
  if (call.method == 'GET' || call.method == 'DELETE') return false;
  // Цель миксина называет поле словом, а не ключом объекта.
  final path = call.path.startsWith('/mixins');
  final query = Uri.tryParse(call.api)?.queryParametersAll.values ?? const [];
  return _holds(call.body, path, 0) ||
      query.any((v) => v.any((s) => _holds(s, path, 0)));
}

bool _holds(Object? v, bool path, int depth) {
  if (depth > 8) return false;
  if (v is Map) {
    return v.entries.any((e) =>
        _kKeys.contains('${e.key}'.toLowerCase()) ||
        _holds(e.value, path, depth + 1));
  }
  if (v is List) return v.any((x) => _holds(x, path, depth + 1));
  if (v is! String || v.isEmpty) return false;
  if (_quoted.hasMatch(v) || path && _inPath.hasMatch(v)) return true;
  try {
    final inner = jsonDecode(v);
    if (inner is Map || inner is List) return _holds(inner, path, depth + 1);
  } catch (_) {}
  // Ссылка или base64, за которыми стоит тот же узел.
  try {
    for (final node in parseAll(decode(v), own: true)) {
      for (final e in node.getEntries(null).all) {
        if (_holds(e.map, path, depth + 1)) return true;
      }
    }
  } catch (_) {}
  return false;
}
