import '../../config/consts.dart' show kBlockOutboundTag, kDirectOutboundTag;
import '../../models/direction.dart';
import '../../models/custom_rule.dart';
import '../../models/parser_config.dart';
import '../../models/preset_rule_set.dart';
import '../../services/builder/fast_fail.dart'
    show kFastFailMinCore, kFastFailVar;
import '../../services/rule_display_names.dart';
import '../../services/rule_set_downloader.dart' show RuleSetDownloader;
import '../../services/l10n/locale_controller.dart';

// §366 — `PresetRemoteRuleSet` и `parseUpdateIntervalHours` переехали в
// `models/preset_rule_set.dart` (нужны headless-сервису авто-обновления).
// Реэкспорт — чтобы потребители экрана не меняли импорты.
export '../../models/preset_rule_set.dart';

/// Outbound-опция для селекторов на экране Routing.
class RoutingOutboundOption {
  const RoutingOutboundOption({
    required this.label,
    required this.tag,
    this.danger = false,
  });
  final String label;
  final String tag;

  /// §201 — рисовать красным (block, по аналогии с reject в правилах).
  final bool danger;
}

/// Sentinel для `firstWhere(..., orElse: ...)` lookups — содержимое игнорируется,
/// caller проверяет `label.isEmpty` после поиска. `presetId` обязательный
/// (§067), кладём marker который заведомо никогда не матчится в реальных
/// preset_id.
final SelectableRule kEmptySelectable =
    SelectableRule(label: '', presetId: '__empty_sentinel__');

/// Pure-функции экрана Routing (без доступа к State). Вынесены из
/// `_RoutingScreenState` чтобы ужать сам экран — поведение идентично.
class RoutingHelpers {
  const RoutingHelpers._();

  /// §125 — outbound-опции для селекторов экрана Routing из списка Направлений
  /// (storage). vpn-1 всегда присутствует (required-инвариант), выключенные
  /// Направления скрыты. §274 — все enabled-Направления валидные цели правил, включая
  /// detour-Направления (взаимоисключение ролей §248 снято); detour-Направление виден
  /// с ⚙-префиксом ([Direction.displayLabel]). Единственная точка закрывает
  /// route final, тайлы правил, редактор правила и outbound-var пресетов.
  /// §201 — block всегда доступен (системный), красный как reject; держим
  /// его последним, direct — первым.
  static List<RoutingOutboundOption> outboundOptions(List<Direction> directions) {
    final opts = <RoutingOutboundOption>[
      const RoutingOutboundOption(label: 'direct', tag: kDirectOutboundTag),
    ];
    for (final c in directions) {
      if (c.enabled || c.isRequired) {
        opts.add(RoutingOutboundOption(label: c.displayLabel, tag: c.tag));
      }
    }
    opts.add(const RoutingOutboundOption(
        label: 'block', tag: kBlockOutboundTag, danger: true));
    return opts;
  }

  /// Список remote `rule_set` пресета (type=remote + url). Пустой если
  /// пресет только inline или без rule_set'ов.
  ///
  /// `rule` опционален — если передан, выключенные гейтом наборы
  /// отфильтрованы (`#enable` §107 и легаси `enabled` §045, та же семантика,
  /// что у билдера — §534). Без `rule` — все remote rule_set'ы (для
  /// cleanup-операций когда хотим тронуть все cached files). `globalVars` —
  /// userVars для гейта на ref-переменной (§265).
  /// §366 — реализация переехала в `models/preset_rule_set.dart` (нужна
  /// headless-сервису авто-обновления). Здесь — делегат, чтобы не менять
  /// вызовы на экранах.
  static List<PresetRemoteRuleSet> remoteRuleSetsOf(
    SelectableRule preset, [
    CustomRulePreset? rule,
    Map<String, String> globalVars = const {},
  ]) =>
      remoteRuleSetsOfPreset(preset, rule, globalVars);

