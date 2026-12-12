import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../parser/body_decoder.dart';
import 'usage_counters.dart';

/// Статистика использования — в каком виде сервер отдаёт список подписки
/// (записи словаря 701–703).
///
/// Вид ответа подписка не хранит: разбор видит его и забывает. Здесь он
/// запоминается при каждом успешном обновлении — отдельным файлом рядом со
/// счётчиками (`no_backup/usage_stats`), вне настроек, бэкапа, переноса и
/// дампа. Ключ — ID подписки (случайный UUID), значение — код вида из
/// [UsageSubFormat]. Ни адреса, ни имени, ни заголовков ответа.
///
/// Подписка, не обновлявшаяся после появления файла, вида не имеет и в счёт
/// не идёт: по сохранённым узлам вид не угадывается.
///
/// Запись не умеет уронить или задержать обновление: вызывающий её не ждёт,
/// любая ошибка глотается. Записи идут цепочкой — параллельные обновления
/// подписок не теряют чужие ключи.

const kUsageFormatsFile = 'sub_formats.json';

/// Вид ответа подписки — код в файле и номер записи словаря.
enum UsageSubFormat {
  links('uri', 701),
  singbox('singbox', 702),
  xray('xray', 703);

  const UsageSubFormat(this.code, this.entry);

  final String code;
  final int entry;

  static UsageSubFormat? fromCode(Object? code) {
    for (final f in values) {
      if (f.code == code) return f;
    }
    return null;
  }
}

/// Вид разобранного ответа; `null` — вид вне записей 701–703 (файл
/// WireGuard, нераспознанное).
UsageSubFormat? usageFormatOf(DecodedBody decoded) => switch (decoded) {
      UriLines() || AmneziaConfig() => UsageSubFormat.links,
      JsonConfig(source: final s) when s.mapper == 'singbox' =>
        UsageSubFormat.singbox,
      JsonConfig(source: final s) when s.mapper == 'xray' => UsageSubFormat.xray,
      _ => null,
    };

/// Записи 701–703 по видам подписок с ID из [ids] (подписки активного
/// пространства). Запись удалённой подписки, оставшаяся в файле, в счёт не
/// идёт.
Map<int, num> subscriptionFormatFeatures(
    Map<String, String> formats, Iterable<String> ids) {
  final out = <int, num>{for (final f in UsageSubFormat.values) f.entry: 0};
  for (final id in ids) {
    final f = UsageSubFormat.fromCode(formats[id]);
    if (f != null) out[f.entry] = 1;
  }
  return out;
}

/// Запись 705: адрес какой-нибудь подписки совпадает со списком публичного
/// манифеста [manifestSources]. Сравнение только на телефоне; адреса в отчёт
/// не идут. Манифест статистика не запрашивает: берётся загруженный.
int usagePublicListInUse(
    Iterable<String> subscriptionUrls, Iterable<String> manifestSources) {
  final known = {for (final s in manifestSources) s.trim()}..remove('');
  if (known.isEmpty) return 0;
  return subscriptionUrls.any((u) => known.contains(u.trim())) ? 1 : 0;
}

/// Файл видов подписок.
class UsageFormatStore {
  UsageFormatStore(this.dir);

  final Directory dir;

  File get file => File('${dir.path}/$kUsageFormatsFile');

  /// Каталог для тестов (без платформенного канала).
  static Directory? dirOverrideForTesting;

  /// Последняя запись цепочки — для детерминированного ожидания в тестах.
  static Future<void> lastWriteForTesting = Future.value();

  static Future<void> _chain = Future.value();
  static Directory? _located;

  static Future<UsageFormatStore?> locate() async {
    final over = dirOverrideForTesting;
    if (over != null) return UsageFormatStore(over);
    // Не Android (юнит-тесты на хосте) — канала нет, писать некуда.
    if (!Platform.isAndroid) return null;
    final known = _located;
    if (known != null) return UsageFormatStore(known);
    final files = await UsageCounterFiles.locate();
    if (files == null) return null;
    _located = files.dir;
    return UsageFormatStore(files.dir);
  }

  Future<Map<String, String>> read() async {
    try {
      if (!await file.exists()) return {};
      final v = jsonDecode(await file.readAsString());
      if (v is! Map) return {};
      return {
        for (final e in v.entries)
          if (e.value is String) '${e.key}': e.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(Map<String, String> map) async {
    await dir.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(map), flush: true);
    await tmp.rename(file.path);
  }

  /// Ставит изменение в цепочку: прочитать — поправить — записать.
  static Future<void> _enqueue(
      void Function(Map<String, String> map) change) {
    final next = _chain.then((_) async {
      final store = await locate();
      if (store == null) return;
      final map = await store.read();
      final before = jsonEncode(map);
      change(map);
      if (jsonEncode(map) == before) return;
      await store._write(map);
    }).catchError((Object _) {});
    _chain = next;
    lastWriteForTesting = next;
    return next;
  }
}

/// Запомнить вид ответа подписки [id] после успешного обновления. Не ждётся
/// и не бросает.
void rememberSubscriptionFormat(String id, DecodedBody decoded) {
  try {
    final f = usageFormatOf(decoded);
    unawaited(UsageFormatStore._enqueue((map) {
      if (f == null) {
        map.remove(id);
      } else {
        map[id] = f.code;
      }
    }));
  } catch (_) {}
}

/// Убрать запись удалённой подписки [id]. Не ждётся и не бросает.
void forgetSubscriptionFormat(String id) {
  try {
    unawaited(UsageFormatStore._enqueue((map) => map.remove(id)));
  } catch (_) {}
}
