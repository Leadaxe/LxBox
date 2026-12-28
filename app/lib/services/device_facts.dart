import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';

import '../vpn/box_vpn_client.dart';

/// Телефон: железо, Android, ядро, сеть и батарея. Общее у `GET /device` и
/// письма в чат «L×Box».
Future<Map<String, Object?>> readDeviceFacts() async {
  final info = DeviceInfoPlugin();
  final vpn = BoxVpnClient();
  final connectivity = Connectivity();

  String androidVersion = '';
  int sdkInt = 0;
  String manufacturer = '';
  String model = '';
  String device = '';
  String abi = '';

  if (Platform.isAndroid) {
    final a = await info.androidInfo;
    androidVersion = a.version.release;
    sdkInt = a.version.sdkInt;
    manufacturer = a.manufacturer;
    model = a.model;
    device = a.device;
    abi = a.supportedAbis.isNotEmpty ? a.supportedAbis.first : '';
  }

  final batteryOk = await vpn.isIgnoringBatteryOptimizations().catchError(
        (_) => false,
      );
  // Версия ядра (libbox / sing-box-lx) — что РЕАЛЬНО вкомпилировано в APK,
  // не пин в libbox.version. Пусто на timeout/ошибку → caller рендерит unknown.
  final coreVersion = await vpn.getCoreVersion().catchError((_) => '');
  final connResults = await connectivity.checkConnectivity();
  final networkType = _networkLabel(connResults);

  return {
    'android_version': androidVersion,
    'sdk_int': sdkInt,
    'manufacturer': manufacturer,
    'model': model,
    'device': device,
    'abi': abi,
    'core_version': coreVersion,
    'is_ignoring_battery_optimizations': batteryOk,
    'network_type': networkType,
  };
}

String _networkLabel(List<ConnectivityResult> results) {
  if (results.isEmpty || results.contains(ConnectivityResult.none)) {
    return 'none';
  }
  // Приоритет: vpn > ethernet > wifi > mobile > bluetooth > other
  if (results.contains(ConnectivityResult.vpn)) return 'vpn';
  if (results.contains(ConnectivityResult.ethernet)) return 'ethernet';
  if (results.contains(ConnectivityResult.wifi)) return 'wifi';
  if (results.contains(ConnectivityResult.mobile)) return 'cellular';
  if (results.contains(ConnectivityResult.bluetooth)) return 'bluetooth';
  return 'other';
}
