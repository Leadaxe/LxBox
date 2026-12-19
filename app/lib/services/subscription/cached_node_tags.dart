/// Сырые теги узлов подписок по сохранённым ответам источников.
///
/// Узлы подписки в хранении не лежат, а импорту бэкапа нужны их имена:
/// добавленный сервер не берёт занятое (BACKUP.md §9 п. 2).
library;

import 'dart:isolate';

import '../../models/server_list.dart';
import '../app_log.dart';
import '../node_hash.dart';
import '../parser/body_decoder.dart';
import '../parser/parse_all.dart';
import '../parser/parse_env_snapshot.dart';
import 'http_cache.dart';

/// Адрес подписки из [lists] → сырые теги её узлов. Ответа в кэше нет —
/// подписки нет и в карте. Import-правила тег не меняют и здесь не нужны.
Future<Map<String, Set<String>>> cachedSubscriptionNodeTags(
    List<ServerList> lists) async {
  final out = <String, Set<String>>{};
  for (final l in lists) {
    if (l is! SubscriptionServers || out.containsKey(l.url)) continue;
    final body = await HttpCache.loadBody(l.url);
    if (body == null || body.isEmpty) continue;
    out[l.url] = await _tagsInWorker(body, ParseEnvSnapshot.capture());
  }
  return out;
}

/// Разбор тысяч узлов на main подвесил бы окно (§652); отказ воркера — тот же
/// разбор на main. Top-level: замыкание не тянет в воркер лишнего.
Future<Set<String>> _tagsInWorker(String body, ParseEnvSnapshot env) async {
  try {
    return await Isolate.run(() async {
      // Журнал разбора уже записан обновлением подписки.
      AppLog.I.capture = (_, _, _) {};
      await env.install();
      return _tags(body);
    }, debugName: 'node-tags');
  } catch (_) {
    return _tags(body);
  }
}

Set<String> _tags(String body) =>
    sourceNodeRawTags(parseAll(decode(body))).values.toSet();
