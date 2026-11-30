part of '../post_steps.dart';

/// Типы outbound'ов, у которых каждое соединение пользователя — отдельное
/// соединение с сервером (или напрямую с сайтом). Только их можно раскладывать
/// по двум сетям: сервер видит просто два клиентских адреса.
///
/// Не входят: группы (`selector`/`urltest`), `block`/`dns`, и туннели одной
/// сессии — WireGuard/AmneziaWG/WARP, MASQUE, OpenVPN/OpenConnect, Tailscale.
/// У туннеля один ключ = одна сессия на сервере: две копии через разные сети
/// перебивали бы друг другу endpoint.
const Set<String> kNetworkMergeTypes = {
  'direct',
  'socks',
  'http',
  'shadowsocks',
  'vmess',
  'trojan',
  'vless',
  'hysteria',
  'hysteria2',
  'tuic',
  'anytls',
  'naive',
  'ssh',
};

/// Поля, которыми узел уже сам выбрал интерфейс или сеть: такой узел не
/// трогаем — выбор пользователя важнее.
const List<String> _kNetworkPinFields = [
  'network_type',
  'network_strategy',
  'fallback_network_type',
  'bind_interface',
  'inet4_bind_address',
  'inet6_bind_address',
  'routing_mark',
];

const String kNetworkMergeWifiSuffix = '@wifi';
const String kNetworkMergeCellularSuffix = '@cellular';

/// Служебные `direct`, привязанные к сети: `detour` копий туннелей WireGuard
/// (см. шаг WARP в [applyNetworkMerge]).
const String kNetworkMergeLinkWifi = 'net-merge@wifi';
const String kNetworkMergeLinkCellular = 'net-merge@cellular';

/// Разделитель члена-повтора для веса: `T@wifi+2` — `selector` над `T@wifi`.
const String kNetworkMergeWeightSep = '+';

/// Веса Wi-Fi : мобильная из var `network_merge_weight` (`"2:1"`). Каждый вес
/// 1..3; другое значение — поровну.
(int, int) networkMergeWeights(String? value) {
  final parts = (value ?? '').split(':');
  if (parts.length == 2) {
    final w = int.tryParse(parts[0]);
    final c = int.tryParse(parts[1]);
    if (w != null && c != null && w >= 1 && w <= 3 && c >= 1 && c <= 3) {
      return (w, c);
    }
  }
  return (1, 1);
}

