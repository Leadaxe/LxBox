/// Есть ли у устройства IPv6 для адреса сервера WARP.
///
/// Галка Enable IPv6 с умолчанием «включено» говорит только об адресе
/// туннеля, а не о сети устройства: случайный IPv6-адрес сервера WARP на
/// сети без IPv6 мёртв. Поэтому IPv6-адрес сервера разрешён, только когда
/// хотя бы у одного сетевого интерфейса устройства, кроме туннеля, есть
/// глобальный IPv6-адрес (`2000::/3`). Проверяется в момент выбора адреса
/// сервера (создание или пересоздание узла WARP, посев сканера), не при
/// сборке конфига; уже выбранный адрес при смене сети не пересматривается.
/// Ошибка определения — IPv4.
library;

import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../app_log.dart';
import '../../vpn/box_vpn_client.dart';
import '../settings_storage.dart';

/// Интерфейс устройства: имя и адреса.
typedef DeviceInterface = ({String name, List<InternetAddress> addresses});

/// Список интерфейсов устройства (в тестах подменяется).
typedef DeviceInterfaceLister = Future<List<DeviceInterface>> Function();

/// Адрес [a] — глобальный IPv6 (`2000::/3`).
bool isGlobalIpv6(InternetAddress a) =>
    a.type == InternetAddressType.IPv6 && (a.rawAddress[0] & 0xE0) == 0x20;

/// Есть ли среди [interfaces] интерфейс, кроме туннеля, с глобальным
/// IPv6-адресом. Туннель — интерфейс с именем [tunName] или с адресом
/// туннеля [tunAddress6] (CIDR, сравнивается адрес без префикса).
bool hasGlobalIpv6OutsideTunnel(
  List<DeviceInterface> interfaces, {
  required String tunName,
  String tunAddress6 = '',
}) {
  final tunIp = tunAddress6.split('/').first.trim();
  final tun = tunIp.isEmpty ? null : InternetAddress.tryParse(tunIp);
  for (final i in interfaces) {
    if (tunName.isNotEmpty && i.name == tunName) continue;
    if (tun != null && i.addresses.any((a) => a == tun)) continue;
    if (i.addresses.any(isGlobalIpv6)) return true;
  }
  return false;
}

/// IPv6 в сети, которой телефон пользуется сейчас, мимо VPN: [networks] —
/// ответ `getNetworkFacts`. Сеть берётся основная; пока основной считается
/// VPN — проверенная сеть под ним. `null` — подходящей сети в ответе нет.
bool? currentNetworkHasIpv6(List<Map<String, Object?>> networks) {
  final real = [
    for (final n in networks)
      if (n['type'] != 'vpn' && n['internet'] == true) n,
  ];
  if (real.isEmpty) return null;
  final net = real.where((n) => n['default'] == true).firstOrNull ??
      real.where((n) => n['validated'] == true && n['type'] == 'wifi').firstOrNull ??
      real.where((n) => n['validated'] == true).firstOrNull ??
      real.first;
  final routes = net['default_routes'];
  final addresses = net['addresses'];
  return routes is Map &&
      routes.containsKey('ipv6') &&
      addresses is List &&
      addresses.any((a) {
        final ip = InternetAddress.tryParse('$a'.split('/').first);
        return ip != null && isGlobalIpv6(ip);
      });
}

/// Проверка IPv6 устройства для выбора адреса сервера WARP.
abstract final class DeviceIpv6 {
  @visibleForTesting
  static DeviceInterfaceLister lister = _listInterfaces;

  static Future<List<DeviceInterface>> _listInterfaces() async => [
        for (final i in await NetworkInterface.list(
            includeLoopback: false, type: InternetAddressType.IPv6))
          (name: i.name, addresses: i.addresses),
      ];

  @visibleForTesting
  static Future<List<Map<String, Object?>>> Function() networks =
      () => BoxVpnClient().getNetworkFacts();

  /// Смены сети (в тестах подменяется).
  @visibleForTesting
  static Stream<Object?> Function() changes =
      () => Connectivity().onConnectivityChanged;

  /// Есть ли IPv6 в текущей сети телефона, без нашего VPN; `null` — узнать не
  /// удалось.
  static Future<bool?> onCurrentNetwork() async {
    try {
      final v = currentNetworkHasIpv6(await networks());
      if (v != null) return v;
    } catch (e) {
      AppLog.I.warning('warp: network facts unavailable: $e');
    }
    return _outsideTunnel();
  }

  /// true — IPv6-адрес сервера WARP можно брать; ошибка — false (IPv4).
  static Future<bool> available() async => await _outsideTunnel() ?? false;

  static Future<bool?> _outsideTunnel() async {
    try {
      return hasGlobalIpv6OutsideTunnel(
        await lister(),
        tunName: await SettingsStorage.getVar('tun_name', 'lxbox'),
        tunAddress6: await SettingsStorage.getVar('tun_address6', ''),
      );
    } catch (e) {
      AppLog.I.warning('warp: device IPv6 check failed, IPv4 used: $e');
      return null;
    }
  }
}

/// IPv6 в сети телефона для экрана: обновляется при смене сети и при возврате
/// в приложение. `null` — ещё не проверено или узнать не удалось.
class Ipv6Watch extends ValueNotifier<bool?> {
  Ipv6Watch() : super(null);

  StreamSubscription<Object?>? _sub;
  AppLifecycleListener? _resume;
  Future<void>? _first;
  bool _gone = false;

  /// Начать следить; повторный вызов ждёт ту же первую проверку.
  Future<void> start() => _first ??= () {
        _sub = DeviceIpv6.changes().listen((_) => unawaited(_check()));
        _resume = AppLifecycleListener(onResume: () => unawaited(_check()));
        return _check();
      }();

  Future<void> _check() async {
    final v = await DeviceIpv6.onCurrentNetwork();
    if (!_gone) value = v;
  }

  @override
  void dispose() {
    _gone = true;
    unawaited(_sub?.cancel());
    _resume?.dispose();
    super.dispose();
  }
}
