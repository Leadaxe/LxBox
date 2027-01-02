/// §460 W1 — реестр контракта в приложении: схема тела узла и тексты кодов.
///
/// Контракт 1.1.0 (`TASKS_LXBOX.md` §24) вынес схему тела 384 полей из
/// структур ядра `1.14.1-lx.4` в `registry/`. Раньше правила «какое поле у
/// какого протокола допустимо» жили рукописными таблицами в Dart по
/// протоколу и расходились с лаунчером и с ядром на каждом пине. Теперь
/// реестр едет в assets, и по нему работает [RegistrySanitizer].
///
/// Слой: сервис без Flutter-зависимостей по существу — `rootBundle` спрятан
/// за [AssetLoader], поэтому юнит-тесты грузят реестр с диска
/// ([ContractRegistry.loadFromDirectory]) и биндинга не требуют.
///
/// Файлы читаются из `assets/contract/` — зеркала вендоренной копии
/// `app/contract/`, которое кладёт `tool/sync_contract.sh`. Зеркало в git
/// (в отличие от копии), потому что сборка без репозитория лаунчера (CI,
/// F-Droid) обязана собираться.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show AssetManifest, rootBundle;

import 'rule_conditions.dart';
import 'line_tags.dart';
import 'successor.dart';

/// Чтение файла реестра. Инъекция ради тестов: прод читает `rootBundle`,
/// тест — файловую систему, и сервис остаётся свободен от биндинга.
typedef AssetLoader = Future<String> Function(String path);

/// §566 — перечень путей бандла (для `registry/protocols/`). Инъекция ради
/// тестов: прод читает манифест ассетов (`AssetManifest`).
typedef AssetLister = Future<List<String>> Function();

/// Каталог протоколов внутри корня контракта.
const _kProtocolsDir = 'registry/protocols/';

/// Схемы-ссылки (`ref`), которые тело узла разворачивает по имени.
const _kSharedRefs = <String, String>{
  'tls': 'tls.json',
  'transports': 'transports.json',
  'multiplex': 'multiplex.json',
  'dialer': 'dialer.json',
  'dialer.common': 'dialer.json',
};

/// Общие файлы реестра БЕЗ цели `ref`: тело узла в них не спускается, их
/// читают другие слои по имени файла ([ContractRegistry.rawShared]).
///
/// §757 — `rule_conditions.json` (контракт 1.1.179): таблица условий правила
/// маршрута ([ContractRegistry.ruleConditions]).
const _kStandaloneShared = <String>[
  'source_kinds.json',
  'allowlists.json',
  _kRuleConditionsFile,
  _kPresetsFile,
];

/// Контракт 1.1.204 — реестр id пресетов обеих сторон (`registry/presets.json`):
/// отсюда правило чтения пары с разными id ([ContractRegistry.presetReadAs]).
const _kPresetsFile = 'presets.json';

/// Контракт 1.1.204 — правило чтения ссылки на пресет другой стороны
/// (`read_as` записи `registry/presets.json`): под каким своим id читать
/// ссылку и как переименовать её переменные (`{имя в файле: своё имя}`).
typedef PresetReadAs = ({String ref, Map<String, String> vars});

/// §757 — файл таблицы условий правила маршрута.
const _kRuleConditionsFile = 'rule_conditions.json';

/// Контракт 1.1.122 (`TASKS_LXBOX.md` §119 п. 1) — запись wildcard в `fields`
/// объекта. Это НЕ поле: ключи этого объекта, которых нет в `fields`,
/// копируются как есть, без `unknown_key` и без проверки. Не наследуется во
/// вложенные объекты без своего `*`. Позиция в `order` — слот эмиссии
/// сквозных ключей (по алфавиту).
///
/// В разобранных картах полей ([FieldSchema.fields], [BodySchema.fields])
/// записи `*` нет — её пропускают все обходы полей по построению; признак
/// живёт в `order` ([FieldSchema.hasWildcard], [BodySchema.hasWildcard]).
const kWildcardField = '*';

/// Описание поля тела — обёртка над картой реестра.
///
/// Атрибуты не копируются в поля класса: их 30+, читает их санитайзер
/// точечно, и лишний слой конвертации разошёлся бы со схемой на первом же
/// новом атрибуте. Геттеры — только для тех, что нужны санитайзеру.
final class FieldSchema {
  FieldSchema(this.raw)
      : _nested = null,
        _variants = null;

  /// §553 — поле, собранное разворотом ссылки ([ContractRegistry._expand]):
  /// вложенная схема уже разобрана, второй раз её из [raw] не строим.
  FieldSchema._expanded(this.raw, this._nested, this._variants);

  final Map<String, dynamic> raw;

  final Map<String, FieldSchema>? _nested;
  final Map<String, FieldSchema>? _variants;

  // Задача 772 — атрибуты, которые санитайзер читает у каждого поля каждого
  // узла, вычисляются один раз на экземпляр, как связи ниже (§549 R3): схема
  // и `raw` под ней после `load()` не меняются. Списки и карты, которые
  // геттер раньше строил заново, отдаются неизменяемыми: вызывающий,
  // который вздумает их править, упадёт, а не испортит схему.
  late final String type = raw['type'] as String? ?? 'string';

  /// Цель ссылки у НЕ развёрнутого поля (`type: ref`). После загрузки такое
  /// поле остаётся только там, где ссылку разрешить не удалось (§553).
  String? get ref => raw['ref'] as String?;

  /// §553 — из какой ссылки поле получено при развороте (`tls`, `multiplex`,
  /// `dialer`, `transports`, `dialer.common`). У объекта это граница общей
  /// суб-схемы: там действует норма §472 шаг 5 — не хватило `required`
  /// внутри неё, снимается она, а не узел.
  String? get originRef => raw['origin_ref'] as String?;

  /// §553 — поле-объект с вариантами по дискриминатору (`transport` по
  /// `type`). Ключ варианта — значение дискриминатора, вариант — объект с
  /// `order`/`fields`. `null` — вариантов у поля нет.
  String? get discriminator => raw['discriminator'] as String?;

  late final Map<String, FieldSchema>? variants = _variants ?? _parseVariants();

  Map<String, FieldSchema>? _parseVariants() {
    final v = raw['variants'];
    if (v is! Map) return null;
    return {
      for (final e in v.entries)
        e.key as String: FieldSchema((e.value as Map).cast<String, dynamic>()),
    };
  }

  /// Контракт 1.1.123 — имена вариантов в порядке `values` секции (форма
  /// рисует их в этом порядке); у поля без [variants] — пусто.
  List<String> get variantValues {
    final v = raw['variant_values'];
    if (v is List) return [for (final e in v) '$e'];
    return variants?.keys.toList() ?? const [];
  }

  /// Контракт 1.1.303 — ядро принимает этот объект и коротко, одним
  /// true/false; здесь имя члена, который такое значение задаёт.
  late final String? boolAs = raw['bool_as'] as String?;

  /// Объект на месте его короткой записи; прочее значение — как есть.
  Object? longForm(Object? value) =>
      value is bool && boolAs != null ? {boolAs!: value} : value;

  /// `forbidden_for`/`allowed_for` поля пускают схему [scheme] (лаунчер:
  /// `Field.AllowedForScheme`).
  bool allowedForScheme(String scheme) {
    if (forbiddenFor?.contains(scheme) ?? false) return false;
    final allowed = allowedFor;
    return allowed == null || allowed.isEmpty || allowed.contains(scheme);
  }

  bool get inline => raw['inline'] == true;

  /// §560 — поле пишет СБОРКА (`detour`), а не тело узла: разбор его не
  /// переносит и не снимает.
  bool get managed => raw['managed'] == true;

  /// Контракт 1.1.307 — указатель в ядре: для связей соседей поле задано при
  /// любом значении, кроме `null`, — и при 0, и при `false`.
  bool get tristate => raw['tristate'] == true;

  late final bool required = raw['required'] == true;

