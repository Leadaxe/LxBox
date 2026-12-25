import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../app_log.dart';
import 'ai_level.dart';
import 'model_usage.dart';
import 'own_model.dart';
import 'step_answer.dart';

export 'ai_level.dart';

/// Что бот делает без вопросов. [bypass] — всё; иначе включённое делает сам,
/// а о выключенном спрашивает карточкой.
class AiPermissions {
  const AiPermissions({
    this.bypass = true,
    this.logs = true,
    this.config = true,
    this.change = true,
    this.api = true,
    this.keys = false,
    this.links = false,
  });

  final bool bypass;
  final bool logs;
  final bool config;
  final bool change;

  /// Проверки и чтения через API; сведения о приложениях, устройстве и сети.
  final bool api;

  /// Отправлять ключ сервера или подписки туда, где он ещё не используется.
  final bool keys;

  /// Отправлять ссылки из сообщений человека, не спрашивая.
  final bool links;

  AiPermissions copyWith({
    bool? bypass,
    bool? logs,
    bool? config,
    bool? change,
    bool? api,
    bool? keys,
    bool? links,
  }) =>
      AiPermissions(
        bypass: bypass ?? this.bypass,
        logs: logs ?? this.logs,
        config: config ?? this.config,
        change: change ?? this.change,
        api: api ?? this.api,
        keys: keys ?? this.keys,
        links: links ?? this.links,
      );

  Map<String, Object?> toJson() => {
        'bypass': bypass,
        'logs': logs,
        'config': config,
        'change': change,
        'api': api,
        'keys': keys,
        'links': links,
      };

  factory AiPermissions.fromJson(Object? j) {
    bool on(String k) => j is! Map || j[k] != false;
    return AiPermissions(
      bypass: on('bypass'),
      logs: on('logs'),
      config: on('config'),
      change: on('change'),
      api: on('api'),
      // Нет в файле прежней сборки — спрашивать.
      keys: j is Map && j['keys'] == true,
      links: j is Map && j['links'] == true,
    );
  }
}

/// Когда спросить сервер о новом: срок по часам и числа из последнего ответа.
class AiPollTimes {
  const AiPollTimes({
    this.next,
    this.step = 0,
    this.waits = const [],
    this.spread,
    this.rest,
    this.asked,
    this.quiet = false,
  });

  /// Срок частого опроса; `null` — ещё не спрашивали.
  final DateTime? next;

  /// Через сколько секунд спросить, когда ждать нечего.
  final int? rest;

  /// Последний ответ сервера.
  final DateTime? asked;

  /// Сервер разговоров не помнит: частого опроса нет, пока человек не напишет.
  final bool quiet;

  /// Который из [waits] взять после следующего пустого ответа.
  final int step;

  /// Сроки в секундах и разброс последнего; пусто — сервер их ещё не назвал.
  final List<int> waits;
  final int? spread;

  /// Следующий частый срок.
  AiPollTimes at(DateTime next, int step) => AiPollTimes(
      next: next,
      step: step,
      waits: waits,
      spread: spread,
      rest: rest,
      asked: asked);

  AiPollTimes copyWith({
    List<int>? waits,
    int? spread,
    int? rest,
    DateTime? asked,
    bool? quiet,
  }) =>
      AiPollTimes(
          next: next,
          step: step,
          waits: waits ?? this.waits,
          spread: spread ?? this.spread,
          rest: rest ?? this.rest,
          asked: asked ?? this.asked,
          quiet: quiet ?? this.quiet);

  Map<String, Object?> toJson() => {
        'next': ?next?.millisecondsSinceEpoch,
        'step': step,
        if (waits.isNotEmpty) 'next_s': waits,
        'spread_s': ?spread,
        'rest_s': ?rest,
        'asked': ?asked?.millisecondsSinceEpoch,
        if (quiet) 'quiet': true,
      };

