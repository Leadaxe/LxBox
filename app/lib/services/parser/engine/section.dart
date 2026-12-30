/// §480 W1 — МОДЕЛЬ СЕКЦИИ-МАППЕРА: JSON реестра в типизированную форму.
///
/// Имена атрибутов — СТРОГО по SPEC 133 `PRIMITIVES.md` §0 (грамматика
/// заморожена 19.09.2026, sha `4a3dbf3f`) и машиночитаемой
/// `contract/schema/registry_mapper.schema.json` (`f43f86fe`). Своих имён у
/// нас нет: разъехавшееся имя — это молчаливое расхождение двух приложений,
/// то есть ровно то, ради чего затеяна кампания.
///
/// DRAFT-примитивы (§0.7: `ini_dialect`, `ini.$comment.<Section>`, `$base`,
/// служебные `$`-записи, `emit.form_from`, `round_trip: false`, `unwrap`)
/// изолированы в [DraftNames] — одно место на всю их поверхность, чтобы
/// переименование у лаунчера правилось одной правкой.
library;

import 'tlv.dart';

/// §0.7 DRAFT — имена, которые лаунчер может переименовать.
///
/// Вынесены сюда все разом, а не разбросаны по коду: это и есть «изолировать
/// чтение draft-примитивов в одном месте». Ни одно из них не является именем
/// схемы или протокола — греп-страж `engine_no_scheme_names_test.dart` это
/// проверяет.
abstract final class DraftNames {
  /// Префикс служебной записи без `maps_to` (`$multiport`, `$plaintext_port`).
  /// Такая запись в документацию не идёт и параметром источника не считается.
  static const serviceParamPrefix = r'$';

  /// Якорь пути формы, подставляемый в `source` вместо префикса.
  static const baseAnchor = r'$base';

  /// Источник «значение из комментария секции INI» (G7).
  static const iniCommentPrefix = r'ini.$comment.';

  /// Диалект INI-разбора у секции вида источника `conf`.
  static const iniDialect = 'ini_dialect';

  /// Диалект директив у секции с формой `space: directives`.
  static const directiveDialect = 'directive_dialect';

  /// Выбор формы эмита по телу (W7).
  static const emitFormFrom = 'form_from';

  /// Оболочка-распаковщик у вида источника.
  static const unwrap = 'unwrap';
}

/// Форма источника (P1, FROZEN `forms[]`).
final class MapperForm {
  const MapperForm({
    required this.id,
    this.detect,
    this.decode = const [],
    this.space = 'url',
    this.base,
    this.level,
    this.emit,
  });

  factory MapperForm.fromJson(Map<String, dynamic> j) => MapperForm(
        id: j['id'] as String? ?? '',
        detect: (j['detect'] as Map?)?.cast<String, dynamic>(),
        decode: ((j['decode'] as List?) ?? const []).toList(),
        space: j['space'] as String? ?? 'url',
        base: j['base'] as String?,
        level: j['level'] as String?,
        emit: (j['emit'] as Map?)?.cast<String, dynamic>(),
      );

  final String id;
  final Map<String, dynamic>? detect;

  /// Конвейер декодеров оболочки: `url`, `percent`, `base64`, `base64url`,
  /// `base64?`, `json`, `ini`, `tlv` (§717), `{reparse: url|authority}`.
  final List<dynamic> decode;

  /// Итоговое пространство источников: `url` | `json` | `ini`.
  final String space;

  /// DRAFT `$base` — якорь пути (xray, W5).
  final String? base;

  /// Уровень документа sing-box: `outbound` | `endpoint`.
  final String? level;

  /// **Обратный ход ЭТОЙ формы.** Перекрывает одноимённые ключи `emit`
  /// секции, пока форма выбрана.
  ///
  /// Зачем форме своё написание. Секция объявляет ОДИН набор источников на
  /// все формы, а написания у форм законно разные: у записи с фолбэком
  /// источников (`serviceName ∥ service_name ∥ path`) канон зовётся первым
  /// источником, а форма-КОНТЕЙНЕР знает только последний. Выбор «по первому
  /// источнику» уводил такую запись в ключ, которого чужой клиент не читает,
  /// и поле терялось на круге. Различие принадлежит ФОРМЕ, а не записи:
  /// переставить цепочку у записи нельзя — это меняет её набор `source`, и по
  /// норме §7.1 реестровая запись перестаёт изыматься оверлеем.
  final Map<String, dynamic>? emit;
}

/// Наложенное пространство источников (FROZEN `overlays[]`, контракт 1.1.15).
///
/// Вложенный слой чужого диалекта, адресуемый в `source` своим префиксом
/// (`extra.scMaxEachPostBytes`). Слой держится ОТДЕЛЬНО от query, а не
/// сливается с ним, потому что «кто из двух побеждает» обязана решать сама
/// запись порядком своих источников: у части полей сильнее слой, у части —
/// плоский слой, причём даже будучи пустым.
final class OverlaySpec {
  const OverlaySpec({
    required this.name,
    this.source = const [],
    this.decode = const [],
    this.flatten = const [],
  });

  factory OverlaySpec.fromJson(Map<String, dynamic> j) => OverlaySpec(
        name: j['name'] as String? ?? '',
        source: _stringList(j['source'], fallback: const []),
        decode: ((j['decode'] as List?) ?? const []).cast<String>(),
        flatten: ((j['flatten'] as List?) ?? const []).cast<String>(),
      );

  /// Префикс, под которым слой адресуется в `source`.
  final String name;

  /// Откуда берётся ТЕКСТ слоя.
  final List<String> source;

  /// Конвейер декодеров текста: `percent`, `base64?`, `base64`.
  final List<String> decode;

  /// Вложенные объекты слоя, чьи члены поднимаются в плоский слой.
  final List<String> flatten;
}