  /// §612 (контракт 1.1.110, PARSING_PRINCIPLES §6.3) — когда снимается
  /// обязательность ОТСУТСТВУЮЩЕГО поля: `{set, absent, code}`. `null` —
  /// атрибута нет.
  Map<String, dynamic>? get requiredUnless {
    final v = raw['required_unless'];
    return v is Map ? v.cast<String, dynamic>() : null;
  }

  /// Контракт 1.1.296 — поле действует только у своего сервера: код, который
  /// получает узел подписки. `null` — атрибута нет.
  String? get ownOnlyCode => (raw['own_only'] as Map?)?['code'] as String?;

  bool get secret => raw['secret'] == true;

  bool get allOrNothing => raw['all_or_nothing'] == true;

  /// `trim` | `lower` | `trim_lower` | `hex_only` — нормализация ДО
  /// проверки enum/format.
  late final String? normalize = raw['normalize'] as String?;

  /// §464 (W2d) — код, который ставится, если [normalize] ИЗМЕНИЛА значение.
  /// Нормализация без него молчалива (`trim_lower` у enum'ов), с ним —
  /// объявляет потерю: `0x1a2` → `01a2` это ДРУГОЙ short_id.
  late final String? normalizeCode = raw['normalize_code'] as String?;

  /// §464 (W2d) — дефолт, который ядру НУЖЕН: без поля outbound не
  /// поднимается вовсе (полоса hysteria v1 — «missing upload speed» фаталом
  /// на весь конфиг). В отличие от `default`, материализуется явно.
  ///
  /// Форма реестра: `{"absent": true, "value": 100}`; §473 (контракт 1.1.5)
  /// добавил ей условие `when` — дефолт, зависящий от РОДА узла (1360 у
  /// AmneziaWG, у обычного WireGuard поля нет вовсе).
  late final Map<String, dynamic>? defaultWhen =
      (raw['default_when'] as Map?)?.cast<String, dynamic>();

  /// §473 (контракт 1.1.5) — УСЛОВНЫЙ потолок значения.
  ///
  /// Обычный [max] действует всегда; этот — только когда выполнено `when`.
  /// Нужен там, где порог диктует не поле, а род узла: у AmneziaWG при
  /// большом `mtu` рукопожатие проходит, а данные могут не идти; у обычного
  /// WireGuard того же поля порога нет.
  ///
  /// Форма: `{max, code, when, keep?, except_sources?, note_code?}`.
  /// `keep: true` (контракт 1.1.227) — значение не заменяется ни на одном
  /// входе, узел получает `code`. `except_sources` — входы, на которых замены
  /// нет: значение остаётся, узел получает `note_code` (см. [BodySource]).
  late final Map<String, dynamic>? maxWhen =
      (raw['max_when'] as Map?)?.cast<String, dynamic>();

  /// §481 (контракт 1.1.11) — УСЛОВНЫЙ ПОРОГ снизу, зеркало [maxWhen] с
  /// тремя нарочными отличиями.
  ///
  /// Форма: `{min, code, action, absent_is_zero?, when}`.
  ///
  /// 1. **Значение НЕ заменяется.** У `max_when` завышенное число садится на
  ///    потолок; здесь подстановка минимума означала бы выдумать за
  ///    провайдера размер паддинга, от которого зависит рукопожатие.
  /// 2. **Исключения по входу нет** (`except_sources`): правило про то, что
  ///    ядро отвергает на загрузке ВСЕГО конфига, и кто написал тело —
  ///    неважно.
  /// 3. **`absent_is_zero`** — порог действует и на ОТСУТСТВУЮЩЕЕ поле: ядро
  ///    читает незаданный `s2` как 0, и «ключ защиты есть, паддинга нет» так
  ///    же фатально, как «ключ + паддинг 5». Без флага правило молчало бы
  ///    ровно на том случае, который встречается в живых подписках чаще
  ///    битого значения.
  ///
  /// Обычный [min] здесь не подошёл: он действует всегда и снял бы паддинг у
  /// каждого обычного AmneziaWG-узла, где порога нет вовсе.
  late final Map<String, dynamic>? minWhen =
      (raw['min_when'] as Map?)?.cast<String, dynamic>();

  /// Контракт 1.1.248 — `id_space`: ёмкость пространства идентификаторов.
  /// Поле — диапазон длины, сосед `alphabet` — алфавит; ядро xhttp отвергает
  /// весь конфиг, если len(alphabet)^min < `min` (см. [idSpaceMinLength]).
  /// `raised_code` (контракт 1.1.305) — нижняя граница поднимается внутри
  /// диапазона, узел остаётся с этим кодом; без атрибута — сразу `action`.
  late final Map<String, dynamic>? idSpace =
      (raw['id_space'] as Map?)?.cast<String, dynamic>();

  // §772 (волна 4) — части [defaultWhen] и [minWhen], которые санитайзер
  // спрашивает у каждого отсутствующего поля каждого узла.

  /// `default_when.absent`.
  late final bool defaultWhenAbsent = defaultWhen?['absent'] == true;

  /// `default_when.when` — условие дефолта.
  late final Object? defaultWhenCond = defaultWhen?['when'];

  /// `default_when.value`.
  late final Object? defaultWhenValue = defaultWhen?['value'];

  /// `default_when.code`.
  late final String? defaultWhenCode = defaultWhen?['code'] as String?;

  /// `default_when.core_rejects`.
  late final bool defaultWhenCoreRejects =
      defaultWhen?['core_rejects'] == true;

  /// `default_when.omit.min_core` (контракт 1.1.268): с этой версии ядро берёт
  /// дефолт само, и сборка его не пишет (`builder/omit_defaults.dart`).
  late final String? defaultWhenOmitMinCore =
      (defaultWhen?['omit'] as Map?)?['min_core'] as String?;

  /// `min_when.absent_is_zero`.
  late final bool minWhenAbsentIsZero = minWhen?['absent_is_zero'] == true;

  /// §481 (контракт 1.1.12, PARSING_PRINCIPLES §6.1) — ВЫКЛЮЧАТЕЛЬ ВНУТРИ САМОГО ОБЪЕКТА:
  /// совпали все перечисленные ключи — объект снимается ЦЕЛИКОМ и ТИХО.
  ///
  /// Форма: `{"enabled": false}`. Нужен там, где выключатель секции лежит
  /// внутри неё: у ядра `tls: {enabled: false}` значит «TLS НЕ ЗАДАН»
  /// (конструктор возвращает `(nil, nil)`), а не «TLS с выключенным флагом».
  /// [absentValues] это не выражает — он про значение САМОГО поля и только
  /// строковый.
  ///
  /// Допустим у `type: object` и у секции суб-схемы ([BodySchema.absentWhen]);
  /// у `tls` объявлен ОДИН раз, на секции, и переезжает через `ref`.
  late final Map<String, dynamic>? absentWhen =
      (raw['absent_when'] as Map?)?.cast<String, dynamic>();

  late final String? format = raw['format'] as String?;

  /// §477 (контракт 1.1.9) — регулярное выражение на строковое значение,
  /// проверяется ПОСЛЕ [normalize] и после [absentValues].
  ///
  /// Диалект — ОБЩЕЕ ПОДМНОЖЕСТВО Go RE2 и ECMAScript/Dart: без lookaround,
  /// без обратных ссылок, без inline-флагов. Совпадение по всей строке
  /// задаётся ЯКОРЯМИ В САМОМ ВЫРАЖЕНИИ (`^…$`), а не режимом проверки, —
  /// иначе одно выражение значило бы у сторон разное.
  ///
  /// Невалидное или некомпилируемое выражение санитайзер ПРОПУСКАЕТ (реестр
  /// вправе уехать вперёд кода, 24.1), поэтому опечатку обязан ловить линтер
  /// — `registry_invariant_test.dart`, группа «§477 — pattern».
  late final String? pattern = raw['pattern'] as String?;

