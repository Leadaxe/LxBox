import 'dart:convert';
import 'dart:io';

import 'package:lxbox/services/ai_chat/chat_store.dart';

/// Один разговор на диске — так, как о нём спрашивают тесты одного разговора.
extension OneConversation on AiChatStore {
  File chatFile(String key) => File('${dir.path}/chats/$key.json');

  /// Новейший из записанных; `null` — ни одного.
  Future<Map<String, dynamic>?> readConversation() async {
    final heads = (await readHeads()).entries.toList()
      ..sort((a, b) => b.value.last.compareTo(a.value.last));
    return heads.isEmpty ? null : await readChat(heads.first.key);
  }

  /// Положить файл разговора; без головы — файл сборки с одним разговором.
  Future<void> writeConversation(String json) async {
    final j = jsonDecode(json) as Map<String, dynamic>;
    if (j['head'] case final Map h) {
      return await writeChat('${h['conversation']}', json);
    }
    await dir.create(recursive: true);
    await File('${dir.path}/conversation.json').writeAsString(json);
  }
}
