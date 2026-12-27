import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/home_controller.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/tunnel_status.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/chat_client.dart';
import 'package:lxbox/services/ai_chat/chat_controller.dart';
import 'package:lxbox/services/ai_chat/chat_store.dart';
import 'package:lxbox/services/ai_chat/step_guard.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/transport/response.dart';
import 'package:lxbox/services/debug/transport/router.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../assistant/assistant_fixtures.dart';

/// Телефон: настройки (список правил), снимки с их содержимым и VPN, который
/// работает либо на сохранённых настройках ([live]), либо ещё на прежних.
class Phone extends AiStepSystem {
  List<String> rules = [];

  /// На чём работает VPN.
  List<String> running = [];
  bool live = true;
  bool network = true;
  bool failTake = false;
  final Map<String, List<String>> snaps = {};
  final log = <String>[];

  List<String> get works => live ? rules : running;

  @override
  Future<void> take(String name) async {
    snaps.remove(name); // как на деле: прежний снимок уходит до нового
    await Future<void>.delayed(Duration.zero);
    if (failTake) throw const FileSystemException('no space');
    snaps[name] = [...rules];
    log.add('take $name');
  }

  @override
  Future<String?> restore(String name) async {
    final s = snaps[name];
    if (s == null) throw StateError('snapshot is gone');
    await Future<void>.delayed(Duration.zero);
    rules = [...s];
    running = [...s];
    log.add('restore $name');
    return null;
  }

  @override
  Future<void> delete(String name) async {
    snaps.remove(name);
    log.add('delete $name');
  }

  @override
  Future<bool> has(String name) async => snaps.containsKey(name);
  @override
  Future<bool> applied({bool wait = true}) async =>
      live || '$running' == '$rules';
  @override
  Future<AiVpnMark> vpnMark() async =>
      (reloadsSent: 0, reloadsDone: 0, status: TunnelStatus.connected);
  @override
  Future<bool> vpnSettled(AiVpnMark mark, {bool starting = false}) async =>
      false;
  @override
  Future<T> watched<T>(Future<T> Function() body, void Function() onEdit) =>
      body();
  @override
  Future<bool> hasNetwork() async => network;
  @override
  Future<String> fingerprint() async => '${rules.join(',')}::on';
}

/// Диск, у которого видно, что чтение ещё идёт.
class _Store extends AiChatStore {
  _Store(super.dir, this._bench);
  final Bench _bench;

  Future<T> _read<T>(Future<T> Function() f) => _bench._doing(f);
  @override
  Future<AiChatDeviceState> read() => _read(super.read);
  @override
  Future<Map<String, AiChatHead>> readHeads() => _read(super.readHeads);
  @override
  Future<Map<String, dynamic>?> readChat(String key) =>
      _read(() => super.readChat(key));
  @override
  Future<Map<String, dynamic>?> readLetters() => _read(super.readLetters);
}

/// Чат с несколькими разговорами. Правило с «bad» в имени обрывает связь, как
/// только VPN начинает на нём работать.
class Bench {
  Bench(this.dir);

  final Directory dir;
  late AiChatStore store = _Store(dir, this);

  /// Сколько чтений, опросов и писем идёт сейчас и сколько их было.
  int _going = 0, _done = 0;
  Future<T> _doing<T>(FutureOr<T> Function() f) async {
    _going++;
    try {
      return await f();
    } finally {
      _going--;
      _done++;
    }
  }

  /// Для тестов экрана: идёт ли что-то и сколько уже прошло.
  (bool, int) get work => (_going > 0, _done);

  /// Начатое закончилось: чтения, опросы, письма и записи. Ждёт событий, а не
  /// времени: занятая машина делает то же дольше.
  Future<void> quiet() async {
    for (var i = 0, still = 0; i < 2000 && still < 5; i++) {
      final was = _done;
      await Future<void>.delayed(const Duration(milliseconds: 2));
      still = _going == 0 && _done == was ? still + 1 : 0;
    }
    await chat.saved;
  }
  final phone = Phone();
  late AiChatController chat = create();
  DateTime clock = DateTime(2026, 12, 25, 12);

  /// Что ушло серверу.
  final sent = <Map<String, dynamic>>[];

  /// Ответы — по первому сообщению разговора: чей ответ, видно сразу.
  final Map<String, List<Object?>> replies = {};
  final Map<String, String> _names = {};

  /// Что случается, пока идёт вызов API и пока сервер думает.
  FutureOr<void> Function(String call)? onApi;
  FutureOr<void> Function(String talk)? onChat;
  bool up = true;

  /// Через сколько после подключения VPN опрос повторится.
  Duration pollAfterVpn = const Duration(milliseconds: 30);

  /// Тела запросов опроса и что на них отвечает сервер; `null` — обрыв.
  final polls = <Map<String, dynamic>>[];
  late FutureOr<Map<String, Object?>?> Function(Map<String, dynamic> body)
      onPoll = (body) {
    for (final f in body['finish'] as List? ?? const []) {
      _finished.add('${(f as Map)['conversation']}');
    }
    return {
      'v': 1,
      'dialogs': [
        for (final id in _names.keys)
          {
            'conversation': id,
            'state': _finished.contains(id) ? 'finished' : 'open',
          },
      ],
      'next_s': [600, 1800, 7200], 'spread_s': 0, 'rest_s': 86400,
    };
  };
  final _finished = <String>{};

