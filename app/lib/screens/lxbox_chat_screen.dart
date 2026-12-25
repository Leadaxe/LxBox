import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../services/ai_chat/chat_controller.dart';
import '../services/l10n/locale_controller.dart';
import '../services/lxbox_chat/lxbox_chat.dart';
import '../services/nudges/nudge_nav.dart';
import '../services/nudges/nudge_service.dart';
import '../services/project_links.dart';
import '../services/url_launcher.dart' as ul;
import 'ai_chat/ai_chat_cards.dart';
import 'ai_chat/ai_chats_screen.dart' show aiChatDay;

/// Последнее в чате «L×Box» — под его именем в списке; `null` — там пусто.
String? lxboxChatLast(AiChatController chat) {
  final news = LxboxChat.I.news.lastOrNull;
  final line = chat.letters.lines.where((l) => l is! UnknownLetter).lastOrNull;
  final text = switch (line) {
    MyLetter(:final text) => text,
    TeamLetter(:final entry) => entry.text,
    _ => null,
  };
  if (news == null || text != null && !(news.at?.isAfter(line!.got) ?? false)) {
    return text?.replaceAll(RegExp(r'\s+'), ' ');
  }
  return news.message
      .contentFor(LocaleController.I.effectiveTag)
      .expandLinks()
      .title;
}

/// Чат «L×Box» (802): сообщения ленты вместо прежних окон и переписка с
/// человеком. Читать новости можно без согласия и без обращений к серверу.
///
/// Язык и `@плейсхолдеры` — в момент показа. Ссылка открывает браузер,
/// `lxbox://` — экран поверх чата, `share:` — «Поделиться»; незнакомая этой
/// версии кнопка не показывается.
class LxboxChatScreen extends StatefulWidget {
  const LxboxChatScreen(
      {super.key, required this.buildScreen, this.preview, this.chat});

  final Widget? Function(NudgeLinkAction action) buildScreen;
  final AiChatController? chat;

  /// Debug API `/nudges/preview`: ещё одно сообщение, вне очереди и часов.
  final NudgePreviewRequest? preview;

  @override
  State<LxboxChatScreen> createState() => _LxboxChatScreenState();
}

class _LxboxChatScreenState extends State<LxboxChatScreen> {
  LxboxChat get _news => LxboxChat.I;
  AiChatController get _chat => widget.chat ?? AiChatController.I;
  AiLetters get _letters => _chat.letters;

  late final _input = TextEditingController(text: _letters.draft);
  final _focus = FocusNode();
  bool _asking = false;

  /// Точка держится, пока чат открыт: видно, что нового.
  final _fresh = <String>{};

  @override
  void initState() {
    super.initState();
    _input.addListener(() => _letters.draft = _input.text);
    _news.addListener(_seen);
    _chat.addListener(_seen);
    unawaited(_news.load());
    unawaited(_chat.load().then((_) {
      // Чат мог ещё не прочитаться с диска.
      if (mounted && _input.text.isEmpty) _input.text = _letters.draft;
      return _letters.opened();
    }));
    WidgetsBinding.instance.addPostFrameCallback((_) => _seen());
    if (widget.preview case final p? when !p.dryRun) {
      unawaited(NudgeService.I.markRead(p.message).then((_) => _news.reload()));
    }
  }

