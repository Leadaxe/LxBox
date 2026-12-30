// 802 — экраны AI-чата: код, разговор с карточками, настройки прав.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart' hide Router;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/tunnel_status.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_own_model_screen.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_screen.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_settings_screen.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_icons.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_text.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_transcript.dart';
import 'package:lxbox/screens/home/widgets/home_menu_button.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/chat_client.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';
import 'package:lxbox/services/ai_chat/chat_store.dart';
import 'package:lxbox/services/ai_chat/own_model.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/ai_chat/step_guard.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/debug/transport/router.dart';

import '../contract_paths.dart';
import '../services/assistant/assistant_fixtures.dart';
import 'sees.dart';

class _NoSnapshots extends AiStepSystem {
  @override
  Future<bool> has(String name) async => true;

  @override
  Future<void> take(String name) async {}
  @override
  Future<String?> restore(String name) async => null;
  @override
  Future<void> delete(String name) async {}
  @override
  Future<AiVpnMark> vpnMark() async =>
      (reloadsSent: 0, reloadsDone: 0, status: TunnelStatus.disconnected);
  @override
  Future<bool> applied({bool wait = true}) async => true;
  @override
  Future<bool> vpnSettled(AiVpnMark mark, {bool starting = false}) async =>
      false;
  @override
  Future<T> watched<T>(
          Future<T> Function() body, void Function() onEdit) =>
      body();
  @override
  Future<String> fingerprint() async => '';
}

WidgetTester? tester0;

