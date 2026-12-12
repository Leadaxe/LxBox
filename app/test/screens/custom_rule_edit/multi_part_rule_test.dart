import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/codec/rule_record.dart';
import 'package:lxbox/models/custom_rule.dart';
import 'package:lxbox/screens/custom_rule_edit/edit_controller.dart';

import '../../support/multi_part_rule.dart';

// Правило из нескольких частей (решение владельца 12.12.2026): редактор
// сохраняет массив одним JSON-правилом; пустой массив, не-объект и `refs`
// в части — ошибка под полем и Save закрыт; форма такое правило не
// показывает. Строка в списке — число частей и действия по порядку.

CustomRuleEditController _ctrl(CustomRule initial) => CustomRuleEditController(
      initial: initial,
      preset: null,
      existingNames: const {},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('редактор', () {
    test('массив объектов — ошибки нет, сохраняется одним JSON-правилом',
        () {
      final c = _ctrl(CustomRuleJson(id: 'tg', name: 'Telegram v6'));
      c.jsonCtrl.text = kOwnerTelegramV6;
      expect(c.jsonError, isNull);
      expect(c.saveBlockReason, isNull);
      final snap = c.snapshot();
      expect(snap, isA<CustomRuleJson>());
      expect(snap.id, 'tg');
      // Запись хранения — одна, части в `body`; круг даёт то же правило.
      final rec = ruleToRecord(snap);
      expect(rec['body'], jsonDecode(kOwnerTelegramV6));
      expect(ruleFromRecord(rec, unknownAsVerbatim: true).value, snap);
    });

    test('новое правило из JSON-вида формы: массив — JSON-правило, форма '
        'его не показывает', () {
      final c = _ctrl(CustomRuleTree.flat(id: 'n', name: 'New'));
      c.enterJsonMode();
      c.jsonCtrl.text = kOwnerTelegramV6;
      expect(c.jsonError, isNull);
      expect(c.snapshot(), isA<CustomRuleJson>());
      expect(c.applyJsonToForm(), isNotNull);
      expect(c.jsonMode, isTrue);
    });

    // Контракт 1.1.216 — части с `@outbound`: выбор Direction у правила.
    test('@outbound: выбор Direction обязателен, сохраняется в правило; '
        'Reject — не Направление', () {
      final c = _ctrl(CustomRuleJson(id: 'tg', name: 'Telegram'));
      c.jsonCtrl.text = kOwnerTelegramViaOut;
      expect(c.partsUseOut, isTrue);
      expect(c.jsonError, contains('@outbound'));
      expect(c.saveBlockReason, isNotNull);
      c.setOutbound(kOutboundReject);
      expect(c.jsonError, contains('@outbound'));
      c.setOutbound('vpn-2');
      expect(c.jsonError, isNull);
      final snap = c.snapshot() as CustomRuleJson;
      expect(snap.out, 'vpn-2');
      expect(ruleToRecord(snap)['vars'], {'outbound': 'vpn-2'});
      // Без `@outbound` выбора нет.
      c.jsonCtrl.text = kOwnerTelegramV6;
      expect(c.partsUseOut, isFalse);
      expect((c.snapshot() as CustomRuleJson).out, '');
    });

    test('@outbound в новом правиле: выбор формы переходит в правило', () {
      final c = _ctrl(CustomRuleTree.flat(id: 'n', name: 'New', outbound: 'vpn-1'));
      c.enterJsonMode();
      c.jsonCtrl.text = kOwnerTelegramViaOut;
      expect(c.jsonError, isNull);
      expect((c.snapshot() as CustomRuleJson).out, 'vpn-1');
    });

    test('@outbound: открыть правило с выбором — правок нет', () {
      final rule = CustomRuleJson(
          id: 'tg', name: 'Telegram', json: kOwnerTelegramViaOut, out: 'vpn-2');
      final c = _ctrl(rule);
      expect(c.outbound, 'vpn-2');
      expect(c.isDirty(), isFalse);
    });

    test('пустой массив, не-объект, refs в части — ошибка, Save закрыт', () {
      final c = _ctrl(CustomRuleJson(id: 'x', name: 'x'));
      for (final (text, want) in [
        ('[]', 'Enter at least one rule object.'),
        ('[{"action":"sniff"}, "x"]', 'Element 2 is not a JSON object.'),
        (
          '[{"action":"sniff"},{"refs":["https://x/a.srs"],"outbound":"o"}]',
          'Element 2: "refs" works only in a single-rule body.'
        ),
        (
          '[{"type":"logical","mode":"or","rules":[{"refs":["https://x/a.srs"]}],'
              '"outbound":"o"}]',
          'Element 1: "refs" works only in a single-rule body.'
        ),
      ]) {
        c.jsonCtrl.text = text;
        expect(c.jsonError, want, reason: text);
        expect(c.saveBlockReason, want, reason: text);
      }
    });
  });

  group('строка в списке', () {
    test('пример владельца: 7 частей, route-options ×6, route → warp-v6', () {
      final parts = jsonRuleParts(kOwnerTelegramV6)!;
      expect(parts, hasLength(7));
      expect(jsonRulePartsCaption(parts), 'route-options ×6, route → warp-v6');
      expect(
          CustomRuleJson(name: 'tg', json: kOwnerTelegramV6).summary(),
          allOf(contains('7'), contains('route-options ×6, route → warp-v6')));
    });

    test('одинаковые подряд свёрнуты, разные — нет; без action — route; '
        'reject и прочие — именем действия', () {
      expect(
          jsonRulePartsCaption([
            {'action': 'sniff'},
            {'action': 'reject'},
            {'action': 'reject'},
            {'domain': ['a'], 'outbound': 'x'},
            {'domain': ['b'], 'outbound': 'y'},
            {'domain': ['c'], 'outbound': 'y'},
            {'action': 'sniff'},
          ]),
          'sniff, reject ×2, route → x, route → y ×2, sniff');
    });

    test('правило из одного объекта — начало JSON, как раньше', () {
      const one = '{"protocol":"dns","action":"hijack-dns"}';
      expect(CustomRuleJson(name: 'o', json: one).summary(), one);
      expect(CustomRuleJson(name: 'o', json: '[$one]').summary(), '[$one]');
    });
  });
}
