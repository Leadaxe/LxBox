import 'preset_node_loop.dart';

export 'preset_node_loop.dart';

/// Full wizard template loaded from asset.
class WizardTemplate {
  WizardTemplate({
    required this.groupTemplates,
    required this.vars,
    required this.varSections,
    required this.config,
    required this.selectableRules,
    required this.dnsOptions,
    required this.pingOptions,
    required this.speedTestOptions,
    DnsOptionsModel? dnsOptionsModel,
    PingOptionsModel? pingOptionsModel,
    SpeedTestOptionsModel? speedTestOptionsModel,
  })  : dnsOptionsModel =
            dnsOptionsModel ?? DnsOptionsModel.fromJson(dnsOptions),
        pingOptionsModel =
            pingOptionsModel ?? PingOptionsModel.fromJson(pingOptions),
        speedTestOptionsModel = speedTestOptionsModel ??
            SpeedTestOptionsModel.fromJson(speedTestOptions);

  final GroupTemplates groupTemplates; // §267 (было: List<PresetGroup> presetGroups)
  final List<WizardVar> vars;
  final Map<String, dynamic> config;
  final List<SelectableRule> selectableRules;
  final Map<String, dynamic> dnsOptions;
  final Map<String, dynamic> pingOptions;
  final Map<String, dynamic> speedTestOptions;

  /// §279 Phase 2 (§3.3 hardening) — typed-модели трёх raw-секций для экранов.
  /// Парсятся из УЖЕ оверлеенного JSON (display-поля локализованы) — новое
  /// display-поле нельзя потребить мимо choke point. Raw-мапы выше остаются
  /// для machine-level билдера (build_config), он display-текст не читает.
  final DnsOptionsModel dnsOptionsModel;
  final PingOptionsModel pingOptionsModel;
  final SpeedTestOptionsModel speedTestOptionsModel;

  final List<VarSection> varSections;

  /// Все переменные заданного `chapter` в порядке объявления в template.
  /// `chapter` — категория экрана-владельца: `core` (VPN Settings), `routing`
  /// (Routing), `dns` (DNS Settings). Переменные с `wizard_ui: hidden`
  /// исключаются — они запекаются в template до UI; §643 — `internal` тоже
  /// (переменная только для сборки, в форме её нет).
  List<WizardVar> varsFor(String chapter) => vars
      .where((v) => v.chapter == chapter && !v.isFormHidden)
      .toList(growable: false);

  /// Секции заданного `chapter` для построения UI. Нужно для отображения
  /// заголовков-группировок и описаний на экранах.
  List<VarSection> sectionsFor(String chapter) =>
      varSections.where((s) => s.chapter == chapter).toList(growable: false);

  /// §265 — первичная декларация глобальной var по имени (обычная, НЕ ref).
  /// Ref-var (`{"ref": name}`) подтягивает отсюда type/options/title/tooltip/
  /// default. `null` — глобали нет (битая ссылка → UI скрывает контрол).
  WizardVar? globalVar(String name) {
    for (final v in vars) {
      if (v.name == name && !v.isRef) return v;
    }
    return null;
  }

  factory WizardTemplate.fromJson(Map<String, dynamic> json) {
    // §593 — секция `parser_config` шаблона приложением не читается.
    final rulesJson = json['selectable_rules'] as List<dynamic>? ?? [];
    // §267 — group_templates + top-level default_directions (было preset_groups).
    final groupTemplatesJson =
        json['group_templates'] as Map<String, dynamic>? ?? const {};
    final defaultDirectionsJson =
        json['default_directions'] as List<dynamic>? ?? const [];

    // Парсим nested `sections` — секция → chapter → vars.
    // Каждая WizardVar наследует chapter+section от своей секции-родителя.
    final allVars = <WizardVar>[];
    final sections = <VarSection>[];
    final sectionsJson = json['sections'] as List<dynamic>? ?? [];
    for (final s in sectionsJson.whereType<Map<String, dynamic>>()) {
      final name = s['name'] as String? ?? '';
      final chapter = s['chapter'] as String? ?? 'core';
      final description = s['description'] as String? ?? '';
      sections.add(VarSection(
        title: name,
        id: s['id'] as String? ?? '',
        description: description,
        chapter: chapter,
      ));
      final varsArr = s['vars'] as List<dynamic>? ?? [];
      for (final v in varsArr.whereType<Map<String, dynamic>>()) {
        if (!v.containsKey('name')) continue;
        allVars.add(WizardVar.fromJson(v, section: name, chapter: chapter));
      }
    }

    return WizardTemplate(
      groupTemplates:
          GroupTemplates.fromJson(groupTemplatesJson, defaultDirectionsJson),
      vars: allVars,
      varSections: sections,
      config: json['config'] as Map<String, dynamic>? ?? {},
      selectableRules: rulesJson
          .map((e) => SelectableRule.fromJson(e as Map<String, dynamic>))
          .toList(),
      dnsOptions: json['dns_options'] as Map<String, dynamic>? ?? {},
      pingOptions: json['ping_options'] as Map<String, dynamic>? ?? {},
      speedTestOptions: json['speed_test_options'] as Map<String, dynamic>? ?? {},
    );
  }
}

