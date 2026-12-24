import 'contract/body_sanitizer.dart' show coreAtLeast;

/// 815 — сетевой стек TUN (переменная `tun_stack`).
///
/// Ядро 1.15 собрано без gVisor: значения `gvisor` и `mixed` оно молча
/// заменяет своим стеком, его имя — `go`. Поэтому в приложении вариантов два:
/// `system` и `go`, а прежние имена читаются как `go`.
///
/// Ядро линии 1.14 значения `go` не знает и с ним не стартует. На нём стоят
/// лаунчер и L×Box до 2.27, значение из файла они пишут в конфиг без проверки.
/// Поэтому в файлы обмена `go` уходит под именем [kTunStackWireName]: его
/// принимают обе линии, а эта сборка читает его обратно как `go`.
const String kTunStackVar = 'tun_stack';
const String kTunStackSystem = 'system';
const String kTunStackGo = 'go';
const String kTunStackWireName = 'gvisor';

/// Первая линия ядра, которая знает `go`. Без суффикса `-lx.N`: младше любой
/// сборки форка `1.15.0-lx.*`, включая её rc.
const String kTunStackGoMinCore = '1.15.0';

/// Значение хранения: прежние имена собственного стека → `go`.
String canonicalTunStack(String value) =>
    value == 'gvisor' || value == 'mixed' ? kTunStackGo : value;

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

/// Значение для конфига. Ядру 1.15+ — как есть. Ядру старше `go` не пишется:
/// выбранный человеком [stored] стек уходит прежним именем, а невыбранный —
/// прежним умолчанием `system`. Версия неизвестна (ядро занято и не ответило) —
/// пустое значение: его принимают обе линии, и на 1.15 это тот же `go`.
String tunStackForCore(
  String value, {
  required String coreVersion,
  required bool stored,
}) {
  final v = canonicalTunStack(value);
  if (v != kTunStackGo) return v;
  if (coreVersion.isEmpty) return '';
  if (coreAtLeast(coreVersion, kTunStackGoMinCore)) return kTunStackGo;
  return stored ? kTunStackWireName : kTunStackSystem;
}
