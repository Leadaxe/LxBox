/// Имена копий: «Duplicate» у сервера и префикс копии папки (решение
/// владельца 21.12.2026: копия «в списке копируется», префикс сам; «префикс
/// явно делать #2 и если был например #4 делать #5»; «X или X #NN =>
/// X #NN+1» и для имени сервера). Те же правила — в
/// лаунчере.
library;

/// Имя или префикс, уже несущие номер копии: «X #4». Пробел перед «#»
/// необязателен — так выглядели префиксы копий до 21.12.2026.
final RegExp _numbered = RegExp(r'^(.*?)\s*#(\d+)$');

/// Единое правило имени копии (решение владельца 21.12.2026: «X или X #NN
/// => X #NN+1»): «X» → «X #2», «X #4» → «X #5», пусто → «#2». Номер, для
/// которого [taken] истинно, пропускается.
String nextCopyLabel(String raw, bool Function(String label) taken) {
  var base = raw.trim();
  var n = 2;
  final m = _numbered.firstMatch(base);
  if (m != null) {
    base = m.group(1)!.trim();
    n = int.parse(m.group(2)!) + 1;
  }
  for (;; n++) {
    final label = base.isEmpty ? '#$n' : '$base #$n';
    if (!taken(label)) return label;
  }
}

/// Имя копии сервера [raw]: «X #2», занято — «X #3»….
String copyNodeName(String raw, bool Function(String name) taken) =>
    nextCopyLabel(raw, taken);

/// Префикс копии папки: «X» → «X #2», «X #4» → «X #5», пустой → «#2».
/// Номер, занятый префиксом другого источника из [taken], пропускается.
String nextFolderCopyPrefix(String prefix, Iterable<String> taken) {
  final used = taken.map((p) => p.trim()).toSet();
  return nextCopyLabel(prefix, used.contains);
}