/// Разбор userinfo (P2, FROZEN `userinfo`).
final class UserinfoSpec {
  const UserinfoSpec({
    this.decode = const [],
    this.decodeRequiresSeparator,
    this.splitSep,
    this.splitLimit,
    this.into = const [],
    this.singleInto,
    this.required = false,
  });

  factory UserinfoSpec.fromJson(Map<String, dynamic> j) {
    final split = (j['split'] as Map?)?.cast<String, dynamic>();
    return UserinfoSpec(
      required: j['required'] as bool? ?? false,
      decode: ((j['decode'] as List?) ?? const []).cast<String>(),
      decodeRequiresSeparator: j['decode_requires_separator'] as String?,
      splitSep: split?['sep'] as String?,
      // `limit: 2` — резать по ПЕРВОМУ разделителю: иначе пароль с двоеточием
      // теряется (живой дефект у лаунчера).
      splitLimit: (split?['limit'] as num?)?.toInt(),
      into: ((j['into'] as List?) ?? const []).cast<String>(),
      singleInto: j['single_into'] as String?,
    );
  }

  final List<String> decode;

  /// `decode_requires_separator` (контракт 1.1.52) — признак, по которому
  /// судится, НУЖЕН ли конвейер `decode` вообще. Работает В ОБЕ СТОРОНЫ, и обе
  /// половины обязательны:
  ///
  /// - разделитель есть ВО ВХОДЕ → форма открытая, конвейер не применяется;
  /// - разделителя нет → декодер пробуется, но результат принимается ЛИШЬ
  ///   когда разделитель в нём ПОЯВИЛСЯ.
  ///
  /// Без второй половины try-decode рушит открытое ОДИНОЧНОЕ имя: у версии 4
  /// прокси-схемы userid законен сам по себе (пароля у неё нет по протоколу),
  /// но такое имя проходит RawStdEncoding и уехало бы байтами мусора. Ровно
  /// этим признаком читает и сам v2rayN, который пишет такую ссылку как
  /// base64(«user:pass») ВСЕГДА.
  final String? decodeRequiresSeparator;
  final String? splitSep;
  final int? splitLimit;
  final List<String> into;
  final String? singleInto;

  /// `required: true` — ссылка БЕЗ userinfo не узел этой схемы: элемент
  /// отбраковывается целиком. Судит ОБОЛОЧКУ, а не запись таблицы, поэтому
  /// объявлен здесь: поля, которые userinfo наполняет, приходят позициями
  /// `into`, и записи под ними у части схем нет вовсе.
  final bool required;
}

/// Метка узла (P11, FROZEN `label`).
final class LabelSpec {
  const LabelSpec({
    this.source = const ['fragment'],
    this.sourceByForm = const {},
    this.normalize = const [],
    this.valueMap = const {},
    this.fallbackTemplate,
    this.fallbackSchemeSource = 'singbox_type',
    this.fallbackScheme,
    this.fallbackServerPath,
    this.fallbackPortPath,
  });

  factory LabelSpec.fromJson(Map<String, dynamic> j) {
    final fb = (j['fallback'] as Map?)?.cast<String, dynamic>();
    // §480 — `label.source` КАРТОЙ ПО ФОРМАМ, той же записью, что и
    // `params[].source` (§0.10 PRIMITIVES): у входа с двумя формами имя узла
    // лежит в разных местах — в ключе контейнера у одной и во фрагменте
    // ссылки у другой. Плоским списком это не выражается: список пробует
    // источники ПО ОЧЕРЕДИ, и форма, у которой фрагмент не читается вовсе,
    // подхватила бы его как запасной.
    final srcRaw = j['source'];
    return LabelSpec(
      source: srcRaw is Map
          ? const []
          : _stringList(srcRaw, fallback: const ['fragment']),
      sourceByForm: srcRaw is Map
          ? srcRaw.map((k, v) =>
              MapEntry(k as String, _stringList(v, fallback: const [])))
          : const {},
      normalize: ((j['normalize'] as List?) ?? const []).cast<String>(),
      valueMap: ((j['value_map'] as Map?) ?? const {}).cast<String, dynamic>(),
      fallbackTemplate: fb?['template'] as String?,
      // §0.5 FROZEN — решение владельца: `singbox_type`. У схем, где написание
      // ссылки и тип тела совпадают, разницы нет; там, где нет (`hy2`, `ss`),
      // это решение переименовывает узлы и оформляется дельтой своей волной.
      fallbackSchemeSource: fb?['scheme_source'] as String? ?? 'singbox_type',
      // `scheme` — ЯВНОЕ написание имени в теге-фолбэке безымянного узла,
      // когда оно не равно типу тела. Совпадений нет у двух протоколов, и
      // обе разницы историчны: прежние ветки этого входа звали фолбэк
      // короткой формой. Тег И ЕСТЬ identity (`node_hash.dart`), поэтому
      // написание объявлено ДАННЫМИ, а не остаётся свойством кода: возьми
      // конвейер имя типа, у живых безымянных узлов слетели бы выбор,
      // отключения и цепочки.
      fallbackScheme: fb?['scheme'] as String?,
      // Где в ТЕЛЕ лежит адрес, которым шаблон фолбэка заполняет `{server}` и
      // `{server_port}`. По умолчанию корень (`server`/`server_port`), но у
      // схем уровня `endpoint` корневого адреса не бывает вовсе — он лежит в
      // элементе массива. Объявляется ДАННЫМИ: тег и есть identity, и
      // «откуда брать адрес» — свойство формы тела, а не ветка в коде.
      fallbackServerPath: fb?['server_path'] as String?,
      fallbackPortPath: fb?['port_path'] as String?,
    );
  }

  final List<String> source;

  /// `id` формы → её источники метки. Непустая карта ОТМЕНЯЕТ [source]:
  /// форма, которой в карте нет, метки не имеет вовсе.
  final Map<String, List<String>> sourceByForm;
  final List<String> normalize;
  final Map<String, dynamic> valueMap;
  final String? fallbackTemplate;
  final String fallbackSchemeSource;
  final String? fallbackScheme;
  final String? fallbackServerPath;
  final String? fallbackPortPath;
}

