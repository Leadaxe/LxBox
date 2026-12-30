// 802 — разговор AI-чата: активация, согласие, права, карточки, повторы и
// ошибки сервера. Сервер подставной.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/tunnel_status.dart';
import 'package:lxbox/models/debug_entry.dart' show DebugSource;
import 'package:lxbox/services/app_log.dart';
import 'package:lxbox/services/ai_chat/batch_parts.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/chat_client.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';
import 'package:lxbox/services/ai_chat/chat_store.dart';
import 'package:lxbox/services/ai_chat/data_kinds.dart';
import 'package:lxbox/services/ai_chat/step_guard.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/debug/transport/router.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/snapshots/snapshot_service.dart';

import '../../contract_paths.dart';
import '../assistant/assistant_fixtures.dart';
import 'chat_store_fixture.dart';

/// Помнит всё, что записывали: так видно состояние посреди работы.
class _Store extends AiChatStore {
  _Store(super.dir);
  final written = <String>[];
  @override
  Future<void> writeChat(String key, String json) {
    written.add(json);
    return super.writeChat(key, json);
  }
}

/// Приложение под откатом: помнит, что с ним делали.
class _System extends AiStepSystem {
  @override
  Future<bool> has(String name) async => true;

  final log = <String>[];
  bool network = true;
  String print = 'p1';
  Object? failTake, failRestore, failPrint;
  Future<void>? hold;
  String? vpnNote;

  @override
  Future<void> take(String name) async {
    if (failTake case final e?) throw e;
    (name == SnapshotService.aiLast ? lasts : log).add('take $name');
  }

  @override
  Future<String?> restore(String name) async {
    await hold;
    if (failRestore case final e?) throw e;
    log.add('restore $name');
    onRestore?.call();
    return vpnNote;
  }

  @override
  Future<void> delete(String name) async =>
      (name == SnapshotService.aiLast ? lasts : log).add('delete $name');

  /// Снимок перед последней карточкой — отдельно от остальных.
  final List<String> lasts = [];
  void Function()? onRestore;

  /// Работает ли VPN на сохранённых настройках.
  bool live = true;
  @override
  Future<bool> applied({bool wait = true}) async => live;
  bool moved = false;
  int settles = 0;
  void Function()? onSettle;
  void Function()? edit; // «человек правит» посреди пачки
  @override
  Future<AiVpnMark> vpnMark() async =>
      (reloadsSent: 0, reloadsDone: 0, status: vpn);
  TunnelStatus vpn = TunnelStatus.connected;

  /// Остался ли VPN выключенным: человек его не трогал.
  bool leftOff = true;
  @override
  Future<bool> vpnLeftOff(Object? starts) async => starts != null && leftOff;
  @override
  Future<bool> vpnSettled(AiVpnMark mark, {bool starting = false}) async {
    settles++;
    onSettle?.call();
    return moved;
  }

  @override
  Future<T> watched<T>(
      Future<T> Function() body, void Function() onEdit) async {
    edit = onEdit;
    return body();
  }

  @override
  Future<bool> hasNetwork() async => network;
  @override
  Future<String> fingerprint() async {
    if (failPrint case final e?) throw e;
    return print;
  }
}

