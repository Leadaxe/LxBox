import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/ai_chat/chat_controller.dart';
import '../../services/ai_chat/chat_store.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/project_links.dart';
import '../../services/url_launcher.dart' as ul;
import '../../widgets/dpad_radio_group.dart';
import '../../widgets/safe_bottom.dart';
import 'ai_chat_code_view.dart';
import 'ai_chat_icons.dart';
import 'ai_chat_own_model_screen.dart';
import 'ai_chat_path_text.dart';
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
        content: Text([
          chat.hasPromo
              ? getLocalText.s("All conversations are removed from this device. On the server the conversations and the assistant's short notes about them are kept for up to 30 days. Your promo code can be entered again on any device, but the assistant will not remember past conversations. You will be able to turn usage statistics off in App Settings.")
              : getLocalText.s("All conversations are removed from this device. On the server the conversations and the assistant's short notes about them are kept for up to 30 days. You will be able to turn usage statistics off in App Settings."),
          if (chat.ownModel != null)
            getLocalText.s("The API key of your model is removed too."),
        ].join(' ')),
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

  /// Кто отвечает: обычный режим по промокоду или своя модель. Не
  /// настроенный способ при выборе открывает свой экран.
  Widget _who(BuildContext context) {
    void open(Widget screen) => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    void setUp({required bool own}) => open(own
        ? AiChatOwnModelScreen(chat: chat)
        : AiChatPromoScreen(chat: chat));
    final own = chat.ownModel;
    final code = chat.accessCode;
    return DpadRadioGroup<bool>(
      groupValue: chat.ownOn,
      onChanged: (v) {
        if (v == null) return;
        if (v ? own == null : !chat.hasPromo) return setUp(own: v);
        unawaited(chat.setOwnOn(v));
      },
      child: Column(children: [
        RadioListTile<bool>(
          value: false,
          title: Text(chat.hasPromo
              ? getLocalText.s("Promo code")
              : getLocalText.s("Enter promo code")),
          subtitle: code == null
              ? chat.hasPromo
                  ? null
                  : Text(getLocalText.s("The code comes from the L×Box developer."))
              : Text(code),
          secondary: code == null ? null : _copyButton(context, code),
        ),
        RadioListTile<bool>(
          value: true,
          title: Text(own == null
              ? getLocalText.s("Connect your own model")
              : getLocalText.s("Own model")),
          subtitle: Text(own == null
              ? getLocalText.s("Your key of Google or another service, no promo code.")
              : '${own.provider.title}, ${aiOwnLevelLabel(own)}'),
          secondary: own == null
              ? null
              : IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: getLocalText.s("Edit"),
                  onPressed: () => setUp(own: true),
                ),
        ),
      ]),
    );
  }

  Widget _copyButton(BuildContext context, String copy) => IconButton(
        icon: const Icon(Icons.copy_outlined),
        tooltip: getLocalText.s("Copy"),
        onPressed: () async {
          final messenger = ScaffoldMessenger.of(context);
          await Clipboard.setData(ClipboardData(text: copy));
          messenger.showSnackBar(
              SnackBar(content: Text(getLocalText.s("Copied"))));
        },
      );

  Widget _copyRow(
          BuildContext context, IconData icon, String title, String text,
          {required String copy}) =>
      ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(text),
        trailing: _copyButton(context, copy),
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
                  AiPermissions Function(bool) set, {bool own = false}) =>
              SwitchListTile(
                secondary: Icon(icon),
                title: Text(title),
                subtitle: Text(text),
                // [own] — Bypass этот переключатель не включает.
                value: p.bypass && !own || value,
                onChanged: p.bypass && !own
                    ? null
                    : (v) => chat.setPermissions(set(v)),
              );
          return ListView(
            padding: const EdgeInsets.symmetric(vertical: 8).withSafeBottom(context),
            children: [
              _who(context),
              // Своя модель проверяется на своём экране.
              if (!chat.ownOn) _ServerCheck(chat: chat),
              const Divider(),
              SwitchListTile(
                secondary: Icon(aiPermissionsIcon(bypass: p.bypass)),
                title: Text(getLocalText.s("Bypass permissions")),
                subtitle: Text(p.bypass
                    ? getLocalText.s("The assistant does what is below without asking, except sending keys to new addresses. It always asks before deleting data, adding remote access or a program to run.")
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
                getLocalText.s("Servers, rules, subscriptions. Keys, passwords and the secret part of subscription links are cut out; a list of more than 500 servers goes with an open link."),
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
                Icons.vpn_key_outlined,
                getLocalText.s("Send keys to new addresses"),
                getLocalText.s("The key of a server or a subscription, where it is not used yet."),
                p.keys,
                (v) => p.copyWith(keys: v),
                own: true,
              ),
              row(
                Icons.link,
                getLocalText.s("Send links from messages"),
                getLocalText.s("Without asking. The keys the app already has are always hidden."),
                p.links,
                (v) => p.copyWith(links: v),
              ),
              row(
                Icons.troubleshoot_outlined,
                getLocalText.s("Use the app API"),
                getLocalText.s("Checks, information about apps, device and network."),
                p.api,
                (v) => p.copyWith(api: v),
              ),
              const Divider(),
              if (chat.ownOn)
                ListTile(
                  leading: AiOwnLevelIcon(chat.ownModel!),
                  title: Text(getLocalText.s("Intelligence")),
                  subtitle: Text(aiOwnLevelLabel(chat.ownModel!)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => pickAiOwnLevel(context, chat),
                )
              else ...[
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
              ],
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
              ListTile(
                leading: const Icon(Icons.policy_outlined),
                title: Text(getLocalText.s("AI policy")),
                subtitle: Text(getLocalText.s("What the assistant takes, where it is sent and how long it is kept.")),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => ul.UrlLauncher.open(
                    ProjectLinks.aiPolicyFor(LocaleController.I.effectiveTag)),
              ),
              ListTile(
                leading: const Icon(Icons.key_off_outlined),
                title: Text(getLocalText.s("Turn off AI chat")),
                subtitle: Text(chat.hasPromo
                    ? getLocalText.s("All conversations are removed from this device, the code can be used again.")
                    : getLocalText.s("All conversations and the key are removed from this device.")),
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

/// «Проверить связь» при промокоде: одна строка, про сервер.
class _ServerCheck extends StatefulWidget {
  const _ServerCheck({required this.chat});

  final AiChatController chat;

  @override
  State<_ServerCheck> createState() => _ServerCheckState();
}

class _ServerCheckState extends State<_ServerCheck> {
  late final _check = widget.chat.newLinkCheck();

  @override
  void dispose() {
    _check.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ListenableBuilder(
            listenable: _check,
            builder: (_, _) => OutlinedButton(
              onPressed: _check.running ? null : _check.run,
              child: Text(getLocalText.s("Check connection")),
            ),
          ),
          AiLinkCheckView(check: _check),
        ]),
      );
}