/// Правила списка (P9, FROZEN `list`).
final class ListSpec {
  const ListSpec({
    this.sep = ',',
    this.item,
    this.len,
    this.coerceScalar = false,
    this.itemMap = const {},
  });

  factory ListSpec.fromJson(Map<String, dynamic> j) => ListSpec(
        sep: j['sep'] as String? ?? ',',
        item: j['item'] as String?,
        len: (j['len'] as num?)?.toInt(),
        coerceScalar: j['coerce_scalar'] as bool? ?? false,
        itemMap: {
          for (final e in ((j['item_map'] as Map?) ?? const {}).entries)
            '${e.key}': _stringList(e.value, fallback: const []),
        },
      );

  final String sep;
  final String? item;
  final int? len;
  final bool coerceScalar;

  /// `item_map` (контракт 1.1.251) — слово списка, означающее набор:
  /// элемент, ДОСЛОВНО равный ключу, заменяется словами набора. Судится
  /// после `normalize` элемента.
  final Map<String, List<String>> itemMap;
}

/// `rows` (контракт 1.1.251, MAPPER_ENGINE §4d) — строки источника в массив
/// объектов тела.
final class RowsSpec {
  const RowsSpec({
    this.fields = const [],
    this.singleAtRoot = false,
    this.known = const {},
    this.extraCode,
  });

  factory RowsSpec.fromJson(Map<String, dynamic> j) {
    final extra = j['on_extra'] as Map?;
    return RowsSpec(
      fields: [
        for (final f in (j['fields'] as List?) ?? const [])
          RowField.fromJson((f as Map).cast<String, dynamic>()),
      ],
      singleAtRoot: j['single_at_root'] as bool? ?? false,
      known: {
        for (final k in (extra?['known'] as List?) ?? const [])
          '$k'.toLowerCase(),
      },
      extraCode: extra?['code'] as String?,
    );
  }

  final List<RowField> fields;

  /// Единственная строка кладёт свои поля в КОРЕНЬ тела, а не в массив.
  final bool singleAtRoot;

  /// Ключи объекта-строки, которые таблица читает (в нижнем регистре); за
  /// прочие ставится [extraCode].
  final Set<String> known;
  final String? extraCode;
}

/// Поле строки `rows`.
final class RowField {
  const RowField({
    required this.path,
    this.source = const [],
    this.type,
    this.normalize,
    this.valueMap = const {},
    this.defaultValue,
    this.required = false,
  });

  factory RowField.fromJson(Map<String, dynamic> j) => RowField(
        path: j['path'] as String,
        source: _stringList(j['source'], fallback: const []),
        type: j['type'] as String?,
        normalize: j['normalize'] as String?,
        valueMap: ((j['value_map'] as Map?) ?? const {}).cast<String, dynamic>(),
        defaultValue: j['default'],
        required: j['required'] as bool? ?? false,
      );

  /// Приставка источника, который читается из САМОЙ строки; прочие
  /// источники — из общего пространства: значение «для всех» служит строке
  /// умолчанием.
  static const itemPrefix = 'item.';

  final String path;
  final List<String> source;
  final String? type;
  final String? normalize;
  final Map<String, dynamic> valueMap;
  final Object? defaultValue;

  /// Строка без этого поля отбрасывается.
  final bool required;
}

/// Диалект текста директив (`directive_dialect`, контракт 1.1.251): всё, чем
/// один такой формат отличается от другого (`directive_space.dart`).
final class DirectiveDialect {
  const DirectiveDialect({
    this.commentPrefixes = const [],
    this.stripPrefix = '',
    this.nestedBlocks = const {},
    this.optionalPrefix = const [],
    this.keyed = const {},
    this.syntaxCode,
  });

  factory DirectiveDialect.fromJson(Map<String, dynamic> j) => DirectiveDialect(
        commentPrefixes:
            _stringList(j['comment_prefixes'], fallback: const []),
        stripPrefix: j['strip_prefix'] as String? ?? '',
        nestedBlocks:
            _stringList(j['nested_blocks'], fallback: const []).toSet(),
        optionalPrefix: _stringList(j['optional_prefix'], fallback: const []),
        keyed: _stringList(j['keyed'], fallback: const []).toSet(),
        syntaxCode: j['syntax_code'] as String?,
      );

  /// Начало комментария — строки и хвоста строки между словами.
  final List<String> commentPrefixes;

  /// Приставка, которую автор может написать перед именем директивы.
  final String stripPrefix;

  /// Блоки, внутри которых лежат директивы, а не материал.
  final Set<String> nestedBlocks;

  /// Слова перед именем, которыми автор называет директиву необязательной.
  final List<String> optionalPrefix;

  /// Директивы «имя → значение»: у каждого первого аргумента своё значение.
  final Set<String> keyed;

  /// Код отказа за незакрытый блок или кавычку; параметр `line`.
  final String? syntaxCode;
}

/// Правило ПОВТОРНОЙ секции INI (`ini_dialect.sections.<Name>`).
final class IniSectionRule {
  const IniSectionRule(
      {this.repeat, this.onExtraCode, this.into, this.onDropCode});

  factory IniSectionRule.fromJson(Map<String, dynamic> j) => IniSectionRule(
        repeat: j['repeat'] as String?,
        onExtraCode: ((j['on_extra'] as Map?)?['code']) as String?,
        into: j['into'] as String?,
        onDropCode: ((j['on_drop'] as Map?)?['code']) as String?,
      );

  /// `merge` (по умолчанию) | `first_only` — читается первая, прочие
  /// отбрасываются | `each` (контракт 1.1.140) — каждая секция свой
  /// экземпляр, таблица исполняется на каждом отдельно.
  final String? repeat;

  /// Код о том, что повтор отброшен; `null` — отбрасывается молча.
  final String? onExtraCode;

  /// Для `each`: путь массива тела, который собирают экземпляры
  /// (`peers[]`).
  final String? into;

