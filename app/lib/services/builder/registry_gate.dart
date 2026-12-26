/// §460 W1 — гард реестра на сборке конфига.
///
/// После `list.build(ctx)` и до пост-шагов каждая запись `outbounds[]`/
/// `endpoints[]`, пришедшая из источника узлов, проходит санитайзер реестра
/// ([RegistrySanitizer]). Это второй эшелон: рукописные per-protocol правила
/// парсеров остаются на месте (спека §2.5), а гард ловит то, чего они не
/// знают, — прежде всего тела JSON-источников, которые §455 переносит
/// дословно.
///
/// Почему именно на сборке, а не при разборе: гейты ядра (`min_core`,
/// `platform`) зависят от запущенного ядра, а `entry` узла от него не
/// зависит (24.1.6). Разбор-время ⚠ — волна W2.
library;

import 'dart:convert' show jsonDecode, jsonEncode;

import '../../models/node_warning.dart';
import '../../models/singbox_entry.dart';
import '../contract/body_edit.dart';
import '../contract/body_sanitizer.dart';
import '../contract/node_core_gate.dart';
import '../contract/registry.dart';
import 'core_chain_capability.dart' show kCoreBuildTags;

/// A fatal capability mismatch rejects the candidate as a whole. Callers keep
/// the last-good configuration; this error contains no profile values/secrets.
final class CoreBuildFailure implements Exception {
  const CoreBuildFailure(this.tag, this.refusal);

  final String tag;
  final CoreRefusal refusal;

  String get code => refusal.code;
  String? get path => refusal.path;

  @override
  String toString() =>
      '[$code] $tag${path == null ? '' : ' [$path]'}: '
      '${refusal.reason}';
}

/// Preflight every entry before any caller is allowed to drop or edit nodes.
void assertCoreBuildSupported(
  Iterable<SingboxEntry> entries, {
  required String coreVersion,
  Set<String>? coreBuildTags = kCoreBuildTags,
}) {
  final core = CoreInfo(version: coreVersion, tags: coreBuildTags);
  for (final entry in entries) {
    final type = entry.map['type'];
    if (type is! String || type.isEmpty) continue;
    final refusal = nodeCoreBuildFailure(type, entry.map, core);
    if (refusal != null) throw CoreBuildFailure(entry.tag, refusal);
  }
}

/// Результат прогона гарда по одной сборке.
final class RegistryGateReport {
  const RegistryGateReport(
    this.warnings,
    this.dropped, {
    this.warningsByEmittedTag = const {},
  });

  /// Строки для `emitWarnings` — как у прочих warnings сборки.
  final List<String> warnings;

  /// Записи, снятые целиком (`drop_node`): их надо убрать из конфига.
  final List<SingboxEntry> dropped;

  /// §505 — предупреждения сборки по финальному config-тегу записи.
  final Map<String, List<NodeWarning>> warningsByEmittedTag;
}

