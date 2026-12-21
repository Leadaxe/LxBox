/// Записи последней сборки, которые читают экраны (⚠ у строк серверов,
/// бейдж «⚠ N» у подписок и папок), — на диске рядом с конфигом ядра.
///
/// Записи живут в памяти `SubscriptionController` до следующей сборки, а
/// холодный старт с актуальным конфигом сборку не делает: без файла пометки
/// пустели до первой пересборки, хотя проблема, о которой они говорят,
/// оставалась. Файл описывает ровно тот конфиг, что лежит на диске:
///
/// - пишется там же и тогда же, где сохраняется конфиг ([configSaved]), и
///   только для текста, который выдала последняя сборка ([stage]); чужой
///   текст (импорт, правка руками, Debug API) файл удаляет;
/// - несёт отпечаток сохранённого текста конфига, версию приложения, слот
///   Workspaces и версию формата; при загрузке ([loadFor]) любое
///   несовпадение, битый файл или закреплённый через Debug API конфиг —
///   записей нет, молча.
///
/// Не в `lxbox_settings.json` (тот уходит в бэкап и под схему контракта) и
/// не в слоте Workspaces: слот файлы конфига не возит, загрузка слота ведёт
/// к пересборке, и отпечаток старого конфига с новым не сойдётся.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../models/node_spec.dart' show AutoSelectSpec, NodeSpec;
import '../models/node_warning.dart';
import '../models/server_list.dart';
import 'app_log.dart';
import 'config_dirty_check.dart';
import 'contract/registry.dart';
import 'settings_storage.dart';
import 'tag_resolver.dart';
import 'version_info.dart';
import 'workspaces/workspace_store.dart';

/// Узел обратной карты сборки «config-тег → узел» как ссылка, переживающая
/// перезапуск: позиция в своём источнике ([index] — узел списка, у папки —
/// член), глубина звена цепочки ([hop], 0 — сам узел) и голый тег узла
/// ([nodeTag]) для сверки. [emittedTag] `null` — config-тег равен
/// `displayTag(префикс источника, nodeTag)`.
@immutable
class BuildNodeRef {
  const BuildNodeRef(this.index, this.hop, this.nodeTag, [this.emittedTag]);

  final int index;
  final int hop;
  final String nodeTag;
  final String? emittedTag;

  List<Object> toJson() =>
      [index, hop, nodeTag, ?emittedTag];

  static BuildNodeRef? fromJson(Object? j) {
    if (j is! List || j.length < 3 || j.length > 4) return null;
    final index = j[0], hop = j[1], tag = j[2];
    final emitted = j.length == 4 ? j[3] : null;
    if (index is! int || hop is! int || tag is! String) return null;
    if (index < 0 || hop < 0) return null;
    if (j.length == 4 && emitted is! String) return null;
    return BuildNodeRef(index, hop, tag, emitted as String?);
  }
}

/// Записи последней сборки в том виде, в каком их держит контроллер, плюс
/// карты узлов и групп ссылками ([nodeRefs], [groupRefs], по `id`
/// источника).
class BuildRecords {
  const BuildRecords({
    this.warningsByTag = const {},
    this.sourceCodes = const {},
    this.nodeRefs = const {},
    this.groupRefs = const {},
  });

  /// `lastBuildWarningsByTag`: config-тег → предупреждения сборки.
  final Map<String, List<NodeWarning>> warningsByTag;

  /// `lastSourceBuildCodes`: `id` источника → коды, адресованные ему целиком.
  final Map<String, List<RegistryWarning>> sourceCodes;

  /// `lastEmittedTagMap` ссылками: `id` источника → узлы.
  final Map<String, List<BuildNodeRef>> nodeRefs;

  /// `lastEmittedGroupMap` ссылками: `id` источника → узлы автовыбора.
  final Map<String, List<BuildNodeRef>> groupRefs;