  /// Для `each`: код на экземпляр, снятый до прогона за незаполненный
  /// обязательный ключ своей секции (параметры `index`, `missing`).
  final String? onDropCode;
}

/// §0.11 DRAFT — ДИАЛЕКТ разбора INI (`ini_dialect`).
///
/// Правила входа объявлены данными, а не зашиты в адаптер: «как принято в
/// wg-quick» — это один диалект из нескольких возможных, и второй (панельный
/// `.ini`, `.ovpn`) потребовал бы ветки в коде, будь первый умолчанием
/// движка. Значения по умолчанию здесь — не «правила wg-quick», а
/// нейтральный разбор INI, который диалект уточняет.
final class IniDialect {
  const IniDialect({
    this.keyCase = 'lower',
    this.valueCase = 'preserve',
    this.lineCommentPrefixes = const ['#', ';'],
    this.inlineComments = false,
    this.repeatedKey = 'last_wins',
    this.appendKeys = const {},
    this.sections = const {},
  });

  factory IniDialect.fromJson(Map<String, dynamic> j) => IniDialect(
        keyCase: j['key_case'] as String? ?? 'lower',
        valueCase: j['value_case'] as String? ?? 'preserve',
        // GRAMMAR_SYNC §0.11 — имя `line_comment_prefixes`; у секций волны W4
        // написано прежнее `comment_prefixes`. Читаются оба, потому что
        // секция приедет реестром с новым именем, а черновик сегодня несёт
        // старое, и разъехаться они не должны молча.
        lineCommentPrefixes: ((j['line_comment_prefixes'] ??
                    j['comment_prefixes']) as List?)
                ?.cast<String>() ??
            const ['#', ';'],
        inlineComments: j['inline_comments'] as bool? ?? false,
        repeatedKey: j['repeated_key'] as String? ?? 'last_wins',
        appendKeys: {
          for (final k in (j['append_keys'] as List?) ?? const [])
            (k as String).toLowerCase(),
        },
        sections: {
          for (final e
              in ((j['sections'] as Map?) ?? const {}).cast<String, dynamic>().entries)
            e.key.toLowerCase():
                IniSectionRule.fromJson((e.value as Map).cast<String, dynamic>()),
        },
      );

  /// `lower` | `preserve` — регистр ИМЁН ключей в пространстве.
  final String keyCase;

  /// `lower` | `preserve` — регистр ЗНАЧЕНИЙ.
  final String valueCase;

  /// Префиксы строчного комментария.
  final List<String> lineCommentPrefixes;

  /// Комментарий ХВОСТОМ строки значения. У wg-quick его нет: `#` внутри
  /// значения — часть значения (имя `CH-FREE#11` ровно такое).
  final bool inlineComments;

  /// `last_wins` | `first_wins` — судьба повторного ключа.
  final String repeatedKey;

  /// Контракт 1.1.266 — ключи-списки (в нижнем регистре), чьи повторы внутри
  /// секции складываются независимо от [repeatedKey]: wg-quick читает две
  /// строки `Address` как один список.
  final Set<String> appendKeys;

  /// Правила повторных секций, по имени в нижнем регистре.
  final Map<String, IniSectionRule> sections;

  IniSectionRule? sectionRule(String name) => sections[name.toLowerCase()];
}

/// Правила повторного percent-декода (FROZEN `decode_extra`).
final class DecodeExtraSpec {
  const DecodeExtraSpec({
    this.mode = 'query',
    this.passes,
    this.untilStable = false,
    this.max = 16,
    this.plusLiteral,
  });

  factory DecodeExtraSpec.fromJson(Map<String, dynamic> j) {
    final p = j['passes'];
    return DecodeExtraSpec(
      mode: j['mode'] as String? ?? 'query',
      passes: p is num ? p.toInt() : null,
      untilStable: p == 'until_stable',
      max: (j['max'] as num?)?.toInt() ?? 16,
      plusLiteral: j['plus_literal'] as bool?,
    );
  }

  final String mode;
  final int? passes;
  final bool untilStable;
  final int max;

  /// `null` — не указано явно, выводится из `format: base64*` поля (§0.4).
  final bool? plusLiteral;
}

/// Раскладка одного значения по нескольким путям (P8, FROZEN `extract`).
final class ExtractSpec {
  const ExtractSpec({required this.re, this.into = const {}});

  factory ExtractSpec.fromJson(Map<String, dynamic> j) => ExtractSpec(
        re: j['re'] as String? ?? '',
        into: ((j['into'] as Map?) ?? const {}).cast<String, dynamic>(),
      );

  final String re;

  /// Имя группы → путь тела (строкой) либо объект с `path`/`type`/`implies`.
  final Map<String, dynamic> into;
}

/// Запись таблицы: один параметр источника (FROZEN `params.<имя>`).
final class MapperParam {
  MapperParam({
    required this.name,
    this.source = const [],
    this.sourceByForm = const {},
    this.mapsTo,
    this.mapsToPresent = false,
    this.aliases = const [],
    this.type,
    this.required = false,
    this.requiredUnless = const [],
    this.selector = false,
    this.priority,
    this.merge,
    this.valueMap = const {},
    this.allow = const [],
    this.sets = const {},
    this.implies = const {},
    this.when = const {},
    this.extract,
    this.compose,
    this.list,
    this.splitInto = const {},
    this.normalize,
    this.decodeExtra,
    this.defaultFrom = const [],
    this.defaultWhen = const {},
    this.materializeDefault = false,
    this.coerceObjectToScalar,
    this.coerceScalarToList = false,
    this.flatten = const [],
    this.lift,
    this.sortKeys = false,
    this.omitKeys = const [],
    this.empty = 'absent',
    this.format,
    this.onInvalid = const {},
    this.onPresent = const {},
    this.onLenGt = const {},
    this.onNoMatch = const {},
    this.onWhenFalse = const {},
    this.onImpliesWritten = const {},
    this.onItemInvalid = const {},
    this.onEmpty = const {},
    this.valueMapCase,
    this.implicit = false,
    this.roundTripOnly,
    this.raw = const {},
  });

