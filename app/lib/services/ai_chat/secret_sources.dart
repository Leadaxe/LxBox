import '../../models/node_spec.dart';
import '../../models/server_list.dart';
import '../../models/template_vars.dart';
import '../debug/debug_registry.dart';
import '../settings_storage.dart';
import 'secret_labels.dart';

/// Собирает ключи всего приложения в таблицу меток разговора: хранилище и
/// узлы подписок, которых в хранилище нет. Зовётся перед каждой отправкой.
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
      final list = e.list;
      if (list is! SubscriptionServers) continue;
      for (final n in list.nodes) {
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