  /// Контракт 1.1.40 — регулярное выражение на ЭЛЕМЕНТ списка
  /// (`listable_string`/`string_array`), заведено по нашему запросу
  /// 19.09.2026.
  ///
  /// Отдельное имя, а не [pattern], потому что операции разные: [pattern]
  /// судит значение ЦЕЛИКОМ, и провал одного элемента снял бы список со
  /// всеми остальными. Ядру же довольно одного негодного элемента, чтобы
  /// отвергнуть ВЕСЬ конфиг, — значит нужна операция, которая выбрасывает
  /// элемент и оставляет соседей.
  ///
  /// Диалект и обращение с некомпилируемым выражением те же, что у
  /// [pattern]. Линтер требует, чтобы атрибут стоял только у списочных
  /// типов: у скалярного поля он не сработал бы ни разу и читался бы как
  /// рабочее правило.
  String? get itemPattern => raw['item_pattern'] as String?;

  /// Контракт 1.1.40 — что делать с элементом, провалившим [itemPattern].
  ///
  /// `action` закрыт одним значением `drop_item`: уронить поле целиком
  /// умеет [onInvalid], и второе значение было бы дублем. `code` обязателен
  /// (линтер), и путь кода — ЭЛЕМЕНТ (`server_ports[0]`), иначе дедуп
  /// деградаций по паре (код, путь) схлопнул бы два разных негодных
  /// элемента одного списка в одно сообщение.
  Map<String, dynamic>? get onItemInvalid =>
      (raw['on_item_invalid'] as Map?)?.cast<String, dynamic>();

  /// §477 (контракт 1.1.9) — ЗНАЧЕНИЯ-ВЫКЛЮЧАТЕЛИ: литералы, означающие
  /// «этого нет». Проверяются после [normalize] и ДО остальных ограничений;
  /// поле в тело не пишется, кода нет, правила его не судят.
  ///
  /// Сравнение ТОЧНОЕ и только строковое. Без этого атрибута правило судило
  /// бы выключатель (`encryption: "none"`) как строку грамматики и хоронило
  /// бы узел за выключенную настройку.
  late final List<String>? absentValues = _absentValues();

  List<String>? _absentValues() {
    final v = raw['absent_values'] as List?;
    return v == null ? null : List.unmodifiable([for (final e in v) '$e']);
  }

  /// Минимальная версия ядра; ниже неё ключ снимается на сборке (24.1.6).
  late final String? minCore = raw['min_core'] as String?;

  /// Контракт 1.1.304 — порог отдельного ЗНАЧЕНИЯ, выше порога поля
  /// ([minCore]). Сравнение точное, с типом; `null` — своего порога нет.
  String? valueMinCore(Object? value) {
    for (final e in (raw['value_min_core'] as List?) ?? const []) {
      if (e is Map && e['value'] == value) return e['min_core'] as String?;
    }
    return null;
  }

  /// ОС, на которой поле работает; на прочих ключ снимается на сборке.
  late final String? platform = raw['platform'] as String?;

  /// Контракт 1.1.60 — тег сборки ядра, без которого поле ядру неизвестно.
  /// Сам по себе описателен; действует только вместе с [onCoreUnsupported].
  String? get buildTag => raw['build_tag'] as String?;

  /// Контракт 1.1.60 — узловой гейт ядра поля: `{action: drop_node, code}`.
  /// Требование того же уровня ([buildTag]/[minCore]) не выполнено → узел
  /// снимается на сборке ([nodeCoreRefusal]). Без атрибута `min_core` поля
  /// работает прежним полевым гейтом (снимается ключ).
  late final CoreUnsupported? onCoreUnsupported =
      CoreUnsupported.tryParse(raw['on_core_unsupported']);

  /// Контракт 1.1.60 — требования и уровень ФОРМЫ-ДИАПАЗОНА `N-M` у
  /// `awg_range`, когда они отличаются от числовой формы.
  late final RangeForm? rangeForm = RangeForm.tryParse(raw['range_form']);

  /// Контракт 1.1.60 — уровень протокола, который даёт заданное поле
  /// (`BodySchema.levels`), и суффикс подписи (`level_mark`). Только модель:
  /// подпись уровня узла из них пока не строится.
  String? get level => raw['level'] as String?;

  String? get levelMark => raw['level_mark'] as String?;

  num? get min => raw['min'] as num?;

  num? get max => raw['max'] as num?;

  int? get len => raw['len'] as int?;

  /// `even` | `odd` — требование к чётности длины (reality.short_id).
  String? get lenParity => raw['len_parity'] as String?;

  late final List<Object?>? values = (raw['values'] as List?)?.cast<Object?>();

  late final Map<String, dynamic>? onInvalid =
      (raw['on_invalid'] as Map?)?.cast<String, dynamic>();

  late final List<String>? forbiddenFor =
      (raw['forbidden_for'] as List?)?.cast<String>();

  late final List<String>? allowedFor =
      (raw['allowed_for'] as List?)?.cast<String>();

  /// Код для `allowed_for`/`forbidden_for`.
  String? get code => raw['code'] as String?;

  /// §469 (контракт 1.1.4) — словарь «схема → код» поверх общего [code] у
  /// `forbidden_for`. Понадобился ровно потому, что один запрет даёт разный
  /// ИСХОД у разных схем: у naive снятый `tls.utls` это потерянная настройка
  /// (`tls_field_unsupported_naive`, severity warning), а на QUIC-схемах
  /// (hysteria, hysteria2, tuic, masque) uTLS и REALITY не применились бы в
  /// принципе — снята бессмыслица, узел ничего не теряет
  /// (`tls_not_applicable_quic`, severity info).
  ///
  /// Схема без записи в словаре берёт общий [code].
  late final Map<String, String>? forbiddenCodes = _forbiddenCodes();

  Map<String, String>? _forbiddenCodes() {
    final v = raw['forbidden_codes'] as Map?;
    return v == null
        ? null
        : Map.unmodifiable(v.map((k, x) => MapEntry('$k', '$x')));
  }

  /// §469 — код запрета для [scheme]: точечный из [forbiddenCodes], иначе
  /// общий [code]. `null` — кода реестр не назвал.
  String? forbiddenCodeFor(String scheme) =>
      forbiddenCodes?[scheme] ?? code;

  // §549 R3 — связи разбираются один раз на экземпляр, а не на каждый вызов
  // геттера: санитайзер спрашивает их у каждого поля каждого узла, а схема
  // (и `raw` под ней) после `load()` не меняется.
  late final List<Map<String, dynamic>> conflicts = _relations('conflicts');

  late final List<Map<String, dynamic>> requires = _relations('requires');

  /// Значения, которые ядро принимает, но узел получает info-код.
  late final List<Map<String, dynamic>> advisory = _relations('advisory');

  /// §474 (контракт 1.1.6) — элемент связи читается в ДВУХ формах: объект
  /// `{with, code}` и голая строка.
  ///
  /// Объект — единственная форма, которую реестр пишет сегодня (схема требует
  /// `code` у каждой записи), и по ней у `vless.flow ↔ transport` появился
  /// свой код `vision_with_transport` вместо общего `field_conflict`: ядро эту
  /// пару ПРИНИМАЕТ, снимается бессмыслица, и severity у неё info, а не
  /// warning.
  ///
  /// Строка читается как `{with: <строка>}` без кода — на случай, если реестр
  /// поедет впереди клиента сокращённой записью. Дороже она нам ничего не
  /// стоит, а выкинутый молча элемент означал бы неисполненное правило связи.
  List<Map<String, dynamic>> _relations(String key) {
    final raw0 = (raw[key] as List?) ?? const [];
    final out = <Map<String, dynamic>>[];
    for (final e in raw0) {
      if (e is Map) {
        out.add(e.cast<String, dynamic>());
      } else if (e is String && e.isNotEmpty) {
        // У `conflicts` сосед зовётся `with`, у `requires` — `path`; строкой
        // записывается ровно тот ключ, который читает эта связь.
        out.add(key == 'requires' ? {'path': e} : {'with': e});
      }
    }
    return List.unmodifiable(out);
  }

  Object? get defaultValue => raw['default'];