  factory MapperParam.fromJson(String name, Map<String, dynamic> j) {
    final srcRaw = j['source'];
    var source = <String>[];
    var byForm = <String, List<String>>{};
    if (srcRaw is String) {
      source = [srcRaw];
    } else if (srcRaw is List) {
      source = srcRaw.cast<String>();
    } else if (srcRaw is Map) {
      byForm = srcRaw.map((k, v) =>
          MapEntry(k as String, _stringList(v, fallback: const [])));
    }

    final coerce = (j['coerce'] as Map?)?.cast<String, dynamic>();
    final de = (j['decode_extra'] as Map?)?.cast<String, dynamic>();
    final ex = (j['extract'] as Map?)?.cast<String, dynamic>();
    final ls = (j['list'] as Map?)?.cast<String, dynamic>();

    return MapperParam(
      name: name,
      source: source,
      sourceByForm: byForm,
      mapsTo: j['maps_to'] as String?,
      // `maps_to: null` — ЗАЯВЛЕННОЕ «никуда не едет» (ech, padding). От
      // «ключа нет вовсе» отличается тем, что параметр объявлен и в
      // `uri_param_unknown` не попадает.
      mapsToPresent: j.containsKey('maps_to'),
      aliases: ((j['aliases'] as List?) ?? const []).cast<String>(),
      type: j['type'] as String?,
      required: j['required'] as bool? ?? false,
      requiredUnless:
          _stringList((j['required_unless'] as Map?)?['source'], fallback: const []),
      selector: j['selector'] as bool? ?? false,
      priority: (j['priority'] as num?)?.toInt(),
      merge: j['merge'] as String?,
      valueMap: ((j['value_map'] as Map?) ?? const {}).cast<String, dynamic>(),
      allow: ((j['allow'] as List?) ?? const []).cast<String>(),
      sets: ((j['sets'] as Map?) ?? const {}).cast<String, dynamic>(),
      implies: ((j['implies'] as Map?) ?? const {}).cast<String, dynamic>(),
      when: ((j['when'] as Map?) ?? const {}).cast<String, dynamic>(),
      extract: ex == null ? null : ExtractSpec.fromJson(ex),
      // `compose` ДВУХ форм (PRIMITIVES §0.12): строка-шаблон и объект
      // `{template, from, omit_when_empty}`. Здесь остаётся только строковая —
      // объектную читает эмиттер из `raw`, разбору она не нужна вовсе.
      // Слепой каст к String? ронял загрузку секции целиком, как только
      // реестр объявил объектную форму у `ws.path` (контракт 1.1.36).
      compose: j['compose'] is String ? j['compose'] as String : null,
      list: ls == null ? null : ListSpec.fromJson(ls),
      splitInto:
          ((j['split_into'] as Map?) ?? const {}).cast<String, dynamic>(),
      normalize: j['normalize'] as String?,
      decodeExtra: de == null ? null : DecodeExtraSpec.fromJson(de),
      defaultFrom: _stringList(j['default_from'], fallback: const []),
      defaultWhen:
          ((j['default_when'] as Map?) ?? const {}).cast<String, dynamic>(),
      materializeDefault: j['materialize_default'] as bool? ?? false,
      coerceObjectToScalar: coerce?['object_to_scalar'] as String?,
      coerceScalarToList: coerce?['scalar_to_list'] as bool? ?? false,
      flatten: ((j['flatten'] as List?) ?? const []).cast<String>(),
      lift: j['lift'] as String?,
      sortKeys: j['sort_keys'] as bool? ?? false,
      omitKeys: ((j['omit_keys'] as List?) ?? const []).cast<String>(),
      empty: j['empty'] as String? ?? 'absent',
      format: j['format'] as String?,
      onInvalid:
          ((j['on_invalid'] as Map?) ?? const {}).cast<String, dynamic>(),
      onPresent:
          ((j['on_present'] as Map?) ?? const {}).cast<String, dynamic>(),
      onLenGt:
          ((j['on_len_gt'] as Map?) ?? const {}).cast<String, dynamic>(),
      onNoMatch:
          ((j['on_no_match'] as Map?) ?? const {}).cast<String, dynamic>(),
      onWhenFalse:
          ((j['on_when_false'] as Map?) ?? const {}).cast<String, dynamic>(),
      onImpliesWritten: ((j['on_implies_written'] as Map?) ?? const {})
          .cast<String, dynamic>(),
      onItemInvalid:
          ((j['on_item_invalid'] as Map?) ?? const {}).cast<String, dynamic>(),
      onEmpty: ((j['on_empty'] as Map?) ?? const {}).cast<String, dynamic>(),
      valueMapCase: j['value_map_case'] as String?,
      implicit: j['implicit'] as bool? ?? false,
      roundTripOnly: j['round_trip_only'] as String?,
      raw: j,
    );
  }

  final String name;
  final List<String> source;
  final Map<String, List<String>> sourceByForm;
  final String? mapsTo;
  final bool mapsToPresent;
  final List<String> aliases;
  final String? type;
  final bool required;

  /// `required_unless.source` (контракт 1.1.294) — источники входа, любой из
  /// которых снимает [required].
  final List<String> requiredUnless;
  final bool selector;
  final int? priority;
  final String? merge;
  final Map<String, dynamic> valueMap;