  @override
  void dispose() {
    _news.removeListener(_seen);
    _chat.removeListener(_seen);
    _letters.keepDraft();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Список стоит на последнем, новое в нём и видно.
  void _seen() {
    if (!mounted) return;
    setState(() {
      _fresh.addAll([for (final n in _news.news) if (n.unseen) n.message.id]);
      if (_letters.unseen) {
        // Непрочитанное — после последнего показанного здесь.
        for (final l in _letters.lines.reversed) {
          if (l is! TeamLetter) break;
          _fresh.add(l.id);
        }
      }
    });
    if (ModalRoute.of(context)?.isCurrent ?? true) {
      unawaited(_news.markSeen());
      _letters.markSeen();
    }
  }

  Future<void> _open(Widget target) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => target));
    _seen();
  }

  /// «Написать»: можно ли сейчас, потом согласие. Оно и открывает поле.
  Future<void> _write() async {
    setState(() => _asking = true);
    final may = await _letters.mayWrite();
    final counted = may && await _chat.statisticsAreOn();
    if (!mounted) return;
    setState(() => _asking = false);
    if (!may) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getLocalText.s("Write to L×Box?")),
        content: SingleChildScrollView(
          child: Text([
            [
              getLocalText.s("Your messages and usage statistics will be sent to the L×Box server."),
              if (!counted)
                getLocalText.s("Usage statistics will be turned on."),
            ].join(' '),
            getLocalText.s("An AI checks the message: it rewrites a rude one."),
            getLocalText.s("A person answers, not an AI, so not at once."),
          ].join('\n\n')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(getLocalText.s("Cancel")),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(getLocalText.s("I agree")),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _letters.agree();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _send() {
    final text = _input.text;
    if (text.trim().isEmpty) return;
    unawaited(_letters.send(text));
    _input.clear();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lines = _lines(context);
    return Scaffold(
      appBar: AppBar(title: const Text(kLxboxChatName)),
      body: Column(children: [
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ListView.separated(
              reverse: true, // открывается на последнем
              shrinkWrap: true, // а короткий стоит вверху
              padding: const EdgeInsets.all(16),
              itemCount: lines.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 14),
              itemBuilder: (_, i) => i < lines.length
                  ? lines[lines.length - 1 - i]
                  : _small(
                      Icons.person_outline,
                      getLocalText.s("A person answers here, not an AI"),
                      cs.onSurfaceVariant),
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
            child: _bottom(context),
          ),
        ),
      ]),
    );
  }

  Widget _small(IconData? icon, String text, Color color) => Row(children: [
        if (icon != null) ...[
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Text(text,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: color)),
        ),
      ]);

  /// Новости и переписка — в том порядке, в каком пришли на телефон.
  List<Widget> _lines(BuildContext context) {
    final news = _news.news;
    final letters = _letters.lines.where((l) => l is! UnknownLetter).toList();
    final unsent =
        letters.whereType<MyLetter>().where((l) => !l.sent).lastOrNull;
    final out = <Widget>[];
    var n = 0;
    void until(DateTime? at) {
      for (; n < news.length; n++) {
        final it = news[n];
        if (at != null && (it.at?.isAfter(at) ?? false)) return;
        out.add(_newsCard(
            context, it.message, _fresh.contains(it.message.id)));
      }
    }

    for (final l in letters) {
      until(l.got);
      out.add(switch (l) {
        MyLetter() =>
          _mine(context, l, last: l == letters.last, retry: l == unsent),
        TeamLetter(:final entry) => AiTeamCard(
            entry: entry,
            name: kLxboxChatName,
            about: l.elsewhere ? _about(l) : null,
            fresh: _fresh.contains(l.id),
            when: aiChatDay(entry.at, _chat.now(), clock: true),
            buttons: _buttons([
              for (final o in entry.opens)
                (o.label, 'lxbox://${o.action.action}:${o.action.payload}'),
              if (entry.button case (:final label, :final url, :final action))
                (
                  label,
                  url ?? 'lxbox://${action!.action}:${action.payload}',
                ),
            ]),
          ),
        UnknownLetter() => const SizedBox.shrink(),
      });
    }
    until(null);
    if (widget.preview case final p?) {
      out.add(_newsCard(context, p.message, true));
    }
    return out;
  }

  /// О каком разговоре с помощником сообщение: его здесь удалили.
  String _about(TeamLetter l) {
    final started = l.started;
    if (started == null || l.about.isEmpty) {
      return getLocalText.s("About an earlier conversation");
    }
    final day = (started.year == _chat.now().year
            ? DateFormat.MMMMd()
            : DateFormat.yMMMMd())
        .format(started);
    return getLocalText.s("About your conversation of %s: “%s”", day, l.about);
  }

  Widget _mine(BuildContext context, MyLetter l,
      {required bool last, required bool retry}) {
    final cs = Theme.of(context).colorScheme;
    final small = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: cs.onSurfaceVariant);
    final sending = _letters.isSending(l);
    return Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
      AiUserBubble(l.text),
      if (l.note.isNotEmpty) ...[
        const SizedBox(height: 6),
        _small(Icons.auto_fix_high, l.note, cs.onSurfaceVariant),
      ],
      if (!l.sent) ...[
        const SizedBox(height: 4),
        Text(
          sending ? getLocalText.s("Sending…") : getLocalText.s("Not sent"),
          style: small?.copyWith(color: sending ? null : cs.error),
        ),
        if (!sending && l.error.isNotEmpty)
          Text(l.error, textAlign: TextAlign.end, style: small),
        if (!sending && retry && _letters.agreed && _letters.closed == null)
          TextButton(
            onPressed: () => unawaited(_letters.retry()),
            child: Text(getLocalText.s("Try again")),
          ),
      ] else if (last) ...[
        const SizedBox(height: 8),
        _small(Icons.schedule,
            getLocalText.s("Sent. A person will answer, not at once"),
            cs.onSurfaceVariant),
      ],
    ]);
  }

  /// Нельзя писать → «Написать» → поле.
  Widget _bottom(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (!_chat.loaded) return const SizedBox.shrink();
    if (_letters.closed case final why?) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(
          switch (why) {
            LettersClosed.off =>
              getLocalText.s("Messages are not accepted now"),
            LettersClosed.muted =>
              getLocalText.s("You cannot write from this device"),
          },
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
      );
    }
    if (!_letters.agreed) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton.tonalIcon(
          icon: _asking
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.edit_outlined),
          label: Text(getLocalText.s("Write")),
          onPressed: _asking ? null : _write,
        ),
      );
    }
    return TextField(
      controller: _input,
      focusNode: _focus,
      minLines: 1,
      maxLines: 5,
      textCapitalization: TextCapitalization.sentences,
      inputFormatters: const [_Longest()],
      decoration: InputDecoration(
        hintText: getLocalText.s("Message"),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
        contentPadding: const EdgeInsetsDirectional.fromSTEB(18, 12, 8, 12),
        suffixIcon: IconButton(
          icon: const Icon(Icons.send),
          color: cs.primary,
          tooltip: getLocalText.s("Send"),
          onPressed: _send,
        ),
      ),
    );
  }

  Widget _newsCard(BuildContext context, Nudge m, bool fresh) {
    final c = m.contentFor(LocaleController.I.effectiveTag).expandLinks();
    final theme = Theme.of(context);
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
      ?_buttons([for (final l in c.links) (l.label, l.url)]),
    ]);
  }

  Widget? _buttons(List<(String, String)> links) {
    final buttons = [for (final (label, url) in links) ?_button(label, url)];
    return buttons.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Wrap(spacing: 8, runSpacing: 8, children: buttons),
          );
  }

  Widget? _button(String label, String url) {
    // У надписей ленты значок обычно свой, эмодзи в начале.
    final plain = RegExp(r'^[\p{L}\p{N}]', unicode: true).hasMatch(label);
    Widget button(IconData icon, VoidCallback go) => OutlinedButton.icon(
        icon: plain ? Icon(icon, size: 18) : null,
        label: Text(label),
        onPressed: go);
    final action = NudgeLinkAction.parse(url);
    if (action == null) {
      return button(
        url == ProjectLinks.placeholders()['@guideLink']
            ? Icons.menu_book_outlined
            : url.startsWith('https://t.me/')
                ? Icons.group_outlined
                : Icons.open_in_new,
        () => unawaited(ul.UrlLauncher.open(url)),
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

/// Письмо не длиннее, чем берёт сервер.
class _Longest extends TextInputFormatter {
  const _Longest();

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue was, TextEditingValue now) {
    if (now.text.length <= AiLetters.kLongest) return now;
    final out = StringBuffer();
    for (final c in now.text.characters) {
      if (out.length + c.length > AiLetters.kLongest) break;
      out.write(c);
    }
    return TextEditingValue(
      text: '$out',
      selection: TextSelection.collapsed(offset: out.length),
    );
  }
}
