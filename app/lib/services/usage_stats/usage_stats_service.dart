import 'dart:convert';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:package_info_plus/package_info_plus.dart';

import '../../models/server_list.dart';
import '../community_servers_loader.dart';
import '../debug/debug_registry.dart';
import '../install_source.dart';
import '../l10n/locale_controller.dart';
import '../settings_storage.dart';
import '../usage_region.dart';
import '../version_info.dart';
import '../workspaces/workspace_store.dart';
import 'usage_counters.dart';
import 'usage_cpu.dart';
import 'usage_device.dart';
import 'usage_dictionary.dart';
import 'usage_events.dart';
import 'usage_features.dart';
import 'usage_formats.dart';
import 'usage_report.dart';

/// Статистика использования — то, что ушло бы сейчас: отчёт и его
/// расшифровка по словарю. В этом этапе ничего не отправляется.
class UsageStatsView {
  const UsageStatsView({
    required this.report,
    required this.lines,
    required this.hasFullDays,
  });

  /// Отчёт ровно в том виде, в каком он уйдёт.
  final Map<String, Object?> report;

  /// Расшифровка `f`: «Auto groups: Fastest — one».
  final List<String> lines;

  /// Есть хотя бы одни полные сутки счёта.
  final bool hasFullDays;

  String get json => const JsonEncoder.withIndent('  ').convert(report);
}

/// Подпись значения записи для экрана.
String usageValueLabel(UsageEntry e, num v) {
  for (final x in e.values) {
    if (x.code == v) return x.label;
  }
  switch (e.type) {
    case UsageEntryType.bucket:
      final step = e.step;
      if (step != null) {
        if (e.max != null && v >= e.max!) return 'more than ${e.max! - 1}';
        return '$v–${v + step - 1}';
      }
      return '$v';
    case UsageEntryType.rate:
      // Имя записи уже кончается на «per day» — второй раз не повторять.
      return e.name.endsWith('per day') ? '$v' : '$v per day';
    case UsageEntryType.share:
      return '${(v * 100).round()} %';
    default:
      return '$v';
  }
}

/// Расшифровка поля `f` отчёта по словарю.
List<String> describeUsageFeatures(
  UsageDictionary dictionary,
  Map<String, num> f,
) =>
    [
      for (final e in f.entries)
        if (dictionary[int.parse(e.key)] case final entry?)
          '${entry.name} — ${usageValueLabel(entry, e.value)}',
    ];

/// [days] — период, уже сведённый отправкой (окно и отправленные сутки
/// учтены); [id] и [re] — идентичность отчёта (`usage_sender.dart`).
Future<UsageStatsView> buildUsageStatsView(
    {DateTime? now, List<UsageDay>? days, String? id, bool re = false}) async {
  final at = now ?? DateTime.now();
  final dictionary = await UsageDictionary.load();
  final files = await UsageCounterFiles.locate();
  days ??= files == null ? const <UsageDay>[] : await files.read(at);

  final doc = await SettingsStorage.dumpCache();
  final template = jsonDecode(
          await rootBundle.loadString('assets/wizard_template.json'))
      as Map<String, dynamic>;
  // Живые списки знают узлы подписок (в файле настроек их нет).
  final live = DebugRegistry.I.sub;
  final List<ServerList>? liveLists =
      live?.entries.map((e) => e.list).toList();
  var workspaces = 0;
  try {
    final names = (await WorkspaceStore.I.readManifest()).names;
    if (names.length > 1) workspaces = names.length;
  } catch (_) {}
  final features = collectSettingsFeatures(
    doc: doc,
    dictionary: dictionary,
    template: template,
    liveLists: liveLists,
    workspaces: workspaces,
  );
  // Подписки активного пространства: вид ответа (701–704, 706, 707) по ID — только у
  // обновлявшихся после этой версии; публичный список (705) — по адресу.
  final subs = (liveLists ?? SettingsStorage.serverListsOf(doc))
      .whereType<SubscriptionServers>()
      .toList();
  await pruneSubscriptionFormats();
  final formats =
      await (await UsageFormatStore.locate())?.read() ?? const <String, String>{};
  final fromSubs = subscriptionFormatFeatures(formats, subs.map((s) => s.id));
  // Тип панели (720–723) — рядом с видом ответа.
  features.addAll(subscriptionPanelFeatures(formats, subs.map((s) => s.id)));
  // 706 уже знает серверы из файла WireGuard; подписка с таким ответом — тоже.
  final wg = (features[706] ?? 0) == 1 || fromSubs[706] == 1;
  features
    ..addAll(fromSubs)
    ..[706] = wg ? 1 : 0;
  features[705] = usagePublicListInUse(subs.map((s) => s.url),
      [...kUsagePublicListSources, ...CommunityServersLoader.loadedSources]);
  // Устройство (954–957): спрашивается у Android сейчас, не на старте.
  // Тот же ответ даёт язык и регион телефона для шапки.
  final deviceFacts = await readUsageDeviceFacts();
  features.addAll(usageDeviceFeatures(deviceFacts));
  final phone = usageSystemLocale(deviceFacts);
  // Этап 2: события по полным суткам периода (частоты), доли времени по
  // виду сети, последние значения окна и «один раз» новичка.
  if (files != null) {
    final texts = [
      for (final name in kUsageEventFiles) await files.readText(name) ?? '',
    ];
    for (final e in usageEventRates(texts, days).entries) {
      if (dictionary[e.key]?.type == UsageEntryType.rate) features[e.key] = e.value;
    }
    features.addAll(usageNetworkShares(days));
    features.addAll(usageCpuFeatures(
      service: await files.readText(kUsageAliveFile),
      window: await files.readText(kUsageWindowCpuFile),
      days: days,
    ));
    final state = parseUsageState(await files.readText(kUsageStateFile) ?? '');
    features.addAll(usageStateFeatures(state));
    features.addAll(usageOnceFeatures(
      newbie: await files.readText(kUsageNewbieFile),
      firstStart: await files.readText(kUsageFirstStartFile),
      state: state,
    ));
  }

  var sdk = 0;
  try {
    sdk = (await DeviceInfoPlugin().androidInfo).version.sdkInt;
  } catch (_) {}
  DateTime? installed;
  try {
    installed = (await PackageInfo.fromPlatform()).installTime;
  } catch (_) {}

  final built = buildUsageReport(
    dictionary: dictionary,
    context: UsageReportContext(
      version: VersionInfo.I.version,
      channel: InstallSourceResolver.current.name,
      sdk: sdk,
      lang: LocaleController.I.effectiveTag,
      sysLang: phone.lang,
      region: phone.region,
      appRegion: usageAppRegion(await UsageRegion.effective()),
      installed: installed,
      asOf: at,
    ),
    days: days,
    features: features,
  );
  final report = <String, Object?>{
    for (final e in built.entries) ...{
      e.key: e.value,
      if (e.key == 'p' && id != null) 'id': id,
      if (e.key == 'p' && id != null && re) 're': 1,
    },
  };
  return UsageStatsView(
    report: report,
    lines: describeUsageFeatures(
        dictionary, (report['f'] as Map).cast<String, num>()),
    hasFullDays: days.isNotEmpty,
  );
}
