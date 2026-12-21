// 654 — форма входа openconnect: подсказка о сохранённом пароле и Enter.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/models/home_state.dart';
import 'package:lxbox/screens/home/openconnect_auth_ui.dart';
import 'package:lxbox/services/openconnect_auth.dart';
import 'package:lxbox/vpn/cc_openconnect.dart';

/// Диалогу нужны от контроллера только state и подписка.
class _Home extends ChangeNotifier implements HomeController {
  _Home(this.state);

  @override
  final HomeState state;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester, {
  String? nodePassword,
  String fieldPassword = '',
}) async {
  final home = _Home(
    HomeState(
      configRaw: jsonEncode({
        'endpoints': [
          {
            'type': 'openconnect',
            'tag': 'oc',
            'username': 'user',
            'password': ?nodePassword,
          },
        ],
      }),
      openConnect: CcOpenConnectSnapshot(
        endpoints: {
          'oc': CcOpenConnectStatus(
            tag: 'oc',
            state: CcOpenConnectState.authPending,
            challenge: CcOpenConnectChallenge(
              id: '1',
              form: [
                const CcOpenConnectField(
                  name: 'username',
                  label: 'Username',
                  kind: 'text',
                ),
                CcOpenConnectField(
                  name: 'password',
                  label: 'Password',
                  kind: 'password',
                  value: fieldPassword,
                ),
              ],
            ),
          ),
        },
      ),
    ),
  );
  addTearDown(home.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: OpenConnectChallengeDialog(
        controller: home,
        tracker: OpenConnectWrongCodeTracker(),
        tag: 'oc',
        challengeId: '1',
      ),
    ),
  );
  await tester.pump();
}

void main() {
  final note = find.textContaining('the password saved in the server settings');

  testWidgets('no password in the node → no note about a saved one', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.text('Password'), findsOneWidget);
    expect(note, findsNothing);
  });

  testWidgets('saved password rejected → the note', (tester) async {
    await _pump(tester, nodePassword: 'secret');
    expect(note, findsOneWidget);
  });

  testWidgets('saved password filled in by the core → no note', (tester) async {
    await _pump(tester, nodePassword: 'secret', fieldPassword: 'secret');
    expect(note, findsNothing);
  });

  testWidgets('Enter in Username goes to Password, the form stays', (
    tester,
  ) async {
    await _pump(tester);
    EditableText field(int i) =>
        tester.widgetList<EditableText>(find.byType(EditableText)).elementAt(i);
    await tester.showKeyboard(find.byType(EditableText).first);
    expect(field(0).focusNode.hasFocus, isTrue);
    expect(field(0).textInputAction, TextInputAction.next);
    expect(field(1).textInputAction, TextInputAction.done);
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(field(1).focusNode.hasFocus, isTrue);
    expect(find.text('Submit'), findsOneWidget);
  });
}
