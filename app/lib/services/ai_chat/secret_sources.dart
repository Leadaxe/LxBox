import 'dart:convert';

import '../../controllers/subscription_controller.dart';
import '../../models/node_spec.dart';
import '../../models/server_list.dart';
import '../../models/template_vars.dart';
import '../debug/debug_registry.dart';
import '../settings_storage.dart';
import 'secret_labels.dart';

/// Собирает ключи всего приложения в таблицу меток разговора: хранилище и
/// разобранные узлы — в хранилище узлов подписок нет, а у своих серверов ключ
/// спрятан внутри ссылки. Зовётся перед каждой отправкой.
class AiSecretCollector {
  AiSecretCollector(this.labels, {DebugRegistry? registry})
      : _registry = registry ?? DebugRegistry.I;

  final AiSecretLabels labels;
  final DebugRegistry _registry;

  /// Уже разобранные узлы: подписка на тысячи серверов не обходится заново.
  final Set<NodeSpec> _seen = Set.identity();

  Future<void> collect() async {
    // Подписки раньше: ключ, который есть и в них, и отдельно, — их.
    for (final e in _registry.sub?.entries ?? const <SubscriptionEntry>[]) {
      final list = e.list;
      if (list is! SubscriptionServers) continue;
      final name = e.displayName;
      labels.collect({'kind': 'subscription', 'name': name, 'url': list.url});
      for (final n in list.nodes) {
        if (!_seen.add(n)) continue;
        labels.collectSubscriptionNode(
            name, n.emit(TemplateVars.empty).map, n.rawSource);
      }
    }
    labels.collect(await SettingsStorage.exportRaw());
    // В хранилище история сетей — строка с JSON внутри.
    labels.collect(await SettingsStorage.getWifiHistory());
    for (final e in _registry.sub?.entries ?? const []) {
      for (final NodeSpec n in e.list.nodes) {
        if (_seen.add(n)) labels.collect(aiNodeJson(n));
      }
    }
  }
}

/// Узел подписки в том виде, в каком его читает сборщик ключей и видит
/// модель: тело sing-box; исходный текст — отдельным полем.
Map<String, Object?> aiNodeJson(NodeSpec n) => {
      ...n.emit(TemplateVars.empty).map,
      if (n.rawSource.isNotEmpty) 'raw': n.rawSource,
    };

/// Адреса рядом с ключом [secret] — из записи сервера или подписки, которой
/// он принадлежит; `null` — ключ не из них.
Future<Set<String>?> aiHomeAddresses(AiSecret secret,
    {DebugRegistry? registry}) async {
  final quoted = jsonEncode(secret.value);
  final needle = quoted.substring(1, quoted.length - 1);
  // Внутри `origin.raw` JSON экранирован дважды — искать и так.
  final nested = jsonEncode(needle);
  final inner = nested.substring(1, nested.length - 1);
  Set<String>? out;
  void look(Object? record) {
    final text = jsonEncode(record);
    if (!text.contains(needle) && !text.contains(inner)) return;
    (out ??= {}).addAll(aiAddressesIn(text));
  }

  void walk(Object? source) {
    // У папки ключ принадлежит одному узлу, а не всей папке.
    final nodes = source is Map ? source['nodes'] : null;
    nodes is List ? nodes.forEach(look) : look(source);
  }

  final sources = (await SettingsStorage.exportRaw())['sources'];
  if (sources is List) sources.forEach(walk);
  for (final e in (registry ?? DebugRegistry.I).sub?.entries ?? const []) {
    final list = e.list;
    for (final NodeSpec n in list.nodes) {
      look(aiNodeJson(n));
    }
  }
  return out;
}
