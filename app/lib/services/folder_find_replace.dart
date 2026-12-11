/// Задача 804 — Find & replace папки: одно условие, одно действие
/// (Enable / Disable / Replace), предпросмотр, Apply.
///
/// Чистый слой: форма → одно правило движка импорта (`import_rules.dart`),
/// план по членам папки → что изменится, новый текст члена в его СОБСТВЕННОМ
/// виде. Пишет контроллер (`applyFolderEdit`), тем же путём, что ручная
/// правка: ссылки идут за переименованием, вердикт ядра снимается.
///
/// Где работают условие и замена:
/// - источник — sing-box объект → сам объект (он и уходит в ядро дословно,
///   `verbatim_body.dart`), незнакомые ключи остаются;
/// - ссылка и `.conf` → тело модели (вкладка JSON редактора); обратно
///   пишется ссылка / `.conf` из правленого тела, и написанное читается
///   заново: не дало ровно правленое тело — член остаётся как был.
/// Вид источника никогда не меняется (в JSON не переводится).
library;

import 'dart:convert';
import 'dart:io' show InternetAddress;

import 'package:collection/collection.dart';

import '../models/import_rule.dart';
import '../models/node_spec.dart';
import '../models/server_list.dart';
import '../models/source_dialect.dart';
import '../models/template_vars.dart';
import 'l10n/locale_controller.dart';
import 'parser/body_decoder.dart';
import 'parser/json_comments.dart';
import 'parser/parse_all.dart';
import 'subscription/import_rules.dart';
import 'wireguard/wg_ini_export.dart';

enum FolderEditAction { enable, disable, replace }

/// Форма вкладки. Пустые поля значат: [field] — весь сервер; [value] — все
/// серверы папки ([negate] тогда не действует); [targetField] — весь
/// сервер (тогда нужен [find]); [find] — значение поля целиком.
final class FolderEditQuery {
  const FolderEditQuery({
    this.field = '',
    this.op = ImportRuleOperator.contains,
    this.value = '',
    this.negate = false,
    this.action = FolderEditAction.enable,
    this.targetField = '',
    this.find = '',
    this.replaceWith = '',
  });

  final String field;
  final ImportRuleOperator op;
  final String value;
  final bool negate;
  final FolderEditAction action;
  final String targetField;
  final String find;
  final String replaceWith;

  /// Шаблон `matches` в форме неверный: условие не вычисляется.
  bool get badPattern {
    if (op != ImportRuleOperator.matches || value.isEmpty) return false;
    try {
      RegExp(value);
      return false;
    } catch (_) {
      return true;
    }
  }

  /// Replace без цели: ни поля, ни текста для поиска.
  bool get replaceIncomplete =>
      action == FolderEditAction.replace &&
      targetField.trim().isEmpty &&
      find.isEmpty;

  ImportRuleCondition get _condition => value.isEmpty
      // Пустое значение — «все серверы»: условие по всему телу, которое
      // истинно всегда. Паттерн условия в замену не попадает: у Replace
      // искомое всегда явное ([ImportRule.substitutePattern]) или его нет.
      ? const ImportRuleCondition(
          op: ImportRuleOperator.matches, pattern: r'[\s\S]*')
      : ImportRuleCondition(
          path: field.trim(), op: op, pattern: value, negate: negate);

  /// Правило «подходит ли сервер» (действие Disable — признак совпадения).
  ImportRule get matchRule =>
      ImportRule(conditions: [_condition], action: ImportRuleAction.disable);

  /// Правило замены. `null` — у действия замены нет.
  ImportRule? get replaceRule {
    if (action != FolderEditAction.replace || replaceIncomplete) return null;
    final target = targetField.trim();
    return ImportRule(
      conditions: [_condition],
      action: ImportRuleAction.replace,
      targetPath: target,
      replacement: replaceWith,
      replaceMode: find.isEmpty
          ? ImportRuleReplaceMode.set
          : ImportRuleReplaceMode.substitute,
      substitutePattern: find,
    );
  }
}

enum FolderEditStatus {
  /// Изменится.
  change,

  /// Подходит, но менять нечего (уже включён / выключен / то же значение).
  already,

