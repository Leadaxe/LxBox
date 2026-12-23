import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/ai_chat/chat_client.dart';
import '../../services/ai_chat/chat_controller.dart';
import '../../services/ai_chat/own_model.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/url_launcher.dart' as ul;
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/dpad_radio_group.dart';
import '../../widgets/safe_bottom.dart';
import 'ai_chat_code_view.dart';
import 'ai_chat_icons.dart';
import 'ai_chat_text.dart';

/// Список моделей поставщика. `true` — выбрали другую.
Future<bool> pickAiModel(BuildContext context, AiChatController chat) async {
  final own = chat.ownModel;
  if (own == null) return false;
  final id = await showAppBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: DpadRadioGroup<String>(
        groupValue: own.model,
        onChanged: (m) => Navigator.of(ctx).pop(m),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const AiOwnModelIcon(),
            title: Text(getLocalText.s("Model"),
                style: Theme.of(ctx).textTheme.titleMedium),
          ),
          for (final m in own.provider.models)
            RadioListTile<String>(value: m, title: Text(m)),
        ]),
      ),
    ),
  );
  if (id == null || id == own.model) return false;
  await chat.setOwnModelName(id);
  return true;
}

/// «Своя модель»: поставщик, ключ, модель и как получить ключ.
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
  late AiProvider _provider = _draft?.provider ?? kAiProviders.first;
  // Модель, которой в списке больше нет, — на модель по умолчанию.
  late String _model = _provider.models.firstWhere((m) => m == _draft?.model,
      orElse: () => _provider.models.first);
  bool _showKey = false;
  bool _touched = false;
  final _scroll = ScrollController();

  /// Что идёт: проверка или подключение.
  bool _checking = false;
  bool _connecting = false;

  /// Итог последнего нажатия: значок, слова, это ошибка.
  ({IconData icon, String text, bool bad})? _result;

  bool get _busy => _checking || _connecting;
  AiOwnModel get _own => AiOwnModel(
      provider: _provider, key: AiOwnModel.cleanKey(_key.text), model: _model);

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

  void _pickModel(String id) {
    _edited(() => _model = id);
    // Недописанный ключ вместе с моделью не сохраняется.
    if (_keyFocus.hasFocus && widget.chat.ownModel != null) {
      unawaited(widget.chat.setOwnModelName(id));
    } else {
      _keep();
    }
  }

  void _edited(VoidCallback change) => setState(() {
        change();
        _touched = true;
        _result = null;
      });

  /// Итог раздвигает экран: кнопки под ним остаются на виду.
  void _showEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      });

  static ({IconData icon, String text, bool bad}) _failure(AiChatReply r) {
    final wait = r.error['retry_after_s'];
    return (
      icon: Icons.error_outline,
      bad: true,
      text: !r.ok
          ? getLocalText.s("No connection to the chat server.")
          : [
              r.errorMessage.isEmpty
                  ? getLocalText.s("The model could not be checked. Try again later.")
                  : r.errorMessage,
              if (r.error['detail'] case final String d when d.isNotEmpty) d,
              if (wait is num)
                aiRetryText(DateTime.now().add(Duration(seconds: wait.toInt()))),
            ].join('\n'),
    );
  }

  Future<void> _check() async {
    _keep();
    setState(() {
      _checking = true;
      _result = null;
    });
    final r = await widget.chat.checkOwn(_own);
    if (!mounted) return;
    setState(() {
      _checking = false;
      _result = switch (r.check?['tools']) {
        null => _failure(r),
        true => (
            icon: Icons.check_circle_outline,
            text: getLocalText.s("The model answers. Tap “Connect”."),
            bad: false,
          ),
        _ => (
            icon: Icons.error_outline,
            text: getLocalText.s("The model answers but cannot perform actions. Choose another model."),
            bad: true,
          ),
      };
    });
    _showEnd();
  }

  Future<void> _connect() async {
    setState(() {
      _connecting = true;
      _result = null;
    });
    final r = await widget.chat.connectOwn(_own);
    if (!mounted) return;
    if (r == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _connecting = false;
      _result = _failure(r);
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
              for (final p in kAiProviders)
                DropdownMenuItem(value: p, child: Text(p.name)),
            ],
            onChanged: _busy
                ? null
                : (p) => _edited(() {
                      if (p == null || p == _provider) return;
                      _provider = p;
                      _model = p.models.first;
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
          DropdownButtonFormField<String>(
            key: ValueKey(_provider.id),
            initialValue: _model,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: getLocalText.s("Model"),
              border: const OutlineInputBorder(),
            ),
            items: [
              for (final m in _provider.models)
                DropdownMenuItem(value: m, child: Text(m)),
            ],
            onChanged:
                _busy ? null : (m) => _pickModel(m ?? _model),
          ),
          if (!widget.chat.active) ...[
            const SizedBox(height: 8),
            const AiChatTerms(),
          ],
          const SizedBox(height: 16),
          if (_result case final r?)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(r.icon, size: 20, color: r.bad ? cs.error : cs.primary),
                const SizedBox(width: 10),
                Expanded(child: Text(r.text)),
              ]),
            )
          else if (!ready)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(getLocalText.s("Enter the key to connect the model."),
                  style: small),
            ),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: ready && !_busy ? _check : null,
                child: _checking ? spinner : Text(getLocalText.s("Check model")),
              ),
              FilledButton(
                onPressed: ready && !_busy ? _connect : null,
                child: _connecting ? spinner : Text(getLocalText.s("Connect")),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