void main() {
  /// Стрелка стоит сразу за последним словом текста, на его строке.
  void arrowAfter(WidgetTester tester, Finder text) {
    final box = tester.renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)).first);
    final end = box.text.toPlainText().indexOf('\u2060');
    final word = box
        .getBoxesForSelection(
            TextSelection(baseOffset: end - 3, extentOffset: end))
        .last
        .toRect()
        .shift(box.localToGlobal(Offset.zero));
    final arrow = tester.getRect(find.descendant(
        of: text,
        matching: find.byWidgetPredicate((w) =>
            w is Icon &&
            (w.icon == Icons.expand_more || w.icon == Icons.expand_less))));
    expect(arrow.left - word.right, inInclusiveRange(0, 6));
    expect((arrow.center.dy - word.center.dy).abs(), lessThan(5));
  }

  setUp(() {
    final g = kAiProviders.first;
    aiProviders = [
      AiProvider(
          id: g.id,
          name: g.name,
          baseUrl: g.baseUrl,
          groups: const {
            AiLevel.high: ['big'],
            AiLevel.medium: ['mid'],
            AiLevel.low: ['lite-1', 'lite-2'],
          },
          keyPage: g.keyPage,
          limitsPage: g.limitsPage,
          keySteps: g.keySteps),
    ];
  });
  tearDown(() => aiProviders = kAiProviders);

  late List<Map<String, Object?>> replies;
  late AiChatController chat;
  late Directory dir;
  var subs = <String, Object?>{};

  /// Что сервис отвечает на запрос списка моделей.
  AiModelList none(AiOwnModel own) =>
      (models: const [], url: own.provider.baseUrl, refused: false);
  late AiModelList Function(AiOwnModel own) listed = none;
  final keyField = find.widgetWithText(TextField, 'API key');

  setUpAll(loadTestRegistry);

  Future<void> start(WidgetTester tester,
      {AiPermissions? permissions, AiOwnModel? own, String? code}) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await setUpTempStorage();
      dir = await Directory.systemTemp.createTemp('ai_chat_ui_');
      final store = AiChatStore(dir);
      if (permissions != null) {
        await store.write(AiChatDeviceState(
            token: 't' * 43, active: true, permissions: permissions,
            own: own, code: code, ownOnly: own != null && code == null));
      }
      replies = [];
      DebugRegistry.I.home = HomeController();
      DebugRegistry.I.sub = SubscriptionController();
      chat = AiChatController(
        client: AiChatClient(
          client: () => MockClient((req) async => req.url.path == '/health'
              ? http.Response('{"ok":true}', 200)
              : req.method == 'GET'
              ? http.Response('', 404)
              : http.Response.bytes(
                  utf8.encode(jsonEncode({'v': 1, ...replies.removeAt(0)})),
                  200)),
        ),
        store: () async => store,
        system: _NoSnapshots(),
        turnStatisticsOn: () async {},
        runner: (labels, collect) => AiBatchRunner(
          labels: labels,
          collectSecrets: collect,
          router: Router()
            ..mount('/state', (_, _) async => const JsonResponse({}))
            ..mount('/subs', (_, _) async => JsonResponse(subs))
            ..mount('/rules', (_, _) async => const JsonResponse({}))
            ..mount('/directions', (_, _) async => const JsonResponse({}))
            ..mount('/workspaces', (_, _) async => const JsonResponse({}))
            ..mount('/action', (_, _) async => const JsonResponse({})),
        ),
      );
      chat.listModels = (own) async => listed(own);
      await chat.open();
    });
    addTearDown(() {
      chat.dispose();
      DebugRegistry.I.home?.dispose();
      DebugRegistry.I.sub?.dispose();
      DebugRegistry.I.home = null;
      DebugRegistry.I.sub = null;
      dir.deleteSync(recursive: true);
    });
    await tester.pumpWidget(MaterialApp(
        home: AiChatScreen(chat: chat, buildScreen: (_) => const Text('SCREEN'))));
    await tester.pump();
  }

  Future<void> act(WidgetTester tester, Future<void> Function() f) async {
    await tester.runAsync(() async {
      await f();
      for (var i = 0; i < 4000 && chat.busy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  /// Дать дойти записи на диск: пока крутится индикатор, pumpAndSettle не
  /// кончается, а сколько идёт запись, зависит от машины.
  Future<void> quiet(WidgetTester tester) async {
    for (var i = 0; i < 1000; i++) {
      var saved = false;
      chat.saved.whenComplete(() => saved = true);
      await act(tester,
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100)); // анимация
      if (i >= 5 && saved && find.byWidgetPredicate((w) => w is ProgressIndicator)
          .evaluate().isEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();
  }

  /// Дождаться на диске того, что подходит под [ok]. Каждый шаг записи ждёт
  /// кадра теста, а сколько он идёт, зависит от машины.
  Future<AiChatDeviceState> onDisk(
      WidgetTester tester, bool Function(AiChatDeviceState s) ok) async {
    var got = const AiChatDeviceState();
    for (var i = 0; i < 2000; i++) {
      await act(tester, () async {
        got = await AiChatStore(dir).read();
        await Future<void>.delayed(const Duration(milliseconds: 5));
      });
      if (ok(got)) break;
    }
    return got;
  }

  testWidgets('узкий экран и крупный шрифт: карточка входа и права без обрезки',
      (tester) async {
    await start(tester, permissions: const AiPermissions());
    tester.view.physicalSize = const Size(880, 1800);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    replies = [
      {
        'items': [
          {
            'type': 'run',
            'id': 'b1',
            'calls': [
              {
                'label': 'Add the server Home',
                'method': 'POST',
                'api': '/subs',
                'body': {
                  'input': '{"type":"tailscale","tag":"Home",'
                      '"ssh_server":{"enabled":true}}',
                },
              },
            ],
          },
        ],
        'done': false,
      },
    ];
    await act(tester, () => chat.send('add my server'));
    await quiet(tester);
    await sees(tester,
        find.text('adds remote access to this phone or a program to run'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(MaterialApp(home: AiChatSettingsScreen(chat: chat)));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Bypass permissions'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('код: ошибка под полем, успех — приветствие и 0 %',
      (tester) async {
    await start(tester);
    await tester.tap(find.text('Enter promo code'));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Promo code'), findsWidgets);
    await tester.enterText(find.byType(TextField), 'LX7K-90QP-MMA2');
    await tester.pump();
    replies = [
      {'error': {'code': 'code_invalid', 'message': ''}},
    ];
    await act(tester, () async => tester.tap(find.text('Activate')));
    await act(tester,
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await sees(tester, find.text('This code does not exist. Check the letters and numbers.'),
        findsOneWidget);
    replies = [
      {'ok': true, 'limit': {'used_percent': 0}},
      {'items': [{'type': 'text', 'text': 'Hello **you**'}], 'done': true},
    ];
    await act(tester, () async => tester.tap(find.text('Activate')));
    await quiet(tester);
    await sees(tester, find.textContaining('Hello you', findRichText: true), findsWidgets);
    await sees(tester, find.text('Limit used: 0%'), findsOneWidget);
  });

  testWidgets('«Подключить» само проверяет модели; все подошли — сразу',
      (tester) async {
    await start(tester);
    await tester.tap(find.text('Connect your own model'));
    await tester.pumpAndSettle();
    await tester.enterText(keyField, 'AIza-12345678');
    await tester.pump(const Duration(seconds: 2));
    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await act(tester, () => tester.tap(find.text(text)));
      await quiet(tester);
    }

    final names = aiProviders.first.levels
        .expand(aiProviders.first.modelsOf)
        .toSet();
    List<Map<String, Object?>> checks({int bad = -1}) => [
          for (var i = 0; i < names.length; i++) ...[
            {'ok': true},
            i == bad
                ? {
                    'error': {
                      'code': 'own_model_failed',
                      'message': 'Failed',
                      'model_status': 400,
                      'detail': 'unexpected model name format',
                    },
                  }
                : {'check': {'ok': true, 'tools': true}},
          ],
        ];
    replies = checks(bad: names.length - 1);
    await tap('Connect');
    await sees(tester, find.textContaining('big — unexpected model name format'),
        findsOneWidget);
    expect(chat.ownModel, isNull);
    // Поправили — спрашивают заново.
    await tester.ensureVisible(keyField);
    await tester.enterText(keyField, 'AIza-123456789');
    await tester.pump(const Duration(seconds: 2));
    await sees(tester, find.text('Did not pass the check:'), findsNothing);
    replies = [
      ...checks(),
      {'ok': true},
      {'items': [{'type': 'text', 'text': 'Hello'}], 'done': true},
    ];
    await tap('Connect');
    expect([chat.active, chat.ownModel?.key], [true, 'AIza-123456789']);
  });

  testWidgets('своя модель: подключение, список моделей, отказ, промокод',
      (tester) async {
    await start(tester);
    Future<void> settle() => quiet(tester);

    FilledButton connect() =>
        tester.widget(find.widgetWithText(FilledButton, 'Connect'));
    await tester.tap(find.text('Connect your own model'));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Get a key'), findsOneWidget);
    await sees(tester, find.text('Low 2 · Medium 1 · High 1'), findsOneWidget);
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(connect().onPressed, isNull);
    await sees(tester, find.text('Enter the key to connect the model.'), findsOneWidget);
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, 1500));
    await tester.pumpAndSettle();
    await tester.enterText(keyField, ' AIza-1234\n5678 ');
    await tester.pump(const Duration(seconds: 2));
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -900));
    await tester.pumpAndSettle();
    replies = [
      for (final can in [false, true])
        for (var i = 0; i < 4; i++) ...[
          {'ok': true},
          {'check': {'ok': true, 'tools': can && i != 1}},
        ],
      {'ok': true},
      {'items': [{'type': 'text', 'text': 'Hello'}], 'done': true},
    ];
    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await act(tester, () => tester.tap(find.text(text)));
      await settle();
    }

    await sees(tester, find.text('Delete the key'), findsNothing);
    await tap('Check connection');
    await sees(tester, find.textContaining('L×Box server: connected · '), findsOneWidget);
    await sees(tester, find.textContaining('cannot perform actions'), findsOneWidget);
    await sees(tester, find.text('Cannot call functions'), findsWidgets);
    await tap('Check connection');
    await sees(tester, find.textContaining('cannot perform actions'), findsNothing);
    await sees(tester, find.textContaining('Google model: answers'), findsOneWidget);
    await sees(tester, find.text('Fits'), findsWidgets);
    // Одна модель проверку не прошла: она названа, решает человек.
    await tap('Connect');
    expect([chat.active, chat.ownModel], [false, null]);
    await sees(tester, find.text('Did not pass the check:'), findsOneWidget);
    await sees(tester, find.textContaining('lite-2 — Cannot call functions'), findsOneWidget);
    await sees(tester, find.text('Connect'), findsNothing);
    await tap('Connect anyway');
    expect([chat.active, chat.hasPromo, chat.ownModel!.key],
        [true, false, 'AIza-12345678']);

    // Фигура с буквой, по нажатию — список; строки лимита нет.
    expect(chat.ownModel!.level, AiLevel.low);
    await sees(tester, find.byType(AiOwnLevelIcon), findsOneWidget);
    await sees(tester, find.textContaining('Limit used'), findsNothing);
    await tester.tap(find.byType(AiOwnLevelIcon));
    await tester.pumpAndSettle();
    await tap('Medium');
    expect(chat.ownModel!.level, AiLevel.medium);

    replies = [
      {
        'error': {
          'code': 'own_model_limit',
          'message': 'Limit',
          'detail': 'Quota',
          'retry_after_s': 53,
        },
      },
    ];
    await act(tester, () => chat.send('hi'));
    await sees(tester, find.text('Limit\nQuota'), findsOneWidget);
    await sees(tester, find.textContaining('You can try again in 5'), findsOneWidget);
    await sees(tester, find.text('Your limits at Google'), findsOneWidget);
    await sees(tester, find.text('Use the promo code'), findsNothing);
    await sees(tester, find.text('Choose another model'), findsNothing);
    replies = [
      {'error': {'code': 'own_model_key', 'message': 'Key'}},
    ];
    await tap('Try again');
    await sees(tester, find.text('Key'), findsOneWidget);
    // Промокод: обычный режим и тот же вопрос.
    await tap('Enter promo code');
    await sees(tester, find.text('Share anonymous usage statistics'), findsNothing);
    await tester.enterText(find.byType(TextField), 'AB2C-3D4E-5FGH');
    await tester.pump();
    replies = [
      {'ok': true},
      {
        'items': [{'type': 'text', 'text': 'Regular'}],
        'done': true,
      },
    ];
    await tap('Activate');
    await sees(tester, find.textContaining('Regular', findRichText: true), findsWidgets);
    expect([chat.ownOn, chat.hasPromo], [false, true]);

    // В настройках оба способа, выбор — переключателем.
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Google, Medium'), findsOneWidget);
    await tap('Own model');
    expect(chat.ownOn, isTrue);
    await tap('Promo code');
    expect(chat.ownOn, isFalse);
  });

  testWidgets('своя модель: введённое сохраняется само, до Connect — черновиком',
      (tester) async {
    await start(tester,
        permissions: const AiPermissions(),
        own: AiOwnModel(
            provider: aiProviders.first,
            key: 'AIza-12345678',
            level: AiLevel.low));
    Future<void> settle() async {
      await quiet(tester);
    }

    final screen = find.text('Get a key');
    Future<void> open() async {
      await tester.longPress(find.byType(AiOwnLevelIcon));
      await tester.pumpAndSettle();
      expect(screen, findsOneWidget);
    }

    Future<void> expectSaved(List<String> want) async {
      List<String> own(AiChatDeviceState s) => [s.own!.level.name, s.own!.key];
      expect(own(await onDisk(tester, (s) => own(s).join() == want.join())),
          want);
    }

    // Короткое нажатие — список, долгое — экран; TalkBack называет оба.
    final g = tester
        .getSemantics(find.ancestor(
            of: find.byType(AiOwnLevelIcon),
            matching: find.byType(MergeSemantics)).first)
        .getSemanticsData();
    expect(g.tooltip, 'Intelligence: Low, Own model');
    expect([for (final a in [SemanticsAction.tap, SemanticsAction.longPress]) g.hasAction(a)],
        [true, true]);
    expect([
      for (final id in g.customSemanticsActionIds ?? const <int>[])
        CustomSemanticsAction.getAction(id)?.hint,
    ], ['open the settings of your model']);
    await sees(tester, find.byTooltip('Intelligence: Low, Own model'), findsOneWidget);
    await tester.tap(find.byType(AiOwnLevelIcon));
    await tester.pumpAndSettle();
    expect(screen, findsNothing);
    // Те же названия и порядок, что у промокода; под ними — модели группы.
    final rows = [
      for (final l in ['Low', 'Medium', 'High'])
        tester.getTopLeft(find.text(l)).dy,
    ];
    expect(rows, [...rows]..sort());
    await sees(tester, find.text('lite-1\nlite-2'), findsOneWidget);
    await tester.tapAt(const Offset(20, 100));
    await tester.pumpAndSettle();

    Future<void> leave() async {
      await tester.pageBack();
      await settle();
      expect(screen, findsNothing);
    }

    final field = keyField;

    // Силу выбирают в чате.
    await act(tester, () => chat.setOwnLevel(AiLevel.medium));
    await expectSaved(['medium', 'AIza-12345678']);
    expect(chat.ownModel!.level, AiLevel.medium);

    // Ключ: на каждую букву не сохраняется, при выходе — да.
    await open();
    await tester.enterText(field.last, 'AIza-second');
    await settle();
    expect(chat.ownModel!.key, 'AIza-12345678');
    await leave();
    await expectSaved(['medium', 'AIza-second']);

    // «Готово» на клавиатуре.
    await open();
    await tester.enterText(field.last, ' AIza-\nthird ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await expectSaved(['medium', 'AIza-third']);
    // Приложение свернули.
    await tester.enterText(field.last, 'AIza-fourth');
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await expectSaved(['medium', 'AIza-fourth']);

    // Пустое поле прежний ключ не стирает и видно его снова.
    await tester.enterText(field.last, '');
    await tester.pump();
    await leave();
    await expectSaved(['medium', 'AIza-fourth']);
    await open();
    expect(tester.widget<TextField>(field.last).controller!.text, 'AIza-fourth');

    // «Проверить» сохраняет и проверяет введённое; негодный ключ не держит.
    replies = [
      {'error': {'code': 'own_model_key', 'message': 'Bad key'}},
    ];
    await tester.enterText(field.last, 'AIza-bad');
    await tester.pump();
    await tester.ensureVisible(find.text('Check connection'));
    await tester.pumpAndSettle();
    await act(tester, () => tester.tap(find.text('Check connection')));
    await settle();
    await sees(tester, find.text('Bad key'), findsOneWidget);
    await expectSaved(['medium', 'AIza-bad']);
    expect(chat.ownOn, isTrue);
    await sees(tester, find.text('Connect'), findsNothing);

    // «Удалить ключ» без промокода: чат выключается, об этом сказано.
    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text).last);
      await tester.pumpAndSettle();
      await act(tester, () => tester.tap(find.text(text).last));
      await settle();
    }

    await tap('Delete the key');
    await sees(tester, find.textContaining('Without the key the AI chat turns off'),
        findsOneWidget);
    await tap('Cancel');
    expect(chat.ownModel, isNotNull);
    replies = [{'ok': true}];
    await tap('Delete the key');
    await tap('Delete');
    expect([chat.active, chat.ownModel, chat.ownDraft], [false, null, null]);
    await sees(tester, find.text('Connect your own model'), findsOneWidget);
    final left = await onDisk(tester, (s) => s.own == null);
    expect([left.own, left.ownDraft], [null, null]);
  });

  testWidgets('удалить ключ при промокоде: чат идёт на нём, разговор цел; '
      '«Проверить связь» — одна строка', (tester) async {
    await start(tester,
        permissions: const AiPermissions(),
        own: AiOwnModel(
            provider: aiProviders.first,
            key: 'AIza-12345678',
            level: AiLevel.low),
        code: 'AB2C-3D4E-5FGH');
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await act(tester, () => tester.tap(f));
      await quiet(tester);
    }

    replies = [
      {'items': [{'type': 'text', 'text': 'Hello'}], 'done': true},
    ];
    await act(tester, () => chat.send('hi'));
    // Расход — строкой, нажатие открывает подробности.
    await tester.tap(find.textContaining('Today: '));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Model usage'), findsOneWidget);
    await sees(tester, find.text('This conversation'), findsOneWidget);
    await sees(tester, find.text('Your limits at Google'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(AiOwnLevelIcon));
    await tester.pumpAndSettle();
    await tap(find.text('Delete the key'));
    await sees(tester, find.textContaining('go on with the promo code'), findsOneWidget);
    await tap(find.text('Delete'));
    expect([chat.active, chat.hasPromo, chat.ownModel, chat.ownOn],
        [true, true, null, false]);
    // Снова на экране чата, разговор на месте.
    await sees(tester, find.textContaining('Hello', findRichText: true), findsWidgets);
    await tap(find.byIcon(Icons.settings_outlined));
    await tap(find.text('Check connection'));
    await sees(tester, find.textContaining('L×Box server: connected · '), findsOneWidget);
    await sees(tester, find.textContaining('Google model'), findsNothing);
  });

  testWidgets('свой адрес: чужой ключ на него не уходит, список, модели, '
      'возврат к прежнему сервису', (tester) async {
    aiProviders = [aiProviders.first, kAiProviders.last];
    final asked = <String>[];
    listed = (own) {
      asked.add('${own.provider.baseUrl} ${own.key}');
      return own.provider.custom
          ? (
              models: [
                (name: 'alpha', tools: true, small: false),
                (name: 'beta', tools: false, small: true),
              ],
              url: own.provider.baseUrl,
              refused: false,
            )
          : none(own);
    };
    addTearDown(() => listed = none);
    await start(tester,
        permissions: const AiPermissions(),
        own: AiOwnModel(provider: aiProviders.first, key: 'AIza-12345678'));
    await tester.longPress(find.byType(AiOwnLevelIcon));
    await tester.pumpAndSettle();
    final list = find.byType(SingleChildScrollView).last;
    Future<void> scroll(double dy) async {
      await tester.drag(list, Offset(0, dy));
      await tester.pumpAndSettle();
    }

    final url = find.widgetWithText(TextField, 'API address (URL)');
    final model = find.widgetWithText(TextField, 'Choose or type').first;
    String text(Finder f) => tester.widget<TextField>(f).controller!.text;
    Future<void> service(String from, String to) async {
      await tester.tap(find.text(from).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(to).last);
      await quiet(tester);
    }

    expect(tester.widget<TextField>(url).readOnly, isTrue);
    await service('Google', 'Custom address');
    expect([text(url), text(keyField)], ['', '']);
    await sees(tester, find.textContaining('of this address sees'), findsOneWidget);
    final plain = find.textContaining('Only https:// addresses work');
    expect(plain, findsNothing);
    await tester.enterText(url, 'http://192.168.1.5:11434/v1');
    await tester.pump();
    expect(plain, findsOneWidget);
    await sees(tester, find.textContaining('of this address sees'), findsOneWidget);
    await tester.enterText(url, 'https://one.example/v1/chat/completions');
    await tester.pump();
    expect(plain, findsNothing);
    await tester.pump();
    await tester.enterText(keyField, 'key-one-123');
    await tester.pump(const Duration(seconds: 2));
    await quiet(tester);
    expect(text(url), 'https://one.example/v1');
    expect(asked, ['https://one.example/v1 ', 'https://one.example/v1 key-one-123']);
    await sees(tester, find.text('The service sent a list: 2 models'), findsOneWidget);
    // Отвечает прежний, пока у нового нет модели.
    expect(chat.ownModel!.key, 'AIza-12345678');
    await scroll(-300);
    await tester.enterText(model, 'alp');
    await tester.pumpAndSettle();
    await tester.tap(find.text('alpha').last);
    await quiet(tester);
    expect([chat.ownModel!.provider.title, chat.ownModel!.queue],
        ['one.example', ['alpha']]);
    // Клавиатуру спрятали — подсказки закрылись.
    tester.view.viewInsets = const FakeViewPadding(bottom: 800);
    await tester.enterText(model, 'bet');
    await tester.pumpAndSettle();
    await sees(tester, find.text('beta'), findsOneWidget);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    await sees(tester, find.text('beta'), findsNothing);
    // Набранное для поиска не похоже на добавленную модель.
    expect(text(model), isEmpty);
    expect(chat.ownModel!.queue, ['alpha']);
    // Имя не из списка и негодное.
    await tester.enterText(model, 'my/own:1');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await quiet(tester);
    expect(chat.ownModel!.queue, ['alpha', 'my/own:1']);
    await tester.enterText(model, 'не то');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await sees(tester, find.textContaining('Only letters, digits'), findsOneWidget);

    // Другой хост: ключ на него не уходит, поле пустое.
    await scroll(1500);
    await tester.enterText(url, 'https://two.example/v1');
    await tester.pump(const Duration(seconds: 2));
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await quiet(tester);
    expect([text(keyField), chat.ownModel!.provider.title],
        ['', 'one.example']);
    // Прежний список к новому адресу не относится.
    expect(asked.last, 'https://two.example/v1 ');
    // Назад — ключ на месте; к Google — тоже.
    await tester.enterText(url, 'https://one.example/v1');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await quiet(tester);
    expect(text(keyField), 'key-one-123');
    await service('Custom address', 'Google');
    expect([text(keyField), chat.ownModel!.key],
        ['AIza-12345678', 'AIza-12345678']);
    // «Удалить ключ» — о том сервисе, что на экране: подключён Google.
    await service('Google', 'Custom address');
    expect(chat.ownModel!.provider.title, 'one.example'); // дописан — отвечает
    await service('Custom address', 'Google');
    await tester.enterText(find.widgetWithText(TextField, 'API key'), 'AIza-2');
    await service('Google', 'Custom address');
    await tester.enterText(url, 'https://two.example/v1');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await quiet(tester);
    await sees(tester, find.text('Delete the key'), findsNothing); // ключа нет
    // Без моделей новый адрес не дописан: отвечает прежний.
    expect(chat.ownModel!.provider.title, 'one.example');
    await tester.enterText(keyField, 'key-two-456');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await quiet(tester);
    await scroll(-1500);
    await tester.tap(find.text('Delete the key'));
    await tester.pumpAndSettle();
    await sees(tester, find.text('The chat does not use this key, the conversation stays.'),
        findsOneWidget);
    await tester.tap(find.text('Delete'));
    await quiet(tester);
    expect([chat.active, chat.ownModel!.key, find.text('Delete the key').evaluate()],
        [true, 'key-one-123', isEmpty]);
    expect([
      for (final u in ['https://two.example/v1', 'https://one.example/v1'])
        chat.savedFor(kAiProviders.last.at(u))?.key,
    ], ['', 'key-one-123']);
    for (final a in asked) {
      expect(
          a,
          anyOf('https://one.example/v1 key-one-123', 'https://one.example/v1 ',
              'https://two.example/v1 key-two-456', 'https://two.example/v1 '));
    }
  });

  testWidgets('свой адрес без ключа: подключается с моделью и удаляется',
      (tester) async {
    aiProviders = [aiProviders.first, kAiProviders.last];
    await start(tester,
        permissions: const AiPermissions(),
        own: AiOwnModel(provider: aiProviders.first, key: 'AIza-12345678'));
    final home = AiOwnModel(
        provider: kAiProviders.last.at('https://home.example/v1').withModels({
          AiLevel.low: ['llama'],
        }),
        key: '');
    await tester.runAsync(() => chat.keepOwn(home));
    expect([chat.ownModel!.provider.title, chat.ownModel!.key],
        ['home.example', '']);
    await tester.runAsync(() => chat.keepOwn(AiOwnModel(provider: aiProviders.first, key: 'AIza-1')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(AiOwnLevelIcon));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Google').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom address').last);
    await quiet(tester);
    // Готовый адрес без ключа подключился; отвечает снова Google.
    expect(chat.ownModel!.provider.title, 'home.example');
    await sees(tester, find.textContaining('Leave empty if this address'), findsOneWidget);
    await sees(tester, find.text('The owner of this address sees the conversation'), findsOneWidget);
    await sees(tester, find.text('Delete the address'), findsOneWidget);
    await tester.runAsync(() => chat.keepOwn(AiOwnModel(provider: aiProviders.first, key: 'AIza-1')));
    await quiet(tester);
    await tester.ensureVisible(find.text('Delete the address'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete the address'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await quiet(tester);
    expect(chat.savedFor(home.provider), isNull);
    expect(chat.ownModel!.key, 'AIza-1');
  });

  testWidgets('своя модель до Connect: введённое — черновик', (tester) async {
    await start(tester);
    Future<void> settle() async {
      await quiet(tester);
    }

    Future<TextField> open() async {
      await tester.tap(find.text('Connect your own model'));
      await tester.pumpAndSettle();
      return tester.widget<TextField>(keyField);
    }

    await open();
    await tester.enterText(keyField, 'AIza-draft');
    await tester.pump();
    await tester.pageBack();
    await settle();
    // Чат этим не включился.
    expect([chat.active, chat.ownModel, chat.ownOn, chat.ownDraft?.key],
        [false, null, false, 'AIza-draft']);
    final disk = await onDisk(tester, (s) => s.ownDraft != null);
    expect([disk.ownDraft?.key, disk.own], ['AIza-draft', null]);
    expect((await open()).controller!.text, 'AIza-draft');
    // Черновик стирается полем: другого места для этого нет.
    await tester.enterText(keyField, '');
    await tester.pump();
    await tester.pageBack();
    await settle();
    expect(chat.ownDraft?.key, '');
    expect((await open()).controller!.text, '');
  });

  testWidgets('шаг раскрывается: ответ, ошибка, длинный ответ, после '
      'перезапуска; ключа нет ни на экране, ни в скопированном', (tester) async {
    await start(tester, permissions: const AiPermissions());
    const secret = '11111111-2222-4333-8444-555555555555';
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') {
        copied.add('${(c.arguments as Map)['text']}');
      }
      return null;
    });
    subs = {
      'kind': 'server',
      'name': 'Spain',
      'raw': 'vless://$secret@es.example.com:443#Spain',
    };
    Map<String, Object?> reads(String id, List<Object?> calls) => {
          'items': [
            {'type': 'run', 'id': id, 'calls': calls},
          ],
          'done': false,
        };
    const done = {
      'items': [{'type': 'text', 'text': 'Done'}],
      'done': true,
    };
    replies = [
      reads('b1', [
        {'label': 'Read servers', 'method': 'GET', 'api': '/subs'},
        {'label': 'Read nothing', 'method': 'GET', 'api': '/none'},
      ]),
      done,
    ];
    await act(tester, () => chat.send('look'));

    Finder line(String text) => find.textContaining('$text · ');
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pump();
      await act(tester, () => tester.tap(f));
      for (var i = 0; i < 10; i++) {
        await act(tester,
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
      }
    }

    String shown() => [
          for (final t in tester.widgetList<SelectableText>(
              find.byType(SelectableText)))
            t.data ?? '',
        ].join('\n');

    // Свёрнута: кнопка на всю ширину, не ниже 36 dp, стрелка сразу за кодом.
    await sees(tester, find.text('GET /subs'), findsNothing);
    final box = find.ancestor(
        of: line('Read servers'), matching: find.byType(InkWell)).first;
    expect(tester.getSize(box).height, inInclusiveRange(36, 40));
    expect(tester.getSize(box).width, greaterThan(300));
    arrowAfter(tester, line('Read servers'));
    final semantics = find.ancestor(
        of: line('Read servers'), matching: find.byType(MergeSemantics)).first;
    expect(tester.getSemantics(semantics),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: false));

    await tap(line('Read servers'));
    expect(tester.getSemantics(semantics),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: true));
    await sees(tester, find.text('GET /subs'), findsOneWidget);
    await sees(tester, find.text('Answer · 200'), findsOneWidget);
    expect(shown(), contains('vless://[key: Spain]@es.example.com:443'));
    expect(shown(), isNot(contains(secret)));
    await tap(find.text('Copy'));
    expect(copied.last, contains('"name": "Spain"'));
    expect(copied.last, isNot(contains(secret)));
    await tap(line('Read servers'));
    await sees(tester, find.text('GET /subs'), findsNothing);

    await tap(line('Read nothing'));
    await sees(tester, find.text('Answer · 404'), findsOneWidget);
    expect(shown(), contains('"error"'));
    await tap(line('Read nothing'));

    // Длинный ответ: начало на экране, целиком — в буфере.
    subs = {
      'list': [for (var i = 0; i < 9000; i++) 'item-$i'],
    };
    replies = [
      reads('b2', [
        {'label': 'Read all', 'method': 'GET', 'api': '/subs'},
      ]),
      done,
    ];
    await act(tester, () => chat.send('all'));
    await tap(line('Read all'));
    await sees(tester, find.text('Lines shown: 20 of 9004'), findsOneWidget);
    expect(shown(), isNot(contains('item-100"')));
    await tap(find.text('Copy all'));
    expect(copied.last, contains('item-8999'));

    // Перезапуск: ответы читаются с диска.
    // Файл появляется раньше, чем дописан: считаются только читаемые.
    bool whole(File f) {
      try {
        return gzip.decode(f.readAsBytesSync()).isNotEmpty;
      } catch (_) {
        return false;
      }
    }

    int files() => dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.gz') && whole(f))
        .length;
    for (var i = 0; i < 1000 && files() < 2; i++) {
      await act(tester,
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    expect(files(), 2);
    await tester.pumpWidget(const SizedBox());
    final again = (await tester.runAsync(() async {
      final c = AiChatController(
          client: AiChatClient(
              client: () => MockClient((_) async => http.Response('', 404))),
          store: () async => AiChatStore(dir),
          system: _NoSnapshots(),
          turnStatisticsOn: () async {});
      await c.open();
      return c;
    }))!;
    addTearDown(again.dispose);
    final runs = again.entries.whereType<AiRunEntry>().toList();
    expect(runs.first.fromDisk, isTrue);
    final texts = (await tester.runAsync(() async => [
          await again.stepAnswer(runs.first, 0),
          await again.stepAnswer(runs.first, 1),
          await again.stepAnswer(runs.last, 0),
        ]))!;
    expect(texts[0], contains('es.example.com'));
    expect(texts[1], contains('error'));
    expect(texts[2], contains('item-8999'));
    for (final f in dir.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.gz')) continue;
      expect(utf8.decode(gzip.decode(f.readAsBytesSync())),
          isNot(contains(secret)));
    }
    // Новый разговор стирает ответы прежнего; у шага без файла — пометка.
    await tester.runAsync(() async {
      Directory('${dir.path}/answers').deleteSync(recursive: true);
    });
    expect(await tester.runAsync(() => again.stepAnswer(runs.first, 0)), isNull);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('карточка: стрелка у пути до выполнения, после, при ошибке и '
      'отмене; узкий экран, крупный шрифт', (tester) async {
    await start(tester, permissions: const AiPermissions(bypass: false, change: false));
    tester.view.physicalSize = const Size(640, 1600);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const long = '/rules/98226fa2-c6cb-4559-962e-6e24e1987dc4?rebuild=true';
    replies = [
      {
        'items': [
          {'type': 'run', 'id': 'b1', 'calls': [
            {'label': 'Add a rule', 'method': 'POST', 'api': '/rules', 'body': {'a': 1}},
            {'label': 'Change a rule', 'method': 'PATCH', 'api': long, 'body': {'a': 2}},
            {'label': 'Fail', 'method': 'POST', 'api': '/none', 'body': {'a': 3}},
          ]},
        ],
        'done': false,
      },
    ];
    await act(tester, () => chat.send('go'));
    final more = find.byIcon(Icons.expand_more);
    void visible(int n) {
      expect(more, findsNWidgets(n));
      for (final e in more.evaluate()) {
        final r = tester.getRect(find.byWidget(e.widget));
        expect([r.left > 0, r.right < 320], [true, true]);
      }
    }

    visible(3);
    replies = [
      {'items': [{'type': 'text', 'text': 'Done'}], 'done': true},
    ];
    final e = chat.entries.whereType<AiRunEntry>().single;
    await act(tester, () => chat.approveRun(e));
    await tester.pumpAndSettle();
    visible(3);
    // Путь в две строки и больше: стрелка сразу за кодом, на его строке.
    final path = find.textContaining('PATCH $long');
    expect(tester.getSize(path).height, greaterThan(40));
    arrowAfter(tester, path);
    expect([for (final r in e.results) r!.status], [200, 200, 404]);
    await sees(tester, find.byIcon(Icons.check), findsAtLeastNWidgets(2));
    await sees(tester, find.byIcon(Icons.close), findsOneWidget);
    e.undone = true;
    await act(tester, () => chat.setLevel(AiLevel.medium)); // перерисовать
    await tester.pumpAndSettle();
    await sees(tester, find.byIcon(Icons.undo), findsAtLeastNWidgets(2));
    visible(3);
    // Срок «Откатить всё» после ухода с экрана.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 11));
  });

  testWidgets('таблица ответа — строками без разметки', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: AiChatText('Rules:\n| # | Rule |\n|---|---|\n| 1 | **B`T`** |\nEnd'))));
    final t = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(t.textSpan!.toPlainText(), 'Rules:\n#  ·  Rule\n1  ·  BT\nEnd');
  });

  testWidgets('служебная строка чтения, красная карточка, кнопка экрана',
      (tester) async {
    await start(tester, permissions: const AiPermissions());
    replies = [
      {
        'items': [
          {'type': 'run', 'id': 'b1', 'calls': [
            {'label': 'Read the state', 'method': 'GET', 'api': '/state'},
          ]},
        ],
        'done': false,
      },
      {
        'items': [
          {'type': 'text', 'text': 'No rule uses it.'},
          {'type': 'open', 'label': 'Open Routing', 'link': 'lxbox://route:routing'},
          {'type': 'run', 'id': 'b2', 'lost': 'The link and 14 servers.', 'calls': [
            {'label': 'Delete subscription', 'method': 'DELETE', 'api': '/subs/old'},
          ]},
        ],
        'done': false,
        'limit': {'used_percent': 25},
      },
    ];
    await act(tester, () => chat.send('Remove it'));
    await sees(tester, find.textContaining('Read the state · 200'), findsOneWidget);
    await sees(tester, find.text('Changes'), findsOneWidget);
    await sees(tester, find.text('Deletion'), findsOneWidget);
    await sees(tester, find.text('The link and 14 servers.'), findsOneWidget);
    await sees(tester, find.text('DELETE /subs/old'), findsOneWidget);
    await sees(tester, find.text('Open Routing'), findsOneWidget);
    await sees(tester, find.text('Limit used: 25%'), findsOneWidget);
    replies = [
      {'items': [{'type': 'text', 'text': 'Done'}], 'done': true},
    ];
    await act(tester,
        () => chat.approveRun(chat.entries.whereType<AiRunEntry>().last));
    await sees(tester, find.textContaining('DELETE /subs/old · 200'), findsOneWidget);
    await sees(tester, find.text('Delete'), findsNothing);

    // «Откатить всё»: подтверждение, серый знак, строка в переписке.
    await sees(tester, find.byIcon(Icons.undo), findsOneWidget);
    await tester.tap(find.text('Undo all'));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Undo all changes?'), findsOneWidget);
    await sees(tester, find.textContaining('What you changed yourself after that'),
        findsOneWidget);
    await act(tester, () async => tester.tap(find.text('Undo all').last));
    await quiet(tester);
    await sees(tester, find.text('All changes were undone.'), findsOneWidget);
    await sees(tester, find.text('Undo all'), findsNothing);
    // Знак у вызова и у строки.
    await sees(tester, find.byIcon(Icons.undo), findsNWidgets(2));
    expect(aiChatTranscript(chat), contains('All changes were undone.'));
  });

  testWidgets('можно ли вернуть удалённое: правда на каждый случай',
      (tester) async {
    await start(tester, permissions: const AiPermissions());
    const can = 'You can bring it back with “Undo all”.';
    const cannot = 'This cannot be undone.';
    const brings = 'It brings back what was deleted too.';
    Future<AiRunEntry> ask(String id, String method, String api,
        [String? lost]) async {
      replies = [
        {
          'items': [
            {'type': 'run', 'id': id, 'lost': ?lost, 'calls': [
              {'label': 'Do $id', 'method': method, 'api': api},
            ]},
          ],
          'done': false,
        },
      ];
      await act(tester, () => chat.send('x'));
      await tester.pumpAndSettle();
      return chat.entries.whereType<AiRunEntry>().last;
    }

    const done = {
      'items': [{'type': 'text', 'text': 'Done'}],
      'done': true,
    };
    void seen(int back, int gone, int lost) => expect([
          find.text(can).evaluate().length,
          find.text(cannot).evaluate().length,
          find.text('What will be lost').evaluate().length,
        ], [back, gone, lost]);

    // Модель не сказала, что пропадёт: заголовка нет, о возврате — правда.
    final first = await ask('b1', 'DELETE', '/subs/old');
    seen(1, 0, 0);
    replies = [done];
    await act(tester, () => chat.cancelRun(first));
    seen(0, 0, 0);

    final second = await ask('b2', 'DELETE', '/subs/old', 'The link.');
    seen(1, 0, 1);
    replies = [done];
    await act(tester, () => chat.approveRun(second));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Undo all'), findsOneWidget);
    await sees(tester, find.text(brings), findsOneWidget);
    seen(0, 0, 0); // «What will be lost» — только пока решают

    final third = await ask('b3', 'DELETE', '/workspaces/Home', 'The copy.');
    seen(0, 1, 1);
    replies = [done];
    await act(tester, () => chat.cancelRun(third));
    seen(0, 0, 0);
    // Не удаление по методу, но вернуть нельзя: сказано и без слов модели.
    final fourth = await ask('b4', 'POST', '/logs/clear');
    await sees(tester, find.text(cannot), findsOneWidget);
    await sees(tester, find.text('Needs attention'), findsOneWidget);
    replies = [done];
    await act(tester, () => chat.cancelRun(fourth));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 11));
  });

  testWidgets('«Стоп» на месте «Отправить»: пока помощник занят и поле пустое; '
      'строка об остановке; политика ИИ в настройках', (tester) async {
    await start(tester, permissions: const AiPermissions(bypass: false, change: false));
    await sees(tester, find.byIcon(Icons.stop), findsNothing);
    replies = [
      {
        'items': [
          {'type': 'run', 'id': 'b1', 'calls': [
            {'label': 'Add', 'method': 'POST', 'api': '/rules'},
          ]},
        ],
        'done': false,
      },
    ];
    await act(tester, () => chat.send('x'));
    await tester.pumpAndSettle();
    expect([
      find.byIcon(Icons.stop).evaluate().length,
      find.byIcon(Icons.send).evaluate().length,
    ], [1, 0]);
    await tester.enterText(find.byType(TextField), 'more');
    await tester.pump();
    await sees(tester, find.byIcon(Icons.send), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.tap(find.byTooltip('Stop'));
    await tester.pumpAndSettle();
    await sees(tester, find.text('Stopped'), findsOneWidget);
    await sees(tester, find.text('Cancelled'), findsOneWidget);
    await sees(tester, find.byIcon(Icons.send), findsOneWidget);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('AI policy'), 200,
        scrollable: find.byType(Scrollable).last);
    await sees(tester, find.text('AI policy'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    chat.entered();
  });

  group('пачка — одна карточка, удаления блоком внутри', () {
    Map<String, Object?> call(String route) {
      final [m, api] = route.split(' ');
      return {'label': 'Do $route', 'method': m, 'api': api};
    }

    const done = {
      'items': [{'type': 'text', 'text': 'Done'}],
      'done': true,
    };
    Future<void> ask(WidgetTester tester, List<String> calls) async {
      await start(tester, permissions: const AiPermissions());
      replies = [
        {
          'items': [
            {'type': 'run', 'id': 'b1', 'calls': [for (final c in calls) call(c)]},
          ],
          'done': false,
        },
      ];
      await act(tester, () => chat.send('x'));
      await tester.pumpAndSettle();
    }

    AiRunEntry last() => chat.entries.whereType<AiRunEntry>().last;
    int n(String text) => find.text(text).evaluate().length;
    double y(String text) {
      final exact = find.text(text);
      return tester0!
          .getTopLeft(exact.evaluate().isEmpty
              ? find.textContaining(text).first
              : exact.first)
          .dy;
    }
    Future<void> end(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 11));
    }

    testWidgets('пачка владельца: ждёт, выполнена, откачена', (tester) async {
      tester0 = tester;
      await ask(tester, [
        'DELETE /rules/a', 'DELETE /rules/b', 'DELETE /directions/vpn-2',
        'POST /action/reload-vpn', 'GET /state', //
      ]);
      expect([n('Changes'), n('Deletion'), n('Delete'), n('Undo all')],
          [1, 1, 1, 0]);
      expect(n('Then 2 more to do.'), 1);
      expect(n('You can bring it back with “Undo all”.'), 1);
      final at = y('Do DELETE /rules/a');
      replies = [done];
      await act(tester, () => chat.approveRun(last()));
      await tester.pumpAndSettle();
      expect(chat.entries.whereType<AiRunEntry>(), hasLength(2));
      expect([n('Changes'), n('Deletion'), n('Delete'), n('Undo all')],
          [1, 1, 0, 1]);
      expect(n('It brings back what was deleted too.'), 1);
      await sees(tester, find.byIcon(Icons.check), findsAtLeastNWidgets(5));
      for (final (i, x) in ['1', '2', '3', '4', '5'].indexed) {
        expect(n(x), 1, reason: '$i');
      }
      expect(y('Do DELETE /directions'), lessThan(y('Do POST /action')));
      expect(y('Do POST /action'), lessThan(y('Undo all')));
      expect(at, isNonNegative);

      await tester.tap(find.text('Undo all'));
      await tester.pumpAndSettle();
      await act(tester, () async => tester.tap(find.text('Undo all').last));
      await quiet(tester);
      expect([n('Undo all'), n('It brings back what was deleted too.')], [0, 0]);
      await sees(tester, find.byIcon(Icons.undo), findsNWidgets(6)); // и строка внизу
      await end(tester);
    });

    testWidgets('отказ от удаления: остальное не выполнено', (tester) async {
      await ask(tester, ['DELETE /rules/a', 'POST /rules', 'GET /state']);
      replies = [done];
      await act(tester, () => chat.cancelRun(last()));
      await tester.pumpAndSettle();
      expect([n('Changes'), n('Cancelled'), n('Undo all')], [1, 1, 0]);
      await sees(tester, find.byIcon(Icons.remove), findsNWidgets(3));
      expect(n('3'), 1);
      await end(tester);
    });

    testWidgets('обычное, потом удаление: отказ, «Откатить всё» без слов об '
        'удалённом', (tester) async {
      await ask(tester, ['POST /rules', 'DELETE /rules/a']);
      expect([n('Changes'), n('Deletion'), n('Undo all')], [1, 1, 0]);
      replies = [done];
      await act(tester, () => chat.cancelRun(last()));
      await tester.pumpAndSettle();
      expect([n('Cancelled'), n('Undo all')], [1, 1]);
      await sees(tester, find.textContaining('It brings back'), findsNothing);
      await end(tester);
    });

    testWidgets('часть удалённого не вернуть', (tester) async {
      await ask(tester, ['DELETE /rules/a', 'DELETE /workspaces/Home']);
      expect(n('This cannot be undone.'), 1);
      replies = [done];
      await act(tester, () => chat.approveRun(last()));
      await tester.pumpAndSettle();
      expect(
          n('It brings back everything except what cannot be brought back.'), 1);
      expect(n('This cannot be undone.'), 0);
      await end(tester);
    });

    testWidgets('удаление между выключением и включением VPN: блок внутри, '
        'кнопки под карточкой', (tester) async {
      tester0 = tester;
      await ask(tester, [
        'POST /action/stop-vpn', 'DELETE /rules/a',
        'POST /action/start-vpn-headless', //
      ]);
      expect([n('Changes'), n('Deletion'), n('Apply all'), n('Delete')],
          [1, 1, 1, 0]);
      expect(y('stop-vpn'), lessThan(y('Deletion')));
      expect(y('Do DELETE'), lessThan(y('Do POST /action/start')));
      expect(y('Do POST /action/start'), lessThan(y('Apply all')));
      await end(tester);
    });

    testWidgets('раскрытая строка остаётся раскрытой, когда пачка идёт дальше',
        (tester) async {
      await ask(tester, ['POST /rules', 'DELETE /rules/a', 'GET /state']);
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await act(tester,
              () => Future<void>.delayed(const Duration(milliseconds: 10)));
        }
      }

      await act(tester, () => tester.tap(find.textContaining('POST /rules ·')));
      await settle();
      await sees(tester, find.byIcon(Icons.expand_less), findsOneWidget);
      replies = [done];
      await act(tester, () => chat.approveRun(last()));
      await settle();
      await sees(tester, find.byIcon(Icons.expand_less), findsOneWidget);
      expect(n('Answer · 200'), 1);
      await end(tester);
    });
  });

  testWidgets('карточка удаления с «Выключить» на узком экране',
      (tester) async {
    subs = {'enabled': true, 'kind': 'SubscriptionServers'};
    addTearDown(() => subs = {});
    await start(tester, permissions: const AiPermissions());
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    replies = [
      {
        'items': [
          {'type': 'run', 'id': 'b1', 'lost': 'x', 'calls': [
            {'label': 'Delete it', 'method': 'DELETE', 'api': '/subs/s'},
            {'label': 'Add', 'method': 'POST', 'api': '/rules'},
          ]},
        ],
        'done': false,
      },
      {'items': [{'type': 'text', 'text': 'Done'}], 'done': true},
    ];
    await act(tester, () => chat.send('x'));
    await sees(tester, find.text('You can disable it instead and enable it again later.'),
        findsOneWidget);
    await sees(tester, find.text('Then 1 more to do.'), findsOneWidget);
    await act(tester, () async => tester.tap(find.text('Disable')));
    await act(tester,
        () => Future<void>.delayed(const Duration(milliseconds: 150)));
    await sees(tester, find.textContaining('Disabled · PATCH /subs/s · 200'), findsOneWidget);
    await sees(tester, find.text('Deletion'), findsNothing);
    await sees(tester, find.text('What will be lost'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    chat.entered(); // снять таймер ухода с экрана
  });

  testWidgets('защита снята: предупреждение на карточке; плашки отката',
      (tester) async {
    await start(tester, permissions: const AiPermissions());
    replies = [
      {
        'items': [
          {'type': 'run', 'id': 'b1', 'no_rollback': true, 'calls': [
            {'label': 'Turn off', 'method': 'POST', 'api': '/rules'},
          ]},
        ],
        'done': false,
      },
    ];
    await act(tester, () => chat.send('x'));
    await sees(tester, find.textContaining('will not be undone automatically'),
        findsOneWidget);
    chat.entries
      ..add(AiUndoneEntry(all: false, note: 'VPN: no permission'))
      ..add(AiNoticeEntry(AiNoticeKind.undoAsk))
      ..add(AiNoticeEntry(AiNoticeKind.undoFailed))
      ..add(AiNoticeEntry(AiNoticeKind.stillOffline));
    await act(tester, () => chat.setLevel(AiLevel.low)); // перерисовать
    await tester.pump();
    await sees(tester, find.textContaining('the changes were undone. VPN: no permission'),
        findsOneWidget);
    await sees(tester, find.text('Undo changes'), findsOneWidget);
    await sees(tester, find.textContaining('undoing will remove those edits'),
        findsOneWidget);
    chat.entries
      ..removeWhere((e) => e is AiNoticeEntry && e.kind == AiNoticeKind.undoAsk)
      ..add(AiNoticeEntry(AiNoticeKind.undoAskPlain));
    await act(tester, () => chat.setLevel(AiLevel.high));
    await tester.pump();
    await sees(tester, find.text('There is no connection to the assistant after its changes.'),
        findsOneWidget);
    await sees(tester, find.text('Undo changes'), findsOneWidget);
    await sees(tester, find.textContaining('could not be undone'), findsOneWidget);
    await sees(tester, find.textContaining('there is still no connection'), findsOneWidget);
  });

  testWidgets('вышли из чата: текст цел, ответ отмечен до возвращения',
      (tester) async {
    await start(tester, permissions: const AiPermissions());
    await tester.enterText(find.byType(TextField), 'half a th');
    replies = [
      {'items': [{'type': 'text', 'text': 'Seen'}], 'done': true},
    ];
    await act(tester, () => chat.send('one'));
    await tester.pump();
    expect(chat.unseen, isFalse, reason: 'чат на экране');

    // Экран поверх чата.
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute<void>(builder: (_) => const Text('OTHER')));
    await tester.pumpAndSettle();
    replies = [
      {'items': [{'type': 'text', 'text': 'Later'}], 'done': true},
    ];
    await act(tester, () => chat.send('two'));
    await tester.pump();
    expect(chat.unseen, isTrue);
    // Точка на ≡ главного экрана.
    nav.push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
            appBar: AppBar(leading: HomeMenuButton(chat: chat)),
            drawer: const Drawer(child: Text('MENU')))));
    await tester.pumpAndSettle();
    expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isTrue);
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    await sees(tester, find.text('MENU'), findsOneWidget);
    nav.pop();
    await tester.pumpAndSettle();
    nav.pop();
    await tester.pumpAndSettle();
    nav.pop();
    await tester.pumpAndSettle();
    expect(chat.unseen, isFalse);

    // Чат закрыли и открыли снова.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
        home: AiChatScreen(chat: chat, buildScreen: (_) => null)));
    await tester.pump();
    await sees(tester, find.text('half a th'), findsOneWidget);
  });

  testWidgets('уровень и замок переключаются на экране чата', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await start(tester, permissions: const AiPermissions());
    final was = chat.level;
    for (var i = 1; i <= 3; i++) {
      await tester.tap(find.byType(AiLevelIcon));
      await tester.pumpAndSettle();
      expect(chat.level, AiLevel.values[(was.index + i) % 3]);
    }
    expect(chat.permissions.bypass, isTrue);
    // TalkBack: и что это за кнопка, и что сейчас стоит — одним узлом.
    final voice = tester.ensureSemantics();
    for (final (tip, on) in [
      ('Bypass permissions', Tristate.isTrue),
      ('Intelligence: High', Tristate.none),
    ]) {
      final d = tester.getSemantics(find.byTooltip(tip)).getSemanticsData();
      expect([d.tooltip, d.flagsCollection.isToggled, d.flagsCollection.isButton],
          [tip, on, true]);
      expect(d.hasAction(SemanticsAction.tap), isTrue);
    }
    voice.dispose();
    await tester.tap(find.byIcon(Icons.lock_open_outlined));
    await tester.pumpAndSettle();
    expect(chat.permissions.bypass, isFalse);
    await tester.tap(find.byIcon(Icons.lock_outlined));
    await tester.pumpAndSettle();
    expect(chat.permissions.bypass, isTrue);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await sees(tester, find.byIcon(Icons.lock_open_outlined), findsOneWidget);
    // Сколько до уровня крутить, зависит от длины подсказок выше.
    await tester.dragUntilVisible(find.text('High'),
        find.byType(ListView).last, const Offset(0, -200));
    await tester.pumpAndSettle();
    await sees(tester, find.text('High'), findsOneWidget);
  });

  testWidgets('копирование сообщений, код в настройках, разговор текстом',
      (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') {
        copied.add((c.arguments as Map)['text'] as String);
      }
      return null;
    });
    await start(tester);
    replies = [
      {'ok': true},
      {'items': <Object?>[], 'done': true},
      {
        'items': [
          {'type': 'run', 'id': 'b1', 'calls': [
            {'label': 'State', 'method': 'GET', 'api': '/state'},
          ]},
        ],
        'done': false,
      },
      {'items': [{'type': 'text', 'text': 'All **good**'}], 'done': true},
    ];
    await act(tester, () => chat.activate('ab2c 3d4e-5fgh'));
    await act(tester, () => chat.send('one'));
    await tester.pumpAndSettle();
    for (final i in [0, 1]) {
      await tester.tap(find.byIcon(Icons.copy_outlined).at(i));
      await tester.pumpAndSettle();
    }
    expect(copied, unorderedEquals(['one', 'All **good**']));

    copied.clear();
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await sees(tester, find.text('AB2C-3D4E-5FGH'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.copy_outlined).first);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(chat.supportId, matches(RegExp(r'^LX-[0-9A-F]{4}-[0-9A-F]{4}$')));
    await sees(tester, find.text(chat.supportId!), findsOneWidget);
    await tester.ensureVisible(find.byIcon(Icons.copy_outlined).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.copy_outlined).last);
    await tester.pumpAndSettle();
    expect(copied, ['AB2C-3D4E-5FGH', chat.supportId!]);

    final text = aiChatTranscript(chat);
    expect(text, contains('You:\none'));
    expect(text, contains(chat.supportId!));
    expect(text, contains('✓ State · 200'));
    expect(text, contains('Assistant:\nAll **good**'));
    // Код, присланный в чат, уходит меткой и в файл не попадает.
    expect(text, isNot(contains('AB2C')));
  });

  testWidgets('вопрос по времени и оценка на экране', (tester) async {
    await start(tester, permissions: const AiPermissions());
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    chat.entries
      ..add(AiLaterEntry('Did it open?', DateTime(2026, 12, 23, 14, 7)))
      ..add(AiRatingEntry());
    chat.markSeen();
    await act(tester, () => chat.setLevel(AiLevel.low)); // перерисовать
    await tester.pump();
    await sees(tester, find.text('Did it open?'), findsOneWidget);
    await sees(tester, find.byIcon(Icons.schedule), findsOneWidget);
    expect(aiChatTranscript(chat), contains('(asked later, 14:07):\nDid it open?'));
    replies = [{'items': <Object?>[], 'done': true}];
    await act(tester, () async {
      await tester.tap(find.text('Good'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    // Одно нажатие: слов карточка не спрашивает.
    await sees(tester, find.text('Thank you, the rating is sent'), findsOneWidget);
    await sees(tester, find.byIcon(Icons.thumb_up), findsOneWidget);
  });

  testWidgets('чтение без согласия — не красная строка', (tester) async {
    await start(tester, permissions: const AiPermissions());
    final run = AiRunEntry('r1', [
      AiCall(method: 'GET', api: '/config', label: 'Read the config'),
      AiCall(method: 'GET', api: '/state', label: 'Read the state'),
      AiCall(method: 'GET', api: '/nope', label: 'Read something'),
    ], '', AiSecretLabels(), AiCardState.done);
    run.results[0] = const AiCallResult(403, {'error': 'consent_required'});
    run.results[1] = const AiCallResult(200, {});
    run.results[2] = const AiCallResult(404, {'error': 'not_found'});
    chat.entries.add(run);
    await act(tester, () => chat.setLevel(AiLevel.low)); // перерисовать
    await tester.pump();
    await sees(tester, find.textContaining('Read the config'), findsNothing);
    await sees(tester, find.textContaining('Read the state'), findsOneWidget);
    await sees(tester, find.textContaining('404'), findsOneWidget);
  });

  testWidgets('без разрешений: карточки данных, проверок и изменений',
      (tester) async {
    await start(tester,
        permissions: const AiPermissions(
            bypass: false, logs: false, config: false, change: false, api: false));
    replies = [
      {
        'items': [
          {'type': 'request', 'what': ['config', 'logs'], 'why': 'To look.'},
        ],
        'done': false,
      },
    ];
    await act(tester, () => chat.send('Help'));
    await sees(tester, find.text('Data request'), findsOneWidget);
    replies = [
      {'items': [{'type': 'text', 'text': 'Ok'}], 'done': true},
    ];
    await act(tester,
        () => chat.declineData(chat.entries.whereType<AiDataEntry>().single));
    await sees(tester, find.text('Not sent: App settings, Error log'), findsOneWidget);
  });

  testWidgets('настройки: выключение общего права открывает остальные',
      (tester) async {
    await start(tester, permissions: const AiPermissions());
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    SwitchListTile tile(String t) =>
        tester.widget(find.widgetWithText(SwitchListTile, t));
    expect(tile('Read logs').onChanged, isNull);
    await tester.tap(find.text('Bypass permissions'));
    await soon(tester, () => tile('Read logs').onChanged != null);
    expect(tile('Read logs').onChanged, isNotNull);
    await tester.tap(find.text('Read logs'));
    await soon(tester, () => !chat.permissions.logs);
    expect([chat.permissions.logs, chat.permissions.config], [false, true]);
  });

  testWidgets('ссылка в сообщении: вопрос до отправки', (tester) async {
    await start(tester,
        permissions: const AiPermissions(bypass: false));
    const link = 'https://sub.example.com/api/k3yk3yk3y';
    final field = find.byType(TextField).last;
    const done = {'items': [{'type': 'text', 'text': 'Done'}], 'done': true};
    // Перед вопросом читаются настройки с диска.
    Future<void> press(Finder f) async {
      await act(tester, () => tester.tap(f));
      await quiet(tester);
    }
    Future<void> sent(int n) async {
      final said = chat.entries.whereType<AiUserEntry>();
      await soon(tester, () => said.length == n);
      expect(said, hasLength(n));
      await quiet(tester);
    }

    Future<void> type(String t) async {
      await tester.enterText(field, t);
      await tester.pump();
      await press(find.byTooltip('Send'));
    }

    // Мимо окна — ничего не ушло, текст на месте.
    await type('look $link');
    await sees(tester, find.text('Your message has a link'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(chat.entries.whereType<AiUserEntry>(), isEmpty);
    await sees(tester, find.text('look $link'), findsOneWidget);

    replies = [done];
    await press(find.byTooltip('Send'));
    await press(find.text('Cut out'));
    await sent(1);

    // О другой ссылке спросят снова; «Всегда доверять» — последний раз.
    replies = [done];
    await type('and ${link}2');
    await tester.tap(find.text('Always trust'));
    await tester.pump();
    expect(
        tester.widget<TextButton>(find.widgetWithText(TextButton, 'Cut out')).onPressed,
        isNull);
    await press(find.text('Send with it'));
    await sent(2);
    expect(chat.permissions.links, isTrue);
    replies = [done];
    await type('and ${link}3');
    await sees(tester, find.text('Your message has a link'), findsNothing);
    await sent(3);
  });

  testWidgets('галка «через сервер» — у Google, у своего адреса её нет',
      (tester) async {
    await start(tester,
        permissions: const AiPermissions(),
        own: AiOwnModel(
            provider: aiProviders.first, key: 'k' * 20, viaServer: true));
    tester.state<NavigatorState>(find.byType(Navigator).first).push(
        MaterialPageRoute<void>(
            builder: (_) => AiChatOwnModelScreen(chat: chat)));
    await tester.pumpAndSettle();
    final box = find.widgetWithText(
        CheckboxListTile, 'Go through the L×Box server');
    expect(tester.widget<CheckboxListTile>(box).value, isTrue);
    aiProviders = [...aiProviders, kAiProviders.last];
    tester
        .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>))
        .onChanged!('custom');
    await tester.pumpAndSettle();
    await sees(tester, find.text('Custom address'), findsOneWidget);
    expect(box, findsNothing);
  });
}
