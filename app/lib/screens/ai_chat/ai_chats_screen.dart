import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/ai_chat/chat_controller.dart';
import '../../services/format_utils.dart' show formatTimeHm;
import '../../services/l10n/locale_controller.dart';
import '../../services/lxbox_chat/lxbox_chat.dart';
import '../../services/nudges/nudge_nav.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/safe_bottom.dart';
import '../../widgets/ui_helpers.dart';
import '../lxbox_chat_screen.dart';
import 'ai_chat_screen.dart';

/// «Удалить разговор?» — из списка и с экрана самого разговора.
Future<bool> askDeleteAiChat(BuildContext context) async =>
    await showDeleteConfirmDialog(context,
        title: getLocalText.s("Delete the conversation?"),
        message: getLocalText.s("It will disappear from this phone. On the server the conversation is kept for up to 30 days after the last message.")) ??
    false;

/// День последнего обмена: сегодня — со временем, если за ним ничего не стоит.
String aiChatDay(DateTime at, DateTime now, {required bool clock}) {
  // По UTC: сутки перевода часов короче других.
  int day(DateTime t) =>
      DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
  final days = day(now) - day(at);
  if (days == 0) {
    return clock
        ? getLocalText.s("today, %s", formatTimeHm(at))
        : getLocalText.s("today");
  }
  if (days == 1) return getLocalText.s("yesterday");
  return (at.year == now.year ? DateFormat.MMMMd() : DateFormat.yMMMMd())
      .format(at);
}

/// Что под названием разговора: день и то, что в нём важно.
String aiChatAbout(AiChatLine c, DateTime now) {
  final state = c.waits
      ? getLocalText.s("waiting for you")
      : c.busy
          ? getLocalText.s("answering…")
          : c.answered
              ? getLocalText.s("there is an answer")
              : c.readOnly != null
                  ? getLocalText.s("read only")
                  : c.finished
                      ? getLocalText.s("ended")
                      : null;
  return [aiChatDay(c.last, now, clock: state == null), ?state].join(' · ');
}

/// «Чаты» (802): первым всегда «L×Box», под ним разговоры с помощником, новые
/// сверху.
class AiChatsScreen extends StatefulWidget {
  const AiChatsScreen({super.key, required this.buildScreen, this.chat});

  /// Экран по внутренней ссылке ответа; `null` — кнопка не показывается.
  final Widget? Function(NudgeLinkAction action) buildScreen;
  final AiChatController? chat;

  @override
  State<AiChatsScreen> createState() => _AiChatsScreenState();
}

class _AiChatsScreenState extends State<AiChatsScreen> {
  AiChatController get _chat => widget.chat ?? AiChatController.I;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _chat.entered();
    unawaited(_chat.open());
    unawaited(LxboxChat.I.load());
  }

  @override
  void dispose() {
    _chat.left();
    super.dispose();
  }

  Future<void> _show(Future<bool> Function() pick, {bool compress = false}) async {
    if (_opening) return;
    _opening = true;
    try {
      if (!await pick() || !mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
          settings: const RouteSettings(name: kAiChatRouteName),
          builder: (_) =>
              AiChatScreen(
                  chat: widget.chat,
                  buildScreen: widget.buildScreen,
                  compress: compress)));
    } finally {
      _opening = false;
    }
  }

  Future<void> _menu(AiChatLine c) => showAppBottomSheet<void>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // Недоступно, пока помощник занят или ждёт решения.
            if (_chat.active && c.readOnly == null)
              ListTile(
                leading: const Icon(Icons.compress),
                title: Text(getLocalText.s("Compress conversation")),
                enabled: !c.busy && !c.waits,
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_show(() => _chat.openChat(c.id), compress: true));
                },
              ),
            if (_chat.active && !c.finished && c.readOnly == null)
              ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: Text(getLocalText.s("End conversation")),
                enabled: c.canFinish,
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_chat.finishChat(c.id));
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(getLocalText.s("Delete conversation")),
              onTap: () async {
                Navigator.pop(ctx);
                if (await askDeleteAiChat(context)) _chat.deleteChat(c.id);
              },
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(getLocalText.s("Chats"))),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _show(() async {
            await _chat.load();
            _chat.closed ? _chat.enterAnotherCode() : _chat.newConversation();
            return true;
          }),
          icon: const Icon(Icons.add_comment_outlined),
          label: Text(getLocalText.s("Ask AI")),
        ),
        body: ListenableBuilder(
          listenable: Listenable.merge([_chat, LxboxChat.I]),
          builder: (context, _) {
            final chats = _chat.chats;
            if (!_chat.loaded || chats.isEmpty) {
              return Column(children: [
                _lxbox(context),
                Expanded(
                  child: _chat.loaded
                      ? const _NoChats()
                      : const Center(child: CircularProgressIndicator()),
                ),
              ]);
            }
            return ListView(
              // Последняя строка не должна остаться под кнопкой.
              padding: const EdgeInsets.only(bottom: 88)
                  .withSafeBottom(context),
              children: [
                _lxbox(context),
                for (final c in chats) _row(context, c),
              ],
            );
          },
        ),
      );

  /// Закреплён: ни удалить, ни закончить.
  Widget _lxbox(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final unseen = LxboxChat.I.unseen || _chat.letters.unseen;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: cs.outlineVariant)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          leading: const Icon(Icons.push_pin_outlined),
          title: Text(kLxboxChatName,
              style: unseen
                  ? const TextStyle(fontWeight: FontWeight.w600)
                  : null),
          subtitle: Text(
            lxboxChatLast(_chat) ?? getLocalText.s("No messages yet"),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: unseen
              ? const Icon(Icons.circle, size: 10, color: Colors.orange)
              : null,
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              settings: const RouteSettings(name: kAiChatRouteName),
              builder: (_) => LxboxChatScreen(
                  chat: widget.chat, buildScreen: widget.buildScreen))),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, AiChatLine c) => ListTile(
        key: ValueKey(c.id),
        leading: Icon(c.finished
            ? Icons.check_circle_outline
            : Icons.chat_bubble_outline),
        title: Text(
          c.title.isEmpty ? getLocalText.s("New conversation") : c.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: c.unseen ? const TextStyle(fontWeight: FontWeight.w600) : null,
        ),
        subtitle: Text(aiChatAbout(c, _chat.now())),
        trailing: c.unseen
            ? const Icon(Icons.circle, size: 10, color: Colors.orange)
            : null,
        onTap: () => _show(() => _chat.openChat(c.id)),
        onLongPress: () => _menu(c),
      );
}

class _NoChats extends StatelessWidget {
  const _NoChats();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 16, 32, 88).withSafeBottom(context),
        child: Column(children: [
          Icon(Icons.forum_outlined, size: 44, color: cs.primary),
          const SizedBox(height: 12),
          Text(
            getLocalText.s("Your conversations with the assistant will be here."),
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
        ]),
      ),
    );
  }
}
