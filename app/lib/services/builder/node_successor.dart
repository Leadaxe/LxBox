/// Контракт 1.1.254 — перевод собранного конфига в новую форму узлов
/// (`body.successor` реестра) под ядро, на котором он пойдёт.
///
/// Хранимая запись узла, бэкап и ссылка остаются старыми; ядру младше порога
/// и ядру с неизвестной версией уходит старая форма. Узел, который таблицей
/// не выразить, снимает гард реестра (`registry_gate.dart`) до групп и ссылок;
/// здесь — последний рубеж: старый тип в конфиге такого ядра валит его целиком.
library;

import '../../models/node_warning.dart';
import '../contract/body_sanitizer.dart' show coreKnownAtLeast;
import '../contract/registry.dart';
import '../contract/successor.dart';
import '../core_duration.dart';

/// Узел, не попавший в конфиг.
typedef SuccessorDrop = ({String tag, RegistryWarning warning});

/// Итог перевода: теги новых узлов, снятые узлы и поля, без которых узлы
/// переведены (`params.path`; сам узел в конфиге).
typedef SuccessorReport = ({
  List<String> moved,
  List<SuccessorDrop> dropped,
  List<SuccessorDrop> lost,
});

/// Переводит узлы `outbounds[]` в новую форму под ядро [coreVersion]:
/// переведённые дописываются в `endpoints[]`, прочие остаются на местах.
/// Общий срок, который новая форма берёт только из конфига, дописывается в
/// его корень. Переводить нечего — [config] не меняется.
SuccessorReport promoteNodes(
  Map<String, dynamic> config, {
  required String coreVersion,
}) {
  final moved = <String>[];
  final dropped = <SuccessorDrop>[];
  final lost = <SuccessorDrop>[];
  final report = (moved: moved, dropped: dropped, lost: lost);
  final outbounds = config['outbounds'];
  if (outbounds is! List || !ContractRegistry.I.isLoaded) return report;

  final keep = <dynamic>[];
  final added = <Map<String, dynamic>>[];
  final sources = <Successor, List<Map<String, dynamic>>>{};
  for (final o in outbounds) {
    final type = o is Map<String, dynamic> ? o['type'] : null;
    final s = type is String
        ? ContractRegistry.I.schemaFor(type)?.successor
        : null;
    if (s == null ||
        s.kind != 'endpoint' ||
        !coreKnownAtLeast(coreVersion, s.minCore)) {
      keep.add(o);
      continue;
    }
    final old = o as Map<String, dynamic>;
    final tag = '${old['tag'] ?? ''}';
    final res = promoteBody(s, old);
    final body = res.body;
    // Снятый узел на общий срок не влияет.
    final group = sources[s] ??= [];
    if (body == null) {
      dropped.add((
        tag: tag,
        warning: RegistryWarning(
          code: s.onUnsupported?.code ?? '',
          params: {'reason': 'sing-box core $coreVersion: ${res.reason}'},
          ownerTag: tag,
        ),
      ));
      continue;
    }
    group.add(old);
    added.add(body);
    moved.add(tag);
    for (final l in res.lost) {
      lost.add((
        tag: tag,
        warning: RegistryWarning(
          code: l.code,
          path: l.path,
          params: {'path': l.path},
          ownerTag: tag,
        ),
      ));
    }
  }
  if (sources.isEmpty) return report;

  final endpoints = config['endpoints'] as List<dynamic>? ?? const [];
  for (final e in sources.entries) {
    final rule = e.key.configRule;
    if (rule == null) continue;
    // Узел, вписанный сразу в новой форме, своего срока не имеет: срок,
    // выведенный из чужих узлов, усыпил бы и его.
    final native = [...outbounds, ...endpoints]
        .any((o) => o is Map && o['type'] == e.key.type);
    if (!native) _shareDuration(config, rule.path, rule.field, e.value);
  }
  config['outbounds'] = keep;
  if (added.isNotEmpty) config['endpoints'] = [...endpoints, ...added];
  return report;
}

/// Общий срок конфига по [path]. Настройка задана — действует она; выключена —
/// пишется наибольший срок [nodes]: раньше своего срока ни один не уснёт. У узла
/// срока нет или он нулевой — такой узел не гасят, и общего срока нет. Свой срок
/// узла, не равный общему, уступает: новая форма его не хранит.
void _shareDuration(
  Map<String, dynamic> config,
  String path,
  String field,
  List<Map<String, dynamic>> nodes,
) {
  int nanos(Object? v) =>
      v is String ? parseCoreDurationNanos(v.trim()) ?? 0 : 0;

  if (nodes.isEmpty || nanos(lookupPath(config, path).value) > 0) return;
  Object? common;
  for (final n in nodes) {
    final own = lookupPath(n, field).value;
    if (nanos(own) <= 0) return;
    if (nanos(own) > nanos(common)) common = own;
  }
  final keys = path.split('.');
  var m = config;
  for (final k in keys.take(keys.length - 1)) {
    final next = m[k];
    m = m[k] = <String, dynamic>{if (next is Map) ...next.cast()};
  }
  m[keys.last] = common;
}
