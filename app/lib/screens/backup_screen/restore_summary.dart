import '../../services/backup_service.dart';
import '../../services/l10n/count_label.dart';
import '../../services/l10n/locale_controller.dart';

/// §607 — итог восстановления бэкапа одной строкой: экран Backup и
/// восстановление с главного экрана показывают одно и то же (раньше — два
/// разных набора непереведённых литералов, а главный экран молчал об
/// ошибках).
///
/// [fetchingSubscriptions] — восстановление с главного экрана сразу
/// перекачивает подписки; строка говорит об этом.
String restoreSummaryText(
  BackupApplyResult apply, {
  bool fetchingSubscriptions = false,
}) {
  final parts = <String>[
    if (apply.serverListsApplied > 0)
      countLabel(
          apply.serverListsApplied,
          getLocalText.plural("%d server lists", apply.serverListsApplied),
          getLocalText.s("1 server list")),
    if (apply.routingApplied > 0)
      countLabel(
          apply.routingApplied,
          getLocalText.plural("routing (%d rules)", apply.routingApplied),
          getLocalText.s("routing (1 rule)")),
    if (apply.appSettingsApplied > 0)
      countLabel(
          apply.appSettingsApplied,
          getLocalText.plural("%d app settings", apply.appSettingsApplied),
          getLocalText.s("1 app setting")),
    if (apply.debugConfigApplied > 0) getLocalText.s("debug config"),
    if (apply.vpnSettingsApplied > 0)
      countLabel(
          apply.vpnSettingsApplied,
          getLocalText.plural("%d VPN settings", apply.vpnSettingsApplied),
          getLocalText.s("1 VPN setting")),
  ];
  // §633 — Merge: сколько добавлено и сколько уже было (осталось вашим).
  final out = StringBuffer(
    apply.merged
        ? getLocalText.s("Merged: %1\$d added, %2\$d already here",
            apply.totalApplied, apply.mergeKept)
        : parts.isEmpty
            ? getLocalText.s("Nothing imported")
            : getLocalText.s("Imported: %s", parts.join(', ')),
  );
  if (fetchingSubscriptions && apply.totalApplied > 0) {
    out.write(' · ${getLocalText.s("fetching subscriptions…")}');
  }
  if (apply.hasErrors) {
    final n = apply.errors.length;
    out.write(' · ${countLabel(n, getLocalText.plural("%d errors", n), getLocalText.s("1 error"))}');
  }
  // §159 — allowlist отбросил неизвестные/чужеродные ключи; 031F — сюда же
  // настройки, чьё значение не из списка.
  final notApplied = apply.settingsNotApplied;
  if (notApplied > 0) {
    out.write(
      ' · ${countLabel(notApplied, getLocalText.plural("%d settings not applied", notApplied), getLocalText.s("1 setting not applied"))}',
    );
  }
  return out.toString();
}

/// Применилась ли хоть одна категория — есть ли смысл предлагать рестарт.
bool restoreAppliedAnything(BackupApplyResult apply) =>
    apply.serverListsApplied > 0 ||
    apply.routingApplied > 0 ||
    apply.appSettingsApplied > 0 ||
    apply.debugConfigApplied > 0 ||
    apply.vpnSettingsApplied > 0;