  static AiPollTimes? fromJson(Object? j) => j is! Map
      ? null
      : AiPollTimes(
          next: switch (j['next']) {
            final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
            _ => null,
          },
          step: switch (j['step']) { final int n when n > 0 => n, _ => 0 },
          waits: [
            if (j['next_s'] case final List l)
              for (final x in l)
                if (x is int && x > 0) x,
          ],
          spread: switch (j['spread_s']) { final int n => n, _ => null },
          rest: switch (j['rest_s']) { final int n when n > 0 => n, _ => null },
          asked: switch (j['asked']) {
            final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
            _ => null,
          },
          quiet: j['quiet'] == true);
}

/// Состояние чата на устройстве.
class AiChatDeviceState {
  const AiChatDeviceState({
    this.token,
    this.code,
    this.active = false,
    this.permissions = const AiPermissions(),
    this.server,
    this.relay,
    this.usedPct,
    this.level = AiLevel.high,
    this.recent = const [],
    this.ownOnly = false,
    this.own,
    this.ownDraft,
    this.services = const [],
    this.usage = const AiModelUsage(),
    this.account,
    this.poll,
    this.used = false,
    this.shown,
    this.closing = const [],
    this.extra = const {},
  });

  /// Ключ устройства. Есть и до активации: потерянный ответ сервера
  /// повторяется с тем же ключом. Общий с письмами в «L×Box»: человек писал —
  /// ключ остаётся и при выключенном чате.
  final String? token;

  /// Промокод — показать и скопировать в настройках чата. Нет у чата,
  /// включённого прежней версией.
  final String? code;
  final bool active;
  final AiPermissions permissions;

  /// Последний адрес сервера, полученный с GitHub.
  final String? server;
  final String? relay;

  /// Сколько процентов лимита кода израсходовано — из последнего ответа.
  final int? usedPct;
  final AiLevel level;

  /// Номера разговоров этого телефона, от новых к старым: по ним сервер даёт
  /// помощнику заметки о прошлых.
  final List<String> recent;

  /// Чат включён своей моделью: промокода нет, обычный режим закрыт.
  final bool ownOnly;

  /// «Своя модель» с ключом человека; `null` — не подключали.
  final AiOwnModel? own;

  /// Введено на экране «Своя модель», но ещё не подключено.
  final AiOwnModel? ownDraft;

  /// Другие сервисы, которые человек вводил: у каждого свои ключ и модели.
  /// Стираются вместе с чатом.
  final List<AiOwnModel> services;

  /// Запомнить [m] вместо прежней записи о том же месте; пустое не хранится.
  List<AiOwnModel> servicesWith(AiOwnModel? m) => m == null
      ? services
      : [
          if (!m.blank) m.turned(on: false),
          for (final s in services)
            if (s.provider.place != m.provider.place) s,
        ].take(kServices).toList();

  static const kServices = 10;

  /// Сколько запросов и токенов ушло своей модели.
  final AiModelUsage usage;

  /// Случайная метка этого включения чата: разговоры, начатые при другом,
  /// только читаются — серверу они уже чужие.
  final String? account;

  final AiPollTimes? poll;

  /// AI-чатом с этим ключом пользовались: у сервера могут быть разговоры и
  /// сообщения в них, даже если доступ отозван.
  final bool used;

  /// Показанные сообщения сервера, номер → когда, мс: он отдаёт их в каждом
  /// ответе. Одни на устройство: разговор удалят, а прочитанное не вернётся.
  /// `null` — у сборки, где они лежали в файлах разговоров.
  final Map<String, int>? shown;

  /// Закрытия удалённых разговоров, о которых сервер ещё не знает.
  final List<Map<String, Object?>> closing;

  /// Поля более новой сборки: переживают перезапись.
  final Map<String, Object?> extra;

  /// К чему сервер привязывает разговор, отпечатком. Сборка с одним разговором
  /// поля [account] не знает и стирает его: по отпечатку оно находится снова.
  String get bound {
    String short(String? s) => s == null || s.isEmpty
        ? ''
        : sha256.convert(utf8.encode(s)).toString().substring(0, 12);
    return '${short(token)}.${short(code)}';
  }

