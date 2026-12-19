import 'package:flutter/material.dart';

import '../../../models/parser_config.dart' show WizardVar;
import '../../../services/builder/fast_fail.dart'
    show kFastFailMinCore, kFastFailVar;
import '../../../services/builder/if_engine.dart' show evalCond, makeResolver;
import '../../../widgets/outbound_picker.dart';
import '../../../widgets/template_var_list.dart'
    show VarMultiSelect, VarTextField;
import '../../../services/rule_set_downloader.dart';
import '../../rule_set_view_screen.dart';
import '../edit_controller.dart';
import '../sections/srs_section.dart' show RuleSetViewButton;
import '../widgets/section_header.dart';
import 'params_tab.dart' show ParamsTabActions;
import '../../../services/l10n/locale_controller.dart';

/// §053 Stage 3 — Params tab для preset-ветки (§033 / §045).
///
/// Если preset null — broken-preset fallback с Delete-кнопкой.
/// Иначе — banner с preset.label + Name/Switch + список var-widgets.
class PresetParamsTab extends StatelessWidget {
  const PresetParamsTab({
    super.key,
    required this.outboundOptions,
    required this.actions,
    this.targetServers = const [],
  });

  /// Задача 790 — цели раздела Servers для переменной цели пресета.
  final List<RuleTargetServer> targetServers;
  final List<OutboundOption> outboundOptions;
  final ParamsTabActions actions;