  /// Гейт `rule_set` пресета (`#enable` §107 + легаси `enabled` §045).
  /// См. `isRuleSetEnabledFor` в `models/preset_rule_set.dart`.
  static bool isRuleSetEnabled(
    Map<String, dynamic> rs,
    SelectableRule preset,
    CustomRulePreset rule, {
    Map<String, String> globalVars = const {},
  }) =>
      isRuleSetEnabledFor(rs, preset, rule, globalVars: globalVars);

  /// Composite ключ для `_srsCached` / `_srsDownloading` у preset-rule_set'ов.
  /// У правила с наборами (§757 — `refs` в дереве) там просто `rule.id`; у
  /// preset'ов — `<id>|<tag>`, чтобы не путаться между несколькими
  /// rule_set'ами одного пресета.
  static String presetSrsKey(CustomRulePreset rule, String tag) =>
      '${rule.id}|$tag';

  /// §534 — что `_refreshSrsCache` делает с кэшем preset-правила.
  ///
  /// - `keepCacheIds` — файлы ВСЕХ remote-наборов пресета, в том числе
  ///   выключенных гейтом: такой файл не сирота для `pruneOrphans` — вернут
  ///   галку, качать заново не придётся; свежесть при возврате обеспечит
  ///   автообновление по TTL. Так же держатся файлы выключенного правила.
  /// - `required` — только включённые гейтом наборы: без их файлов правило
  ///   «ждёт скачивания» (§601), иконка ☁ считается по ним же.
  static ({Set<String> keepCacheIds, List<PresetRemoteRuleSet> required})
      presetCachePlan(
    CustomRulePreset rule,
    SelectableRule preset, {
    Map<String, String> globalVars = const {},
  }) =>
          (
            keepCacheIds: {
              for (final rs in remoteRuleSetsOf(preset))
                RuleSetDownloader.presetCacheId(rule.presetId, rs.tag),
            },
            required: remoteRuleSetsOf(preset, rule, globalVars),
          );

  /// §601 — снимок кэша наборов для экрана Routing: какие правила скачаны
  /// (`cached`: `rule.id` у srs-правила, [presetSrsKey] у пресета) и какие
  /// файлы не сироты для `pruneOrphans` (`activeDiskIds`).
  ///
  /// Правила не меняет: `enabled` — только намерение пользователя. Правило
  /// без файла остаётся включённым («ждёт скачивания»): набора без файла в
  /// конфиге нет (билдер его пропускает), автообновление его скачивает.
  ///
  /// - правило с наборами (§757 — все `refs` дерева) — «скачано», когда есть
  ///   файлы ВСЕХ наборов (## 12).
  /// - `CustomRulePreset` — наборы, включённые гейтом (§534, [presetCachePlan]).
  ///
  /// [isCached] / [isPresetCached] — для тестов; по умолчанию дисковый кэш.
  static Future<({Set<String> cached, Set<String> activeDiskIds})>
      scanSrsCache(
    List<CustomRule> rules, {
    required SelectableRule? Function(String presetId) presetFor,
    Map<String, String> globalVars = const {},
    Future<bool> Function(String cacheId)? isCached,
    Future<bool> Function(String presetId, String tag)? isPresetCached,
  }) async {
    final fileCached = isCached ?? RuleSetDownloader.isCached;
    final presetCached = isPresetCached ??
        (String presetId, String tag) async =>
            await RuleSetDownloader.cachedPathForPreset(presetId, tag) != null;
    final cached = <String>{};
    final activeDiskIds = <String>{};
    for (final r in rules) {
      if (r is CustomRuleTree && r.allRefs.isNotEmpty) {
        // Srs-правило резервирует свой id в disk-namespace'е независимо от
        // того, скачан файл или нет — чтобы prune не удалил ещё-не-скачанный.
        activeDiskIds
          ..add(r.id)
          ..addAll(r.cacheIds);
        var all = r.cacheIds.isNotEmpty;
        for (final cacheId in r.cacheIds) {
          if (!await fileCached(cacheId)) all = false;
        }
        if (all) cached.add(r.id);
      } else if (r is CustomRulePreset) {
        final preset = presetFor(r.presetId);
        if (preset == null) continue;
        final plan = presetCachePlan(r, preset, globalVars: globalVars);
        activeDiskIds.addAll(plan.keepCacheIds);
        for (final rs in plan.required) {
          if (await presetCached(r.presetId, rs.tag)) {
            cached.add(presetSrsKey(r, rs.tag));
          }
        }
      }
    }
    return (cached: cached, activeDiskIds: activeDiskIds);
  }

