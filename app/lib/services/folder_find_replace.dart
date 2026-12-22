/// Задача 804 — Find & replace папки: список правил «условия → действие»
/// (Enable / Disable / Replace, те же, что у вкладки Filters подписки),
/// предпросмотр, Apply. Правила разовые и нигде не хранятся.
///
/// Чистый слой: правила идут движком импорта (`import_rules.dart`) по телу
/// каждого сервера по порядку; план по членам папки → что изменится, новый
/// текст члена в его СОБСТВЕННОМ виде. Пишет контроллер (`applyFolderEdit`),
/// тем же путём, что ручная правка: ссылки идут за переименованием, вердикт
/// ядра снимается.
///
/// Где работают условия и замена:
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
import 'node_link_address.dart';
import 'parser/body_decoder.dart';
import 'parser/json_comments.dart';
import 'parser/parse_all.dart';
import 'server_names.dart';
import 'subscription/import_rules.dart';
import 'wireguard/wg_ini_export.dart';

/// Условие «каждый сервер»: по всему телу, истинно всегда.
const _everyServer =
    ImportRuleCondition(op: ImportRuleOperator.matches, pattern: r'[\s\S]*');

/// Правило вкладки → правило движка. Отличие папки от подписки одно: правило,
/// у которого ни в одном условии нет значения, действует на КАЖДЫЙ сервер.
/// `null` — правило не выполняется: выключено тумблером, не дописано, или
/// это частичная замена «на каждом сервере» без явного искомого (брать его
/// из условия неоткуда).
ImportRule? folderRule(ImportRule rule) {
  if (!rule.enabled) return null;
  if (rule.conditions.any((c) => c.pattern.isNotEmpty)) {
    return rule.isUsable ? rule : null;
  }
  if (rule.action == ImportRuleAction.replace) {
    final substitute = rule.replaceMode == ImportRuleReplaceMode.substitute;
    if (substitute && rule.substitutePattern.isEmpty) return null;
    if (!substitute && rule.targetPath.isEmpty) return null;
  }
  return rule.copyWith(
      conditions: const [_everyServer], matchMode: ImportRuleMatchMode.all);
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

  /// Что меняется в теле: `путь: было → стало` (Replace).
  final List<String> lines;

  /// Причина для [FolderEditStatus.stays] и подпись для `already`.
  final String reason;

  /// Enable / Disable: новое состояние переключателя (и вместе с Replace:
  /// явное правило сильнее автовключения после правки тела).
  final bool? enabledAfter;

  /// Replace: новый текст члена в его виде.
  final String? newRaw;

  /// Replace: имя члена после правки (поле записи `tag`).
  final String? newName;

  /// С итоговым именем [name]; строка `tag: … → …` показывает его же.
  FolderEditItem _named(String name) {
    final was = newName!;
    if (name == was) return this;
    final shown = [...lines];
    final at = shown.lastIndexWhere((l) => l.startsWith('tag: '));
    final line = at < 0 ? '' : shown[at].trimRight();
    if (line.endsWith(' → $was')) {
      shown[at] = '${line.substring(0, line.length - was.length)}$name';
    } else {
      shown.add('tag: $was → $name');
    }
    return FolderEditItem(
        memberIndex: memberIndex,
        tag: tag,
        status: status,
        lines: shown,
        reason: reason,
        enabledAfter: enabledAfter,
        newRaw: newRaw,
        newName: name);
  }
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
/// `peers.N.address` / `peers.N.port`, у OpenVPN с несколькими серверами
/// `servers.N.server` / `servers.N.server_port`), ИЗМЕНЁННЫЕ правкой и ставшие
/// негодными, → причина; иначе `null`. Прежние значения не судятся.
String? _brokenEndpoint(
    Map<String, dynamic> before, Map<String, dynamic> after) {
  final pairs = <(Object?, Object?, bool)>[
    (before['server'], after['server'], true),
    (before['server_port'], after['server_port'], false),
  ];
  for (final (list, host, port) in const [
    ('peers', 'address', 'port'),
    ('servers', 'server', 'server_port'),
  ]) {
    final pb = before[list], pa = after[list];
    if (pa is! List) continue;
    for (var k = 0; k < pa.length; k++) {
      final a = pa[k], b = (pb is List && k < pb.length) ? pb[k] : null;
      if (a is! Map) continue;
      pairs.add(((b is Map) ? b[host] : null, a[host], true));
      pairs.add(((b is Map) ? b[port] : null, a[port], false));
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

/// План [rules] по членам [folder]. Правила идут по порядку по телу каждого
/// сервера; следующее видит правку предыдущего, последнее сработавшее
/// Enable / Disable решает переключатель. Запись в вид источника, обратное
/// чтение и проверки адреса и порта — один раз, по итогу всех правил:
/// сервер меняется целиком или остаётся как был.
///
/// [names] — занятые имена без правленых узлов: каждый правленый получает
/// свободное имя (NODE_LINK §3), и план показывает именно его. Предпросмотр и
/// запись считают имена здесь, одним кодом.
FolderEditPlan planFolderEdit(FolderServers folder, List<ImportRule> rules,
    {ServerNamesWithout? names}) {
  var total = 0;
  for (final m in folder.members) {
    if (_isServer(m)) total++;
  }
  final run = [
    for (final r in rules)
      if (folderRule(r) case final ImportRule usable) usable,
  ];
  if (run.isEmpty) return FolderEditPlan(total: total);
  final items = <FolderEditItem>[];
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
    final work = jsonDecode(jsonEncode(body)) as Map<String, dynamic>;
    final outcome = applyRulesToJson(work, run);
    if (!outcome.changed) continue;
    final want = outcome.disabled == null ? null : !outcome.disabled!;
    final patched = outcome.patchedJson;

    if (patched == null) {
      items.add(m.enabled == want
          ? FolderEditItem(
              memberIndex: i,
              tag: node.tag,
              status: FolderEditStatus.already,
              reason: want!
                  ? getLocalText.s("Already on")
                  : getLocalText.s("Already off"))
          : FolderEditItem(
              memberIndex: i,
              tag: node.tag,
              status: FolderEditStatus.change,
              enabledAfter: want));
      continue;
    }

    _typeNewFields(body, patched, run);
    final item =
        _planReplace(i, m, node, bare, body, patched, outcome.replacements);
    items.add(item.status == FolderEditStatus.change && want != null
        ? FolderEditItem(
            memberIndex: i,
            tag: item.tag,
            status: item.status,
            lines: item.lines,
            enabledAfter: want,
            newRaw: item.newRaw,
            newName: item.newName)
        : item);
  }
  return FolderEditPlan(
      items: names == null ? items : _withFreeNames(folder, items, names),
      total: total);
}

/// Правленые по порядку папки занимают имена; не правленые держат своё.
List<FolderEditItem> _withFreeNames(FolderServers folder,
    List<FolderEditItem> items, ServerNamesWithout names) {
  final edited = Set<NodeSpec>.identity();
  final wanted = <String>{};
  for (final i in items) {
    if (i.newRaw == null) continue;
    edited.add(folder.members[i.memberIndex].node!);
    wanted.add(containerFinalForm(folder, i.newName!));
  }
  if (edited.isEmpty) return items;
  final taken = names(edited);
  return [
    for (final i in items)
      i.newRaw == null
          ? i
          : i._named(taken.claim(folder, i.newName!, avoid: wanted)),
  ];
}

/// Новое поле: тип по прежнему значению взять неоткуда, а строка `"1400"`
/// в числовом поле ядро не примет. Число и true/false пишутся типом.
void _typeNewFields(Map<String, dynamic> before, Map<String, dynamic> patched,
    List<ImportRule> rules) {
  for (final rule in rules) {
    if (rule.action != ImportRuleAction.replace || rule.targetPath.isEmpty) {
      continue;
    }
    if (readJsonPath(before, rule.targetPath) != null) continue;
    final now = readJsonPath(patched, rule.targetPath);
    if (now is! String) continue;
    final v = now.trim();
    final typed = int.tryParse(v) ??
        (v == 'true' ? true : (v == 'false' ? false : null));
    if (typed != null) _setPath(patched, rule.targetPath, typed);
  }
}

FolderEditItem _planReplace(
    int i,
    FolderMember m,
    NodeSpec node,
    Map<String, dynamic>? bare,
    Map<String, dynamic> body,
    Map<String, dynamic> patched,
    List<String> lines) {
  FolderEditItem stays(String reason, [List<String> lines = const []]) =>
      FolderEditItem(
          memberIndex: i,
          tag: node.tag,
          status: FolderEditStatus.stays,
          reason: reason,
          lines: lines);

  // Пустая замена законна (убрать кусок имени), но адрес и порт сервера
  // после неё обязаны остаться годными: `de.tribukvy.ltd` без
  // `tribukvy.ltd` — это `de.`, и разбор такой адрес пропускает молча.
  final broken = _brokenEndpoint(body, patched);
  if (broken != null) {
    return stays(broken, lines);
  }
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
    case SourceDialect.ovpn:
      // Имя профиля — поле записи: переименование текста не трогает. Правка
      // полей заменяет профиль телом узла, обратно в `.ovpn` узел не пишется.
      final sameBody =
          _eq.equals(_withoutTag(body), _withoutTag(patched));
      text = sameBody
          ? m.raw
          : const JsonEncoder.withIndent('  ')
              .convert({...patched, 'tag': newTag});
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
        switch (m.dialect) {
          SourceDialect.wgIni =>
            getLocalText.s("Its .conf can't keep this change"),
          SourceDialect.ovpn =>
            getLocalText.s("Not a valid server after the change"),
          _ => getLocalText.s("Its link can't keep this change"),
        },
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
List<String> folderFieldPaths(FolderServers folder, {int limit = 60}) =>
    jsonFieldPaths([
      for (final m in folder.members)
        if (_isServer(m)) _bareSingbox(m) ?? _canonical(m.node!),
    ], limit: limit);
