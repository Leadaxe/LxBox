import 'package:connectivity_plus/connectivity_plus.dart';

import '../../models/template_vars.dart';
import '../../vpn/box_vpn_client.dart';
import '../app_info_cache.dart';
import '../debug/debug_registry.dart';
import '../settings_storage.dart';
import '../url_launcher.dart';
import 'batch_runner.dart';
import 'data_kinds.dart';
import 'network_facts.dart';
import 'secret_labels.dart';
import 'server_facts.dart';

/// До этого числа серверы уходят целиком, больше — кратким списком.
const int kAiFullServers = 50;

/// Предел краткого списка; об остальных модель знает, сколько их и в каких
/// источниках (`not_listed`), и находит их вызовами API.
const int kAiListedServers = 200;

/// Переменные, которые не настройки: сохранённый ответ сети и история Wi-Fi
/// (она относится к виду `network`).
const Set<String> _kSkippedVars = {'donate_cache_json', 'wifi_history'};

/// Данные телефона для события `data` — по ключу на вид. Секреты заменены
/// метками везде, кроме журнала: он уходит как есть.
class AiAppSnapshot {
  AiAppSnapshot({
    required this.labels,
    required this.collectSecrets,
    required this.runner,
    DebugRegistry? registry,
  }) : _registry = registry ?? DebugRegistry.I;

  final AiSecretLabels labels;
  final Future<void> Function() collectSecrets;
  final AiBatchRunner runner;
  final DebugRegistry _registry;

  Future<Map<String, Object?>> build(Set<AiDataKind> kinds) async {
    await collectSecrets();
    final out = <String, Object?>{};
    for (final k in AiDataKind.values) {
      if (!kinds.contains(k)) continue;
      if (k == AiDataKind.logs) {
        out[k.name] = await runner.read('/logs?level=error,warning');
        continue;
      }
      out[k.name] = labels.mask(switch (k) {
        AiDataKind.config => await _config(),
        AiDataKind.logs => null,
        AiDataKind.apps => await _apps(),
        AiDataKind.device => await _device(),
        AiDataKind.network => await _network(),
      });
    }
    return out;
  }

  Future<Map<String, Object?>> _config() async {
    final doc = await SettingsStorage.exportRaw();
    // Исходный текст сервера прячется меткой целиком и модели ничего не
    // говорит, поэтому сами серверы идут отдельным списком разобранных узлов.
    final sub = _registry.sub;
    final nodes = sub == null ? const <AiServerFact>[] : aiServerFacts(sub);
    final built = sub == null
        ? null
        : AiBuiltConfig(sub, _registry.home?.state.configModel);
    final full = nodes.length <= kAiFullServers;
    final left = <String, ({String source, int count, int enabled})>{};
    if (!full) {
      for (final f in nodes.skip(kAiListedServers)) {
        final was = left[f.list.id];
        left[f.list.id] = (
          source: f.source.name,
          count: (was?.count ?? 0) + 1,
          enabled: (was?.enabled ?? 0) + (f.enabled ? 1 : 0),
        );
      }
    }
    return {
      for (final e in doc.entries)
        e.key: switch (e.key) {
          'vars' when e.value is Map => {
              for (final v in (e.value as Map).entries)
                if (!_kSkippedVars.contains(v.key)) '${v.key}': v.value,
            },
          'sources' when e.value is List => [
              for (final s in e.value as List) _source(s, full: full),
            ],
          _ => e.value,
        },
      'servers': {
        'total': nodes.length,
        'listed': full ? nodes.length : kAiListedServers.clamp(0, nodes.length),
        'full': full,
        // Настройки новее собранного конфига: `in_config` — о прежнем.
        'config_stale': built?.stale ?? false,
        'items': [
          for (final f in nodes.take(full ? nodes.length : kAiListedServers))
            {
              'source': f.source.name,
              'source_id': f.list.id,
              if (full)
                ...f.node.emit(TemplateVars.empty).map
              else ...{
                'tag': f.node.tag,
                'type': f.node.protocol,
                'server': f.node.server,
              },
              ...built!.stateOf(f),
            },
        ],
        if (left.isNotEmpty)
          'not_listed': [
            for (final MapEntry(key: id, value: s) in left.entries)
              {
                'source': s.source,
                'source_id': id,
                'count': s.count,
                'enabled': s.enabled,
              },
          ],
      },
    };
  }

  /// Запись источника без текста и тела узлов — они в `servers`.
  static Object? _source(Object? record, {required bool full}) {
    if (record is! Map || record['kind'] == 'chain') return record;
    final nodes = record['nodes'];
    return {
      for (final e in record.entries)
        if (e.key == 'origin' && e.value is Map)
          'origin': {'kind': (e.value as Map)['kind']}
        else if (e.key == 'nodes' && nodes is List) ...{
          'nodes_count': nodes.length,
          if (full) 'nodes': [for (final n in nodes) _source(n, full: true)],
        } else if (e.key != 'body')
          '${e.key}': e.value,
    };
  }

  static Future<List<Object?>> _apps() async => [
        for (final a in await AppInfoCache.loadAllApps())
          {'package': a.packageName, 'label': a.appName},
      ];

  Future<Object?> _device() async {
    final d = await runner.read('/device');
    if (d is! Map) return d;
    return {
      for (final e in d.entries)
        if (e.key != 'network_type') '${e.key}': e.value,
    };
  }

  Future<Map<String, Object?>> _network() async {
    final types = [
      for (final r in await Connectivity().checkConnectivity())
        if (r != ConnectivityResult.vpn && r != ConnectivityResult.none) r.name,
    ];
    final wifi = types.contains(ConnectivityResult.wifi.name)
        ? await UrlLauncher.getCurrentWifiInfo()
        : null;
    return {
      'type': types.isEmpty ? 'none' : types.join(','),
      if (wifi is WifiInfoSuccess) 'wifi': wifi.ssid,
      'vpn': _registry.home?.state.tunnelUp ?? false,
      ...aiNetworkFacts(await BoxVpnClient()
          .getNetworkFacts()
          .catchError((_) => <Map<String, Object?>>[])),
    };
  }
}
