import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../app_log.dart';
import '../subscription/user_agent.dart';

/// Адрес сервера чата по умолчанию.
const kAiChatServer = String.fromEnvironment(
  'LXBOX_AI_CHAT_URL',
  defaultValue: 'https://chat.lxbox-bot.workers.dev',
);

/// Файл с новым адресом: сервер переезжает без выпуска приложения.
const _kAddressUrl = String.fromEnvironment(
  'LXBOX_AI_CHAT_ADDRESS_URL',
  defaultValue:
      'https://raw.githubusercontent.com/Leadaxe/LxBox/main/app/assets/ai_chat.json',
);

/// Версия протокола.
const kAiChatProtocol = 1;

/// Ответ сервера: конверт с `items` или с `error`.
final class AiChatReply {
  const AiChatReply({
    this.items = const [],
    this.done = true,
    this.errorCode,
    this.errorMessage = '',
    this.error = const {},
    this.usedPct,
  });

  final List<Map<String, dynamic>> items;

  /// Модель закончила ход; `false` — ждёт данных или результатов.
  final bool done;
  final String? errorCode;
  final String errorMessage;

  /// Объект ошибки целиком: `retry_at`, `limit`.
  final Map<String, dynamic> error;

  /// Израсходовано лимита кода, %.
  final int? usedPct;

  DateTime? get retryAt {
    final v = error['retry_at'];
    return v is num
        ? DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000)
        : null;
  }

  /// `null` — это не ответ сервера чата (страница прокси, обрыв).
  static AiChatReply? parse(String body) {
    final Object? j;
    try {
      j = jsonDecode(body);
    } on FormatException {
      return null;
    }
    if (j is! Map<String, dynamic> || j['v'] == null) return null;
    final l = j['limit'];
    final pct = l is Map ? l['used_percent'] : null;
    final e = j['error'];
    final used = pct is num
        ? pct.toInt().clamp(0, 100)
        : e is Map && e['code'] == 'code_limit'
            ? 100
            : null;
    if (e is Map<String, dynamic>) {
      final m = e['message'];
      return AiChatReply(
        errorCode: '${e['code']}',
        errorMessage: m is String ? m : '',
        error: e,
        usedPct: used,
      );
    }
    final items = j['items'];
    return AiChatReply(
      items: [
        if (items is List)
          for (final i in items)
            if (i is Map<String, dynamic>) i,
      ],
      done: j['done'] != false,
      usedPct: used,
    );
  }
}

/// Запросы к серверу чата. `null` вместо ответа — связи нет.
class AiChatClient {
  AiChatClient({http.Client Function()? client})
      : _newClient = client ??
            (() => IOClient(HttpClient()
              ..connectionTimeout = const Duration(seconds: 15)));

  final http.Client Function() _newClient;

  /// Модель думает долго, поток ответа протокол не предусматривает.
  static const _chatTimeout = Duration(minutes: 5);
  static const _shortTimeout = Duration(seconds: 30);

  Future<AiChatReply?> activate(
    String server, {
    required String code,
    required String token,
    required Map<String, Object?> app,
  }) =>
      _post(server, '/v1/activate',
          jsonEncode({'v': kAiChatProtocol, 'code': code, 'token': token, 'app': app}),
          timeout: _shortTimeout);

  Future<AiChatReply?> deactivate(String server, String token) =>
      _post(server, '/v1/deactivate', '{}',
          token: token, timeout: _shortTimeout);

  Future<AiChatReply?> chat(String server, String token, String body) =>
      _post(server, '/v1/chat', body, token: token, timeout: _chatTimeout);

  Future<AiChatReply?> _post(
    String server,
    String path,
    String body, {
    String? token,
    required Duration timeout,
  }) async {
    final client = _newClient();
    try {
      final r = await client
          .post(
            Uri.parse('$server$path'),
            headers: {
              'content-type': 'application/json',
              'user-agent': resolveAppUserAgent(),
              if (token != null) 'authorization': 'Bearer $token',
            },
            body: body,
          )
          .timeout(timeout);
      final reply = AiChatReply.parse(utf8.decode(r.bodyBytes));
      AppLog.I.info('[ai-chat] server $path → ${r.statusCode}'
          '${reply?.errorCode == null ? '' : ' ${reply!.errorCode}'}');
      return reply;
    } catch (e) {
      AppLog.I.warning('[ai-chat] server $path: no answer (${e.runtimeType})');
      return null;
    } finally {
      client.close();
    }
  }

  /// Свежий адрес с GitHub; `null` — файла нет, он пуст или нет связи.
  Future<String?> fetchAddress() async {
    final client = _newClient();
    try {
      final r = await client.get(Uri.parse(_kAddressUrl), headers: {
        'user-agent': resolveAppUserAgent()
      }).timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(r.body);
      final s = j is Map ? j['server'] : null;
      if (s is! String) return null;
      final u = Uri.tryParse(s);
      if (u == null || u.scheme != 'https' || u.host.isEmpty) return null;
      return s.replaceFirst(RegExp(r'/+$'), '');
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }
}
