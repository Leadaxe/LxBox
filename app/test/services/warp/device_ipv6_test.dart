import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/warp/device_ipv6.dart';

/// IPv6-адрес сервера WARP разрешён по сети устройства, а не по галке
/// Enable IPv6: глобальный IPv6 (2000::/3) на интерфейсе, кроме туннеля.
void main() {
  DeviceInterface i(String name, List<String> ips) =>
      (name: name, addresses: [for (final a in ips) InternetAddress(a)]);

  test('глобальный IPv6 на wlan0 → можно', () {
    expect(
        hasGlobalIpv6OutsideTunnel([
          i('wlan0', ['192.168.1.5', '2a02:6b8::1'])
        ], tunName: 'lxbox'),
        isTrue);
  });

  test('только link-local и ULA → нельзя', () {
    expect(
        hasGlobalIpv6OutsideTunnel([
          i('wlan0', ['fe80::1', 'fd00::5'])
        ], tunName: 'lxbox'),
        isFalse);
  });

  test('глобальный IPv6 только у туннеля (по имени или по адресу) → нельзя',
      () {
    expect(
        hasGlobalIpv6OutsideTunnel([
          i('lxbox', ['2001:db8::1']),
          i('wlan0', ['10.0.0.2']),
        ], tunName: 'lxbox'),
        isFalse);
    expect(
        hasGlobalIpv6OutsideTunnel([
          i('tun9', ['2001:db8::2'])
        ], tunName: 'lxbox', tunAddress6: '2001:db8::2/126'),
        isFalse);
  });

  test('ошибка определения → IPv4', () async {
    final saved = DeviceIpv6.lister;
    DeviceIpv6.lister = () async => throw const SocketException('no');
    addTearDown(() => DeviceIpv6.lister = saved);
    TestWidgetsFlutterBinding.ensureInitialized();
    expect(await DeviceIpv6.available(), isFalse);
  });
}