  /// Снимок записей сборки: карты «config-тег → узел» и «config-тег →
  /// группа» переводятся в ссылки по узлам в [lists]. Узел вне источников
  /// (служебные записи приложения) ссылки не получает — после старта его в
  /// карте нет.
  factory BuildRecords.capture({
    required Map<String, List<NodeWarning>> warningsByTag,
    required Map<String, List<RegistryWarning>> sourceCodes,
    required Map<String, NodeSpec> tagMap,
    Map<String, AutoSelectSpec> groupMap = const {},
    required List<ServerList> lists,
  }) {
    final where =
        Map<NodeSpec, ({ServerList list, int index, int hop})>.identity();
    // Группы подписки сборка видит копиями с выбором `groupDefaults`
    // (`withGroupDefaultsApplied`): их узнаёт равенство (тип, id, тег).
    final groupWhere = <NodeSpec, ({ServerList list, int index})>{};
    void put(ServerList list, int index, NodeSpec n) {
      if (n is AutoSelectSpec) {
        groupWhere.putIfAbsent(n, () => (list: list, index: index));
      }
      var hop = 0;
      for (NodeSpec? x = n; x != null; x = x.chained, hop++) {
        where.putIfAbsent(x, () => (list: list, index: index, hop: hop));
      }
    }

    for (final list in lists) {
      if (list is FolderServers) {
        for (var i = 0; i < list.members.length; i++) {
          final n = list.members[i].node;
          if (n != null) put(list, i, n);
        }
      } else {
        for (var i = 0; i < list.nodes.length; i++) {
          put(list, i, list.nodes[i]);
        }
      }
    }
    BuildNodeRef ref(ServerList list, int index, int hop, NodeSpec n,
        String emitted) {
      final derived = TagResolver.displayTag(list.tagPrefix, n.tag);
      return BuildNodeRef(index, hop, n.tag, emitted == derived ? null : emitted);
    }

    final refs = <String, List<BuildNodeRef>>{};
    for (final e in tagMap.entries) {
      final at = where[e.value];
      if (at == null) continue;
      refs
          .putIfAbsent(at.list.id, () => [])
          .add(ref(at.list, at.index, at.hop, e.value, e.key));
    }
    final groups = <String, List<BuildNodeRef>>{};
    for (final e in groupMap.entries) {
      final byId = where[e.value];
      final at = byId != null && byId.hop == 0
          ? (list: byId.list, index: byId.index)
          : groupWhere[e.value];
      if (at == null) continue;
      groups
          .putIfAbsent(at.list.id, () => [])
          .add(ref(at.list, at.index, 0, e.value, e.key));
    }
    return BuildRecords(
      warningsByTag: warningsByTag,
      sourceCodes: sourceCodes,
      nodeRefs: refs,
      groupRefs: groups,
    );
  }

  /// Узел по ссылке [r] в живом [list]; `null` — позиция или тег не сошлись.
  static NodeSpec? _at(ServerList list, BuildNodeRef r) {
    NodeSpec? n;
    if (list is FolderServers) {
      if (r.index < list.members.length) n = list.members[r.index].node;
    } else if (r.index < list.nodes.length) {
      n = list.nodes[r.index];
    }
    for (var h = 0; h < r.hop && n != null; h++) {
      n = n.chained;
    }
    return n == null || n.tag != r.nodeTag ? null : n;
  }

  /// Карта «config-тег → узел» по живым узлам [lists] (после регидрации).
  /// Ссылка, чей источник, позиция или тег не сошлись, молча пропускается.
  Map<String, NodeSpec> resolveTagMap(List<ServerList> lists) {
    final out = <String, NodeSpec>{};
    if (nodeRefs.isEmpty) return out;
    for (final list in lists) {
      for (final r in nodeRefs[list.id] ?? const <BuildNodeRef>[]) {
        final n = _at(list, r);
        if (n == null) continue;
        out[r.emittedTag ?? TagResolver.displayTag(list.tagPrefix, n.tag)] =
            n;
      }
    }
    return out;
  }

  /// Карта «config-тег → группа» по живым узлам [lists], как её отдала бы
  /// сборка: у подписки — с выбором `groupDefaults`. Ссылка, которая не
  /// сошлась или ведёт не на узел автовыбора, молча пропускается.
  Map<String, AutoSelectSpec> resolveGroupMap(List<ServerList> lists) {
    final out = <String, AutoSelectSpec>{};
    if (groupRefs.isEmpty) return out;
    for (final live in lists) {
      final refs = groupRefs[live.id];
      if (refs == null) continue;
      final list = live is SubscriptionServers && live.groupDefaults.isNotEmpty
          ? live.withGroupDefaultsApplied()
          : live;
      for (final r in refs) {
        final n = _at(list, r);
        if (n is! AutoSelectSpec) continue;
        out[r.emittedTag ?? TagResolver.displayTag(list.tagPrefix, n.tag)] =
            n;
      }
    }
    return out;
  }