  @override
  Widget build(BuildContext context) {
    final c = CustomRuleEditScope.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final preset = c.preset;

    if (preset == null) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
            16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.errorContainer.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.warning_amber_outlined, color: cs.error, size: 18),
                  const SizedBox(width: 6),
                  Text(getLocalText.s("Preset not found"),
                      style: TextStyle(
                          fontWeight: FontWeight.w600, color: cs.error)),
                ]),
                const SizedBox(height: 4),
                Text(
                  getLocalText.s(
                      "Preset \"%s\" no longer exists in this version of the app. The rule will be skipped when the config is generated. Delete it or update to a newer version that still has this preset.",
                      c.initial.presetId),
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            icon: Icon(Icons.delete_outline, size: 18, color: cs.error),
            label: Text(getLocalText.s("Delete rule"),
                style: TextStyle(color: cs.error)),
            onPressed: actions.onDelete,
          ),
        ],
      );
    }

    // Hidden-vars (wizard_ui: hidden) не редактируются юзером — их значение
    // приходит из default_value при раскрытии пресета. Из редактора исключаем.
    // §265 — ref-vars ПОКАЗЫВАЕМ, но подставляем определение целевой глобали
    // (type/options/title/tooltip из секции-владельца, резолвлено контроллером
    // в refVarDefs), сохраняя `ref` — контрол читает/пишет глобальный userVars,
    // не varsValues. Битая ссылка (нет в refVarDefs) → пропускаем.
    final visibleVars = <WizardVar>[];
    for (final v in preset.vars) {
      // §643 — `internal` (только для сборки) в форме не показывается, как
      // и `hidden`.
      if (v.isFormHidden) continue;
      // 814 — закреплённое ядро быстрого отказа не умеет: выключателя нет.
      if (v.name == kFastFailVar && kFastFailMinCore == null) continue;
      if (v.isRef) {
        final g = c.refVarDefs[v.ref];
        if (g == null || g.isInternal) continue;
        visibleVars.add(WizardVar(
          name: g.name,
          type: g.type,
          defaultValue: g.defaultValue,
          wizardUI: g.wizardUI,
          options: g.options,
          optionsOpen: g.optionsOpen,
          title: g.title,
          tooltip: g.tooltip,
          required: g.required,
          unique: g.unique,
          enable: g.enable,
          ref: v.ref, // помечаем как ref → контрол пойдёт в globalVars
        ));
      } else {
        visibleVars.add(v);
      }
    }

    // Задача 792 — скачиваемые наборы пресета (у локальных файла нет).
    final remoteTags = <String>[
      for (final rs in preset.ruleSets)
        if (rs['type'] == 'remote' && rs['tag'] is String && rs['tag'] != '')
          rs['tag'] as String,
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(
          16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cs.primaryContainer.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.push_pin_outlined, size: 16, color: cs.primary),
                const SizedBox(width: 6),
                Text(getLocalText.s("Based on preset"),
                    style: TextStyle(fontSize: 12, color: cs.primary)),
                // §231 — чип «DNS»: пресет трогает DNS-настройки (сервер/правило).
                if (preset.touchesDns) ...[
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      border:
                          Border.all(color: cs.primary.withValues(alpha: 0.5)),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.dns_outlined, size: 12, color: cs.primary),
                      const SizedBox(width: 3),
                      // l10n-exempt: acronym, same in all locales
                      Text('DNS',
                          style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: cs.primary)),
                    ]),
                  ),
                ],
              ]),
              const SizedBox(height: 4),
              Text(preset.label,
                  style: theme.textTheme.bodyLarge
                      ?.copyWith(fontWeight: FontWeight.w600)),
              if (preset.description.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(preset.description,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ],
            ],
          ),
        ),
        // §231 — инфо-блок: пресет затрагивает DNS. Глядя на правило, юзер
        // должен понимать, что оно вносит сущности в DNS Settings.
        // Нейтрально-информативный стиль (как баннер «Based on preset») —
        // НЕ warning/error: это фича правила, а не проблема.
        if (preset.touchesDns) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.dns_outlined, size: 16, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    getLocalText.s(
                        "This rule changes DNS settings — it adds a DNS server and/or a DNS rule. See DNS Settings."),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              // §264 — имя пресета read-only: юзер его не правит. §279 —
              // показываем LIVE display-имя (label локализованного шаблона +
              // порядковый суффикс копии, передан RoutingScreen'ом), а не
              // сохранённый снапшот из nameCtrl: снапшот заморожен на локали
              // создания. nameCtrl не трогаем — save сохраняет снапшот.
              child: TextFormField(
                key: ValueKey('preset-name-${c.displayName ?? preset.label}'),
                initialValue: c.displayName ??
                    (preset.label.isNotEmpty ? preset.label : c.initial.name),
                readOnly: true,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: getLocalText.s("Name"),
                  isDense: true,
                  prefixIcon: const Icon(Icons.lock_outline, size: 18),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Switch(
              value: c.enabled,
              // §264 — locked-пресет нельзя выключить (disabled и в редакторе).
              onChanged: preset.locked ? null : c.setEnabled,
            ),
          ],
        ),
        // PARAMETERS секция показывается только если у preset'а есть vars.
        // Для preset'ов без vars (e.g. Block Ads, BitTorrent direct) — пусто;
        // показывать заголовок без контента — шум. Hidden-vars (wizard_ui:
        // hidden, e.g. магическая dns_server у FakeIP) не редактируются юзером —
        // их значение приходит из default_value; из редактора их исключаем,
        // иначе рисуется мёртвый контрол (dropdown из одного пункта).
        if (visibleVars.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(getLocalText.s("PARAMETERS"),
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: cs.primary, fontWeight: FontWeight.w600)),
          const Divider(),
          for (final (i, v) in visibleVars.indexed)
            _PresetVarWidget(
              v: v,
              outboundOptions: outboundOptions,
              targetServers: targetServers,
              onBoolVarFailed: actions.onBoolVarFailed,
              // `#enable` переменной — по текущим значениям формы, до
              // сохранения; сохранённое значение не трогается.
              enabled: presetVarEnabled(
                v,
                presetVars: preset.vars,
                varsValues: c.varsValues,
                globalVars: c.globalVars,
                refVarDefs: c.refVarDefs,
              ),
              // Поле, чей `#enable` смотрит на переменную прямо над ним, —
              // её подчинённое: с отступом.
              nested: i > 0 &&
                  presetVarEnableRefs(v).contains(visibleVars[i - 1].name),
            ),
        ],
        // Задача 792 — наборы пресета: строка с «глазом», как у своего
        // правила; скачивание остаётся за переменными пресета.
        if (remoteTags.isNotEmpty) ...[
          const SizedBox(height: 20),
          SectionHeader(
            title: getLocalText.s("Rule sets"),
            hint: getLocalText.s(
                "Rule-set files of this preset. Tap the eye to see what is inside."),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  getLocalText.s("Rule sets in this rule: %d", remoteTags.length),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              RuleSetViewButton(
                onPressed: () => openRuleSetView(context, () async => [
                  for (final tag in remoteTags)
                    RuleSetViewRef(
                      name: tag,
                      path: await RuleSetDownloader.cachedPathForPreset(
                          c.initial.presetId, tag),
                    ),
                ]),
              ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        const Divider(),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: const Icon(Icons.save, size: 18),
          label: Text(getLocalText.s("Save")),
          onPressed: actions.onSave,
        ),
      ],
    );
  }
}