  /// `allow` — написания, ПРОХОДЯЩИЕ `value_map` как есть (контракт 1.1.50).
  ///
  /// Без него «промахом» таблицы оказывается и законное значение, совпадающее
  /// с каноном ядра, и `on_invalid` снял бы годный узел. Заведён вместе с
  /// исполнением `on_invalid` у СЕЛЕКТОРА: у `$selector.network` диалекта xray
  /// таблица называет только ПЕРЕВОДИМЫЕ написания (`h2` → `http`) и те, что
  /// означают отсутствие транспорта (`tcp`/`raw`/пусто → null), а `ws`, `grpc`,
  /// `httpupgrade`, `xhttp` едут дословно — им перевод не нужен, но и мусором
  /// они не являются.
  final List<String> allow;
  final Map<String, dynamic> sets;
  final Map<String, dynamic> implies;
  final Map<String, dynamic> when;
  final ExtractSpec? extract;
  final String? compose;
  final ListSpec? list;
  final Map<String, dynamic> splitInto;
  final String? normalize;
  final DecodeExtraSpec? decodeExtra;
  final List<String> defaultFrom;
  final Map<String, dynamic> defaultWhen;
  final bool materializeDefault;
  final String? coerceObjectToScalar;
  final bool coerceScalarToList;
  final List<String> flatten;
  final String? lift;
  final bool sortKeys;

  /// Ключи карты источника (`type: object`), которые в тело не едут; регистр
  /// не значим. Действует и на обратном ходе (контракт 1.1.228).
  final List<String> omitKeys;

  /// Копия [map] без ключей [omitKeys].
  Map<String, dynamic> withoutOmittedKeys(Map<String, dynamic> map) {
    if (omitKeys.isEmpty) return map;
    final omit = {for (final k in omitKeys) k.toLowerCase()};
    return {
      for (final e in map.entries)
        if (!omit.contains(e.key.toLowerCase())) e.key: e.value,
    };
  }

  final String empty;

  /// Формат значения поля; из `base64*` выводится `decode_extra.plus_literal`
  /// (§0.4 FROZEN) — то самое «исключение из реестра, а не из списка имён».
  final String? format;
  final Map<String, dynamic> onInvalid;
  final Map<String, dynamic> onPresent;

  /// `on_len_gt: {n, action, code}` — у источника-МАССИВА больше `n`
  /// элементов, и лишние отбрасываются. Сегодня это молчаливая потеря
  /// (Q133-18: второй сервер подписки просто исчезает); запись даёт ей код,
  /// не меняя поведения.
  final Map<String, dynamic> onLenGt;

  /// `on_no_match: {action, code}` — значение не попало ни в один ключ
  /// `sets`/`value_map`. `action: drop_node` снимает узел целиком.
  final Map<String, dynamic> onNoMatch;

  /// `on_when_false: {action, code}` — код за ПОДАВЛЕНИЕ значения условием
  /// `when`: во входе значение было, но структурное правило не дало ему
  /// доехать до тела. Ставится только когда источник действительно ответил —
  /// иначе запись, чьё условие ложно на каждом втором узле, шумела бы впустую.
  final Map<String, dynamic> onWhenFalse;

  /// `on_implies_written: {action, code}` — код за то, что `implies` и вправду
  /// ДОПИСАЛ значение, которого во входе не было. Отличается от простого
  /// наличия `implies`: при занятом пути присваивание проигрывает владельцу,
  /// и сообщать не о чем.
  final Map<String, dynamic> onImpliesWritten;

  /// `on_item_invalid: {action, code}` — элемент списка не совпал с
  /// регуляркой `extract` и пропущен. Код ставится ОДИН раз на узел, сколько
  /// бы элементов ни отсеялось.
  final Map<String, dynamic> onItemInvalid;

  /// `on_empty: {code}` — код за ПУСТОЕ значение записи: источник места под
  /// него не дал вовсе либо дал пустым.
  ///
  /// Отличается от [onInvalid] тем, что судит не написание, а НАЛИЧИЕ: пустая
  /// строка форму значения не нарушает, и ни одна проверка типа её не ловит.
  /// Отличается от `required` тем, что узел ОСТАЁТСЯ: «значения нет» — это
  /// цена соединения, о которой человеку говорят, а не приговор записи.
  ///
  /// Ставится одинаково на оба написания отсутствия, потому что для тела они
  /// неразличимы: пустой хвост (`uuid:@host`) и отсутствие хвоста
  /// (`uuid@host`) дают одно и то же — значения нет.
  final Map<String, dynamic> onEmpty;

  /// `value_map_case: "sensitive"` — регистр значения ЗНАЧИМ. Общее правило
  /// обратное (живые списки шлют `NONE`), но там, где ядро сравнивает литерал
  /// точно, регистронезависимое попадание молча проглатывало бы негодное
  /// значение вместо того, чтобы дать ему доехать до тела и быть отвергнутым.
  final String? valueMapCase;

  final bool implicit;

  /// `round_trip_only: "emit"` — только обратный ход; разбором не исполняется.
  /// `"parse"` — только разбор; эмиттер молчит.
  final String? roundTripOnly;

  /// §480 W7 — СЫРОЙ JSON записи.
  ///
  /// Нужен ЭМИТТЕРУ: атрибуты обратного хода (`emit_as`, `emit_name`,
  /// `round_trip`) ещё не в замороженной грамматике, имена могут поменяться по
  /// итогам согласования с лаунчером, и заводить под каждое типизированное
  /// поле значило бы править модель на каждом переименовании. Читаются они в
  /// ОДНОМ месте — `emitter.dart`, через [EmitNames].
  final Map<String, dynamic> raw;

  // §772 (волна 4) — ответы на вопросы, которые движок задаёт записи на
  // каждом узле, считаются один раз: таблица после загрузки не меняется.
  // `late`, а не в конструкторе: значение не той формы бросает там же и
  // тогда же, где бросал прежний вопрос к карте, а не роняет загрузку секции.

  /// Контракт 1.1.63 — `deref {key, as}`: значение записи есть ссылка на
  /// соседа по документу (исполняет движок, см. `_applyDeref`).
  late final Map<String, dynamic>? deref =
      (raw['deref'] as Map?)?.cast<String, dynamic>();

  /// Контракт 1.1.202 — `fold {from, key, item, carry, cases, on_lost,
  /// on_invalid}`: свёртка массива объектов в поля тела (MAPPER_ENGINE §4b,
  /// исполняет движок, см. `_applyFold`).
  late final Map<String, dynamic>? fold =
      (raw['fold'] as Map?)?.cast<String, dynamic>();