  /// Запросы писем в «L×Box» с ключом устройства и ответ на них.
  final letters = <Map<String, dynamic>>[];
  FutureOr<Map<String, Object?>?> Function(Map<String, dynamic> body) onLetter =
      (b) => b['check'] == true
          ? {'v': 1, 'accepts': true}
          : {'v': 1, 'ok': true, 'id': b['id'], 'at': 1798240000};

  /// Прочие запросы: путь и тело.
  final others = <(String, String)>[];

  /// Статистика использования.
  bool stats = false;

  /// Что телефон добавляет к письму.
  Map<String, Object?> details = {};

  /// Прямого пути нет, ретранслятор отвечает.
  bool relayOnly = false;

  Map<String, dynamic> get savedPoll =>
      (jsonDecode(store.file.readAsStringSync()) as Map)['poll']
          as Map<String, dynamic>;

  /// Через сколько минут следующий опрос.
  Future<double> nextPoll() async {
    await chat.saved;
    return ((savedPoll['next'] as int) - clock.millisecondsSinceEpoch) / 60000;
  }

  /// Номер разговора [title] на сервере.
  String serverId(String title) => sent
      .lastWhere((s) => s['talk'] == title)['conversation'] as String;

  bool get _linked => up && !phone.works.any((r) => r.contains('bad'));

  String _nameOf(Map<String, dynamic> body) {
    final id = body['conversation'] as String;
    for (final e in body['events'] as List) {
      if (e is Map && e['type'] == 'message') {
        _names.putIfAbsent(id, () => '${e['text']}');
        _finished.remove(id);
      }
    }
    return _names[id] ?? '?';
  }

  AiChatController create() => AiChatController(
        now: () => clock,
        system: phone,
        store: () async => store,
        turnStatisticsOn: () async => stats = true,
        statisticsAreOn: () async => stats,
        letterDetails: () async => details,
        retryDelays: const [],
        pollAfterVpn: pollAfterVpn,
        times: const AiGuardTimes(
          pingEvery: Duration(milliseconds: 1),
          pingFor: Duration(milliseconds: 5),
          networkEvery: Duration(milliseconds: 1),
          networkFor: Duration(milliseconds: 5),
          lateEvery: Duration(milliseconds: 10),
          vpnGrace: Duration(milliseconds: 1),
        ),
        client: AiChatClient(
          client: () => MockClient((req) async {
            if (req.url.host == 'script.google.com' && relayOnly) {
              final j = jsonDecode(req.body) as Map;
              if (j['path'] == '/v1/author') {
                letters.add({...j['body'] as Map<String, dynamic>, 'relay': true});
                return http.Response.bytes(
                    utf8.encode(jsonEncode({
                      'status': 200,
                      'body': await onLetter(letters.last),
                    })),
                    200);
              }
              if (j['path'] == '/v1/poll') {
                polls.add({...j['body'] as Map<String, dynamic>, 'relay': true});
                return http.Response.bytes(
                    utf8.encode(jsonEncode({
                      'status': 200,
                      'body': await onPoll(polls.last),
                    })),
                    200);
              }
            }
            if (relayOnly &&
                const ['/v1/poll', '/v1/author'].contains(req.url.path)) {
              throw const SocketException('no way');
            }
            if (req.url.host == 'script.google.com' || !_linked) {
              throw const SocketException('no link');
            }
            if (req.url.path == '/health') {
              return http.Response('{"ok":true}', 200);
            }
            if (req.method == 'GET') return http.Response('', 404);
            if (req.url.path == '/v1/poll') {
              polls.add({
                ...jsonDecode(req.body) as Map<String, dynamic>,
                'auth': req.headers['authorization'],
              });
              final r = await _doing(() => onPoll(polls.last));
              if (r == null) throw const SocketException('cut');
              return http.Response.bytes(utf8.encode(jsonEncode(r)), 200);
            }
            if (req.url.path == '/v1/author') {
              letters.add({
                ...jsonDecode(req.body) as Map<String, dynamic>,
                'auth': req.headers['authorization'],
              });
              final r = await _doing(() => onLetter(letters.last));
              if (r == null) throw const SocketException('cut');
              return http.Response.bytes(utf8.encode(jsonEncode(r)), 200);
            }
            others.add((req.url.path, req.body));
            if (req.url.path != '/v1/chat') {
              return http.Response('{"v":1,"ok":true}', 200);
            }
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final name = _nameOf(body);
            sent.add({...body, 'talk': name});
            await onChat?.call(name);
            if (!_linked) throw const SocketException('no link');
            final r = replies[name]?.removeAt(0);
            if (r == null) throw const SocketException('cut');
            return http.Response.bytes(
                utf8.encode(jsonEncode({'v': 1, ...r as Map})), 200);
          }),
        ),
        runner: (labels, collect) => AiBatchRunner(
          labels: labels,
          collectSecrets: collect,
          router: Router()
            ..mount('/state', (req, _) async {
              await onApi?.call('GET /state');
              return const JsonResponse({'ok': true});
            })
            ..mount('/subs', (req, _) async => const JsonResponse({'ok': true}))
            ..mount('/action', (req, _) async {
              await onApi?.call('POST ${req.path}');
              phone.running = [...phone.rules];
              return const JsonResponse({'ok': true});
            })
            ..mount('/rules', (req, _) async {
              final name = '${jsonDecode(utf8.decode(req.body))['name']}';
              await onApi?.call('POST $name');
              phone.rules = [...phone.rules, name];
              return const JsonResponse({'ok': true});
            }),
        ),
      );

