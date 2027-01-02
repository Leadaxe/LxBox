/// Задача 824 (норма контракта 1.1.296) — поля узла, которые действуют только
/// у своего сервера: каталоги и встроенный SSH-сервер Tailscale, блоки
/// проверки устройства OpenConnect. Узел, который прислала подписка, их не
/// приносит; приём файлов Tailscale у него выключен.
///
/// В конфиге и в пробе поля снимаются по метке `SingboxEntry.fromSubscription`.
/// Копия такого узла хранится своим сервером, без метки, поэтому её текст
/// очищается при создании ([withoutOwnOnlyFields]).
library;

import 'dart:convert';

import '../models/node_spec.dart';
import '../models/node_warning.dart';
import '../models/singbox_entry.dart';
import '../models/template_vars.dart';
import 'contract/registry.dart';
import 'parser/json_comments.dart';

const _kOwnOnly = {
  'state_directory',
  'ssh_server',
  'taildrop_directory',
  'csd',
  'hip',
  'tncc',
  // Тег внутри назван в чужом списке.
  'derp_dialer',
  'wireguard_dialer',
  // Снятое поле сборка ставит `true` (`applyTaildropDefault`).
  'disable_taildrop',
};

/// Поля `own_only` реестра с кодами, в порядке схемы типа [type].
Map<String, String> _registryFields(String type) => {
      for (final MapEntry(:key, :value)
          in (ContractRegistry.I.schemaFor(type)?.fields ?? const {}).entries)
        key: ?value.ownOnlyCode,
    };

/// Код реестра на узлах подписки [nodes], у которых сборка снимет такие поля.
void warnOwnOnlyFields(List<NodeSpec> nodes) {
  for (final top in nodes) {
    for (NodeSpec? n = top; n != null; n = n.chained) {
      if (n.isGroup) continue;
      final fields = _registryFields('${n.patchedJson?['type'] ?? n.protocol}');
      if (fields.isEmpty) continue;
      final keys = {for (final k in n.emit(TemplateVars.empty).map.keys) _fold(k)};
      for (final MapEntry(key: name, value: code) in fields.entries) {
        final w = RegistryWarning(code: code, path: name, params: {'path': name});
        if (keys.contains(name) && !n.warnings.contains(w)) n.warnings.add(w);
      }
    }
  }
}

/// Имя ключа, как его сравнивает ядро: без учёта регистра (Unicode simple
/// folding). `toLowerCase` не меняет только `ſ` — вторую форму `s`.
String _fold(Object? key) => '$key'.toLowerCase().replaceAll('ſ', 's');

bool _strip(Map<dynamic, dynamic> body) {
  final before = body.length;
  body.removeWhere((k, _) {
    final key = _fold(k);
    // Второй ключ `Type` в ядре подменил бы тип проверенного тела.
    return _kOwnOnly.contains(key) || (key == 'type' && k != 'type');
  });
  return body.length != before;
}

/// Снять поля с записи узла подписки; запись своего узла не меняется.
void stripOwnOnlyFields(SingboxEntry entry) {
  if (entry.fromSubscription) _strip(entry.map);
}

/// Текст узла подписки (тело или документ с `outbounds`/`endpoints`) без этих
/// полей. Не JSON или снимать нечего — [text] как есть.
String withoutOwnOnlyFields(String text) {
  final Object? doc;
  try {
    doc = jsonDecode(jsonSourceText(text));
  } on FormatException {
    return text;
  }
  var changed = false;
  void clean(Object? v) {
    if (v is List) return v.forEach(clean);
    if (v is! Map) return;
    if (_strip(v)) changed = true;
    clean(v['outbounds']);
    clean(v['endpoints']);
  }

  clean(doc);
  return changed ? const JsonEncoder.withIndent('  ').convert(doc) : text;
}