  /// Контракт 1.1.251 — `rows`: строки источника в массив объектов тела
  /// (MAPPER_ENGINE §4d, исполняет движок, см. `_applyRows`).
  late final RowsSpec? rows = raw['rows'] is Map
      ? RowsSpec.fromJson((raw['rows'] as Map).cast<String, dynamic>())
      : null;

  /// Контракт 1.1.63 — `substitute {sep, join, tokens}`: подстановка
  /// плейсхолдеров значения из источников.
  late final Map<String, dynamic>? substitute =
      (raw['substitute'] as Map?)?.cast<String, dynamic>();

  /// Служебная запись (DRAFT `$`-префикс): у неё нет `maps_to`, и параметром
  /// источника она не считается.
  bool get isService => name.startsWith(DraftNames.serviceParamPrefix);

  /// `+` читается буквально: явное указание либо вывод из формата.
  late final bool plusLiteral =
      decodeExtra?.plusLiteral ?? (format?.startsWith('base64') ?? false);

  /// Все написания имени параметра: канон плюс алиасы. Канон — первое (§0.6).
  late final List<String> spellings =
      List.unmodifiable([name, ...aliases]);

  /// [spellings] в нижнем регистре.
  late final List<String> foldedSpellings =
      List.unmodifiable([for (final n in spellings) n.toLowerCase()]);

  /// `$value` в `when` — селектор записи (MAPPER_ENGINE §10.4).
  late final bool hasValueSelector = when.containsKey(r'$value');

  /// Образец селектора `$value`.
  late final Object? valueSelector = when[r'$value'];

  /// Код `on_when_false`.
  late final String? whenFalseCode = onWhenFalse['code'] as String?;

  /// Код `on_empty`.
  late final String? emptyCode = onEmpty['code'] as String?;

  /// `default_when: {absent: true, value: …}` со значением: «не сказано» есть
  /// значение [defaultWhenValue].
  late final bool absentDefault =
      defaultWhen['absent'] == true && defaultWhen['value'] != null;

  /// `default_when.absent`.
  late final bool defaultWhenAbsent = defaultWhen['absent'] == true;

  /// `default_when.value`.
  late final Object? defaultWhenValue = defaultWhen['value'];

  /// Ветка `sets[""]` — присваивания на ОТСУТСТВИЕ значения; `null` — ветки
  /// нет или она не объект.
  late final Map<String, dynamic>? absentSets = () {
    final v = sets[''];
    return v is Map && sets.containsKey('') ? v.cast<String, dynamic>() : null;
  }();

  /// `on_invalid.action`.
  late final Object? onInvalidAction = onInvalid['action'];

  /// `on_no_match.action`.
  late final Object? onNoMatchAction = onNoMatch['action'];

  /// `empty: significant` — пустое значение источника тоже значение.
  late final bool emptySignificant = empty == 'significant';
}

/// Одна секция-маппер: вид источника у одного протокола (FROZEN `mapper`).
final class MapperSection {
  const MapperSection({
    required this.kind,
    required this.singboxType,
    this.detect,
    this.bodySource = 'uri',
    this.forms = const [],
    this.userinfo,
    this.label = const LabelSpec(),
    this.params = const {},
    this.include = const [],
    this.overlays = const [],
    this.schemeSets = const {},
    this.typeSynonyms = const {},
    this.defaults = const {},
    this.unknownKeyAction = 'drop',
    this.unknownKeyCode,
    this.ignoredKeys = const {},
    this.nestedQuiet = const {},
    this.kindWhen = const {},
    this.iniDialect,
    this.directiveDialect,
    this.tlv,
    this.emit,
  });

  factory MapperSection.fromJson(
    String kind,
    String singboxType,
    Map<String, dynamic> j,
  ) {
    final uk = (j['unknown_key'] as Map?)?.cast<String, dynamic>();
    final params = <String, MapperParam>{};
    // Запись со значением `null` — ключ ОБЪЯВЛЕН, но телом не становится:
    // «знаем и намеренно не переносим». Отличается от отсутствия записи тем,
    // что при `unknown_key.action: keep` отсутствующая дала бы коду
    // `uri_param_unknown` повод сработать, а объявленная — нет: сообщать не о
    // чем, потеря осознанная. Значения у неё нет по построению, поэтому
    // параметром она не заводится, а пополняет набор игнорируемых ключей.
    final nullParams = <String>{};
    final rawParams = (j['params'] as Map?)?.cast<String, dynamic>() ?? const {};
    for (final e in rawParams.entries) {
      if (e.value == null) {
        nullParams.add(e.key);
        continue;
      }
      params[e.key] =
          MapperParam.fromJson(e.key, (e.value as Map).cast<String, dynamic>());
    }
    return MapperSection(
      kind: kind,
      singboxType: singboxType,
      detect: (j['detect'] as Map?)?.cast<String, dynamic>(),
      bodySource: j['body_source'] as String? ?? 'uri',
      forms: ((j['forms'] as List?) ?? const [])
          .map((f) => MapperForm.fromJson((f as Map).cast<String, dynamic>()))
          .toList(),
      userinfo: j['userinfo'] == null
          ? null
          : UserinfoSpec.fromJson((j['userinfo'] as Map).cast<String, dynamic>()),
      label: j['label'] == null
          ? const LabelSpec()
          : LabelSpec.fromJson((j['label'] as Map).cast<String, dynamic>()),
      params: params,
      include: ((j['include'] as List?) ?? const []).cast<String>(),
      overlays: ((j['overlays'] as List?) ?? const [])
          .map((o) => OverlaySpec.fromJson((o as Map).cast<String, dynamic>()))
          .toList(),
      // §717: ключи с подчёркиванием (`_delta_id`, `_why`) — пометки
      // черновика, не грамматика; в теле и в наборах схем им не место.
      schemeSets: _withoutMeta(j['scheme_sets']),
      typeSynonyms:
          ((j['type_synonyms'] as Map?) ?? const {}).cast<String, String>(),
      defaults: _withoutMeta(j['defaults']),
      unknownKeyAction: uk?['action'] as String? ?? 'drop',
      unknownKeyCode: uk?['code'] as String?,
      ignoredKeys: <String>{
        ...((uk?['ignore'] as List?) ?? const []).cast<String>(),
        ...nullParams,
      },
      nestedQuiet:
          ((uk?['nested_quiet'] as List?) ?? const []).cast<String>().toSet(),
      kindWhen: ((j['kind_when'] as Map?) ?? const {}).cast<String, dynamic>(),
      iniDialect: j[DraftNames.iniDialect] == null
          ? null
          : IniDialect.fromJson(
              (j[DraftNames.iniDialect] as Map).cast<String, dynamic>()),
      directiveDialect: j[DraftNames.directiveDialect] is Map
          ? DirectiveDialect.fromJson((j[DraftNames.directiveDialect] as Map)
              .cast<String, dynamic>())
          : null,
      tlv: j['tlv'] is Map
          ? TlvDialect.fromJson((j['tlv'] as Map).cast<String, dynamic>())
          : null,
      emit: (j['emit'] as Map?)?.cast<String, dynamic>(),
    );
  }