  /// `line_tags` (контракт 1.1.271): значение — строка из тегов.
  late final LineTags? lineTags = LineTags.tryParse(raw['line_tags']);

  /// Описание элемента массива (`type: array`).
  ///
  /// Один экземпляр на поле: новый на каждый вызов терял бы свои кэши
  /// ([fields], [order]) на каждом элементе массива (пиры WireGuard).
  late final FieldSchema? items = _items();

  FieldSchema? _items() {
    final it = raw['items'];
    return it is Map ? FieldSchema(it.cast<String, dynamic>()) : null;
  }

  /// Вложенный объект: порядок + поля. Объект без `fields` (например
  /// `transport.headers`) — свободная карта, внутрь санитайзер не смотрит.
  late final List<String>? order =
      (raw['order'] as List?)?.cast<String>().toList(growable: false);

  /// Разбирается один раз: реестр иммутабелен после загрузки, а санитайзер
  /// спускается во вложенные объекты (`tls`, `tls.reality`) на каждом узле.
  late final Map<String, FieldSchema>? fields = _nested ?? _parseFields();

  Map<String, FieldSchema>? _parseFields() {
    final f = raw['fields'];
    if (f is! Map) return null;
    return {
      for (final e in f.entries)
        if (e.key != kWildcardField && e.value is Map)
          e.key as String: FieldSchema((e.value as Map).cast<String, dynamic>()),
    };
  }

  /// Контракт 1.1.122 — у вложенного объекта есть wildcard [kWildcardField]:
  /// его неописанные ключи проходят как есть. Только ЭТОТ объект — вглубь
  /// признак не наследуется.
  bool get hasWildcard {
    if (order?.contains(kWildcardField) ?? false) return true;
    final f = raw['fields'];
    return f is Map && f.containsKey(kWildcardField);
  }

  /// Контракт 1.1.122 — атрибут `form` поля (`block`, `visible_when`,
  /// `required`, `required_unless`, `min`, `max`). Читает его только модель
  /// формы (`registry_form.dart`); санитайзер, гейт и маппер — нет. `null` —
  /// поля в форме нет.
  Map<String, dynamic>? get form {
    final v = raw['form'];
    return v is Map ? v.cast<String, dynamic>() : null;
  }

  /// Контракт 1.1.122 — роль поля (`credential` | `private_key` | `variant`).
  String? get role => raw['role'] as String?;
}

/// Схема тела записи: порядок ключей + поля. Порядок нормативен — по нему
/// идут и санитайзер, и эмиттер, поэтому список warnings детерминирован
/// (24.1.1).
final class BodySchema {
  const BodySchema({
    required this.core,
    required this.order,
    required this.fields,
    this.relations = const [],
    this.absentWhen,
    this.exitCapableWhen,
    this.buildTag,
    this.minCore,
    this.onCoreUnsupported,
    this.levels = const [],
    this.form,
    this.successor,
    this.offInSubscription = false,
  });

  /// Контракт 1.1.298 — новый узел подписки приходит выключенным, пока его не
  /// включит человек (`services/subscription/network_nodes.dart`).
  final bool offInSubscription;

  /// Контракт 1.1.254 — новая форма узла для ядра не младше порога.
  final Successor? successor;

  /// Контракт 1.1.122 — секция `body.form` (`blocks`, `choices`). Читает её
  /// только модель формы (`registry_form.dart`). `null` — формы у схемы нет.
  final Map<String, dynamic>? form;

  /// Контракт 1.1.122 — у корня тела есть wildcard [kWildcardField]
  /// (эквивалент снятого `fields_unchecked` — `order: ["*"]`).
  bool get hasWildcard => order.contains(kWildcardField);

  /// Тег ядра, по которому сверен список полей.
  final String core;

  /// Контракт 1.1.60 — тег сборки и минимальная версия ядра для протокола
  /// целиком. Описательны, пока у тела нет [onCoreUnsupported].
  final String? buildTag;
  final String? minCore;

  /// Контракт 1.1.60 — узловой гейт тела: требование не выполнено → узел
  /// снимается на сборке с этим кодом ([nodeCoreRefusal]).
  final CoreUnsupported? onCoreUnsupported;

  /// Контракт 1.1.60 — уровни протокола по возрастанию (`wireguard`: awg …
  /// awg3.1). Только модель: подпись уровня узла из них пока не строится.
  final List<String> levels;

  final List<String> order;

  final Map<String, FieldSchema> fields;

  /// §481 (контракт 1.1.11) — связи уровня ТЕЛА, а не поля.
  ///
  /// `conflicts`/`requires` живут у поля и говорят про пару «я и сосед»;
  /// `ranges_disjoint` у `h1`–`h4` — свойство НАБОРА: виноват может быть любой
  /// из четырёх, и снятие одного пару не развело бы.
  ///
  /// Форма элемента: `{kind, paths, defaults?, action, code}`.
  final List<Map<String, dynamic>> relations;

  /// §481 (контракт 1.1.12) — `absent_when` секции: объявленный ОДИН раз у
  /// суб-схемы (`tls`), он при разрешении `ref` действует в каждом протоколе.
  /// Смысл и порядок — [FieldSchema.absentWhen] и PARSING_PRINCIPLES §6.1.
  final Map<String, dynamic>? absentWhen;

  /// Контракт 1.1.63 — `exit_capable_when` тела протокола (грамматика
  /// `condition`, без `source_kind`): при каком готовом теле узел годится
  /// ВЫХОДОМ — кандидатом в пул Направления. `null` — годится всегда.
  final Map<String, dynamic>? exitCapableWhen;

}

/// Контракт 1.1.60 — `on_core_unsupported`: что делать с узлом, когда
/// требование к ядру (`build_tag`/`min_core` того же уровня) не выполнено.
final class CoreUnsupported {
  const CoreUnsupported(
      {required this.action,
      required this.code,
      this.unknownVersion = false,
      this.withField});

  /// `drop_node` — снять узел, `drop` (контракт 1.1.308, только у поля) — снять
  /// поле и сказать об этом ([reportedDrops]).
  final String action;
  final String code;

  /// Неизвестная версия ядра требованию `min_core` тоже не отвечает (контракт
  /// 1.1.278, у тела протокола).
  final bool unknownVersion;

  /// Только у `drop`: о снятом поле говорится, когда рядом задано это.
  final String? withField;

  bool get dropsNode => action == 'drop_node';

  static CoreUnsupported? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final action = raw['action'];
    final code = raw['code'];
    if (action is! String || code is! String) return null;
    return CoreUnsupported(
        action: action,
        code: code,
        unknownVersion: raw['unknown_version'] == true,
        withField: raw['with'] as String?);
  }
}

/// Контракт 1.1.60 — `range_form` у `awg_range`: требования, уровень и
/// узловой гейт формы-диапазона (`N-M`).
final class RangeForm {
  const RangeForm({
    this.minCore,
    this.buildTag,
    this.level,
    this.onCoreUnsupported,
  });

  final String? minCore;
  final String? buildTag;
  final String? level;
  final CoreUnsupported? onCoreUnsupported;

  static RangeForm? tryParse(Object? raw) {
    if (raw is! Map) return null;
    return RangeForm(
      minCore: raw['min_core'] as String?,
      buildTag: raw['build_tag'] as String?,
      level: raw['level'] as String?,
      onCoreUnsupported: CoreUnsupported.tryParse(raw['on_core_unsupported']),
    );
  }
}

/// Текст кода предупреждения из `registry/warnings.json`.
final class WarningText {
  const WarningText({
    required this.code,
    required this.severity,
    required this.titleEn,
    required this.titleRu,
    required this.textEn,
    required this.textRu,
    required this.params,
    this.titlesByField = const {},
    this.causeEn,
    this.causeRu,
    this.fixEn = const [],
    this.fixRu = const [],
  });

  final String code;

  /// `info` | `warning` | `error`.
  final String severity;

  final String titleEn;
  final String titleRu;

