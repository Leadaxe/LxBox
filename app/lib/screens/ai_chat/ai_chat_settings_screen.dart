import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/ai_chat/chat_controller.dart';
import '../../services/ai_chat/chat_store.dart';
import '../../services/l10n/locale_controller.dart';
import '../../widgets/safe_bottom.dart';
import 'ai_chat_icons.dart';
import 'ai_chat_transcript.dart';

/// Шестерёнка AI-чата: что бот делает сам, а о чём спрашивает.
class AiChatSettingsScreen extends StatelessWidget {
  const AiChatSettingsScreen({super.key, required this.chat});

  final AiChatController chat;

  Future<void> _turnOff(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getLocalText.s("Turn off the AI chat?")),
        content: Text(getLocalText.s("The conversation is removed from this device. On the server the conversation and the assistant's short notes about it are kept for up to 30 days. Your access code can be entered again on any device, but the assistant will not remember past conversations. You will be able to turn usage statistics off in App Settings.")),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(getLocalText.s("Cancel")),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(getLocalText.s("Turn off")),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    if (await chat.turnOff()) {
      if (context.mounted) nav.pop();
      return;
    }
    messenger.showSnackBar(SnackBar(
        content: Text(getLocalText.s("No connection to the chat server. The AI chat stays on."))));
  }

  Widget _copyRow(
          BuildContext context, IconData icon, String title, String text,
          {required String copy}) =>
      ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(text),
        trailing: IconButton(
          icon: const Icon(Icons.copy_outlined),
          tooltip: getLocalText.s("Copy"),
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            await Clipboard.setData(ClipboardData(text: copy));
            messenger.showSnackBar(
                SnackBar(content: Text(getLocalText.s("Copied"))));
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(getLocalText.s("AI chat settings"))),
      body: ListenableBuilder(
        listenable: chat,
        builder: (context, _) {
          final p = chat.permissions;
          Widget row(IconData icon, String title, String text, bool value,
                  AiPermissions Function(bool) set) =>
              SwitchListTile(
                secondary: Icon(icon),
                title: Text(title),
                subtitle: Text(text),
                value: p.bypass || value,
                onChanged: p.bypass
                    ? null
                    : (v) => chat.setPermissions(set(v)),
              );
          return ListView(
            padding: const EdgeInsets.symmetric(vertical: 8).withSafeBottom(context),
            children: [
              SwitchListTile(
                secondary: Icon(aiPermissionsIcon(bypass: p.bypass)),
                title: Text(getLocalText.s("Bypass permissions")),
                subtitle: Text(p.bypass
                    ? getLocalText.s("The assistant does everything below without asking. It still asks before deleting data or sending a key to a new address.")
                    : getLocalText.s("The assistant does what is on below without asking. It asks in the chat about the rest.")),
                value: p.bypass,
                onChanged: (v) => chat.setPermissions(p.copyWith(bypass: v)),
              ),
              const Divider(),
              row(
                Icons.article_outlined,
                getLocalText.s("Read logs"),
                getLocalText.s("May contain addresses of sites and servers."),
                p.logs,
                (v) => p.copyWith(logs: v),
              ),
              row(
                Icons.description_outlined,
                getLocalText.s("Read configs"),
                getLocalText.s("Servers, rules, subscriptions. Keys, passwords and subscription links are cut out."),
                p.config,
                (v) => p.copyWith(config: v),
              ),
              row(
                Icons.tune_outlined,
                getLocalText.s("Change configuration"),
                getLocalText.s("Servers, rules, Directions, DNS, settings and VPN restart."),
                p.change,
                (v) => p.copyWith(change: v),
              ),
              row(
                Icons.troubleshoot_outlined,
                getLocalText.s("Use the app API"),
                getLocalText.s("Checks, information about apps, device and network."),
                p.api,
                (v) => p.copyWith(api: v),
              ),
              const Divider(),
              ListTile(
                leading: AiLevelIcon(chat.level),
                title: Text(getLocalText.s("Intelligence")),
                subtitle: Text(getLocalText.s("Higher is smarter and uses up the limit faster.")),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: SegmentedButton<AiLevel>(
                  segments: [
                    for (final l in AiLevel.values)
                      ButtonSegment(
                        value: l,
                        icon: AiLevelIcon(l),
                        label: Text(aiLevelLabel(l), maxLines: 1),
                      ),
                  ],
                  showSelectedIcon: false,
                  selected: {chat.level},
                  onSelectionChanged: (s) => chat.setLevel(s.single),
                ),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: Text(getLocalText.s("Share conversation")),
                subtitle: Text(getLocalText.s("A text file: the messages and what the assistant did.")),
                enabled: chat.entries.any((e) => e is AiUserEntry),
                onTap: () => shareAiChat(chat),
              ),
              if (chat.supportId case final id?)
                _copyRow(context, Icons.support_agent_outlined, id,
                    getLocalText.s("Your ID in the chat. If something is wrong, send it to the developer to find your conversations."),
                    copy: id),
              if (chat.accessCode case final code?)
                _copyRow(context, Icons.key_outlined,
                    getLocalText.s("Access code"), code,
                    copy: code),
              ListTile(
                leading: const Icon(Icons.key_off_outlined),
                title: Text(getLocalText.s("Turn off AI chat")),
                subtitle: Text(getLocalText.s("The conversation is removed from this device, the code can be used again.")),
                enabled: !chat.applying,
                onTap: () => _turnOff(context),
              ),
            ],
          );
        },
      ),
    );
  }
}
