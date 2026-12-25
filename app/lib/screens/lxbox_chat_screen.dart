import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../services/l10n/locale_controller.dart';
import '../services/lxbox_chat/lxbox_chat.dart';
import '../services/nudges/nudge_nav.dart';
import '../services/nudges/nudge_service.dart';
import '../services/project_links.dart';
import '../services/url_launcher.dart' as ul;
import '../widgets/safe_bottom.dart';
import 'ai_chat/ai_chat_cards.dart' show AiCardFrame;

/// Чат «L×Box» (802): сообщения ленты вместо прежних окон.
///
/// Язык и `@плейсхолдеры` — в момент показа. Ссылка открывает браузер,
/// `lxbox://` — экран поверх чата, `share:` — «Поделиться»; незнакомая этой
/// версии кнопка не показывается.
class LxboxChatScreen extends StatefulWidget {
  const LxboxChatScreen({super.key, required this.buildScreen, this.preview});

  final Widget? Function(NudgeLinkAction action) buildScreen;

  /// Debug API `/nudges/preview`: ещё одно сообщение, вне очереди и часов.
  final NudgePreviewRequest? preview;

  @override
  State<LxboxChatScreen> createState() => _LxboxChatScreenState();
}

class _LxboxChatScreenState extends State<LxboxChatScreen> {
  LxboxChat get _chat => LxboxChat.I;

  /// Точка держится, пока чат открыт: видно, что нового.
  final _fresh = <String>{};

  @override
  void initState() {
    super.initState();
    _chat.addListener(_seen);
    unawaited(_chat.load());
    WidgetsBinding.instance.addPostFrameCallback((_) => _seen());
    if (widget.preview case final p? when !p.dryRun) {
      unawaited(NudgeService.I.markRead(p.message).then((_) => _chat.reload()));
    }
  }

  @override
  void dispose() {
    _chat.removeListener(_seen);
    super.dispose();
  }

  /// Список стоит на последнем, новое в нём и видно.
  void _seen() {
    if (!mounted) return;
    setState(() {
      _fresh.addAll([for (final n in _chat.news) if (n.unseen) n.message.id]);
    });
    if (ModalRoute.of(context)?.isCurrent ?? true) unawaited(_chat.markSeen());
  }

  Future<void> _open(Widget target) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => target));
    _seen();
  }

  @override
  Widget build(BuildContext context) {
    final cards = [
      for (final n in _chat.news)
        _news(context, n.message, _fresh.contains(n.message.id)),
      if (widget.preview case final p?) _news(context, p.message, true),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text(kLxboxChatName)),
      body: cards.isEmpty
          ? Center(child: Text(getLocalText.s("No messages yet")))
          : Align(
              alignment: Alignment.topCenter,
              child: ListView.separated(
                reverse: true, // открывается на последнем
                shrinkWrap: true, // а короткий стоит вверху
                padding: const EdgeInsets.all(16).withSafeBottom(context),
                itemCount: cards.length,
                separatorBuilder: (_, _) => const SizedBox(height: 14),
                itemBuilder: (_, i) => cards[cards.length - 1 - i],
              ),
            ),
    );
  }

  Widget _news(BuildContext context, Nudge m, bool fresh) {
    final c = m.contentFor(LocaleController.I.effectiveTag).expandLinks();
    final theme = Theme.of(context);
    final buttons = [for (final l in c.links) ?_button(l)];
    return AiCardFrame(key: ValueKey(m.id), children: [
      Text.rich(
        TextSpan(text: c.title, children: [
          if (fresh)
            const WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: EdgeInsetsDirectional.only(start: 8),
                child: Icon(Icons.circle, size: 10, color: Colors.orange),
              ),
            ),
        ]),
        style: theme.textTheme.titleSmall,
      ),
      const SizedBox(height: 6),
      Text(c.message, style: theme.textTheme.bodyMedium),
      if (buttons.isNotEmpty) ...[
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: buttons),
      ],
    ]);
  }

  Widget? _button(NudgeLinkSpec l) {
    Widget button(IconData icon, VoidCallback go) => OutlinedButton.icon(
        icon: Icon(icon, size: 18), label: Text(l.label), onPressed: go);
    final action = NudgeLinkAction.parse(l.url);
    if (action == null) {
      return button(
        l.url == ProjectLinks.placeholders()['@guideLink']
            ? Icons.menu_book_outlined
            : l.url.startsWith('https://t.me/')
                ? Icons.group_outlined
                : Icons.open_in_new,
        () => unawaited(ul.UrlLauncher.open(l.url)),
      );
    }
    if (!isResolvableNudgeAction(action)) return null;
    if (isInPlaceNudgeAction(action)) {
      return button(
          Icons.share_outlined,
          () => unawaited(
              SharePlus.instance.share(ShareParams(text: action.payload))));
    }
    final target = widget.buildScreen(action);
    if (target == null) return null;
    return button(Icons.arrow_forward, () => unawaited(_open(target)));
  }
}
