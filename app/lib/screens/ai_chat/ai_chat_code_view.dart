import 'package:flutter/material.dart';

import '../../services/ai_chat/chat_controller.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/project_links.dart';
import '../../services/url_launcher.dart' as ul;
import '../../widgets/safe_bottom.dart';
import '../usage_stats_screen.dart';
import 'ai_chat_own_model_screen.dart';

/// Чат ещё не включён: два способа включить. Отсюда ничего не уходит.
class AiChatStartView extends StatelessWidget {
  const AiChatStartView({super.key, required this.chat});

  final AiChatController chat;

  @override
  Widget build(BuildContext context) {
    Widget option(IconData icon, String title, String text, Widget screen) =>
        Card(
          margin: const EdgeInsets.only(top: 12),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(text),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => screen)),
          ),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24).withSafeBottom(context),
      children: [
        Text(
          getLocalText.s("Describe a problem or what you want to set up. The assistant reads the app settings and logs and makes the changes itself. Keys, passwords and the secret part of subscription links are cut out of the settings; a list of more than 500 servers goes with an open link. What it does without asking is set in the chat settings."),
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 15),
        ),
        const SizedBox(height: 10),
        option(
          Icons.confirmation_number_outlined,
          getLocalText.s("Enter promo code"),
          getLocalText.s("The code comes from the L×Box developer."),
          AiChatPromoScreen(chat: chat),
        ),
        option(
          Icons.vpn_key_outlined,
          getLocalText.s("Connect your own model"),
          getLocalText.s("Your key of Google or another service, no promo code."),
          AiChatOwnModelScreen(chat: chat),
        ),
      ],
    );
  }
}

/// Статистика и согласие: одинаковы для обоих способов включить чат.
class AiChatTerms extends StatelessWidget {
  const AiChatTerms({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    Widget link(String text, VoidCallback onTap) => InkWell(
          onTap: onTap,
          child: Text(text,
              style: small?.copyWith(color: theme.colorScheme.primary)),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      CheckboxListTile(
        value: true,
        onChanged: null,
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: Text(getLocalText.s("Share anonymous usage statistics")),
      ),
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 56),
        child: Wrap(spacing: 4, children: [
          Text(getLocalText.s("Always on while the AI chat is active."),
              style: small),
          link(
            getLocalText.s("See what is sent"),
            () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const UsageStatsScreen())),
          ),
        ]),
      ),
      const SizedBox(height: 18),
      Wrap(spacing: 4, children: [
        Text(
          getLocalText.s("By activating I agree that this data is sent to and processed on the servers of L×Box and AI services."),
          style: small,
        ),
        link(
          getLocalText.s("Learn more"),
          () => ul.UrlLauncher.open(
              ProjectLinks.aiPolicyFor(LocaleController.I.effectiveTag)),
        ),
      ]),
    ]);
  }
}

/// Ввод промокода. До нажатия Activate ничего не уходит. Закрывается с `true`,
/// когда код принят.
class AiChatPromoScreen extends StatefulWidget {
  const AiChatPromoScreen({super.key, required this.chat});

  final AiChatController chat;

  @override
  State<AiChatPromoScreen> createState() => _AiChatPromoScreenState();
}

class _AiChatPromoScreenState extends State<AiChatPromoScreen> {
  final _code = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _activate() async {
    if (_busy || _code.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await widget.chat.activate(_code.text);
    if (!mounted) return;
    if (r == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = switch (r.errorCode) {
        null => getLocalText.s("No connection to the chat server."),
        'code_invalid' => getLocalText.s("This code does not exist. Check the letters and numbers."),
        'code_used' => getLocalText.s("This code is already taken by another device. Look for another one."),
        'code_revoked' => getLocalText.s("This code was revoked."),
        'too_many_attempts' => getLocalText.s("Too many attempts. Try again in an hour."),
        _ => r.errorMessage,
      };
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(getLocalText.s("Promo code"))),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24)
              .withSafeBottom(context),
          children: [
            TextField(
              controller: _code,
              enabled: !_busy,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              style: const TextStyle(letterSpacing: 1),
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: getLocalText.s("Promo code"),
                floatingLabelBehavior: FloatingLabelBehavior.always,
                hintText: 'XXXX-XXXX-XXXX', // l10n-exempt: образец кода
                helperText: getLocalText.s("One code works on one device."),
                errorText: _error,
                errorMaxLines: 3,
              ),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _activate(),
            ),
            const SizedBox(height: 12),
            if (!widget.chat.active) ...[
              const AiChatTerms(),
              const SizedBox(height: 18),
            ],
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton(
                onPressed:
                    _busy || _code.text.trim().isEmpty ? null : _activate,
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(getLocalText.s("Activate")),
              ),
            ),
          ],
        ),
      );
}