/// Прогнать санитайзер по записям узлов.
///
/// [entries] — только записи из источников: служебные outbound'ы шаблона
/// (`direct`/`block`/`dns`) и группы Направлений (`selector`/`urltest`) сюда
/// не приходят — они не тело узла (спека §2.4).
///
/// §577 — авторское тело ([SingboxEntry.authored]): вход `singbox` (правило
/// `max_when.except_sources` оставляет значение), а правки санитайзера идут
/// через точку правки (`contract/body_edit.dart`): мягкое правило тело не
/// меняет и даёт код с `applied: false`, жёсткое (`core_rejects`, `type`,
/// узловой гейт ядра) применяется. Строка отчёта у неприменённого кода
/// получает пометку `(not applied)`.
///
/// §56 (контракт 1.1.60) — до санитайзера каждую запись судит узловой гейт
/// ядра реестра ([nodeCoreRefusal]): протокол, поле или форма-диапазон с
/// `on_core_unsupported: drop_node`, чьё требование (`build_tag` — по
/// [coreBuildTags], `min_core` — по [coreVersion]) ядро не выполняет, снимает
/// запись целиком с кодом реестра. [coreBuildTags] `null` — теги неизвестны,
/// гейт по тегу не применяется.
///
/// Реестр не загружен — no-op: приложение работает как до §460.
RegistryGateReport applyRegistryGate(
  List<SingboxEntry> entries, {
  required String coreVersion,
  Set<String>? coreBuildTags = kCoreBuildTags,
  RegistryGateCache? cache,
}) {
  assertCoreBuildSupported(entries, coreVersion: coreVersion, coreBuildTags: coreBuildTags);
  final warnings = <String>[];
  final dropped = <SingboxEntry>[];
  final warningsByEmittedTag = <String, List<NodeWarning>>{};

  // Д-1 (эмулятор 19.09.2026) — СТРАХОВКА ТИПА, до и помимо реестра.
  // Запись без строкового непустого `type` — не тело sing-box, и в
  // `outbounds[]`/`endpoints[]` ей места нет. Реестр её молча пропускал
  // (`type is! String → continue`), и такое тело уезжало в конфиг как есть:
  // ядро отвечает `unknown outbound type:` и отказывает ВСЕМУ конфигу, а
  // узел при этом не назван — автоснятие 478 выключить его не может, и без
  // связи остаётся всё. Дешевле потерять один узел, чем весь конфиг.
  //
  // Код объявленный: `field_missing` с `field: type` — «в записи нет поля,
  // хотя протокол его требует; узел отброшен, ядро такую запись отвергает и
  // не запустит весь конфиг». Ровно этот случай, своей строки не нужно.
  //
  // Стоит ДО гейта загрузки реестра: страховка обязана работать и без него —
  // текста у кода тогда нет, и строка остаётся самим кодом (`registryTitle`).
  for (final entry in entries) {
    final type = entry.map['type'];
    if (type is String && type.isNotEmpty) continue;
    dropped.add(entry);
    const w = RegistryWarning(
      code: 'field_missing',
      path: 'type',
      params: {'field': 'type'},
    );
    final line = '${entry.tag}: ${w.message()} [type]';
    if (!warnings.contains(line)) warnings.add(line);
  }

  if (!ContractRegistry.I.isLoaded) {
    return RegistryGateReport(
      warnings,
      dropped,
      warningsByEmittedTag: warningsByEmittedTag,
    );
  }

  final core = CoreInfo(version: coreVersion, tags: coreBuildTags);
  final env = cache?._envKey(coreVersion, coreBuildTags);
  for (final entry in entries) {
    final type = entry.map['type'];
    if (type is! String || type.isEmpty) continue;
    final tag = entry.tag;

    // §772 (волна 3) — тело, которое в этом окружении уже было чистым,
    // гард пропускает целиком: результат был бы тем же телом без кодов.
    final key = env == null ? null : cache!._keyOf(env, entry);
    if (key != null && cache!._hit(key, env!, entry)) continue;

    // §56 — узловой гейт ядра: узел, который ядру не по силам, конфиг не
    // собирает вовсе (ядро отвергло бы его целиком), поэтому снимается до
    // санитайзера и его кодов.
    final refusal = nodeCoreRefusal(type, entry.map, core);
    if (refusal != null) {
      final w = RegistryWarning(
        code: refusal.code,
        path: refusal.path,
        params: {'reason': refusal.reason},
        ownerTag: tag,
      );
      final where = refusal.path == null ? '' : ' [${refusal.path}]';
      final line = '$tag: ${w.message()}$where';
      if (!warnings.contains(line)) warnings.add(line);
      warningsByEmittedTag.putIfAbsent(tag, () => []).add(w);
      dropped.add(entry);
      continue;
    }

    // Санитайзер переписывает и вложенные карты: авторскому телу нужен
    // нетронутый снимок, из него точка правки соберёт итог.
    final original = entry.authored
        ? (jsonDecode(jsonEncode(entry.map)) as Map).cast<String, dynamic>()
        : entry.map;
    final raw = Map<String, dynamic>.from(entry.authored
        ? (jsonDecode(jsonEncode(entry.map)) as Map).cast<String, dynamic>()
        : entry.map);
    final res = settleSanitized(
      type,
      original,
      RegistrySanitizer.sanitize(
        raw,
        scheme: type,
        coreVersion: coreVersion,
        source: entry.authored ? BodySource.singbox : BodySource.other,
      ),
      authored: entry.authored,
    );
    if (key != null &&
        res.warnings.isEmpty &&
        res.hardPaths.isEmpty &&
        res.body != null &&
        sameJsonOrdered(res.body, entry.map)) {
      // Чистое тело: выход побайтно равен входу, переписывать запись нечем.
      // Выход санитайзера — свежие карты, больше никем не держатся: он и
      // становится образцом в кэше (сверка попадания идёт по нему).
      cache!._put(key, env!, entry.authored, res.body!);
      continue;
    }
    if (res.warnings.isEmpty && res.body == null) continue;

    for (final w in res.warnings) {
      // Текст реестра на языке UI + машинный хвост с путём и значением:
      // строка уходит и в отчёт пользователю, и в Debug API.
      final line = '$tag: ${reportLineOf(w)}';
      if (!warnings.contains(line)) warnings.add(line);
      warningsByEmittedTag.putIfAbsent(tag, () => []).add(w);
    }

    if (res.body == null) {
      dropped.add(entry);
      continue;
    }
    // Тело переписывается НА МЕСТЕ: те же map-объекты уже разошлись по
    // аккумуляторам сборки (пулы Направлений, ctx.outbounds), и подменить
    // ссылку значило бы оставить половину из них со старым телом.
    applyRegistryEdits(
      entry.map,
      scheme: type,
      authored: false,
      edited: res.body!,
      warnings: const [],
    );
  }

  cache?._endGeneration();
  return RegistryGateReport(
    warnings,
    dropped,
    warningsByEmittedTag: warningsByEmittedTag,
  );
}

