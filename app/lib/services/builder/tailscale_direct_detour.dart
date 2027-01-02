/// Прямые соединения узла Tailscale через его detour (поле записи
/// [kDirectViaDetourKey]).
///
/// `detour` узла ведёт управление и ретранслятор; прямой UDP между
/// устройствами ядро шлёт мимо. Сборка повторяет итоговый `detour` в
/// `wireguard_dialer.detour`. Тег берётся из уже собранного конфига, поэтому
/// смена, переименование и снятие detour действуют сами.
library;

import '../../models/node_spec.dart';
import '../../models/node_warning.dart' show RegistryWarning;
import '../../models/server_list.dart';
import '../contract/body_sanitizer.dart' show coreKnownAtLeast, setOnFinalBody;
import '../contract/registry.dart';
import '../l10n/locale_controller.dart';
import 'server_list_build.dart' show FolderDetourPlan;

const String _dialerKey = 'wireguard_dialer';

/// Объекты узла Tailscale со своим `detour`: ретранслятор и прямые соединения.
const _innerDialers = ['derp_dialer', _dialerKey];

/// Ссылки на узлы внутри записи конфига [e]: ключ объекта и тег его `detour`.
/// Ядро с тегом, которого в конфиге нет, не запускается.
List<(String, String)> innerDetoursOf(Map<String, dynamic> e) => [
      if (e['type'] == 'tailscale')
        for (final key in _innerDialers)
          if (e[key] case {'detour': final String d} when d.isNotEmpty)
            (key, d),
    ];

/// Прямые соединения узла с телом [e] идут через detour.
bool tailscaleDirectViaDetour(Map<String, dynamic> e) =>
    _ownDialerDetour(e);

/// Поле включено, а тело узла держит порт: ключ не пишется. Текст — за
/// реестром контракта.
const String kTailscaleDirectDetourListenConflictCode =
    'tailscale_direct_detour_listen_conflict';
const String _kDerpRegionMissingCode = 'tailscale_derp_detour_region_missing';

/// Почему переключатель недоступен.
enum DirectViaDetourBlock {
  /// Ядро отвергает `wireguard_dialer.detour` рядом с портом.
  listenPort,

  /// `wireguard_dialer.detour` вписан в тело руками: действует он.
  inJson;

  /// Подпись переключателя. Те же слова — в отказе Debug API.
  String get text => switch (this) {
        listenPort => getLocalText.s("Not available with a listening port"),
        inJson => getLocalText.s("Set in JSON"),
      };
}

/// Что мешает полю в теле узла [body]; `null` — ничего. Порт важнее: с ним не
/// действует и вписанный руками ключ.
DirectViaDetourBlock? directViaDetourBlockOf(Map<String, dynamic> body) =>
    _blockingPort(body) != null
        ? DirectViaDetourBlock.listenPort
        : _ownDialerDetour(body)
            ? DirectViaDetourBlock.inJson
            : null;

/// Поле тела, рядом с которым ядро не принимает `wireguard_dialer.detour`.
/// Связи и «задано» — данные реестра: `listen_port: 0` не задан,
/// `relay_server_port: 0` — случайный порт.
String? _blockingPort(Map<String, dynamic> body) {
  final ts = {...body, 'type': 'tailscale'};
  for (final c in _dialerSchema?.fields?['detour']?.conflicts ??
      const <Map<String, dynamic>>[]) {
    final key = '${c['with']}';
    if (setOnFinalBody(ts, key)) return key;
  }
  return null;
}

FieldSchema? get _dialerSchema => ContractRegistry.I.isLoaded
    ? ContractRegistry.I.schemaFor('tailscale')?.fields[_dialerKey]
    : null;

bool _ownDialerDetour(Map<String, dynamic> body) =>
    _hasDetour(body, _dialerKey);

bool _hasDetour(Map<String, dynamic> body, String key) {
  final dialer = body[key];
  return dialer is Map && dialer['detour'] != null && dialer['detour'] != '';
}

/// Идёт ли узел [node] источника [list] через detour: свой, папки или родная
/// цепочка. То же правило, что у сборки ([FolderDetourPlan], [DetourPolicy]).
bool hasEffectiveDetour(ServerList list, NodeSpec node) {
  var policy = list.detourPolicy;
  if (list is FolderServers) {
    final i = list.nodes.indexWhere((n) => identical(n, node));
    if (i < 0) return false;
    policy = FolderDetourPlan(list).policyFor(i, policy);
  }
  policy = policy.forNode(node);
  final link = policy.overrideDetour.isNotEmpty;
  if (link && policy.replaceDetourChain) return true;
  return policy.useDetourServers && (link || node.chained != null);
}

/// Последняя правка объектов [_innerDialers], когда `detour` узлов
/// окончателен. Узлам с тегами [tags] дописывает `wireguard_dialer.detour`;
/// узел без detour остаётся как был, с портом в теле — тоже, но с кодом, ядру
/// старше порога реестра ключ не пишется.
///
/// Вторая линия гарда реестра: пары, с которыми ядро отвергает весь конфиг,
/// он не видит, когда сосед не описан и снят (`derp_region`). Здесь тело окончательное, такой `detour` снимается.
List<RegistryWarning> applyDirectViaDetour(
    Map<String, dynamic> config, Set<String> tags,
    {required String coreVersion}) {
  final out = <RegistryWarning>[];
  final minCore = _dialerSchema?.minCore;
  final known = minCore == null || coreKnownAtLeast(coreVersion, minCore);
  for (final e in config['endpoints'] as List<dynamic>? ?? const []) {
    if (e is! Map<String, dynamic> || e['type'] != 'tailscale') continue;
    final tag = '${e['tag']}';
    final port = _blockingPort(e);
    RegistryWarning blocked() => RegistryWarning(
          code: kTailscaleDirectDetourListenConflictCode,
          path: '$_dialerKey.detour',
          params: {'tag': tag, 'with': '$port'},
          ownerTag: tag,
        );
    if (_hasDetour(e, 'derp_dialer') &&
        !_set(e['derp_region']) &&
        !_set(e['derp_servers'])) {
      removeInnerDetour(e, 'derp_dialer');
      out.add(RegistryWarning(
        code: _kDerpRegionMissingCode,
        path: 'derp_dialer.detour',
        params: {'tag': tag},
        ownerTag: tag,
      ));
    }
    if (_ownDialerDetour(e)) {
      if (port == null) continue;
      removeInnerDetour(e, _dialerKey);
      out.add(blocked());
      continue;
    }
    final detour = e['detour'];
    if (!known ||
        !tags.contains(tag) ||
        detour is! String ||
        detour.isEmpty) {
      continue;
    }
    if (port != null) {
      out.add(blocked());
      continue;
    }
    final dialer = e[_dialerKey];
    if (dialer != null && dialer is! Map<String, dynamic>) continue;
    // Вложенный объект — из хранимого тела: на месте не правим.
    e[_dialerKey] = <String, dynamic>{...?dialer, 'detour': detour};
  }
  return out;
}

/// Снимает `detour` объекта [key] записи [e]; опустевший объект — тоже.
void removeInnerDetour(Map<String, dynamic> e, String key) {
  // Вложенный объект — из хранимого тела: на месте не правим.
  final rest = {...e[key] as Map<String, dynamic>}..remove('detour');
  if (rest.isEmpty) {
    e.remove(key);
  } else {
    e[key] = rest;
  }
}

bool _set(Object? v) => v != null && v != 0 && v != '' && !(v is List && v.isEmpty);