  /// Заголовок по значению `params.field` (контракт 1.1.284): путь поля, у
  /// элемента списка без номера (`peers[].public_key`).
  final Map<String, ({String en, String ru})> titlesByField;
  final String textEn;
  final String textRu;

  /// §467 — «почему так вышло», одной строкой; контракт 1.1.1. Кода без
  /// причины в реестре быть может, и это норма: блок просто не рисуется
  /// (карточка — W2b, раздел 8 спеки 460).
  final String? causeEn;
  final String? causeRu;

  /// §467 — «что сделать», списком шагов. Пустой список = блока нет.
  final List<String> fixEn;
  final List<String> fixRu;

  /// Имена подстановок помимо неявных `path`/`value`.
  final List<String> params;
}

/// Реестр контракта — синглтон, грузится один раз в `main()` до `runApp`.
///
/// Незагруженный реестр — рабочее состояние, а не ошибка: санитайзер
/// пропускает записи, приложение живёт как до §460.
final class ContractRegistry {
  ContractRegistry._();

  static final ContractRegistry I = ContractRegistry._();

  static const _assetRoot = 'assets/contract';

  String _version = '';
  final Map<String, Map<String, dynamic>> _protocols = {};
  final Map<String, Map<String, dynamic>> _shared = {};
  final Map<String, WarningText> _warnings = {};

  /// Кэш раскрытых схем ([schemaFor]). Слот-обёртка, а не `BodySchema?`:
  /// «схемы нет» — тоже результат, и хранить его надо, иначе чужой тип
  /// (`direct`, `selector`) раскрывался бы заново на каждом узле.
  final Map<String, _SchemaSlot> _schemaCache = {};
  bool _loaded = false;

  /// §551 — ПОКОЛЕНИЕ набора протоколов: растёт на каждом изменении
  /// [_protocols] (сброс, запись протокола при загрузке, конец загрузки).
  ///
  /// Нужно кешам ВНЕ реестра, которые считаются от его протоколов
  /// (`MapperSections.typesFor`, маршрут схем ссылки): сравнить число дешевле,
  /// чем пересобирать набор на каждой ссылке, а ручной сброс из реестра в
  /// чужой кеш завязал бы слой контракта на движок разбора.
  int _generation = 0;

  int get generation => _generation;

  bool get isLoaded => _loaded;

  /// §500 — сброс синглтона после теста, чтобы загруженный реестр не
  /// остался соседям в том же изоляте.
  @visibleForTesting
  void resetForTesting() {
    _loaded = false;
    _version = '';
    _protocols.clear();
    _shared.clear();
    _warnings.clear();
    _schemaCache.clear();
    _transportCache.clear();
    _sharedCache.clear();
    _sourceTexts.clear();
    _sourceProtocols.clear();
    _ruleConditions = null;
    _generation++;
  }

  /// §652 — тексты файлов, прочитанные загрузкой (путь от корня контракта →
  /// содержимое), и состав протоколов. Копят ВСЕ загрузки, как и сам реестр
  /// (`_shared` на повторной загрузке не перечитывается).
  final Map<String, String> _sourceTexts = {};
  final Set<String> _sourceProtocols = {};

  /// §652 — снимок загруженного реестра для другого isolate (воркер
  /// регидрации подписок): там синглтон пуст, а разбор без реестра не падает,
  /// а молча деградирует. `null` — реестр не загружен (воркер тогда тоже
  /// работает без него, как и main).
  RegistrySnapshot? get snapshot => _loaded
      ? RegistrySnapshot(
          texts: Map.unmodifiable(_sourceTexts),
          protocols: List.unmodifiable(_sourceProtocols.toList()..sort()),
        )
      : null;

  /// §652 — загрузка из [snapshot] другого isolate. Файл, которого в снимке
  /// нет, читается так же, как отсутствующий ассет (бросает).
  Future<void> loadFromSnapshot(RegistrySnapshot snap) => _load(
        (rel) async =>
            snap.texts[rel] ??
            (throw StateError('registry snapshot: no $rel')),
        () async => snap.protocols,
      );

  /// Версия контракта из `contract/VERSION` (например `1.1.0`).
  String get version => _version;

  /// Загрузка из assets. [loader] и [lister] — для тестов; по умолчанию
  /// `rootBundle` и манифест ассетов.
  ///
  /// §566 — состав `registry/protocols/` берётся из МАНИФЕСТА бандла, а не
  /// из списка в коде: протокол, приехавший бампом контракта, грузится без
  /// правки Dart (`pubspec.yaml` кладёт каталог целиком).
  Future<void> load({AssetLoader? loader, AssetLister? lister}) async {
    final read = loader ?? (String p) => rootBundle.loadString(p);
    final list = lister ??
        () async =>
            (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets();
    const prefix = '$_assetRoot/$_kProtocolsDir';
    await _load(
      (rel) => read('$_assetRoot/$rel'),
      () async => _protocolFileNames(
          (await list()).where((p) => p.startsWith(prefix)).map(
                (p) => p.substring(prefix.length),
              )),
    );
  }

  /// Загрузка из каталога на диске — путь к КОРНЮ контракта (`contract`),
  /// где лежат `VERSION` и `registry/`. Для юнит-тестов: биндинг Flutter не
  /// нужен, читается та же копия, которую сверяет `check_contract_lock`.
  /// Состав `registry/protocols/` — листинг каталога (§566).
  Future<void> loadFromDirectory(String dir) async {
    await _load(
      (rel) => File('$dir/$rel').readAsString(),
      () async => _protocolFileNames(Directory('$dir/$_kProtocolsDir')
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)),
    );
  }

  /// Имена файлов протоколов без `.json`, по алфавиту: порядок загрузки не
  /// должен зависеть от того, в каком порядке их отдал манифест или ФС.
  static List<String> _protocolFileNames(Iterable<String> names) => names
      .where((n) => n.endsWith('.json') && !n.contains('/'))
      .map((n) => n.substring(0, n.length - '.json'.length))
      .toList()
    ..sort();