// ===========================================================================
// §279 Phase 2 (§3.3) — typed-модели raw-секций dns_options / ping_options /
// speed_test_options. Тонкие: только поля, реально потребляемые экранами
// (tag/id, name/description, vars). У DNS-серверов дополнительно хранится
// исходная §117-обёртка (`wrapper`) — резолверу/редактору нужен machine-body.
// ===========================================================================

/// §279 — один template-DNS-server из `dns_options.servers[]` (§117-обёртка
/// `{description, enabled, vars?, server}`). `tag` — из вложенного `server`
/// (single source of truth, top-level `tag` не существует).
class TemplateDnsServerEntry {
  TemplateDnsServerEntry({
    required this.tag,
    this.description = '',
    this.enabled = true,
    this.vars = const [],
    this.wrapper = const {},
  });

  final String tag;
  final String description; // display (локализуется overlay'ем)
  final bool enabled;
  final List<WizardVar> vars; // display-титулы var'ов (локализуются)

  /// Исходная §117-обёртка целиком — для резолвера body
  /// (`resolveTemplateDnsServerBody`) и редактора. Machine-уровень.
  final Map<String, dynamic> wrapper;

  /// null если у записи нет валидного `server.tag` (malformed — пропускается).
  static TemplateDnsServerEntry? fromWrapper(Map<String, dynamic> w) {
    final server = w['server'];
    final tag = server is Map ? server['tag'] : null;
    if (tag is! String || tag.isEmpty) return null;
    return TemplateDnsServerEntry(
      tag: tag,
      description: w['description']?.toString() ?? '',
      enabled: w['enabled'] as bool? ?? true,
      vars: (w['vars'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((v) => WizardVar.fromJson(v))
          .toList(),
      wrapper: w,
    );
  }
}

/// §279 — typed-view `dns_options` для экранов (DNS Settings, редактор
/// правила). `rules` остаются raw (их `name` — identity-ключ, не display).
class DnsOptionsModel {
  DnsOptionsModel({this.servers = const []});

  final List<TemplateDnsServerEntry> servers;

  /// tag → §117-обёртка (зеркало `templateDnsServersByTag` билдера).
  Map<String, Map<String, dynamic>> get wrappersByTag =>
      {for (final s in servers) s.tag: s.wrapper};

  factory DnsOptionsModel.fromJson(Map<String, dynamic> json) {
    final servers = <TemplateDnsServerEntry>[];
    for (final s in json['servers'] as List<dynamic>? ?? const []) {
      if (s is! Map<String, dynamic>) continue;
      final entry = TemplateDnsServerEntry.fromWrapper(s);
      if (entry != null) servers.add(entry);
    }
    return DnsOptionsModel(servers: servers);
  }
}

/// §279 — пресет ping-URL из `ping_options.presets[]` (id — стабильный
/// machine-ключ, §279 Phase 0; name — display).
class PingPreset {
  PingPreset({required this.id, this.name = '', this.url = ''});

  final String id;
  final String name; // display (локализуется overlay'ем)
  final String url;

  factory PingPreset.fromJson(Map<String, dynamic> json) => PingPreset(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        url: json['url']?.toString() ?? '',
      );
}

/// §279 — typed-view `ping_options` (дефолтный URL/timeout + пресеты).
class PingOptionsModel {
  PingOptionsModel({
    this.defaultUrl = '',
    this.defaultTimeoutMs = 0,
    this.presets = const [],
  });

  final String defaultUrl;
  final int defaultTimeoutMs; // 0 = не задан (caller применяет свой дефолт)
  final List<PingPreset> presets;

  factory PingOptionsModel.fromJson(Map<String, dynamic> json) {
    final timeout = json['timeout_ms'];
    return PingOptionsModel(
      defaultUrl: json['url']?.toString() ?? '',
      defaultTimeoutMs: (timeout is num && timeout > 0) ? timeout.toInt() : 0,
      presets: (json['presets'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(PingPreset.fromJson)
          .toList(),
    );
  }
}

/// §279 — speed-test сервер из `speed_test_options.servers[]` (id —
/// стабильный machine-ключ выбора, §279 Phase 0; name — display).
class SpeedTestServer {
  SpeedTestServer({
    required this.id,
    this.name = '',
    this.downloadUrl = '',
    this.uploadUrl,
    this.uploadMethod = 'PUT',
    this.uploadChunkBytes,
    this.pingUrl = '',
  });

  final String id;
  final String name; // display (локализуется overlay'ем)
  final String downloadUrl;
  /// §634 — endpoint, принимающий тело. null/пусто → у сервера нет
  /// проверяемого upload, Upload не меряется (n/a), PUT на downloadUrl не шлём.
  final String? uploadUrl;
  final String uploadMethod; // 'PUT' | 'POST'

  /// §634 — максимум байт в одном запросе upload (лимит тела на сервере,
  /// например 1 МБ у LibreSpeed Hostkey). null → весь объём одним запросом.
  final int? uploadChunkBytes;
  final String pingUrl; // пустой → fallback на downloadUrl

  bool get hasUpload => uploadUrl != null && uploadUrl!.isNotEmpty;

  factory SpeedTestServer.fromJson(Map<String, dynamic> json) =>
      SpeedTestServer(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        downloadUrl: json['download_url']?.toString() ?? '',
        uploadUrl: json['upload_url']?.toString(),
        uploadMethod: json['upload_method']?.toString() ?? 'PUT',
        uploadChunkBytes: json['upload_chunk_bytes'] is num
            ? (json['upload_chunk_bytes'] as num).toInt()
            : null,
        pingUrl: json['ping_url']?.toString() ?? '',
      );
}

/// §279 — typed-view `speed_test_options` (серверы + варианты потоков).
class SpeedTestOptionsModel {
  SpeedTestOptionsModel({
    this.servers = const [],
    this.streamOptions = const [],
    this.defaultStreams,
  });

  final List<SpeedTestServer> servers;
  final List<int> streamOptions;
  final int? defaultStreams;

  factory SpeedTestOptionsModel.fromJson(Map<String, dynamic> json) =>
      SpeedTestOptionsModel(
        servers: (json['servers'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(SpeedTestServer.fromJson)
            .toList(),
        streamOptions: (json['stream_options'] as List<dynamic>? ?? const [])
            .whereType<num>()
            .map((n) => n.toInt())
            .toList(),
        defaultStreams: (json['default_streams'] as num?)?.toInt(),
      );
}

// §267 — `group_templates` + `default_directions` заменяют плоский `preset_groups`.
//
// Раньше `preset_groups` сваливал в один массив три разнородные сущности
// (шаблон auto-подгруппы под фейковым tag `@auto_proxy_tag`, Направления vpn-N) и
// читался только как seed первой миграции. Теперь разделено на:
//   - `magic_nodes` — реестр служебных нод (auto/direct/block) по role-ключу;
//   - `direction`/`auto` — шаблоны сборки Направления и его urltest-подгруппы;
//   - `default_directions` — плоский список Направлений для сида первого запуска.
//
// Полное описание — docs/spec/tasks/267-group-templates-magic-nodes.md.

/// §267 — служебная нода из `group_templates.magic_nodes`. Ключ мапы = `role`.
///
/// `source` (`generate`/`preset`) — как нода рождается: `generate` — билдер
/// синтезирует её per-direction (auto/urltest, статического tag нет — тег из
/// `tpl`); `preset` — готовый объект уже лежит в `config.outbounds` (direct/
/// block, `tag` — ссылка на него). НЕ путать с sing-box outbound-`type`
/// (`urltest`/`direct`/`block`) — это другая ось.
class MagicNode {
  MagicNode({
    required this.role,
    required this.title,
    required this.source,
    this.tag,
    this.tpl,
  });

  final String role; // 'auto' | 'direct' | 'block' (ключ мапы)
  final String title; // human-label для UI (special_node_display)
  final String source; // 'generate' | 'preset'
  final String? tag; // preset: ссылка на config.outbounds; generate: null
  final String? tpl; // generate: шаблон тега ('{parent_tag}-auto'); preset: null

  factory MagicNode.fromJson(String role, Map<String, dynamic> json) {
    return MagicNode(
      role: role,
      title: json['title'] as String? ?? '',
      source: json['source'] as String? ?? 'preset',
      tag: json['tag'] as String?,
      tpl: json['tpl'] as String?,
    );
  }
}

/// §267 — шаблон обычного Направления (selector) из `group_templates.direction`
/// (Dart-поле `GroupTemplates.direction`).
/// `include` — role-ключи `magic_nodes`, показываемые в selector Направления
/// (`direct`/`auto`); `block` по умолчанию не включён.
class DirectionTemplate {
  DirectionTemplate({
    this.type = 'selector',
    this.include = const [],
    this.options = const {},
  });

  final String type; // 'selector'
  final List<String> include; // role-ключи magic_nodes
  final Map<String, dynamic> options;

  factory DirectionTemplate.fromJson(Map<String, dynamic> json) {
    return DirectionTemplate(
      type: json['type'] as String? ?? 'selector',
      include: (json['include'] as List<dynamic>?)
              ?.map((e) => e as String)
              .toList() ??
          const [],
      options: json['options'] as Map<String, dynamic>? ?? const {},
    );
  }
}

/// §267 — шаблон auto-подгруппы (urltest) из `group_templates.auto`.
/// `options` — сырой template (`@urltest_*`-плейсхолдеры НЕ резолвены; var-
/// substitution идёт позже, в билдере/seed'е).
class AutoTemplate {
  AutoTemplate({this.type = 'urltest', this.options = const {}});

  final String type; // 'urltest'
  final Map<String, dynamic> options;

  factory AutoTemplate.fromJson(Map<String, dynamic> json) {
    return AutoTemplate(
      type: json['type'] as String? ?? 'urltest',
      options: json['options'] as Map<String, dynamic>? ?? const {},
    );
  }
}

/// §267 — одно Направление для сида первого запуска из `default_directions[i]`.
class DefaultDirection {
  DefaultDirection({
    required this.tag,
    this.label = '',
    this.defaultEnabled = true,
  });

  final String tag;
  final String label;
  final bool defaultEnabled;

  factory DefaultDirection.fromJson(Map<String, dynamic> json) {
    return DefaultDirection(
      tag: json['tag'] as String? ?? '',
      label: json['label'] as String? ?? '',
      defaultEnabled: json['default_enabled'] as bool? ?? true,
    );
  }
}

/// §267 — верхнеуровневый блок `group_templates` + top-level `default_directions`.
/// `magicNodes` — реестр по role-ключу; `direction`/`auto` — шаблоны сборки
/// (§393 A2 — json-ключи приведены к именам Dart-полей); `defaultDirections` —
/// сид первого запуска (собирается из top-level ключа, НЕ внутри
/// `group_templates`).
class GroupTemplates {
  GroupTemplates({
    this.magicNodes = const {},
    DirectionTemplate? direction,
    AutoTemplate? auto,
    this.defaultDirections = const [],
  })  : direction = direction ?? DirectionTemplate(),
        auto = auto ?? AutoTemplate();

  final Map<String, MagicNode> magicNodes; // role → node
  final DirectionTemplate direction;
  final AutoTemplate auto;
  final List<DefaultDirection> defaultDirections;

  factory GroupTemplates.fromJson(
    Map<String, dynamic> groupTemplatesJson,
    List<dynamic> defaultDirectionsJson,
  ) {
    final nodesJson =
        groupTemplatesJson['magic_nodes'] as Map<String, dynamic>? ?? const {};
    final magicNodes = <String, MagicNode>{};
    for (final entry in nodesJson.entries) {
      final v = entry.value;
      if (v is Map<String, dynamic>) {
        magicNodes[entry.key] = MagicNode.fromJson(entry.key, v);
      }
    }
    return GroupTemplates(
      magicNodes: magicNodes,
      direction: DirectionTemplate.fromJson(
          groupTemplatesJson['direction'] as Map<String, dynamic>? ?? const {}),
      auto: AutoTemplate.fromJson(
          groupTemplatesJson['auto'] as Map<String, dynamic>? ?? const {}),
      defaultDirections: defaultDirectionsJson
          .whereType<Map<String, dynamic>>()
          .map(DefaultDirection.fromJson)
          .toList(),
    );
  }
}

/// §267 — резолв `magic_nodes.*.tpl` для `generate`-ноды: подставляет tag
/// родительского Направления в шаблон. Формализует нынешний `Direction.autoTag`.
/// `resolveTpl('{parent_tag}-auto', 'vpn-1') == 'vpn-1-auto'`.
String resolveTpl(String tpl, String parentTag) =>
    tpl.replaceAll('{parent_tag}', parentTag);

/// Один вариант для `enum`/`text-with-suggestions` var'ов.
///
/// Парсится из строки (legacy: `"foo"` → `value=foo, title=foo`) или из
/// объекта (`{"title": "Human-readable", "value": "machine_id"}`). UI
/// показывает `title`, `value` подставляется в `@var`-плейсхолдерах и
/// сохраняется в varsValues.
class WizardOption {
  final String value;
  final String title;
  const WizardOption({required this.value, required this.title});

  /// Парсит любой JSON-элемент `options[]`. Строка → value==title. Map →
  /// `title`/`value` (fallback-ы: title пустой берёт value, пустое оба
  /// сваливается в пустую опцию, которую caller пусть отфильтрует).
  factory WizardOption.fromAny(dynamic raw) {
    if (raw is String) return WizardOption(value: raw, title: raw);
    if (raw is Map) {
      final v = raw['value']?.toString() ?? '';
      final t = (raw['title']?.toString() ?? '').trim();
      return WizardOption(value: v, title: t.isEmpty ? v : t);
    }
    return const WizardOption(value: '', title: '');
  }
}

/// A variable from a section's `vars[]` in the wizard template, либо
/// preset-local var из `selectable_rules[i].vars[]` (spec §033).
///
/// `chapter` определяет, какому экрану принадлежит переменная:
/// `core` (VPN Settings — sing-box низкоуровневое), `routing` (Routing),
/// `dns` (DNS Settings). Переменные без chapter при парсинге получают `core`.
/// Для preset-local vars chapter не используется (форма рендерится в редакторе
/// правила).
class WizardVar {
  WizardVar({
    required this.name,
    required this.type,
    required this.defaultValue,
    this.wizardUI = 'edit',
    this.options = const [],
    this.optionsOpen = false,
    this.title = '',
    this.tooltip = '',
    this.section = '',
    this.chapter = 'core',
    this.required = true,
    this.onChange,
    this.ref = '',
    this.unique = false,
    this.enable,
  });

  final String name;
  // §120: typed template engine. bool/int коэрсятся по типу; остальные —
  // дословная строка (НЕ угадывание по содержимому). text/enum/secret/outbound/
  // dns_servers — все строковые. §033 добавил outbound/dns_servers.
  // SPEC 103: канонический набор типов языка шаблонов — 8 (TEMPLATE_LANG §2.2).
  // text_list добавлен вместе с коэрцией в if_engine (разрыв C6).
  final String
      type; // bool, int, text, text_list, enum, secret, outbound, dns_servers
  final String defaultValue;

  /// `edit` | `fix` | `hidden` | `internal` (§643, контракт 1.1.119, D-132):
  /// `internal` — переменная только для сборки: в формах её нет, значение
  /// из состояния и бэкапа сборка игнорирует (база — `default_value`, пишет
  /// только `#do` обхода узлов), в состояние и бэкап не пишется.
  final String wizardUI;

  /// §643 (D-132) — `unique` объявления: значение `text_list` без дублей в
  /// порядке первого появления (ввод пользователя, `default_value`, итог
  /// `#append`). У другого типа — ошибка загрузки.
  final bool unique;

  /// Допустимые значения (TEMPLATE_LANG §2.1): закрытое множество при любом
  /// `type`, кроме `bool`. `type` и `options` ортогональны (SPEC 143, D-125):
  /// объектная форма `{title, value}` тип не меняет, `enum` = `text` +
  /// закрытые `options`, `text_list` + `options` — множественный выбор
  /// (значение — выбранные строки по одной на строку). Приведение в JSON —
  /// только по `type` (`coerceVarValue`).
  final List<WizardOption> options;

  /// `options_open` (§2.1): `true` разрешает значение вне [options] —
  /// свободный ввод рядом со списком; такое значение проходит то же
  /// приведение по `type`. Без [options] флаг ничего не значит; по умолчанию
  /// `false`, и существующие объявления ведут себя как раньше.
  final bool optionsOpen;
  final String title;
  final String tooltip;
  final String section;
  final String chapter;

  /// Optional-флаг (spec §033). `true` — значение обязательно, null
  /// запрещён. В JSON без ключа — `false` (§588, паритет с лаунчером);
  /// дефолт конструктора остаётся `true` для программных объявлений. `false` — в UI появляется пункт "—", юзер может не
  /// выбирать, фрагменты с unresolved `@name` выкидываются целиком.
  final bool required;

  /// §232 — декларативный side-effect при переключении этой var. Форма:
  /// `{"set": {"@target": <#if-node>, ...}}`. При изменении значения var
  /// каждый `@target` пере-вычисляется через #if-движок (резолвер отдаёт
  /// НОВОЕ значение этой var) и записывается. Пример: `rule_enable` /
  /// `dns_enable` пресета FakeIP ставят `resolve_enabled`. `null` —
  /// нет side-effect (обычная var). Значения — литералы (юзер потом волен
  /// переопределить вручную; это разовый эффект переключения, не форс).
  final Map<String, dynamic>? onChange;

  /// §709 — `#enable` объявления (TEMPLATE_LANG §4.6): условие, при ложном
  /// строка Settings неактивна; на значение не влияет. `null` — всегда
  /// активна. Грамматика — та же, что у `#enable` узлов ([evalCond]).
  final dynamic enable;

  /// §265 — ref-var: если непустое, эта запись `vars[]` — не декларация, а
  /// ССЫЛКА на глобальную var с именем `ref` (объявленную в секции). Значение
  /// живёт в глобальном `userVars[ref]`, НЕ в `rule.varsValues`; метаданные
  /// (type/options/title/tooltip/default) подтягиваются из целевой var через
  /// [WizardTemplate.globalVar]. Пресет ссылается на общую настройку, не
  /// заводя копию (пример: `resolve_enabled` у traffic-processing — её же
  /// ставит пресет FakeIP).
  final String ref;

  /// §265 — эта var-запись есть ссылка на глобальную (не собственная декларация).
  bool get isRef => ref.isNotEmpty;

  bool get isEditable => wizardUI == 'edit';

  /// §643 — переменная только для сборки (`wizard_ui: internal`).
  bool get isInternal => wizardUI == kWizardUiInternal;

  /// Строки в форме нет: `hidden` (значение — данные пользователя) или
  /// `internal` (не данные пользователя вовсе).
  bool get isFormHidden => wizardUI == 'hidden' || isInternal;

  /// Legacy-aware accessor: только `value`-part каждой опции. Для кода,
  /// которому нужен plain `List<String>` (валидация, sing-box emit).
  List<String> get optionValues =>
      options.map((o) => o.value).toList(growable: false);

  /// Допустимо ли [value] по [options]/[optionsOpen] (§2.1). Движок это не
  /// enforce'ит — это правило для UI-редактора. Без `options` и при
  /// `options_open` допустимо любое; у `text_list` каждая непустая строка
  /// обязана быть из списка (множественный выбор).
  bool acceptsValue(String value) {
    if (options.isEmpty || optionsOpen) return true;
    final allowed = optionValues.toSet();
    if (type == 'text_list') {
      return value
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .every(allowed.contains);
    }
    return allowed.contains(value);
  }

  factory WizardVar.fromJson(
    Map<String, dynamic> json, {
    String section = '',
    String chapter = 'core',
  }) {
    // §265 — ref-var: `{"ref": "<global-name>"}`. Метаданные не несёт —
    // `name` = ref, остальное подтянется из целевой глобали через
    // WizardTemplate.globalVar на этапе рендера/резолва.
    final refName = json['ref'] as String? ?? '';
    if (refName.isNotEmpty) {
      return WizardVar(
        name: refName,
        type: 'text', // placeholder; реальный тип — у целевой глобали
        defaultValue: '',
        section: section,
        chapter: chapter,
        ref: refName,
      );
    }

    var defVal = json['default_value'];
    String defaultStr;
    if (defVal is Map) {
      defaultStr = (defVal['default'] ?? defVal.values.first)?.toString() ?? '';
    } else {
      defaultStr = defVal?.toString() ?? '';
    }

    return WizardVar(
      name: json['name'] as String? ?? '',
      type: json['type'] as String? ?? 'text',
      defaultValue: defaultStr,
      wizardUI: json['wizard_ui'] as String? ?? 'edit',
      options: (json['options'] as List<dynamic>?)
              ?.map(WizardOption.fromAny)
              // Пустое значение живёт только как вариант с подписью
              // («Not set (default)» стратегий версии IP): мусор без
              // value и title отбрасывается.
              .where((o) => o.value.isNotEmpty || o.title.isNotEmpty)
              .toList() ??
          const [],
      optionsOpen: json['options_open'] == true,
      title: json['title'] as String? ?? '',
      tooltip: json['tooltip'] as String? ?? '',
      section: section,
      chapter: chapter,
      // §588 — нет ключа `required` = false (паритет с лаунчером, решение
      // владельца 29.09.2026); обязательность объявляется явно.
      required: json['required'] as bool? ?? false,
      // SPEC 107: канон — помеченный `#on_change`; легаси `on_change`
      // читается бессрочно.
      onChange: (json['#on_change'] ?? json['on_change']) as Map<String, dynamic>?,
      // §643 — допустимость (только `text_list`, только bool) проверяет
      // загрузчик шаблона (`validateVarDeclaration`).
      unique: json['unique'] == true,
      enable: json['#enable'],
    );
  }
}

/// §643 — значение `wizard_ui` переменной только для сборки (D-132).
const String kWizardUiInternal = 'internal';

/// §643 (D-132) — `text_list` без дублей, порядок первого появления; строки
/// подрезаны, пустые выброшены (как у `splitTextList` движка). Результат —
/// строками через перевод строки, форма хранения значения.
String dedupTextListValue(String raw) {
  final seen = <String>{};
  final out = <String>[];
  for (final line in raw.split('\n')) {
    final t = line.trim();
    if (t.isEmpty || !seen.add(t)) continue;
    out.add(t);
  }
  return out.join('\n');
}

/// §643 — значение переменной с учётом `unique` объявления [v]: у
/// `text_list` с `unique` — [dedupTextListValue], иначе как есть.
String applyVarUnique(WizardVar? v, String raw) =>
    (v != null && v.unique && v.type == 'text_list')
        ? dedupTextListValue(raw)
        : raw;

/// A section header for grouping vars in the settings UI.
/// `chapter` наследуется на все переменные этой секции и определяет
/// экран-владелец (см. [WizardVar.chapter]).
class VarSection {
  VarSection({
    required this.title,
    this.id = '',
    this.description = '',
    this.chapter = 'core',
  });

  /// §279 — стабильный machine-id секции (адрес l10n-overlay). Display-поля
  /// (`title`/`description`) станут переводимыми; join-ключом между секцией и
  /// её vars остаётся `name` (=[title]) — id его НЕ заменяет.
  final String id;
  final String title;
  final String description;
  final String chapter;
}

/// §370 — границы зоны пользовательских правил на оси `num`.
///
/// Ось разреженная: шаблонные пресеты стоят по краям с шагом 10 (зазор под
/// будущие вставки), между ними — сто слотов под правила юзера. Полная
/// раскладка в `docs/spec/tasks/370-rule-order-num-axis.md` §2.
const int kUserRuleNumStart = 1000;
const int kUserRuleNumEnd = 1100;

/// §370 — дефолт для правила без явного `num` (середина пользовательской зоны).
const int kDefaultRuleNum = kUserRuleNumStart;

/// A selectable routing rule from the wizard template.
///
/// Bundle-режим (spec §033): пресет self-contained — несёт rule_set +
/// dns_rule + routing rule + dns_servers + типизированные переменные.
/// `CustomRule(kind: preset)` хранит только ссылку `{presetId, varsValues}`,
/// expansion + merge выполняется в `preset_expand.dart`.
///
/// `presetId` обязательный (§067 убрал legacy mode без preset_id).
class SelectableRule {
  SelectableRule({
    required this.label,
    required this.presetId,
    this.description = '',
    this.defaultEnabled = false,
    this.defaultRegions = const [],
    this.locked = false,
    this.num = kDefaultRuleNum,
    this.isSortable = true,
    this.ruleSets = const [],
    dynamic rule,
    this.vars = const [],
    dynamic dnsRule,
    this.dnsServers = const [],
    this.nodeLoop,
  })  : rules = _normalizeRules(rule),
        dnsRules = _normalizeRules(dnsRule);

  final String label;

  /// §643 — обход узлов конфига (`for_each_node` / `for_each_node_do`);
  /// null — пресет обычный.
  final PresetNodeLoop? nodeLoop;
  final String description;
  final bool defaultEnabled;

  /// Регионы приложения (`ru`, `cn`), в которых пресет включён при первой
  /// установке, хотя [defaultEnabled] выключен (`ui.default_regions`).
  final List<String> defaultRegions;

  /// Включён ли пресет при первой установке в регионе [region]
  /// (`UsageRegion.effective()`; `''` — региона нет).
  bool enabledByDefaultIn(String region) =>
      defaultEnabled || defaultRegions.contains(region);

  /// §264 — locked: пресет нельзя выключить/удалить/подвинуть (свич disabled,
  /// нет delete, drag off). Продуктовый инвариант (как `vpn-1` §125).
  final bool locked;

  /// §370 — позиция на разреженной оси порядка правил. Это СТАРТОВАЯ позиция,
  /// а не забитая навсегда сортировка: юзер двигает правило drag'ом, `num`
  /// пересчитывается (см. §370 §4).
  ///
  /// Раскладка: `0` — голова (traffic-processing), `950..980` — специфичные
  /// пресеты, `1000..1100` — зона пользовательских правил, `1110..1150` —
  /// широкие перехватчики. Шаг 10 между шаблонными оставлен намеренно: в
  /// зазор можно вписать новый пресет, не переделывая раскладку.
  final int num;

  /// §370 — можно ли двигать правило drag'ом. `false` = позиция закреплена
  /// (`traffic-processing`: `sniff` обязан быть первым правилом `route.rules`).
  ///
  /// Ортогонально [locked]: `locked` — про «нельзя выключить/удалить»,
  /// `isSortable` — про «нельзя двигать». У traffic-processing истинны оба,
  /// но это разные инварианты (§370 §1).
  final bool isSortable;

  final List<Map<String, dynamic>> ruleSets;

  /// Route-правила пресета в порядке шаблона (§246).
  ///
  /// Template-форма `rule` — Map (legacy, один rule) ИЛИ List (несколько,
  /// напр. `[resolve-#if, route]` у ru-direct). Конструктор нормализует
  /// обе в список; элементы могут быть `#if`-обёртками (§120) — они
  /// разворачиваются на expansion'е, не здесь.
  final List<Map<String, dynamic>> rules;

  /// Терминальный элемент [rules] — с `outbound` или терминальным `action`
  /// (не resolve/sniff/route-options). Для UI fallback-chain'а
  /// (`presetOut`): у пресетов без var:outbound терминальное правило —
  /// единственный источник дефолта (Block Ads → `action: reject`).
  /// `#if`-обёртки пропускаются (не имеют outbound/action на верхнем
  /// уровне) — такие пресеты объявляют var:outbound, chain до сюда не
  /// доходит. Нет терминального → пустой Map (fallback `direct-out`).
  Map<String, dynamic> get terminalRule {
    for (final r in rules.reversed) {
      final action = r['action'];
      if (action is String && _intermediateActions.contains(action)) continue;
      if (r['outbound'] is String || action is String) return r;
    }
    return const {};
  }

  static const _intermediateActions = {'resolve', 'sniff', 'route-options'};

  static List<Map<String, dynamic>> _normalizeRules(dynamic rule) {
    if (rule is Map<String, dynamic>) return rule.isEmpty ? const [] : [rule];
    if (rule is List) {
      return rule.whereType<Map<String, dynamic>>().toList();
    }
    return const [];
  }

  /// Stable slug для bundle-пресетов (spec §033). Пустой → legacy-режим.
  final String presetId;

  /// Типизированные переменные пресета (spec §033). `@name` в
  /// rule_set/dns_rule/rule/dns_servers подставляется при expansion'е.
  final List<WizardVar> vars;

  /// DNS-правила, которые пресет вносит в `dns.rules`, в порядке шаблона
  /// (§253). Template-форма `dns_rules` — List (канонический) ИЛИ
  /// `dns_rule` — Map (legacy single, fakeip). Пустой список → пресет не
  /// трогает DNS-rules. Элементы могут быть `#if`-обёртками (§120/§246) —
  /// разворачиваются на expansion'е.
  final List<Map<String, dynamic>> dnsRules;

  /// DNS-серверы, из которых `@dns_server` var выбирает один для
  /// добавления в `dns.servers`. Пустой список → пресет не вносит
  /// DNS-серверов.
  final List<Map<String, dynamic>> dnsServers;

  /// Показывать ли outbound-picker в строке пресета. Критерий строгий: пресет
  /// объявляет var типа `outbound`. Наличие var = явное намерение автора
  /// шаблона «тут outbound выбирается» (билдер применяет выбор через
  /// `varsValues['outbound']`, см. preset_expand.dart override-ветку).
  ///
  /// Пресеты БЕЗ var:outbound (`block-ads` — чистый reject; `fakeip` — DNS-only)
  /// picker не получают: менять нечего. Захотел дать выбор — добавь var:outbound
  /// в шаблон (как у ru-inside/bittorrent/private-ip/unknown-traffic).
  bool get hasOutboundAffordance => vars.any((v) => v.type == 'outbound');

  /// §231 — пресет вносит изменения в DNS (DNS-сервер и/или DNS-правило в
  /// `dns.servers`/`dns.rules`). Для UI-маркера «DNS» в списке правил: глядя на
  /// строку, не видно, что пресет (напр. FakeIP / ru-direct) трогает DNS
  /// Settings. Тот же split, что в debug-сериализаторе (has_dns_rule /
  /// dns_servers_count) и в гейте билдера (`p.dnsRules.isNotEmpty`).
  bool get touchesDns => dnsRules.isNotEmpty || dnsServers.isNotEmpty;

  factory SelectableRule.fromJson(Map<String, dynamic> json) {
    final presetId = (json['preset_id'] as String?) ?? '';
    if (presetId.isEmpty) {
      throw FormatException(
        'SelectableRule "${json['ui']?['label'] ?? '<no-label>'}" missing '
        'required `preset_id` (legacy entries without preset_id are no longer '
        'supported)',
      );
    }
    // §264 — метаданные пресета живут ТОЛЬКО в объекте `ui`
    // (label/description/default/locked + §370 num/isSortable). Плоские поля
    // больше не читаются — все пресеты шаблона переведены на `ui`. Отсутствие
    // `ui` → пустые дефолты (пресет без имени = баг шаблона, поймает тест).
    final ui = json['ui'] as Map<String, dynamic>? ?? const {};
    return SelectableRule(
      label: ui['label'] as String? ?? '',
      description: ui['description'] as String? ?? '',
      defaultEnabled: ui['default'] as bool? ?? false,
      defaultRegions: [
        for (final r in (ui['default_regions'] as List?) ?? const [])
          if (r is String) r.toLowerCase(),
      ],
      locked: ui['locked'] as bool? ?? false,
      num: ui['num'] as int? ?? kDefaultRuleNum,
      isSortable: ui['isSortable'] as bool? ?? true,
      ruleSets: (json['rule_set'] as List<dynamic>?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          [],
      // §246: `rules` (List, канонический ключ массивной формы) |
      // `rule` (Map, legacy single) — нормализует конструктор.
      rule: json['rules'] ?? json['rule'],
      presetId: presetId,
      vars: (json['vars'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map((v) => WizardVar.fromJson(v))
              .toList() ??
          const [],
      // §253: `dns_rules` (List, канонический ключ массивной формы) |
      // `dns_rule` (Map, legacy single) — нормализует конструктор.
      dnsRule: json['dns_rules'] ?? json['dns_rule'],
      dnsServers: (json['dns_servers'] as List<dynamic>?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          const [],
      // §643 — нарушение нормы обхода — FormatException на весь load.
      nodeLoop: PresetNodeLoop.parse(json),
    );
  }
}
