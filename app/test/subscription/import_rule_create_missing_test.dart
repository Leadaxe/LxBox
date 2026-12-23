import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/import_rule.dart';
import 'package:lxbox/services/subscription/import_rules.dart';
import 'package:lxbox/widgets/import_rule_editor.dart';

/// `create_missing: false` — Set меняет поле, только если оно в узле есть.
void main() {
  ImportRule rule({bool create = true}) => ImportRule(
        conditions: const [
          ImportRuleCondition(
              path: 'type', op: ImportRuleOperator.equals, pattern: 'vless'),
        ],
        targetPath: 'tls.server_name',
        replacement: 'new.example',
        createMissing: create,
      );
  Map<String, dynamic> node({String? sni}) => {
        'type': 'vless',
        'tls': <String, dynamic>{'enabled': true, 'server_name': ?sni},
      };

  test('поле есть — меняется, поля нет — по галке', () {
    String? sni(Map<String, dynamic>? n) =>
        n == null ? null : readJsonPath(n, 'tls.server_name');
    expect(sni(applyRulesToJson(node(), [rule()]).patchedJson), 'new.example');
    expect(applyRulesToJson(node(), [rule(create: false)]).patchedJson, isNull);
    expect(
        sni(applyRulesToJson(node(sni: 'old'), [rule(create: false)])
            .patchedJson),
        'new.example');
  });

  test('запись: умолчание не пишется, false переживает круг', () {
    expect(rule().toJson().containsKey('create_missing'), isFalse);
    final off = rule(create: false);
    expect(off.toJson()['create_missing'], isFalse);
    expect(ImportRule.fromJson(off.toJson()), off);
    expect(off == rule(), isFalse);
  });

  testWidgets('редактор: галка включена, при Substitute её нет, снятая уходит '
      'в правило', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    ImportRule? saved;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => saved = await Navigator.of(context).push(
              MaterialPageRoute<ImportRule>(
                  builder: (_) => ImportRuleEditorScreen(
                        initial: rule(),
                        preview: (_) => (total: 0, hits: const []),
                        noSamplesText: '',
                      ))),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final box = find.widgetWithText(
        CheckboxListTile, 'Create the field if the node has none');
    expect(tester.widget<CheckboxListTile>(box).value, isTrue);
    await tester.tap(find.text('Substitute part'));
    await tester.pumpAndSettle();
    expect(box, findsNothing);
    await tester.tap(find.text('Set whole value'));
    await tester.pumpAndSettle();
    await tester.tap(box);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved, rule(create: false));
  });
}
