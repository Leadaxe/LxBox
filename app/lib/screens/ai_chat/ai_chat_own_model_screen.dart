import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/ai_chat/ai_level.dart';
import '../../services/ai_chat/chat_client.dart';
import '../../services/ai_chat/chat_controller.dart';
import '../../services/ai_chat/own_model.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/nudges/nudge_nav.dart' show kAiChatRouteName;
import '../../services/url_launcher.dart' as ul;
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/dpad_radio_group.dart';
import '../../widgets/safe_bottom.dart';
import '../../widgets/ui_helpers.dart';
import 'ai_chat_code_view.dart';
import 'ai_chat_icons.dart';
import 'ai_chat_path_text.dart';
import 'ai_chat_text.dart';

/// Сила своей модели: группы, где есть проверенные модели, и сами модели.
class _Levels extends StatelessWidget {
  const _Levels({
    required this.provider,
    required this.level,
    required this.onChanged,
    this.padding,
  });

  final AiProvider provider;
  final AiLevel level;
  final ValueChanged<AiLevel>? onChanged;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) => DpadRadioGroup<AiLevel>(
        groupValue: provider.nearest(level),
        onChanged: (l) {
          if (l != null) onChanged?.call(l);
        },
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final l in provider.levels)
            RadioListTile<AiLevel>(
              value: l,
              enabled: onChanged != null,
              contentPadding: padding,
              secondary: AiLevelIcon(l),
              title: Text(aiLevelLabel(l)),
              subtitle: Text(provider.modelsOf(l).join('\n')),
            ),
        ]),
      );
}

/// Выбор силы по нажатию на фигуру.
Future<void> pickAiOwnLevel(BuildContext context, AiChatController chat) async {
  final own = chat.ownModel;
  if (own == null) return;
  final level = await showAppBottomSheet<AiLevel>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const AiOwnModelIcon(),
          title: Text(getLocalText.s("Intelligence"),
              style: Theme.of(ctx).textTheme.titleMedium),
        ),
        _Levels(
          provider: own.provider,
          level: own.level,
          onChanged: Navigator.of(ctx).pop,
        ),
      ]),
    ),
  );
  if (level != null) await chat.setOwnLevel(level);
}

/// «Своя модель»: поставщик, ключ, сила и как получить ключ.
class AiChatOwnModelScreen extends StatefulWidget {
  const AiChatOwnModelScreen({super.key, required this.chat});

  final AiChatController chat;

  @override
  State<AiChatOwnModelScreen> createState() => _AiChatOwnModelScreenState();
}

class _AiChatOwnModelScreenState extends State<AiChatOwnModelScreen> {
  late final AiOwnModel? _saved = widget.chat.ownModel;
  late final _draft = _saved ?? widget.chat.ownDraft;
  late final _key = TextEditingController(text: _draft?.key);
  final _keyFocus = FocusNode();
  late final AppLifecycleListener _lifecycle;
  late AiProvider _provider = _draft?.provider ?? aiProviders.first;
  late AiLevel _level = _draft?.level ?? AiLevel.low;
  bool _showKey = false;
  bool _touched = false;
  final _scroll = ScrollController();

  late final _check = widget.chat.newLinkCheck()..addListener(_checkMoved);
  bool _connecting = false;

  /// Почему не подключилось.
  String? _failed;

  bool get _busy => _check.running || _connecting;
  AiOwnModel get _own => AiOwnModel(
      provider: _provider, key: AiOwnModel.cleanKey(_key.text), level: _level);

  @override
  void initState() {
    super.initState();
    _keyFocus.addListener(() {
      if (!_keyFocus.hasFocus) _keep();
    });
    _lifecycle = AppLifecycleListener(onHide: _keep);
  }

