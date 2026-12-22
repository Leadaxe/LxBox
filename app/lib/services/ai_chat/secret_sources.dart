import 'dart:convert';

import '../../models/node_spec.dart';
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
    labels.collect(await SettingsStorage.exportRaw());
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

final _addressRe = RegExp(
    r'(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}(?![a-z0-9-])'
    r'|\d{1,3}(?:\.\d{1,3}){3}'
    r'|(?:[0-9a-f]{0,4}:){2,}[0-9a-f]{0,4}',
    caseSensitive: false);

/// Все адреса в тексте: имена, IPv4, IPv6.
Set<String> aiAddressesIn(String text) =>
    {for (final m in _addressRe.allMatches(text)) m[0]!.toLowerCase()};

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
