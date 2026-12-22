import 'package:flutter/material.dart';

import '../../services/ai_chat/chat_controller.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/project_links.dart';
import '../../services/url_launcher.dart' as ul;
import '../../widgets/safe_bottom.dart';
import '../usage_stats_screen.dart';

/// Ввод кода доступа. До нажатия Activate ничего не уходит.
class AiChatCodeView extends StatefulWidget {
  const AiChatCodeView({super.key, required this.chat});

  final AiChatController chat;

  @override
  State<AiChatCodeView> createState() => _AiChatCodeViewState();
}

class _AiChatCodeViewState extends State<AiChatCodeView> {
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
    setState(() {
      _busy = false;
      _error = r == null
          ? null
          : switch (r.errorCode) {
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final small = theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    Widget link(String text, VoidCallback onTap) => InkWell(
          onTap: onTap,
          child: Text(text, style: small?.copyWith(color: cs.primary)),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24).withSafeBottom(context),
      children: [
        Text(
          getLocalText.s("Describe a problem or what you want to set up. The assistant reads the app settings and logs and makes the changes itself. Keys, passwords and subscription links are cut out of the settings. What it does without asking is set in the chat settings."),
          style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15),
        ),
        const SizedBox(height: 22),
        TextField(
          controller: _code,
          enabled: !_busy,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          style: const TextStyle(letterSpacing: 1),
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: getLocalText.s("Access code"),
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
                ProjectLinks.privacyAiChatFor(LocaleController.I.effectiveTag)),
          ),
        ]),
        const SizedBox(height: 18),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            onPressed: _busy || _code.text.trim().isEmpty ? null : _activate,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Text(getLocalText.s("Activate")),
          ),
        ),
      ],
    );
  }
}