/// Имена переменных, на которые смотрит `#enable` объявления [v].
Set<String> presetVarEnableRefs(WizardVar v) {
  final out = <String>{};
  void walk(dynamic n) {
    if (n is String && n.startsWith('@')) out.add(n.substring(1));
    if (n is List) n.forEach(walk);
    if (n is Map) {
      for (final e in n.entries) {
        walk(e.key);
        walk(e.value);
      }
    }
  }

  walk(v.enable);
  return out;
}

/// Доступно ли поле переменной пресета [v]: условие `#enable` объявления по
/// текущим значениям формы — переменные пресета ([varsValues], нет ключа —
/// умолчание объявления) поверх глобальных ([globalVars], у ссылок —
/// умолчания [refVarDefs]), как в сборке. Нет условия — доступно.
bool presetVarEnabled(
  WizardVar v, {
  required List<WizardVar> presetVars,
  required Map<String, String> varsValues,
  required Map<String, String> globalVars,
  required Map<String, WizardVar> refVarDefs,
}) {
  final cond = v.enable;
  if (cond == null) return true;
  final values = <String, String>{};
  final nodes = <String, WizardVar>{};
  for (final e in refVarDefs.entries) {
    values[e.key] = globalVars[e.key] ?? e.value.defaultValue;
    nodes[e.key] = e.value;
  }
  for (final e in globalVars.entries) {
    values.putIfAbsent(e.key, () => e.value);
  }
  for (final pv in presetVars) {
    if (pv.isRef) continue;
    values[pv.name] = varsValues[pv.name] ?? pv.defaultValue;
    nodes[pv.name] = pv;
  }
  return evalCond(cond, makeResolver(values, nodes));
}

/// Один var-widget из preset (одно поле PARAMETERS-секции). Тип решается
/// `v.type`: outbound / dns_servers / enum / bool. Unsupported тип →
/// error-text (видим в Params tab — пресет шаблона требует апдейт).
class _PresetVarWidget extends StatelessWidget {
  const _PresetVarWidget({
    required this.v,
    required this.outboundOptions,
    required this.onBoolVarFailed,
    this.targetServers = const [],
    this.enabled = true,
    this.nested = false,
  });

  /// Ложное `#enable`: поле недоступно, подпись приглушена.
  final bool enabled;

  /// Подчинённое поле переменной над ним: отступ на ширину переключателя.
  final bool nested;

  final WizardVar v;
  final List<OutboundOption> outboundOptions;
  final List<RuleTargetServer> targetServers;
  final void Function(String varDisplay) onBoolVarFailed;

  @override
  Widget build(BuildContext context) {
    final field = _build(context);
    return Padding(
      padding: EdgeInsets.only(left: nested ? 24 : 0),
      child: enabled
          ? field
          : ExcludeFocus(
              child: IgnorePointer(
                child: Opacity(opacity: 0.45, child: field),
              ),
            ),
    );
  }