  /// Подходит, но останется как был: [FolderEditItem.reason].
  stays,
}

final class FolderEditItem {
  const FolderEditItem({
    required this.memberIndex,
    required this.tag,
    required this.status,
    this.lines = const [],
    this.reason = '',
    this.enabledAfter,
    this.newRaw,
    this.newName,
  });

  final int memberIndex;
  final String tag;
  final FolderEditStatus status;

  /// Что меняется: `путь: было → стало` (Replace).
  final List<String> lines;

  /// Причина для [FolderEditStatus.stays] и подпись для `already`.
  final String reason;

  /// Enable / Disable: новое состояние переключателя.
  final bool? enabledAfter;

  /// Replace: новый текст члена в его виде.
  final String? newRaw;

  /// Replace: имя члена после правки (поле записи `tag`).
  final String? newName;
}

final class FolderEditPlan {
  const FolderEditPlan({
    this.items = const [],
    this.total = 0,
  });

  /// Подошедшие серверы в порядке папки.
  final List<FolderEditItem> items;

  /// Серверов в папке (группы и нечитаемые члены не считаются).
  final int total;

  int get matched => items.length;
  int get changes =>
      items.where((i) => i.status == FolderEditStatus.change).length;
  int get stays => items.where((i) => i.status == FolderEditStatus.stays).length;
}

/// Член — сервер: читается и не группа автовыбора.
bool _isServer(FolderMember m) => m.node != null && m.node is! AutoSelectSpec;

Map<String, dynamic> _canonical(NodeSpec node) =>
    jsonDecode(jsonEncode(node.emitRaw(TemplateVars.empty).map))
        as Map<String, dynamic>;

/// Голый sing-box объект источника (не документ). `null` — не такой.
Map<String, dynamic>? _bareSingbox(FolderMember m) {
  if (m.dialect != SourceDialect.singbox) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonSourceText(m.raw.trim()));
  } catch (_) {
    return null;
  }
  if (decoded is! Map<String, dynamic>) return null;
  if (decoded['type'] is! String) return null;
  if (decoded.containsKey('outbounds') || decoded.containsKey('endpoints')) {
    return null;
  }
  return decoded;
}

const _eq = DeepCollectionEquality();

/// Имя хоста: метки из букв, цифр, `-` и `_`, через точку, без пустых меток
/// и без точки в конце.
final _hostRe = RegExp(
    r'^[A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?'
    r'(\.[A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?)*$');

bool _validHost(String v) =>
    v.isNotEmpty && (InternetAddress.tryParse(v) != null || _hostRe.hasMatch(v));

bool _validPort(Object? v) {
  final p = v is int ? v : int.tryParse('$v');
  return p != null && p >= 1 && p <= 65535;
}

/// Адрес и порт сервера (`server` / `server_port`, у WireGuard
/// `peers.N.address` / `peers.N.port`), ИЗМЕНЁННЫЕ правкой и ставшие
/// негодными, → причина; иначе `null`. Прежние значения не судятся.
String? _brokenEndpoint(
    Map<String, dynamic> before, Map<String, dynamic> after) {
  final pairs = <(Object?, Object?, bool)>[
    (before['server'], after['server'], true),
    (before['server_port'], after['server_port'], false),
  ];
  final pb = before['peers'], pa = after['peers'];
  if (pa is List) {
    for (var k = 0; k < pa.length; k++) {
      final a = pa[k], b = (pb is List && k < pb.length) ? pb[k] : null;
      if (a is! Map) continue;
      pairs.add(((b is Map) ? b['address'] : null, a['address'], true));
      pairs.add(((b is Map) ? b['port'] : null, a['port'], false));
    }
  }
  for (final (was, now, isHost) in pairs) {
    if (now == null || '$was' == '$now') continue;
    if (isHost && !_validHost('$now'.trim())) {
      return getLocalText.s("The server address is not valid after the change");
    }
    if (!isHost && !_validPort(now)) {
      return getLocalText.s("The port is not valid after the change");
    }
  }
  return null;
}

