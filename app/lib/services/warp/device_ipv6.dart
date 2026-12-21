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

import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../app_log.dart';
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

/// Проверка IPv6 устройства для выбора адреса сервера WARP.
abstract final class DeviceIpv6 {
  @visibleForTesting
  static DeviceInterfaceLister lister = _listInterfaces;

  static Future<List<DeviceInterface>> _listInterfaces() async => [
        for (final i in await NetworkInterface.list(
            includeLoopback: false, type: InternetAddressType.IPv6))
          (name: i.name, addresses: i.addresses),
      ];

  /// true — IPv6-адрес сервера WARP можно брать; ошибка — false (IPv4).
  static Future<bool> available() async {
    try {
      return hasGlobalIpv6OutsideTunnel(
        await lister(),
        tunName: await SettingsStorage.getVar('tun_name', 'lxbox'),
        tunAddress6: await SettingsStorage.getVar('tun_address6', ''),
      );
    } catch (e) {
      AppLog.I.warning('warp: device IPv6 check failed, IPv4 used: $e');
      return false;
    }
  }
}