  /// Сколько номеров хранить: пять прошлых и текущий.
  static const kRecent = 6;

  AiChatDeviceState copyWith({
    String? token,
    String? code,
    bool? active,
    AiPermissions? permissions,
    String? server,
    String? relay,
    int? usedPct,
    AiLevel? level,
    List<String>? recent,
    bool? ownOnly,
    AiOwnModel? own,
    AiOwnModel? ownDraft,
    List<AiOwnModel>? services,
    AiModelUsage? usage,
    String? account,
    AiPollTimes? poll,
    bool? used,
    Map<String, int>? shown,
    List<Map<String, Object?>>? closing,
  }) =>
      AiChatDeviceState(
        token: token ?? this.token,
        code: code ?? this.code,
        active: active ?? this.active,
        permissions: permissions ?? this.permissions,
        server: server ?? this.server,
        relay: relay ?? this.relay,
        usedPct: usedPct ?? this.usedPct,
        level: level ?? this.level,
        recent: recent ?? this.recent,
        ownOnly: ownOnly ?? this.ownOnly,
        own: own ?? this.own,
        // Подключённому черновик не нужен.
        ownDraft: own != null || this.own != null
            ? null
            : ownDraft ?? this.ownDraft,
        services: services ?? this.services,
        usage: usage ?? this.usage,
        account: account ?? this.account,
        poll: poll ?? this.poll,
        used: used ?? this.used,
        shown: shown ?? this.shown,
        closing: closing ?? this.closing,
        extra: extra,
      );

  /// Без ключа устройства: сервер его забыл.
  AiChatDeviceState withoutToken() =>
      AiChatDeviceState.fromJson(jsonDecode(jsonEncode({
        ...toJson(),
        'token': null,
        'used': false,
        'poll': null,
        'closing': null,
      })) as Map<String, dynamic>);

  /// Без ключа своей модели: отвечает снова промокод.
  AiChatDeviceState withoutOwn() => AiChatDeviceState(
        token: token,
        code: code,
        active: active,
        permissions: permissions,
        server: server,
        relay: relay,
        usedPct: usedPct,
        level: level,
        recent: recent,
        services: [
          for (final s in services)
            if (s.provider.place != own?.provider.place) s,
        ],
        usage: usage,
        account: account,
        poll: poll,
        used: used,
        shown: shown,
        closing: closing,
        extra: extra,
      );

  Map<String, Object?> toJson() => {
        'token': ?token,
        'code': ?code,
        'active': active,
        'permissions': permissions.toJson(),
        'server': ?server,
        'relay': ?relay,
        'used_pct': ?usedPct,
        'level': level.name,
        if (recent.isNotEmpty) 'recent': recent,
        if (ownOnly) 'own_only': true,
        'own_model': ?own?.toJson(),
        'own_draft': ?ownDraft?.toJson(),
        if (services.isNotEmpty)
          'own_services': [for (final s in services) s.toJson()],
        if (usage.day.isNotEmpty) 'own_usage': usage.toJson(),
        'account': ?account,
        'poll': ?poll?.toJson(),
        if (used) 'used': true,
        'shown': ?shown,
        if (closing.isNotEmpty) 'closing': closing,
        ...extra,
      };

  static const _known = {
    'token', 'code', 'active', 'permissions', 'server', 'relay', 'used_pct',
    'level', 'recent', 'own_only', 'own_model', 'own_draft', 'own_services',
    'own_usage', 'account', 'poll', 'used', 'shown', 'closing',
  };