  bool get isEmpty =>
      warningsByTag.isEmpty &&
      sourceCodes.isEmpty &&
      nodeRefs.isEmpty &&
      groupRefs.isEmpty;
}

/// Файл записей последней сборки рядом с `singbox_config.json`.
class BuildRecordsStore {
  BuildRecordsStore._();

  static const fileName = 'last_build_records.json';

  /// Версия формата файла; незнакомая — записей нет. 2 — с картой групп;
  /// файл формата 1 (без неё) отбрасывается: записи поднимет пересборка.
  static const formatVersion = 2;

  static ({String config, BuildRecords records})? _staged;
  static int _seq = 0;
  static int _tmpSeq = 0;

  /// Последняя сборка выдала конфиг [configJson] с записями [records]. На
  /// диск они попадут, только когда сохранится именно этот текст.
  static void stage(String configJson, BuildRecords records) {
    _staged = (config: configJson, records: records);
  }

  /// [configJson] — текст последней сборки (его сохранение — сохранение
  /// сборки, а не импорт, редактор или Debug API).
  static bool isStaged(String configJson) {
    final staged = _staged;
    return staged != null &&
        (identical(staged.config, configJson) || staged.config == configJson);
  }

  @visibleForTesting
  static void resetForTesting() {
    _staged = null;
    _seq = 0;
  }

  static Future<File> _file() async =>
      File('${(await ConfigDirtyCheck.configDir()).path}/$fileName');