/// Emit a singleton list item's implicit default only when required by the
/// running core. The source record keeps its explicit value.
void omitRegistryDefaults(Map<String, dynamic> config, String coreVersion) {
  if (coreVersion.trim().isEmpty || !ContractRegistry.I.isLoaded) return;
  for (final section in const ['endpoints', 'outbounds']) {
    final entries = config[section];
    if (entries is! List) continue;
    for (final body in entries.whereType<Map>()) {
      final type = body['type'];
      if (type is! String) continue;
      final fields = ContractRegistry.I.schemaFor(type)?.fields;
      if (fields == null) continue;
      for (final field in fields.entries) {
        final items = body[field.key];
        final itemFields = field.value.items?.fields;
        if (itemFields == null || items is! List || items.length != 1) continue;
        final item = items.single;
        if (item is! Map) continue;
        for (final sub in itemFields.entries) {
          final omit = sub.value.defaultWhen?['omit'];
          final minCore = omit is Map ? omit['min_core'] : null;
          if (minCore is! String || !coreKnownAtLeast(coreVersion, minCore)) continue;
          final value = item[sub.key];
          final fallback = sub.value.defaultWhenValue;
          if (value is List && fallback is List &&
              value.length == fallback.length &&
              value.toSet().containsAll(fallback)) {
            item.remove(sub.key);
          }
        }
      }
    }
  }
}

/// §772 (волна 3) — кэш чистого вердикта гарда в памяти процесса.
///
/// Ключ — хеш обходом тела (порядок ключей и тип числа учитываются) вместе
/// с окружением (поколение реестра, версия ядра, теги сборки ядра,
/// платформа) и `authored`. Значение — образец чистого тела: узловой гейт
/// ядра не отказал, кодов и тихих правок с `core_rejects` нет, выход
/// побайтно равен входу. Попадание засчитывается только при побайтном
/// совпадении тела с образцом, поэтому коллизия хеша конфиг не меняет. Тело
/// с любым кодом или правкой каждый раз идёт полным путём: в кэше нет ни
/// текстов предупреждений, ни правленых тел.
///
/// Вытеснение — два поколения: по окончании вызова гарда остаются только
/// ключи, встреченные в нём. Кэш держит только сборка конфига
/// ([buildRegistryGateCache]); проба зовёт гард на каждый узел и идёт без
/// кэша — смена поколения на её вызовах выбивала бы ключи сборки.
final class RegistryGateCache {
  Map<int, List<_CleanBody>> _current = {};
  Map<int, List<_CleanBody>> _previous = {};

  String _envKey(String coreVersion, Set<String>? coreBuildTags) {
    final tags = coreBuildTags == null
        ? 'null'
        : (coreBuildTags.toList()..sort()).join(',');
    return '${ContractRegistry.I.generation}|$coreVersion|$tags|android';
  }