/// Записать [value] типом по уже существующему пути [path].
void _setPath(Map<String, dynamic> map, String path, Object value) {
  final segs = path.split('.');
  Object? cur = map;
  for (var i = 0; i < segs.length - 1; i++) {
    final s = segs[i];
    if (cur is Map) {
      cur = cur[s];
    } else if (cur is List) {
      final k = int.tryParse(s);
      if (k == null || k < 0 || k >= cur.length) return;
      cur = cur[k];
    } else {
      return;
    }
  }
  final last = segs.last;
  if (cur is Map) {
    cur[last] = value;
  } else if (cur is List) {
    final k = int.tryParse(last);
    if (k != null && k >= 0 && k < cur.length) cur[k] = value;
  }
}

Map<String, dynamic> _withoutTag(Map<String, dynamic> m) =>
    Map<String, dynamic>.from(m)..remove('tag');

/// План [query] по членам [folder].
FolderEditPlan planFolderEdit(FolderServers folder, FolderEditQuery query) {
  var total = 0;
  for (final m in folder.members) {
    if (_isServer(m)) total++;
  }
  if (query.badPattern) return FolderEditPlan(total: total);
  final items = <FolderEditItem>[];
  final matchRule = [query.matchRule];
  final replaceRule = query.replaceRule;
  if (query.action == FolderEditAction.replace && replaceRule == null) {
    return FolderEditPlan(total: total);
  }
  for (var i = 0; i < folder.members.length; i++) {
    final m = folder.members[i];
    if (!_isServer(m)) continue;
    final node = m.node!;
    final bare = _bareSingbox(m);
    final Map<String, dynamic> body;
    if (bare != null) {
      body = Map<String, dynamic>.from(bare)..['tag'] = node.tag;
    } else {
      body = _canonical(node);
    }
    final matched = applyRulesToJson(
                jsonDecode(jsonEncode(body)) as Map<String, dynamic>, matchRule)
            .disabled ==
        true;
    if (!matched) continue;

    if (query.action != FolderEditAction.replace) {
      final want = query.action == FolderEditAction.enable;
      items.add(m.enabled == want
          ? FolderEditItem(
              memberIndex: i,
              tag: node.tag,
              status: FolderEditStatus.already,
              reason: want
                  ? getLocalText.s("Already on")
                  : getLocalText.s("Already off"))
          : FolderEditItem(
              memberIndex: i,
              tag: node.tag,
              status: FolderEditStatus.change,
              enabledAfter: want));
      continue;
    }

    items.add(_planReplace(i, m, node, bare, body, replaceRule!));
  }
  return FolderEditPlan(items: items, total: total);
}