/// Post-step: «Wi-Fi + мобильная сеть одновременно» (var `network_merge`).
///
/// Как в net-merge: соединения раскладываются по двум сетям, одно соединение
/// всегда идёт по одной сети. Каждый подходящий узел `T` (тип из
/// [kNetworkMergeTypes], без `detour`, без своего выбора сети) превращается в
/// две копии — `T@wifi` (`network_type: wifi`) и `T@cellular`
/// (`network_type: cellular`), — а под прежним тегом `T` встаёт `urltest` в
/// режиме `balancer` над ними. Все ссылки на `T` (селекторы, правила, DNS,
/// detour других узлов) остаются как есть и теперь ведут в балансировщик.
///
/// Мёртвая сеть (нет сотовой, Wi-Fi без интернета) выпадает из пула по
/// проверкам группы, трафик идёт по живой.
///
/// Требует `route.auto_detect_interface` (без него ядро не выбирает
/// интерфейс по `network_type`) — иначе шаг не делает ничего и пишет
/// предупреждение. Держать сотовую сеть поднятой при активном Wi-Fi —
/// забота Kotlin (`CellularKeeper`), он узнаёт об этом из самого конфига.
///
/// Возвращает EN-строки для `emitWarnings`.
List<String> applyNetworkMerge(
  Map<String, dynamic> config,
  Map<String, String> vars, {
  WarpAccount? cellularWarp,
  MasqueAccount? cellularMasque,
}) {
  if (vars['network_merge'] != 'true') return const [];
  final route = config['route'];
  if (route is! Map || route['auto_detect_interface'] != true) {
    return const [
      'Wi-Fi + mobile data is off for this build: it needs "Auto-detect '
          'interface" turned on.',
    ];
  }
  final outbounds = config['outbounds'];
  if (outbounds is! List) return const [];

  final usedTags = <String>{
    for (final list in [outbounds, config['endpoints']])
      if (list is List)
        for (final e in list)
          if (e is Map && e['tag'] is String) e['tag'] as String,
  };

  final group = <String, dynamic>{
    'url': vars['urltest_url']?.isNotEmpty == true
        ? vars['urltest_url']
        : 'https://cp.cloudflare.com/generate_204',
    // Короче обычных 15m: выпавшая сеть должна уходить из пула быстро.
    // Проверка — один маленький запрос на каждую сеть.
    'interval': '1m',
    'idle_timeout': '30m',
    'interrupt_exist_connections': false,
    'mode': 'balancer',
    'balancer': <String, dynamic>{
      'pool': 2,
      'pool_tolerance': 0,
      // §210 — «без липкости» только через sentinel: пустой список ядро
      // читает как дефолт `["process","domain"]`. Липкость по домену держала
      // бы многопоточную загрузку с одного сайта на одной сети.
      'sticky_hash': const ['none'],
    },
  };

  final (wifiWeight, cellWeight) = networkMergeWeights(
    vars['network_merge_weight'],
  );
  // Балансировщик `tag` над копиями. Вес — повтором члена: ядро не берёт
  // один тег в группу дважды, поэтому лишний член — `selector` над той же
  // копией (`T@wifi+2` → `T@wifi`). Тег другой, туннель тот же: второй
  // сессии (и второй регистрации WARP) не нужно. Пул — все члены, round-robin
  // по ним даёт долю соединений по весу.
  List<Map<String, dynamic>> balancer(
    String tag,
    String wifiTag,
    String cellTag,
  ) {
    final extra = <Map<String, dynamic>>[];
    final members = <String>[];
    for (final (copy, weight) in [
      (wifiTag, wifiWeight),
      (cellTag, cellWeight),
    ]) {
      members.add(copy);
      for (var i = 2; i <= weight; i++) {
        final alias = '$copy$kNetworkMergeWeightSep$i';
        if (!usedTags.add(alias)) continue;
        members.add(alias);
        extra.add({
          'type': 'selector',
          'tag': alias,
          'outbounds': [copy],
        });
      }
    }
    final g = deepCopyJson(group);
    (g['balancer'] as Map)['pool'] = members.length;
    return [
      ...extra,
      {'type': 'urltest', 'tag': tag, 'outbounds': members, ...g},
    ];
  }

  // Прямой трафик в одну сеть (`network_merge_direct`): `direct` не
  // раздваивается, а предпочитает сеть и уходит в другую, пока первой нет.
  final directPref = switch (vars['network_merge_direct']) {
    'wifi' => ('wifi', 'cellular'),
    'cellular' => ('cellular', 'wifi'),
    _ => null,
  };

  final result = <dynamic>[];
  final splitTunnels = <Map<String, dynamic>>{};
  var merged = 0;
  for (final o in outbounds) {
    if (directPref != null &&
        o is Map<String, dynamic> &&
        o['type'] == 'direct' &&
        _freeToPin(o)) {
      result.add(
        o
          ..['network_strategy'] = 'fallback'
          ..['network_type'] = [directPref.$1]
          ..['fallback_network_type'] = [directPref.$2],
      );
      continue;
    }
    // MASQUE (Cloudflare): копия `@cellular` — на втором аккаунте
    // ([cellularMasque]), по той же причине, что WARP ниже.
    final masque =
        o is Map<String, dynamic> &&
        cellularMasque != null &&
        _masqueSplittable(o, cellularMasque);
    if (o is! Map<String, dynamic> || !(masque || _mergeable(o))) {
      result.add(o);
      continue;
    }
    final tag = o['tag'] as String;
    final wifiTag = '$tag$kNetworkMergeWifiSuffix';
    final cellTag = '$tag$kNetworkMergeCellularSuffix';
    if (usedTags.contains(wifiTag) || usedTags.contains(cellTag)) {
      result.add(o);
      continue;
    }
    usedTags
      ..add(wifiTag)
      ..add(cellTag);
    final wifi = deepCopyJson(o)
      ..['tag'] = wifiTag
      ..['network_type'] = const ['wifi'];
    final cell =
        (masque ? _masqueCellularCopy(o, cellularMasque) : deepCopyJson(o))
          ..['tag'] = cellTag
          ..['network_type'] = const ['cellular'];
    if (masque) {
      splitTunnels
        ..add(wifi)
        ..add(cell);
    }
    result
      ..add(wifi)
      ..add(cell)
      ..addAll(balancer(tag, wifiTag, cellTag));
    merged++;
  }
  // WARP: копия `@cellular` идёт со вторым аккаунтом ([cellularWarp]) —
  // своя сессия у Cloudflare, поэтому туннель можно держать в обеих сетях.
  // Балансировщик — outbound, копии остаются в `endpoints`.
  //
  // Сеть копии задаёт не `network_type` на самом узле, а `detour` на
  // служебный `direct`, привязанный к сети ([kNetworkMergeLinkWifi] /
  // [kNetworkMergeLinkCellular]). WireGuard без `detour` открывает UDP-сокет
  // через `UDPListenerControl` ядра, который к интерфейсу не привязывает:
  // `network_type` на узле молча не действует, и обе копии шли по сети по
  // умолчанию. С `detour` сокет открывается через `ListenPacket` этого
  // `direct`, а там выбор сети по `network_type` работает.
  final endpoints = config['endpoints'];
  final linksFree =
      !usedTags.contains(kNetworkMergeLinkWifi) &&
      !usedTags.contains(kNetworkMergeLinkCellular);
  var warpSplit = false;
  if (cellularWarp != null && endpoints is List && linksFree) {
    final keptEndpoints = <dynamic>[];
    for (final e in endpoints) {
      if (e is! Map<String, dynamic> || !_warpSplittable(e, cellularWarp)) {
        keptEndpoints.add(e);
        continue;
      }
      final tag = e['tag'] as String;
      final wifiTag = '$tag$kNetworkMergeWifiSuffix';
      final cellTag = '$tag$kNetworkMergeCellularSuffix';
      if (usedTags.contains(wifiTag) || usedTags.contains(cellTag)) {
        keptEndpoints.add(e);
        continue;
      }
      usedTags
        ..add(wifiTag)
        ..add(cellTag);
      final wifi = deepCopyJson(e)
        ..['tag'] = wifiTag
        ..['detour'] = kNetworkMergeLinkWifi
        // `listen_port` несовместим с `detour` (контракт wireguard).
        ..remove('listen_port');
      final cell = _warpCellularCopy(e, cellularWarp)
        ..['tag'] = cellTag
        ..['detour'] = kNetworkMergeLinkCellular;
      warpSplit = true;
      keptEndpoints
        ..add(wifi)
        ..add(cell);
      splitTunnels
        ..add(wifi)
        ..add(cell);
      result.addAll(balancer(tag, wifiTag, cellTag));
      merged++;
    }
    config['endpoints'] = keptEndpoints;
  }
  if (warpSplit) {
    result
      ..add(<String, dynamic>{
        'type': 'direct',
        'tag': kNetworkMergeLinkWifi,
        'network_type': const ['wifi'],
      })
      ..add(<String, dynamic>{
        'type': 'direct',
        'tag': kNetworkMergeLinkCellular,
        'network_type': const ['cellular'],
      });
  }
  config['outbounds'] = result;

  final skippedTunnels = [
    for (final list in [config['outbounds'], config['endpoints']])
      if (list is List)
        for (final e in list)
          if (e is Map &&
              _kOneSessionTypes.contains(e['type']) &&
              !splitTunnels.contains(e))
            e,
  ].length;
  return [
    if (merged == 0)
      'Wi-Fi + mobile data: no node can be split across networks.',
    if (skippedTunnels > 0)
      'Wi-Fi + mobile data: $skippedTunnels tunnel node(s) '
          '(WireGuard, AmneziaWG, WARP, MASQUE, OpenVPN, Tailscale) stay on '
          'one network — one key is one session on the server.',
  ];
}

