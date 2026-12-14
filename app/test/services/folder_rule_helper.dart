// Задача 804 — одно правило вкладки Find & replace папки из именованных
// полей: пустое значение — каждый сервер, пустой Find — значение целиком.
import 'package:lxbox/models/import_rule.dart';

List<ImportRule> oneRule({
  String field = '',
  ImportRuleOperator op = ImportRuleOperator.contains,
  String value = '',
  bool negate = false,
  ImportRuleAction action = ImportRuleAction.enable,
  String targetField = '',
  String find = '',
  String replaceWith = '',
}) =>
    [
      ImportRule(
        conditions: [
          ImportRuleCondition(
              path: field, op: op, pattern: value, negate: negate),
        ],
        action: action,
        targetPath: targetField,
        replacement: replaceWith,
        replaceMode: find.isEmpty
            ? ImportRuleReplaceMode.set
            : ImportRuleReplaceMode.substitute,
        substitutePattern: find,
      ),
    ];