  factory AiChatDeviceState.fromJson(Map<String, dynamic> j) {
    final token = j['token'];
    final code = j['code'];
    final server = j['server'];
    final relay = j['relay'];
    final own = AiOwnModel.fromJson(j['own_model']);
    // Прежние сборки пускали адрес http://: модель выключена, но введённое
    // остаётся черновиком на её экране.
    final typed = own == null
        ? AiOwnModel.fromJson(j['own_model'], draft: true)
        : null;
    final refused =
        typed != null && aiIsPlainHttp(typed.provider.baseUrl) ? typed : null;
    return AiChatDeviceState(
      token: token is String && token.isNotEmpty ? token : null,
      code: code is String && code.isNotEmpty ? code : null,
      active: j['active'] == true &&
          token is String &&
          token.isNotEmpty &&
          !(refused != null && j['own_only'] == true),
      permissions: AiPermissions.fromJson(j['permissions']),
      server: server is String && server.isNotEmpty ? server : null,
      relay: relay is String && relay.isNotEmpty ? relay : null,
      level: AiLevel.parse(j['level']),
      ownOnly: j['own_only'] == true,
      own: own,
      ownDraft: refused?.turned(on: false) ??
          AiOwnModel.fromJson(j['own_draft'], draft: true),
      services: [
        if (j['own_services'] case final List l)
          for (final x in l)
            ?AiOwnModel.fromJson(x, draft: true),
      ],
      usage: AiModelUsage.fromJson(j['own_usage']),
      recent: [
        if (j['recent'] case final List l)
          for (final x in l.take(kRecent))
            if (x is String) x,
      ],
      usedPct: switch (j['used_pct']) { final int n => n, _ => null },
      account: switch (j['account']) {
        final String a when a.isNotEmpty => a,
        _ => null,
      },
      poll: AiPollTimes.fromJson(j['poll']),
      used: j['used'] == true,
      shown: switch (j['shown']) {
        final Map m => {
            for (final e in m.entries)
              if (e.value case final int ms) '${e.key}': ms,
          },
        _ => null,
      },
      closing: [
        if (j['closing'] case final List l) ...l.whereType<Map<String, dynamic>>(),
      ],
      extra: aiUnknownFields(j, _known),
    );
  }
}

/// Поля [j], которых эта сборка не знает.
Map<String, Object?> aiUnknownFields(
        Map<String, dynamic> j, Set<String> known) =>
    {
      for (final e in j.entries)
        if (!known.contains(e.key)) e.key: e.value,
    };

/// Начало первого вопроса в одну строку.
String aiChatTitle(String text) {
  const most = 120;
  final t = text.trim().replaceAll(RegExp(r'\s+'), ' ').runes;
  return t.length <= most
      ? String.fromCharCodes(t)
      : '${String.fromCharCodes(t.take(most - 1)).trimRight()}…';
}

/// Что списку и запуску нужно знать о разговоре: первый ключ его файла, `head`,
/// остального они не читают.
class AiChatHead {
  const AiChatHead({
    this.kind = '',
    this.conversation = '',
    this.title = '',
    this.last = 0,
    this.unseen = false,
    this.account = '',
    this.bound = '',
    this.gone = false,
    this.pending = false,
    this.deleted = false,
    this.finished = false,
    this.by = '',
    this.finish,
    this.broken = false,
    this.extra = const {},
  });

  /// Пусто — разговор с помощником. Другой вид — от более новой сборки: его не
  /// показываем, не меняем и не стираем.
  final String kind;

  /// Номер на сервере.
  final String conversation;
  final String title;

  /// Последний обмен с сервером, мс.
  final int last;
  final bool unseen;
  final String account;

  /// См. [AiChatDeviceState.bound].
  final String bound;

  /// Сервер разговора больше не знает.
  final bool gone;

  /// Есть незаконченное: на запуске читается весь файл.
  final bool pending;

  /// Удалён человеком, пока шло его изменение.
  final bool deleted;

  /// Закончен: человек, оценка, тишина или команда — [by].
  final bool finished;
  final String by;

  /// Закрытие, о котором сервер ещё не знает: последний номер шага.
  final int? finish;

  /// Файл не читается.
  final bool broken;

  /// Поля более новой сборки: переживают перезапись.
  final Map<String, Object?> extra;

  static const _assistant = 'assistant';
  bool get foreign => kind.isNotEmpty && kind != _assistant;

