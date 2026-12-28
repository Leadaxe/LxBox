import 'dart:io' show Platform;

import 'package:package_info_plus/package_info_plus.dart';

import '../../../vpn/box_vpn_client.dart';
import '../../device_facts.dart';
import '../context.dart';
import '../transport/request.dart';
import '../transport/response.dart';

/// `GET /device` — метаданные устройства и приложения (§031).
///
/// Баг-репорты без этого — гадание: "у меня не работает" зависит от
/// версии ОС, ABI, battery-opt и network type. Этот endpoint даёт
/// полный снимок окружения в одном запросе.
Future<DebugResponse> deviceHandler(
  DebugRequest req,
  DebugContext ctx,
) async {
  final facts = await readDeviceFacts();
  final pkg = await PackageInfo.fromPlatform();
  final vpn = BoxVpnClient();
  final uptime = ctx.now().difference(ctx.appStartedAt).inSeconds;

  return JsonResponse({
    'android_version': facts['android_version'],
    'sdk_int': facts['sdk_int'],
    'manufacturer': facts['manufacturer'],
    'model': facts['model'],
    'device': facts['device'],
    'abi': facts['abi'],
    'app_version': pkg.version,
    'app_build': int.tryParse(pkg.buildNumber) ?? 0,
    'core_version': facts['core_version'],
    'package_name': pkg.packageName,
    'locale': Platform.localeName,
    'timezone': ctx.now().timeZoneName,
    'is_ignoring_battery_optimizations': facts['is_ignoring_battery_optimizations'],
    'network_type': facts['network_type'],
    'permissions': await vpn
        .getPermissionFacts()
        .catchError((_) => const <String, bool>{}),
    'uptime_seconds': uptime,
  });
}
