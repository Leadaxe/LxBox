import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/ai_chat/ai_level.dart';
import '../../services/ai_chat/chat_client.dart';
import '../../services/ai_chat/chat_controller.dart';
import '../../services/ai_chat/link_check.dart';
import '../../services/ai_chat/own_model.dart';
import '../../services/l10n/locale_controller.dart';
import '../../services/nudges/nudge_nav.dart' show kAiChatRouteName;
import '../../services/url_launcher.dart' as ul;
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/dpad_radio_group.dart';
import '../../widgets/safe_bottom.dart';
import '../../widgets/ui_helpers.dart';
import 'ai_chat_ask_server.dart';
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
  });

  final AiProvider provider;
  final AiLevel level;
  final ValueChanged<AiLevel>? onChanged;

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
          leading: AiOwnModelIcon(own.provider),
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

/// «Своя модель»: сервис, его адрес, ключ и модели.
class AiChatOwnModelScreen extends StatefulWidget {
  const AiChatOwnModelScreen({super.key, required this.chat});

  final AiChatController chat;

  @override
  State<AiChatOwnModelScreen> createState() => _AiChatOwnModelScreenState();
}

class _AiChatOwnModelScreenState extends State<AiChatOwnModelScreen>
    with WidgetsBindingObserver {
  late final AiOwnModel? _saved = widget.chat.ownModel;
  late final _draft = _saved ?? widget.chat.ownDraft;

  /// Сервис на экране: с моделями человека и последним годным адресом.
  late AiProvider _service = _draft?.provider ?? aiProviders.first;
  late final _url = TextEditingController(text: _service.baseUrl);
  late final _key = TextEditingController(text: _draft?.key);
  final _urlFocus = FocusNode();
  final _keyFocus = FocusNode();

  /// Чей ключ стоит в поле. Адрес сменили — ключ на новый не уходит.
  late String _keyPlace = _service.place;

  late final AiLevel _level = _draft?.level ?? AiLevel.low;
  late bool _via = _draft?.viaServer ?? false;

  /// «Не сейчас» под итогом проверки.
  bool _viaDeclined = false;
  late final AppLifecycleListener _lifecycle;
  bool _showKey = false;
  bool _touched = false;
  late bool _modelsOpen = _service.custom;
  final _scroll = ScrollController();

  late final _check = widget.chat.newLinkCheck()..addListener(_checkMoved);
  bool _connecting = false;

  /// Почему не подключилось.
  String? _failed;

  /// Список моделей сервиса и для чего его спрашивали: адрес и ключ.
  AiModelList? _list;
  (String, String)? _listFor;
  bool _listing = false;
  Timer? _listTimer;

  bool get _busy => _check.running || _connecting;

  /// Адрес введён, но это не адрес.
  bool get _badUrl =>
      _service.custom &&
      !_urlFocus.hasFocus &&
      _url.text.trim().isNotEmpty &&
      aiCleanUrl(_url.text) == null;

  /// Ключ набран раньше адреса: он к нему и относится.
  bool get _keyWaits => _keyPlace == _service.at('').place;

  AiOwnModel get _own {
    final p = _service.at(aiCleanUrl(_url.text) ?? '');
    return AiOwnModel(
        provider: p,
        key: p.place == _keyPlace || _keyWaits
            ? AiOwnModel.cleanKey(_key.text)
            : '',
        level: _level,
        viaServer: _via);
  }

  @override
  void initState() {
    super.initState();
    _keyFocus.addListener(() {
      if (!_keyFocus.hasFocus) _settle();
    });
    _urlFocus.addListener(() {
      // Прежний адрес — со своим ключом, пока его не начали менять.
      _urlFocus.hasFocus ? _keep() : _settle();
    });
    _lifecycle = AppLifecycleListener(onHide: _keep);
    WidgetsBinding.instance.addObserver(this);
    _askList();
  }

  /// Высота клавиатуры.
  double _keyboard = 0;

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final view = View.of(context);
    final now = view.viewInsets.bottom / view.devicePixelRatio;
    // Клавиатуру спрятали — ввод кончен: подсказки не остаются над экраном.
    if (_keyboard > 0 && now == 0) FocusManager.instance.primaryFocus?.unfocus();
    if ((_keyboard > 0) != (now > 0)) setState(() {});
    _keyboard = now;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Уход с экрана любым путём. Не сразу: чат под ним сейчас не перерисовать.
    scheduleMicrotask(_keeping());
    widget.chat.cancelCheck();
    _listTimer?.cancel();
    _check.dispose();
    _lifecycle.dispose();
    _urlFocus.dispose();
    _keyFocus.dispose();
    _url.dispose();
    _key.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Введённое сохраняется само, когда ввод кончен, а не на каждую букву.
  void _keep() => _keeping()();

  void Function() _keeping() {
    final chat = widget.chat, own = _own;
    // Не тронутое не сохраняется: модели могли уже смениться в новой версии.
    return _touched ? () => unawaited(chat.keepOwn(own)) : () {};
  }

  void _edited(VoidCallback change) => setState(() {
        change();
        _touched = true;
        _failed = null;
        _askAnyway = false;
        _check.clear(); // прошлый итог не о том, что введено теперь
      });

  /// Ввод кончен: привести адрес к виду, сверить, чей ключ, сохранить и
  /// спросить список моделей.
  void _settle() {
    if (!mounted) return;
    setState(() {
      final url = aiCleanUrl(_url.text);
      if (_service.custom) {
        if (url != null && url != _url.text) _url.text = url;
        _service = _service.at(url ?? '');
      }
      if (_keyPlace != _service.place) {
        if (!_keyWaits) _load(widget.chat.savedFor(_service));
        _keyPlace = _service.place;
      }
    });
    _keep();
    _askList();
  }

  /// Поставить на экран то, что человек вводил для этого сервиса раньше.
  void _load(AiOwnModel? m) {
    _key.text = m?.key ?? '';
    // У нового адреса модели выбирают заново: ключ ему не обязателен, и с
    // чужими моделями чат ушёл бы на него, едва адрес набран.
    _service = _service.withModels(m?.provider.groups ?? const {});
  }

  void _pickService(AiProvider p) {
    if (p.id == _service.id) return;
    _keep();
    final m = widget.chat.savedService(p.id);
    _edited(() {
      _service = m?.provider ?? p;
      _url.text = _service.baseUrl;
      _key.text = m?.key ?? '';
      _via = m?.viaServer ?? false;
      _keyPlace = _service.place;
      _modelsOpen = _service.custom;
      _list = null;
      _listFor = null;
    });
    _keep();
    _askList();
  }

  /// Список нужен для подсказок: у заготовки — когда открыли «Модели».
  void _askList() {
    _listTimer?.cancel();
    final own = _own;
    final ask = (own.provider.baseUrl, own.key);
    if (ask != _listFor && _listFor != null) {
      // Прежний список — о другом адресе или ключе.
      setState(() {
        _list = null;
        _listFor = null;
        _listing = false;
      });
    }
    if (own.key.isEmpty && own.needsKey ||
        aiOrigin(own.provider.baseUrl).isEmpty ||
        _busy ||
        !_modelsOpen ||
        ask == _listFor) {
      return;
    }
    _listFor = ask;
    setState(() {
      _list = null;
      _listing = true;
    });
    unawaited(() async {
      final r = await widget.chat.listModels(own);
      if (!mounted || ask != _listFor) return;
      setState(() {
        _listing = false;
        _list = r;
        // По адресу списка не было, он нашёлся рядом: адрес — тот.
        if (_service.custom && r.url != _service.baseUrl && !_urlFocus.hasFocus) {
          _service = _service.at(r.url);
          _url.text = r.url;
          _listFor = (r.url, own.key);
          _touched = true;
        }
      });
      _keep();
    }());
  }

  void _setModels(AiLevel l, List<String> models) {
    _edited(() => _service = _service.withModels({..._service.groups, l: models}));
    _keep();
  }

  void _checkMoved() {
    if (!mounted) return;
    setState(() {});
    // Стёртый итог экран не двигает: в это время печатают.
    if (_check.server != null) _showEnd();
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

  /// Остальных спрашивать незачем: ключ не принят или отказал сам сервер чата.
  bool _enough(AiModelProbe p) => switch (p.reply.error['model_status']) {
        401 => true,
        403 => !_service.custom,
        null => p.reply.check == null,
        _ => false,
      };

  Future<void> _runCheck() async {
    _settle();
    final own = _own;
    if (!own.complete) return;
    setState(() {
      _failed = null;
      _viaDeclined = false;
      _modelsOpen = true; // итог — у каждой модели
    });
    await _check.run(
        names: {
          for (final l in own.provider.levels) ...own.provider.modelsOf(l),
        }.toList(),
        askModel: (name) => widget.chat.probeOwn(own, name),
        enough: _enough,
        modelUrl: own.provider.baseUrl,
        serverAsks: own.serverAsks);
  }

  /// Сервис на экране — тот, что подключён.
  bool get _connected =>
      widget.chat.ownModel?.provider.place == _service.place;

  /// Что удалять: у сервиса на экране сохранён ключ или готовый адрес без
  /// ключа. Пока правят адрес, чей это ключ, ещё не решено.
  AiOwnModel? get _stored {
    final m = _urlFocus.hasFocus ? null : widget.chat.savedFor(_service);
    return m != null && (m.key.isNotEmpty || m.complete) ? m : null;
  }

  Future<void> _delete(AiOwnModel saved) async {
    final chat = widget.chat;
    final address = saved.key.isEmpty; // ключа нет — удаляется адрес
    final title = address
        ? getLocalText.s("Delete the address?")
        : getLocalText.s("Delete the key?");
    if (!_connected) {
      final ok = await showDeleteConfirmDialog(context,
          title: title,
          message: address
              ? getLocalText.s("The chat does not use this address, the conversation stays.")
              : getLocalText.s("The chat does not use this key, the conversation stays."));
      if (ok != true || !mounted) return;
      _edited(() {
        _key.clear();
        if (!address) return;
        _url.clear();
        _service = _service.preset;
        _keyPlace = _service.place;
      });
      if (address) unawaited(chat.forgetOwn(saved));
      _keep();
      _askList();
      return;
    }
    final ok = await showDeleteConfirmDialog(context,
        title: title,
        message: chat.hasPromo
            ? getLocalText.s("The chat will go on with the promo code, the conversation stays.")
            : address
                ? getLocalText.s("Without this address the AI chat turns off and all conversations are erased from this device. On the server they are kept for up to 30 days.")
                : getLocalText.s("Without the key the AI chat turns off and all conversations are erased from this device. On the server they are kept for up to 30 days."));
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

  /// Connect нажали, а какая-то модель проверку не прошла: они названы, и
  /// решает человек.
  bool _askAnyway = false;

  List<String> get _names => {
        for (final l in _service.levels) ..._service.modelsOf(l),
      }.toList();

  List<String> get _refused => [
        for (final n in _names)
          if (_check.models[n] case final r? when !AiLinkCheck.fits(r)) n,
      ];

  Future<void> _connect() async {
    _settle();
    if (!_own.complete) return;
    if (!_askAnyway) {
      if (_names.any((n) => !_check.models.containsKey(n))) await _runCheck();
      if (!mounted) return;
      if (_refused.isNotEmpty) {
        setState(() => _askAnyway = true);
        return _showEnd();
      }
    }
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
    final own = _own;
    final ready = own.complete;
    const spinner = SizedBox(
        width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
    return Scaffold(
      appBar: AppBar(title: Text(getLocalText.s("Own model"))),
      // Не ListView: высота экрана нужна точная — итог проверки ниже всего.
      body: SingleChildScrollView(
        controller: _scroll,
        padding:
            // Над клавиатурой есть куда прокрутить и последнее поле моделей.
            EdgeInsets.fromLTRB(20, 12, 20, _keyboard > 0 ? 200 : 24)
                .withSafeBottom(context),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DropdownButtonFormField<String>(
            key: ValueKey(_service.id),
            initialValue: _service.id,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: getLocalText.s("Service"),
              border: const OutlineInputBorder(),
            ),
            items: [
              for (final p in aiProviders)
                DropdownMenuItem(
                    value: p.id,
                    child: Text(p.custom
                        ? getLocalText.s("Custom address")
                        : p.name)),
            ],
            onChanged: _busy
                ? null
                : (id) =>
                    _pickService(aiProviders.firstWhere((p) => p.id == id)),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _url,
            focusNode: _urlFocus,
            enabled: !_busy,
            readOnly: !_service.custom,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: getLocalText.s("API address (URL)"),
              border: const OutlineInputBorder(),
              helperText: getLocalText.s("Protocol: OpenAI-compatible"),
              errorText: aiIsPlainHttp(_url.text) && _service.custom
                  ? getLocalText.s("Only https:// addresses work: over http:// the key and the conversation go unencrypted")
                  : _badUrl
                  ? getLocalText.s("Enter an address like %s", 'https://example.com/v1')
                  : null,
              errorMaxLines: 3,
            ),
            onChanged: (_) => _edited(() {}),
          ),
          if (_service.custom)
            _warning(
                cs,
                own.key.isEmpty
                    ? getLocalText.s("The owner of this address sees the conversation")
                    : getLocalText.s("The owner of this address sees your key and the conversation")),
          const SizedBox(height: 16),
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
              // Свой адрес: «ключ остаётся на устройстве» было бы неправдой.
              helperText: [
                if (_service.custom && !own.needsKey && own.key.isEmpty)
                  getLocalText.s("Leave empty if this address needs no key."),
                !own.canViaServer
                  ? getLocalText.s("The key does not go to our server. The conversation is kept there for 30 days.")
                  : getLocalText.s("The key stays on this device unless “Go through the L×Box server” is on. The conversation is kept on our server for 30 days."),
              ].join(' '),
              helperMaxLines: 5,
              suffixIcon: IconButton(
                tooltip: _showKey
                    ? getLocalText.s("Hide")
                    : getLocalText.s("Show"),
                icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility,
                    size: 20),
                onPressed: () => setState(() => _showKey = !_showKey),
              ),
            ),
            onChanged: (_) {
              _edited(() {});
              // Ключ вставляют и остаются в поле: список — чуть погодя.
              _listTimer?.cancel();
              _listTimer = Timer(const Duration(seconds: 1), _askList);
            },
          ),
          if (_service.keyPage.isNotEmpty) _howToGetKey(theme, small),
          const SizedBox(height: 8),
          if (_modelsOpen) _listLine(cs),
          _modelsHeader(theme),
          if (_modelsOpen) ...[
            Text(getLocalText.s("The model needs a context window of at least 128K tokens"),
                style: small),
            for (final l in AiLevel.values) ..._levelModels(theme, l),
            if (!_service.custom && !_service.sameModels(_service.preset))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: _busy ? null : _restore,
                  child: Text(getLocalText.s("Restore defaults")),
                ),
              ),
          ],
          if (own.canViaServer) _viaServer(small),
          if (!widget.chat.active) ...[
            const SizedBox(height: 8),
            const AiChatTerms(),
          ],
          const SizedBox(height: 16),
          if (!ready)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                  aiOrigin(own.provider.baseUrl).isEmpty
                      ? getLocalText.s("Enter the API address.")
                      : own.key.isEmpty && own.needsKey
                          ? getLocalText.s("Enter the key to connect the model.")
                          : getLocalText.s("Add at least one model to Low."),
                  style: small),
            ),
          if (_askAnyway && _refused.isNotEmpty) ...[
            _refusedBlock(theme),
            ?_serverQuestion(own),
          ],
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
                      _connecting
                          ? spinner
                          : Text(_askAnyway
                              ? getLocalText.s("Connect anyway")
                              : getLocalText.s("Connect")),
                ),
              if (_stored case final saved?)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: cs.error),
                  onPressed: _busy ? null : () => _delete(saved),
                  child: _connecting && _connected
                      ? spinner
                      : Text(saved.key.isEmpty
                          ? getLocalText.s("Delete the address")
                          : getLocalText.s("Delete the key")),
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
            provider: own.provider.title,
            // Отказ одной модели уже назван у неё.
            failure: (r) => _enough(r) ? _reason(r.reply) : '',
          ),
          if (!_askAnyway) ?_serverQuestion(own),
        ]),
      ),
    );
  }

  /// Ни одна модель не подошла, и сервис отказал по стране.
  bool get _askServer =>
      !AiLinkCheck.fits(_check.model) &&
      _check.models.values.any((r) => r.askServer);

  /// Вопрос о сервере — под причиной отказа: итогом проверки или списком
  /// неподошедших моделей. `null` — спрашивать не о чем.
  Widget? _serverQuestion(AiOwnModel own) {
    if (_check.running || _viaDeclined || !_askServer) return null;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 30, top: 12, bottom: 16),
      child: AiAskServer(
        name: own.serverService?.name ?? '',
        onYes: _busy
            ? null
            : () {
                final connect = _askAnyway;
                _setVia(true);
                unawaited(connect ? _connect() : _runCheck());
              },
        onNo: () => setState(() => _viaDeclined = true),
      ),
    );
  }

  void _setVia(bool v) {
    _edited(() => _via = v);
    _keep();
  }

  Widget _viaServer(TextStyle? small) => CheckboxListTile(
        value: _via,
        onChanged: _busy ? null : (v) => _setVia(v ?? false),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: Text(getLocalText.s("Go through the L×Box server")),
        subtitle: Text(
            getLocalText.s(
                "Turn on if the service does not answer from your country. The key passes through the server."),
            style: small),
      );

  Widget _warning(ColorScheme cs, String text) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.warning_amber_rounded, size: 20, color: cs.error),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ]),
      );

  /// Не прошедшие проверку модели с причиной; у одной причины — одна строка.
  Widget _refusedBlock(ThemeData theme) {
    final cs = theme.colorScheme;
    final why = <String, List<String>>{};
    for (final n in _refused) {
      final r = _check.models[n]!;
      final reason = r.lostPath != null
          ? getLocalText.s("No connection to the service")
          : r.reply.check != null
              ? getLocalText.s("Cannot call functions")
              : _reason(r.reply).split('\n').last;
      (why[reason] ??= []).add(n);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.warning_amber_rounded, size: 20, color: cs.error),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(getLocalText.s("Did not pass the check:")),
            for (final e in why.entries)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('${e.value.join(', ')} — ${e.key}'),
              ),
            if (!_service.custom && !_service.sameModels(_service.preset))
              TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: _busy ? null : _restore,
                child: Text(getLocalText.s("Restore defaults")),
              ),
          ]),
        ),
      ]),
    );
  }

  void _restore() {
    _edited(() => _service = _service.preset);
    _keep();
  }

  Widget _howToGetKey(ThemeData theme, TextStyle? small) => Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: ValueKey('key ${_service.id}'),
          initiallyExpanded: _saved == null,
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: Text(getLocalText.s("Get a key")),
          children: [
            for (final (i, s) in _service.keySteps().indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 22, child: Text('${i + 1}.')),
                  Expanded(child: Text(s)),
                ]),
              ),
            Text(_service.keyNote(), style: small),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(_service.keyButton()),
              onPressed: () => ul.UrlLauncher.open(_service.keyPage),
            ),
          ],
        ),
      );

  /// Отдал ли сервис список моделей.
  Widget _listLine(ColorScheme cs) {
    final list = _list;
    if (list == null && !_listing) return const SizedBox.shrink();
    final ok = list != null && list.models.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 20,
          height: 20,
          child: list == null
              ? const Padding(
                  padding: EdgeInsets.all(2),
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(
                  ok
                      ? Icons.check
                      : list.refused
                          ? Icons.error_outline
                          : Icons.info_outline,
                  size: 20,
                  color: ok
                      ? Colors.green
                      : list.refused
                          ? cs.error
                          : cs.onSurfaceVariant),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(list == null
              ? getLocalText.s("Asking the service for its models…")
              : ok
                  ? getLocalText.plural("The service sent a list: %d models", list.models.length)
                  : list.refused
                      ? getLocalText.s("The service did not accept the key.")
                      : _service.custom
                          ? getLocalText.s("The service did not send a list of models. Type the names by hand")
                          : getLocalText.s("The service did not send a list of models. The ones below are already chosen.")),
        ),
      ]),
    );
  }

  Widget _modelsHeader(ThemeData theme) => ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(_modelsOpen
            ? getLocalText.s("Models, tried from top to bottom")
            : getLocalText.s("Models")),
        subtitle: _modelsOpen
            ? null
            : Text([
                for (final l in _service.levels)
                  '${aiLevelLabel(l)} ${_service.modelsOf(l).length}',
              ].join(' · ')),
        trailing: Icon(_modelsOpen ? Icons.expand_less : Icons.expand_more),
        onTap: () {
          setState(() => _modelsOpen = !_modelsOpen);
          _askList();
        },
      );

  List<Widget> _levelModels(ThemeData theme, AiLevel l) {
    final models = _service.modelsOf(l);
    return [
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(children: [
          AiLevelIcon(l),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
                l == AiLevel.low
                    ? getLocalText.s("Low (at least one is needed)")
                    : aiLevelLabel(l),
                style: theme.textTheme.titleSmall),
          ),
        ]),
      ),
      for (final (i, m) in models.indexed)
        _ModelRow(
          key: ValueKey('${l.name} $m'),
          number: i + 1,
          name: m,
          // Отказ ключа — не о модели: он назван внизу, под кнопками.
          result: switch (_check.models[m]) {
            final r? when !_enough(r) => r,
            _ => null,
          },
          asking: _check.asking == m,
          reason: _reason,
          onRemove: _busy
              ? null
              : () => _setModels(l, [
                    for (final x in models)
                      if (x != m) x,
                  ]),
        ),
      _ModelField(
        key: ValueKey('${_service.id} ${l.name}'),
        options: [
          for (final o in _list?.models ?? const <AiListedModel>[])
            if (!models.contains(o.name)) o,
        ],
        enabled: !_busy,
        onAdd: (name) {
          if (!models.contains(name)) _setModels(l, [...models, name]);
        },
      ),
    ];
  }
}

