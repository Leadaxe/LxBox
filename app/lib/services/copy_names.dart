/// Имена копий: «Duplicate» у сервера и префикс копии папки (решение
/// владельца 21.12.2026: копия «в списке копируется», префикс сам; «префикс
/// явно делать #2 и если был например #4 делать #5»). Те же правила — в
/// лаунчере.
library;

final RegExp _copyName = RegExp(r'^Copy\d* (.+)$');
final RegExp _numberedPrefix = RegExp(r'^(.*)#(\d+)$');

/// Имя копии сервера [raw]: «Copy X», занято — «Copy2 X», «Copy3 X»….
/// Копия копии нумеруется от исходного имени, без «Copy Copy X».
String copyNodeName(String raw, bool Function(String name) taken) {
  var base = raw.trim();
  final m = _copyName.firstMatch(base);
  if (m != null) base = m.group(1)!;
  for (var k = 1;; k++) {
    final name = k == 1 ? 'Copy $base' : 'Copy$k $base';
    if (!taken(name)) return name;
  }
}

/// Префикс копии папки: «X» → «X#2», «X#4» → «X#5», пустой → «#2». Номер,
/// занятый префиксом другого источника из [taken], пропускается.
String nextFolderCopyPrefix(String prefix, Iterable<String> taken) {
  final used = taken.map((p) => p.trim()).toSet();
  var base = prefix.trim();
  var n = 2;
  final m = _numberedPrefix.firstMatch(base);
  if (m != null) {
    base = m.group(1)!;
    n = int.parse(m.group(2)!) + 1;
  }
  while (used.contains('$base#$n')) {
    n++;
  }
  return '$base#$n';
}
