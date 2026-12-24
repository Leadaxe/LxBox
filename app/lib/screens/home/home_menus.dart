import 'package:flutter/material.dart';

import '../../controllers/home_controller.dart';
import '../../models/home_state.dart';
import '../../services/probe/probe_controller.dart';
import '../../services/settings_storage.dart';
import '../../services/template_loader.dart';
import '../../services/l10n/locale_controller.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/disposes_with.dart';
import 'widgets/nodes_header.dart' show NodeSortModeIcon;

/// §070 — modal bottom sheet опций сортировки нод (long-press по sort-кнопке
/// в [NodesHeader]). Sheet остаётся открытым — можно тоггнуть несколько опций
/// подряд; `StatefulBuilder` перерисовывает чекбоксы локально. Изменения сразу
/// пишутся в [controller] (его `state` читается свежим на каждый rebuild —
/// между нашими `setSheetState` контроллер мог emit'нуть).
Future<void> showSortOptionsMenu(
  BuildContext context,
  HomeController controller,
) async {
  await showAppBottomSheet<void>(
    context: context,
    builder: (sheetCtx) => StatefulBuilder(
      builder: (sheetCtx, setSheetState) {
        final s = controller.state;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(getLocalText.s("Sort options"),
                    style: Theme.of(sheetCtx).textTheme.titleMedium),
                const SizedBox(height: 12),
                // §100 — выбор режима сортировки (incl. Custom = ручная,
                // включает видимые drag-полоски §098). Раньше manual входился
                // только через drag; теперь — явный выбор.
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final m in NodeSortMode.values)
                      ChoiceChip(
                        avatar: Icon(m.icon, size: 16),
                        label: Text(m.label()),
                        selected: s.sortMode == m,
                        onSelected: (_) {
                          controller.setSortMode(m);
                          setSheetState(() {});
                        },
                      ),
                  ],
                ),
                const Divider(height: 24),
                CheckboxListTile(
                  value: s.pinDirect,
                  onChanged: (v) {
                    controller.setPinDirect(v ?? false);
                    setSheetState(() {});
                  },
                  title: Text(getLocalText.s("Pin DIRECT to top")),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
                CheckboxListTile(
                  value: s.pinAuto,
                  onChanged: (v) {
                    controller.setPinAuto(v ?? false);
                    setSheetState(() {});
                  },
                  title: Text(getLocalText.s("Pin AUTO to top")),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
                CheckboxListTile(
                  value: s.resortOnManualPing,
                  onChanged: (v) {
                    controller.setResortOnManualPing(v ?? false);
                    setSheetState(() {});
                  },
                  title: Text(getLocalText.s("Re-sort on manual ping")),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// §040 — modal bottom sheet настроек ping (long-press по reload-кнопке).
/// Scope-переключатель All directions / текущее Направление (если у Направления есть
/// override — стартует в group-mode с его значениями). Пресеты URL из
/// template, ручные URL/timeout. Поля показывают значения выбранной стороны;
/// изменённое руками поле переключение не заменяет. Save пишет в
/// [SettingsStorage] выбранной стороне (глобально или per-group) только то, что
/// отличается от её значений, и дёргает `controller.reloadPingOptions()`.
///
/// [shared] (#257, экран подписки) — значения, с которыми пойдёт проверка:
/// её per-group значения не касаются, поэтому переключателя и Reset нет.
/// Нетронутое умолчание не пишется: пока тайм-аут не задан, у проверки
/// подписки и у главного экрана он разный.
Future<void> showPingSettings(
  BuildContext context,
  HomeController? controller, {
  ({String url, int timeoutMs})? shared,
}) async {
  assert(controller != null || shared != null);
  // §279 — typed PingOptionsModel из локализованного шаблона (load() на
  // каждое открытие sheet'а → имена пресетов всегда на активной локали).
  final template = await TemplateLoader.load();
  final presets = template.pingOptionsModel.presets;

  if (!context.mounted) return;
  // §040: dialog scope — global / per-group. Если у текущего Направления есть
  // override → стартуем в group-mode с его значениями. Иначе global-mode
  // с глобальным URL/timeout (resolved через storage > template).
  final currentGroup =
      shared != null ? '' : controller?.state.selectedGroup ?? '';
  final allOpts = await SettingsStorage.getPingOptions();
  final groupsRaw = allOpts['groups'];
  final groupOverride =
      (groupsRaw is Map<String, dynamic>) && currentGroup.isNotEmpty
          ? (groupsRaw[currentGroup] as Map<String, dynamic>?)
          : null;
  final hasGroupOverride = groupOverride != null;

  if (!context.mounted) return;
  var applyToGroup = hasGroupOverride;
  final global = shared ??
      (url: controller?.pingUrl ?? '', timeoutMs: controller?.pingTimeout ?? 0);
  // Чего у Направления своего нет, то у него общее.
  final groupUrl = (groupOverride?['url'] as String?) ?? '';
  final group = (
    url: groupUrl.isEmpty ? global.url : groupUrl,
    timeoutMs:
        (groupOverride?['timeout_ms'] as num?)?.toInt() ?? global.timeoutMs,
  );
  ({String url, int timeoutMs}) shown() => applyToGroup ? group : global;

  final urlCtrl = TextEditingController(text: shown().url);
  final timeoutCtrl = TextEditingController(text: '${shown().timeoutMs}');
  // Поле изменено человеком: переключение стороны его не заменяет.
  var urlEdited = false;
  var timeoutEdited = false;

  await showAppBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DisposesWith(
      controllers: [urlCtrl, timeoutCtrl],
      child: StatefulBuilder(
      builder: (ctx, setSheetState) {
        final canApplyToGroup = currentGroup.isNotEmpty;
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(getLocalText.s("Ping Settings"),
                  style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (canApplyToGroup) ...[
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                        value: false, label: Text(getLocalText.s("All directions"))),
                    ButtonSegment(
                        value: true,
                        label: Text(currentGroup,
                            overflow: TextOverflow.ellipsis)),
                  ],
                  selected: {applyToGroup},
                  onSelectionChanged: (s) {
                    setSheetState(() {
                      applyToGroup = s.first;
                      if (!urlEdited) urlCtrl.text = shown().url;
                      if (!timeoutEdited) {
                        timeoutCtrl.text = '${shown().timeoutMs}';
                      }
                    });
                  },
                ),
                const SizedBox(height: 12),
              ],
              if (presets.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: presets.map((p) {
                    final selected = urlCtrl.text == p.url;
                    return ChoiceChip(
                      label:
                          Text(p.name, style: const TextStyle(fontSize: 12)),
                      selected: selected,
                      onSelected: (_) => setSheetState(() {
                        urlCtrl.text = p.url;
                        urlEdited = p.url != shown().url;
                      }),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: urlCtrl,
                onChanged: (v) => urlEdited = v.trim() != shown().url,
                decoration: InputDecoration(
                  labelText: getLocalText.s("Test URL"),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: timeoutCtrl,
                onChanged: (v) =>
                    timeoutEdited = v.trim() != '${shown().timeoutMs}',
                decoration: InputDecoration(
                  labelText: getLocalText.s("Timeout (ms)"),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  if (applyToGroup && hasGroupOverride)
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.restart_alt, size: 18),
                        label: Text(getLocalText.s("Reset to global")),
                        onPressed: () async {
                          await SettingsStorage.clearGroupPing(currentGroup);
                          await controller?.reloadPingOptions();
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                    ),
                  if (applyToGroup && hasGroupOverride)
                    const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        await ProbeController.savePingChanges(
                          shown(),
                          url: urlCtrl.text.trim(),
                          timeoutMs: int.tryParse(timeoutCtrl.text.trim()),
                          group: applyToGroup ? currentGroup : null,
                        );
                        await controller?.reloadPingOptions();
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                      child: Text(getLocalText.s("Save")),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
      ),
    ),
  );
}
