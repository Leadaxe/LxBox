import 'package:flutter/material.dart';

import '../../../services/ai_chat/chat_controller.dart';
import '../../../services/ai_chat/chat_store.dart';
import '../../../services/format_utils.dart' show formatDayMonthTime;
import '../../../services/l10n/locale_controller.dart';
import '../../../services/project_links.dart';
import '../../../services/url_launcher.dart' as ul;
import '../../../services/usage_stats/usage_identity.dart';
import '../../../services/usage_stats/usage_sender.dart';
import '../../../widgets/template_var_list.dart';
import '../../usage_stats_screen.dart';

/// Статистика использования — блок вкладки General. Своё состояние: обе
/// галочки и ID живут в файле статистики, не в настройках.
class UsageStatsBlock extends StatefulWidget {
  const UsageStatsBlock({super.key, this.chat, this.sender});

  final AiChatController? chat;
  final UsageSender? sender;

  @override
  State<UsageStatsBlock> createState() => _UsageStatsBlockState();
}

class _UsageStatsBlockState extends State<UsageStatsBlock> {
  UsageSender get _sender => widget.sender ?? UsageSender.I;
  UsageStatsState? _s;
  bool _busy = false;

  /// AI-чат активен: без статистики он не работает, выключаются вместе.
  bool _chat = false;

  /// Человек согласился писать в «L×Box»: согласие держится на статистике.
  bool _letters = false;

  AiChatController get _all => widget.chat ?? AiChatController.I;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final s = await _sender.state();
    final chat = await (await AiChatStore.locate()).read();
    await _all.load();
    if (!mounted) return;
    setState(() {
      _s = s;
      _chat = chat.active;
      _letters = _all.letters.agreed;
    });
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Человек согласился потерять чат и письма, и сервер их отвязал.
  Future<bool> _turnedOff() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_chat
            ? getLocalText.s("Turn off statistics and the AI chat?")
            : getLocalText.s("Turn off statistics?")),
        content: Text([
          if (_chat)
            getLocalText.s("The AI chat works only with statistics on. You will lose all conversations with the assistant and will not be able to use it until you turn the chat on again."),
          if (_letters)
            getLocalText.s("You will not be able to write to L×Box, and an answer that has not come yet will not come. The messages stay on the phone."),
        ].join('\n\n')),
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
    if (ok != true || !mounted) return false;
    setState(() => _busy = true);
    await _all.open();
    final forgot = !_letters || await _all.letters.forget();
    final off = forgot && (!_chat || await _all.turnOff());
    if (!mounted) return off;
    setState(() {
      _busy = false;
      if (forgot) _letters = false;
      if (off) _chat = false;
    });
    if (!off) {
      _snack(_chat
          ? getLocalText.s("No connection to the chat server. The AI chat stays on.")
          : getLocalText.s("No connection to the L×Box server. Statistics stay on."));
    }
    return off;
  }

  Future<void> _setShare(bool on) async {
    if (!on) {
      if (_chat || _letters) {
        if (!await _turnedOff()) return;
      } else if (_all.supportId != null) {
        await _all.letters.forget(); // ключ отозванного чата
      }
    }
    final s = await _sender.setShare(on);
    if (!mounted) return;
    setState(() => _s = s);
    if (!on) {
      _snack(getLocalText.s("Statistics are off. The ID on this device is erased."));
    }
  }

  Future<void> _setOnlyTunnel(bool on) async {
    final s = await _sender.setOnlyTunnel(on);
    if (mounted) setState(() => _s = s);
  }

  Future<void> _setNoRoaming(bool on) async {
    final s = await _sender.setNoRoaming(on);
    if (mounted) setState(() => _s = s);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getLocalText.s("Delete the statistics sent from this device?")),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(getLocalText.s("Cancel")),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(getLocalText.s("Delete")),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final r = await _sender.deleteMyData(keepOn: _chat || _letters);
    if (!mounted) return;
    setState(() => _busy = false);
    await _reload();
    switch (r) {
      case UsageDeleteResult.deleted:
        _snack(getLocalText.s("Statistics deleted from the server and this device."));
      case UsageDeleteResult.unreachable:
        _snack(getLocalText.s("Could not reach the server. Try again with the VPN on."));
      case UsageDeleteResult.refused:
        _snack(getLocalText.s("The server did not delete the data. Try again later."));
      case UsageDeleteResult.noId:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final share = s?.share ?? false;
    final link = TextStyle(color: Theme.of(context).colorScheme.primary);
    return SettingsIsland(
      title: getLocalText.s("Usage statistics"),
      children: [
        SwitchListTile(
          title: Text(getLocalText.s("Share usage statistics")),
          subtitle: Text(_chat && share
              ? getLocalText.s("On while the AI chat is active. Turning it off also turns off the AI chat.")
              : _letters && share
                  ? getLocalText.s("On while you can write to L×Box. Turning it off also closes writing.")
                  : getLocalText.s("Once a day: app version, Android version, language, which features are on and what failed. A random ID, not linked to you.")),
          secondary: const Icon(Icons.insights_outlined),
          value: share,
          onChanged: s == null || _busy ? null : _setShare,
        ),
        ListTile(
          leading: const Icon(Icons.policy_outlined),
          title: Text(getLocalText.s("Privacy policy"), style: link),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => ul.UrlLauncher.open(
              ProjectLinks.privacyUsageStatsFor(LocaleController.I.effectiveTag)),
        ),
        SwitchListTile(
          title: Text(getLocalText.s("Send only through the VPN or proxy")),
          subtitle: Text(getLocalText.s("Never send from your real address.")),
          secondary: const Icon(Icons.vpn_lock_outlined),
          value: s?.onlyTunnel ?? true,
          onChanged: share ? _setOnlyTunnel : null,
        ),
        SwitchListTile(
          title: Text(getLocalText.s("Don't send while roaming")),
          subtitle: Text(getLocalText.s("Wait for a network that is not roaming.")),
          secondary: const Icon(Icons.public_off_outlined),
          value: s?.noRoaming ?? true,
          onChanged: share ? _setNoRoaming : null,
        ),
        ListTile(
          leading: const Icon(Icons.data_object),
          title: Text(getLocalText.s("See what is sent")),
          // Когда ушла прошлая сводка или регистрация: время с этого
          // устройства, в его часовом поясе.
          subtitle: s == null
              ? null
              : Text(s.lastSent == null
                  ? getLocalText.s("Not sent yet")
                  : getLocalText.s("Last sent: %s",
                      formatDayMonthTime(s.lastSent!.toLocal()))),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => const UsageStatsScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.delete_outline),
          title: Text(getLocalText.s("Delete my data")),
          enabled: s?.id != null && !_busy,
          trailing: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : null,
          onTap: _delete,
        ),
      ],
    );
  }
}