const Set<String> _kOneSessionTypes = {
  'wireguard', // и AmneziaWG, и WARP: тот же тип с полями AWG
  'masque',
  'openvpn-client',
  'openconnect',
  'tailscale',
};

bool _mergeable(Map<String, dynamic> o) {
  if (!kNetworkMergeTypes.contains(o['type'])) return false;
  return _freeToPin(o);
}

/// С тегом, без `detour`, сеть не выбрана самим узлом.
bool _freeToPin(Map<String, dynamic> o) {
  final tag = o['tag'];
  if (tag is! String || tag.isEmpty) return false;
  final detour = o['detour'];
  if (detour is String && detour.isNotEmpty) return false;
  for (final f in _kNetworkPinFields) {
    if (o.containsKey(f)) return false;
  }
  return true;
}

/// Узел WARP: WireGuard-endpoint с одним пиром Cloudflare (публичный ключ
/// пира у всех регистраций WARP один, его и даёт [warp]). Узел уже на ключе
/// второго аккаунта не трогаем: копия с тем же ключом отбирала бы сессию.
bool _warpSplittable(Map<String, dynamic> e, WarpAccount warp) {
  if (e['type'] != 'wireguard' || !_freeToPin(e)) return false;
  if (e['private_key'] == warp.privKey) return false;
  final peers = e['peers'];
  if (peers is! List || peers.length != 1) return false;
  final peer = peers.single;
  return peer is Map && peer['public_key'] == warp.peerPub;
}

