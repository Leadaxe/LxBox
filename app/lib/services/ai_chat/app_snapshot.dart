import 'dart:convert';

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

  /// [allServers] — сервер чата объявил, что примет все серверы целиком.
  /// [room] — сколько байт есть на все виды вместе.
  Future<Map<String, Object?>> build(Set<AiDataKind> kinds,
      {bool allServers = false, int? room}) async {
    await collectSecrets();
    final out = <String, Object?>{};
    for (final k in AiDataKind.values) {
      if (!kinds.contains(k)) continue;
      if (k == AiDataKind.logs) {
        out[k.name] = await runner.read('/logs?level=error,warning');
        continue;
      }
      if (k == AiDataKind.config) {
        out[k.name] = await _config(
            allServers: allServers,
            room: room == null ? null : room ~/ kinds.length);
        continue;
      }
      out[k.name] = labels.mask(switch (k) {
        AiDataKind.config => null,
        AiDataKind.logs => null,
        AiDataKind.apps => await _apps(),
        AiDataKind.device => await _device(),
        AiDataKind.network => await _network(),
      });
    }
    return out;
  }

  Future<Map<String, Object?>> _config(
      {required bool allServers, required int? room}) async {
    final doc = await SettingsStorage.exportRaw();
    // Исходный текст сервера прячется меткой целиком и модели ничего не
    // говорит, поэтому сами серверы идут отдельным списком разобранных узлов.
    final sub = _registry.sub;
    final nodes = sub == null ? const <AiServerFact>[] : aiServerFacts(sub);
    final built = sub == null
        ? null
        : AiBuiltConfig(sub, _registry.home?.state.configModel);
    final whole = allServers || nodes.length <= kAiFullServers;

    Future<Map<String, Object?>> form({required bool whole, int? limit}) async {
      final n = (limit ?? nodes.length).clamp(0, nodes.length);
      final rest = labels.mask({
        for (final e in doc.entries)
          e.key: switch (e.key) {
            'vars' when e.value is Map => {
                for (final v in (e.value as Map).entries)
                  if (!_kSkippedVars.contains(v.key)) '${v.key}': v.value,
              },
            'sources' when e.value is List => [
                for (final s in e.value as List) _source(s, full: whole),
              ],
            _ => e.value,
          },
      }) as Map;
      return {
        for (final e in rest.entries) '${e.key}': e.value,
        'servers': {
          'total': nodes.length,
          'listed': n,
          'full': whole,
          // Настройки новее собранного конфига: `in_config` — о прежнем.
          'config_stale': built?.stale ?? false,
          'items': await _items(nodes.take(n).toList(), built, whole: whole),
          if (n < nodes.length)
            'not_listed': labels.mask(_left(nodes.skip(n))),
        },
      };
    }

    var out = await form(
        whole: whole, limit: whole || allServers ? null : kAiListedServers);
    if (room == null || _size(out) <= room) return out;
    // Не поместилось: все серверы, но коротко, а потом — сколько войдёт.
    if (whole) out = await form(whole: false);
    final over = _size(out) - room;
    if (over <= 0) return out;
    final items = (out['servers'] as Map)['items'] as List;
    // Запас — на перечень не вошедших.
    var free = over + 4096, n = items.length;
    while (n > 0 && free > 0) {
      free -= _size(items[--n]) + 1;
    }
    return form(whole: false, limit: n);
  }

  static int _size(Object? json) => utf8.encode(jsonEncode(json)).length;

  /// Сколько серверов прячется за раз: между порциями окно успевает
  /// нарисовать кадр.
  static const _portion = 25;

  Future<List<Object?>> _items(List<AiServerFact> nodes, AiBuiltConfig? built,
      {required bool whole}) async {
    final out = <Object?>[];
    for (var at = 0; at < nodes.length; at += _portion) {
      if (at > 0) await Future<void>.delayed(Duration.zero);
      final masked = labels.mask({
        'items': [
          for (final f in nodes.skip(at).take(_portion))
            {
              'source': f.source.name,
              'source_id': f.list.id,
              if (whole)
                ...f.node.emit(TemplateVars.empty).map
              else ...{
                'tag': f.node.tag,
                'type': f.node.protocol,
                'server': f.node.server,
              },
              ...built!.stateOf(f),
            },
        ],
      }) as Map;
      out.addAll(masked['items'] as List);
    }
    return out;
  }

  /// Не вошедшие в список — по источникам.
  static List<Object?> _left(Iterable<AiServerFact> nodes) {
    final by = <String, List<AiServerFact>>{};
    for (final f in nodes) {
      by.putIfAbsent(f.list.id, () => []).add(f);
    }
    return [
      for (final MapEntry(key: id, value: l) in by.entries)
        {
          'source': l.first.source.name,
          'source_id': id,
          'count': l.length,
          'enabled': l.where((f) => f.enabled).length,
        },
    ];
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