  static const _known = {
    'kind', 'conversation', 'title', 'last', 'unseen', 'account', 'bound',
    'gone', 'pending', 'deleted', 'state', 'by', 'finish',
  };

  Map<String, Object?> toJson() => {
        'kind': _assistant,
        'conversation': conversation,
        'title': title,
        'last': last,
        if (unseen) 'unseen': true,
        if (account.isNotEmpty) 'account': account,
        if (bound.isNotEmpty) 'bound': bound,
        if (gone) 'gone': true,
        if (pending) 'pending': true,
        if (deleted) 'deleted': true,
        'state': finished ? 'finished' : 'open',
        if (by.isNotEmpty) 'by': by,
        'finish': ?finish,
        ...extra,
      };

  factory AiChatHead.fromJson(Map<String, dynamic> j) {
    String text(String k) => switch (j[k]) { final String s => s, _ => '' };
    return AiChatHead(
      kind: text('kind'),
      conversation: text('conversation'),
      title: text('title'),
      last: switch (j['last']) { final num n => n.toInt(), _ => 0 },
      unseen: j['unseen'] == true,
      account: text('account'),
      bound: text('bound'),
      gone: j['gone'] == true,
      pending: j['pending'] == true,
      deleted: j['deleted'] == true,
      finished: j['state'] == 'finished',
      by: text('by'),
      finish: switch (j['finish']) { final int n => n, _ => null },
      extra: aiUnknownFields(j, _known),
    );
  }

  /// Голова файла сборки с одним разговором.
  factory AiChatHead.ofOld(Map<String, dynamic> j) {
    var title = '';
    if (j['entries'] case final List l) {
      for (final e in l) {
        if (e is Map && e['t'] == 'user' && e['text'] is String) {
          title = aiChatTitle(e['text'] as String);
          break;
        }
      }
    }
    return AiChatHead(
      conversation: '${j['conversation'] ?? ''}',
      title: title,
      last: switch (j['saved']) { final int n => n, _ => 0 },
      pending: true,
    );
  }
}

/// Файлы в `no_backup/`: ни системный бэкап, ни перенос на другой телефон, ни
/// бэкап и дамп приложения их не берут — второго устройства с тем же токеном
/// не появится, а права бота не приедут с чужого телефона.
class AiChatStore {
  AiChatStore(this.dir);

  final Directory dir;

  File get file => File('${dir.path}/state.json');

  /// Второй экземпляр: испорченный [file] не должен стоить человеку доступа.
  File get _copy => File('${dir.path}/state.json.bak');

  late final answers = AiAnswerFiles(dir);

  /// Подмена для тестов.
  static AiChatStore? debugOverride;

  static Future<AiChatStore> locate() async {
    final o = debugOverride;
    if (o != null) return o;
    final files = await getApplicationSupportDirectory();
    return AiChatStore(Directory('${files.parent.path}/no_backup/ai_chat'));
  }

  Future<AiChatDeviceState> read() async {
    final String why;
    try {
      if (!await file.exists()) return const AiChatDeviceState();
      final j = jsonDecode(await file.readAsString());
      if (j is Map<String, dynamic>) return AiChatDeviceState.fromJson(j);
      why = 'is not an object';
    } catch (e) {
      return await _readCopy('is not read (${e.runtimeType})');
    }
    return await _readCopy(why);
  }

  Future<AiChatDeviceState> _readCopy(String why) async {
    try {
      final j = jsonDecode(await _copy.readAsString());
      if (j is Map<String, dynamic>) {
        final s = AiChatDeviceState.fromJson(j);
        AppLog.I.warning('[ai-chat] the file of the chat $why: '
            'its copy is used');
        return s;
      }
    } catch (_) {
      // Второго экземпляра нет или он тоже испорчен.
    }
    AppLog.I.error('[ai-chat] the file of the chat $why: '
        'the chat is off, the code and the key are lost');
    return const AiChatDeviceState();
  }

