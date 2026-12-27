import '../app_log.dart';
import '../device_facts.dart';
import '../usage_stats/usage_sender.dart';

const _kDeviceKeys = [
  'manufacturer',
  'model',
  'android_version',
  'abi',
  'core_version',
  'network_type',
  'is_ignoring_battery_optimizations',
];

/// Из сводки статистики с письмом не уходит: номер — он связал бы с человеком
/// его прежние анонимные сводки, и даты — по ним сводка узнаётся точнее всего.
const _kNotWithLetter = {'id', 're', 'inst', 'from', 'to', 'act'};

/// Что уходит вместе с письмом в чат «L×Box»: телефон и сводка использования
/// (решение владельца 27.12.2026; описано в политике). Чего узнать не удалось,
/// того в письме нет: само письмо от этого не зависит.
Future<Map<String, Object?>> readLetterDetails() async {
  final (device, stats) = await (
    _orNull('device', readDeviceFacts),
    _orNull('summary',
        () async => (await buildCurrentUsageStatsView()).report),
  ).wait;
  return letterDetails(device: device, stats: stats);
}

Map<String, Object?> letterDetails(
    {Map<String, Object?>? device, Map<String, Object?>? stats}) {
  final phone = {
    for (final k in _kDeviceKeys)
      if (device?[k] case final v? when v != '') k: v,
  };
  return {
    if (phone.isNotEmpty) 'device': phone,
    if (stats != null)
      'stats': {
        for (final e in stats.entries)
          if (!_kNotWithLetter.contains(e.key)) e.key: e.value,
      },
  };
}

Future<Map<String, Object?>?> _orNull(
    String what, Future<Map<String, Object?>> Function() read) async {
  try {
    return await read().timeout(const Duration(seconds: 3));
  } catch (e) {
    AppLog.I.warning('[ai-chat] no $what in a letter: ${e.runtimeType}');
    return null;
  }
}
