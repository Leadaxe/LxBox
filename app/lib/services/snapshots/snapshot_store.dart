import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';

import '../../vpn/box_vpn_client.dart';
import '../app_log.dart';
import '../config_dirty_check.dart';
import '../pending_group_picks.dart';
import '../tailscale_state/state_store.dart';
import '../version_info.dart';
import '../workspaces/workspace_store.dart';

/// Что записано рядом с файлами снапшота. Снапшот есть, только если этот файл
/// цел: он снимается первым и пишется последним.
final class SnapshotInfo {
  const SnapshotInfo({
    required this.name,
    required this.savedAt,
    required this.workspace,
    required this.vpnUp,
    required this.dirty,
    required this.appVersion,
    required this.picks,
    required this.pending,
    required this.hasConfig,
  });

  final String name;
  final DateTime savedAt;

  /// Пространство, чьи настройки сняты.
  final String workspace;
  final bool vpnUp;

  /// Настройки уже тогда были новее конфига.
  final bool dirty;
  final String appVersion;

  /// Выбор в ручных группах у работавшего ядра: группа → член.
  final Map<String, String> picks;

  /// Файл ждущих выборов ([PendingGroupPicks]) как есть.
  final Map<String, Object?>? pending;
  final bool hasConfig;

  SnapshotInfo withPicks(Map<String, String> picks) => SnapshotInfo(
        name: name,
        savedAt: savedAt,
        workspace: workspace,
        vpnUp: vpnUp,
        dirty: dirty,
        appVersion: appVersion,
        picks: picks,
        pending: pending,
        hasConfig: hasConfig,
      );

  Map<String, Object?> toJson() => {
        'v': 1,
        'name': name,
        'saved_at': savedAt.toUtc().toIso8601String(),
        'workspace': workspace,
        'vpn_up': vpnUp,
        'dirty': dirty,
        'app_version': appVersion,
        'picks': picks,
        'pending': pending,
        'has_config': hasConfig,
      };

  static SnapshotInfo? fromJson(Object? j) {
    if (j is! Map || j['v'] != 1) return null;
    final name = j['name'], workspace = j['workspace'];
    final at = DateTime.tryParse('${j['saved_at']}');
    if (name is! String || workspace is! String || at == null) return null;
    return SnapshotInfo(
      name: name,
      savedAt: at.toLocal(),
      workspace: workspace,
      vpnUp: j['vpn_up'] == true,
      dirty: j['dirty'] == true,
      appVersion: '${j['app_version'] ?? ''}',
      picks: {
        if (j['picks'] case final Map m)
          for (final e in m.entries) '${e.key}': '${e.value}',
      },
      pending: j['pending'] is Map
          ? (j['pending'] as Map).cast<String, Object?>()
          : null,
      hasConfig: j['has_config'] == true,
    );
  }
}

/// Незаконченное восстановление. Файлы ([files]) кладутся заново целиком;
/// дальше остаётся VPN.
final class SnapshotJournal {
  const SnapshotJournal(this.name, {required this.files, required this.at});
  final String name;
  final bool files;
  final DateTime at;
}

/// Файлы снапшотов: `no_backup/snapshots/<имя>/` — в бэкап телефона не уходят,
/// в Workspaces не видны. Состав — слот Workspaces ([WorkspaceStore]), собранный
/// конфиг ядра и записи его сборки.
class SnapshotStore {
  SnapshotStore._();
  static final SnapshotStore I = SnapshotStore._();

  static const _infoName = 'snapshot.json';
  static const _journalName = 'restoring.json';
  static const _configName = 'singbox_config.json';
  static const _recordsName = 'last_build_records.json';

  /// Тестам: зовётся после каждого шага восстановления. Бросок — процесс убит
  /// в этой точке.
  @visibleForTesting
  Future<void> Function(String step)? debugAfterStep;

  int _tmpSeq = 0;

  Future<Directory> root() async => Directory(
      '${(await getApplicationSupportDirectory()).parent.path}/no_backup/snapshots');

  Future<Directory> _dir(String name) async =>
      Directory('${(await root()).path}/$name');

  Future<SnapshotInfo?> read(String name) async {
    if (WorkspaceStore.validateName(name) != null) return null;
    final f = File('${(await _dir(name)).path}/$_infoName');
    try {
      if (!await f.exists()) return null;
      return SnapshotInfo.fromJson(jsonDecode(await f.readAsString()));
    } catch (e) {
      AppLog.I.warning('snapshot "$name": unreadable: ${e.runtimeType}');
      return null;
    }
  }