  /// Две записи разом не должны делить временный файл.
  static int _seq = 0;

  static Future<void> _put(File f, String text) async {
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.${_seq++}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(f.path);
  }

  Future<void> write(AiChatDeviceState s) async {
    final json = jsonEncode(s.toJson());
    await _put(file, json);
    await _put(_copy, json);
  }

  // ─── разговоры ───

  Directory get _chats => Directory('${dir.path}/chats');
  static final _keyRe = RegExp(r'^[A-Za-z0-9_-]{1,80}$');
  File _chat(String key) => File('${_chats.path}/$key.json');

  /// Единственный разговор прежних сборок и он же после переноса: лежит до
  /// следующего запуска, пока новый файл не прочитан ещё раз.
  File get _old => File('${dir.path}/conversation.json');
  File get _moved => File('${dir.path}/conversation.json.old');

  /// Чей файл лежит в [_old] или [_moved]: удаляют разговор — уходит и он.
  final Map<String, File> _spare = {};

  /// Тестам: зовётся после каждого шага переноса. Бросок — процесс убит здесь.
  Future<void> Function(String step)? debugAfterStep;

  /// Перенести разговор прежней сборки в список.
  Future<void> adoptOld() async {
    try {
      if (await _moved.exists()) {
        final (key, text) = await _asChat(_moved);
        if (await _readable(key) || await _chat(key).exists() && text == null) {
          await _moved.delete();
        } else {
          AppLog.I.warning('[ai-chat] the moved conversation is not read: '
              'taken from the old file again');
          _spare[key] = _moved;
          await _place(key, _moved, text);
        }
      }
      if (await _old.exists()) {
        final (key, text) = await _asChat(_old);
        _spare[key] = _old;
        // Уже перенесён, а переименовать не успели: в новом файле то же.
        if (!await _readable(key)) await _place(key, _old, text);
        await debugAfterStep?.call('written');
        await _old.rename(_moved.path);
        _spare[key] = _moved;
      }
    } on FileSystemException catch (e) {
      // Места нет: разговор читается со старого места, перенос — в другой раз.
      AppLog.I.warning('[ai-chat] the conversation of the previous version '
          'is not moved: ${e.osError ?? e.message}');
    }
  }

  /// Номер и новый текст файла [f] прежней сборки; текста нет — файл испорчен
  /// и переносится как есть.
  Future<(String, String?)> _asChat(File f) async {
    final bytes = await f.readAsBytes();
    try {
      final j = jsonDecode(utf8.decode(bytes));
      if (j is Map<String, dynamic>) {
        final id = j['conversation'];
        if (id is String && _keyRe.hasMatch(id)) {
          return (
            id,
            jsonEncode({'head': AiChatHead.ofOld(j).toJson(), ...j}),
          );
        }
      }
    } on FormatException {
      // Ниже.
    }
    return ('old_${sha256.convert(bytes).toString().substring(0, 12)}', null);
  }

  /// Записать и прочитать назад: до этого прежний файл не трогать.
  Future<void> _place(String key, File from, String? text) async {
    final to = _chat(key);
    if (text == null) {
      await to.parent.create(recursive: true);
      await from.copy(to.path);
      if (await to.length() != await from.length()) {
        throw FileSystemException('written with an error', to.path);
      }
      return;
    }
    await _put(to, text);
    if (await to.readAsString() != text) {
      throw FileSystemException('written with an error', to.path);
    }
  }

  Future<bool> _readable(String key) async => await _decode(_chat(key)) != null;

  static Future<Map<String, dynamic>?> _decode(File f) async {
    try {
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    }
  }

