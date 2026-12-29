import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../../models/node_spec.dart' show NodeSpec;
import '../../models/server_list.dart';
import '../../models/template_vars.dart';
import '../../controllers/subscription_controller.dart';
import '../../vpn/box_vpn_client.dart';
import '../app_info_cache.dart';
import '../debug/debug_registry.dart';
import '../direction_facts.dart';
import '../rule_target_facts.dart';
import '../rule_target_servers.dart' show serverTargetTags;
import '../settings_storage.dart';
import '../url_launcher.dart';
import '../url_mask.dart' show publicLinkKeys;
import 'batch_runner.dart';
import 'data_kinds.dart';
import 'network_facts.dart';
import 'secret_labels.dart';
import 'server_facts.dart';

/// До этого числа серверы уходят целиком, больше — кратким списком.
const int kAiFullServers = 50;

/// Имён выходов у каждого Направления: сводка остаётся в разговоре до конца, а
/// серверы в Направлениях обычно одни и те же. Все — в `GET /directions/{tag}`.
const int kAiListedExits = 20;

/// Подписка больше этого — длинный список из непонятного источника: по одному
/// идут только включённые и вошедшие в конфиг, прочие числом (`not_listed`).
/// Ссылка у неё открыта: «это 100% какой-то публичный файл». С открытого сайта
/// идут все, но без тел (решения владельца, 25.12).
const int kAiLongSource = 500;

/// Переменные, которые не настройки: сохранённый ответ сети и история Wi-Fi
/// (она относится к виду `network`).
const Set<String> _kSkippedVars = {'donate_cache_json', 'wifi_history'};

