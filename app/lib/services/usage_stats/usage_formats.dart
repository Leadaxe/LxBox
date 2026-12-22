import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../models/server_list.dart';
import '../parser/body_decoder.dart';
import '../settings_storage.dart';
import '../workspaces/workspace_store.dart';
import 'usage_counters.dart';

/// Статистика использования — в каком виде сервер отдаёт список подписки
/// (записи словаря 701–704, 706, 707).
///
/// Вид ответа подписка не хранит: разбор видит его и забывает. Здесь он
/// запоминается при каждом успешном обновлении — отдельным файлом рядом со
/// счётчиками (`no_backup/usage_stats`), вне настроек, бэкапа, переноса и
/// дампа. Ключ — ID подписки (случайный UUID), значение — код вида из
/// [UsageSubFormat]. Ни адреса, ни имени, ни заголовков ответа.
///
/// Подписка, не обновлявшаяся после появления файла, вида не имеет и в счёт
/// не идёт: по сохранённым узлам вид не угадывается. Исключение из «только
/// успешное обновление» — Clash: приложение его не читает, обновление с ним
/// неуспешно, но вид запоминается (поведение подписки то же).
///
/// В файле остаются только записи существующих подписок — текущего списка и
/// сохранённых пространств: чистка идёт при каждой записи и при сборке
/// отчёта, так что удаление пространства и восстановление бэкапа поверх
/// списков старые записи тоже убирают.
///
/// Тип панели (записи 720–723, этап 2) — рядом, ключом `p:<ID>`: код
/// [UsagePanel] по именам заголовков ответа сетевого обновления. Ни сами
/// заголовки, ни их значения не хранятся. Подписка из файла и ответ из кэша
/// заголовков не дают — записи нет.
///
/// Запись не умеет уронить или задержать обновление: вызывающий её не ждёт,
/// любая ошибка глотается. Записи идут цепочкой — параллельные обновления
/// подписок не теряют чужие ключи.

const kUsageFormatsFile = 'sub_formats.json';

/// Вид ответа подписки — код в файле и номер записи словаря.
enum UsageSubFormat {
  links('uri', 701),
  singbox('singbox', 702),
  xray('xray', 703),
  clash('clash', 704),
  wireGuard('wg', 706),
  openVpn('ovpn', 707);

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

/// Тип панели подписки — догадка по заголовкам ответа (раздел «Panel type»
/// задачи статистики). Признаков, принадлежащих одной панели наверняка,
/// нет: продавец может убрать или добавить любой заголовок.
enum UsagePanel {
  threeXui('3x-ui', 720),
  remnawave('remnawave', 721),
  marzban('marzban', 722),
  unknown('unknown', 723);

  const UsagePanel(this.code, this.entry);

  final String code;
  final int entry;

  static UsagePanel? fromCode(Object? code) {
    for (final p in values) {
      if (p.code == code) return p;
    }
    return null;
  }
}

/// Ключ записи панели подписки [id] в файле.
String usagePanelKey(String id) => 'p:$id';

/// Панель по заголовкам ответа [headers] (имена без учёта регистра):
/// 3x-ui — `Hide-Settings` или `Routing-Enable`; Remnawave —
/// `subscription-refill-date`; семейство Marzban — имя файла в кавычках в
/// `content-disposition` вместе с `support-url` и `profile-web-page-url`;
/// иначе — неизвестная.
UsagePanel usagePanelOf(Map<String, String> headers) {
  final h = {for (final e in headers.entries) e.key.toLowerCase(): e.value};
  if (h.containsKey('hide-settings') || h.containsKey('routing-enable')) {
    return UsagePanel.threeXui;
  }
  if (h.containsKey('subscription-refill-date')) return UsagePanel.remnawave;
  final cd = h['content-disposition'] ?? '';
  if (RegExp(r'filename\*?="').hasMatch(cd) &&
      h.containsKey('support-url') &&
      h.containsKey('profile-web-page-url')) {
    return UsagePanel.marzban;
  }
  return UsagePanel.unknown;
}

/// Записи 720–723 по подпискам с ID из [ids]: 1 — такая панель есть.
Map<int, num> subscriptionPanelFeatures(
    Map<String, String> formats, Iterable<String> ids) {
  final out = <int, num>{for (final p in UsagePanel.values) p.entry: 0};
  for (final id in ids) {
    final p = UsagePanel.fromCode(formats[usagePanelKey(id)]);
    if (p != null) out[p.entry] = 1;
  }
  return out;
}

/// Вид разобранного ответа, давшего серверы; `null` — нераспознанное.
UsageSubFormat? usageFormatOf(DecodedBody decoded) => switch (decoded) {
      UriLines() || AmneziaConfig() => UsageSubFormat.links,
      IniConfig() => UsageSubFormat.wireGuard,
      ProfileConfig() => UsageSubFormat.openVpn,
      JsonConfig(source: final s) when s.mapper == 'singbox' =>
        UsageSubFormat.singbox,
      JsonConfig(source: final s) when s.mapper == 'xray' => UsageSubFormat.xray,
      JsonConfig(source: final s) when s.kind == SourceKind.clashYaml =>
        UsageSubFormat.clash,
      _ => null,
    };

final _clashYamlKey =
    RegExp(r'^(proxies|proxy-groups|proxy-providers)\s*:', multiLine: true);

/// Ответ без серверов — Clash (JSON с `proxies` или YAML с ключами Clash в
/// начале строки)?
bool usageLooksLikeClash(DecodedBody decoded, String rawBody) =>
    (decoded is JsonConfig && decoded.source.kind == SourceKind.clashYaml) ||
    _clashYamlKey.hasMatch(rawBody);

/// Записи 701–704, 706, 707 по видам подписок с ID из [ids] (подписки активного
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

/// Списки публичного манифеста — копия `public-servers-manifest.json` из
/// корня репозитория (тест держит их равными). Экран подборок закрыт
/// константой, и манифест в процессе не грузится; без копии запись 705 была
/// бы 0 у всех, кто добавил такой список, — и в окне, и без окна.
const kUsagePublicListSources = [
  'https://raw.githubusercontent.com/igareck/vpn-configs-for-russia/main/BLACK_VLESS_RUS_mobile.txt',
  'https://raw.githubusercontent.com/igareck/vpn-configs-for-russia/main/Vless-Reality-White-Lists-Rus-Mobile.txt',
];

/// Запись 705: адрес какой-нибудь подписки совпадает со списком публичного
/// манифеста [manifestSources]. Сравнение только на телефоне; адреса в отчёт
/// не идут. Манифест статистика не запрашивает: берётся копия
/// [kUsagePublicListSources] и загруженный, если его загружали.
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