  Future<void> _load(
    Future<String> Function(String rel) readRaw,
    Future<List<String>> Function() listRaw,
  ) async {
    // §652 — каждый прочитанный файл и состав протоколов остаются в снимке.
    Future<String> read(String rel) async {
      final text = await readRaw(rel);
      _sourceTexts[rel] = text;
      return text;
    }

    Future<List<String>> listProtocols() async {
      final names = await listRaw();
      _sourceProtocols.addAll(names);
      return names;
    }

    _version = (await read('VERSION')).trim();

    for (final entry in _kSharedRefs.entries) {
      // dialer и dialer.common живут в одном файле — читаем один раз.
      if (_shared.containsKey(entry.value)) continue;
      _shared[entry.value] =
          jsonDecode(await read('registry/${entry.value}')) as Map<String, dynamic>;
    }

    // Контракт 1.1.41 — `source_kinds.json` цели `ref` не имеет: тело узла в
    // него не спускается, его читает опознание ИСТОЧНИКА (`documents`
    // загрузчика секций). Поэтому он грузится отдельно, а не вместе с
    // разворотом `ref`.
    //
    // Отсутствие файла — рабочее состояние, а не поломка: контракт старше
    // 1.1.41 его не несёт, и опознание тогда идёт прежним путём. Ронять на
    // нём загрузку всего реестра нельзя.
    for (final name in _kStandaloneShared) {
      if (_shared.containsKey(name)) continue;
      try {
        _shared[name] =
            jsonDecode(await read('registry/$name')) as Map<String, dynamic>;
      } catch (_) {
        // Нет файла (или он не читается) — ветки просто нет.
      }
    }

    // §566 — состав протоколов даёт каталог реестра (манифест бандла или
    // листинг на диске), а не список в коде.
    for (final scheme in await listProtocols()) {
      final data = jsonDecode(await read('$_kProtocolsDir$scheme.json'))
          as Map<String, dynamic>;
      // Ключ — singbox_type записи, а не имя файла: санитайзер получает
      // `type` из тела узла, и для схем-алиасов (hy2 → hysteria2) имя файла
      // сошлось бы не всегда.
      final singboxType = data['singbox_type'] as String? ?? scheme;
      _protocols[singboxType] = data;
      _generation++;
    }

    final warnings = jsonDecode(await read('registry/warnings.json'))
        as Map<String, dynamic>;
    final byCode = (warnings['warnings'] as Map).cast<String, dynamic>();
    // `path`/`value` подставляются всегда (text_params_implicit) — в params
    // кодов они не перечислены.
    final implicit =
        ((warnings['text_params_implicit'] as List?) ?? const []).cast<String>();
    for (final e in byCode.entries) {
      final w = (e.value as Map).cast<String, dynamic>();
      _declaredParams[e.key] =
          ((w['params'] as List?) ?? const []).cast<String>();
      _warnings[e.key] = WarningText(
        code: e.key,
        severity: w['severity'] as String? ?? 'warning',
        titleEn: w['title_en'] as String? ?? '',
        titleRu: w['title_ru'] as String? ?? '',
        titlesByField: {
          for (final MapEntry(:key, :value)
              in ((w['titles_by_field'] as Map?) ?? const {}).entries)
            if (value case {'en': final String en, 'ru': final String ru})
              '$key': (en: en, ru: ru),
        },
        textEn: w['text_en'] as String? ?? '',
        textRu: w['text_ru'] as String? ?? '',
        // §467 — контракт 1.1.1: причина строкой, способ исправления списком
        // строк. Отсутствие любого из них — норма (реестр наполняется
        // постепенно), поэтому читаются мягко и загрузку не роняют.
        causeEn: w['cause_en'] as String?,
        causeRu: w['cause_ru'] as String?,
        fixEn: _stringList(w['fix_en']),
        fixRu: _stringList(w['fix_ru']),
        params: [
          ...implicit,
          ...((w['params'] as List?) ?? const []).cast<String>(),
        ],
      );
    }

    // Перезагрузка (тесты грузят реестр не один раз) обязана сбросить кэш
    // раскрытых схем: иначе второй `load()` отдавал бы схемы первого.
    _schemaCache.clear();
    _transportCache.clear();
    _sharedCache.clear();
    _generation++;

    _loaded = true;
  }

  /// Схема тела по `type` записи sing-box. Ссылки (`ref`) уже развёрнуты
  /// все (§553, [_expand]): `transport` — поле-объект с вариантами по
  /// дискриминатору `type` ([FieldSchema.variants]).
  ///
  /// `null` — схемы нет (реестр не загружен либо тип чужой): санитайзер
  /// такую запись не трогает.
  /// §460 W2a — результат кэшируется по `singbox_type`: разбор раскрывает
  /// `ref`-ы (tls + dialer + multiplex) на КАЖДЫЙ узел, а на подписке в 2000
  /// узлов это 2000 одинаковых разворотов одной и той же схемы. Реестр
  /// иммутабелен после `load()`, схема из него — тоже, поэтому кэш безопасен.
  BodySchema? schemaFor(String singboxType) {
    final cached = _schemaCache[singboxType];
    if (cached != null) return cached.schema;
    final proto = _protocols[singboxType];
    Map<String, dynamic>? body;
    if (proto != null) body = (proto['body'] as Map?)?.cast<String, dynamic>();
    final schema = body == null ? null : _expand(body);
    _schemaCache[singboxType] = _SchemaSlot(schema);
    return schema;
  }

  /// Вариант транспорта по значению дискриминатора (`transport.type`).
  /// `null` — тип неизвестен реестру.
  BodySchema? transportVariant(String type) {
    final cached = _transportCache[type];
    if (cached != null) return cached.schema;
    final schema = _transportVariant(type);
    _transportCache[type] = _SchemaSlot(schema);
    return schema;
  }

  final Map<String, _SchemaSlot> _transportCache = {};

  BodySchema? _transportVariant(String type) {
    final body =
        (_shared['transports.json']?['body'] as Map?)?.cast<String, dynamic>();
    if (body == null) return null;
    final variant = (body['variants'] as Map?)?[type];
    if (variant is! Map) return null;
    final v = variant.cast<String, dynamic>();
    return BodySchema(
      core: body['core'] as String? ?? '',
      order: ((v['order'] as List?) ?? const []).cast<String>(),
      fields: _fieldsOf(v),
    );
  }

  /// Схема общей суб-схемы по имени `ref` (`tls`, `multiplex`, `dialer`,
  /// `dialer.common`). Транспорты сюда не ходят — у них дискриминатор.
  ///
  /// §549 R1 — результат кэшируется по имени `ref`, как [schemaFor] и
  /// [transportVariant]: санитайзер спрашивает `tls`/`dialer.common` на каждое
  /// поле-ссылку каждого узла (§548: без кэша это ~40 % гарда), а реестр
  /// иммутабелен после `load()`. Сброс — вместе с остальными кэшами.
  BodySchema? sharedSchema(String ref) {
    final cached = _sharedCache[ref];
    if (cached != null) return cached.schema;
    final schema = _sharedSchema(ref);
    _sharedCache[ref] = _SchemaSlot(schema);
    return schema;
  }

  final Map<String, _SchemaSlot> _sharedCache = {};

  BodySchema? _sharedSchema(String ref) {
    final file = _kSharedRefs[ref];
    if (file == null) return null;
    final data = _shared[file];
    if (data == null) return null;
    // `dialer.common` — секция `common` того же файла.
    final section = ref == 'dialer.common' ? 'common' : 'body';
    final body = (data[section] as Map?)?.cast<String, dynamic>();
    if (body == null || body.containsKey('variants')) return null;
    return _expand(body);
  }

  /// Текст кода из `warnings.json`; `null` — кода в реестре нет.
  WarningText? textFor(String code) => _warnings[code];

  /// Параметры, которые код объявил САМ (`params` записи), без неявных
  /// `path`/`value` (`text_params_implicit`), в порядке объявления.
  List<String> declaredParams(String code) =>
      _declaredParams[code] ?? const [];

  final Map<String, List<String>> _declaredParams = {};

  /// §480 — СЫРОЙ JSON протокола по `singbox_type`.
  ///
  /// Нужен движку маппера: он читает секции (`mappers.<kind>`), которых нет в
  /// [BodySchema] — та описывает ТЕЛО, а секция-маппер описывает превращение
  /// источника в тело. Раскрывать её в типизированную форму здесь нечем:
  /// грамматика секций своя ([MapperSection]), и живёт она в пакете движка.
  ///
  /// `null` — протокола нет (реестр не загружен либо тип чужой).
  Map<String, dynamic>? rawProtocol(String singboxType) =>
      _protocols[singboxType];

  /// Контракт 1.1.99 — ядро держит узел этого `type` в `endpoints[]`, а не
  /// в `outbounds[]`: `kind` записи протокола — `endpoint`. Единственный
  /// источник этого знания — реестр; тип вне реестра — `false`.
  bool isEndpointType(String singboxType) =>
      _protocols[singboxType]?['kind'] == 'endpoint';

  /// Контракт 1.1.99/1.1.122 — у типа есть схема тела в реестре. Узел такого
  /// типа без своей модели в приложении (`openvpn-client`, `openconnect`)
  /// принимается из любого источника, а тело судит санитайзер по реестру
  /// (поля, которых реестр не описал, проходят через wildcard `*`).
  bool knowsType(String singboxType) => schemaFor(singboxType) != null;

  /// Приходит ли тип узлом из чужого sing-box JSON: в `sources` записи
  /// протокола есть `singbox`. `chain` собирается в форме, `sources` у него
  /// нет, и подписка его не приносит.
  bool acceptsSingboxNode(String singboxType) =>
      (_protocols[singboxType]?['sources'] as List?)?.contains('singbox') ??
      false;

  /// Контракт 1.1.272 (`internal_types`) — тип, который ядро создаёт себе само и
  /// в конфиге отвергает (`chain-hop`).
  bool isInternalType(String singboxType) => _protocols.values.any((p) =>
      (p['internal_types'] as List?)?.contains(singboxType) ?? false);

