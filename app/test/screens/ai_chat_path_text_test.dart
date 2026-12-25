// 802 — слова о связи: строки «Проверить» с путём, отказ в чате и кнопки.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_path_text.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_usage.dart';
import 'package:lxbox/services/ai_chat/chat_client.dart';
import 'package:lxbox/services/ai_chat/link_check.dart';
import 'package:lxbox/services/ai_chat/model_path.dart';
import 'package:lxbox/services/nudges/nudge_nav.dart';

const _exit = AiModelPath(AiPathKind.exit,
    direction: 'vpn-2', directionName: 'AI NL', exit: 'Netherlands');
const _direct = AiModelPath(AiPathKind.direct);

void main() {
  late AiServerProbe server;
  late AiModelProbe model;
  late Map<String, AiModelPath> paths;
  late List<String> opened;

  setUp(() {
    server = const AiServerProbe(
        ok: true, url: 'srv', took: Duration(milliseconds: 412));
    model = (
      reply: const AiChatReply(check: {'ok': true, 'tools': true}),
      took: const Duration(milliseconds: 1180),
      lostPath: null, askServer: false
    );
    paths = {'srv': _direct, 'google': _exit};
    opened = [];
    currentRouteScreen = (a) {
      opened.add(a.payload);
      return const Text('SCREEN');
    };
  });
  tearDown(() => currentRouteScreen = null);

  Future<List<String>> shown(WidgetTester tester, {bool promo = false}) async {
    final check = AiLinkCheck(
        probeServer: () async => server, findPath: (u, _) async => paths[u]!);
    addTearDown(check.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AiLinkCheckView(
                check: check,
                provider: 'Google',
                failure: (r) => r.reply.errorMessage))));
    await check.run(
        askModel: promo ? null : (_) async => model,
        names: ['m'],
        modelUrl: 'google');
    await tester.pumpAndSettle();
    return [
      for (final t in tester.widgetList<Text>(find.byType(Text))) t.data!,
    ];
  }

  test('путь под отказом: сервер, Направление, пул', () {
    String of({String exit = 'S', String dir = 'AI NL', int pool = 0}) =>
        aiPathWhole(AiModelPath(AiPathKind.exit,
            direction: 'vpn-1', directionName: dir, exit: exit, pool: pool));
    expect(of(pool: 10), 'via S · AI NL · pool of 10 servers');
    expect(of(), 'via S · AI NL');
    expect(of(exit: '', pool: 10), 'via AI NL · pool of 10 servers');
    expect(of(dir: ''), 'via S');
    expect(aiPathWhole(const AiModelPath(AiPathKind.outside)), 'past the VPN');
  });

  testWidgets('обе работают, пути разные', (tester) async {
    expect(await shown(tester), [
      'L×Box server: connected · 0.4\u00A0s · via Direct',
      'Google model: answers · 1.2\u00A0s · via Netherlands',
    ]);
  });

  testWidgets('нет сервера: модель не проверена', (tester) async {
    server = const AiServerProbe(ok: false, url: 'srv');
    paths['srv'] = const AiModelPath(AiPathKind.exit, exit: 'USA');
    expect(await shown(tester), [
      'L×Box server: no connection · via USA',
      'Google model: not checked, no connection to the L×Box server',
    ]);
  });

  testWidgets('только запасной адрес, VPN выключен; промокод — одна строка',
      (tester) async {
    server = const AiServerProbe(
        ok: true, url: 'srv', took: Duration(seconds: 1), backup: true);
    paths['srv'] = const AiModelPath(AiPathKind.vpnOff);
    expect(await shown(tester, promo: true), [
      'L×Box server: connected by the backup address · 1.0\u00A0s · without VPN',
    ]);
  });

  testWidgets('нет Google: путь, совет и кнопка', (tester) async {
    model = (
      reply: const AiChatReply(
          errorCode: 'own_model_failed', error: {'model_status': 0}),
      took: null,
      lostPath: Future.value(_direct), askServer: false
    );
    expect((await shown(tester)).skip(1), [
      'Google model: no connection · via Direct',
      'A routing rule sends it past the VPN: choose a Direction in it.',
      'Open rules',
    ]);
    await tester.tap(find.text('Open rules'));
    await tester.pumpAndSettle();
    expect([opened, find.text('SCREEN').evaluate().length],
        [['routing/rules'], 1]);
  });

  testWidgets('Google отказал; модель без действий; не дошло до модели',
      (tester) async {
    AiModelProbe refused(Map<String, dynamic> error) => (
          reply: AiChatReply(
              errorCode: 'x', errorMessage: 'Bad key', error: error),
          took: const Duration(milliseconds: 300),
          lostPath: null, askServer: false
        );
    model = refused({'model_status': 401});
    expect((await shown(tester)).skip(1),
        ['Google model: refused · 0.3\u00A0s · via Netherlands', 'Bad key']);
    model = refused({});
    expect((await shown(tester)).skip(1),
        ['Google model: could not be checked', 'Bad key']);
    model = (
      reply: const AiChatReply(
          check: {'ok': true, 'tools': false, 'model': 'gemini-x'}),
      took: const Duration(seconds: 2),
      lostPath: null, askServer: false
    );
    expect((await shown(tester)).skip(1), [
      'Google model: answers · 2.0\u00A0s · via Netherlands',
      'gemini-x\nIt cannot perform actions.',
    ]);
  });

  test('отказ в чате: слова и кнопка на каждый путь', () {
    String text(AiModelPath? p) => aiNoLinkText('Google', p);
    String? open(AiModelPath? p) => aiPathOpen(p)?.label;
    for (final (p, words, button) in <(AiModelPath?, String, String?)>[
      (null, 'No connection to Google.', null),
      (
        _exit,
        'No connection to Google through “Netherlands” (Direction AI NL). '
            'Choose another server.',
        'Open AI NL'
      ),
      (
        const AiModelPath(AiPathKind.exit, exit: 'Spain'),
        'No connection to Google through “Spain”. Choose another server.',
        null
      ),
      (
        const AiModelPath(AiPathKind.unknown),
        'No connection to Google through the VPN. Choose another server.',
        null
      ),
      (
        const AiModelPath(AiPathKind.vpnOff),
        'No connection to Google. Try turning on the VPN.',
        null
      ),
      (
        const AiModelPath(AiPathKind.blocked),
        'A routing rule blocks Google.',
        'Open rules'
      ),
    ]) {
      expect([text(p), open(p)], [words, button]);
    }
    expect(text(_direct), contains('directly, without the VPN'));
    expect(open(const AiModelPath(AiPathKind.outside)), 'Open VPN settings');
  });

  test('расход словами', () {
    String t(int r, int n) => aiUsedText((requests: r, tokens: n));
    expect(t(0, 0), '0 requests');
    expect(t(1, 521), '1 request · 521 tokens');
    expect(t(12, 9400), '12 requests · 9.4K tokens');
    expect(t(12, 338000), '12 requests · 338K tokens');
    expect(t(33, 1004000), '33 requests · 1M tokens');
    expect(t(1233, 12004000), '1,233 requests · 12M tokens');
  });
}
