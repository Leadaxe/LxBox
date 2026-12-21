/// 815 — сетевой стек TUN (переменная `tun_stack`), стабильная линия.
///
/// Эта сборка стоит на ядре 1.14: оно знает `system`, `gvisor` и `mixed` и
/// не знает `go` — имя собственного стека ядра 1.15. Выбор человека хранится
/// и уходит в конфиг как есть, как в 2.26.5. `go` может прийти только из
/// файла или бэкапа сборки на ядре 1.15 — он читается как `gvisor`, тот же
/// собственный стек ядра под именем, которое знают обе линии.
const String kTunStackVar = 'tun_stack';
const String kTunStackSystem = 'system';
const String kTunStackGo = 'go';
const String kTunStackWireName = 'gvisor';

/// Первая линия ядра, которая знает `go`. Без суффикса `-lx.N`: младше любой
/// сборки форка `1.15.0-lx.*`, включая её rc.
const String kTunStackGoMinCore = '1.15.0';

/// Значение хранения: `go` линии 1.15 → `gvisor`, прочее как есть.
String canonicalTunStack(String value) =>
    value == kTunStackGo ? kTunStackWireName : value;

/// Переводит `vars.tun_stack` документа хранения [doc] на месте.
void canonicalizeTunStackIn(Map<String, dynamic> doc) =>
    _mapTunStack(doc, canonicalTunStack);

/// Имя для файла обмена (полный бэкап, перенос на компьютер).
String exportTunStack(String value) =>
    value == kTunStackGo ? kTunStackWireName : value;

/// То же для документа хранения [doc], на месте.
void exportTunStackIn(Map<String, dynamic> doc) =>
    _mapTunStack(doc, exportTunStack);

void _mapTunStack(Map<String, dynamic> doc, String Function(String) f) {
  final vars = doc['vars'];
  if (vars is! Map) return;
  final value = vars[kTunStackVar];
  if (value is String) vars[kTunStackVar] = f(value);
}

/// Значение для конфига. Ядро 1.14 принимает сохранённое значение как есть,
/// `go` уходит как `gvisor`. [coreVersion] и [stored] оставлены ради общей
/// сигнатуры с develop: ядро 1.15 `gvisor` и `mixed` тоже принимает.
String tunStackForCore(
  String value, {
  required String coreVersion,
  required bool stored,
}) =>
    canonicalTunStack(value);
