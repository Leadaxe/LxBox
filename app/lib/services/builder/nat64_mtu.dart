/// MTU узла WARP за шлюзом NAT64 с Detour: шлюз принимает только IPv6, а
/// полный пакет узла с заголовком IPv6 не помещается во внешний туннель WARP
/// (1280). Ядро размер не снижает: туннель, в котором есть IPv6, оно ниже 1280
/// не опускает. Соединение есть, а страницы не открываются.
///
/// Правится только собираемый конфиг, запись узла не меняется.
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../usage_stats/usage_features.dart' show kWarpPeerPublicKey;
import '../warp/nat64_gateway.dart';
import 'handshake_detour.dart' show isMasqueBody;

/// Больше этого пакет во внешний туннель WARP не помещается; у серверов из
/// Get WARP → Auto те же числа записаны сразу.
const kWarpNat64WireguardMtu = 1200;
const kWarpNat64MasqueMtu = 1150;

Nat64Pool _pool = const Nat64Pool();
bool _loaded = false;

/// Шлюзы из `warp_endpoints.json`; до [loadNat64Gateways] — пусто.
Nat64Pool get nat64Gateways => _pool;

Future<Nat64Pool> loadNat64Gateways() async {
  if (_loaded) return _pool;
  try {
    final raw = await rootBundle.loadString('assets/warp_endpoints.json');
    _pool = Nat64Pool.fromJson((jsonDecode(raw) as Map)['nat64']);
    _loaded = true;
  } catch (_) {
    // Файла нет или он битый: размер остаётся как в узле.
  }
  return _pool;
}

bool _hasDetour(Map<String, dynamic> body) {
  final d = body['detour'];
  return d is String && d.isNotEmpty;
}

/// Адрес сервера и предел для узла WARP; `null` — узел не WARP.
({Object? server, int limit})? _warp(Map<String, dynamic> body) {
  if (isMasqueBody(body)) {
    final profile = body['profile'] ?? '';
    return profile == 'cloudflare' || profile == ''
        ? (server: body['server'], limit: kWarpNat64MasqueMtu)
        : null;
  }
  final peers = body['peers'];
  if (body['type'] != 'wireguard' || peers is! List || peers.length != 1) {
    return null;
  }
  final peer = peers.single;
  return peer is Map && peer['public_key'] == kWarpPeerPublicKey
      ? (server: peer['address'], limit: kWarpNat64WireguardMtu)
      : null;
}

/// Есть ли среди [bodies] узел WARP с адресом IPv6 и Detour — только тогда
/// сборке нужен список шлюзов.
bool needsNat64Gateways(Iterable<Map<String, dynamic>> bodies) => bodies.any(
    (b) => _hasDetour(b) && '${_warp(b)?.server ?? ''}'.contains(':'));

/// Снижает `mtu` узла до предела. [detour] — Detour у узла есть, хотя в теле
/// ключа ещё нет (проба ставит его позже).
void fitNat64Mtu(Map<String, dynamic> body, Nat64Pool gateways,
    {bool detour = false}) {
  if (!detour && !_hasDetour(body)) return;
  final warp = _warp(body);
  final server = warp?.server;
  if (warp == null || server is! String || gateways.of(server) == null) return;
  final own = body['mtu'];
  if (own is num && own > 0 && own <= warp.limit) return;
  body['mtu'] = warp.limit;
}
