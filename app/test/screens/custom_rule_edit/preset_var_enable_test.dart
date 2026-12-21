import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/parser_config.dart';
import 'package:lxbox/screens/custom_rule_edit/tabs/preset_params_tab.dart';

/// `#enable` переменных пресета в форме: Resolve strategy пресета Traffic
/// Processing доступна, только пока включено «Resolve destination IP», —
/// по текущим значениям формы, до сохранения.
void main() {
  final shipped = jsonDecode(
      File('assets/wizard_template.json').readAsStringSync()) as Map;
  final tp = SelectableRule.fromJson((shipped['selectable_rules'] as List)
      .cast<Map<String, dynamic>>()
      .singleWhere((r) => r['preset_id'] == 'traffic-processing'));
  final strategy = tp.vars.singleWhere((v) => v.name == 'resolve_strategy');
  final resolveEnabled = WizardVar(
      name: 'resolve_enabled', type: 'bool', defaultValue: 'true');

  bool enabled(Map<String, String> globals) => presetVarEnabled(strategy,
      presetVars: tp.vars,
      varsValues: const {'resolve_strategy': 'ipv6_only'},
      globalVars: globals,
      refVarDefs: {'resolve_enabled': resolveEnabled});

  test('вариант «Not set (default)» с пустым значением жив', () {
    expect(strategy.options.first.value, '');
    expect(strategy.options.first.title, 'Not set (default)');
    expect(strategy.defaultValue, '');
  });

  test('Resolve strategy следует за Resolve destination IP', () {
    expect(enabled(const {}), isTrue, reason: 'умолчание ссылки — true');
    expect(enabled(const {'resolve_enabled': 'true'}), isTrue);
    expect(enabled(const {'resolve_enabled': 'false'}), isFalse);
  });

  test('подчинённое поле: #enable смотрит на переменную над ним', () {
    expect(presetVarEnableRefs(strategy), {'resolve_enabled'});
    final i = tp.vars.indexOf(strategy);
    expect(tp.vars[i - 1].ref, 'resolve_enabled');
  });
}