/// Модель в очереди и итог её проверки.
class _ModelRow extends StatelessWidget {
  const _ModelRow({
    super.key,
    required this.number,
    required this.name,
    required this.result,
    required this.asking,
    required this.reason,
    required this.onRemove,
  });

  final int number;
  final String name;
  final AiModelProbe? result;
  final bool asking;
  final String Function(AiChatReply) reason;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall;
    final r = result;
    final fits = AiLinkCheck.fits(r);
    return Row(children: [
      SizedBox(width: 24, child: Text('$number', textAlign: TextAlign.end)),
      const SizedBox(width: 10),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name),
            if (r != null)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // У отказа значка нет: рядом крестик «удалить».
                if (fits) ...[
                  const Icon(Icons.check, size: 16, color: Colors.green),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    fits
                        ? getLocalText.s("Fits")
                        : r.lostPath != null
                            ? getLocalText.s("No connection to the service")
                            : r.reply.check != null
                                ? getLocalText.s("Cannot call functions")
                                : reason(r.reply),
                    style:
                        small?.copyWith(color: fits ? Colors.green : cs.error),
                  ),
                ),
              ]),
          ]),
        ),
      ),
      if (asking)
        const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2)),
      IconButton(
        icon: const Icon(Icons.close, size: 20),
        tooltip: getLocalText.s("Delete"),
        onPressed: onRemove,
      ),
    ]);
  }
}

