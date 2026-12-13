/// Выбор сервера группы, которого ядро не видит, — до ядра.
///
/// Ядро на старте и перезагрузке берёт выбранного члена селектора из
/// `cache.db` раньше `default` конфига, а `cache.db` пишет только выбор при
/// запущенном ядре. Выбор на экране ручной группы без VPN, «Selected server»
/// редактора группы и фильтр сервера по умолчанию Направления (два последних
/// — с VPN или без) доходят до настроек и до `default` следующей сборки, но
/// ядро остаётся на прежнем члене.
///
/// Окно пишет такие выборы в `pending_group_picks.json` рядом с конфигом
/// парами «тег группы в конфиге → тег члена в конфиге» с SHA-256 конфига на
/// диске, к которому пары относятся (`config_sha256`). Пустой член — станет
/// известен при сохранении конфига сборкой (член пишется, только если на
/// диске текст последней сборки и конфиг не закреплён). Перед каждым
/// сохранением конфига сборкой пары пересчитываются по его `default` и
/// получают его отпечаток ([configSaving]); сохранение чужого текста файл
/// удаляет, смена слота и восстановление бэкапа — тоже ([clear]).
///
/// Применяет пары служба VPN (`PendingGroupPicks.kt`, процесс `:bg`) после
/// старта и перезагрузки ядра; окно зовёт ту же функцию службы запасным
/// путём ([HomeController] при старте сессии ядра, если ядро крутит конфиг с
/// диска). Файл общий для двух процессов: каждое изменение — под
/// блокировкой `pending_group_picks.lock` (fcntl, её же берёт служба), с
/// чтением заново и записью через временный файл и переименование; ядро
/// служба зовёт без неё. Только для устройства: не в бэкапе и не в слоте.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../config/consts.dart' show kBlockOutboundTag;
import 'app_log.dart';
import 'build_records_store.dart' show BuildRecordsStore;
import 'config_dirty_check.dart';
import 'settings_storage.dart';
import 'workspaces/workspace_store.dart';

class PendingGroupPicks {
  PendingGroupPicks._();

  static const fileName = 'pending_group_picks.json';
  static const lockFileName = 'pending_group_picks.lock';
  static const formatVersion = 1;
  static const _configFileName = 'singbox_config.json';

  /// Последняя поставленная правка; `null` — очередь пуста. Готовый
  /// `Future` здесь не держим: его ожидание планируется в зоне, где он
  /// создан, а ждать могут из другой (виджет-тест с поддельным временем
  /// после закрытой зоны прошлого теста не дождётся никогда). Пустая
  /// очередь — ожидания нет вовсе.
  static Future<void>? _chain;
  static int _tmpSeq = 0;

  @visibleForTesting
  static void resetForTesting() {
    _chain = null;
  }

  /// Дождаться поставленных правок, если они есть.
  static Future<void> _drain() async {
    final pending = _chain;
    if (pending != null) await pending;
  }

  static String _sha(List<int> bytes) => sha256.convert(bytes).toString();

  /// Есть ли ждущие пары. Ждёт поставленные в очередь правки: правка,
  /// отправленная без ожидания перед сборкой, уже на диске.
  static Future<bool> exists() async {
    await _drain();
    return File('${(await ConfigDirtyCheck.configDir()).path}/$fileName')
        .existsSync();
  }

  /// Забыть все пары: настройки переписаны целиком (слот Workspaces,
  /// восстановление или импорт бэкапа) — пары относились к прежним.
  static Future<void> clear() => _edit((s, _) async {
        if (s.picks.isEmpty) return false;
        s.picks.clear();
        return true;
      });

  /// Изменение файла под блокировкой обоих процессов. [change] получает
  /// прочитанное заново состояние и правит его; `false` — не писать.
  static Future<void> _edit(
      Future<bool> Function(_State s, Directory dir) change) {
    final next = _drain().then((_) async {
      RandomAccessFile? lock;
      try {
        final dir = await ConfigDirtyCheck.configDir();
        lock = await File('${dir.path}/$lockFileName')
            .open(mode: FileMode.append);
        await lock.lock(FileLock.blockingExclusive);
        final f = File('${dir.path}/$fileName');
        final s = _State.read(f);
        if (!await change(s, dir)) return;
        if (s.picks.isEmpty) {
          if (f.existsSync()) f.deleteSync();
          return;
        }
        final tmp = File('${f.path}.$pid.${_tmpSeq++}.tmp');
        tmp.writeAsStringSync(
            jsonEncode({
              'format': formatVersion,
              'config_sha256': s.sha,
              'workspace': s.workspace,
              'picks': s.picks,
            }),
            flush: true);
        tmp.renameSync(f.path);
      } catch (e) {
        AppLog.I.warning('pending group picks: not saved: $e');
      } finally {
        try {
          await lock?.unlock();
        } catch (_) {}
        await lock?.close();
      }
    });
    _chain = next;
    return next.whenComplete(() {
      if (identical(_chain, next)) _chain = null;
    });
  }

  /// Отпечаток конфига на диске (`''` — конфига нет) и признак «это текст
  /// последней сборки»: записи сборки ([BuildRecordsStore]) записаны под
  /// тот же отпечаток.
  static Future<({String sha, bool built})> _diskState(Directory dir) async {
    final path = '${dir.path}/$_configFileName';
    final records = '${dir.path}/${BuildRecordsStore.fileName}';
    return Isolate.run(() {
      final f = File(path);
      if (!f.existsSync()) return (sha: '', built: false);
      final sha = _sha(f.readAsBytesSync());
      var built = false;
      try {
        final r = File(records);
        if (r.existsSync()) {
          final j = jsonDecode(r.readAsStringSync());
          built = j is Map && j['config_sha256'] == sha;
        }
      } catch (_) {}
      return (sha: sha, built: built);
    });
  }

