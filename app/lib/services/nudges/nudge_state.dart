import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

typedef NudgeArrival = ({String version, DateTime at});

/// §105 — persist-состояние ленты nudges. **Отдельный файл**
/// (`nudges_state.json` в documents), НЕ `lxbox_settings.json`:
/// счётчик активного времени флашится каждую минуту работы туннеля, а
/// mtime settings-файла участвует в §076 configDirty-сравнении — писали бы
/// мы туда, каждый старт дирявил бы конфиг и гонял лишний rebuild.
///
/// Поля (§356): `active_seconds` (суммарное tunnel-up время),
/// `session_credited` (сколько секунд текущей сессии туннеля уже зачислено —
/// нативный учёт), `read` (`{id сообщения → версия приложения при
/// прочтении}`), `baseline_seconds`/`baseline_version` (точка отсчёта
/// `min_active_hours`; двигается при смене версии и прочтении), `arrived`
/// (`{id → {v, at}}`: с какой версией и когда сообщение пришло в чат «L×Box»),
/// `cache_json` (последняя удачно скачанная лента — офлайн-показ).
/// v1-ключ `dismissed_id` мёртв — игнорируется, не мигрируется.
///
/// §776 — до переименования ленты файл назывался `support_state.json`.
/// Перенос — при первом [_load] в процессе (через него идут все читатели и
/// писатели, отдельного шага на старте нет): новый файл главный; есть только
/// старый — `rename`; есть оба — старый удаляется. Не удался `rename` —
/// старое содержимое читается в память, первая [_save] пишет его в новый
/// файл и после успеха удаляет старый.
class NudgeState {
  NudgeState._();
  static final NudgeState I = NudgeState._();

  Map<String, dynamic>? _cache;

  static const fileName = 'nudges_state.json';
  static const legacyFileName = 'support_state.json';

  /// Старый файл, который не удалось переименовать: удаляется после первой
  /// удачной записи нового.
  File? _pendingLegacy;

  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$fileName');
  }

  /// §776 — `support_state.json` → `nudges_state.json`. Возвращает файл,
  /// из которого читать состояние.
  Future<File> _migrate(File f) async {
    final legacy = File('${f.parent.path}/$legacyFileName');
    try {
      if (!legacy.existsSync()) return f;
      if (f.existsSync()) {
        legacy.deleteSync();
        return f;
      }
      legacy.renameSync(f.path);
      return f;
    } catch (_) {
      _pendingLegacy = legacy.existsSync() ? legacy : null;
      if (f.existsSync()) return f;
      return _pendingLegacy ?? f;
    }
  }

  Future<Map<String, dynamic>> _load() async {
    if (_cache != null) return _cache!;
    try {
      final f = await _migrate(await _file());
      if (!f.existsSync()) return _cache = <String, dynamic>{};
      final decoded = jsonDecode(await f.readAsString());
      return _cache =
          decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } catch (_) {
      // Битый/недоступный файл — стартуем с нуля (потеря не критична:
      // счётчик доберётся заново, кампания покажется чуть позже).
      return _cache = <String, dynamic>{};
    }
  }

  Future<void> _save() async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(_cache), flush: true);
      final legacy = _pendingLegacy;
      if (legacy != null) {
        _pendingLegacy = null;
        if (legacy.existsSync()) legacy.deleteSync();
      }
    } catch (_) {
      // best-effort — следующая запись доедет.
    }
  }

  Future<int> getInt(String key) async =>
      ((await _load())[key] as num?)?.toInt() ?? 0;

  Future<String> getString(String key) async =>
      (await _load())[key] as String? ?? '';

  /// §356 — строковая карта (ключ `read`). Не-map / битое → пустая.
  Future<Map<String, String>> getStringMap(String key) async {
    final v = (await _load())[key];
    if (v is! Map) return <String, String>{};
    return v.map((k, val) => MapEntry(k.toString(), val.toString()));
  }

  Future<Map<String, NudgeArrival>> arrived() async => {
        if ((await _load())['arrived'] case final Map m)
          for (final e in m.entries)
            if (e.value case {'v': final String v, 'at': final int at})
              '${e.key}': (
                version: v,
                at: DateTime.fromMillisecondsSinceEpoch(at),
              ),
      };

  Future<void> setArrived(String id, NudgeArrival a) async => set('arrived', {
        if ((await _load())['arrived'] case final Map m) ...m,
        id: {'v': a.version, 'at': a.at.millisecondsSinceEpoch},
      });

  Future<void> set(String key, Object value) async {
    (await _load())[key] = value;
    await _save();
  }

  /// §356 — несколько ключей одной записью на диск (атомарность пары
  /// baseline_seconds/baseline_version и read/baseline при «Прочитал»).
  Future<void> setAll(Map<String, Object> values) async {
    (await _load()).addAll(values);
    await _save();
  }

  /// Для тестов — сбросить in-memory кэш (файл перечитается).
  void resetCacheForTesting() {
    _cache = null;
    _pendingLegacy = null;
  }
}