/// Поле модели: выбор из списка сервиса, который сужается по набранному, и
/// ввод своего имени.
class _ModelField extends StatefulWidget {
  const _ModelField({
    super.key,
    required this.options,
    required this.enabled,
    required this.onAdd,
  });

  final List<AiListedModel> options;
  final bool enabled;
  final ValueChanged<String> onAdd;

  @override
  State<_ModelField> createState() => _ModelFieldState();
}

class _ModelFieldState extends State<_ModelField> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _bad = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focus.hasFocus) return;
      // Списка нет или имя в нём есть — набрана модель. Иначе это был поиск:
      // оставшись в поле, он выглядит добавленной моделью.
      final typed = _text.text.trim();
      if (widget.options.isEmpty ||
          widget.options.any((o) => o.name == typed)) {
        _add(typed);
      } else if (!_bad) {
        _text.clear();
      }
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _add(String raw) {
    final name = AiOwnModel.cleanKey(raw);
    if (name.isEmpty || !mounted) return;
    if (!aiModelNameOk(name)) {
      setState(() => _bad = true);
      return;
    }
    _text.clear();
    widget.onAdd(name);
  }

  /// Подходящие из списка; первой — само набранное, если такого имени в нём нет.
  List<AiListedModel> _matching(String typed) {
    final words = typed.toLowerCase().split(RegExp(r'\s+'));
    final own = typed.trim();
    return [
      if (aiModelNameOk(own) && !widget.options.any((o) => o.name == own))
        (name: own, tools: null, small: false),
      for (final o in widget.options)
        if (words.every(o.name.toLowerCase().contains)) o,
    ];
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 6),
        child: LayoutBuilder(
          builder: (context, box) => RawAutocomplete<AiListedModel>(
            textEditingController: _text,
            focusNode: _focus,
            displayStringForOption: (o) => o.name,
            optionsBuilder: (v) => _matching(v.text),
            onSelected: (o) => _add(o.name),
            fieldViewBuilder: (context, text, focus, _) => TextField(
              controller: text,
              focusNode: focus,
              enabled: widget.enabled,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              // Под полем — место для подсказок, над клавиатурой.
              scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 220),
              decoration: InputDecoration(
                isDense: true,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.add, size: 20),
                suffixIcon: widget.options.isEmpty
                    ? null
                    : const Icon(Icons.arrow_drop_down),
                // Крупный шрифт на узком экране: уменьшить, а не обрезать.
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(getLocalText.s("Choose or type")),
                ),
                errorText: _bad
                    ? getLocalText.s("Only letters, digits and _ . : / @ ~ + -, up to 120 characters.")
                    : null,
                errorMaxLines: 2,
              ),
              onChanged: (_) {
                if (_bad) setState(() => _bad = false);
              },
              onSubmitted: _add,
            ),
            optionsViewBuilder: (context, onSelected, options) => Align(
              alignment: AlignmentDirectional.topStart,
              child: Material(
                elevation: 4,
                child: ConstrainedBox(
                  constraints:
                      BoxConstraints(maxHeight: 240, maxWidth: box.maxWidth),
                  child: ListView.builder(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    itemCount: options.length,
                    itemBuilder: (context, i) {
                      final o = options.elementAt(i);
                      final listed = widget.options.contains(o);
                      final note = o.tools == false
                          ? getLocalText.s("Cannot call functions")
                          : o.small
                              ? getLocalText.s("Small context window")
                              : null;
                      return ListTile(
                        dense: true,
                        leading: listed ? null : const Icon(Icons.add, size: 20),
                        title: Text(listed
                            ? o.name
                            : getLocalText.s("Add “%s”", o.name)),
                        subtitle: note == null ? null : Text(note),
                        onTap: () => onSelected(o),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