  /// Контракт 1.1.122 (`node_materialize.go` лаунчера) — описано ли у схемы
  /// протокола поле [name] в КОРНЕ тела. Wildcard полем не считается: адрес
  /// узла (`server`/`server_port`) дописывается в тело только при описанном
  /// поле, каждое отдельно — у `openconnect` нет `server_port`, и под `*`
  /// дописанный ключ ушёл бы в ядро без проверки.
  bool describesRootField(String singboxType, String name) =>
      name != kWildcardField &&
      (schemaFor(singboxType)?.fields.containsKey(name) ?? false);

  /// §480 W5 — имена загруженных протоколов.
  ///
  /// Нужны загрузчику секций, чтобы перебрать секции вида источника, не
  /// перечисляя протоколы в коде (в пакете движка имён схем быть не должно).
  Iterable<String> get protocolNames => _protocols.keys;

  /// Поля корня тела с `own_only` у всех схем.
  Set<String> get ownOnlyFieldNames => {
        for (final type in _protocols.keys)
          for (final MapEntry(:key, :value)
              in (schemaFor(type)?.fields ?? const {}).entries)
            if (value.ownOnlyCode != null) key,
      };

  /// §480 — СЫРОЙ JSON общего файла по имени (`tls.json`, `transports.json`).
  ///
  /// Движку маппера нужны `blocks` — исполняемые записи общих блоков по
  /// диалектам; [sharedSchema] отдаёт только схему ТЕЛА и про них не знает.
  Map<String, dynamic>? rawShared(String fileName) => _shared[fileName];

  /// §571 — значения списка `allowlists.<name>.values` из
  /// `registry/allowlists.json`; `null` — реестр не загружен или списка нет.
  /// Списки — данные контракта (поля-условия правил, контракт 1.1.81):
  /// читатель не держит имён полей в коде.
  Set<String>? allowlistValues(String name) {
    final lists = _shared['allowlists.json']?['allowlists'];
    if (lists is! Map) return null;
    final values = (lists[name] as Map?)?['values'];
    if (values is! List) return null;
    return values.whereType<String>().toSet();
  }

  /// §757 — таблица условий правила маршрута (`registry/rule_conditions.json`);
  /// `null` — реестр не загружен или файла нет (контракт старше 1.1.179).
  /// Разбирается один раз на загрузку.
  RuleConditionTable? get ruleConditions {
    final cached = _ruleConditions;
    if (cached != null) return cached;
    final raw = _shared[_kRuleConditionsFile];
    if (raw == null) return null;
    return _ruleConditions = RuleConditionTable.fromJson(raw);
  }

  RuleConditionTable? _ruleConditions;

  /// Контракт 1.1.204 — id пресета в файле → правило чтения (`read_as`
  /// записей `registry/presets.json`). Пусто — реестр не загружен, файла нет
  /// или пар нет: ссылки читаются как прежде. Имён пресетов в коде нет —
  /// пары объявляет реестр.
  Map<String, PresetReadAs> get presetReadAs {
    final presets = _shared[_kPresetsFile]?['presets'];
    if (presets is! Map) return const {};
    final out = <String, PresetReadAs>{};
    for (final e in presets.entries) {
      final ra = e.value is Map ? (e.value as Map)['read_as'] : null;
      if (e.key is! String || ra is! Map) continue;
      final ref = ra['ref'];
      if (ref is! String || ref.isEmpty) continue;
      final vars = ra['vars'];
      out[e.key as String] = (
        ref: ref,
        vars: {
          if (vars is Map)
            for (final v in vars.entries)
              if (v.key is String && v.value is String)
                v.key as String: v.value as String,
        },
      );
    }
    return out;
  }

  /// Разворот секции `body` — все ссылки разрешаются здесь, один раз при
  /// загрузке, и читатель схемы видит уже развёрнутые поля (§553). Три ветки,
  /// зеркало лаунчера (`core/config/registry/registry.go`, `resolveSection`):
  ///
  /// 1. `inline: true` (`__dialer`) — поля суб-схемы вливаются плоско на
  ///    место слота в `order`, без дублей;
  /// 2. ссылка с точкой на плоскую суб-схему (`dialer.common`,
  ///    `dialer.common.network`) — поле суб-схемы ([_resolveNamedRef]) с
  ///    атрибутами обёртки поверх ([_mergeRefAttrs]);
  /// 3. прочие (`tls`, `multiplex`, `dialer`, `transports`) — поле-объект со
  ///    вложенной схемой ([_refAsObject]).
  ///
  /// Не разрешённая ссылка остаётся обёрткой `type: ref`: реестр, который
  /// едет впереди клиента, не должен ронять загрузку. Такую ссылку ловит
  /// `registry_load_test`.
  BodySchema _expand(Map<String, dynamic> body) {
    final rawFields = _fieldsOf(body);
    final rawOrder = ((body['order'] as List?) ?? const []).cast<String>();

    final order = <String>[];
    final fields = <String, FieldSchema>{};
    for (final key in rawOrder) {
      // Контракт 1.1.122 — wildcard: не поле, в `fields` его нет; в `order`
      // остаётся как слот эмиссии и признак [BodySchema.hasWildcard].
      if (key == kWildcardField) {
        if (!order.contains(key)) order.add(key);
        continue;
      }
      final f = rawFields[key];
      if (f == null) continue;
      if (f.inline && f.ref != null) {
        final sub = sharedSchema(f.ref!);
        if (sub == null) continue;
        // Поля dialer занимают место слота `__dialer` — ровно там, где
        // структура ядра держит DialerOptions.
        for (final k in sub.order) {
          final sf = sub.fields[k];
          // Wildcard вливаемой суб-схемы к телу не относится (не наследуется).
          if (sf == null || fields.containsKey(k)) continue;
          order.add(k);
          fields[k] = sf;
        }
        continue;
      }
      order.add(key);
      fields[key] = f.type == 'ref' && f.ref != null
          ? (_resolveRef(key, f, f.ref!) ?? f)
          : f;
    }
    // Поля вне `order` (схема их иметь не должна, но молча терять их нельзя:
    // иначе неописанный в order ключ выглядел бы неизвестным и снимался).
    for (final e in rawFields.entries) {
      if (fields.containsKey(e.key)) continue;
      if (e.value.inline) continue;
      final f = e.value;
      order.add(e.key);
      fields[e.key] = f.type == 'ref' && f.ref != null
          ? (_resolveRef(e.key, f, f.ref!) ?? f)
          : f;
    }

    return BodySchema(
      core: body['core'] as String? ?? '',
      order: order,
      fields: fields,
      relations: [
        for (final e in (body['relations'] as List?) ?? const [])
          if (e is Map) e.cast<String, dynamic>(),
      ],
      absentWhen: (body['absent_when'] as Map?)?.cast<String, dynamic>(),
      exitCapableWhen:
          (body['exit_capable_when'] as Map?)?.cast<String, dynamic>(),
      buildTag: body['build_tag'] as String?,
      minCore: body['min_core'] as String?,
      onCoreUnsupported: CoreUnsupported.tryParse(body['on_core_unsupported']),
      levels: [
        for (final e in (body['levels'] as List?) ?? const []) '$e',
      ],
      form: (body['form'] as Map?)?.cast<String, dynamic>(),
      offInSubscription: body['off_in_subscription'] == true,
      successor: body['successor'] == null
          ? null
          : Successor.tryParse(
              body['successor'],
              dialer: sharedSchema('dialer')?.order ?? const [],
            ),
    );
  }

  /// §553 — ветки 2 и 3 разворота. `null` — ссылку разрешить нечем (нет
  /// суб-схемы, нет поля, неоднозначный `desc_en`).
  FieldSchema? _resolveRef(String name, FieldSchema src, String ref) {
    final parts = ref.split('.');
    // `dialer.common.network` — секция `dialer.common`, поле названо явно.
    final section = parts.length >= 3 ? parts.take(2).join('.') : ref;
    if (section == 'transports') return _transportsAsObject(src);
    final sub = sharedSchema(section);
    if (sub == null) return null;
    if (ref.contains('.') && sub.fields.isNotEmpty) {
      final target = _resolveNamedRef(name, src, parts, sub);
      if (target == null) return null;
      return _mergeRefAttrs(src, target, section);
    }
    return _refAsObject(src, sub, section);
  }

