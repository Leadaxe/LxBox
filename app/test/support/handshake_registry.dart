import 'dart:convert';

import 'package:lxbox/services/contract/registry.dart';

/// Реестр зеркала плюс `handshake_detour` у masque — так его объявит контракт
/// (раздел 5 плана). После синка, где ключ уже есть, правка ничего не меняет:
/// тесты судят настоящий реестр.
Future<void> loadHandshakeRegistry() async {
  final snap = ContractRegistry.I.snapshot!;
  const path = 'registry/protocols/masque.json';
  final masque = jsonDecode(snap.texts[path]!) as Map<String, dynamic>;
  final body = masque['body'] as Map<String, dynamic>;
  final fields = body['fields'] as Map<String, dynamic>;
  if (fields.containsKey('handshake_detour')) return;
  fields['handshake_detour'] = {
    'type': 'string',
    'managed': true,
    'min_core': '1.15.0-lx.1-rc.10',
    'on_core_unsupported': {
      'action': 'drop_node',
      'code': 'handshake_detour_core_unsupported',
    },
  };
  (body['order'] as List).add('handshake_detour');
  ((body['successor'] as Map)['fields'] as Map)['handshake_detour'] =
      <String, dynamic>{};
  ContractRegistry.I.resetForTesting();
  await ContractRegistry.I.loadFromSnapshot(RegistrySnapshot(
    texts: {...snap.texts, path: jsonEncode(masque)},
    protocols: snap.protocols,
  ));
}
