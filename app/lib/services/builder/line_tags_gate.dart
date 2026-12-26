/// Контракт 1.1.271 — последний шаг сборки: строки тегов (`i1`–`i5` AmneziaWG),
/// которые ядро не прочтёт, в конфиг не идут. Узел остаётся: сервер этих пакетов
/// не читает, связь без них есть. Запись узла не меняется.
library;

import '../../models/node_warning.dart' show NodeWarning, RegistryWarning;
import '../../models/server_list.dart';
import '../contract/registry.dart';
import '../parser/body_decoder.dart';
import '../parser/parse_all.dart';

/// Снятая строка: узел, путь поля, негодный тег и код отчёта.
typedef RemovedLine = ({String node, String path, String tag, String code});

/// Снимает такие строки с узлов [config] под ядро [coreVersion]. Узел с правкой
/// заменяется копией.
List<RemovedLine> removeUnreadableLines(
  Map<String, dynamic> config, {
  required String coreVersion,
}) {
  final out = <RemovedLine>[];
  if (!ContractRegistry.I.isLoaded) return out;
  for (final section in const ['endpoints', 'outbounds']) {
    final entries = config[section];
    if (entries is! List) continue;
    List<dynamic>? next;
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      if (e is! Map<String, dynamic>) continue;
      final type = e['type'];
      final fields =
          type is String ? ContractRegistry.I.schemaFor(type)?.fields : null;
      if (fields == null) continue;
      Map<String, dynamic>? lean;
      for (final key in e.keys.toList()) {
        final rule = fields[key]?.lineTags;
        final bad = rule?.badTag(e[key], coreVersion: coreVersion);
        if (rule == null || bad == null) continue;
        (lean ??= {...e}).remove(key);
        out.add((node: '${e['tag']}', path: key, tag: bad, code: rule.removedCode));
      }
      if (lean != null) (next ??= [...entries])[i] = lean;
    }
    if (next != null) config[section] = next;
  }
  return out..sort((a, b) => a.path.compareTo(b.path));
}

const _tagsShown = 5;

/// Записи отчёта: одна на источник, строку и тег — подписка на сотню таких узлов
/// иначе дала бы сотню записей. [sourceOf] — `id` источника узла.
List<({String? sourceId, List<String> nodes, RegistryWarning warning})>
    removedLineCodes(
  List<RemovedLine> lines, {
  required String? Function(String node) sourceOf,
}) {
  final groups = <(String?, String, String, String), List<String>>{};
  for (final l in lines) {
    (groups[(sourceOf(l.node), l.path, l.tag, l.code)] ??= []).add(l.node);
  }
  return [
    for (final MapEntry(key: (id, path, tag, code), value: nodes)
        in groups.entries)
      (
        sourceId: id,
        nodes: nodes,
        warning: RegistryWarning(code: code, path: path, params: {
          'path': path,
          'value': tag,
          'count': '${nodes.length}',
          'tags': [
            ...nodes.take(_tagsShown),
            if (nodes.length > _tagsShown) '…',
          ].join(', '),
        }),
      ),
  ];
}

const _kHeadersOverlap = 'awg_headers_overlap';

/// Включённые свои серверы и члены папок, которых нет из-за пересечения h1–h4:
/// `id` источника и код. Подписке причину называет её обновление.
List<(String, RegistryWarning)> overlappedHeaders(List<ServerList> lists) {
  final out = <(String, RegistryWarning)>[];
  void judge(String id, String raw) {
    if (!_awgHeaders.hasMatch(raw)) return;
    final dropped = <NodeWarning>[];
    try {
      parseAll(decode(raw), own: true, dropped: dropped);
    } catch (_) {
      return;
    }
    for (final w in dropped) {
      if (w is RegistryWarning && w.code == _kHeadersOverlap) out.add((id, w));
    }
  }

  for (final list in lists) {
    if (!list.enabled) continue;
    switch (list) {
      case final UserServer u when u.nodes.isEmpty:
        judge(u.id, u.rawBody);
      case final FolderServers f:
        for (final m in f.members) {
          if (m.enabled && m.node == null) judge(f.id, m.raw);
        }
      default:
    }
  }
  return out;
}

/// Дешёвый отсев: разбирать заново стоит только текст с заголовками AmneziaWG.
final _awgHeaders = RegExp('h[1-4]', caseSensitive: false);