  /// Поле плоской суб-схемы, на которое указывает ссылка. Порядок, как у
  /// лаунчера (`resolveNamedRef`): явное имя в ссылке → собственное имя поля
  /// → единственное поле с тем же `desc_en`. Неоднозначность — ошибка
  /// реестра, поле не выбирается.
  static FieldSchema? _resolveNamedRef(
      String name, FieldSchema src, List<String> parts, BodySchema sub) {
    if (parts.length >= 3) return sub.fields[parts.skip(2).join('.')];
    final own = sub.fields[name];
    if (own != null) return own;
    final desc = src.raw['desc_en'];
    if (desc is! String || desc.isEmpty) return null;
    FieldSchema? found;
    for (final k in sub.order) {
      final f = sub.fields[k];
      if (f == null || f.raw['desc_en'] != desc) continue;
      if (found != null) return null;
      found = f;
    }
    return found;
  }

  /// Атрибуты обёртки поверх поля суб-схемы (лаунчер: `mergeRefAttrs`).
  /// Обёртка может УЖЕСТОЧИТЬ `required` и задать `code`, `forbidden_for`,
  /// `allowed_for`, `forbidden_codes`; правила значения (`on_invalid`,
  /// `normalize`, `default_when`, `min_when`, `max_when`, связи) — только из
  /// суб-схемы. Описание (`desc_*`, `impl`) — обёртки: это текст про поле
  /// ЭТОЙ схемы (`masque.network_list`), а не про общее правило.
  static FieldSchema _mergeRefAttrs(
      FieldSchema src, FieldSchema target, String section) {
    final raw = <String, dynamic>{...target.raw, 'origin_ref': section};
    final w = src.raw;
    if (w['required'] == true) raw['required'] = true;
    for (final k in const [
      'code',
      'forbidden_for',
      'allowed_for',
      'forbidden_codes',
      'desc_en',
      'desc_ru',
      'impl',
    ]) {
      final v = w[k];
      if (v == null || (v is String && v.isEmpty)) continue;
      if ((v is List && v.isEmpty) || (v is Map && v.isEmpty)) continue;
      raw[k] = v;
    }
    // Контракт 1.1.123 — правила формы у ref-поля схемы: `server` у одной
    // схемы обязателен в форме, у другой его в форме нет вовсе. Пустой
    // `form: {}` значим (поле в форме без своих правил).
    if (w['form'] is Map) raw['form'] = w['form'];
    return FieldSchema(Map.unmodifiable(raw));
  }

  /// Ссылка на общую суб-схему как поле-объект (лаунчер: `refAsObject`).
  /// Атрибуты обёртки (`required`, `code`, `desc_*`, гейты) — у поля;
  /// `absent_when` объявлен один раз у суб-схемы и переезжает сюда, если
  /// обёртка не задала свой.
  static FieldSchema _refAsObject(
      FieldSchema src, BodySchema sub, String section) {
    final raw = _wrapperAttrs(src, section);
    raw['order'] = List<String>.unmodifiable(sub.order);
    raw['fields'] = {
      for (final k in sub.order)
        if (sub.fields[k] != null) k: sub.fields[k]!.raw,
    };
    final aw = src.raw['absent_when'] ?? sub.absentWhen;
    if (aw != null) raw['absent_when'] = aw;
    return FieldSchema._expanded(
        Map.unmodifiable(raw), Map.unmodifiable(sub.fields), null);
  }

  /// `transports` — вариантная суб-схема: поле-объект с вариантами по
  /// дискриминатору (`type`). Варианты — те же, что отдаёт
  /// [transportVariant].
  FieldSchema? _transportsAsObject(FieldSchema src) {
    final body =
        (_shared['transports.json']?['body'] as Map?)?.cast<String, dynamic>();
    final disc = body?['discriminator'];
    final vs = body?['variants'];
    if (disc is! String || disc.isEmpty || vs is! Map) return null;
    final variants = <String, FieldSchema>{};
    for (final e in vs.entries) {
      final v = transportVariant(e.key as String);
      if (v == null) continue;
      variants[e.key as String] = FieldSchema._expanded(
        Map.unmodifiable(<String, dynamic>{
          'type': 'object',
          'order': v.order,
          'fields': {for (final f in v.fields.entries) f.key: f.value.raw},
        }),
        Map.unmodifiable(v.fields),
        null,
      );
    }
    final raw = _wrapperAttrs(src, 'transports');
    raw['discriminator'] = disc;
    // Контракт 1.1.123 — порядок вариантов для формы: `values` секции.
    raw['variant_values'] = List<String>.unmodifiable([
      for (final v in (body?['values'] as List?) ?? vs.keys)
        if (variants.containsKey('$v')) '$v',
    ]);
    raw['variants'] = {for (final e in variants.entries) e.key: e.value.raw};
    return FieldSchema._expanded(
        Map.unmodifiable(raw), null, Map.unmodifiable(variants));
  }

  static Map<String, dynamic> _wrapperAttrs(FieldSchema src, String section) =>
      <String, dynamic>{
        for (final e in src.raw.entries)
          if (e.key != 'type' && e.key != 'ref' && e.key != 'inline')
            e.key: e.value,
        'type': 'object',
        'origin_ref': section,
      };

  Map<String, FieldSchema> _fieldsOf(Map<String, dynamic> section) {
    final f = section['fields'];
    if (f is! Map) return const {};
    return {
      for (final e in f.entries)
        if (e.key != kWildcardField && e.value is Map)
          e.key as String: FieldSchema((e.value as Map).cast<String, dynamic>()),
    };
  }
}

/// Слот кэша схем: отличает «ещё не считали» от «схемы нет».
final class _SchemaSlot {
  const _SchemaSlot(this.schema);

  final BodySchema? schema;
}

/// §467 — массив строк из реестра (`fix_en`/`fix_ru`). Не массив или его
/// отсутствие — пустой список: реестр вправе ехать впереди клиента, и
/// незнакомая форма поля загрузку не роняет.
List<String> _stringList(Object? v) {
  if (v is! List) return const [];
  return [for (final e in v) if (e is String) e];
}

/// `mtu`, который получает AmneziaWG-узел БЕЗ своего `mtu`, — по реестру
/// (`wireguard.body.fields.mtu.default_when.value`).
///
/// Правило исполняет санитайзер, по телу, на всех входах. Геттер нужен там,
/// где санитайзер до значения не дотягивается: модель узла из JSON и разбор
/// без загруженного реестра (тогда — [kAwgMtuFallback]). Написанное значение
/// не меняется никогда; предупреждение о большом ставит санитайзер.
///
/// §566 — [type] — тип тела узла (`entry.type`), по нему схема ищется в
/// реестре; имени протокола здесь нет.
int awgMtuDefaultByRegistry(String type) {
  final value =
      ContractRegistry.I.schemaFor(type)?.fields['mtu']?.defaultWhen?['value'];
  return value is num ? value.toInt() : kAwgMtuFallback;
}

/// Дефолтный `mtu` AmneziaWG, когда реестр не загружен: без поля ядро взяло бы
/// 1408 (решение владельца 19.12.2026 — 1360).
const kAwgMtuFallback = 1360;

/// §652 — тексты файлов реестра и состав протоколов: вход [ContractRegistry.loadFromSnapshot]
/// в другом isolate. Только строки — пересылается как есть.
final class RegistrySnapshot {
  const RegistrySnapshot({required this.texts, required this.protocols});

  /// Путь от корня контракта (`VERSION`, `registry/…`) → содержимое файла.
  final Map<String, String> texts;

  /// Имена файлов `registry/protocols/` без `.json`.
  final List<String> protocols;
}
