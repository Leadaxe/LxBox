import 'dart:convert';

import 'package:share_plus/share_plus.dart';

import '../../services/ai_chat/chat_controller.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/version_info.dart';
import 'ai_chat_cards.dart';
import 'ai_chat_text.dart';

/// Разговор текстом: сообщения и строка на каждое действие помощника. Ответы
/// приложения сюда не входят, ключи — именами, как на экране.
String aiChatTranscript(AiChatController chat, {DateTime? at}) {
  final when = (at ?? DateTime.now()).toString().substring(0, 16);
  final out = ['L×Box ${VersionInfo.I.version} · AI chat · $when\nID ${chat.supportId}'];
  for (final e in chat.entries) {
    switch (e) {
      case AiUserEntry():
        out.add('${getLocalText.s("You")}:\n${e.text}');
      case AiAnswerEntry():
        if (e.text.isEmpty) continue;
        out.add('${getLocalText.s("Assistant")}:\n${aiPresent(e.labels, e.text, newKeys: false)}');
      case AiDataEntry():
        final what = [for (final k in e.what) aiDataTitle(k)].join(', ');
        out.add(e.state == AiCardState.done
            ? '✓ ${getLocalText.s("Sent: %s", what)}'
            : '✗ ${getLocalText.s("Data request")}: $what');
      case AiRunEntry():
        out.add([
          for (final (i, c) in e.calls.indexed)
            [
              e.results[i]?.ok ?? false ? '✓' : '✗',
              aiPresent(e.labels, c.label, newKeys: false),
              if (e.changes) aiPresent(e.labels, '${c.method} ${c.api}', newKeys: false),
              if (e.results[i] case final r? when !r.skipped) '· ${r.status}',
              if (e.state == AiCardState.cancelled)
                '· ${getLocalText.s("Cancelled")}',
            ].join(' '),
        ].join('\n'));
      case AiVpnBackEntry():
        out.add(aiVpnBackText(e));
      case AiStoppedEntry():
        out.add('■ ${getLocalText.s("Stopped")}');
      case AiResumedEntry():
        out.add('✓ ${aiResumedText()}');
      case AiAsksFirstEntry():
        out.add('✓ ${aiAsksFirstText()}');
      case AiSavedEntry():
        out.add('✓ ${aiSavedText(e)}');
      case AiUndoneEntry():
        out.add('↩ ${aiUndoneText(e)}');
      case AiLaterEntry():
        out.add('${getLocalText.s("Assistant")} '
            '(${getLocalText.s("asked later")}, '
            '${e.at.toString().substring(11, 16)}):\n${e.text}');
      case AiMessageEntry():
        out.add('${e.team ? aiTeamName() : getLocalText.s("Assistant")} '
            '(${e.at.toString().substring(0, 16)}):\n'
            '${aiPresent(e.labels, e.text, newKeys: false)}');
      case AiCompressedEntry(outcome: AiCompressOutcome.done):
        out.add('✓ ${aiCompressedText(AiCompressOutcome.done)}');
      case AiCompressedEntry():
      case AiRatingEntry():
      case AiNoticeEntry():
      case AiUnknownEntry():
        break;
    }
  }
  return chat.withoutOwnKey('${out.join('\n\n')}\n');
}

/// Файлом: длинный разговор мессенджер разбил бы на части.
Future<void> shareAiChat(AiChatController chat) async {
  final now = DateTime.now();
  final stamp = now.toString().substring(0, 16).replaceAll(RegExp(r'[ :]'), '-');
  final name = 'lxbox-ai-chat-$stamp.txt';
  await SharePlus.instance.share(ShareParams(
    files: [
      XFile.fromData(utf8.encode(aiChatTranscript(chat, at: now)),
          name: name, mimeType: 'text/plain'),
    ],
    fileNameOverrides: [name],
    subject: name,
  ));
}