  /// РОД узла, объявленный ВХОДОМ, а не уцелевшими полями тела (G1).
  ///
  /// Карта «имя рода → предикат по источнику». Нужна там, где правило реестра
  /// судит тело условием `any_set`, а вход мог попросить подвид протокола и не
  /// донести НИ ОДНОГО годного поля: тело такого узла от базового протокола
  /// неотличимо, а правило (например, потолок MTU) — свойство ЗАПРОШЕННОГО
  /// протокола, и без него туннель поднимается, но данные по нему не идут.
  ///
  /// Предикат смотрит на ИСТОЧНИК, потому что к моменту суда тело уже не
  /// помнит, что в нём было.
  final Map<String, dynamic> kindWhen;

  /// Вид источника: `uri` | `xray` | `singbox` | `conf`.
  final String kind;

  /// Тип тела (`type` в карте sing-box) — его секция и строит.
  final String singboxType;

  final Map<String, dynamic>? detect;
  final String bodySource;
  final List<MapperForm> forms;
  final UserinfoSpec? userinfo;
  final LabelSpec label;
  final Map<String, MapperParam> params;
  final List<String> include;

  /// Наложенные пространства источников (FROZEN `overlays[]`).
  final List<OverlaySpec> overlays;
  final Map<String, dynamic> schemeSets;
  final Map<String, String> typeSynonyms;
  final Map<String, dynamic> defaults;
  final String unknownKeyAction;
  final String? unknownKeyCode;

  /// `unknown_key.ignore` — ключи ВИДА ИСТОЧНИКА, которые полем узла не
  /// являются и неизвестными не считаются: бухгалтерия элемента
  /// (`protocol`/`type` — по ним элемент и опознан, `tag`, `remarks` — имя,
  /// которое читает сборка документа, а не маппер одного узла).
  final Set<String> ignoredKeys;

  /// `unknown_key.nested_quiet` (контракт 1.1.52) — ПОДДЕРЕВЬЯ, молчащие
  /// целиком при частичном объявлении.
  ///
  /// Роль контейнеров в [ignoredKeys] двойная: НАВЕРХУ они молчат (полем узла
  /// контейнер не является), а ВНУТРЬ идёт обход — иначе всё, что лежит в
  /// контейнере и не названо ни одним `source`, теряется АБСОЛЮТНО МОЛЧА.
  /// `nested_quiet` называет те поддеревья, где обход не нужен: у `sockopt`
  /// объявлена лишь часть листьев, и код на остальных был бы шумом.
  final Set<String> nestedQuiet;

  /// §0.11 DRAFT — диалект разбора INI; `null` у видов источника, где входом
  /// служит не текст `.conf`.
  final IniDialect? iniDialect;

  /// Контракт 1.1.251 — диалект директив; `null` у секций, где входом служит
  /// не текст директив.
  final DirectiveDialect? directiveDialect;

  /// §717 (контракт 1.1.175) — диалект бинарного контейнера `tlv`
  /// (MAPPER_ENGINE §4a): таблица тегов формы с декодером `tlv` и обратного
  /// хода `emit.container: "tlv"`.
  final TlvDialect? tlv;

  final Map<String, dynamic>? emit;

  /// Секция с вмонтированными блоками `include` (общие tls/transports).
  MapperSection withParams(Map<String, MapperParam> merged) => MapperSection(
        kind: kind,
        singboxType: singboxType,
        detect: detect,
        bodySource: bodySource,
        forms: forms,
        userinfo: userinfo,
        label: label,
        params: merged,
        include: include,
        overlays: overlays,
        schemeSets: schemeSets,
        typeSynonyms: typeSynonyms,
        defaults: defaults,
        unknownKeyAction: unknownKeyAction,
        unknownKeyCode: unknownKeyCode,
        ignoredKeys: ignoredKeys,
        nestedQuiet: nestedQuiet,
        kindWhen: kindWhen,
        iniDialect: iniDialect,
        directiveDialect: directiveDialect,
        tlv: tlv,
        emit: emit,
      );
}

List<String> _stringList(dynamic v, {required List<String> fallback}) {
  if (v is String) return [v];
  if (v is List) return v.cast<String>();
  return fallback;
}

/// Карта секции без ключей-пометок черновика (`_delta_id`, `_why`, …):
/// всё, что начинается с `_`, — не грамматика (§717).
Map<String, dynamic> _withoutMeta(Object? raw) {
  final m = (raw as Map?) ?? const {};
  return {
    for (final e in m.entries)
      if (!e.key.toString().startsWith('_')) e.key.toString(): e.value,
  };
}
