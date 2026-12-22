/// 031F — значение настройки против закрытого списка шаблона.
///
/// Список объявляет шаблон (`options` без `options_open`) у глобальной
/// переменной, у переменной пресета и у переменной template-сервера DNS.
/// Чужое значение сборка отдаёт ядру как есть, поэтому входы Debug API его
/// отклоняют, а импорт снимка оставляет действующее ([refuseForeignValues]).
library;

import '../models/home_state.dart';
import '../models/parser_config.dart';
import 'settings_storage.dart';
import 'settings_storage_keys.dart';

/// `"a", "b"` — перечень допустимых для текста ошибки.
String listedValuesText(Iterable<String> values) =>
    values.map((v) => '"$v"').join(', ');

/// Значение годно: режим списка узлов (`''` — выбора не было).
bool isNodeSortMode(String mode) => nodeSortModes.contains(mode);

/// Режимы списка узлов, как их пишет приложение.
final List<String> nodeSortModes = [
  '',
  for (final m in NodeSortMode.values) m.name,
];

/// Объявление переменной [name] пресета [presetId]. Ссылка на глобальную
/// (§265) отдаёт объявление глобальной. `null` — шаблон такой не знает.
WizardVar? presetVarDecl(
    WizardTemplate template, String presetId, String name) {
  for (final p in template.selectableRules) {
    if (p.presetId == presetId) return _recordDecl(template, p.vars, name);
  }
  return null;
}

/// Имена, которые принимает пресет [presetId]: его переменные и `outbound` —
/// выход заменяется у любого пресета. `null` — шаблон такого пресета не знает.
Set<String>? presetVarNames(WizardTemplate template, String presetId) {
  for (final p in template.selectableRules) {
    if (p.presetId == presetId) {
      return {for (final v in p.vars) v.name, 'outbound'};
    }
  }
  return null;
}

/// То же у template-сервера DNS [tag].
WizardVar? dnsServerVarDecl(WizardTemplate template, String tag, String name) {
  for (final s in template.dnsOptionsModel.servers) {
    if (s.tag == tag) return _recordDecl(template, s.vars, name);
  }
  return null;
}

WizardVar? _recordDecl(
    WizardTemplate template, List<WizardVar> vars, String name) {
  for (final v in vars) {
    if (v.name == name) return v.isRef ? template.globalVar(v.ref) : v;
  }
  return null;
}

/// Годно ли значение переменной записи. Подрезка и «пустое — ключа нет» —
/// как при записи (Н3, `record_vars.dart`).
bool recordValueFits(WizardVar? decl, String value) {
  final v = value.trim();
  return decl == null || v.isEmpty || decl.acceptsValue(v);
}

/// Чужие значения снимка [doc] заменяются действующими из [current], а когда их
/// нет — снимаются, и работает умолчание. Правит [doc] на месте, возвращает
/// имена настроек, чьё значение не применено.
List<String> refuseForeignValues(
  Map<String, dynamic> doc,
  Map<String, dynamic> current,
  WizardTemplate template,
) {
  final refused = <String>[];

  _refuseIn(doc['vars'], current['vars'], (k, v) {
    final decl = template.globalVar(k);
    return decl == null || (_isScalar(v) && decl.acceptsValue('$v'));
  }, (k) => refused.add('vars.$k'));

  for (final r in _records(doc[kRulesKey], 'preset')) {
    final ref = r['ref'];
    if (ref is! String) continue;
    _dropUnset(r['vars']);
    _refuseIn(
      r['vars'],
      _records(current[kRulesKey], 'preset')
          .where((c) => c['ref'] == ref)
          .firstOrNull?['vars'],
      (k, v) =>
          _isScalar(v) &&
          recordValueFits(presetVarDecl(template, ref, k), '$v'),
      (k) => refused.add('rules.$ref.vars.$k'),
    );
  }

  Object? servers(Map<String, dynamic> d) {
    final dns = d[kDnsKey];
    return dns is Map ? dns[kDnsServersKey] : null;
  }

  for (final s in _records(servers(doc), 'template')) {
    final tag = s['tag'];
    if (tag is! String) continue;
    _dropUnset(s['vars']);
    _refuseIn(
      s['vars'],
      _records(servers(current), 'template')
          .where((c) => c['tag'] == tag)
          .firstOrNull?['vars'],
      (k, v) =>
          _isScalar(v) &&
          recordValueFits(dnsServerVarDecl(template, tag, k), '$v'),
      (k) => refused.add('dns.servers.$tag.vars.$k'),
    );
  }

  final sort = doc['node_sort_mode'];
  if (doc.containsKey('node_sort_mode') &&
      !(sort is String && isNodeSortMode(sort))) {
    refused.add('node_sort_mode');
    final have = current['node_sort_mode'];
    have == null ? doc.remove('node_sort_mode') : doc['node_sort_mode'] = have;
  }

  // Без годного `mode` чтение берёт умолчания всего блока, поэтому режим
  // ставится явно, а остальные поля остаются из файла.
  final vpn = doc['vpn_mode'];
  if (doc.containsKey('vpn_mode') && vpn is! Map) {
    refused.add('vpn_mode');
    final have = current['vpn_mode'];
    have is Map ? doc['vpn_mode'] = have : doc.remove('vpn_mode');
  }
  if (vpn is Map && vpn.containsKey('mode')) {
    bool fits(Object? m) => m is String && VpnModeConfig.isValidMode(m);
    if (!fits(vpn['mode'])) {
      refused.add('vpn_mode.mode');
      final have = current['vpn_mode'];
      final mode = have is Map ? have['mode'] : null;
      vpn['mode'] = fits(mode) ? mode : const VpnModeConfig.defaults().mode;
    }
  }
  return refused;
}

Iterable<Map> _records(Object? list, String kind) => list is List
    ? list.whereType<Map>().where((r) => r['kind'] == kind)
    : const [];

/// Н3 — пустое в записи значит «ключа нет»: иначе сборка прочла бы его у
/// пресета как «ничего», а не как умолчание.
void _dropUnset(Object? vars) {
  if (vars is! Map) return;
  vars.removeWhere((_, v) => v is String && v.trim().isEmpty);
}

/// Значение переменной — строка, число или флаг. `null`, объект и список
/// дошли бы до конфига текстом вида `null` или `{a: 1}`.
bool _isScalar(Object? v) => v is String || v is num || v is bool;

void _refuseIn(
  Object? vars,
  Object? current,
  bool Function(String key, Object? value) fits,
  void Function(String key) onRefused,
) {
  if (vars is! Map) return;
  for (final k in vars.keys.toList()) {
    if (fits(k.toString(), vars[k])) continue;
    onRefused(k.toString());
    if (current is Map && current[k] != null) {
      vars[k] = current[k];
    } else {
      vars.remove(k);
    }
  }
}