  /// §601 — состояние 2 строки правила: включено, но файлов наборов нет
  /// (приглушённый свич, ☁, подпись «ждёт скачивания»). Выключенное правило
  /// без файла (состояние 3) — обычный выключенный свич.
  static bool waitingForDownload(
    CustomRule rule,
    SelectableRule? preset,
    Set<String> srsCached, {
    Map<String, String> globalVars = const {},
  }) {
    if (!rule.enabled) return false;
    if (rule is CustomRuleTree && rule.allRefs.isNotEmpty) {
      return !srsCached.contains(rule.id);
    }
    if (rule is CustomRulePreset && preset != null) {
      return presetNeedsDownload(rule, preset, srsCached,
          globalVars: globalVars);
    }
    return false;
  }

  /// `true` если у preset-правила есть remote rule_set'ы и хотя бы один из
  /// них НЕ закэширован. Используется для disabled-switch (switch auto-
  /// download'ит при toggle-on) и для выбора иконки ☁/✅.
  /// Выключенные гейтом наборы не учитываются (§534): иконки ☁ ради набора,
  /// который в конфиг не попадёт, нет.
  static bool presetNeedsDownload(
    CustomRulePreset rule,
    SelectableRule preset,
    Set<String> srsCached, {
    Map<String, String> globalVars = const {},
  }) {
    // §045/§107/§534: гейт наборов — одна семантика с билдером.
    final remotes = remoteRuleSetsOf(preset, rule, globalVars);
    if (remotes.isEmpty) return false;
    for (final rs in remotes) {
      if (!srsCached.contains(presetSrsKey(rule, rs.tag))) return true;
    }
    return false;
  }

  static String presetOut(CustomRule rule, SelectableRule? preset) {
    final explicit = rule.varsValues['outbound'];
    if (explicit != null && explicit.isNotEmpty) return explicit;
    if (preset == null) return kDirectOutboundTag;
    for (final v in preset.vars) {
      if (v.name == 'outbound') return v.defaultValue;
    }
    // §246: rule может быть массивом — outbound-дефолт несёт терминальный
    // элемент (resolve/sniff — промежуточные, у них outbound'а нет).
    final action = preset.terminalRule['action'];
    if (action is String && action.isNotEmpty) return action;
    final literal = preset.terminalRule['outbound'];
    if (literal is String && literal.isNotEmpty && !literal.startsWith('@')) {
      return literal;
    }
    return kDirectOutboundTag;
  }

  /// Рисовать ли outbound-пикер в тайле корневого правила.
  ///
  /// - json: действие внутри тела, отдельного outbound нет (`withOutbound` —
  ///   no-op), пикер показывал бы первую опцию и ничего не менял (§447). Как
  ///   в редакторе, где json-режим пикер скрывает; тело видно в подписи.
  ///   Исключение — правило из частей с `@outbound` (контракт 1.1.216): у него
  ///   обычный выбор Direction.
  /// - DNS-only пресет (FakeIP: только dns_rule, без routing rule и без
  ///   var:outbound) — роутить нечего.
  /// - user-правило и пресет «not found» — пикер есть (последний рисует
  ///   warning через pickerDisabled).
  static bool showsOutboundPicker(CustomRule rule, SelectableRule? preset) =>
      switch (rule.kind) {
        CustomRuleKind.json => rule is CustomRuleJson && rule.usesOut,
        CustomRuleKind.preset => preset == null || preset.hasOutboundAffordance,
        CustomRuleKind.inline || CustomRuleKind.srs => true,
      };

