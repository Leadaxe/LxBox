/// Что делает новый `HomeScreen` с конфигом после первичного чтения
/// хранилища (холодный старт, загрузка слота Workspaces, восстановление
/// бэкапа).
enum BootstrapConfigAction {
  /// Ничего: конфиг актуален или собирать не из чего.
  none,

  /// §116 case B — конфиг не прочёлся, но туннель жив и несёт рабочий
  /// конфиг: не пересобирать, показать постоянную плашку ошибки.
  configLoadError,

  /// Пересобрать через общую воронку (§338: с автоприменением при живом
  /// туннеле).
  rebuild,
}

/// Решение бутстрапа по состоянию после `init()` контроллеров.
///
/// - [hasEntries] — в хранилище есть источники (подписки, серверы, цепочки);
/// - [emptyConfig] — сохранённого конфига нет;
/// - [tunnelUp] — туннель поднят;
/// - [dirty] — `configDirty`: настройки новее конфига.
///
/// Правила:
/// 1. Есть источники, конфига нет, туннель поднят → [configLoadError].
/// 2. Есть источники и (конфига нет или он устарел) → [rebuild].
/// 3. Источников нет, конфиг устарел и он есть на диске → [rebuild]
///    (781: замена бэкапом без источников оставляла старый конфиг со
///    старыми серверами).
/// 4. Иначе → [none]. В том числе первый запуск: источников и конфига нет,
///    хотя `dirty` истинен (mtime-сравнение без файла конфига).
BootstrapConfigAction bootstrapConfigAction({
  required bool hasEntries,
  required bool emptyConfig,
  required bool tunnelUp,
  required bool dirty,
}) {
  if (hasEntries) {
    if (emptyConfig && tunnelUp) return BootstrapConfigAction.configLoadError;
    if (emptyConfig || dirty) return BootstrapConfigAction.rebuild;
    return BootstrapConfigAction.none;
  }
  if (dirty && !emptyConfig) return BootstrapConfigAction.rebuild;
  return BootstrapConfigAction.none;
}