  @override
  void dispose() {
    // Уход с экрана любым путём. Не сразу: чат под ним сейчас не перерисовать.
    scheduleMicrotask(_keeping());
    widget.chat.cancelCheck();
    _check.dispose();
    _lifecycle.dispose();
    _keyFocus.dispose();
    _key.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Введённое сохраняется само: модель — при выборе, ключ — когда ввод
  /// кончен, а не на каждую букву.
  void _keep() => _keeping()();

  void Function() _keeping() {
    final chat = widget.chat, own = _own;
    // Не тронутое не сохраняется: выбранной модели могло уже не быть в списке.
    return _touched ? () => unawaited(chat.keepOwn(own)) : () {};
  }

  void _pickLevel(AiLevel l) {
    _edited(() => _level = l);
    // Недописанный ключ вместе с моделью не сохраняется.
    if (_keyFocus.hasFocus && widget.chat.ownModel != null) {
      unawaited(widget.chat.setOwnLevel(l));
    } else {
      _keep();
    }
  }

  void _edited(VoidCallback change) => setState(() {
        change();
        _touched = true;
        _failed = null;
        _check.clear(); // прошлый итог не о том, что введено теперь
      });

  void _checkMoved() {
    if (!mounted) return;
    setState(() {});
    _showEnd();
  }

  /// Итог раздвигает экран: кнопки под ним остаются на виду.
  void _showEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      });

  static String _reason(AiChatReply r) {
    final wait = r.error['retry_after_s'];
    return !r.ok
        ? getLocalText.s("No connection to the chat server.")
        : [
            r.errorMessage.isEmpty
                ? getLocalText.s("The model could not be checked. Try again later.")
                : r.errorMessage,
            if (r.error['detail'] case final String d when d.isNotEmpty) d,
            if (wait is num)
              aiRetryText(DateTime.now().add(Duration(seconds: wait.toInt()))),
          ].join('\n');
  }

  void _runCheck() {
    _keep();
    setState(() => _failed = null);
    final own = _own;
    unawaited(_check.run(
        askModel: () => widget.chat.probeOwn(own),
        modelUrl: own.provider.baseUrl));
  }

  Future<void> _deleteKey() async {
    final chat = widget.chat;
    final ok = await showDeleteConfirmDialog(context,
        title: getLocalText.s("Delete the key?"),
        message: chat.hasPromo
            ? getLocalText.s("The chat will go on with the promo code, the conversation stays.")
            : getLocalText.s("Without the key the AI chat turns off and the conversation is erased from this device. On the server the conversation is kept for up to 30 days."));
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    setState(() => _connecting = true);
    _touched = false; // уход с экрана не должен вернуть удалённый ключ
    final done = await chat.removeOwn();
    if (!mounted) return;
    if (done) {
      nav.popUntil(
          (r) => r.settings.name == kAiChatRouteName || r.isFirst);
      return;
    }
    setState(() => _connecting = false);
    messenger.showSnackBar(SnackBar(
        content: Text(getLocalText.s("No connection to the chat server. The AI chat stays on."))));
  }

  Future<void> _connect() async {
    setState(() {
      _connecting = true;
      _failed = null;
      _check.clear();
    });
    final r = await widget.chat.connectOwn(_own);
    if (!mounted) return;
    if (r == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _connecting = false;
      _failed = _reason(r);
    });
    _showEnd();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final small = theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final steps = _provider.keySteps();
    final ready = AiOwnModel.cleanKey(_key.text).isNotEmpty;
    const spinner = SizedBox(
        width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
    return Scaffold(
      appBar: AppBar(title: Text(getLocalText.s("Own model"))),
      body: ListView(
        controller: _scroll,
        padding:
            const EdgeInsets.fromLTRB(20, 12, 20, 24).withSafeBottom(context),
        children: [
          DropdownButtonFormField<AiProvider>(
            initialValue: _provider,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: getLocalText.s("Provider"),
              border: const OutlineInputBorder(),
            ),
            items: [
              for (final p in aiProviders)
                DropdownMenuItem(value: p, child: Text(p.name)),
            ],
            onChanged: _busy
                ? null
                : (p) => _edited(() {
                      if (p == null || p == _provider) return;
                      _provider = p;
                    }),
          ),
          Theme(
            data: theme.copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              initiallyExpanded: _saved == null,
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text(getLocalText.s("How to get a %s key", _provider.name)),
              children: [
                for (final (i, s) in steps.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(width: 22, child: Text('${i + 1}.')),
                          Expanded(child: Text(s)),
                        ]),
                  ),
                Text(
                  getLocalText.s("You do not need to set up payment (Set up billing)."),
                  style: small,
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: Text(getLocalText.s("Open Google AI Studio")),
                  onPressed: () => ul.UrlLauncher.open(_provider.keyPage),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _key,
            focusNode: _keyFocus,
            textInputAction: TextInputAction.done,
            enabled: !_busy,
            obscureText: !_showKey,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: getLocalText.s("API key"),
              border: const OutlineInputBorder(),
              helperText: getLocalText.s("The key stays on this device. The conversation is kept on our server for 30 days."),
              helperMaxLines: 3,
              suffixIcon: IconButton(
                tooltip: _showKey
                    ? getLocalText.s("Hide")
                    : getLocalText.s("Show"),
                icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility,
                    size: 20),
                onPressed: () => setState(() => _showKey = !_showKey),
              ),
            ),
            onChanged: (_) => _edited(() {}),
          ),
          const SizedBox(height: 16),
          Text(getLocalText.s("Intelligence"),
              style: theme.textTheme.labelLarge?.copyWith(color: cs.primary)),
          _Levels(
            provider: _provider,
            level: _level,
            padding: EdgeInsets.zero,
            onChanged: _busy ? null : _pickLevel,
          ),
          if (!widget.chat.active) ...[
            const SizedBox(height: 8),
            const AiChatTerms(),
          ],
          const SizedBox(height: 16),
          if (!ready)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(getLocalText.s("Enter the key to connect the model."),
                  style: small),
            ),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: ready && !_busy ? _runCheck : null,
                child: Text(getLocalText.s("Check connection")),
              ),
              // У подключённой всё сохраняется само.
              if (widget.chat.ownModel == null)
                FilledButton(
                  onPressed: ready && !_busy ? _connect : null,
                  child:
                      _connecting ? spinner : Text(getLocalText.s("Connect")),
                )
              else
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: cs.error),
                  onPressed: _busy ? null : _deleteKey,
                  child: _connecting
                      ? spinner
                      : Text(getLocalText.s("Delete the key")),
                ),
            ],
          ),
          if (_failed case final text?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.error_outline, size: 20, color: cs.error),
                const SizedBox(width: 10),
                Expanded(child: Text(text)),
              ]),
            ),
          AiLinkCheckView(
            check: _check,
            provider: _provider.name,
            failure: (r) => _reason(r.reply),
          ),
        ],
      ),
    );
  }
}