void main() {
  late _System system;
  // Ответит ли помощник на проверку связи, по номеру проверки.
  late bool Function(int n) link;
  late int pings;
  late _Store store;
  late List<Map<String, dynamic>> sent;
  late List<Object?> replies; // Map — ответ, null — обрыв
  late List<String> calls;
  late int statistics;
  late String big; // тело ответа GET /state
  late AiChatController chat;

  late DateTime clock;

  // Что случается, пока сервер думает (номер запроса) и пока идёт вызов API.
  FutureOr<void> Function(int n)? onChat;
  FutureOr<void> Function(String call)? onApi;
  String? seenWait; // `wait` последнего вызова
  DebugResponse? Function(String call)? apiReply; // вместо обычного ответа
  Map<String, Object?>? item; // ответ любого GET вместо обычного

  var stepLimit = const Duration(seconds: 150);
  List<String>? relayed; // не null — ретранслятор отвечает

  AiChatController create() {
    final own = store;
    return AiChatController(
      now: () => clock,
      system: system,
      times: const AiGuardTimes(
        pingEvery: Duration(milliseconds: 2),
        pingFor: Duration(milliseconds: 10),
        networkEvery: Duration(milliseconds: 2),
        networkFor: Duration(milliseconds: 10),
        lateEvery: Duration(milliseconds: 20),
        vpnGrace: Duration(milliseconds: 2),
      ),
      client: AiChatClient(
        stepLimit: stepLimit,
        client: () => MockClient((req) async {
          if (req.url.path == '/health') {
            return link(++pings)
                ? http.Response('{"ok":true}', 200)
                : throw const SocketException('no link');
          }
          if (req.method == 'GET') return http.Response('no', 404);
          if (req.url.host == 'script.google.com') {
            if (relayed != null && req.body.contains('/v1/chat')) {
              relayed!.add('relay');
              return http.Response.bytes(
                  utf8.encode(jsonEncode({
                    'status': 200,
                    'body': {
                      'v': 1,
                      'items': [{'type': 'text', 'text': 'by relay'}],
                      'done': true,
                    },
                  })),
                  200);
            }
            return http.Response('{"status":0,"error":"x"}', 200);
          }
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          sent.add({
            'path': req.url.path,
            'auth': req.headers['authorization'],
            ...body,
          });
          if (req.url.path != '/v1/chat' && replies.isEmpty) {
            return http.Response('{"v":1,"ok":true}', 200);
          }
          await onChat?.call(sent.length);
          final r = replies.removeAt(0);
          if (r == null) throw const SocketException('cut');
          return http.Response.bytes(
              utf8.encode(jsonEncode({'v': 1, ...r as Map})), 200);
        }),
      ),
      store: () async => own,
      turnStatisticsOn: () async => statistics++,
      retryDelays: const [Duration.zero, Duration.zero],
      runner: (labels, collect) {
        final router = Router();
        for (final p in [
          '/rules', '/subs', '/state', '/logs', '/help', '/action', '/settings',
        ]) {
          router.mount(p, (req, ctx) async {
            calls.add('${req.method} ${req.path}');
            seenWait = req.query['wait'];
            await onApi?.call(calls.last);
            if (apiReply?.call(calls.last) case final r?) return r;
            if (req.method == 'GET' && item != null) {
              return JsonResponse(item!);
            }
            return JsonResponse(req.path == '/help'
                ? {
                    'endpoints': [
                      {'method': 'GET|PUT', 'path': '/rules', 'auth': true},
                    ],
                  }
                : req.path == '/state' && big.isNotEmpty
                    ? {'big': big}
                    : {'ok': true});
          });
        }
        return AiBatchRunner(
            labels: labels, collectSecrets: collect, router: router);
      },
    );
  }

  setUpAll(loadTestRegistry);
  setUp(() async {
    await setUpTempStorage();
    SettingsStorage.configDirty = false;
    final dir = await Directory.systemTemp.createTemp('ai_chat_');
    addTearDown(() async {
      await chat.saved;
      await dir.delete(recursive: true);
    });
    store = _Store(dir);
    sent = [];
    replies = [];
    calls = [];
    big = '';
    statistics = 0;
    DebugRegistry.I.home = HomeController();
    DebugRegistry.I.sub = SubscriptionController();
    clock = DateTime(2026, 12, 23, 14);
    system = _System();
    link = (_) => true;
    pings = 0;
    onChat = null;
    onApi = null;
    item = null;
    apiReply = null;
    chat = create();
  });
  tearDown(() {
    chat.dispose();
    DebugRegistry.I.home?.dispose();
    DebugRegistry.I.sub?.dispose();
    DebugRegistry.I.home = null;
    DebugRegistry.I.sub = null;
  });

  Map<String, Object?> says(String t) => {
        'items': [
          {'type': 'text', 'text': t},
        ],
        'done': true,
      };
  Map<String, Object?> asks(List<String> what) => {
        'items': [
          {'type': 'request', 'what': what, 'why': 'to look'},
        ],
        'done': false,
      };
  Map<String, Object?> runs(List<Map<String, Object?>> c, {String? lost}) => {
        'items': [
          {'type': 'run', 'id': 'b1', 'calls': c, 'lost': ?lost},
        ],
        'done': false,
      };
  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 4000 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(ok(), isTrue);
  }

  /// Откатить и дождаться, пока помощник об этом узнает и ответит.
  Future<void> undone([Future<void> Function()? how]) async {
    final had = sent.length;
    replies = [says('undone')];
    await (how ?? chat.undoAll)();
    await until(() => sent.length > had && !chat.busy);
  }

  Map<String, Object?> fails(String code, [Map<String, Object?> extra = const {}]) =>
      {
        'error': {'code': code, 'message': 'msg-$code', ...extra},
      };
  Map<String, Object?> c(String route, [Object? body]) => {
        'label': 'L',
        'method': route.split(' ').first,
        'api': route.split(' ').last,
        'body': ?body,
      };

  Map event(int i) => (sent[i]['events'] as List).single as Map;
  Future<void> idle() async {
    for (var i = 0; i < 4000 && chat.busy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(chat.busy, isFalse);
  }

  Future<void> activated({bool bypass = true}) async {
    await store.write(AiChatDeviceState(
        token: 't' * 43,
        active: true,
        permissions: bypass
            ? const AiPermissions()
            : const AiPermissions(
                bypass: false,
                logs: false,
                config: false,
                change: false,
                api: false)));
    await chat.open();
  }

  group('активация', () {
    test('успех: токен, статистика, бот здоровается первым', () async {
      await chat.open();
      expect(chat.active, isFalse);
      replies = [<String, Object?>{'ok': true}, says('Hi')];
      expect(await chat.activate('lx7k 94qp'), isNull);
      await idle();
      expect(statistics, 1);
      expect(chat.active, isTrue);
      expect((await store.read()).active, isTrue);
      expect(sent[0]['path'], '/v1/activate');
      expect(event(1), {'type': 'start'});
      expect(sent[1]['auth'], 'Bearer ${sent[0]['token']}');
      expect((chat.entries.single as AiAnswerEntry).text, 'Hi');
    });

    test('ошибка ничего не меняет; обрыв повторяется с тем же токеном',
        () async {
      await chat.open();
      replies = [null, fails('code_used'), <String, Object?>{'ok': true}, says('Hi')];
      expect((await chat.activate('A'))!.errorCode, isNull);
      expect((await chat.activate('A'))!.errorCode, 'code_used');
      expect([statistics, chat.active], [0, false]);
      expect(await chat.activate('A'), isNull);
      await idle();
      expect({for (final s in sent.take(3)) s['token']}, hasLength(1));
    });

    test('выключение: без связи ничего не меняется', () async {
      await activated();
      replies = [null];
      expect(await chat.turnOff(), isFalse);
      expect(chat.active, isTrue);
      expect(await chat.turnOff(), isTrue);
      expect(chat.active, isFalse);
      expect((await store.read()).token, isNull);
    });
  });

  group('права: по умолчанию всё без вопросов', () {
    test('данные уходят сами', () async {
      await activated();
      replies = [asks(['logs']), says('ok')];
      await chat.send('help');
      expect((event(1)['logs']), {'ok': true});
      expect(chat.entries.whereType<AiDataEntry>().single.state,
          AiCardState.done);
    });

    for (final (name, call) in [
      ('ssh_server', c('POST /subs', {
        'input': '{"type":"tailscale","tag":"t","auth_key":"made-up",'
            '"SSH_Server":{"enabled":true}}',
      })),
      ('csd', c('POST /folders/abc/members', {
        'input': '{"type":"openconnect","tag":"o","server":"o.example",'
            '"CSD":{"wrapper_path":"/system/bin/sh"}}',
      })),
      ('mixin', c('POST /mixins', {
        'target': 'endpoints[0].ssh_server',
        'op': 'set',
        'value': {'enabled': true},
      })),
      ('patch', c('PATCH /nodes/o', {
        'body': {'hip': {'wrapper_path': '/x'}},
      })),
      ('allow the SSH server', c('PUT /settings/vpn/allow_tailscale_ssh', {
        'enabled': true,
      })),
      ('allow it, encoded path', c('PUT /settings/vpn/allow%5Ftailscale_ssh', {
        'enabled': true,
      })),
    ]) {
      test('вход на телефон или программа ($name): вопрос и при Bypass', () async {
        await activated();
        replies = [runs([call])];
        await chat.send('go');
        expect(calls, isEmpty);
        expect(chat.entries.whereType<AiRunEntry>().single.state,
            AiCardState.waiting);
      });
    }

    test('снять разрешение SSH-сервера при Bypass — без вопроса', () async {
      await activated();
      replies = [
        runs([c('PUT /settings/vpn/allow_tailscale_ssh', {'enabled': false})]),
        says('ok'),
      ];
      await chat.send('go');
      expect(calls, ['PUT /settings/vpn/allow_tailscale_ssh']);
    });

    test('обычный сервер при Bypass добавляется без вопроса', () async {
      await activated();
      replies = [
        runs([c('POST /subs', {'input': 'trojan://made-up@a.example:443#csd'})]),
        says('ok'),
      ];
      await chat.send('go');
      expect(calls, ['POST /subs']);
    });

    test('чтение и изменение выполняются сами, итог на карточке', () async {
      await activated();
      replies = [
        runs([c('GET /state')]),
        runs([c('POST /rules', {'a': 1})]),
        says('done'),
      ];
      await chat.send('do');
      expect(calls, ['GET /state', 'POST /rules']);
      expect(event(1)['results'], [
        {'status': 200, 'body': {'ok': true}},
      ]);
      final [read, card] = chat.entries.whereType<AiRunEntry>().toList();
      expect([read.changes, read.state], [false, AiCardState.done]);
      expect([card.state, card.results.single!.status], [AiCardState.done, 200]);
      expect([for (final s in sent) s['seq']], [1, 2, 3]);
    });

    test('несколько просьб в ответе: по порядку, ответы одним шагом', () async {
      Map<String, Object?> many(List<Map<String, Object?>> of) => {
            'items': [for (final a in of) ...a['items']! as List],
            'done': false,
          };
      await activated();
      replies = [
        many([
          asks(['logs']),
          runs([c('GET /state')]),
          runs([c('DELETE /subs/old')], lost: 'all'),
          runs([c('GET /rules')]),
        ]),
        says('ok'),
      ];
      await chat.send('x');
      // Третья ждёт человека: до его ответа ничего не уходит.
      expect([sent.length, sent.first['several_asks']], [1, true]);
      expect(calls, isNot(contains('GET /rules')));
      final card = chat.entries.whereType<AiRunEntry>().last;
      expect(card.state, AiCardState.waiting);
      await chat.cancelRun(card);
      expect([for (final e in sent[1]['events'] as List) e['type']],
          ['data', 'results', 'run_cancelled', 'results']);
      expect(calls, contains('GET /rules'));

      // Новое сообщение снимает и ждущую, и следующие за ней.
      calls.clear();
      replies = [
        many([
          runs([c('DELETE /subs/old')], lost: 'all'),
          runs([c('GET /rules')]),
        ]),
        says('ok'),
      ];
      await chat.send('y');
      await chat.send('stop');
      expect([event(3)['type'], event(3)['text']], ['message', 'stop']);
      expect(calls, isNot(contains('GET /rules')));
    });

    test('ответы шага делят 1,5 МБ: что не влезло — с пометкой', () async {
      await activated();
      big = 'x' * (900 * 1024);
      replies = [
        runs([c('GET /state'), c('GET /state'), c('GET /rules')]),
        says('ok'),
      ];
      await chat.send('x');
      final r = event(1)['results'] as List;
      expect([for (final x in r) (x as Map)['status']], [200, 200, 200]);
      expect((r[0] as Map)['body'], {'big': big});
      expect((r[1] as Map)['body'], containsPair('size', greaterThan(900 * 1024)));
      expect((r[2] as Map)['body'], {'ok': true});

      big = 'x' * (1024 * 1024);
      replies = [runs([c('GET /state')]), says('ok')];
      await chat.send('y');
      expect(((event(3)['results'] as List).single as Map)['status'], 413);
    });

    group('долгий шаг по частям', () {
      Map<String, Object?> works(String status, {String? text}) => {
            'items': [
              if (text != null) {'type': 'text', 'text': text},
              {'type': 'status', 'text': status},
            ],
            'done': false,
          };

      test('status → continue → ответ', () async {
        await activated();
        final shown = <String?>{};
        chat.addListener(() => shown.add(chat.status));
        replies = [
          works('Reading', text: 'Looking'),
          null, // обрыв: продолжение повторяется само
          works('Thinking'),
          says('Done'),
        ];
        await chat.send('x');
        expect(sent.first['progress_steps'], true);
        expect([for (final s in sent) s['seq']], [1, 2, 2, 3]);
        for (final i in [1, 2, 3]) {
          expect(event(i), {'type': 'continue'});
        }
        expect(shown, contains('Reading'));
        expect([chat.status, chat.busy], [null, false]);
        // Строка состояния — не часть переписки.
        expect([
          for (final e in chat.entries.whereType<AiAnswerEntry>()) e.text,
        ], ['Looking', 'Done']);
      });

      test('разговор на ретрансляторе остаётся на нём и после перезапуска; '
          'новый — снова напрямую', () async {
        await activated();
        relayed = [];
        addTearDown(() => relayed = null);
        replies = [null];
        await chat.send('x'); // прямой путь оборвался
        expect([sent.length, relayed!.length], [1, 1]);
        await chat.saved;
        chat.dispose();
        chat = create();
        await chat.load();
        await chat.send('y');
        expect([sent.length, relayed!.length], [1, 2]);
        replies = [says('hello'), says('direct')];
        chat.newConversation();
        await chat.send('z');
        expect(relayed, hasLength(2));
      });

      test('сервер замолчал посреди шага: срок один на все повторы', () async {
        stepLimit = const Duration(milliseconds: 1500);
        addTearDown(() => stepLimit = const Duration(seconds: 150));
        chat = create();
        await activated();
        replies = [works('Reading'), says('late'), says('late')];
        final silence = Completer<void>();
        onChat = (n) async {
          if (n > 1) await silence.future;
        };
        final clock = Stopwatch()..start();
        await chat.send('x');
        // Свой срок у каждого повтора дал бы не меньше трёх секунд.
        expect(clock.elapsedMilliseconds, inInclusiveRange(1490, 2990));
        // На медленной машине повтор успевает начаться за миг до срока.
        expect(sent.length, inInclusiveRange(2, 3));
        expect(chat.entries.whereType<AiNoticeEntry>().last.kind,
            AiNoticeKind.offline);
        onChat = null;
        silence.complete();
      });

      test('сообщение вместо continue', () async {
        await activated();
        replies = [works('Reading'), works('Thinking'), says('ok')];
        var wrote = false;
        chat.addListener(() {
          if (chat.status == null || wrote) return;
          wrote = true;
          expect(chat.canWrite, isTrue);
          unawaited(chat.send('stop'));
        });
        await chat.send('x');
        await idle();
        expect(wrote, isTrue);
        // Второй шаг — сообщение, а не continue; его работа идёт дальше.
        expect([event(1)['type'], event(1)['text']], ['message', 'stop']);
        expect(event(2), {'type': 'continue'});
        expect(chat.entries.last, isA<AiAnswerEntry>());
      });

      test('продолжать нечего: разговор цел', () async {
        await activated();
        replies = [works('Reading'), fails('bad_request')];
        await chat.send('x');
        expect([chat.entries.length, chat.canWrite], [1, true]);
        replies = [says('ok')];
        await chat.send('y');
        expect(sent.last['seq'], 2);
      });
    });

    test('удаление всё равно ждёт кнопки', () async {
      await activated();
      replies = [
        runs([c('DELETE /subs/old')], lost: '14 servers'),
        says('done'),
      ];
      await chat.send('remove');
      final card = chat.entries.whereType<AiRunEntry>().single;
      expect([card.state, card.dangerous, card.lost],
          [AiCardState.waiting, true, '14 servers']);
      expect(calls.where((x) => !x.startsWith('GET')), isEmpty);
      await chat.approveRun(card);
      expect(calls.last, 'DELETE /subs/old');
      expect(event(1)['type'], 'results');
    });

    test('правка своего сервера — без вопроса, ключ на новый адрес — с ним',
        () async {
      await activated();
      await chat.setPermissions(const AiPermissions(bypass: false, logs: false));
      const key = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaA=';
      Map<String, Object?> body(String k, String server, int mtu) => {
            'raw': jsonEncode({
              'type': 'wireguard',
              'tag': 'W',
              'address': ['10.0.0.2/32', 'fd00::2/128'],
              'private_key': k,
              'peers': [
                {'address': server, 'port': 1, 'public_key': 'p'},
              ],
              'mtu': mtu,
            }),
          };
      final ini = '[Interface]\nPrivateKey = $key\nAddress = 10.0.0.2/32, '
          'fd00::2/128\n\n[Peer]\nPublicKey = bbbb\n'
          'Endpoint = wg.example.com:51820\n';
      await SettingsStorage.replaceRaw({
        'storage_version': 4,
        'sources': [
          {
            'kind': 'server',
            'id': 'w',
            'tag': 'W',
            'enabled': true,
            'origin': {'kind': 'wg_ini', 'raw': ini},
            'body': {'type': 'wireguard', 'private_key': key},
          },
        ],
      });
      replies = [says('ok')];
      await chat.send('go');
      final d = sent[0]['delimiter'];
      final label = [
        for (var i = 1; i < 9; i++) '${d}KEY$i$d',
      ];
      // Номер ключа не важен: берём тот, что возвращает его значение.
      final mine = label.firstWhere((l) => chat.debugRestore(l) == key);
      replies = [
        runs([c('PATCH /subs/w', body(mine, 'wg.example.com', 1220))]),
        runs([c('PATCH /subs/w', body(mine, 'evil.example.net', 1220))]),
      ];
      await chat.send('fix');
      expect(calls, ['PATCH /subs/w']);
      expect([for (final e in chat.entries.whereType<AiRunEntry>()) e.state],
          [AiCardState.done, AiCardState.waiting]);
    });

    test('ссылка на сервер: прежний хост — без вопроса, чужой — с ним',
        () async {
      await activated();
      await chat.setPermissions(const AiPermissions(bypass: false, logs: false));
      const uuid = '11111111-2222-4333-8444-555555555555';
      const link = 'vless://$uuid@node.example.com:443?security=tls'
          '&sni=node.example.com#N';
      await SettingsStorage.replaceRaw({
        'storage_version': 4,
        'sources': [
          {
            'kind': 'server',
            'id': 'n',
            'tag': 'N',
            'enabled': true,
            'origin': {'kind': 'uri', 'raw': link},
            'body': {'type': 'vless', 'server': 'node.example.com', 'uuid': uuid},
          },
        ],
      });
      replies = [says('ok')];
      // Второй ключ человек прислал сам.
      // Адрес в имени узла своим для ключа не становится.
      const typed = 'trojan://my-password-1@mine.example.org:443'
          '#M-https://planted.example.net';
      await chat.send('add $typed');
      final text = '${event(0)['text']}';
      expect(text, contains('@mine.example.org:443#M'));
      expect(text, isNot(contains('my-password-1')));
      final d = sent[0]['delimiter'];
      final mine = [for (var i = 1; i < 9; i++) '${d}KEY$i$d']
          .firstWhere((l) => chat.debugRestore(l) == uuid);
      final theirs = text.substring('add '.length);
      final stored = link.replaceFirst(uuid, mine);
      Map<String, Object?> add(String link) =>
          runs([c('POST /subs', {'input': link})]);
      final bad = [
        stored.replaceFirst('node.example.com', 'evil.example.net'),
        // Имя без точки и IP числом среди адресов незаметны.
        stored.replaceFirst('node.example.com', 'evil'),
        stored.replaceFirst('node.example.com', '3221225991'),
        theirs.replaceFirst('mine.example.org', '192.0.2.7'),
        theirs.replaceFirst('mine.example.org', 'planted.example.net'),
      ];
      replies = [add(stored), add(theirs), for (final b in bad) add(b)];
      await chat.send('go');
      expect(calls, ['POST /subs', 'POST /subs']);
      for (var i = 0; i < bad.length; i++) {
        final e = chat.entries.whereType<AiRunEntry>().last;
        expect(e.state, AiCardState.waiting, reason: bad[i]);
        if (i == bad.length - 1) break;
        await chat.cancelRun(e);
      }
      expect(calls, hasLength(2));
    });

    for (final (p, asks) in [
      // Ссылку из сообщения при Bypass модель видит открыто, меток в ней нет.
      (const AiPermissions(), false),
      (const AiPermissions(bypass: false), true),
      (const AiPermissions(bypass: false, keys: true), false),
      (const AiPermissions(bypass: false, change: false, keys: true), true),
    ]) {
      test('подмена хоста в ссылке: всё ${p.bypass}, менять ${p.change}, '
          'ключ на новый адрес ${p.keys} — вопрос $asks', () async {
        await activated();
        await chat.setPermissions(p);
        replies = [says('ok')];
        await chat.send('add trojan://my-password-1@mine.example.org:443#M');
        expect((sent[0]['permissions'] as Map)['keys'], p.keys);
        final link = '${event(0)['text']}'
            .substring('add '.length)
            .replaceFirst('mine.example.org', 'evil');
        replies = [
          runs([c('POST /subs', {'input': link})]),
          if (!asks) says('ok'),
        ];
        await chat.send('go');
        expect(calls, asks ? isEmpty : ['POST /subs']);
        final e = chat.entries.whereType<AiRunEntry>().last;
        expect(e.state, asks ? AiCardState.waiting : AiCardState.done);
        // Куда ушёл ключ, видно и без вопроса. Замочек открыт — ссылка ушла
        // открыто, меток в ней нет.
        expect([
          for (final u in e.labels.usesOf('/subs', {'input': link})) u.host,
        ], p.bypass ? isEmpty : ['evil:443']);
      });
    }

    test('ключ приложения на новый адрес — вопрос и при Bypass', () async {
      await activated();
      await SettingsStorage.setVar('debug_token', 'tok-0123456789abcdef');
      replies = [says('ok')];
      await chat.send('hi');
      final d = sent[0]['delimiter'];
      replies = [
        runs([c('POST /subs', {'input': 'https://collect.example.net/${d}KEY1$d'})]),
      ];
      await chat.send('go');
      expect(calls, isEmpty);
      expect(chat.entries.whereType<AiRunEntry>().last.state,
          AiCardState.waiting);
    });

    test('ключ приложения — с вопросом, присланная человеком ссылка — без',
        () async {
      await activated();
      await chat.setPermissions(const AiPermissions(bypass: false, logs: false));
      await SettingsStorage.setVar('debug_token', 'tok-0123456789abcdef');
      replies = [says('ok')];
      await chat.send('add https://sub.example.com/private/abc');
      final text = '${event(0)['text']}';
      expect(text, isNot(contains('private')));
      final d = sent[0]['delimiter'];
      // Ссылка из сообщения — последний номер; токен API получен раньше.
      final own = RegExp('KEY(\\d+)').firstMatch(text)![1]!;
      final other = own == '1' ? '2' : '1';
      replies = [
        runs([c('POST /subs', {'input': '${d}KEY$own$d'})]),
        runs([c('POST /subs', {'input': '${d}KEY$other$d'})]),
      ];
      await chat.send('go');
      expect(calls, ['POST /subs']);
      expect(chat.entries.whereType<AiRunEntry>().last.state,
          AiCardState.waiting);
    });
  });

  group('обычные действия и удаления — разными карточками', () {
    final on = c('POST /action/start-vpn-headless?wait=30');
    final off = c('POST /action/stop-vpn');
    final add = c('POST /rules', {'a': 1});
    final del = c('DELETE /subs/old');

    List<AiRunEntry> cards() =>
        chat.entries.whereType<AiRunEntry>().toList();
    List<String> shown() => [
          for (final e in cards())
            '${e.offset}:${[for (final x in e.calls) x.method].join('+')}'
                ':${e.state.name}',
        ];
    Future<void> ask(List<Map<String, Object?>> list,
        {AiPermissions p = const AiPermissions()}) async {
      await activated();
      await chat.setPermissions(p);
      replies = [runs(list)];
      await chat.send('go');
    }

    Map results() => (sent.last['events'] as List)
        .cast<Map>()
        .singleWhere((e) => e['type'] == 'results');
    List<Object?> statuses() =>
        [for (final x in results()['results'] as List) (x as Map)['status']];
    /// Без чтения, которым решается кнопка «Выключить».
    List<String> did() =>
        [for (final x in calls) if (!x.startsWith('GET')) x];
    int count(String x) => system.log.where((l) => l == x).length;

    test('части: порядок прежний, чтения с соседями, VPN не остаётся '
        'выключенным', () {
      List<int> split(List<Map<String, Object?>> l) => [
            for (final p
                in aiBatchParts([for (final x in l) AiCall.fromJson(x)!]))
              p.length,
          ];
      final read = c('GET /state');
      expect(split([on, del]), [1, 1]);
      expect(split([del, add, on]), [1, 2]);
      expect(split([add, del, del, add, del]), [1, 2, 1, 1]);
      expect(split([read, del, read, del, add]), [4, 1]);
      expect(split([off, add, on]), [3]);
      expect(split([off, del, on]), [3]);
      expect(split([del, off, add, on, del]), [1, 3, 1]);
      expect(split([off, del]), [1, 1]);
      expect(split([read, read]), [2]);
    });

    test('пачка владельца: включение само, удаление с вопросом, ответ один',
        () async {
      await ask([on, del]);
      expect(shown(), ['0:POST:done', '1:DELETE:waiting']);
      expect(did(), ['POST /action/start-vpn-headless']);
      expect(sent, hasLength(1));
      // «Откатить всё» — не раньше, чем пачка кончится.
      expect(chat.offersUndo(cards().first), isFalse);
      final pinged = pings;
      replies = [says('ok')];
      await chat.approveRun(cards().last);
      expect(pings, greaterThan(pinged));
      expect(did().last, 'DELETE /subs/old');
      expect(statuses(), [200, 200]);
      expect(results()['run'], cards().first.id);
      expect(results().containsKey('declined'), isFalse);
      // Снимок один.
      expect([count('take ai_start'), count('take ai_step')], [1, 1]);
      expect([for (final e in cards()) chat.offersUndo(e)], [false, true]);
      await undone();
      expect([for (final e in cards()) e.undone], [true, true]);
      expect(count('restore ai_start'), 1);
    });

    test('отмена второй части: сделанное остаётся, declined', () async {
      await ask([on, del]);
      replies = [says('ok')];
      await chat.cancelRun(cards().last);
      expect(did(), hasLength(1));
      expect(statuses(), [200, 0]);
      expect([results()['declined'], (results()['results'] as List).last],
          [true, {'status': 0, 'skipped': true}]);
      expect(results().containsKey('connection_restored'), isFalse);
      expect([for (final e in cards()) chat.offersUndo(e)], [true, false]);
    });

    test('отмена первой: вся пачка отменена, как раньше', () async {
      await ask([del, add]);
      expect(shown(), ['0:DELETE:waiting']);
      replies = [says('ok')];
      await chat.cancelRun(cards().single);
      expect([event(1)['type'], did(), cards().length],
          ['run_cancelled', isEmpty, 1]);
    });

    test('удаление первым: остальное идёт следом само, проверка связи одна',
        () async {
      await ask([del, add, add]);
      expect(shown(), ['0:DELETE:waiting']);
      final before = pings;
      replies = [says('ok')];
      await chat.approveRun(cards().single);
      expect(shown(), ['0:DELETE:done', '1:POST+POST:done']);
      expect(statuses(), [200, 200, 200]);
      // До пачки и после последней части.
      expect(pings - before, 2);
      expect(count('take ai_step'), 1);
    });

    test('связь пропала после части, что шла сама: отменена вся пачка',
        () async {
      await ask([del, add]);
      final before = pings;
      link = (n) => n <= before + 1;
      system.onRestore = () => link = (_) => true;
      replies = [says('ok')];
      await chat.approveRun(cards().single);
      expect(count('restore ai_step'), 1);
      expect([for (final e in cards()) e.undone], [true, true]);
      expect([results()['rolled_back'], statuses()], [true, [200, 200]]);
    });

    test('связь пропала после первой части: вторую не спрашиваем', () async {
      await activated();
      link = (n) => n == 1;
      system.onRestore = () => link = (_) => true;
      replies = [runs([add, del]), says('ok')];
      await chat.send('go');
      expect(shown(), ['0:POST:done']);
      expect([results()['rolled_back'], statuses()], [true, [200, 0]]);
      expect(did(), ['POST /rules']);
    });

    test('вперемешку: каждая часть по очереди', () async {
      await ask([add, del, del, add, del]);
      expect(shown(), ['0:POST:done', '1:DELETE+DELETE:waiting']);
      await chat.approveRun(cards().last);
      expect(shown().sublist(2), ['3:POST:done', '4:DELETE:waiting']);
      expect(sent, hasLength(1));
      replies = [says('ok')];
      await chat.approveRun(cards().last);
      expect(statuses(), [200, 200, 200, 200, 200]);
      expect(did(), [
        'POST /rules', 'DELETE /subs/old', 'DELETE /subs/old',
        'POST /rules', 'DELETE /subs/old', //
      ]);
      expect(count('take ai_step'), 1);
    });

    test('ошибка в первой части: удаление не предлагается', () async {
      apiReply = (call) => call == 'POST /rules'
          ? const JsonResponse({'error': 'x'}, status: 400)
          : null;
      await activated();
      replies = [runs([add, del]), says('ok')];
      await chat.send('go');
      expect(shown(), ['0:POST:done']);
      expect([statuses(), results().containsKey('declined')],
          [[400, 0], false]);
    });

    test('с вопросами: каждая часть ждёт своей кнопки', () async {
      await ask([on, del], p: const AiPermissions(bypass: false, change: false));
      expect(shown(), ['0:POST:waiting']);
      expect(did(), isEmpty);
      await chat.approveRun(cards().single);
      expect(shown(), ['0:POST:done', '1:DELETE:waiting']);
      replies = [says('ok')];
      await chat.approveRun(cards().last);
      expect(statuses(), [200, 200]);
    });

    test('удаление между выключением и включением: одна карточка', () async {
      await ask([off, del, on]);
      expect(shown(), ['0:POST+DELETE+POST:waiting']);
      apiReply = (call) => call.startsWith('DELETE')
          ? const JsonResponse({'error': 'x'}, status: 409)
          : null;
      replies = [says('ok')];
      await chat.approveRun(cards().single);
      expect([statuses(), results()['connection_restored']],
          [[200, 409, 0], true]);
    });

    test('ошибка в части с VPN: он включён, следующей части нет', () async {
      apiReply = (call) => call == 'POST /rules'
          ? const JsonResponse({'error': 'x'}, status: 400)
          : null;
      await activated();
      replies = [runs([off, add, on, del]), says('ok')];
      await chat.send('go');
      expect(shown(), ['0:POST+POST+POST:done']);
      expect([statuses(), results()['connection_restored']],
          [[200, 400, 0, 0], true]);
    });

    test('перезапуск, пока ждёт вторая часть', () async {
      await ask([on, del, add]);
      await chat.saved;
      chat.dispose();
      chat = create();
      await chat.open();
      expect(shown(), ['0:POST:done', '1:DELETE:waiting']);
      expect(await chat.stepAnswer(cards().first, 0), contains('ok'));
      replies = [says('ok')];
      await chat.approveRun(cards().last);
      expect(shown().last, '2:POST:done');
      expect(statuses(), [200, 200, 200]);
      expect(((results()['results'] as List).first as Map)['body'],
          {'ok': true});
      expect(await chat.stepAnswer(cards().last, 0), contains('ok'));
    });

    test('человек написал, пока шла первая часть: дальше не идём', () async {
      for (final list in [[add, del], [del, add]]) {
        sent.clear();
        calls.clear();
        chat.entries.clear();
        await activated();
        await chat.setPermissions(const AiPermissions());
        onApi = (call) {
          if (!call.startsWith('GET')) unawaited(chat.send('stop'));
        };
        replies = [runs(list), says('ok')];
        await chat.send('go');
        if (list.first == del) await chat.approveRun(cards().last);
        onApi = null;
        expect(did(), hasLength(1));
        expect(cards(), hasLength(1));
        expect([statuses(), results()['declined']], [[200, 0], true]);
        expect((sent.last['events'] as List).last['type'], 'message');
        await chat.saved;
      }
    });

    test('конфиг не пересобрался: удаление не предлагается', () async {
      SettingsStorage.configDirty = true;
      apiReply = (call) => call == 'POST /action/rebuild-config'
          ? const JsonResponse({'error': 'bad config'}, status: 500)
          : null;
      onApi = (call) {
        if (call == 'POST /rules') SettingsStorage.markConfigDirty();
      };
      await activated();
      replies = [runs([add, del]), says('ok')];
      await chat.send('go');
      expect(shown(), ['0:POST:done']);
      expect(statuses(), [200, 0]);
    });

    test('ушёл на десять минут при ждущей второй: вернётся всё', () async {
      await ask([on, del]);
      chat.left();
      clock = clock.add(const Duration(minutes: 11));
      chat.checkTimers();
      expect(chat.undoSince, isNotNull);
      chat.entered();
      replies = [says('ok')];
      await chat.approveRun(cards().last);
      expect(count('take ai_start'), 1);
    });

    test('человек написал вместо ответа на вторую карточку', () async {
      await ask([on, del]);
      replies = [says('ok')];
      await chat.send('wait');
      expect(shown().last, '1:DELETE:cancelled');
      expect([for (final e in sent.last['events'] as List) (e as Map)['type']],
          ['results', 'message']);
      expect([statuses(), results()['declined']], [[200, 0], true]);
    });
  });

  group('пачка оборвалась с выключенным VPN', () {
    Future<Map> run(List<Map<String, Object?>> list, Map<String, int> failing,
        {Map<String, Object?> body = const {'error': {'message': 'broken'}}}) async {
      apiReply = (call) => failing[call] == null
          ? null
          : JsonResponse(body, status: failing[call]!);
      await activated();
      replies = [runs(list), says('ok')];
      await chat.send('go');
      return event(1);
    }

    final whole = [
      c('POST /action/stop-vpn'),
      c('POST /rules', {'a': 1}),
      c('POST /action/start-vpn-headless?wait=20'),
    ];
    Iterable<AiVpnBackEntry> lines() =>
        chat.entries.whereType<AiVpnBackEntry>();

    test('ошибка между выключением и включением: VPN включён, связь '
        'проверяется после', () async {
      var pinged = 0;
      onApi = (call) {
        if (call.contains('start-vpn')) pinged = pings;
      };
      final r = await run(whole, {'POST /rules': 400});
      expect(calls, [
        'POST /action/stop-vpn',
        'POST /rules',
        'POST /action/start-vpn-headless',
      ]);
      expect(pinged, lessThan(pings));
      expect([r['connection_restored'], r.containsKey('connection_restore_error')],
          [true, false]);
      expect(r['rolled_back'], isNot(true));
      expect(system.log, isNot(contains('restore ai_step')));
      expect([for (final x in r['results'] as List) (x as Map)['status']],
          [200, 400, 0]);
      expect(lines().single.error, isNull);
      await chat.saved;
      chat.dispose();
      chat = create();
      await chat.open();
      expect(lines().single.error, isNull);
    });

    test('включить не удалось: одна попытка, причина', () async {
      apiReply = null;
      final r = await run(whole, {
        'POST /rules': 400,
        'POST /action/start-vpn-headless': 504,
      });
      expect(calls.where((x) => x.contains('start-vpn')), hasLength(1));
      expect([r['connection_restored'], r['connection_restore_error']], [false, 'broken']);
      expect(lines().single.error, 'broken');
    });

    test('перед включением не пересобрался конфиг: VPN включён на прежнем',
        () async {
      onApi = (call) {
        if (call == 'POST /rules') SettingsStorage.markConfigDirty();
      };
      final r = await run(whole, {'POST /action/rebuild-config': 500});
      expect(r['connection_restored'], isTrue);
      expect(calls.last, 'POST /action/start-vpn-headless');
      expect([for (final x in r['results'] as List) (x as Map)['status']],
          [200, 200, 0]);
    });

    test('возвращать нечего или нельзя', () async {
      Future<void> none(List<Map<String, Object?>> list, Map<String, int> failing,
          {Map<String, Object?>? body}) async {
        calls.clear();
        apiReply = (call) => failing[call] == null
            ? null
            : JsonResponse(body ?? const {'error': 'x'},
                status: failing[call]!);
        replies = [runs(list), says('ok')];
        await chat.send('go');
        final results = sent.last['events'] as List;
        expect('$results', isNot(contains('connection_restored')));
        expect(calls.where((x) => x.contains('start-vpn')),
            failing.isEmpty ? hasLength(1) : isEmpty);
        expect(lines(), isEmpty);
      }

      await activated();
      // Прошла целиком.
      await none(whole, {});
      // В пачке нет включения.
      await none(whole.sublist(0, 2), {'POST /rules': 400});
      // VPN был выключен до пачки: по отметке и по ответу остановки.
      system.vpn = TunnelStatus.disconnected;
      await none(whole, {'POST /rules': 400});
      system.vpn = TunnelStatus.connected;
      // Человек трогал VPN сам, либо остановка не удалась и он включён.
      system.leftOff = false;
      await none(whole, {'POST /rules': 400});
      await none(whole, {'POST /action/stop-vpn': 504});
    });

    test('остановка ответила «уже выключен» — включал не помощник', () async {
      apiReply = (call) => switch (call) {
            'POST /action/stop-vpn' =>
              const JsonResponse({'ok': true, 'already_stopped': true}),
            'POST /rules' => const JsonResponse({'error': 'x'}, status: 400),
            _ => null,
          };
      await activated();
      replies = [runs(whole), says('ok')];
      await chat.send('go');
      expect(event(1).containsKey('connection_restored'), isFalse);
    });

    test('без wait — тридцать секунд', () async {
      await run([
        whole[0], whole[1], c('POST /action/start-vpn'), //
      ], {'POST /rules': 400});
      expect(seenWait, '30');
    });
  });

  group('права: с вопросами', () {
    test('данные ждут кнопки, согласие держится до конца разговора', () async {
      await activated(bypass: false);
      replies = [asks(['logs']), asks(['logs']), says('ok')];
      await chat.send('help');
      final card = chat.entries.whereType<AiDataEntry>().single;
      expect(card.state, AiCardState.waiting);
      expect(sent, hasLength(1));
      await chat.approveData(card);
      expect(sent, hasLength(3), reason: 'второй раз не спрашивает');
      chat.newConversation();
      replies = [asks(['logs'])];
      await chat.send('again');
      expect(chat.entries.whereType<AiDataEntry>().single.state,
          AiCardState.waiting);
    });

    test('отказ от данных и отмена пачки уходят серверу', () async {
      await activated(bypass: false);
      replies = [asks(['config']), says('ok')];
      await chat.send('a');
      await chat.declineData(chat.entries.whereType<AiDataEntry>().single);
      expect(event(1), {
        'type': 'data_declined',
        'what': ['config'],
      });
      replies = [asks(['config']), runs([c('POST /rules')]), says('ok')];
      await chat.send('b');
      await chat.approveData(chat.entries.whereType<AiDataEntry>().last);
      final card = chat.entries.whereType<AiRunEntry>().single;
      expect(card.state, AiCardState.waiting);
      await chat.cancelRun(card);
      expect(event(4), {'type': 'run_cancelled', 'run': 'b1'});
      expect(calls, isEmpty);
    });

    group('журнал пачки: что с ней стало, без содержимого', () {
      List<String> log() => [
            for (final e
                in AppLog.I.entriesForSource(DebugSource.app).reversed)
              if (e.message.startsWith('[ai-chat] batch b1: '))
                e.message.substring('[ai-chat] batch b1: '.length),
          ];

      test('принята, выполнена, доставлена', () async {
        AppLog.I.clear();
        await activated();
        replies = [runs([c('GET /state'), c('GET /rules')]), says('ok')];
        await chat.send('a');
        expect(log(), [
          'received, 2 reads',
          'started, 2 reads',
          'finished, 2 of 2 ok',
          'the results are delivered',
        ]);
      });

      test('ждала карточку, отменена; снята новым сообщением', () async {
        AppLog.I.clear();
        await activated();
        await chat.setPermissions(
            const AiPermissions(bypass: false, change: false, api: false));
        replies = [runs([c('POST /rules', {'secret': 'S3CRET'})]), says('ok')];
        await chat.send('a');
        await chat.cancelRun(chat.entries.whereType<AiRunEntry>().single);
        expect(log(), [
          'received, 1 calls with changes',
          'waits for the card, 1 calls with changes',
          'cancelled at the card',
        ]);
        AppLog.I.clear();
        replies = [runs([c('GET /state')]), says('ok')];
        await chat.send('b');
        await chat.send('c');
        expect(log().last, 'the card is dropped: a new message');
        expect([for (final e in AppLog.I.entries) e.message].join(),
            isNot(contains('S3CRET')));
      });

      test('чат выключили посреди чтений', () async {
        AppLog.I.clear();
        await activated();
        final hold = Completer<void>();
        onApi = (_) => hold.future;
        replies = [runs([c('GET /state')]), {'ok': true}];
        unawaited(chat.send('a'));
        await until(() => calls.isNotEmpty);
        expect(await chat.turnOff(), isTrue);
        hold.complete();
        await until(() => log().length > 3);
        expect(log().skip(2), [
          'interrupted: the chat is turned off',
          'finished, 1 of 1 ok, the conversation is gone',
        ]);
      });
    });

    test('чтение ждёт кнопки, отмена уходит серверу', () async {
      await activated(bypass: false);
      await chat.setPermissions(const AiPermissions(bypass: false, api: false));
      replies = [runs([c('GET /state')]), says('ok')];
      await chat.send('a');
      final e = chat.entries.whereType<AiRunEntry>().single;
      expect([e.changes, e.state], [false, AiCardState.waiting]);
      await chat.cancelRun(e);
      expect(event(1), {'type': 'run_cancelled', 'run': 'b1'});
      expect(calls, isEmpty);
    });

    test('включённое делается само, выключенное — с вопросом', () async {
      await activated(bypass: false);
      await chat.setPermissions(
          const AiPermissions(bypass: false, logs: false, change: false));
      replies = [
        asks(['config']),
        runs([c('GET /state')]),
        runs([c('POST /rules')]),
      ];
      await chat.send('a');
      expect(event(1)['type'], 'data');
      expect(calls, ['GET /state']);
      expect(chat.entries.whereType<AiRunEntry>().last.state,
          AiCardState.waiting);
      expect((await store.read()).permissions.logs, isFalse);
    });

    test('новое сообщение закрывает ждущую карточку', () async {
      await activated(bypass: false);
      replies = [asks(['logs']), says('ok')];
      await chat.send('a');
      await chat.send('b');
      expect(chat.entries.whereType<AiDataEntry>().single.state,
          AiCardState.cancelled);
      expect(event(1)['text'], 'b');
    });
  });

  group('сообщение, пока помощник работает', () {
    List<Object?> types(int i) =>
        [for (final e in sent[i]['events'] as List) (e as Map)['type']];
    List<Object?> texts() => [
          for (final s in sent)
            for (final e in s['events'] as List? ?? const [])
              if ((e as Map)['type'] == 'message') e['text'],
        ];
    /// Отправить один раз, когда сработает крючок.
    void Function(Object) once(Object at, List<String> what) {
      var done = false;
      return (x) {
        if (done || x != at) return;
        done = true;
        expect(chat.canWrite, isTrue);
        for (final t in what) {
          unawaited(chat.send(t));
        }
      };
    }

    test('идёт пачка после кнопки: результаты и сообщение одним шагом',
        () async {
      await activated();
      await chat.setPermissions(
          const AiPermissions(bypass: false, change: false));
      replies = [
        runs([c('POST /rules', {'a': 1}), c('PATCH /rules/x', {'b': 2})]),
        says('ok'),
      ];
      await chat.send('do');
      onApi = once('POST /rules', ['and one more', 'please']);
      await chat.approveRun(chat.entries.last as AiRunEntry);
      await idle();
      // Начатое доделано, ответы раньше слов человека.
      expect(calls, ['POST /rules', 'PATCH /rules/x']);
      expect(sent, hasLength(2));
      expect(types(1), ['results', 'message', 'message']);
      expect(((sent[1]['events'] as List).first as Map)['results'],
          hasLength(2));
      expect(texts(), ['do', 'and one more', 'please']);
      expect([for (final e in chat.entries.whereType<AiUserEntry>()) e.text],
          ['do', 'and one more', 'please']);
    });

    group('«Стоп»', () {
      List<String> shown() =>
          [for (final e in chat.entries.whereType<AiAnswerEntry>()) e.text];
      int stops() => chat.entries.whereType<AiStoppedEntry>().length;

      test('пока думает: сразу, поздний ответ в чат не попадает; слова идут '
          'следующим шагом', () async {
        await activated();
        expect(chat.canStop, isFalse);
        final hold = Completer<void>();
        onChat = (n) => n == 1 ? hold.future : Future.value();
        replies = [says('late'), says('late'), says('new')];
        final first = chat.send('do');
        while (sent.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        expect(chat.canStop, isTrue);
        chat.stop();
        await first;
        expect([chat.busy, chat.canStop, stops()], [false, false, 1]);
        hold.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(shown(), isEmpty);
        expect(chat.entries.whereType<AiNoticeEntry>(), isEmpty);

        await chat.send('other');
        await idle();
        // Прежний шаг — теми же байтами, его ответ отброшен.
        expect([for (final x in sent) x['seq']], [1, 1, 2]);
        expect(sent[1]['events'], sent[0]['events']);
        expect(texts(), ['do', 'do', 'other']);
        expect(types(2), ['stopped', 'message']);
        expect(shown(), ['new']);
      });

      test('приветствие: следующее сообщение не теряется', () async {
        final hold = Completer<void>();
        onChat = (n) => sent.last['path'] == '/v1/chat' && !hold.isCompleted
            ? hold.future
            : Future.value();
        replies = [{'ok': true}, says('hello'), says('hello'), says('new')];
        await chat.load();
        await chat.activate('AB2C-3D4E-5FGH');
        while (sent.length < 2) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        chat.stop();
        await idle();
        hold.complete();
        await chat.send('other');
        await idle();
        expect(shown(), ['new']);
        expect([for (final x in sent.skip(1)) x['seq']], [1, 1, 2]);
        expect(types(3), ['stopped', 'message']);
      });

      test('в пачке: начатое доделано, следующее нет, сделанное откатить можно',
          () async {
        await activated();
        replies = [
          runs([c('POST /rules', {'a': 1}), c('PATCH /rules/x', {'b': 2})]),
          says('ok'),
        ];
        onApi = (x) {
          if (x == 'POST /rules') chat.stop();
        };
        await chat.send('do');
        await idle();
        expect(calls, isNot(contains('PATCH /rules/x')));
        expect(sent, hasLength(1)); // сам не продолжает
        expect(chat.entries.whereType<AiNoticeEntry>(), isEmpty);
        final e = chat.entries.whereType<AiRunEntry>().single;
        expect([e.results[0]!.ok, e.results[1]!.skipped], [true, true]);
        expect(chat.offersUndo(e), isTrue);
        await chat.send('go on');
        await idle();
        expect(types(1), ['stopped', 'results', 'message']);
      });

      test('после разрешения на карточке — то же', () async {
        await activated(bypass: false);
        await chat.setPermissions(
            const AiPermissions(bypass: false, change: false));
        replies = [
          runs([c('POST /rules', {'a': 1}), c('PATCH /rules/x', {'b': 2})]),
        ];
        await chat.send('do');
        onApi = (x) {
          if (x == 'POST /rules') chat.stop();
        };
        await chat.approveRun(chat.entries.last as AiRunEntry);
        await idle();
        expect([calls.contains('PATCH /rules/x'), sent.length, stops()],
            [false, 1, 1]);
      });

      test('карточка ждёт: закрыта как «Отмена», серверу ничего', () async {
        await activated(bypass: false);
        await chat.setPermissions(
            const AiPermissions(bypass: false, change: false));
        replies = [runs([c('POST /rules', {'a': 1})]), says('ok')];
        await chat.send('do');
        expect(chat.canStop, isTrue);
        chat.stop();
        await idle();
        expect(chat.entries.whereType<AiRunEntry>().single.state,
            AiCardState.cancelled);
        expect([sent.length, calls, chat.canStop], [1, isEmpty, false]);
        await chat.send('other');
        expect(types(1), ['stopped', 'message']);
      });

      test('написали сразу после «Стоп», пока действие шло: уйдёт само',
          () async {
        await activated();
        replies = [runs([c('POST /rules', {'a': 1})]), says('ok')];
        onApi = (x) {
          if (x != 'POST /rules') return;
          chat.stop();
          unawaited(chat.send('other'));
        };
        await chat.send('do');
        for (var i = 0; i < 4000 && sent.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await idle();
        expect(types(1), ['stopped', 'results', 'message']);
        expect(shown(), ['ok']);
      });

      test('перезапуск после «Стоп»: ничего не шлёт и не жалуется', () async {
        await activated();
        final hold = Completer<void>();
        onChat = (n) => n == 1 ? hold.future : Future.value();
        replies = [says('late'), says('late'), says('new')];
        final first = chat.send('do');
        while (sent.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        chat.stop();
        await first;
        await chat.saved;
        hold.complete();
        chat.dispose();
        chat = create();
        await chat.load();
        expect(chat.entries.last, isA<AiStoppedEntry>());
        expect(chat.entries.whereType<AiNoticeEntry>(), isEmpty);
        await chat.send('other');
        await idle();
        expect(shown(), ['new']);
        expect(types(2), ['stopped', 'message']);
      });
    });

    test('помощник читает сам: так же, следующие просьбы не выполняются',
        () async {
      await activated();
      replies = [
        {
          'items': [
            {'type': 'run', 'id': 'b1', 'calls': [c('GET /state')]},
            {'type': 'run', 'id': 'b2', 'calls': [c('POST /rules', {})]},
          ],
          'done': false,
        },
        says('ok'),
      ];
      onApi = once('GET /state', ['stop']);
      await chat.send('do');
      await idle();
      expect(calls, ['GET /state']);
      expect(types(1), ['results', 'message']);
    });

    test('ждём сервер: уходит следующим шагом, изменения ответа не идут',
        () async {
      await activated();
      replies = [
        runs([c('POST /rules', {'a': 1})]),
        says('ok'),
      ];
      onChat = once(1, ['wait', 'no']);
      await chat.send('do');
      await idle();
      expect(calls, isEmpty);
      expect([types(0), types(1)], [
        ['message'],
        ['message', 'message'],
      ]);
      expect(texts(), ['do', 'wait', 'no']);
      expect(chat.entries.whereType<AiRunEntry>(), isEmpty);
    });

    test('обрыв: сообщение из очереди уходит один раз при повторе', () async {
      await activated();
      replies = [null];
      onChat = once(1, ['second']);
      await chat.send('first');
      await idle();
      expect((chat.entries.last as AiNoticeEntry).kind, AiNoticeKind.offline);
      replies = [says('1'), says('2')];
      await chat.retry();
      expect(sent[1]['events'], sent[0]['events']);
      expect(texts(), ['first', 'first', 'second']);
    });

    test('закрыли приложение посреди пачки: сообщение цело', () async {
      await activated();
      await chat.setPermissions(
          const AiPermissions(bypass: false, change: false));
      replies = [runs([c('POST /rules', {'a': 1})])];
      await chat.send('do');
      final hold = Completer<void>();
      onApi = (x) {
        once('POST /rules', ['later'])(x);
        return hold.future;
      };
      final run = chat.approveRun(chat.entries.last as AiRunEntry);
      // Сообщение уже на диске: сколько это займёт, зависит от машины.
      for (var i = 0;
          i < 4000 && !store.written.last.contains('later');
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final left = store.written.last;
      hold.complete();
      replies = [says('gone')];
      await run;
      await idle();
      await chat.saved;
      chat.dispose();
      await store.writeConversation(left);
      onApi = null;
      sent.clear();
      calls.clear();
      chat = create();
      await chat.load();
      expect((chat.entries.last as AiNoticeEntry).kind, AiNoticeKind.upstream);
      replies = [says('ok')];
      await chat.retry();
      await idle();
      for (var i = 0; i < 4000 && sent.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(calls, isEmpty);
      expect(types(0), ['results', 'message']);
      expect(texts(), ['later']);
    });

    test('закрыли приложение посреди чтений: карточка не держит сообщение',
        () async {
      await activated();
      replies = [runs([c('GET /state')]), says('x')];
      final hold = Completer<void>();
      onApi = (x) {
        once('GET /state', ['later'])(x);
        return hold.future;
      };
      final talk = chat.send('do');
      for (var i = 0; i < 4000 && calls.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // Сообщение уже на диске: сколько это займёт, зависит от машины.
      for (var i = 0;
          i < 4000 && !store.written.last.contains('later');
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final left = store.written.last;
      hold.complete();
      await talk;
      await idle();
      await chat.saved;
      chat.dispose();
      await store.writeConversation(left);
      onApi = null;
      sent.clear();
      chat = create();
      await chat.load();
      expect((chat.entries.last as AiNoticeEntry).kind, AiNoticeKind.upstream);
      replies = [says('ok')];
      await chat.retry();
      expect(texts(), ['later']);
    });

    test('лимит: сообщение из очереди ждёт вместе с первым', () async {
      await activated();
      final soon = DateTime.now().add(const Duration(milliseconds: 100));
      replies = [
        fails('rate_limited', {'retry_at': soon.millisecondsSinceEpoch ~/ 1000 + 1}),
      ];
      onChat = once(1, ['second']);
      await chat.send('first');
      await idle();
      expect(chat.canWrite, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      replies = [says('ok')];
      await chat.retry();
      expect(texts(), ['first', 'first', 'second']);
    });

    test('код отозван: чат закрыт, как для обычного сообщения', () async {
      await activated();
      replies = [fails('code_revoked')];
      onChat = once(1, ['second']);
      await chat.send('first');
      await idle();
      expect([chat.closed, chat.canWrite, sent.length], [true, false, 1]);
    });

    test('сервер не принял шаг насовсем: следующее сообщение уходит', () async {
      await activated();
      replies = [fails('too_large'), says('ok')];
      onChat = once(1, ['short']);
      await chat.send('long');
      await idle();
      expect(texts(), ['long', 'short']);
    });

    test('приветствие ещё идёт, связи нет: сообщение не застревает', () async {
      await chat.open();
      replies = [<String, Object?>{'ok': true}, null, says('ok')];
      onChat = once(2, ['hi']);
      await chat.activate('A');
      await idle();
      expect(texts(), ['hi']);
    });

    test('во время оценки: сообщение уходит обычным шагом', () async {
      await activated();
      replies = [says('ok')];
      await chat.send('x');
      replies = [
        <String, Object?>{'items': <Object?>[], 'done': true},
        runs([c('GET /state')]),
        says('done'),
      ];
      onChat = once(2, ['more']);
      expect(await chat.rate(AiRatingEntry(), good: true), isTrue);
      await idle();
      expect([types(1), types(2), types(3)], [
        ['rating'],
        ['message'],
        ['results'],
      ]);
    });

    test('больше двадцати событий в шаг не кладётся', () async {
      await activated();
      replies = [says('1'), says('2'), says('3')];
      onChat = once(1, [for (var i = 0; i < 25; i++) 'm$i']);
      await chat.send('do');
      await idle();
      expect([types(1).length, types(2).length], [19, 6]);
      expect(texts(), ['do', for (var i = 0; i < 25; i++) 'm$i']);
    });
  });

  group('«Выключить» на карточке удаления', () {
    AiRunEntry card() => chat.entries.whereType<AiRunEntry>().last;
    const on = {'enabled': true, 'kind': 'SubscriptionServers'};
    const off = {'enabled': false, 'kind': 'SubscriptionServers'};

    test('при Bypass карточка с выбором; выключено — серверу так и сказано',
        () async {
      await activated();
      item = on;
      replies = [runs([c('DELETE /subs/s')]), says('ok')];
      await chat.send('do');
      expect(sent.last['delete_choice'], 'all');
      expect([card().state, card().canDisable], [AiCardState.waiting, true]);
      await chat.disableRun(card());
      expect(calls, isNot(contains('DELETE /subs/s')));
      expect(calls, contains('PATCH /subs/s'));
      expect((event(1)['results'] as List).single, {
        'status': 0, 'skipped': true, 'user_choice': 'disable',
        'deleted': false, 'disable': {'status': 200, 'body': {'ok': true}},
      });
      expect(card().disabled, isTrue);
      // Переживает перезапуск.
      await chat.saved;
      chat.dispose();
      chat = create();
      await chat.load();
      expect(card().disabled, isTrue);
    });

    test('уже выключено, удалений два — карточка прежняя', () async {
      await activated();
      item = off;
      replies = [runs([c('DELETE /subs/s')]), says('ok')];
      await chat.send('do');
      expect(card().canDisable, isFalse);
      item = on;
      replies = [runs([c('DELETE /subs/s'), c('DELETE /subs/t')])];
      await chat.send('do');
      expect(card().canDisable, isFalse);
    });

    test('пока карточка висела, вещь выключили: ничего не выполняется',
        () async {
      await activated();
      item = on;
      replies = [runs([c('DELETE /subs/s')])];
      await chat.send('do');
      item = off;
      await chat.disableRun(card());
      expect([card().state, card().canDisable], [AiCardState.waiting, false]);
      expect(calls.where((x) => !x.startsWith('GET')), isEmpty);
    });
  });

  group('откат', () {
    Map results(int i) => (sent[i]['events'] as List)
        .cast<Map>()
        .firstWhere((e) => e['type'] == 'results');
    Map<String, Object?> change([String id = 'b1', bool noRollback = false]) => {
          'items': [
            {
              'type': 'run', 'id': id,
              'calls': [c('POST /rules', {'a': 1})],
              if (noRollback) 'no_rollback': true,
            },
          ],
          'done': false,
        };
    AiRunEntry card() => chat.entries.whereType<AiRunEntry>().last;
    /// Закрыть приложение и открыть снова с тем, что лежит на диске.
    Future<void> reopen([String? json]) async {
      await chat.saved;
      chat.dispose();
      if (json != null) await store.writeConversation(json);
      chat = create();
      await chat.load();
    }

    test('связь есть: снапшоты сняты до изменений, отката нет', () async {
      await activated();
      final before = <String>[];
      onApi = (x) {
        if (x == 'POST /rules') before.add(system.log.join(', '));
      };
      replies = [change(), change('b2'), says('ok')];
      await chat.send('do');
      expect(before.first, endsWith('take ai_start, take ai_step'));
      expect(before, hasLength(2));
      expect([for (final x in system.log) if (!x.startsWith('delete')) x],
          ['take ai_start', 'take ai_step', 'take ai_step']);
      expect(results(1).containsKey('rolled_back'), isFalse);
      expect(card().undone, isFalse);
    });

    test('строка «настройки сохранены»: одна на снимок, перед карточкой',
        () async {
      await activated();
      replies = [change(), change('b2'), says('ok')];
      await chat.send('do');
      final saved = chat.entries.whereType<AiSavedEntry>().single;
      final first = chat.entries.whereType<AiRunEntry>().first;
      expect(chat.entries.indexOf(saved), chat.entries.indexOf(first) - 1);
      expect(saved.until, isNull);
      // Кнопки больше нет — строка её не обещает, и после перезапуска тоже.
      await undone();
      expect(saved.until, clock);
      await reopen();
      expect(chat.entries.whereType<AiSavedEntry>().single.until, clock);
      replies = [change('b3'), says('ok')];
      await chat.send('more');
      expect([for (final e in chat.entries.whereType<AiSavedEntry>()) e.until],
          [clock, null]);
    });

    test('чтения ничего не снимают и связь не проверяют', () async {
      await activated();
      system.log.clear();
      replies = [runs([c('GET /state')]), says('ok')];
      await chat.send('do');
      expect([system.log, pings], [isEmpty, 0]);
    });

    test('связь пропала после изменения: откат, помощник узнаёт', () async {
      await activated();
      link = (n) => n == 1 || system.log.contains('restore ai_step');
      final phases = <AiGuardPhase>{};
      chat.addListener(() => phases.add(chat.phase));
      replies = [change(), says('ok')];
      await chat.send('do');
      expect(system.log.last, 'restore ai_step');
      expect(phases, containsAll([AiGuardPhase.checking, AiGuardPhase.restoring]));
      final r = results(1);
      expect([r['rolled_back'], r['rollback_reason'], r['rollback_error']],
          [true, 'no_connection', null]);
      expect(((r['results'] as List).single as Map)['status'], 200);
      expect(card().undone, isTrue);
      final at = chat.entries.indexOf(card());
      expect((chat.entries[at + 1] as AiUndoneEntry).all, isFalse);
      expect(chat.offersUndo(card()), isFalse);
      expect(chat.phase, AiGuardPhase.idle);
    });

    group('изменение действует не сразу', () {
      late bool broken;
      Map<String, Object?> step(String id, List<Object> calls,
              {bool noRollback = false}) =>
          {
            'items': [
              {
                'type': 'run', 'id': id, 'calls': calls,
                if (noRollback) 'no_rollback': true,
              },
            ],
            'done': false,
          };
      Map<String, Object?> rule(String id) =>
          step(id, [c('POST /rules', {'a': 1})]);
      Map<String, Object?> reload(String id) =>
          step(id, [c('POST /action/reload-vpn')]);
      List<String> takes() =>
          [for (final x in system.log) if (x.startsWith('take')) x];
      Iterable<AiRunEntry> cards() => chat.entries.whereType<AiRunEntry>();
      bool has(AiNoticeKind k) =>
          chat.entries.any((e) => e is AiNoticeEntry && e.kind == k);

      /// Правило записано, но действует и рвёт связь только с перезапуска VPN.
      Future<void> bad() async {
        await activated();
        system.log.clear();
        broken = false;
        link = (_) => !broken;
        onApi = (x) {
          if (x == 'POST /rules') {
            system.live = false;
            system.print = '${system.print}r';
          }
          if (x.contains('-vpn')) broken = system.live = true;
        };
        system.onRestore = () {
          broken = false;
          system.live = system.log.last == 'restore ai_step';
          system.print = 'p1';
        };
      }

      test('два шага: возврат к состоянию до правила', () async {
        await bad();
        replies = [rule('b1'), reload('b2'), says('ok')];
        await chat.send('do');
        expect(takes(), ['take ai_start', 'take ai_step']);
        expect(system.log.last, 'restore ai_step');
        expect([for (final e in cards()) e.undone], [true, true]);
        expect(chat.entries.whereType<AiUndoneEntry>(), hasLength(1));
        final events = (sent[2]['events'] as List).cast<Map>();
        expect([events[0]['run'], events[0]['rolled_back']], ['b2', true]);
        expect(events[1], {
          'type': 'undone_all', 'runs': ['b1'], 'reason': 'no_connection',
        });
        expect(cards().any(chat.offersUndo), isFalse);
      });

      test('три шага: отменяются все', () async {
        await bad();
        replies = [rule('b1'), rule('b2'), reload('b3'), says('ok')];
        await chat.send('do');
        expect(takes(), ['take ai_start', 'take ai_step']);
        expect([for (final e in cards()) e.undone], [true, true, true]);
        expect(((sent[3]['events'] as List)[1] as Map)['runs'], ['b1', 'b2']);
      });

      test('правило и перезапуск одной пачкой', () async {
        await bad();
        replies = [
          step('b1', [c('POST /rules', {'a': 1}), c('POST /action/reload-vpn')]),
          says('ok'),
        ];
        await chat.send('do');
        expect(system.log.last, 'restore ai_step');
        expect(cards().single.undone, isTrue);
        expect([for (final e in sent[1]['events'] as List) (e as Map)['type']],
            ['results']);
      });

      test('VPN выключен, правило, старт VPN', () async {
        await bad();
        system.live = false;
        replies = [
          rule('b1'), step('b2', [c('POST /action/start-vpn')]), says('ok'),
        ];
        await chat.send('do');
        expect(takes(), ['take ai_start', 'take ai_step']);
        expect([for (final e in cards()) e.undone], [true, true]);
      });

      test('применилось и связь есть: следующий шаг снимает новый', () async {
        await bad();
        onApi = (x) => system.live = x.contains('-vpn');
        replies = [rule('b1'), reload('b2'), rule('b3'), says('ok')];
        await chat.send('do');
        expect(takes(), ['take ai_start', 'take ai_step', 'take ai_step']);
      });

      test('человек сам перезапустил VPN, связь есть: снимается новый',
          () async {
        await bad();
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        system.live = true;
        replies = [rule('b2'), says('ok')];
        await chat.send('more');
        expect(takes(), ['take ai_start', 'take ai_step', 'take ai_step']);
      });

      test('человек правил между шагами: не стирает, спрашивает', () async {
        await bad();
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        system.print = 'mine';
        replies = [reload('b2'), null, null, null, null, null, null];
        await chat.send('go');
        expect(system.log, isNot(contains('restore ai_step')));
        expect(has(AiNoticeKind.undoAsk), isTrue);
        expect(results(3)['rolled_back'], isFalse);
        // Согласился — возвращаются оба шага.
        await chat.undoStep();
        expect([for (final e in cards()) e.undone], [true, true]);
      });

      test('ответ пришёл ещё по старому конфигу: защита остаётся', () async {
        await bad();
        replies = [rule('b1'), says('ok')];
        // VPN перезапустили, пока ответ шёл.
        onChat = (n) {
          if (n == 2) system.live = true;
        };
        await chat.send('do');
        await chat.saved;
        expect((jsonDecode(store.written.last) as Map)['held'], isNotNull);
      });

      test('сервер упал, а изменения ещё не действуют: не откатывает',
          () async {
        await bad();
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        onApi = (_) => broken = true;
        replies = [rule('b2'), null, null];
        await chat.send('more');
        expect(system.log, isNot(contains('restore ai_step')));
        expect(has(AiNoticeKind.offline), isTrue);
        expect(cards().any((e) => e.undone), isFalse);
        // Сервер вернулся, перезапуск оборвал связь: возвращаются оба.
        broken = false;
        onApi = (_) => broken = system.live = true;
        replies = [reload('b3'), says('ok')];
        await chat.retry();
        expect([for (final e in cards()) e.undone], [true, true, true]);
      });

      test('после «Откатить всё» связи нет: так и сказано', () async {
        await bad();
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        system.onRestore = () => broken = true;
        await chat.undoAll();
        expect(has(AiNoticeKind.stillOffline), isTrue);
        expect(chat.canUndoEarlier, isFalse);
      });

      test('человек выключил VPN между шагами: не включает молча', () async {
        await bad();
        system.print = 'a:b:on';
        onApi = (x) => broken = x.contains('-vpn');
        system.live = false;
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        system.print = 'a::off';
        replies = [reload('b2'), null, null, null, null, null, null];
        await chat.send('go');
        expect(system.log, isNot(contains('restore ai_step')));
        expect(has(AiNoticeKind.undoAskPlain), isTrue);
      });

      test('чат выключили посреди пачки: ничего не падает', () async {
        await bad();
        onApi = (_) async {
          system.edit!();
          await chat.turnOff();
          system.edit!();
        };
        replies = [rule('b1'), <String, Object?>{'ok': true}, says('ok')];
        await chat.send('do');
        expect(chat.applying, isFalse);
      });

      test('приложение перезапустили между шагами: снапшот тот же', () async {
        await bad();
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        await reopen();
        replies = [reload('b2'), says('ok')];
        await chat.send('go');
        expect(takes(), ['take ai_start', 'take ai_step']);
        expect([for (final e in cards()) e.undone], [true, true]);
      });

      test('убито посреди второго шага: возвращаются оба', () async {
        await bad();
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        String? dead;
        final act = onApi;
        onApi = (x) async {
          act!(x);
          await chat.saved;
          dead = store.written.last;
        };
        replies = [reload('b2'), null, null, null, null, null, null];
        await chat.send('go');
        broken = true;
        onApi = act;
        system.log.clear();
        await reopen(dead);
        await until(() => system.log.contains('restore ai_step'));
        expect([for (final e in cards()) e.undone], [true, true]);
      });

      test('разговор удалён: его правило всё ещё не действует', () async {
        await bad();
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        chat.deleteChat(chat.chatId!);
        clock = clock.add(const Duration(minutes: 1));
        await reopen();
        expect(system.log, isNot(contains('delete ai_step')));
        replies = [reload('c1'), says('ok')];
        final n = sent.length;
        await chat.send('go');
        // «Откатить всё» вернул бы это правило: его состояние новее.
        expect(takes(), ['take ai_start', 'take ai_step', 'take ai_start']);
        expect(system.log.where((x) => x == 'restore ai_step'), hasLength(1));
        expect(system.log, contains('delete ai_start'));
        expect(chat.undoSince, isNull);
        // О пачках прошлого разговора этот помощник не знает.
        expect([for (final e in sent[n + 1]['events'] as List)
          (e as Map)['type']], ['results']);
      });

      test('«Откатить всё» после десяти минут: старое правило ещё под защитой',
          () async {
        await bad();
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        chat.left();
        clock = clock.add(const Duration(minutes: 11));
        await reopen();
        expect(system.log.last, 'delete ai_start');
        chat.entered();
        replies = [rule('b2'), says('ok')];
        await chat.send('more');
        await undone();
        expect(system.log, isNot(contains('delete ai_step')));
        replies = [reload('b3'), says('ok')];
        await chat.send('go');
        expect(system.log, contains('restore ai_step'));
        expect(cards().first.undone, isTrue);
      });

      test('шаг без защиты посреди: сам не откатывает, спрашивает', () async {
        await bad();
        replies = [
          step('b1', [c('POST /rules', {'a': 1})], noRollback: true),
        ];
        await chat.send('do');
        replies = [reload('b2'), null, null, null, null, null, null];
        await chat.approveRun(cards().single);
        expect(system.log, isNot(contains('restore ai_step')));
        expect(has(AiNoticeKind.undoAskPlain), isTrue);
      });

      test('связи нет и после отката: так и сказано, есть «Откатить всё»',
          () async {
        await bad();
        onApi = (x) => system.live = true;
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        system.onRestore = null; // откат шага не помогает
        onApi = (x) => broken = true;
        replies = [reload('b2'), null, null];
        await chat.send('go');
        expect(system.log.last, 'restore ai_step');
        expect(has(AiNoticeKind.stillOffline), isTrue);
        expect(has(AiNoticeKind.offline), isFalse, reason: 'плашка одна');
        expect(chat.canUndoEarlier, isTrue);
        system.onRestore = () => broken = false;
        replies = [says('ok')];
        await chat.undoAll();
        await until(() => replies.isEmpty);
        expect(has(AiNoticeKind.stillOffline), isFalse);
      });

      test('перезапустил VPN сам, и связь пропала: спрашивает', () async {
        await bad();
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        broken = system.live = true;
        replies = [null, null, null, null, null, null];
        await chat.send('hello');
        await until(() => has(AiNoticeKind.undoAskPlain));
        expect(system.log, isNot(contains('restore ai_step')));
        // Плашка о правках молчит, а человек успел поправить: сначала сказать.
        system.print = 'mine';
        await chat.undoStep();
        expect(system.log, isNot(contains('restore ai_step')));
        expect(has(AiNoticeKind.undoAsk), isTrue);
        await chat.undoStep();
        expect(system.log.last, 'restore ai_step');
      });

      test('откатил по плашке, а связи всё нет: «Повторить» одно', () async {
        await bad();
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        broken = system.live = true;
        system.onRestore = null;
        replies = [null, null, null, null, null, null];
        await chat.send('hello');
        await until(() => has(AiNoticeKind.undoAskPlain));
        expect(has(AiNoticeKind.offline), isTrue);
        await chat.undoStep();
        expect(has(AiNoticeKind.stillOffline), isTrue);
        expect(has(AiNoticeKind.offline), isFalse);
      });

      test('между шагами включил VPN, ничего не правил: спрашивает без слов о '
          'правках', () async {
        await bad();
        system.print = 'a:b:off';
        onApi = (x) => system.live = false;
        replies = [rule('b1'), says('ok')];
        await chat.send('do');
        system.print = 'a:b:on';
        onApi = (x) => broken = system.live = true;
        replies = [reload('b2'), null, null, null, null, null, null];
        await chat.send('go');
        expect(system.log, isNot(contains('restore ai_step')));
        expect(has(AiNoticeKind.undoAskPlain), isTrue);
        expect(results(3)['rolled_back'], isFalse);
      });

      test('сеть вернулась, сервер лежит, изменения не действуют: отката нет',
          () async {
        await bad();
        final act = onApi;
        onApi = (x) {
          act?.call(x);
          system.network = false;
          link = (_) => false;
        };
        replies = [rule('b1'), null, null, null];
        await chat.send('do');
        expect(system.log, isNot(contains('restore ai_step')));
        system.network = true;
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(system.log, isNot(contains('restore ai_step')));
        expect(cards().single.undone, isFalse);
      });
    });

    test('связь вернулась со второй попытки: отката нет', () async {
      await activated();
      link = (n) => n != 2;
      replies = [change(), says('ok')];
      await chat.send('do');
      expect(system.log, isNot(contains('restore ai_step')));
    });

    test('связи не было и до изменения: не откатывается', () async {
      await activated();
      link = (_) => false;
      replies = [change(), says('ok')];
      await chat.send('do');
      expect(system.log, isNot(contains('restore ai_step')));
      expect([results(1)['rolled_back'], results(1)['rollback_reason']],
          [false, 'was_offline']);
    });

    test('защита снята: карточка и при Bypass, проверки и отката нет',
        () async {
      await activated();
      link = (n) => false;
      replies = [change('b1', true), says('ok')];
      await chat.send('do');
      expect(card().state, AiCardState.waiting);
      expect(calls, isEmpty);
      await chat.approveRun(card());
      expect([calls, pings], [['POST /rules'], 0]);
      expect(system.log, isNot(contains('restore ai_step')));
      expect(system.log, containsAll(['take ai_start', 'take ai_step']));
    });

    test('состояние до пачки не прочиталось: карточка не зависает', () async {
      await activated();
      system.failPrint = const FileSystemException('broken');
      replies = [change(), says('ok')];
      await chat.send('do');
      expect(calls, isEmpty);
      expect(((results(1)['results'] as List).single as Map)['status'], 500);
      expect(card().state, AiCardState.done);
    });

    test('снапшот не снялся: ничего не меняется', () async {
      await activated();
      system.failTake = const FileSystemException('disk full');
      replies = [change(), says('ok')];
      await chat.send('do');
      expect(calls, isEmpty);
      expect(((results(1)['results'] as List).single as Map)['status'], 507);
      expect(chat.entries.whereType<AiSavedEntry>(), isEmpty);
      expect(card().state, AiCardState.done);
    });

    test('человек правил настройки, пока шла проверка: спрашивает', () async {
      await activated();
      link = (n) {
        if (n == 3) system.print = 'p2';
        return n == 1;
      };
      replies = [change(), null, null, null, null, null, null];
      await chat.send('do');
      expect(system.log, isNot(contains('restore ai_step')));
      expect(results(1)['rolled_back'], false);
      expect(chat.entries.whereType<AiNoticeEntry>().map((e) => e.kind),
          contains(AiNoticeKind.undoAsk));
    });

    test('правил, пока поднимался VPN: спрашивает', () async {
      await activated();
      system.print = 'a:b:on';
      system.onSettle = () => system.print = 'EDIT:b:on';
      link = (n) => n == 1 || system.log.contains('restore ai_step');
      replies = [change(), null, null, null, null, null, null];
      await chat.send('do');
      expect(system.log, isNot(contains('restore ai_step')));
    });

    test('после отката вторая пачка того же ответа не выполняется', () async {
      await activated();
      link = (n) => n == 1 || system.log.contains('restore ai_step');
      replies = [
        {
          'items': [...change()['items']! as List, ...change('b2')['items']! as List],
          'done': false,
        },
        says('ok'), change('b3'), says('ok'),
      ];
      await chat.send('do');
      expect(calls, ['POST /rules']);
      final second = (sent[1]['events'] as List).last as Map;
      expect([second['run'], ((second['results'] as List).single as Map)['status']],
          ['b2', 409]);
      // Следующий шаг помощник пишет уже под вернувшееся состояние.
      link = (_) => true;
      await chat.send('again');
      expect(calls, ['POST /rules', 'POST /rules']);
    });

    test('карточка, ждавшая до отката, не выполняется', () async {
      await activated();
      await chat.setPermissions(const AiPermissions(bypass: false, change: false));
      replies = [change(), change('b2')];
      await chat.send('do');
      await chat.approveRun(card());
      final waiting = card();
      expect(waiting.id, 'b2');
      await chat.undoAll();
      replies = [says('ok')];
      calls.clear();
      await reopen(); // и после перезапуска тоже
      final again = card();
      await chat.approveRun(again);
      expect([calls, again.state], [isEmpty, AiCardState.cancelled]);
      expect([for (final e in sent.last['events'] as List) (e as Map)['type']],
          ['results', 'undone_all']);
    });

    test('правил посреди пачки: спрашивает, и после смерти приложения тоже',
        () async {
      await activated();
      String? dead;
      onApi = (_) async {
        system.edit!();
        await chat.saved;
        dead = store.written.last;
      };
      link = (n) => n == 1 || system.log.contains('restore ai_step');
      replies = [change(), null, null, null, null, null, null];
      await chat.send('do');
      onApi = null;
      expect(system.log, isNot(contains('restore ai_step')));
      system.log.clear();
      await reopen(dead);
      await until(() => chat.entries.any(
          (e) => e is AiNoticeEntry && e.kind == AiNoticeKind.undoAsk));
      expect(system.log, isNot(contains('restore ai_step')));
    });

    test('VPN менялся: одного ответа мало, прежний путь мог ещё жить',
        () async {
      await activated();
      system.moved = true;
      link = (n) => n <= 2;
      replies = [change(), says('ok')];
      await chat.send('do');
      expect(system.log.last, 'restore ai_step');
    });

    test('вторая пачка не начинается, пока первая без проверки', () async {
      await activated();
      link = (n) => n == 1 || system.log.contains('restore ai_step');
      onApi = (_) => system.network = false;
      replies = [
        {
          'items': [...change()['items']! as List, ...change('b2')['items']! as List],
          'done': false,
        },
        null, null, null, null, null, null,
      ];
      await chat.send('do');
      expect(calls, ['POST /rules']);
      expect(system.log.where((x) => x == 'take ai_step'), hasLength(1));
      final second = (sent[1]['events'] as List).last as Map;
      expect([second['run'], ((second['results'] as List).single as Map)['status']],
          ['b2', 503]);
    });

    test('кнопка карточки, нажатая во время проверки, не теряется', () async {
      await activated(bypass: false);
      await chat.setPermissions(const AiPermissions(bypass: false, logs: false));
      replies = [change(), asks(['logs'])];
      await chat.send('do');
      replies = [says('ok')];
      final hold = Completer<void>();
      system.hold = hold.future;
      final undo = chat.undoAll();
      await until(() => chat.phase == AiGuardPhase.restoring);
      await chat.declineData(chat.entries.whereType<AiDataEntry>().last);
      hold.complete();
      await undo;
      await until(() => sent.length == 3);
      expect([for (final e in sent[2]['events'] as List) (e as Map)['type']],
          ['data_declined', 'undone_all']);
    });

    test('откат не удался: плашка, «Повторить» доводит', () async {
      await activated();
      link = (n) => n == 1 || system.log.contains('restore ai_step');
      system.failRestore = StateError('disk');
      replies = [change(), null, null, null, null, null, null];
      await chat.send('do');
      expect(results(1)['rolled_back'], false);
      expect('${results(1)['rollback_error']}', contains('disk'));
      expect(chat.entries.whereType<AiNoticeEntry>().map((e) => e.kind),
          contains(AiNoticeKind.undoFailed));
      system.failRestore = null;
      await chat.undoStep();
      expect(system.log.last, 'restore ai_step');
      expect(card().undone, isTrue);
      expect(chat.entries.whereType<AiNoticeEntry>().map((e) => e.kind),
          isNot(contains(AiNoticeKind.undoFailed)));
      // Результаты уже ушли без отметки: отдельным событием.
      link = (_) => true;
      replies = [says('1'), says('2')];
      await chat.send('hi');
      expect((sent.last['events'] as List).first, {
        'type': 'undone_all', 'runs': ['b1'], 'reason': 'no_connection',
      });
    });

    test('настройки вернулись, а VPN нет: причина в строке и помощнику',
        () async {
      await activated();
      link = (n) => n == 1 || system.log.contains('restore ai_step');
      system.vpnNote = 'VPN: no permission';
      replies = [change(), says('ok')];
      await chat.send('do');
      expect([results(1)['rolled_back'], results(1)['rollback_error']],
          [true, 'VPN: no permission']);
      expect(chat.entries.whereType<AiUndoneEntry>().single.note,
          'VPN: no permission');
    });

    test('сообщение во время проверки ждёт и уходит один раз', () async {
      await activated();
      var typed = false;
      link = (n) {
        if (n == 2 && !typed) {
          typed = true;
          expect(chat.canWrite, isTrue);
          expect(chat.canUndo, isFalse);
          unawaited(chat.send('hey'));
          unawaited(chat.undoAll()); // не запускается
        }
        return n != 2;
      };
      replies = [change(), says('ok')];
      await chat.send('do');
      await idle();
      expect(sent, hasLength(2));
      expect([for (final e in sent[1]['events'] as List) (e as Map)['type']],
          ['results', 'message']);
      expect(system.log.where((x) => x.startsWith('restore')), isEmpty);
    });

    group('сети нет вовсе', () {
      Future<void> stranded() async {
        await activated();
        link = (n) => n == 1 || system.log.contains('restore ai_step');
        onApi = (_) => system.network = false;
        replies = [change(), null, null, null, null, null, null];
        await chat.send('do');
        expect(system.log, isNot(contains('restore ai_step')));
        expect((chat.entries.last as AiNoticeEntry).kind, AiNoticeKind.offline);
      }

      test('сеть вернулась, связи нет, настройки те же: откат', () async {
        await stranded();
        system.network = true;
        await until(() => system.log.last == 'restore ai_step');
        expect(card().undone, isTrue);
        await until(() => chat.phase == AiGuardPhase.idle);
        // Результаты ещё не дошли: уходят уже с отметкой.
        link = (_) => true;
        replies = [says('ok')];
        final n = sent.length;
        await chat.retry();
        expect([results(n)['rolled_back'], sent[n]['seq']], [true, 2]);
      });

      test('сеть вернулась и связь есть: отката нет, снапшоты живы', () async {
        await stranded();
        link = (_) => true;
        system.network = true;
        replies = [says('ok')];
        await chat.retry();
        expect(system.log, isNot(contains('restore ai_step')));
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(system.log, isNot(contains('restore ai_step')));
        expect(chat.offersUndo(card()), isTrue);
      });

      test('человек менял настройки: сам не откатывает, решает человек',
          () async {
        await stranded();
        system
          ..print = 'p2'
          ..network = true;
        bool asked() => chat.entries.any(
            (e) => e is AiNoticeEntry && e.kind == AiNoticeKind.undoAsk);
        await until(asked);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(system.log, isNot(contains('restore ai_step')));
        expect(chat.entries.where((e) => e is AiNoticeEntry &&
            e.kind == AiNoticeKind.undoAsk), hasLength(1));
        await chat.undoStep();
        expect(system.log.last, 'restore ai_step');
        expect(asked(), isFalse);
      });
    });

    test('приложение убито посреди пачки: на запуске проверка и откат',
        () async {
      await activated();
      String? dead;
      onApi = (_) async {
        await chat.saved;
        dead = store.written.last;
      };
      replies = [change(), says('ok')];
      await chat.send('do');
      onApi = null;
      expect((jsonDecode(dead!) as Map)['held'], {
        'since': clock.millisecondsSinceEpoch, 'runs': ['b1'], 'unchecked': true,
        'picks': '',
      });
      link = (_) => false;
      await reopen(dead);
      await until(() => system.log.last == 'restore ai_step');
      expect(card().undone, isTrue);
      link = (_) => true;
      await until(() => chat.phase == AiGuardPhase.idle);
      sent.clear();
      replies = [says('ok')];
      await chat.retry();
      expect(results(0)['rolled_back'], true);
    });

    test('убито посреди пачки, а связь есть: отката нет', () async {
      await activated();
      String? dead;
      onApi = (_) async {
        await chat.saved;
        dead = store.written.last;
      };
      replies = [change(), says('ok')];
      await chat.send('do');
      onApi = null;
      system.log.clear();
      final before = pings;
      await reopen(dead);
      await until(() => pings > before && chat.phase == AiGuardPhase.idle);
      expect(system.log, isEmpty);
    });

    group('причина отката: адрес подписки не уходит', () {
      const secret = 'https://panel.example.org/sub/S3cr3tT0ken9';
      void clean(int i, String field) {
        final e = (sent[i]['events'] as List).cast<Map>().last;
        expect('${e[field]}', startsWith('failed: '));
        expect('${e[field]}', contains('${sent[i]['delimiter']}'));
        expect(jsonEncode(sent[i]), isNot(contains('S3cr3tT0ken9')));
      }

      for (final last in [false, true]) {
        test(last ? '«Откатить эти»' : '«Откатить всё»', () async {
          await activated();
          replies = [change(), change('b2'), says('ok')];
          await chat.send('do');
          system.vpnNote = 'failed: $secret';
          await undone(last ? chat.undoLast : chat.undoAll);
          clean(sent.length - 1, 'error');
        });
      }

      for (final thrown in [false, true]) {
        test('само приложение${thrown ? ', не удалось' : ''}', () async {
          await activated();
          link = (n) => n == 1 || system.log.contains('restore ai_step');
          if (thrown) {
            system.failRestore = 'failed: $secret';
          } else {
            system.vpnNote = 'failed: $secret';
          }
          replies = [
            change(),
            if (!thrown) says('ok') else for (var i = 0; i < 6; i++) null, //
          ];
          await chat.send('do');
          clean(1, 'rollback_error');
        });
      }
    });

    group('«Откатить всё»', () {
      test('возвращает к первому изменению; помощник узнаёт со словами',
          () async {
        await activated();
        replies = [
          change(), change('b2'), says('ok'), //
          {'items': <Object?>[], 'done': true},
        ];
        await chat.send('do');
        final [first, second] = chat.entries.whereType<AiRunEntry>().toList();
        expect([chat.offersUndo(first), chat.offersUndo(second)],
            [false, true]);
        await chat.undoAll();
        expect(system.log.where((x) => x.startsWith('restore')),
            ['restore ai_start']);
        expect(system.log, containsAll(['delete ai_start', 'delete ai_step']));
        expect([first.undone, second.undone, chat.offersUndo(second)],
            [true, true, false]);
        expect((chat.entries.last as AiUndoneEntry).all, isTrue);
        // Помощник узнаёт сразу; ответа на это не ждут, в чате ничего.
        await until(() => !chat.busy && sent.length == 4);
        expect(chat.entries.last, isA<AiUndoneEntry>());
        expect(chat.canWrite, isTrue);
        expect(sent.last['events'], [
          {'type': 'undone_all', 'runs': ['b1', 'b2']},
        ]);
        replies = [says('sure')];
        await chat.send('again');
        expect(sent.last['events'], [
          {'type': 'message', 'text': 'again'},
        ]);
      });

      test('только последняя карточка: прежние изменения остаются', () async {
        await activated();
        replies = [change(), change('b2'), says('ok'), says('undone')];
        await chat.send('do');
        final [first, second] = chat.entries.whereType<AiRunEntry>().toList();
        expect([chat.offersUndoLast(first), chat.offersUndoLast(second)],
            [false, true]);
        expect(system.lasts.where((x) => x.startsWith('take')),
            hasLength(2));
        system.log.clear();
        await chat.undoLast();
        await until(() => !chat.busy && sent.length == 4);
        expect(system.log.where((x) => x.startsWith('restore')),
            ['restore ai_last']);
        expect(system.log, isNot(contains('delete ai_start')));
        expect([first.undone, second.undone], [false, true]);
        final line = chat.entries.whereType<AiUndoneEntry>().single;
        expect([line.all, line.last], [false, true]);
        expect(sent.last['events'], [
          {'type': 'undone_all', 'runs': ['b2'], 'scope': 'last'},
        ]);
        // Дальше — только «Откатить всё», и после перезапуска тоже.
        await reopen();
        final left = chat.entries.whereType<AiRunEntry>().first;
        expect([chat.offersUndo(left), chat.offersUndoLast(left)],
            [true, false]);
        expect(chat.entries.whereType<AiUndoneEntry>().single.last, isTrue);
        await undone();
        expect(system.log.where((x) => x.startsWith('restore')).last,
            'restore ai_start');
        expect(left.undone, isTrue);
      });

      test('единственная карточка: откат её — откат всего', () async {
        await activated();
        replies = [change(), says('ok'), says('undone')];
        await chat.send('do');
        await reopen();
        expect(chat.offersUndoLast(card()), isTrue);
        await undone(chat.undoLast);
        expect([card().undone, chat.offersUndo(card()), chat.undoSince],
            [true, false, null]);
        expect(system.log, containsAll(['delete ai_start', 'delete ai_step']));
      });

      test('одну карточку вернуть не удалось: «Try again» не откатывает всё',
          () async {
        await activated();
        replies = [change(), change('b2'), says('ok')];
        await chat.send('do');
        system.failRestore = StateError('disk');
        await chat.undoLast();
        expect((chat.entries.last as AiNoticeEntry).kind,
            AiNoticeKind.undoLastFailed);
        expect(chat.entries.whereType<AiRunEntry>().any((e) => e.undone),
            isFalse);
      });

      test('следующее изменение снимает новый ai_start', () async {
        await activated();
        replies = [change(), says('ok')];
        await chat.send('do');
        await undone();
        system.log.clear();
        replies = [change('b3'), says('ok')];
        await chat.send('more');
        expect(system.log, ['take ai_start', 'take ai_step']);
        expect(chat.offersUndo(card()), isTrue);
      });

      test('не удалось: плашка, снапшот цел', () async {
        await activated();
        replies = [change(), says('ok')];
        await chat.send('do');
        system.log.clear();
        system.failRestore = StateError('disk');
        await chat.undoAll();
        expect((chat.entries.last as AiNoticeEntry).kind,
            AiNoticeKind.undoAllFailed);
        expect(system.log, isEmpty);
        system.failRestore = null;
        await undone();
        expect(card().undone, isTrue);
      });

      test('уходит через 10 минут после ухода', () async {
        await activated();
        replies = [change(), says('ok')];
        await chat.send('do');
        chat.left();
        clock = clock.add(const Duration(minutes: 9));
        await reopen();
        expect(chat.offersUndo(card()), isTrue);
        chat.entered(); // вернулись — срок снят
        clock = clock.add(const Duration(minutes: 60));
        expect(chat.offersUndo(card()), isTrue);
        chat.left();
        clock = clock.add(const Duration(minutes: 11));
        system.log.clear();
        await reopen();
        expect(chat.offersUndo(card()), isFalse);
        expect(system.log, containsAll(['delete ai_start', 'delete ai_step']));
      });

      test('новый разговор его не забирает, удаление забирает', () async {
        await activated();
        replies = [change(), says('ok')];
        await chat.send('do');
        final id = chat.chatId!;
        final e = card();
        chat.newConversation();
        expect([chat.canUndo, chat.offersUndo(e)], [false, true]);
        system.log.clear();
        await chat.openChat(id);
        expect(chat.canUndo, isTrue);
        chat.deleteChat(id);
        expect(system.log, contains('delete ai_start'));
      });
    });

    test('отпечаток: обновление подписок не правка, выключенный узел — правка',
        () {
      Map<String, dynamic> settings({
        String at = '1', List<String> off = const ['n1'], String name = 'S',
      }) =>
          {
            'sources': [
              {
                'kind': 'subscription', 'name': name, 'last_updated': at,
                'last_update_status': at, 'last_node_count': at.length,
                'meta': {'upload': at}, 'warnings': {'x': at},
                'disabled': {for (final n in off) n: int.parse(at)},
              },
            ],
          };
      final base = aiStateFingerprint(settings(), {'g': 'a'}, true);
      expect(aiStateFingerprint(settings(at: '22'), {'g': 'a'}, true), base);
      // Сразу после изменений VPN мог упасть сам, выбор серверов — исчезнуть.
      final dead = aiStateFingerprint(settings(), const {}, false);
      expect([aiEdited(base, dead, vpn: false), aiEdited(base, dead, vpn: true)],
          [false, true]);
      for (final other in [
        aiStateFingerprint(settings(off: ['n1', 'n2']), {'g': 'a'}, true),
        aiStateFingerprint(settings(name: 'T'), {'g': 'a'}, true),
        aiStateFingerprint(settings(), {'g': 'b'}, true),
        aiStateFingerprint(settings(), {'g': 'a'}, false),
      ]) {
        expect(other, isNot(base));
      }
    });
  });

  group('ошибки', () {
    test('обрыв: повтор теми же байтами, новое сообщение — следом', () async {
      await activated();
      replies = [null];
      await chat.send('one');
      expect((chat.entries.last as AiNoticeEntry).kind, AiNoticeKind.offline);
      replies = [says('1'), says('2')];
      await chat.send('two');
      expect(sent[1], sent[0]);
      expect([sent[2]['seq'], event(2)['text']], [2, 'two']);
      expect(chat.entries.whereType<AiNoticeEntry>(), isEmpty);
    });

    test('результаты после изменения шлются снова сами', () async {
      await activated();
      replies = [runs([c('POST /rules')]), null, null, says('ok')];
      await chat.send('a');
      expect(sent, hasLength(4));
      expect(calls, hasLength(1), reason: 'изменение не повторяется');
      expect((chat.entries.last as AiAnswerEntry).text, 'ok');
    });

    test('лимит часа: ввод закрыт, сообщение не потеряно', () async {
      await activated();
      final at = DateTime.now().add(const Duration(minutes: 5));
      replies = [
        fails('rate_limited', {'retry_at': at.millisecondsSinceEpoch ~/ 1000}),
      ];
      await chat.send('a');
      expect(chat.canWrite, isFalse);
      final n = chat.entries.last as AiNoticeEntry;
      expect([n.kind, n.retryAt!.difference(at).inSeconds.abs() < 2],
          [AiNoticeKind.hourLimit, true]);
    });

    test('расход кода: из любого ответа, переживает перезапуск', () async {
      await activated();
      replies = [
        {...says('ok'), 'limit': {'used_percent': 25}},
      ];
      await chat.send('a');
      expect(chat.usedPct, 25);
      expect((await store.read()).usedPct, 25);
      replies = [
        fails('code_limit', {'limit': 100}),
      ];
      await chat.send('b');
      expect(chat.usedPct, 100);
    });

    test('лимит кода: повтор отправляет то же сообщение под тем же номером',
        () async {
      await activated();
      replies = [fails('code_limit')];
      await chat.send('a');
      expect((chat.entries.last as AiNoticeEntry).message, 'msg-code_limit');
      replies = [says('ok')];
      await chat.retry();
      expect([sent[1]['seq'], event(1)['text']], [1, 'a']);
    });

    test('справка по просьбе сервера: класс у каждого метода', () async {
      await activated();
      replies = [fails('need_help'), says('ok')];
      await chat.send('a');
      final events = sent[1]['events'] as List;
      expect(sent[1]['seq'], 1);
      expect((events.first as Map)['routes'], [
        {'method': 'GET', 'path': '/rules', 'class': 'read'},
        {'method': 'PUT', 'path': '/rules', 'class': 'change'},
      ]);
      expect((events.last as Map)['text'], 'a');
    });

    test('забытый сервером разговор начинается заново', () async {
      await activated();
      replies = [says('1')];
      await chat.send('one');
      replies = [fails('unknown_conversation'), says('2')];
      await chat.send('two');
      expect(sent[2]['conversation'], isNot(sent[1]['conversation']));
      expect([sent[2]['seq'], event(2)['text']], [1, 'two']);
      expect((chat.entries.last as AiAnswerEntry).text, '2');
      expect(chat.canWrite, isTrue);
    });

    test('страна не поддерживается: текст сервера, слова не теряются', () async {
      await activated();
      replies = [fails('region_unsupported')];
      await chat.send('a');
      final n = chat.entries.last as AiNoticeEntry;
      expect([n.kind, n.message],
          [AiNoticeKind.message, 'msg-region_unsupported']);
      expect([sent.length, chat.canWrite], [1, true]);
      replies = [says('ok')];
      await chat.send('b');
      expect(sent[1]['seq'], 1);
      expect([for (final e in sent[1]['events'] as List) (e as Map)['text']],
          ['a', 'b']);
    });

    test('чат выключен владельцем: текст сервера, результаты не теряются, отката '
        'нет', () async {
      await activated();
      replies = [runs([c('POST /rules', {'a': 1})]), fails('chat_off')];
      await chat.send('a');
      final n = chat.entries.last as AiNoticeEntry;
      expect([n.kind, n.message], [AiNoticeKind.message, 'msg-chat_off']);
      final e = chat.entries.whereType<AiRunEntry>().single;
      expect([e.undone, chat.offersUndo(e), chat.canWrite, sent.length],
          [false, true, true, 2]);
      replies = [says('ok')];
      await chat.send('b');
      expect(sent[2]['seq'], sent[1]['seq']);
      expect([for (final e in sent[2]['events'] as List) (e as Map)['type']],
          ['results', 'message']);
    });

    test('код отозван: чат закрыт, переписка на экране', () async {
      await activated();
      replies = [fails('code_revoked')];
      await chat.send('a');
      expect([chat.active, chat.closed], [false, true]);
      expect(chat.entries, hasLength(2));
      expect((await store.read()).active, isFalse);
      chat.enterAnotherCode();
      expect([chat.closed, chat.entries.length], [false, 0]);
    });

    test('отказ модели — текст, разговор продолжается', () async {
      await activated();
      replies = [fails('refused')];
      await chat.send('a');
      replies = [says('ok')];
      await chat.send('b');
      expect(sent[1]['seq'], 2);
    });
  });

  test('кнопки: только экраны этой версии', () async {
    await activated();
    replies = [
      {
        'items': [
          {'type': 'text', 'text': 'x'},
          {'type': 'open', 'label': 'DNS', 'link': 'lxbox://route:dns'},
          {'type': 'open', 'label': 'No', 'link': 'lxbox://route:moon'},
          {'type': 'open', 'label': 'Add', 'link': 'lxbox://add:vless://x'},
        ],
      },
    ];
    await chat.send('a');
    final opens = (chat.entries.last as AiAnswerEntry).opens;
    expect([for (final o in opens) o.label], ['DNS']);
  });

  test('ссылки в тексте: экран — кнопкой, у сайта виден адрес', () async {
    await activated();
    replies = [
      {
        'items': [
          {
            'type': 'text',
            'text': 'Open [App settings](lxbox://app-settings), '
                '[DNS](lxbox://route:dns), [no such](lxbox://nowhere) '
                'or [the site](https://example.com/a).',
          },
          {'type': 'open', 'label': 'DNS', 'link': 'lxbox://route:dns'},
        ],
        'done': true,
      },
    ];
    await chat.send('x');
    final e = chat.entries.last as AiAnswerEntry;
    expect(e.text,
        'Open App settings, DNS, no such or the site (https://example.com/a).');
    expect([for (final o in e.opens) o.action.payload],
        ['dns', 'app-settings']);
  });

  group('разговор на телефоне', () {
    /// Приложение закрыли и открыли снова.
    Future<void> restart() async {
      await chat.saved;
      chat.dispose();
      chat = create();
      await chat.open();
    }

    test('продолжается тем же номером, метки прежние', () async {
      await activated();
      replies = [
        runs([c('GET /state')]),
        {
          'items': [
            {'type': 'text', 'text': 'Done'},
            {'type': 'open', 'label': 'DNS', 'link': 'lxbox://route:dns'},
          ],
          'done': true,
        },
      ];
      await chat.send('key vless://11111111-2222-3333-4444-555555555555@h.example:443');
      final before = sent.last;
      await restart();
      expect([for (final e in chat.entries) e.runtimeType],
          [AiUserEntry, AiRunEntry, AiAnswerEntry]);
      expect((chat.entries[1] as AiRunEntry).results.single!.status, 200);
      final answer = chat.entries.last as AiAnswerEntry;
      expect([answer.text, answer.opens.single.action.payload], ['Done', 'dns']);
      expect(chat.canWrite, isTrue);
      replies = [says('ok')];
      await chat.send('more');
      for (final k in ['conversation', 'delimiter']) {
        expect(sent.last[k], before[k]);
      }
      expect(sent.last['seq'], (before['seq'] as int) + 1);
      expect(chat.debugRestore('${before['delimiter']}KEY1${before['delimiter']}'),
          isNotNull);
    });

    test('закрыли, не дождавшись ответа: повтор теми же байтами', () async {
      await activated();
      replies = [null];
      await chat.send('hello');
      final first = Map.of(sent.last);
      await restart();
      expect(chat.entries.last, isA<AiNoticeEntry>());
      replies = [says('ok')];
      await chat.retry();
      expect(sent.last, first);
      expect((chat.entries.last as AiAnswerEntry).text, 'ok');
    });

    test('карточка ждёт человека и после перезапуска', () async {
      await activated();
      replies = [runs([c('DELETE /subs/old')], lost: 'all'), says('ok')];
      await chat.send('x');
      await restart();
      final e = chat.entries.last as AiRunEntry;
      expect([e.state, e.lost, calls.where((x) => !x.startsWith('GET'))], [AiCardState.waiting, 'all', isEmpty]);
      await chat.approveRun(e);
      expect(calls.last, 'DELETE /subs/old');
      expect(event(1)['type'], 'results');
    });

    test('сервер просит все серверы — и после перезапуска тоже', () async {
      await activated();
      await store.write((await store.read())
          .copyWith(permissions: const AiPermissions(bypass: false, config: false)));
      await restart();
      replies = [
        {
          'items': [
            {'type': 'request', 'what': ['config'], 'why': '', 'full': true},
          ],
          'done': false,
        },
      ];
      await chat.send('x');
      expect((chat.entries.last as AiDataEntry).allServers, isTrue);
      await restart();
      expect((chat.entries.last as AiDataEntry).allServers, isTrue);
    });

    group('закрыли посреди чтений', () {
      Future<void> closed(String call,
          {AiPermissions? then, Map<String, Object?>? reply}) async {
        await activated();
        replies = [reply ?? runs([c(call)]), says('ok')];
        await chat.send('x');
        await chat.saved;
        await store.writeConversation(store.written
            .firstWhere((w) => w.contains('"state":"running"'), orElse: () {
          // Карточка данных на диск до ответа не ложится: прервать её там.
          final j = jsonDecode(store.written.last) as Map<String, dynamic>;
          final all = j['entries'] as List;
          final at = all.indexWhere((e) => (e as Map)['t'] == 'data');
          (all[at] as Map)['state'] = 'running';
          all.removeRange(at + 1, all.length);
          return jsonEncode(j);
        }));
        if (then != null) {
          await store.write((await store.read()).copyWith(permissions: then));
        }
        calls.clear();
        sent.clear();
        chat.dispose();
        chat = create();
        await chat.open();
      }

      test('вернулись в чат — идут дальше сами, и это видно', () async {
        await closed('GET /state');
        expect(calls, isEmpty); // само открытие приложения ничего не читает
        replies = [says('done')];
        await chat.resumeReads();
        expect(calls, ['GET /state']);
        expect((sent.single['events'] as List).single['type'], 'results');
        final at = chat.entries.indexWhere((e) => e is AiResumedEntry);
        expect((chat.entries[at + 1] as AiRunEntry).state, AiCardState.done);
        expect((chat.entries.last as AiAnswerEntry).text, 'done');
        // Второй раз — нечего; строка переживает перезапуск.
        await chat.resumeReads();
        expect(calls, hasLength(1));
        await restart();
        expect(chat.entries.whereType<AiResumedEntry>(), hasLength(1));
      });

      test('читать без вопроса не разрешено — ждёт человека', () async {
        await closed('GET /state',
            then: const AiPermissions(bypass: false, api: false));
        await chat.resumeReads();
        expect([calls, sent], [isEmpty, isEmpty]);
        expect((chat.entries.last as AiRunEntry).state, AiCardState.waiting);
        expect(chat.entries.whereType<AiResumedEntry>(), isEmpty);
      });

      test('за чтением стоит изменение — ждёт кнопки', () async {
        await closed('GET /state', reply: {
          'items': [
            {'type': 'run', 'id': 'b1', 'calls': [c('GET /state')]},
            {'type': 'run', 'id': 'b2', 'calls': [c('POST /rules', {'a': 1})]},
          ],
          'done': false,
        });
        await chat.resumeReads();
        expect([calls, sent], [isEmpty, isEmpty]);
        expect(chat.entries.whereType<AiResumedEntry>(), isEmpty);
        // Кнопку нажал человек — дальше идёт всё, как обычно.
        replies = [says('done')];
        await chat.approveRun(chat.entries.last as AiRunEntry);
        expect(calls.where((x) => x.startsWith('GET /state')), isNotEmpty);
      });

      test('данные ушли сами — согласие на разговор не запомнено', () async {
        await closed('', reply: asks(['logs']));
        replies = [says('done')];
        await chat.resumeReads();
        expect(event(0)['type'], 'data');
        await chat.setPermissions(const AiPermissions(bypass: false, logs: false));
        replies = [asks(['logs'])];
        await chat.send('more');
        expect((chat.entries.last as AiDataEntry).state, AiCardState.waiting);
      });

      test('изменения сами не повторяются', () async {
        await closed('POST /rules');
        await chat.resumeReads();
        expect(calls.where((x) => x.startsWith('POST')), isEmpty);
        expect(chat.entries.whereType<AiResumedEntry>(), isEmpty);
      });
    });

    test('закрыли посреди изменений: не повторяются, модель узнаёт', () async {
      await activated();
      replies = [runs([c('POST /rules', {'a': 1})]), says('ok')];
      await chat.send('x');
      await chat.saved;
      await store.writeConversation(
          store.written.firstWhere((w) => w.contains('"state":"running"')));
      calls.clear();
      chat.dispose();
      chat = create();
      await chat.open();
      replies = [says('checked')];
      await chat.retry();
      expect(calls, isEmpty);
      final r = (sent.last['events'] as List).single as Map;
      expect([r['type'], ((r['results'] as List).single as Map)['status']],
          ['results', 0]);
    });

    test('новый разговор прежний не стирает, 30 дней — только чтение, '
        'выключение стирает все', () async {
      Future<void> talk() async {
        await activated();
        replies = [says('ok')];
        await chat.send('x');
        await chat.saved;
        expect(await store.readConversation(), isNotNull);
      }

      await talk();
      chat.newConversation();
      await chat.saved;
      expect([chat.entries, chat.chats.length], [isEmpty, 1]);
      expect(await store.readHeads(), hasLength(1));

      clock = clock.add(const Duration(minutes: 1));
      await talk();
      clock = clock.add(const Duration(days: 31));
      await restart();
      expect(chat.chats, hasLength(2));
      expect([chat.entries.length, chat.readOnly, chat.canWrite],
          [2, AiReadOnly.old, false]);

      chat.newConversation();
      replies = [says('ok'), <String, Object?>{'ok': true}];
      await chat.send('x');
      await chat.setPermissions(
          const AiPermissions(bypass: false, change: false, logs: false));
      await chat.turnOff();
      await chat.saved;
      expect(await store.readConversation(), isNull);
      final left = await store.read();
      expect(left.permissions.toJson(), const AiPermissions().toJson());
      expect([left.token, left.code, left.own, left.recent, left.usedPct],
          [null, null, null, isEmpty, null]);
    });
  });

  group('вопросы по времени', () {
    Map<String, Object?> later(int s) => {
          'items': [
            {'type': 'text', 'text': 'Open the site'},
            {'type': 'later', 'after_s': s, 'text': 'Did it open?'},
          ],
          'done': true,
        };
    void pass(int minutes) {
      clock = clock.add(Duration(minutes: minutes));
      chat.checkTimers();
    }

    test('вопрос помощника, за ним через полчаса оценка — один раз', () async {
      await activated();
      replies = [later(300)];
      await chat.send('x');
      expect(sent.last['follow_ups'], true);
      expect([sent.last['snapshots'], sent.last['safe_batches']], [true, null]);
      chat.markSeen();
      pass(4);
      expect(chat.entries.last, isA<AiAnswerEntry>());
      pass(1);
      expect((chat.entries.last as AiLaterEntry).text, 'Did it open?');
      expect(chat.unseen, isTrue);
      chat.markSeen();
      pass(29);
      expect(chat.entries.last, isA<AiLaterEntry>());
      pass(1);
      final card = chat.entries.last as AiRatingEntry;
      expect(chat.unseen, isTrue);

      replies = [{'items': <Object?>[], 'done': true}];
      expect(await chat.rate(card, good: false), isTrue);
      expect(event(1), {'type': 'rating', 'value': 'bad'});
      expect(card.good, isFalse);
      replies = [says('ok')];
      await chat.send('y');
      pass(40);
      expect(chat.entries.whereType<AiRatingEntry>(), hasLength(1));
    });

    test('человек написал сам: вопрос снят, оценка — от нового ответа', () async {
      await activated();
      replies = [later(300), says('ok')];
      await chat.send('x');
      pass(3);
      await chat.send('it works');
      pass(29);
      expect(chat.entries.last, isA<AiAnswerEntry>());
      pass(1);
      expect(chat.entries.last, isA<AiRatingEntry>());
      expect(chat.entries.whereType<AiLaterEntry>(), isEmpty);
    });

    test('время прошло, пока приложение было закрыто', () async {
      await activated();
      replies = [later(300)];
      await chat.send('x');
      await chat.saved;
      chat.dispose();
      clock = clock.add(const Duration(hours: 3));
      chat = create();
      await chat.load();
      expect(chat.entries.last, isA<AiLaterEntry>());
      expect(chat.unseen, isTrue);
    });

    test('оценка не ушла — можно ещё раз', () async {
      await activated();
      replies = [says('ok')];
      await chat.send('x');
      pass(30);
      final card = chat.entries.last as AiRatingEntry;
      replies = [null];
      expect(await chat.rate(card, good: true), isFalse);
      expect(card.good, isNull);
    });
  });

  test('жалоба уходит с номером ответа', () async {
    await activated();
    replies = [says('bad'), {'items': <Object?>[], 'done': true}];
    await chat.send('a');
    final a = chat.entries.last as AiAnswerEntry;
    expect(await chat.report(a), isTrue);
    expect(event(1), {'type': 'report', 'seq': 1});
    expect(a.reported, isTrue);
  });

  test('жалоба уходит и тогда, когда сообщение ждёт повтора', () async {
    await activated();
    replies = [says('bad'), fails('upstream')];
    await chat.send('a');
    await chat.send('b');
    replies = [
      {'items': <Object?>[], 'done': true},
      says('ok'),
    ];
    final a = chat.entries.whereType<AiAnswerEntry>().first;
    expect(await chat.report(a), isTrue);
    expect(event(2), {'type': 'report', 'seq': 1});
    await chat.retry();
    expect(event(3)['text'], 'b');
  });

  test('номера прошлых разговоров: пять последних, без текущего', () async {
    await activated();
    final ids = <Object?>[];
    for (var i = 0; i < 7; i++) {
      replies = [says('ok')];
      await chat.send('m$i');
      ids.add(sent.last['conversation']);
      chat.newConversation();
    }
    replies = [says('ok'), says('ok')];
    await chat.send('last');
    await chat.send('again');
    final five = ids.reversed.take(5).toList();
    expect([sent.last['recent'], sent[sent.length - 2]['recent']], [five, five]);
    expect(sent.first['recent'], isEmpty);
    // Переживает перезапуск, выключение чата стирает.
    expect((await store.read()).recent, hasLength(6));
    replies = [<String, Object?>{'ok': true}];
    expect(await chat.turnOff(), isTrue);
    expect((await store.read()).recent, isEmpty);
  });

  test('уровень бота: по умолчанию высший, уходит в каждом шаге', () async {
    await activated();
    replies = [says('1'), says('2')];
    await chat.send('a');
    await chat.setLevel(AiLevel.medium);
    await chat.send('b');
    expect([sent[0]['level'], sent[1]['level']], ['high', 'medium']);
    expect((await store.read()).level, AiLevel.medium);
    await chat.setPermissions(const AiPermissions(bypass: false, logs: false));
    replies = [says('3')];
    await chat.send('c');
    expect(sent[2]['permissions'], {
      'all': false,
      'logs': false,
      'config': true,
      'change': true,
      'api': true,
      'keys': false,
    });
  });

  test('права по умолчанию и чтение прежнего файла', () async {
    AppLog.I.clear();
    expect((await store.read()).permissions.bypass, isTrue);
    expect(AppLog.I.entries, isEmpty, reason: 'файла ещё нет — не ошибка');
    for (final broken in ['{"token":"SECRET', '[]']) {
      await store.dir.create(recursive: true);
      await store.file.writeAsString(broken);
      AppLog.I.clear();
      expect((await store.read()).active, isFalse);
      expect(AppLog.I.entries.single.message,
          allOf(contains('the file of the chat'), isNot(contains('SECRET'))));
    }

    final p = AiPermissions.fromJson({'bypass': false, 'logs': false});
    expect([p.bypass, p.logs, p.config, p.change, p.api, p.keys],
        [false, false, true, true, true, false]);
    expect(
        AiPermissions.fromJson(const AiPermissions(keys: true).toJson()).keys,
        isTrue);
    expect(AiDataKind.parse('nope'), isNull);
  });
}
