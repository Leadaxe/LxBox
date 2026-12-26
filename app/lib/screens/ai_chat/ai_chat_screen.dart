import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/ai_chat/chat_controller.dart';
import '../../services/ai_chat/chat_store.dart';
import '../../services/format_utils.dart' show formatDayMonthTime;
import '../../services/l10n/locale_controller.dart';
import '../../services/lxbox_chat/lxbox_chat.dart';
import '../../services/nudges/nudge_nav.dart';
import '../../services/url_launcher.dart';
import '../../widgets/safe_bottom.dart';
import 'ai_chat_cards.dart';
import 'ai_chat_code_view.dart';
import 'ai_chat_commands.dart';
import 'ai_chat_icons.dart';
import 'ai_chat_link_dialog.dart';
import 'ai_chat_own_model_screen.dart';
import 'ai_chat_settings_screen.dart';
import 'ai_chat_text.dart';
import 'ai_chat_thinking.dart';
import 'ai_chat_usage.dart';
import 'ai_chats_screen.dart' show aiChatDay, askDeleteAiChat;

/// AI-чат (802): ввод кода, затем разговор.
class AiChatScreen extends StatefulWidget {
  const AiChatScreen(
      {super.key, required this.buildScreen, this.chat, this.compress = false});

  /// Открыт ради «Сжать разговор»: вопрос — сразу.
  final bool compress;

