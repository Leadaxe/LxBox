import '../models/custom_rule.dart';
import '../models/parser_config.dart' show SelectableRule;
import '../models/preset_rule_set.dart' show remoteRuleSetsOfPreset;
import 'rule_set_downloader.dart';

/// Задача 792 — файлы наборов удалённого правила, на которые больше никто не
/// ссылается. Своё правило — файлы его ссылок (кэш по id правила и ссылке,
/// чужих ссылок на них нет). Пресет — файлы `<presetId>|<tag>` общие у всех
/// копий пресета: удаляются, только когда в [remaining] не осталось правила
/// с тем же пресетом. Один путь для экрана Routing и Debug API.
///
/// Возвращает теги наборов пресета, чьи файлы удалены (экрану — сбросить
/// отметки «скачано»).
Future<List<String>> deleteRuleSetFilesOfRemovedRule(
  CustomRule removed,
  Iterable<CustomRule> remaining,
  SelectableRule? preset,
) async {
  if (removed.allRefs.isNotEmpty) {
    for (final cacheId in removed.cacheIds) {
      await RuleSetDownloader.delete(cacheId);
    }
    return const [];
  }
  if (removed is! CustomRulePreset || preset == null) return const [];
  final shared = remaining.any(
      (r) => r is CustomRulePreset && r.presetId == removed.presetId);
  if (shared) return const [];
  final tags = [for (final rs in remoteRuleSetsOfPreset(preset)) rs.tag];
  for (final tag in tags) {
    await RuleSetDownloader.deleteForPreset(removed.presetId, tag);
  }
  return tags;
}