/// Данные телефона для события `data` — по ключу на вид. Секреты заменены
/// метками везде, кроме журнала: в нём — только имена и адреса сетей Wi-Fi.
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
        out[k.name] =
            labels.maskWifi(await runner.read('/logs?level=error,warning'));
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
    final notLoaded = sub == null
        ? const <(SubscriptionEntry, int)>[]
        : aiNotLoaded(sub);
    final built = sub == null
        ? null
        : AiBuiltConfig(sub, _registry.home?.state.configModel);
    // Имя, которое ставится целью правила: у сервера и у источника,
    // заменённого группой (790).
    final lists = [for (final e in sub?.entries ?? const []) e.list as ServerList];
    final linkGroups = await SettingsStorage.getLinkGroups();
    final allDirections = await SettingsStorage.getDirections();
    final targetOf = serverTargetTags(lists,
        groups: linkGroups, directions: allDirections);
    final targets = await RuleTargetFacts.load(lists, titles: {
      for (final e in sub?.entries ?? const <SubscriptionEntry>[])
        e.id: e.displayName,
    });
    final groupOf = {for (final l in lists) l.id: targets.ofSource(l)};
    // Какие у Направления выходы, видно и без VPN: из собранного конфига.
    final facts = {
      for (final d in await SettingsStorage.getDirections())
        d.tag: directionFacts(d, _registry.home?.state, names: kAiListedExits),
    };
    final whole = allServers || nodes.length <= kAiFullServers;
    final public = {
      for (final e in sub?.entries ?? const <SubscriptionEntry>[])
        if (e.list case final SubscriptionServers l when aiPublicSource(l))
          l.id,
    };
    final large = {
      if (allServers)
        for (final e in sub?.entries ?? const <SubscriptionEntry>[])
          if (e.list case final SubscriptionServers l
              when l.nodes.length > kAiLongSource && !public.contains(l.id))
            // Ключ в ссылке на открытый сайт скрыт и тут.
            l.id: publicLinkKeys(l.url) == null ? l.url : null,
    };

    Future<Map<String, Object?>> form(
        {required bool whole, required Set<AiServerFact> without}) async {
      final rest = labels.mask({
        for (final e in doc.entries)
          e.key: switch (e.key) {
            'vars' when e.value is Map => {
                for (final v in (e.value as Map).entries)
                  if (!_kSkippedVars.contains(v.key) &&
                      !SettingsStorage.retiredVarKeys.contains(v.key))
                    '${v.key}': v.value,
              },
            'directions' when e.value is List => [
                for (final d in e.value as List)
                  d is Map ? {...d, ...?facts[d['tag']]} : d,
              ],
            'sources' when e.value is List => [
                for (final s in _sorted(e.value as List))
                  _withTarget(_source(s, full: whole), groupOf),
              ],
            _ => e.value,
          },
      }) as Map;
      if (whole && allServers) {
        for (final x in rest['sources'] as List? ?? const []) {
          if (x is! Map) continue;
          if (public.contains(x['id'])) x['bodies'] = false;
          // Только здесь: в журнале, сообщениях и ответах API она скрыта.
          if (large[x['id']] case final url?) x['url'] = aiOpenListUrl(url);
        }
      }
      final listed = [
        for (final f in nodes)
          if (!without.contains(f)) f,
      ];
      // Порядок разделов — слова владельца, 25.12: серверы, Направления,
      // источники (папки, цепочки и группы, подписки), остальное.
      return {
        'servers': {
          'total': notLoaded.fold(nodes.length, (n, x) => n + x.$2),
          'listed': listed.length,
          'full': whole,
          // Настройки новее собранного конфига: `in_config` — о прежнем.
          'config_stale': built?.stale ?? false,
          'items': await _items(listed, built, targetOf,
              body: (f) =>
                  whole && !(allServers && public.contains(f.list.id))),
          if (without.isNotEmpty || notLoaded.isNotEmpty)
            'not_listed': labels.mask([
              ..._left(nodes.where(without.contains)),
              for (final (e, count) in notLoaded)
                {
                  'source': e.name,
                  'source_id': e.list.id,
                  'count': count,
                  if (!e.list.enabled) 'enabled': 0,
                  'not_loaded': true,
                },
            ]),
        },
        for (final k in const ['directions', 'sources'])
          if (rest.containsKey(k)) k: rest[k],
        for (final e in rest.entries)
          if (!const {'directions', 'sources'}.contains(e.key))
            '${e.key}': e.value,
      };
    }

    final without = {
      for (final f in nodes)
        if (large.containsKey(f.list.id) &&
            !f.enabled &&
            built!.stateOf(f)['in_config'] != true)
          f,
    };
    var out = await form(whole: whole, without: without);
    if (room == null || _size(out) <= room) return out;
    // Не поместилось: сначала без тел, потом без выключенных с конца списка,
    // потом и без включённых.
    if (whole) out = await form(whole: false, without: without);
    var over = _size(out) - room;
    if (over <= 0) return out;
    over += 4096; // место на перечень не вошедших
    final items = (out['servers'] as Map)['items'] as List;
    final listed = [
      for (final f in nodes)
        if (!without.contains(f)) f,
    ];
    for (final on in const [false, true]) {
      for (var i = listed.length - 1; i >= 0 && over > 0; i--) {
        if (listed[i].enabled != on) continue;
        without.add(listed[i]);
        over -= _size(items[i]) + 1;
      }
    }
    return form(whole: false, without: without);
  }

  /// Источники в порядке владельца; внутри вида — как в настройках.
  static List<Object?> _sorted(List<Object?> sources) {
    int rank(Object? s) => switch (s is Map ? s['kind'] : null) {
          'server' => 0,
          'folder' => 1,
          'subscription' => 3,
          _ => 2, // цепочки, автогруппы, группа из ссылки
        };
    return [
      for (var i = 0; i < 4; i++)
        for (final s in sources)
          if (rank(s) == i) s,
    ];
  }

  static int _size(Object? json) => utf8.encode(jsonEncode(json)).length;

  /// Сколько серверов прячется за раз: между порциями окно успевает
  /// нарисовать кадр.
  static const _portion = 25;

  Future<List<Object?>> _items(List<AiServerFact> nodes, AiBuiltConfig? built,
      Map<NodeSpec, String> targetOf,
      {required bool Function(AiServerFact) body}) async {
    final out = <Object?>[];
    for (var at = 0; at < nodes.length; at += _portion) {
      if (at > 0) await Future<void>.delayed(Duration.zero);
      final masked = labels.mask({
        'items': [
          for (final f in nodes.skip(at).take(_portion))
            {
              'source': f.source.name,
              'source_id': f.list.id,
              if (body(f))
                ...f.node.emit(TemplateVars.empty).map
              else ...{
                'tag': f.node.tag,
                'type': f.node.protocol,
                'server': f.node.server,
              },
              ...built!.stateOf(f),
              'rule_target': ?targetOf[f.node],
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

  static Object? _withTarget(
          Object? source, Map<String, Map<String, Object?>> groupOf) =>
      source is Map ? {...source, ...?groupOf[source['id']]} : source;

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