  /// Хеш обходом тела с порядком ключей и типом числа, плюс окружение и
  /// `authored`. Коллизия неверного конфига не даёт: попадание сверяется с
  /// образцом [sameJsonOrdered].
  int _keyOf(String env, SingboxEntry entry) =>
      Object.hash(env, entry.authored, _jsonHash(entry.map));

  bool _hit(int key, String env, SingboxEntry entry) {
    final now = _find(_current[key], env, entry);
    if (now != null) return true;
    final old = _find(_previous[key], env, entry);
    if (old == null) return false;
    (_current[key] ??= []).add(old);
    return true;
  }

  _CleanBody? _find(List<_CleanBody>? bucket, String env, SingboxEntry entry) {
    if (bucket == null) return null;
    for (final c in bucket) {
      if (c.authored == entry.authored &&
          c.env == env &&
          sameJsonOrdered(c.body, entry.map)) {
        return c;
      }
    }
    return null;
  }

  void _put(int key, String env, bool authored, Map<String, dynamic> body) =>
      (_current[key] ??= []).add(_CleanBody(env, authored, body));

  void _endGeneration() {
    _previous = _current;
    _current = {};
  }

  /// Число образцов, переживших последний вызов гарда (для тестов).
  int get length => _previous.values.fold(0, (a, l) => a + l.length);

  void clear() {
    _current = {};
    _previous = {};
  }
}

final class _CleanBody {
  _CleanBody(this.env, this.authored, this.body);
  final String env;
  final bool authored;
  final Map<String, dynamic> body;
}

int _jsonHash(Object? v) {
  if (v is Map) {
    var h = 0x4d;
    for (final e in v.entries) {
      h = Object.hash(h, e.key, _jsonHash(e.value));
    }
    return h;
  }
  if (v is List) {
    var h = 0x4c;
    for (final x in v) {
      h = Object.hash(h, _jsonHash(x));
    }
    return h;
  }
  if (v is int) return Object.hash(1, v);
  if (v is double) return Object.hash(2, v);
  return Object.hash(3, v);
}

/// Кэш гарда боевой сборки конфига (`build_config.dart`).
final RegistryGateCache buildRegistryGateCache = RegistryGateCache();

/// §772 (волна 3) — равенство JSON-значений с порядком ключей и типом числа:
/// то же, что совпадение `jsonEncode` обоих, без построения строк.
bool sameJsonOrdered(Object? a, Object? b) {
  if (a is Map) {
    if (b is! Map || a.length != b.length) return false;
    final ia = a.entries.iterator;
    final ib = b.entries.iterator;
    while (ia.moveNext()) {
      if (!ib.moveNext()) return false;
      if (ia.current.key != ib.current.key) return false;
      if (!sameJsonOrdered(ia.current.value, ib.current.value)) return false;
    }
    return true;
  }
  if (a is List) {
    if (b is! List || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!sameJsonOrdered(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is num) {
    return b is num && (a is int) == (b is int) && a == b;
  }
  return a == b;
}

/// §577 — строка отчёта сборки для кода реестра: текст, машинный хвост с
/// путём и значением, у неприменённого правила — пометка `(not applied)`.
String reportLineOf(RegistryWarning w) {
  final where = w.path == null
      ? ''
      : ' [${w.path}${w.value == null ? '' : '=${w.value}'}]';
  final mark = w.applied ? '' : ' (not applied)';
  return '${w.message()}$where$mark';
}

/// Mixins can add endpoints after the normal registry pass. Check their atomic
/// requirements before the config becomes eligible for application.
void assertRawCoreBuildSupported(
  Map<String, dynamic> config, {
  required String coreVersion,
  required Set<String>? coreBuildTags,
}) {
  final core = CoreInfo(version: coreVersion, tags: coreBuildTags);
  for (final key in ['outbounds', 'endpoints']) {
    final entries = config[key];
    if (entries is! List) continue;
    for (final body in entries.whereType<Map<String, dynamic>>()) {
      final type = body['type'];
      if (type is! String || type.isEmpty) continue;
      final refusal = nodeCoreBuildFailure(type, body, core);
      if (refusal != null) throw CoreBuildFailure('${body['tag'] ?? type}', refusal);
    }
  }
}