  /// Экран по внутренней ссылке ответа; `null` — кнопка не показывается.
  final Widget? Function(NudgeLinkAction action) buildScreen;
  final AiChatController? chat;

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  AiChatController get _chat => widget.chat ?? AiChatController.I;
  late final _input = TextEditingController(text: _chat.draft);
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _input.addListener(() {
      final had = _chat.draft.trim().isEmpty;
      _chat.draft = _input.text;
      final commands = AiCommand.of(_input.text);
      final typed = !listEquals(commands, _commands) || _picked != null;
      // «Стоп» и «Отправить» стоят на одном месте.
      if (typed || had != _input.text.trim().isEmpty) {
        setState(() {
          _commands = commands;
          _picked = null;
        });
      }
    });
    _commands = AiCommand.of(_input.text);
    if (widget.compress) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _run(AiCommand.compact, tell: true);
      });
    }
    _chat.entered();
    unawaited(_chat.open().then((_) => _chat.resumeReads()));
  }

  @override
  void dispose() {
    _chat.left();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _asking = false;

  /// Команды, которые подходят к набранному; пусто — это обычные слова.
  var _commands = const <AiCommand>[];

  /// Выбранная стрелками.
  AiCommand? _picked;

  /// Её выполнит отправка: на одном «/» — ничего, пока не выбрали.
  AiCommand? get _chosen =>
      _picked ?? (_input.text.trim().length > 1 ? _commands.firstOrNull : null);

  void _pick(int step) {
    final n = _commands.length;
    final at = _chosen == null
        ? (step > 0 ? 0 : n - 1)
        : (_commands.indexOf(_chosen!) + step) % n;
    setState(() => _picked = _commands[at]);
  }

  /// Enter экранной клавиатуры приходит не нажатием, а переводом строки;
  /// клавиатура Android так отдаёт и Enter внешней.
  TextEditingValue _enterRuns(TextEditingValue was, TextEditingValue now) {
    if (_commands.isEmpty || now.text == was.text ||
        now.text.replaceAll('\n', '') != was.text) {
      return now;
    }
    scheduleMicrotask(() {
      if (mounted) unawaited(_send());
    });
    return was;
  }

  /// [tell] — причину отказа сказать строкой: списка команд на экране нет.
  void _run(AiCommand c, {bool tell = false}) {
    final block = c.block(_chat);
    if (block != null) {
      if (tell) _tell(aiCommandBlockText(block));
      return;
    }
    if (_commands.isNotEmpty) _input.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    switch (c) {
      case AiCommand.compact:
        unawaited(_compress());
      case AiCommand.end:
        _chat.finish();
    }
  }

  Future<void> _send([String? text]) async {
    if (text == null && _commands.isNotEmpty) {
      if (_chosen case final c?) _run(c);
      return;
    }
    final t = text ?? _input.text;
    if (t.trim().isEmpty || !_chat.canWrite || _asking) return;
    // Без ссылок — сразу: ждать нечего.
    if (t.contains('://')) {
      _asking = true;
      try {
        final links = await _chat.linksToAsk(t);
        if (!mounted) return;
        if (links.isNotEmpty) {
          final a = await askAboutLinks(context, links);
          if (a == null || !mounted) return; // текст остаётся в поле
          await _chat.decideLinks(links, send: a.send, always: a.always);
          if (!mounted || !_chat.canWrite) return;
        }
      } finally {
        _asking = false;
      }
    }
    if (text == null) _input.clear();
    // Ответу нужен экран: клавиатура закрывает половину.
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(_chat.send(t));
    // Список перевёрнут: 0 — последнее сообщение.
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// Что теперь стоит: по одному значку не прочесть.
  void _tell(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
        content: Text(text), duration: const Duration(milliseconds: 1500)));

  void _nextLevel() {
    final l = AiLevel.values[(_chat.level.index + 1) % AiLevel.values.length];
    unawaited(_chat.setLevel(l));
    _tell('${getLocalText.s("Intelligence")}: ${aiLevelLabel(l)}');
  }

  void _toggleBypass() {
    final p = _chat.permissions;
    unawaited(_chat.setPermissions(p.copyWith(bypass: !p.bypass)));
    _tell(p.bypass
        ? getLocalText.s("The assistant asks before what is not allowed in the settings")
        : getLocalText.s("The assistant acts without asking"));
  }

  /// Разговор исчезнет — исчезнет и его экран.
  Future<void> _delete() async {
    final id = _chat.chatId;
    if (id == null || !await askDeleteAiChat(context) || !mounted) return;
    Navigator.of(context).pop();
    _chat.deleteChat(id);
  }

  Future<void> _compress() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getLocalText.s("Compress the conversation?")),
        content: Text([
          getLocalText.s("The assistant will remember the main things: your task, the settings and the changes made. It will forget the details of the earlier messages and may ask again."),
          [
            getLocalText.s("On the screen the conversation stays whole."),
            if (_chat.ownOn)
              getLocalText.s("With your own model it is one request with your key."),
          ].join(' '),
        ].join('\n\n')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(getLocalText.s("Cancel")),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(getLocalText.s("Compress")),
          ),
        ],
      ),
    );
    if (ok == true && mounted) unawaited(_chat.compress());
  }

  bool get _saysClosed => _chat.entries
      .any((e) => e is AiNoticeEntry && e.kind == AiNoticeKind.revoked);

  void _startNew() {
    _chat.closed ? _chat.enterAnotherCode() : _chat.newConversation();
    _input.text = _chat.draft;
  }

  Future<void> _report(AiAnswerEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getLocalText.s("Report this answer?")),
        content: Text(getLocalText.s("The answer and your question will be sent to the L×Box developer.")),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(getLocalText.s("Cancel")),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(getLocalText.s("Report")),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final sent = await _chat.report(e);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(sent
          ? getLocalText.s("Report sent")
          : getLocalText.s("The report was not sent. Try again later.")),
    ));
  }

  @override
  Widget build(BuildContext context) {
    // Поверх чата может быть открыт другой экран — тогда ответа не видно.
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    final canLeave = ModalRoute.canPopOf(context) ?? false;
    return ListenableBuilder(
      listenable: _chat,
      builder: (context, _) {
        if (onTop && _chat.unseen) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _chat.markSeen();
          });
        }
        // Прежние разговоры читаются и при выключенном чате.
        final talking = _chat.active || _chat.closed || _chat.chatId != null;
        return Scaffold(
          appBar: AppBar(
            leading: canLeave ? _back(context) : null,
            // На 360 точках при крупном шрифте название иначе обрезается.
            titleSpacing: canLeave ? 0 : null,
            title: Text(getLocalText.s("AI chat")),
            actions: _actions(context),
          ),
          body: !_chat.loaded
              ? const Center(child: CircularProgressIndicator())
              : !talking
                  ? AiChatStartView(chat: _chat)
                  : Column(children: [
                      Expanded(
                        child: _chat.entries.isEmpty && !_chat.busy
                            ? _chat.readOnly == null
                                ? _empty(context)
                                : const SizedBox.shrink()
                            : _list(context),
                      ),
                      // Почему чат закрыт, сказано плашкой; она одна на все
                      // разговоры.
                      if (_chat.closed && _saysClosed)
                        const SizedBox.shrink()
                      else if (_chat.readOnly case final why?)
                        _readOnlyBar(context, why)
                      else
                        _inputBar(context),
                    ]),
        );
      },
    );
  }

  /// «Назад» — в список; точка — непрочитанное в другом разговоре.
  Widget _back(BuildContext context) => IconButton(
        icon: ListenableBuilder(
          listenable: LxboxChat.I,
          builder: (context, _) => Badge(
            isLabelVisible: _chat.unseenElsewhere ||
                LxboxChat.I.unseen ||
                _chat.letters.unseen,
            smallSize: 9,
            backgroundColor: Colors.orange,
            child: const BackButtonIcon(),
          ),
        ),
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: () => Navigator.of(context).maybePop(),
      );

  List<Widget> _actions(BuildContext context) => [
        if (_chat.active) ..._mode(context),
        IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: getLocalText.s("Delete conversation"),
          onPressed: _chat.chatId == null ? null : _delete,
        ),
        if (_chat.active)
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: getLocalText.s("AI chat settings"),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => AiChatSettingsScreen(chat: _chat))),
          ),
      ];

  List<Widget> _mode(BuildContext context) {
    final own = _chat.ownOn ? _chat.ownModel : null;
    final bypass = _chat.permissions.bypass;
    final level = own == null ? aiLevelLabel(_chat.level) : aiOwnLevelLabel(own);
    return [
      // Подсказку долгое нажатие не показывает: оно открывает экран. Для
      // TalkBack это одна кнопка с двумя действиями.
      MergeSemantics(
        child: Tooltip(
          message: [
            '${getLocalText.s("Intelligence")}: $level',
            if (own != null) getLocalText.s("Own model"),
          ].join(', '),
          triggerMode: own == null ? null : TooltipTriggerMode.manual,
          child: Semantics(
            onLongPressHint: own == null
                ? null
                : getLocalText.s("open the settings of your model"),
            child: IconButton(
              icon: own == null ? AiLevelIcon(_chat.level) : AiOwnLevelIcon(own),
              onPressed:
                  own == null ? _nextLevel : () => pickAiOwnLevel(context, _chat),
              onLongPress: own == null
                  ? null
                  : () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => AiChatOwnModelScreen(chat: _chat))),
            ),
          ),
        ),
      ),
      MergeSemantics(
        child: Tooltip(
          message: getLocalText.s("Bypass permissions"),
          child: Semantics(
            toggled: bypass,
            child: IconButton(
              icon: Icon(aiPermissionsIcon(bypass: bypass)),
              onPressed: _toggleBypass,
            ),
          ),
        ),
      ),
    ];
  }

  Widget _readOnlyBar(BuildContext context, AiReadOnly why) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
            aiReadOnlyText(why),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _startNew,
            child: Text(getLocalText.s("Start a new one")),
          ),
        ]),
      ),
    );
  }

  Widget _empty(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget hint(String text) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              alignment: AlignmentDirectional.centerStart,
              padding: const EdgeInsets.all(14),
              foregroundColor: cs.onSurface,
              side: BorderSide(color: cs.outlineVariant),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: _chat.canWrite ? () => _send(text) : null,
            child: Text(text),
          ),
        );
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8), // bottom-inset: handled — ниже поле ввода
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight - 16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(Icons.forum_outlined, size: 44, color: cs.primary),
              const SizedBox(height: 12),
              Text(getLocalText.s("What do you need help with?"),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(fontSize: 18)),
              const SizedBox(height: 6),
              Text(
                _chat.permissions.bypass
                    ? getLocalText.s("The assistant reads your settings and makes the changes itself. It asks before deleting data.")
                    : getLocalText.s("The assistant asks before what you have not allowed in the chat settings."),
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              hint(getLocalText.s("A site or an app does not open")),
              hint(getLocalText.s("Send one app through a certain country")),
              hint(getLocalText.s("Explain what my rules do")),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(BuildContext context) {
    final rows = [
      for (final e in _chat.entries)
        // Части пачки — на карточке первой из них.
        if (e is! AiUnknownEntry &&
            // Оценку из разговора для чтения уже не отправить.
            (e is! AiRatingEntry || e.good != null || _chat.readOnly == null) &&
            (e is! AiRunEntry || !aiIsLaterPart(_chat, e)))
          KeyedSubtree(key: ObjectKey(e), child: _entry(context, e)),
      if (_chat.finished)
        AiServiceLine(
            text: getLocalText.s("Conversation ended"),
            state: AiCardState.done,
            icon: Icons.check_circle_outline),
      if (aiGuardStatus(_chat.phase) case final text?)
        AiChatThinking(status: text)
      else if (_chat.busy && !_working)
        AiChatThinking(
            status: _chat.compressing
                ? getLocalText.s("Compressing the conversation…")
                : _chat.status),
    ];
    return Align(
      alignment: Alignment.topCenter,
      child: ListView.separated(
        controller: _scroll,
        reverse: true,
        shrinkWrap: true,
        padding: _chat.closed
            ? const EdgeInsets.fromLTRB(14, 8, 14, 12).withSafeBottom(context)
            : const EdgeInsets.fromLTRB(14, 8, 14, 12),
        itemCount: rows.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (_, i) => rows[rows.length - 1 - i],
        // Лента растёт с начала списка: раскрытое остаётся у своей карточки.
        findItemIndexCallback: (key) {
          final i = rows.indexWhere((r) => r.key == key);
          return i < 0 ? null : rows.length - 1 - i;
        },
      ),
    );
  }

  bool get _working => switch (_chat.entries.lastOrNull) {
        AiRunEntry(:final state) => state == AiCardState.running,
        AiDataEntry(:final state) => state == AiCardState.running,
        _ => false,
      };

  Widget _entry(BuildContext context, AiChatEntry e) => switch (e) {
        AiUserEntry() => _user(context, e),
        AiAnswerEntry() => _answer(context, e),
        AiDataEntry() => AiDataCard(entry: e, chat: _chat),
        AiRunEntry() => AiRunCard(parts: aiPartsOf(_chat, e), chat: _chat),
        AiStoppedEntry() => AiServiceLine(
            text: getLocalText.s("Stopped"),
            state: AiCardState.done,
            icon: Icons.stop),
        AiResumedEntry() => AiServiceLine(
            text: aiResumedText(),
            state: AiCardState.done),
        AiAsksFirstEntry() => AiServiceLine(
            text: aiAsksFirstText(), state: AiCardState.done),
        AiVpnBackEntry() => AiServiceLine(
            text: aiVpnBackText(e),
            state: AiCardState.done,
            ok: e.error == null),
        AiSavedEntry() => AiServiceLine(
            text: aiSavedText(e),
            state: AiCardState.done,
            icon: e.elsewhere ? Icons.info_outline : null),
        AiUndoneEntry() => AiUndoneLine(entry: e),
        AiLaterEntry() => _laterQuestion(context, e),
        AiRatingEntry() => AiRatingCard(entry: e, chat: _chat),
        AiNoticeEntry() => AiNoticeCard(entry: e, chat: _chat),
        AiUnknownEntry() => const SizedBox.shrink(),
        AiMessageEntry() => _message(context, e),
        AiCompressedEntry() => AiServiceLine(
            text: aiCompressedText(e.outcome),
            state: AiCardState.done,
            icon: e.outcome == AiCompressOutcome.done
                ? Icons.compress
                : Icons.info_outline),
      };

  Widget _copyButton(String text) => IconButton(
        visualDensity: VisualDensity.compact,
        iconSize: 18,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        icon: const Icon(Icons.copy_outlined),
        tooltip: getLocalText.s("Copy"),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: text));
          if (mounted) _tell(getLocalText.s("Copied"));
        },
      );

  Widget _user(BuildContext context, AiUserEntry e) {
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        AiUserBubble(e.text),
        _copyButton(e.text),
      ]),
    );
  }

  /// Вопрос, обещанный помощником: та же реплика, но с часами и временем.
  Widget _laterQuestion(BuildContext context, AiLaterEntry e) {
    final theme = Theme.of(context);
    final gray = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.schedule, size: 16, color: gray),
          const SizedBox(width: 6),
          Text(formatDayMonthTime(e.at),
              style: theme.textTheme.bodySmall?.copyWith(color: gray)),
        ]),
        const SizedBox(height: 4),
        AiChatText(e.text),
        Align(
            alignment: AlignmentDirectional.centerEnd,
            child: _copyButton(e.text)),
      ]),
    );
  }

  /// Кнопки под текстом; `null` — открывать нечего.
  Widget? _opens(BuildContext context,
      List<({String label, NudgeLinkAction action})> all,
      {AiMessageEntry? of}) {
    final opens = [
      for (final o in all)
        if (widget.buildScreen(o.action) != null) o,
      if (of?.button case (:final label, url: _, action: final a?)
          when widget.buildScreen(a) != null)
        (label: label, action: a),
    ];
    final site = switch (of?.button) {
      (:final label, url: final url?, action: _) => (label: label, url: url),
      _ => null,
    };
    if (opens.isEmpty && site == null) return null;
    Widget button(String label, VoidCallback go) => OutlinedButton.icon(
          icon: const Icon(Icons.open_in_new, size: 18),
          label: Text(label),
          onPressed: go,
        );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (final o in opens)
          button(o.label, () {
            final screen = widget.buildScreen(o.action);
            if (screen == null) return;
            Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => screen));
          }),
        if (site != null)
          button(site.label, () => unawaited(UrlLauncher.open(site.url))),
      ]),
    );
  }

  /// Пришло само: от команды — карточкой с подписью, от помощника — как ответ.
  Widget _message(BuildContext context, AiMessageEntry e) {
    final text = aiPresent(e.labels, e.text); // ссылки из него — в [opens]
    final buttons = _opens(context, e.opens, of: e);
    if (e.team) {
      return AiTeamCard(
          entry: e,
          when: aiChatDay(e.at, _chat.now(), clock: true),
          buttons: buttons);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AiChatText(text),
        ?buttons,
        Align(
            alignment: AlignmentDirectional.centerEnd, child: _copyButton(text)),
      ]),
    );
  }

  Widget _answer(BuildContext context, AiAnswerEntry e) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (e.text.isNotEmpty) AiChatText(aiPresent(e.labels, e.text)),
        ?_opens(context, e.opens),
        Row(children: [
          Expanded(
            child: Text(e.model ?? '',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant)),
          ),
          if (e.text.isNotEmpty) _copyButton(aiPresent(e.labels, e.text)),
          IconButton(
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            color: cs.onSurfaceVariant,
            icon: Icon(e.reported ? Icons.flag : Icons.flag_outlined),
            tooltip: getLocalText.s("Report this answer"),
            onPressed: e.reported || _chat.readOnly != null
                ? null
                : () => _report(e),
          ),
        ]),
      ]),
    );
  }

  Widget _inputBar(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final small = theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final can = _chat.canWrite;
    final used = _chat.usedPct;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // Команды — на месте строк: с клавиатурой высоты мало.
          if (_commands.isNotEmpty)
            _commandList(context)
          else ...[
            Text(getLocalText.s("Messages are sent to L×Box servers and AI services."),
                textAlign: TextAlign.center, style: small),
            if (used != null && !_chat.ownOn)
              Text(getLocalText.s("Limit used: %d%%", used),
                  textAlign: TextAlign.center, style: small),
            if (_chat.ownOn) AiUsageLine(chat: _chat),
          ],
          SizedBox(height: _chat.ownOn ? 2 : 8),
          CallbackShortcuts(
            bindings: {
              if (_commands.isNotEmpty) ...{
                const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                    _pick(-1),
                const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                    _pick(1),
                for (final k in const [
                  LogicalKeyboardKey.enter,
                  LogicalKeyboardKey.numpadEnter,
                ])
                  SingleActivator(k): _send,
              },
            },
            child: TextField(
              controller: _input,
              inputFormatters: [TextInputFormatter.withFunction(_enterRuns)],
              enabled: !_chat.locked,
              minLines: 1,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: getLocalText.s("Message or /"),
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                contentPadding:
                    const EdgeInsetsDirectional.fromSTEB(18, 12, 8, 12),
                suffixIcon: _chat.canStop && _input.text.trim().isEmpty
                    ? IconButton(
                        icon: const Icon(Icons.stop),
                        color: cs.primary,
                        tooltip: getLocalText.s("Stop"),
                        onPressed: _chat.stop,
                      )
                    : IconButton(
                        icon: const Icon(Icons.send),
                        color: cs.primary,
                        tooltip: getLocalText.s("Send"),
                        onPressed: can ? _send : null,
                      ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _commandList(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      liveRegion: true,
      label: getLocalText.s("Commands"),
      child: ConstrainedBox(
        // Боком с клавиатурой помещается одна строка, остальные — прокруткой.
        constraints: BoxConstraints(
            maxHeight: max(
                64, media.size.height - media.viewInsets.bottom - 200)),
        child: Material(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final c in _commands) _commandRow(context, c),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _commandRow(BuildContext context, AiCommand c) {
    final block = c.block(_chat);
    return ListTile(
      dense: true,
      leading: Icon(c.icon),
      title: Text(c.command, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(block == null
          ? c.says
          : '${c.title}. ${aiCommandBlockText(block)}'),
      enabled: block == null,
      selected: c == _chosen,
      selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
      onTap: () => _run(c),
    );
  }
}
