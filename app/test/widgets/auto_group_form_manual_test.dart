import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/node_link.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/services/contract/group_genus.dart';
import 'package:lxbox/widgets/auto_group_form.dart';

// §565 — группа ручного рода (selector): форма узла автовыбора показывает
// членов пула с отметкой выбранного, выбор члена меняет `default`.
// Проверяется поведение, не текст (AGENTS.md).
//
// Задача 782 W3 — экран создания узла автовыбора в папке убран (решение
// владельца 01.12.2026); форма живёт в карточке узла, тест — на форме.

const _a = NodeLink(folderId: 'f1', tag: 'A');
const _b = NodeLink(folderId: 'f1', tag: 'B');

Future<GlobalKey<AutoGroupFormState>> _open(
    WidgetTester tester, AutoSelectSpec initial) async {
  tester.view.physicalSize = const Size(900, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey<AutoGroupFormState>();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: ListView(
        children: [
          AutoGroupForm(
            key: key,
            value: initial,
            candidates: const [
              AutoPoolCandidate(key: _a, label: 'Alpha'),
              AutoPoolCandidate(key: _b, label: 'Beta'),
            ],
          ),
        ],
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return key;
}

void main() {
  testWidgets('выбор члена ручной группы меняет default', (tester) async {
    final form = await _open(
      tester,
      AutoSelectSpec(
        id: 'g',
        tag: 'Pick',
        label: 'Pick',
        genus: GroupGenus.manual,
        membership: const ExplicitMembers([_a, _b]),
        manualDefault: 'A',
      ),
    );

    final radioA = find.byKey(const ValueKey('auto-group-default-A'));
    final radioB = find.byKey(const ValueKey('auto-group-default-B'));
    expect(radioA, findsOneWidget);
    expect(radioB, findsOneWidget);
    expect(tester.widget<RadioListTile<String>>(radioA).value, 'A');

    await tester.tap(radioB);
    await tester.pumpAndSettle();

    final saved = form.currentState!.snapshot();
    expect(saved.isManual, isTrue);
    expect(saved.manualDefault, 'B');
    expect(saved.membership, const ExplicitMembers([_a, _b]));
  });

  testWidgets('группа автовыбора: списка выбора нет, род сохраняется',
      (tester) async {
    await _open(tester, AutoSelectSpec(id: 'g', tag: 'Auto', label: 'Auto'));
    expect(find.byKey(const ValueKey('auto-group-default-A')), findsNothing);
  });

  testWidgets('переключение в ручной режим даёт род selector',
      (tester) async {
    final form = await _open(
        tester, AutoSelectSpec(id: 'g', tag: 'Auto', label: 'Auto'));

    await tester.tap(find.byIcon(Icons.touch_app_outlined));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('auto-group-default-A')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('auto-group-default-B')));
    await tester.pumpAndSettle();

    final saved = form.currentState!.snapshot();
    expect(saved.genus, GroupGenus.manual);
    expect(saved.manualDefault, 'B');
  });
}