  Widget _build(BuildContext context) {
    final c = CustomRuleEditScope.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final preset = c.preset!;
    final label = v.title.isNotEmpty ? v.title : v.name;
    // У переключателя пустого значения не бывает — пометка «(optional)»
    // ему ни к чему (§588: `required` без ключа = false).
    // Список со своим пунктом пустого значения («Not set (default)») уже
    // говорит, что выбирать не обязательно.
    final hasEmptyOption = v.options.any((o) => o.value.isEmpty);
    final subtitle = (v.required || v.type == 'bool' || hasEmptyOption)
        ? v.tooltip
        : (v.tooltip.isEmpty
            ? getLocalText.s("(optional)")
            : getLocalText.s("%s · (optional)", v.tooltip));

    // §555 — значение и запись для типов без собственной семантики хранения
    // (text / int / text_list / enum с `options_open`): ref-var — глобальный
    // userVars, обычная — varsValues; нет ключа — `default_value`.
    String currentValue() {
      if (v.isRef) return c.globalVars[v.ref] ?? v.defaultValue;
      return c.varsValues.containsKey(v.name)
          ? (c.varsValues[v.name] ?? '')
          : v.defaultValue;
    }

    void write(String val) =>
        v.isRef ? c.setGlobalVar(v.ref, val) : c.setVarValue(v.name, val);

    // Ветки ниже: `text_list` + `options` — множественный выбор; `options_open`
    // — список плюс своё значение; закрытые `options` у `text`/`int` — как
    // `enum` (TEMPLATE_LANG §2.1, SPEC 143 D-125).
    final kind = (v.type == 'text_list' && v.options.isNotEmpty)
        ? (v.optionsOpen ? 'list' : 'multi')
        : (v.options.isNotEmpty &&
                v.optionsOpen &&
                const {'enum', 'text', 'int'}.contains(v.type))
            ? 'open'
            : (v.options.isNotEmpty && const {'text', 'int'}.contains(v.type))
                ? 'enum'
                : (const {'text', 'int', 'text_list'}.contains(v.type)
                    ? 'open'
                    : v.type);

    Widget control;
    switch (kind) {
      case 'multi':
        control = VarMultiSelect(
          key: ValueKey('preset-multi-${v.name}'),
          v: v,
          value: currentValue(),
          onChanged: write,
        );
      case 'list':
        // §691 — список со своими значениями: поле + ▾ подсказок.
        control = VarTextField(
          key: ValueKey('preset-list-${v.name}'),
          value: currentValue(),
          label: '',
          maxLines: 6,
          listMode: true,
          hintText: getLocalText.s("One per line, or pick from the list"),
          suggestions: v.optionValues,
          suggestionLabels: [for (final o in v.options) o.title],
          onChanged: write,
        );
      case 'open':
        final isInt = v.type == 'int';
        control = VarTextField(
          key: ValueKey('preset-text-${v.name}'),
          value: currentValue(),
          label: '',
          numeric: isInt,
          maxLines: v.type == 'text_list' ? 4 : 1,
          suggestions: v.optionValues,
          onChanged: (val) {
            if (!isInt || val.isEmpty) return write(val);
            final n = int.tryParse(val);
            write(n == null ? val : n.clamp(0, 65535).toString());
          },
        );
      case 'outbound':
        // §265 — ref-var: значение/запись через глобальный userVars.
        final current = v.isRef
            ? (c.globalVars[v.ref] ?? v.defaultValue)
            : (c.varsValues[v.name] ?? v.defaultValue);
        control = OutboundPicker(
          value: current,
          options: outboundOptions,
          // Задача 790 — сервер целью: только своя переменная пресета;
          // ref-var глобальная и уходит не только в это правило.
          servers: v.isRef ? const [] : targetServers,
          onChanged: (val) =>
              v.isRef ? c.setGlobalVar(v.ref, val) : c.setVarValue(v.name, val),
          dense: false,
        );
      case 'dns_servers':
        // Семантика (§033): varsValues содержит ключ → explicit выбор
        // (включая пустую строку = "— default DNS" для optional); ключ
        // отсутствует → применяется `default_value` пресета.
        // §265 — ref-var: значение из глобального userVars.
        final String currentKey;
        if (v.isRef) {
          currentKey = c.globalVars[v.ref] ?? v.defaultValue;
        } else {
          final hasExplicit = c.varsValues.containsKey(v.name);
          final stored = c.varsValues[v.name];
          currentKey = hasExplicit ? (stored ?? '') : v.defaultValue;
        }
        final items = <DropdownMenuItem<String>>[];
        if (!v.required) {
          items.add(DropdownMenuItem<String>(
            value: '',
            child: Text(getLocalText.s("— (default DNS)"),
                style:
                    const TextStyle(fontSize: 13, fontStyle: FontStyle.italic)),
          ));
        }
        for (final s in preset.dnsServers) {
          final tag = s['tag'] as String?;
          if (tag == null || tag.isEmpty) continue;
          final descr = (s['description'] as String?) ?? tag;
          items.add(DropdownMenuItem<String>(
            value: tag,
            child: Text(descr, style: const TextStyle(fontSize: 13)),
          ));
        }
        final effectiveKey = items.any((i) => i.value == currentKey)
            ? currentKey
            : (items.isNotEmpty ? items.first.value! : '');
        control = DropdownButton<String>(
          isExpanded: true,
          isDense: false,
          value: effectiveKey,
          items: items,
          onChanged: (val) {
            if (val == null) return;
            v.isRef ? c.setGlobalVar(v.ref, val) : c.setVarValue(v.name, val);
          },
        );
      case 'enum':
        // §555 — сюда же `text`/`int` с закрытыми `options`.
        // §265 — ref-var: значение из глобального userVars (globalVars),
        // запись через setGlobalVar; обычная var — из varsValues/setVarValue.
        final String currentKey;
        if (v.isRef) {
          currentKey = c.globalVars[v.ref] ?? v.defaultValue;
        } else {
          final hasExplicit = c.varsValues.containsKey(v.name);
          final stored = c.varsValues[v.name];
          currentKey = hasExplicit ? (stored ?? '') : v.defaultValue;
        }
        final items = <DropdownMenuItem<String>>[];
        // Вариант с пустым значением («Not set (default)») уже в списке —
        // второй пункт с тем же значением не добавляется.
        if (!v.required && !v.options.any((o) => o.value.isEmpty)) {
          items.add(DropdownMenuItem<String>(
            value: '',
            child: Text(getLocalText.s("— (none)"),
                style:
                    const TextStyle(fontSize: 13, fontStyle: FontStyle.italic)),
          ));
        }
        for (final o in v.options) {
          items.add(DropdownMenuItem<String>(
            value: o.value,
            child: Text(o.title, style: const TextStyle(fontSize: 13)),
          ));
        }
        final effectiveKey = items.any((i) => i.value == currentKey)
            ? currentKey
            : (items.isNotEmpty ? items.first.value! : '');
        control = DropdownButton<String>(
          isExpanded: true,
          isDense: false,
          value: effectiveKey,
          items: items,
          onChanged: (val) {
            if (val == null) return;
            if (v.isRef) {
              c.setGlobalVar(v.ref, val);
            } else {
              c.setVarValue(v.name, val);
            }
          },
        );
      case 'bool':
        // §045: bool var → Switch; storage хранит "true"/"false" string'ом.
        // Если var управляет remote rule_set'ом (`enabled: "@<v.name>"`):
        // toggle-on auto-downloads .srs; на fail откатываем + caller
        // показывает snackbar через `onBoolVarFailed`.
        // §265 — ref-var (напр. resolve_enabled): значение из globalVars
        // (userVars), запись через setGlobalVar; обычная — varsValues.
        final String raw;
        if (v.isRef) {
          raw = c.globalVars[v.ref] ?? v.defaultValue;
        } else {
          final hasExplicit = c.varsValues.containsKey(v.name);
          final stored = c.varsValues[v.name];
          raw = hasExplicit ? (stored ?? '') : v.defaultValue;
        }
        final current = raw.toLowerCase() == 'true';
        final downloading = c.boolVarDownloading.contains(v.name);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: theme.textTheme.bodyLarge),
                    if (subtitle.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(subtitle,
                            style: TextStyle(
                                fontSize: 12, color: cs.onSurfaceVariant)),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (downloading)
                const SizedBox(
                  width: 32,
                  height: 32,
                  child: Padding(
                    padding: EdgeInsets.all(8),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                Switch(
                  value: current,
                  onChanged: (val) async {
                    // §265 — ref-var пишем в глобальный userVars.
                    if (v.isRef) {
                      await c.setGlobalVar(v.ref, val ? 'true' : 'false');
                      return;
                    }
                    final failed = await c.onBoolVarToggle(v, val);
                    if (failed) onBoolVarFailed(label);
                  },
                ),
            ],
          ),
        );
      default:
        control = Text(
          getLocalText.s("(unsupported var type: %s)", v.type),
          style: TextStyle(fontSize: 12, color: cs.error),
        );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: theme.textTheme.bodyLarge),
          if (subtitle.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(subtitle,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ),
          const SizedBox(height: 8),
          control,
        ],
      ),
    );
  }
}
