/// §480 W1 — ПРОСТРАНСТВО ИСТОЧНИКОВ: единственное, через что запись секции
/// получает значение.
///
/// Норма — SPEC 133 лаунчера, `PRIMITIVES.md` §1.1 и `SCHEMES.md` §0.1. Смысл
/// устройства в том, что у движка НЕТ доступа ни к чему, что запись не
/// объявила именем источника: «читаем мимо реестра» становится невозможным
/// конструктивно, а не по договорённости.
///
/// Имена источников (адресуются строкой в `source`):
///
/// ```
/// scheme        host            query.<name>      json.<path>
/// userinfo      port            fragment          ini.<Section>.<Key>
/// userinfo.user port_raw        path              ini.$comment.<Section>
/// userinfo.pass authority
/// ```
///
/// `json.*` и `ini.*` заведены СРАЗУ, хотя W1 исполняет только вид источника
/// `uri`: секции-мапперы по видам источника (`mappers.<kind>`, P14) — это
/// решение владельца, и пространство обязано их принимать без правки движка
/// (волны W5 — INI, Xray-JSON, sing-box-JSON).
library;

/// Упорядоченная пара «имя параметра → значение» с регистронезависимым
/// доступом.
///
/// Порядок — не косметика. Норма (`PRIMITIVES.md` §15.5): при ДВУХ написаниях
/// одного имени в одной ссылке (`?sni=a&SNI=b`) побеждает точное совпадение с
/// каноном, а при его отсутствии — ПЕРВОЕ по порядку появления. У лаунчера
/// сегодня здесь дефект: `queryGetFold` обходит Go-map, и победитель
/// недетерминирован между запусками. Список пар — то, чем этот дефект
/// исключается у нас.
final class QueryPairs {
  QueryPairs(this.pairs);

  /// Пары в порядке появления в ссылке. Имя — КАК НАПИСАНО.
  final List<(String, String)> pairs;

  static final QueryPairs empty = QueryPairs(const []);

  /// Значение по имени: точное совпадение в приоритете, иначе первое
  /// совпадение без учёта регистра.
  ///
  /// Дубли одного написания (`?fp=a&fp=b`) — берётся первый: сегодняшнее
  /// поведение обеих сторон, зафиксировано нормой явно.
  String? get(String name) =>
      _byExact[name] ?? _byLower[name.toLowerCase()];

  /// §772 (волна 3) — индекс «имя → первое значение» точного написания:
  /// тот же ответ, что проход по парам до первого совпадения.
  late final Map<String, String> _byExact = () {
    final m = <String, String>{};
    for (final p in pairs) {
      m.putIfAbsent(p.$1, () => p.$2);
    }
    return m;
  }();

  /// Имя в нижнем регистре → значение ПЕРВОЙ пары с таким именем. Строится
  /// один раз на экземпляр: маппер спрашивает десятки имён, в ссылке их
  /// единицы, и каждый промах иначе заново переводил бы в нижний регистр все
  /// имена пар (задача 772, на 5 тыс. узлов поиск 120 → 68 мс).
  /// §772 (волна 3) — есть ли пара, чьё имя в нижнем регистре равно
  /// [lowerName]. То же, что `get(name) != null` для любого написания
  /// с `name.toLowerCase() == lowerName`: точное совпадение — частный случай.
  bool hasFolded(String lowerName) => _byLower.containsKey(lowerName);

  late final Map<String, String> _byLower = () {
    final m = <String, String>{};
    for (final p in pairs) {
      m.putIfAbsent(p.$1.toLowerCase(), () => p.$2);
    }
    return m;
  }();

  /// Есть ли имя (в любом регистре). Отличается от `get() != null` только
  /// читаемостью места вызова: пустое значение — это «ключ есть».
  bool has(String name) => get(name) != null;

  /// Имена как написаны, в порядке появления.
  Iterable<String> get names => pairs.map((p) => p.$1);
}

/// Результат работы лексера: плоское пространство имён одной записи.
///
/// Форма (P1) решает, чем пространство заполнено: `space: url` даёт
/// scheme/authority/query/fragment, `space: json` — [json], `space: ini` —
/// [ini]. Поля не взаимоисключающие: у формы с `reparse` заполнены оба.
final class SourceSpace {
  const SourceSpace({
    this.formId = '',
    this.scheme = '',
    this.authority = '',
    this.userinfo = '',
    this.userinfoUser,
    this.userinfoPass,
    this.host = '',
    this.port,
    this.portRaw = '',
    this.path = '',
    this.fragment = '',
    QueryPairs? query,
    this.json,
    this.jsonBase,
    this.ini,
    this.iniInstances = const {},
    this.directives = false,
    this.optionalKeys = const {},
  }) : _query = query;

