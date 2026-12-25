/// Контракт 1.1.268 — дефолт, который ядро берёт само (`default_when.omit`
/// реестра): поле хранится в записи узла, а ядру не младше порога не пишется.
///
/// Сегодня это `allowed_ips` WireGuard: ядро 1.15 считает ключ устаревшим, без
/// него первый пир получает все адреса. Ядро младше порога без ключа отвергает
/// конфиг целиком, поэтому ему и неизвестной версии ключ пишется. Зеркало
/// `nodeflow/omit_default.go` лаунчера.
library;

import '../contract/body_sanitizer.dart' show coreKnownAtLeast;
import '../contract/registry.dart';

/// Снимает такие поля с узлов [config] под ядро [coreVersion]: элемент списка в
/// узле один, значение равно дефолту без учёта порядка. Прежние тела не
/// меняются, узел с правкой заменяется копией.
void omitDefaults(Map<String, dynamic> config, {required String coreVersion}) {
  if (!ContractRegistry.I.isLoaded) return;
  for (final section in const ['outbounds', 'endpoints']) {
    final entries = config[section];
    if (entries is! List) continue;
    List<dynamic>? out;
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      if (e is! Map<String, dynamic>) continue;
      final lean = _lean(e, coreVersion);
      if (lean != null) (out ??= [...entries])[i] = lean;
    }
    if (out != null) config[section] = out;
  }
}

/// Тело без снятых полей; `null` — снимать нечего.
Map<String, dynamic>? _lean(Map<String, dynamic> body, String coreVersion) {
  final type = body['type'];
  final fields =
      type is String ? ContractRegistry.I.schemaFor(type)?.fields : null;
  if (fields == null) return null;
  Map<String, dynamic>? out;
  for (final list in fields.entries) {
    final sub = list.value.items?.fields;
    if (sub == null) continue;
    final items = body[list.key];
    if (items is! List || items.length != 1) continue;
    var item = items.first;
    if (item is! Map) continue;
    for (final f in sub.entries) {
      final minCore = f.value.defaultWhenOmitMinCore;
      if (minCore == null ||
          !coreKnownAtLeast(coreVersion, minCore) ||
          !_sameSet((item as Map)[f.key], f.value.defaultWhenValue)) {
        continue;
      }
      item = {...item}..remove(f.key);
      (out ??= {...body})[list.key] = [item];
    }
  }
  return out;
}

bool _sameSet(Object? value, Object? want) {
  if (value is! List || want is! List || value.length != want.length) {
    return false;
  }
  String key(List<dynamic> l) =>
      ([for (final e in l) '$e'.trim()]..sort()).join('\n');
  return key(value) == key(want);
}