  /// «Название: значение» теми же словами, что в окне правила: название и
  /// подпись варианта — из (локализованного) шаблона, Направление — своей
  /// подписью. Нет названия — имя переменной.
  static String _presetVarSummary(WizardVar v, String value,
      SelectableRule preset, String Function(String tag)? targetLabel) {
    final title = v.title.isNotEmpty ? v.title : v.name;
    if (v.type == 'bool') {
      return value == 'true'
          ? getLocalText.s("%s: on", title)
          : getLocalText.s("%s: off", title);
    }
    String optionTitle(String raw) => v.options
        .firstWhere((o) => o.value == raw,
            orElse: () => WizardOption(value: raw, title: raw))
        .title;
    final text = switch (v.type) {
      'outbound' => targetLabel?.call(value) ?? value,
      'dns_servers' => preset.dnsServers
              .where((s) => s['tag'] == value)
              .map((s) => s['description'])
              .whereType<String>()
              .firstOrNull ??
          value,
      'text_list' => value
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .map(optionTitle)
          .join(', '),
      _ => optionTitle(value),
    };
    return '$title: $text';
  }

  static String ruleSubtitle(CustomRule rule, SelectableRule? preset,
      {String Function(String tag)? targetLabel}) {
    if (rule.kind == CustomRuleKind.preset) {
      if (preset == null) return getLocalText.s("Preset not found — tap to fix");
      // §045: только non-default vars; preset.label дублирует title (rule.name)
      final extras = <String>[];
      for (final v in preset.vars) {
        // §265 — ref-var: её значение в ГЛОБАЛЬНОМ userVars, не в varsValues.
        // Subtitle читает varsValues → показал бы застрявшее/неверное значение
        // (напр. resolve_enabled: true, когда глобаль уже false). Ref-vars из
        // подписи исключаем — их состояние не место в subtitle правила.
        if (v.isRef) continue;
        // §266 — hidden-var (rule_enable и т.п.) служебная, не для показа;
        // §643 — internal (только для сборки) тоже.
        if (v.isFormHidden) continue;
        // 814 — выключателя в форме нет, пока ядро быстрого отказа не умеет.
        if (v.name == kFastFailVar && kFastFailMinCore == null) continue;
        final value = rule.varsValues[v.name] ?? v.defaultValue;
        if (value.isEmpty || value == v.defaultValue) continue;
        extras.add(_presetVarSummary(v, value, preset, targetLabel));
      }
      if (extras.isEmpty) return getLocalText.s("Tap to edit");
      return getLocalText.s("%s — tap to edit", extras.take(2).join(' · '));
    }
    // Выбор `@outbound` — подписью Направления, как в выборе цели рядом.
    final summary = rule is CustomRuleJson && targetLabel != null
        ? rule.summaryWith(outLabel: targetLabel(rule.out))
        : rule.summary();
    return summary.isEmpty
        ? getLocalText.s("Tap to add match fields")
        : getLocalText.s("%s — tap to edit", summary);
  }

  /// §279 (§3.5.1) — дедуп по DISPLAY-резолвнутым именам: live-label'ы
  /// preset-строк (из локализованного [template]) + сохранённые снапшоты.
  /// Иначе inline-правило можно назвать ровно как видимый label пресета и
  /// получить визуальный дубль. [template] null (холодный кэш) → сравнение
  /// только по сохранённым именам (как раньше).
  static String uniqueCustomRuleName(
    String requested,
    String selfId,
    List<CustomRule> customRules,
    WizardTemplate? template,
  ) {
    final others =
        visibleRuleNames(customRules, template, excludeId: selfId);
    if (!others.contains(requested)) return requested;
    var i = 2;
    while (others.contains('$requested ($i)')) {
      i++;
    }
    return '$requested ($i)';
  }
}
