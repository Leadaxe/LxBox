import 'dart:convert';
import 'dart:io';
import 'dart:math';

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
  });

  /// Токен устройства. Есть и до активации: потерянный ответ сервера
  /// повторяется с тем же токеном.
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
      );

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
    );
  }
}

/// Файл в `no_backup/`: ни системный бэкап, ни перенос на другой телефон, ни
/// бэкап и дамп приложения его не берут — второго устройства с тем же токеном
/// не появится, а права бота не приедут с чужого телефона.
class AiChatStore {
  AiChatStore(this.dir);

  final Directory dir;

  File get file => File('${dir.path}/state.json');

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
    try {
      if (!await file.exists()) return const AiChatDeviceState();
      final j = jsonDecode(await file.readAsString());
      if (j is Map<String, dynamic>) return AiChatDeviceState.fromJson(j);
      AppLog.I.error('[ai-chat] the file of the chat is not an object: '
          'the chat is off, the code and the key are lost');
    } catch (e) {
      AppLog.I.error('[ai-chat] the file of the chat is not read '
          '(${e.runtimeType}): the chat is off, the code and the key are lost');
    }
    return const AiChatDeviceState();
  }

  Future<void> write(AiChatDeviceState s) async {
    await dir.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(s.toJson()), flush: true);
    await tmp.rename(file.path);
  }

  File get _conversation => File('${dir.path}/conversation.json');

  /// Текущий разговор; `null` — его нет или файл не прочитать.
  Future<Map<String, dynamic>?> readConversation() async {
    try {
      if (!await _conversation.exists()) return null;
      final j = jsonDecode(await _conversation.readAsString());
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    }
  }

  /// `null` — разговор стёрт.
  Future<void> writeConversation(String? json) async {
    if (json == null) {
      if (await _conversation.exists()) await _conversation.delete();
      return;
    }
    await dir.create(recursive: true);
    final tmp = File('${_conversation.path}.tmp');
    await tmp.writeAsString(json, flush: true);
    await tmp.rename(_conversation.path);
  }

  /// 32 случайных байта в base64url.
  static String newToken([Random? random]) {
    final r = random ?? Random.secure();
    return base64Url
        .encode([for (var i = 0; i < 32; i++) r.nextInt(256)])
        .replaceAll('=', '');
  }
}