  final QueryPairs? _query;

  /// `id` формы, которая построила пространство (для `when.$form` и карты
  /// `source` по формам).
  final String formId;

  /// Схема КАК НАПИСАНА в ссылке: алиас не разворачивается в канон, регистр
  /// не трогается.
  final String scheme;

  /// Сырая authority до разбора — `user@host:443,20000-30000` целиком.
  final String authority;

  /// Userinfo СЫРОЙ: без percent-декода и без резки по `:`. И то, и другое —
  /// работа секции (`uri.userinfo`, P2), а не лексера.
  final String userinfo;

  /// Части userinfo после резки секцией; `null` — секция не резала.
  final String? userinfoUser;
  final String? userinfoPass;

  /// Хост без скобок IPv6: `[::1]` даёт `::1`. Скобки — синтаксис authority,
  /// а не часть адреса, и в тело они не едут ни у одной схемы.
  final String host;

  /// Порт числом; `null` — порта нет или он не число (multi-port authority).
  final int? port;

  /// СЫРАЯ строка порта: `443,20000-30000` целиком. Из неё читается
  /// multi-port, который в [port] не помещается.
  final String portRaw;

  /// Путь ссылки (после authority, до `?`), сырой.
  final String path;

  /// Фрагмент сырой (percent не снят): `+` во фрагменте литерален, и
  /// декодирует его метка (`label.source`), а не лексер.
  final String fragment;

  /// Query упорядоченным списком пар, значения СЫРЫЕ.
  QueryPairs get query => _query ?? QueryPairs.empty;

  /// Пространство `json` (формы `space: json`): Xray/sing-box/v2rayN.
  final Map<String, dynamic>? json;

  /// Якорь пути формы: значение `base` подставляется в `source` вместо
  /// `$base`. Одна таблица обслуживает разные раскладки одного диалекта
  /// (`settings.vnext.0`, `settings.servers.0`, плоская форма) — без якоря
  /// пришлось бы держать три копии записей (§4 НОРМЫ).
  final String? jsonBase;

  /// Пространство `ini` (формы `space: ini`): `Section.Key` в нижнем
  /// регистре, плюс `$comment.<Section>`.
  final Map<String, String>? ini;

  /// Контракт 1.1.140 — экземпляры секций с `repeat: each` в порядке файла
  /// (`ini_space.dart`, [IniParse]). Пусто — у входа таких секций нет, и
  /// таблица исполняется один раз.
  final Map<String, List<Map<String, String>>> iniInstances;

  /// [json] — дерево директив (`directive_space.dart`), а не JSON-документ.
  final bool directives;

  /// Ключи верхнего уровня [json], о незнакомости которых молчат: автор
  /// текста сам назвал директиву необязательной.
  final Set<String> optionalKeys;

  /// Копия, в которой секция [section] — это экземпляр [inst]: ключи прочих
  /// экземпляров той же секции из [ini] сняты, остальное общее (`[Interface]`
  /// и оболочка у экземпляров одни). Экземпляров у копии нет — второй раз она
  /// на экземпляры не делится.
  SourceSpace withIniInstance(String section, Map<String, String> inst) {
    final prefix = '$section.';
    return SourceSpace(
      formId: formId,
      scheme: scheme,
      authority: authority,
      userinfo: userinfo,
      userinfoUser: userinfoUser,
      userinfoPass: userinfoPass,
      host: host,
      port: port,
      portRaw: portRaw,
      path: path,
      fragment: fragment,
      query: _query,
      json: json,
      jsonBase: jsonBase,
      ini: {
        for (final e in (ini ?? const <String, String>{}).entries)
          if (!e.key.startsWith(prefix)) e.key: e.value,
        ...inst,
      },
    );
  }

  SourceSpace copyWith({
    String? formId,
    String? userinfoUser,
    String? userinfoPass,
  }) =>
      SourceSpace(
        formId: formId ?? this.formId,
        scheme: scheme,
        authority: authority,
        userinfo: userinfo,
        userinfoUser: userinfoUser ?? this.userinfoUser,
        userinfoPass: userinfoPass ?? this.userinfoPass,
        host: host,
        port: port,
        portRaw: portRaw,
        path: path,
        fragment: fragment,
        query: _query,
        json: json,
        jsonBase: jsonBase,
        ini: ini,
        iniInstances: iniInstances,
        directives: directives,
        optionalKeys: optionalKeys,
      );
}