  static Map<String, Object?> says(String t) => {
        'items': [
          {'type': 'text', 'text': t},
        ],
        'done': true,
      };

  static Map<String, Object?> runs(String id, List<Map<String, Object?>> calls,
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
  static Map<String, Object?> rule(String name) => {
        'label': name, 'method': 'POST', 'api': '/rules',
        'body': {'name': name},
      };
  static const read = {'label': 'Read', 'method': 'GET', 'api': '/state'};
  static const del = {'label': 'D', 'method': 'DELETE', 'api': '/subs/old'};

  static Map<String, Object?> fails(String code) => {
        'error': {'code': code, 'message': code},
      };

  Future<void> on({bool bypass = true}) async {
    await store.write(AiChatDeviceState(
        token: 't' * 43,
        code: 'AB2C-3D4E-5FGH',
        active: true,
        permissions: bypass
            ? const AiPermissions()
            : const AiPermissions(bypass: false, change: false)));
    await chat.load();
  }

  /// Новый разговор, начатый словами [name]; ответ на всё — «ok [name]».
  /// Возвращает его номер.
  Future<String> talk(String name, [List<Object?>? answers]) async {
    chat.newConversation();
    replies[name] = answers ?? [says('ok $name')];
    await chat.send(name);
    clock = clock.add(const Duration(minutes: 1));
    return chat.chatId!;
  }

  /// Закрыть приложение и открыть снова; [killed] — диск, каким он был в миг
  /// гибели процесса.
  Future<void> restart({Directory? killed}) async {
    await chat.saved;
    chat.dispose();
    if (killed != null) {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      copy(killed, dir);
    }
    store = _Store(dir, this);
    chat = create();
    await chat.load();
  }

  /// Диск чата на этот миг.
  Directory snapshot() {
    final to = Directory('${dir.path}_${_shots++}');
    copy(dir, to);
    addTearDown(() {
      if (to.existsSync()) to.deleteSync(recursive: true);
    });
    return to;
  }

  int _shots = 0;

  static void copy(Directory from, Directory to) {
    to.createSync(recursive: true);
    for (final e in from.listSync()) {
      final name = e.path.substring(from.path.length + 1);
      if (e is Directory) {
        copy(e, Directory('${to.path}/$name'));
      } else if (e is File && !name.endsWith('.tmp')) {
        e.copySync('${to.path}/$name');
      }
    }
  }

  List<String> get titles => [for (final c in chat.chats) c.title];
  AiChatLine line(String title) =>
      chat.chats.firstWhere((c) => c.title == title);
  List<String> get answers => [
        for (final e in chat.entries)
          if (e is AiAnswerEntry) e.text,
      ];
  List<AiRunEntry> get cards =>
      chat.entries.whereType<AiRunEntry>().where((e) => e.changes).toList();
  bool has(AiNoticeKind k) =>
      chat.entries.any((e) => e is AiNoticeEntry && e.kind == k);

  /// События, ушедшие в разговор [talk].
  List<Map> eventsOf(String talk) => [
        for (final s in sent)
          if (s['talk'] == talk) ...(s['events'] as List).cast<Map>(),
      ];

  static Future<void> until(bool Function() ok, [String? what]) async {
    for (var i = 0; i < 5000 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(ok(), isTrue, reason: what);
  }

  /// Ничего не идёт ни в одном разговоре.
  Future<void> calm() async {
    await until(() => !chat.chats.any((c) => c.busy) && !chat.busy, 'calm');
    await chat.saved;
  }
}

/// Стенд на один тест.
Future<Bench> bench() async {
  await setUpTempStorage();
  SettingsStorage.configDirty = false;
  DebugRegistry.I.home = HomeController();
  DebugRegistry.I.sub = SubscriptionController();
  final dir = await Directory.systemTemp.createTemp('ai_chats_');
  final b = Bench(dir);
  // Звено записи, начатое во времени виджет-теста, после него уже не кончится.
  Future<void> saved() => b.chat.saved
      .then((_) {})
      .timeout(const Duration(seconds: 1), onTimeout: () {});
  addTearDown(() async {
    await saved();
    b.chat.dispose();
    await saved();
    DebugRegistry.I.home?.dispose();
    DebugRegistry.I.sub?.dispose();
    DebugRegistry.I.home = null;
    DebugRegistry.I.sub = null;
    if (dir.existsSync()) await dir.delete(recursive: true);
  });
  return b;
}