  /// Подмена источника существующих ID (тесты).
  static Future<Set<String>?> Function()? existingIdsForTesting;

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

  /// Ставит изменение в цепочку: прочитать — поправить — убрать записи
  /// несуществующих подписок (кроме [keep] — её список, может быть, ещё не
  /// сохранён) — записать.
  static Future<void> _enqueue(void Function(Map<String, String> map) change,
      {String? keep}) {
    final next = _chain.then((_) async {
      final store = await locate();
      if (store == null) return;
      final map = await store.read();
      final before = jsonEncode(map);
      change(map);
      final ids = await (existingIdsForTesting ?? existingSubscriptionIds)();
      if (ids != null) {
        map.removeWhere((key, _) {
          final id = key.startsWith('p:') ? key.substring(2) : key;
          return id != keep && !ids.contains(id);
        });
      }
      if (jsonEncode(map) == before) return;
      await store._write(map);
    }).catchError((Object _) {});
    _chain = next;
    lastWriteForTesting = next;
    return next;
  }
}

/// ID подписок, которые существуют сейчас: текущий список и списки
/// сохранённых пространств (кроме текущего — его слот может отставать от
/// сцены). `null` — состав не выяснен (переключение пространства в процессе,
/// ошибка чтения): тогда ничего не чистится.
Future<Set<String>?> existingSubscriptionIds() async {
  try {
    final ids = <String>{
      for (final l in SettingsStorage.serverListsOf(
          await SettingsStorage.dumpCache()))
        if (l is SubscriptionServers) l.id,
    };
    final manifest = await WorkspaceStore.I.readManifest();
    if (manifest.pending != null) return null;
    final docs = (await getApplicationDocumentsDirectory()).path;
    for (final slot in manifest.slots) {
      if (slot.name == manifest.current) continue;
      final f = File('$docs/${WorkspaceStore.slotsDirName}/${slot.name}/'
          'lxbox_settings.json');
      if (!await f.exists()) continue;
      final doc = jsonDecode(await f.readAsString());
      if (doc is! Map<String, dynamic>) return null;
      for (final l in SettingsStorage.serverListsOf(doc)) {
        if (l is SubscriptionServers) ids.add(l.id);
      }
    }
    return ids;
  } catch (_) {
    return null;
  }
}

/// Запомнить вид ответа подписки [id] после успешного обновления, а с
/// заголовками сетевого ответа [headers] — и тип панели. Не ждётся и не
/// бросает.
void rememberSubscriptionFormat(String id, DecodedBody decoded,
    {Map<String, String>? headers}) {
  try {
    final f = usageFormatOf(decoded);
    final panel = headers == null ? null : usagePanelOf(headers);
    unawaited(UsageFormatStore._enqueue((map) {
      if (f == null) {
        map.remove(id);
      } else {
        map[id] = f.code;
      }
      if (panel != null) map[usagePanelKey(id)] = panel.code;
    }, keep: id));
  } catch (_) {}
}

/// Обновление дало ноль серверов: если ответ — Clash, запомнить вид (иначе
/// запись не трогается). Не ждётся и не бросает.
void rememberEmptySubscriptionFormat(
    String id, DecodedBody decoded, String rawBody) {
  try {
    if (!usageLooksLikeClash(decoded, rawBody)) return;
    unawaited(UsageFormatStore._enqueue(
        (map) => map[id] = UsageSubFormat.clash.code,
        keep: id));
  } catch (_) {}
}

/// Убрать из файла записи подписок, которых больше нет (сборка отчёта).
Future<void> pruneSubscriptionFormats() => UsageFormatStore._enqueue((_) {});

/// Убрать запись удалённой подписки [id]. Не ждётся и не бросает.
void forgetSubscriptionFormat(String id) {
  try {
    unawaited(UsageFormatStore._enqueue((map) => map
      ..remove(id)
      ..remove(usagePanelKey(id))));
  } catch (_) {}
}