FolderEditItem _planReplace(int i, FolderMember m, NodeSpec node,
    Map<String, dynamic>? bare, Map<String, dynamic> body, ImportRule rule) {
  FolderEditItem stays(String reason, [List<String> lines = const []]) =>
      FolderEditItem(
          memberIndex: i,
          tag: node.tag,
          status: FolderEditStatus.stays,
          reason: reason,
          lines: lines);

  final work = jsonDecode(jsonEncode(body)) as Map<String, dynamic>;
  final absentBefore = rule.targetPath.isNotEmpty &&
      readJsonPath(work, rule.targetPath) == null;
  final outcome = applyRulesToJson(work, [rule]);
  final patched = outcome.patchedJson;
  // Новое поле: тип по прежнему значению взять неоткуда, а строка `"1400"`
  // в числовом поле ядро не примет. Число и true/false пишутся типом.
  if (patched != null && absentBefore) {
    final v = rule.replacement.trim();
    final typed = int.tryParse(v) ??
        (v == 'true' ? true : (v == 'false' ? false : null));
    if (typed != null) _setPath(patched, rule.targetPath, typed);
  }
  if (patched == null) {
    return FolderEditItem(
        memberIndex: i,
        tag: node.tag,
        status: FolderEditStatus.already,
        reason: getLocalText.s("No change"));
  }
  // Пустая замена законна (убрать кусок имени), но адрес и порт сервера
  // после неё обязаны остаться годными: `de.tribukvy.ltd` без
  // `tribukvy.ltd` — это `de.`, и разбор такой адрес пропускает молча.
  final broken = _brokenEndpoint(body, patched);
  if (broken != null) {
    return stays(broken, outcome.replacements);
  }
  final lines = outcome.replacements;
  // Пустое имя сервер не примет: прежде правка молча оставляла старое имя,
  // а предпросмотр обещал «tag: X →» и кнопка считала сервер изменённым.
  final emptied = patched['tag'];
  if (emptied is String && emptied.trim().isEmpty && node.tag.isNotEmpty) {
    return stays(getLocalText.s("A server name can't be empty"), lines);
  }
  final newTag = (patched['tag'] is String &&
          (patched['tag'] as String).trim().isNotEmpty)
      ? (patched['tag'] as String).trim()
      : node.tag;

  final String text;
  if (bare != null) {
    // Дословное тело: пишется оно само. `tag` в тексте — только если был.
    final out = Map<String, dynamic>.from(patched);
    if (bare.containsKey('tag')) {
      out['tag'] = newTag;
    } else {
      out.remove('tag');
    }
    text = const JsonEncoder.withIndent('  ').convert(out);
    final probe = m.copyWith(raw: text, nameHint: newTag);
    if (probe.node == null) {
      return stays(getLocalText.s("Not a valid server after the change"), lines);
    }
    return FolderEditItem(
        memberIndex: i,
        tag: node.tag,
        status: FolderEditStatus.change,
        lines: lines,
        newRaw: text,
        newName: newTag);
  }

  switch (m.dialect) {
    case SourceDialect.wgIni:
      final ini = wireguardIniOf(patched);
      if (ini == null || ini.lost.isNotEmpty) {
        return stays(getLocalText.s("Its .conf can't keep this change"), lines);
      }
      text = ini.text;
    case SourceDialect.uri:
      try {
        final nodes = parseAll(decode(jsonEncode(patched)), own: true);
        if (nodes.isEmpty) {
          return stays(
              getLocalText.s("Not a valid server after the change"), lines);
        }
        text = nodes.first.toUri();
      } catch (_) {
        return stays(getLocalText.s("Its link can't keep this change"), lines);
      }
    default:
      return stays(
          getLocalText.s("This source form can't be edited here"), lines);
  }

  final probe = m.copyWith(raw: text, nameHint: newTag);
  final readBack = probe.node;
  if (readBack == null) {
    return stays(getLocalText.s("Not a valid server after the change"), lines);
  }
  if (!_eq.equals(_withoutTag(_canonical(readBack)), _withoutTag(patched))) {
    return stays(
        m.dialect == SourceDialect.wgIni
            ? getLocalText.s("Its .conf can't keep this change")
            : getLocalText.s("Its link can't keep this change"),
        lines);
  }
  return FolderEditItem(
      memberIndex: i,
      tag: node.tag,
      status: FolderEditStatus.change,
      lines: lines,
      newRaw: text,
      newName: newTag);
}

/// Подсказки поля: пути листьев тел серверов папки, частые — первыми.
List<String> folderFieldPaths(FolderServers folder, {int limit = 60}) {
  final count = <String, int>{};
  void walk(Object? v, String prefix) {
    if (v is Map) {
      for (final e in v.entries) {
        walk(e.value, prefix.isEmpty ? '${e.key}' : '$prefix.${e.key}');
      }
    } else if (v is List) {
      for (var k = 0; k < v.length; k++) {
        final x = v[k];
        // Список значений (адреса, allowed_ips) — путь самого списка.
        if (x is Map || x is List) {
          walk(x, '$prefix.$k');
        } else {
          count[prefix] = (count[prefix] ?? 0) + 1;
          break;
        }
      }
    } else if (prefix.isNotEmpty && prefix != 'type') {
      count[prefix] = (count[prefix] ?? 0) + 1;
    }
  }

  for (final m in folder.members) {
    if (!_isServer(m)) continue;
    walk(_bareSingbox(m) ?? _canonical(m.node!), '');
  }
  final paths = count.keys.toList()
    ..sort((a, b) {
      final c = count[b]!.compareTo(count[a]!);
      return c != 0 ? c : a.compareTo(b);
    });
  return paths.take(limit).toList();
}