/// Копия узла WARP на втором аккаунте: свой ключ и свои адреса в туннеле.
/// Сервер, порт, AWG-поля, MTU — как у узла. `reserved` — client_id первого
/// аккаунта, со вторым ключом он не годится (и §142 его не пишет). Своего
/// `listen_port` у копии нет: две копии не могут слушать один порт.
Map<String, dynamic> _warpCellularCopy(
  Map<String, dynamic> e,
  WarpAccount warp,
) {
  final copy = deepCopyJson(e)
    ..['private_key'] = warp.privKey
    ..remove('listen_port');
  final addrs = copy['address'];
  if (addrs is List) {
    final out = <String>[];
    for (final a in addrs.whereType<String>()) {
      final v6 = a.contains(':');
      final own = v6 ? warp.clientV6 : warp.clientV4;
      if (own.isEmpty) continue;
      out.add('${_bare(own)}${_prefix(a, v6 ? '/128' : '/32')}');
    }
    copy['address'] = out;
  }
  final peers = copy['peers'];
  if (peers is List && peers.isNotEmpty && peers.first is Map) {
    (peers.first as Map).remove('reserved');
  }
  return copy;
}

/// Узел MASQUE Cloudflare WARP: профиль `cloudflare` и свой ключ клиента.
/// Узел уже на ключе второго аккаунта не трогаем (см. [_warpSplittable]).
bool _masqueSplittable(Map<String, dynamic> o, MasqueAccount masque) {
  if (o['type'] != 'masque' || o['profile'] != 'cloudflare') return false;
  if (!_freeToPin(o)) return false;
  final key = o['private_key'];
  return key is String && key.isNotEmpty && key != masque.privKeyDer;
}

/// Копия узла MASQUE на втором аккаунте: свои ключи и адреса в туннеле.
/// Сервер, порт, `vhttp`, TLS, MTU, тайм-ауты — как у узла.
Map<String, dynamic> _masqueCellularCopy(
  Map<String, dynamic> o,
  MasqueAccount masque,
) {
  final copy = deepCopyJson(o)
    ..['private_key'] = masque.privKeyDer
    ..['public_key'] = masque.serverPubDer;
  for (final (field, own, fallback) in [
    ('ip', masque.clientV4, '/32'),
    ('ipv6', masque.clientV6, '/128'),
  ]) {
    final old = copy[field];
    if (own.isEmpty) {
      copy.remove(field);
    } else {
      copy[field] =
          '${_bare(own)}${old is String ? _prefix(old, fallback) : fallback}';
    }
  }
  return copy;
}

String _bare(String addr) => addr.split('/').first;

String _prefix(String cidr, String fallback) {
  final i = cidr.indexOf('/');
  return i < 0 ? fallback : cidr.substring(i);
}