  /// Головы разговоров по именам файлов. Нечитаемый файл тоже здесь.
  Future<Map<String, AiChatHead>> readHeads() async {
    final out = <String, AiChatHead>{};
    if (await _chats.exists()) {
      await for (final f in _chats.list()) {
        final name = f.uri.pathSegments.last;
        if (f is! File || !name.endsWith('.json')) continue;
        final key = name.substring(0, name.length - 5);
        if (_keyRe.hasMatch(key)) out[key] = await _readHead(f);
      }
    }
    for (final MapEntry(:key, value: f) in _spare.entries) {
      if (f.path != _old.path || out[key]?.broken == false) continue;
      final j = await _decode(f);
      if (j != null) out[key] = AiChatHead.ofOld(j);
    }
    return out;
  }

  static const _headKey = '{"head":';

  static Future<AiChatHead> _readHead(File f) async {
    try {
      final whole = await f.length();
      for (var size = 4096;; size *= 4) {
        final bytes = <int>[];
        await for (final b in f.openRead(0, size)) {
          bytes.addAll(b);
        }
        final text = utf8.decode(bytes, allowMalformed: size < whole);
        if (!text.startsWith(_headKey)) break;
        final end = _objectEnd(text, _headKey.length);
        if (end != null) {
          return AiChatHead.fromJson(
              jsonDecode(text.substring(_headKey.length, end))
                  as Map<String, dynamic>);
        }
        if (size >= whole) break;
      }
      // Голова не первая: файл писали не мы.
      final j = await _decode(f);
      if (j?['head'] case final Map<String, dynamic> h) {
        return AiChatHead.fromJson(h);
      }
      if (j != null && j['conversation'] is String) return AiChatHead.ofOld(j);
    } catch (e) {
      AppLog.I.warning('[ai-chat] a conversation is not read: ${e.runtimeType}');
    }
    var at = 0;
    try {
      at = (await f.lastModified()).millisecondsSinceEpoch;
    } catch (_) {
      // Файла уже нет.
    }
    return AiChatHead(last: at, broken: true);
  }

  /// Где кончается объект JSON, который начинается с [at]; `null` — дальше.
  static int? _objectEnd(String s, int at) {
    var depth = 0;
    var quoted = false;
    for (var i = at; i < s.length; i++) {
      final c = s[i];
      if (quoted) {
        if (c == r'\') {
          i++;
        } else if (c == '"') {
          quoted = false;
        }
      } else if (c == '"') {
        quoted = true;
      } else if (c == '{') {
        depth++;
      } else if (c == '}' && --depth == 0) {
        return i + 1;
      }
    }
    return null;
  }

  /// Весь файл разговора; `null` — его нет или он не читается.
  Future<Map<String, dynamic>?> readChat(String key) async =>
      await _decode(_chat(key)) ??
      switch (_spare[key]) { final f? => await _decode(f), _ => null };

  Future<void> writeChat(String key, String json) => _put(_chat(key), json);

  Future<void> eraseChat(String key) async {
    for (final f in [_chat(key), ?_spare.remove(key)]) {
      if (await f.exists()) await f.delete();
    }
  }

  // ─── письма в «L×Box» ───

  File get _letters => File('${dir.path}/author.json');

  Future<Map<String, dynamic>?> readLetters() => _decode(_letters);
  Future<void> writeLetters(String json) => _put(_letters, json);

  /// Стереть все разговоры с ответами; чужого вида — остаются.
  Future<void> eraseChats() async {
    for (final MapEntry(:key, value: head) in (await readHeads()).entries) {
      if (!head.foreign) await eraseChat(key);
    }
    for (final f in [_old, _moved]) {
      if (await f.exists()) await f.delete();
    }
    _spare.clear();
    await answers.keepOnly(null);
  }

  /// Незаконченная запись остаётся от убитого процесса.
  Future<void> sweepTemporary() async {
    for (final d in [dir, _chats]) {
      if (!await d.exists()) continue;
      await for (final f in d.list()) {
        if (f is File && f.path.endsWith('.tmp')) await f.delete();
      }
    }
  }

  /// 32 случайных байта в base64url.
  static String newToken([Random? random]) {
    final r = random ?? Random.secure();
    return base64Url
        .encode([for (var i = 0; i < 32; i++) r.nextInt(256)])
        .replaceAll('=', '');
  }
}