  /// Пары другого слота забываются; пары, записанные для другого конфига,
  /// теряют члена: он станет известен при следующем сохранении сборкой.
  /// `true` — на диске текст последней сборки, теги карты сборки к нему
  /// относятся.
  static Future<bool> _rebase(_State s, Directory dir) async {
    final current = await WorkspaceStore.I.currentName();
    // Пары другого слота сюда не относятся.
    if (s.workspace != null && s.workspace != current) s.picks.clear();
    s.workspace = current;
    final disk = await _diskState(dir);
    if (s.sha != disk.sha) {
      s.picks.updateAll((_, _) => '');
      s.sha = disk.sha;
    }
    return disk.built && !await SettingsStorage.getConfigLockedForDebug();
  }

  /// В группе [group] выбран [member] (итоговые теги карты последней
  /// сборки). Если на диске не текст последней сборки (импорт, редактор
  /// конфига, Debug API) или конфиг закреплён в Debug API, теги могут к
  /// нему не относиться: пара пишется без члена и ждёт сборки (выбор уже в
  /// настройках, сборка даст члена).
  static Future<void> picked(String group, String member) =>
      _edit((s, dir) async {
        final built = await _rebase(s, dir);
        s.picks[group] = built ? member : '';
        return true;
      });

  /// Выбор группы [group] сменился в настройках, член станет известен при
  /// сохранении конфига сборкой.
  static Future<void> awaitBuild(String group) => _edit((s, dir) async {
        await _rebase(s, dir);
        s.picks[group] = '';
        return true;
      });

  /// Выбор в группе [group] сделан при запущенном ядре (или выбора больше
  /// нет): пара снимается.
  static Future<void> forget(String group) => _edit((s, _) async {
        return s.picks.remove(group) != null;
      });

  /// Фильтр сервера по умолчанию Направления [tag] сменился с [from] на
  /// [to] (с VPN или без): член станет известен при сборке ([awaitBuild]),
  /// служба отдаст его ядру после старта или перезагрузки. Пустой фильтр —
  /// выбора нет: пара снимается, ядро остаётся на своём члене.
  static Future<void> defaultFilterEdited(String tag, String from, String to) {
    if (from == to) return Future<void>.value();
    return to.isEmpty ? forget(tag) : awaitBuild(tag);
  }

  /// Конфиг [text] сейчас запишется на диск. Текст сборки ([fromBuild]) —
  /// пары пересчитываются по его `default` (группы нет или `default` не
  /// выбор — пара снимается) и получают его отпечаток; любой другой текст —
  /// файл удаляется. Ждать до записи конфига: служба, стартуя на новом
  /// конфиге, должна видеть уже его отпечаток.
  static Future<void> configSaving(String text, {required bool fromBuild}) async {
    if (!await exists()) return;
    await _edit((s, _) async {
      if (s.picks.isEmpty) return false;
      if (!fromBuild) {
        s.picks.clear();
        return true;
      }
      final current = await WorkspaceStore.I.currentName();
      if (s.workspace != null && s.workspace != current) s.picks.clear();
      s.workspace = current;
      final groups = s.picks.keys.toList();
      final r = await Isolate.run(() {
        Object? cfg;
        try {
          cfg = jsonDecode(text);
        } catch (_) {}
        return (
          sha: _sha(utf8.encode(text)),
          defaults: {for (final g in groups) g: pickedDefault(cfg, g)},
        );
      });
      s.sha = r.sha;
      for (final g in groups) {
        final m = r.defaults[g];
        if (m == null) {
          s.picks.remove(g);
        } else {
          s.picks[g] = m;
        }
      }
      return true;
    });
  }

  /// Ждущие пары (для тестов и диагностики).
  static Future<Map<String, String>> read() async {
    await _drain();
    final dir = await ConfigDirtyCheck.configDir();
    return _State.read(File('${dir.path}/$fileName')).picks;
  }

  /// Отпечаток, под которым записаны пары (для тестов).
  @visibleForTesting
  static Future<String> readSha() async {
    await _drain();
    final dir = await ConfigDirtyCheck.configDir();
    return _State.read(File('${dir.path}/$fileName')).sha;
  }
}

/// Член группы [group], ставший `default` конфига [config] по выбору
/// человека; `null` — группы-селектора нет, `default` нет (ядро берёт
/// первого члена) или это не выбор: двойник автовыбора `<group>-auto` или
/// `block` (Направление, чей фильтр ничего не поймал, или пустое).
String? pickedDefault(Object? config, String group) {
  if (config is! Map) return null;
  final outbounds = config['outbounds'];
  if (outbounds is! List) return null;
  for (final o in outbounds) {
    if (o is! Map || o['tag'] != group) continue;
    if (o['type'] != 'selector') return null;
    final d = o['default'];
    if (d is! String || d.isEmpty) return null;
    if (d == '$group-auto' || d == kBlockOutboundTag) return null;
    return d;
  }
  return null;
}

class _State {
  _State(this.sha, this.picks, this.workspace);

  String sha;
  final Map<String, String> picks;
  String? workspace;

  static _State read(File f) {
    try {
      if (f.existsSync()) {
        final j = jsonDecode(f.readAsStringSync());
        if (j is Map && j['format'] == PendingGroupPicks.formatVersion) {
          final p = j['picks'];
          return _State(
            j['config_sha256'] is String ? j['config_sha256'] as String : '',
            {
              if (p is Map)
                for (final e in p.entries)
                  if (e.key is String && e.value is String)
                    e.key as String: e.value as String,
            },
            j['workspace'] is String ? j['workspace'] as String : null,
          );
        }
      }
    } catch (_) {
      // Битый файл — ждущих пар нет.
    }
    return _State('', {}, null);
  }
}
