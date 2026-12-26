import '../models/direction.dart';
import '../models/home_state.dart';
import 'settings_storage.dart';

/// Поля [directionFacts]: правкой не меняются.
const kDirectionFacts = {
  'exit_count', 'exits_from', 'exits', 'config_stale', 'auto_selected',
};

/// Что о Направлении известно сверх настроек: какие у него выходы и выбран ли
/// автоузел. Имена полей — общие с лаунчером.
///
/// Выходы не считаются заново: они из конфига работающего ядра (`core`), а без
/// него — из последнего собранного (`config`). Направления там нет (выключено,
/// конфига ещё не собирали) — `exit_count: null`, а не ноль.
Map<String, Object?> directionFacts(Direction d, HomeState? home,
    {int names = 50}) {
  final running = home != null && home.tunnelUp && home.runningModel != null;
  final raw = home?.activeModel.rawOf(d.tag);
  final exits = raw == null
      ? null
      : [...(raw['outbounds'] as List? ?? const []).whereType<String>()];
  // Ядро групп ещё не прислало — выбор не известен.
  final selected = home == null || !home.tunnelUp
      ? ''
      : home.ccGroups.where((g) => g.tag == d.tag).firstOrNull?.selected ?? '';
  return {
    'exit_count': exits?.length,
    'exits_from': exits == null
        ? ''
        : running
            ? 'core'
            : 'config',
    'exits': exits?.take(names).toList(),
    // Настройки новее: список — о прежнем конфиге.
    if (exits != null &&
        (SettingsStorage.configDirty ||
            running && home.configChangedNeedRestart))
      'config_stale': true,
    if (selected.isNotEmpty) 'auto_selected': selected == d.autoTag,
  };
}