  Future<List<SnapshotInfo>> list() async {
    final dir = await root();
    if (!await dir.exists()) return const [];
    final out = <SnapshotInfo>[];
    await for (final e in dir.list(followLinks: false)) {
      if (e is! Directory) continue;
      final i = await read(e.path.substring(dir.path.length + 1));
      if (i != null) out.add(i);
    }
    return out..sort((a, b) => a.savedAt.compareTo(b.savedAt));
  }

  Future<int> sizeBytes(String name) async {
    var total = 0;
    final dir = await _dir(name);
    if (!await dir.exists()) return 0;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File) total += await e.length();
    }
    return total;
  }

  /// Снять снапшот; прежний с этим именем заменяется. Настройки уже сброшены
  /// на диск.
  Future<SnapshotInfo> take(
    String name, {
    required bool vpnUp,
    required bool dirty,
    required Map<String, String> picks,
  }) =>
      WorkspaceStore.I.exclusive(() async {
        final dir = await _dir(name);
        final info = File('${dir.path}/$_infoName');
        if (await info.exists()) await info.delete();
        await WorkspaceStore.I.copySceneTo(dir);
        final configDir = await ConfigDirtyCheck.configDir();
        final hasConfig = await _copyFile(
            File('${configDir.path}/$_configName'),
            File('${dir.path}/$_configName'));
        await _copyFile(File('${configDir.path}/$_recordsName'),
            File('${dir.path}/$_recordsName'));
        final m = await WorkspaceStore.I.readManifest();
        await _tailscale((root) => TailscaleStateStore.I.forkSlot(
            root: root,
            from: m.current,
            to: '${TailscaleStateStore.snapshotPrefix}$name',
            slotNames: m.names));
        final s = SnapshotInfo(
          name: name,
          savedAt: DateTime.now(),
          workspace: m.current,
          vpnUp: vpnUp,
          dirty: dirty,
          appVersion: VersionInfo.I.version,
          picks: picks,
          pending: await PendingGroupPicks.exportState(),
          hasConfig: hasConfig,
        );
        await _write(info, jsonEncode(s.toJson()));
        return s;
      });

  /// Дописать выбор групп, узнанный после снятия; узнанный раньше главнее.
  Future<void> addPicks(String name, Map<String, String> picks) =>
      WorkspaceStore.I.exclusive(() async {
        final s = await read(name);
        if (s == null) return;
        await _write(File('${(await _dir(name)).path}/$_infoName'),
            jsonEncode(s.withPicks({...picks, ...s.picks}).toJson()));
      });

  /// Член группы [group] по умолчанию в конфиге снапшота; `null` — нет.
  Future<String?> defaultOf(String name, String group) async {
    try {
      final j = jsonDecode(
          await File('${(await _dir(name)).path}/$_configName').readAsString());
      for (final o in (j as Map)['outbounds'] as List) {
        if (o is Map && o['tag'] == group && o['default'] is String) {
          return o['default'] as String;
        }
      }
    } catch (_) {
      // Конфига нет или он без этой группы.
    }
    return null;
  }

  Future<bool> delete(String name) => WorkspaceStore.I.exclusive(() async {
        final dir = await _dir(name);
        if (!await dir.exists()) return false;
        final info = File('${dir.path}/$_infoName');
        if (await info.exists()) await info.delete();
        await dir.delete(recursive: true);
        final m = await WorkspaceStore.I.readManifest();
        await _tailscale((root) => TailscaleStateStore.I.dropSlot(
            root: root,
            name: '${TailscaleStateStore.snapshotPrefix}$name',
            slotNames: m.names));
        return true;
      });

  /// Положить файлы [s] на сцену. Журнал пишется до первого файла: убитый
  /// процесс доведёт [recover]. Ответ — отстал ли конфиг от настроек.
  Future<bool> copyBack(SnapshotInfo s) => WorkspaceStore.I.exclusive(() async {
        final from = (await WorkspaceStore.I.readManifest()).current;
        await _writeJournal(s.name, files: true);
        try {
          return await _copyBack(s);
        } catch (_) {
          // Процесс жив: человек продолжит работу, и доводка на следующем
          // запуске стёрла бы его правки. Повторит он сам.
          try {
            await WorkspaceStore.I.backTo(from);
          } catch (e) {
            AppLog.I.error('snapshot "${s.name}": scene of "$from" not '
                'returned: $e');
          }
          await clearJournal();
          rethrow;
        }
      });

  Future<bool> _copyBack(SnapshotInfo s) async {
    final dir = await _dir(s.name);
    await WorkspaceStore.I.leaveFor(s.workspace);
    await debugAfterStep?.call('workspace');
    await WorkspaceStore.I.copyToScene(dir);
    await debugAfterStep?.call('scene');
    // Личности Tailscale — до первой сборки новых контроллеров: узлу без
    // записи она выдала бы пустой каталог, и он попросил бы вход.
    final m = await WorkspaceStore.I.readManifest();
    await _tailscale((root) => TailscaleStateStore.I.forkSlot(
        root: root,
        from: '${TailscaleStateStore.snapshotPrefix}${s.name}',
        to: s.workspace,
        slotNames: m.names,
        deleteUnused: false));
    final configDir = await ConfigDirtyCheck.configDir();
    // Конфиг другой версии приложения ядро могло бы не принять.
    var dirty = s.dirty || s.appVersion != VersionInfo.I.version;
    if (s.hasConfig) {
      final text = await File('${dir.path}/$_configName').readAsString();
      if (!await BoxVpnClient().saveConfig(text)) {
        AppLog.I.warning('snapshot "${s.name}": config not saved, rebuilding');
        dirty = true;
      }
    } else {
      dirty = true;
    }
    await debugAfterStep?.call('config');
    await _copyFile(File('${dir.path}/$_recordsName'),
        File('${configDir.path}/$_recordsName'));
    await PendingGroupPicks.restoreState(s.pending,
        picks: s.picks, workspace: s.workspace);
    if (dirty) {
      // Процесс может умереть до пересборки: сравнение времени файлов на
      // следующем старте должно сказать «конфиг устарел» (точность — секунда).
      final f = File('${configDir.path}/$_configName');
      if (await f.exists()) {
        await f.setLastModified(
            DateTime.now().subtract(const Duration(seconds: 2)));
      }
    }
    await debugAfterStep?.call('picks');
    await _writeJournal(s.name, files: false);
    return dirty;
  }

  /// На старте, до первого чтения настроек: довести восстановление, убитое
  /// посреди файлов. `null` — доводить нечего; иначе — отстал ли конфиг.
  Future<bool?> recover() => WorkspaceStore.I.exclusive(() async {
        await _sweep();
        final j = await readJournal();
        if (j == null || !j.files) return null;
        final s = await read(j.name);
        if (s == null) {
          await clearJournal();
          return null;
        }
        AppLog.I.warning('snapshot "${j.name}": unfinished restore, redoing');
        try {
          return await _copyBack(s);
        } catch (e) {
          // Старт приложения важнее: на следующем запуске не повторяем.
          AppLog.I.error('snapshot "${j.name}": restore failed: $e');
          await clearJournal();
          return true;
        }
      });

  Future<File> _journal() async => File('${(await root()).path}/$_journalName');

  Future<SnapshotJournal?> readJournal() async {
    final f = await _journal();
    try {
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is Map && j['name'] is String) {
        return SnapshotJournal(j['name'] as String,
            files: j['files'] == true,
            at: DateTime.fromMillisecondsSinceEpoch(
                j['at'] is int ? j['at'] as int : 0));
      }
    } catch (_) {
      // Журнал пишется через rename и битым не бывает; не прочёлся — нет его.
    }
    return null;
  }

  Future<void> _writeJournal(String name, {required bool files}) async =>
      _write(
          await _journal(),
          jsonEncode({
            'name': name,
            'files': files,
            'at': DateTime.now().millisecondsSinceEpoch,
          }));

  /// Папки снапшотов, снятие которых оборвалось: без описания это не снапшот.
  Future<void> _sweep() async {
    try {
      final dir = await root();
      if (!await dir.exists()) return;
      await for (final e in dir.list(followLinks: false)) {
        if (e is Directory && !await File('${e.path}/$_infoName').exists()) {
          await e.delete(recursive: true);
        }
      }
    } catch (e) {
      AppLog.I.warning('snapshots: leftovers not removed: $e');
    }
  }

  Future<void> clearJournal() async {
    final f = await _journal();
    if (await f.exists()) await f.delete();
  }

  Future<void> _tailscale(Future<void> Function(String root) op) async {
    try {
      await op((await getApplicationSupportDirectory()).path);
    } catch (e) {
      AppLog.I.warning('snapshot: tailscale state: $e');
    }
  }

  /// `false` — источника нет, цели теперь тоже.
  Future<bool> _copyFile(File src, File dst) async {
    if (!await src.exists()) {
      if (await dst.exists()) await dst.delete();
      return false;
    }
    final tmp = File('${dst.path}.${_tmpSeq++}.tmp');
    await tmp.writeAsBytes(await src.readAsBytes(), flush: true);
    await tmp.rename(dst.path);
    return true;
  }

  Future<void> _write(File f, String text) async {
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.${_tmpSeq++}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(f.path);
  }
}
