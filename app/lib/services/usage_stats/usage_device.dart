import '../../vpn/box_vpn_client.dart';

/// Статистика использования — устройство (записи словаря 954–957).
///
/// Значения спрашиваются у Android при сборке отчёта (метод канала
/// `getUsageDeviceFacts`), не на старте. Чего система приложению не отдала,
/// того в ответе нет — и запись не уходит вовсе, а не уходит «выключено».

/// Наименьшая ширина экрана, с которой устройство — планшет (Android
/// `sw600dp`).
const kUsageTabletMinWidthDp = 600;

/// Объём памяти в целых гигабайтах (ГиБ, округление вверх): номинал
/// [advertised] (Android 14+), иначе [total] — доступный системе объём, он
/// меньше номинала на память ядра, поэтому вверх.
int? usageMemoryGb({int? total, int? advertised}) {
  final bytes = (advertised != null && advertised > 0) ? advertised : total;
  if (bytes == null || bytes <= 0) return null;
  const gib = 1024 * 1024 * 1024;
  return (bytes + gib - 1) ~/ gib;
}

/// Сырые значения записей 954–957 из ответа канала [facts].
Map<int, num> usageDeviceFeatures(Map<String, Object?>? facts) {
  final out = <int, num>{};
  if (facts == null) return out;
  final tv = facts['tv'];
  final sw = facts['smallestWidthDp'];
  if (tv == true) {
    out[954] = 2;
  } else if (sw is int && sw > 0) {
    out[954] = sw >= kUsageTabletMinWidthDp ? 1 : 0;
  }
  final total = facts['memTotal'];
  final adv = facts['memAdvertised'];
  final gb = usageMemoryGb(
    total: total is int ? total : null,
    advertised: adv is int ? adv : null,
  );
  if (gb != null) out[955] = gb;
  final battery = facts['batteryUnrestricted'];
  if (battery is bool) out[956] = battery ? 1 : 0;
  final alwaysOn = facts['alwaysOn'];
  if (alwaysOn is bool) out[957] = alwaysOn ? 1 : 0;
  return out;
}

/// Ответ канала; `null` — канала нет (юнит-тесты) или он не ответил.
Future<Map<String, Object?>?> readUsageDeviceFacts() async {
  try {
    return await BoxVpnClient().getUsageDeviceFacts();
  } catch (_) {
    return null;
  }
}