  static String _sha(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  /// Конфиг [savedText] записан на диск. Текст последней сборки — файл
  /// переписывается её записями (сборка без предупреждений пишет пустой
  /// набор); любой другой текст — файл удаляется. Из нескольких вызовов
  /// подряд пишет последний. Сбой не валит сохранение конфига: пометок после
  /// перезапуска просто не будет.
  static Future<void> configSaved(String savedText) async {
    final seq = ++_seq;
    try {
      final staged = _staged;
      final f = await _file();
      if (staged == null ||
          !(identical(staged.config, savedText) ||
              staged.config == savedText)) {
        if (seq != _seq) return;
        if (f.existsSync()) f.deleteSync();
        return;
      }
      final head = {
        'format': formatVersion,
        'app': VersionInfo.I.versionAndBuild,
        'workspace': await WorkspaceStore.I.currentName(),
      };
      final body = _recordsToJson(staged.records);
      final tmp = File('${f.path}.${pid}_${_tmpSeq++}.tmp');
      // Отпечаток конфига, кодирование и запись (сотни КБ ссылок на узлах
      // большой подписки) — вне потока окна.
      final tmpPath = tmp.path;
      await Isolate.run(() {
        final text = jsonEncode(
            {...head, 'config_sha256': _sha(savedText), ...body});
        File(tmpPath).writeAsStringSync(text, flush: true);
      });
      // Позже начатая запись уже идёт — эта устарела. Переименование без
      // `await` после проверки: записи окна не перемежаются.
      if (seq != _seq) {
        tmp.deleteSync();
        return;
      }
      tmp.renameSync(f.path);
    } catch (e) {
      AppLog.I.warning('build records: not saved: $e');
    }
  }

  /// Записи для сохранённого конфига [savedText]; `null` — их нет или им
  /// нельзя верить (см. описание библиотеки). Не бросает.
  static Future<BuildRecords?> loadFor(String savedText) async {
    // Причина отказа — строкой в журнал (не плашкой): на устройстве иначе
    // не понять, почему пометки после старта пусты.
    BuildRecords? skip(String why) {
      AppLog.I.info('build records: not restored — $why');
      return null;
    }

    try {
      if (savedText.isEmpty) return skip('no saved config');
      if (await SettingsStorage.getConfigLockedForDebug()) {
        return skip('config locked in Debug API settings');
      }
      if (!ContractRegistry.I.isLoaded) return skip('registry not loaded');
      final path = (await _file()).path;
      final read = await Isolate.run(() {
        final f = File(path);
        if (!f.existsSync()) return null;
        return (sha: _sha(savedText), json: jsonDecode(f.readAsStringSync()));
      });
      if (read == null) return skip('no file');
      final j = read.json;
      if (j is! Map) return skip('not a JSON object');
      if (j['format'] != formatVersion) return skip('format ${j['format']}');
      if (j['app'] != VersionInfo.I.versionAndBuild) {
        return skip('written by app ${j['app']}');
      }
      if (j['config_sha256'] != read.sha) {
        return skip('written for another config');
      }
      if (j['workspace'] != await WorkspaceStore.I.currentName()) {
        return skip('written for another workspace');
      }
      return _recordsFromJson(j);
    } catch (e) {
      return skip('unreadable: $e');
    }
  }

  static Map<String, Object> _recordsToJson(BuildRecords r) => {
        'node_warnings': {
          for (final e in r.warningsByTag.entries)
            e.key: [
              for (final w in e.value)
                if (w is RegistryWarning) _warningToJson(w),
            ],
        },
        'source_codes': {
          for (final e in r.sourceCodes.entries)
            e.key: [for (final w in e.value) _warningToJson(w)],
        },
        'nodes': {
          for (final e in r.nodeRefs.entries)
            e.key: [for (final n in e.value) n.toJson()],
        },
        'groups': {
          for (final e in r.groupRefs.entries)
            e.key: [for (final n in e.value) n.toJson()],
        },
      };

  static Map<String, Object> _warningToJson(RegistryWarning w) => {
        'code': w.code,
        if (w.path != null) 'path': w.path!,
        if (w.value != null) 'value': w.value!,
        if (w.params.isNotEmpty) 'params': w.params,
        if (w.displayParams.isNotEmpty) 'display': w.displayParams,
        if (w.ownerTag.isNotEmpty) 'owner': w.ownerTag,
        if (!w.applied) 'applied': false,
      };

  static Map<String, String>? _strings(Object? j) {
    if (j == null) return const {};
    if (j is! Map) return null;
    final out = <String, String>{};
    for (final e in j.entries) {
      if (e.key is! String || e.value is! String) return null;
      out[e.key as String] = e.value as String;
    }
    return out;
  }

  /// Запись предупреждения; `null` — битая или код неизвестен реестру.
  ///
  /// Параметры по объявлению кода не сверяются: сборка законно шлёт и
  /// необъявленные (`field` у кода снятия узла, `a`/`b`/`with` у порядка
  /// полей), и сверка съела бы настоящие пометки. Параметры другой версии
  /// приложения сюда не доходят — файл другой версии отбрасывается целиком.
  static RegistryWarning? _warningFromJson(Object? j) {
    if (j is! Map) return null;
    final code = j['code'], path = j['path'], value = j['value'];
    final owner = j['owner'] ?? '', applied = j['applied'] ?? true;
    if (code is! String || owner is! String || applied is! bool) return null;
    if (path != null && path is! String) return null;
    if (value != null && value is! String) return null;
    final params = _strings(j['params']);
    final display = _strings(j['display']);
    if (params == null || display == null) return null;
    if (ContractRegistry.I.textFor(code) == null) return null;
    return RegistryWarning(
      code: code,
      path: path as String?,
      value: value as String?,
      params: params,
      ownerTag: owner,
      applied: applied,
      displayParams: display,
    );
  }

  static List<RegistryWarning> _warnings(Object? j) => [
        if (j is List)
          for (final w in j)
            if (_warningFromJson(w) case final RegistryWarning ok) ok,
      ];

  static BuildRecords _recordsFromJson(Map j) {
    final byTag = <String, List<NodeWarning>>{};
    final nw = j['node_warnings'];
    if (nw is Map) {
      for (final e in nw.entries) {
        final ws = _warnings(e.value);
        if (e.key is String && ws.isNotEmpty) byTag[e.key as String] = ws;
      }
    }
    final bySource = <String, List<RegistryWarning>>{};
    final sc = j['source_codes'];
    if (sc is Map) {
      for (final e in sc.entries) {
        final ws = _warnings(e.value);
        if (e.key is String && ws.isNotEmpty) bySource[e.key as String] = ws;
      }
    }
    Map<String, List<BuildNodeRef>> refsOf(Object? j) {
      final out = <String, List<BuildNodeRef>>{};
      if (j is! Map) return out;
      for (final e in j.entries) {
        if (e.key is! String || e.value is! List) continue;
        final list = [
          for (final r in e.value as List)
            if (BuildNodeRef.fromJson(r) case final BuildNodeRef ok) ok,
        ];
        if (list.isNotEmpty) out[e.key as String] = list;
      }
      return out;
    }

    return BuildRecords(
      warningsByTag: byTag,
      sourceCodes: bySource,
      nodeRefs: refsOf(j['nodes']),
      groupRefs: refsOf(j['groups']),
    );
  }
}
