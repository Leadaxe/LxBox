import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../controllers/subscription_controller.dart';
import '../widgets/masque_sni_field.dart';
import '../widgets/ui_helpers.dart';
import '../widgets/warp_http_field.dart' show WarpServerFixHint;
import '../widgets/warp_server_fields.dart';
import '../services/warp/nat64_gateway.dart';
import '../services/warp/masque_http.dart' show MasqueHttp;
import '../services/warp/warp_server.dart'
    show
        WarpServerLists,
        WarpServerOption,
        hostPort,
        isValidPort,
        isValidWarpHost;
import '../services/warp/masquerade_params.dart';
import '../services/warp/warp_account.dart';
import '../services/warp/masque_account.dart';
import '../services/warp/warp_endpoint_picker.dart';
import '../services/warp/scan/scan_pool.dart';
import '../services/settings_storage.dart';
import '../services/url_launcher.dart';
import 'folder_detail_screen.dart';
import 'warp_experiment_screen.dart';
import '../services/l10n/locale_controller.dart';
import '../widgets/safe_bottom.dart';
import '../widgets/masquerade_fields.dart';
import '../services/wireguard/masquerade_source.dart';
import '../services/warp/quick_start.dart';
import '../services/warp/quick_start_host.dart';
import 'warp_wizard/warp_auto_tab.dart';
import '../services/warp/device_ipv6.dart';

/// §025 — Full-screen визард «Get WARP». Открывается из overflow-меню
/// Subscriptions. Один тап «Register» для free; license/endpoint опциональны
/// под «Advanced».
///
/// Поведение: `subController.addWarp(...)` регистрирует устройство в Cloudflare
/// (приватный ключ генерится на телефоне) и добавляет готовый WireGuard-узел.
/// После успеха → [onAdded] (regenerate config + save в parent) → pop.
class WarpWizardScreen extends StatefulWidget {
  const WarpWizardScreen({
    super.key,
    required this.subController,
    required this.onAdded,
    this.autoStart = false,
    this.onConnect,
  });

  final SubscriptionController subController;
  final Future<void> Function() onAdded;

  /// Quick start (spec 015-WARP empty-screen-quick-start): the wizard opens on
  /// `Auto` always; true — the flow starts at once (the empty-screen buttons),
  /// false — waits for `Get WARP` (the menu item).
  final bool autoStart;

  /// `Connect` on the `Auto` tab after `Ready`: starts the VPN by the
  /// caller's regular path. null — no `Connect` button.
  final Future<void> Function()? onConnect;

  @override
  State<WarpWizardScreen> createState() => _WarpWizardScreenState();
}

class _WarpWizardScreenState extends State<WarpWizardScreen>
    with SnackHelper, SingleTickerProviderStateMixin {
  // Quick start: tab 0 = Auto (default), 1 = Manual (the fields below).
  late final TabController _tabs = TabController(length: 2, vsync: this);
  late final WarpQuickStart _quick =
      WarpQuickStart(DefaultWarpQuickStartHost(widget.subController));
  bool _quickSaving = false;

  final _license = TextEditingController();
  final _endpoint =
      TextEditingController(text: WarpAccount.defaultEndpoint);

  // §136/§143 — masquerade-параметры (Advanced). Пустой SNI(=id) → рандом из пула.
  final _sni = TextEditingController(); // id (домен маскировки)
  List<String> _sniPool = const []; // подсказки для DropdownMenu (WG §136)
  List<String> _masqueSniPool = const []; // §130 — SNI-пул для MASQUE-комбобокса
  // §143 — ip (протокол маскировки): quic/dns/stun/sip; ib (браузер) при quic.
  String _masqIp = 'quic';
  String _masqIb = 'chrome';
  final _jc = TextEditingController(text: '4');
  final _jmin = TextEditingController(text: '40');
  final _jmax = TextEditingController(text: '70');
  // §304 — persistent keepalive (секунды) для WG/AWG-узла. Держит NAT-маппинг
  // и WG-сессию живыми при простое (иначе пинг деградирует в err). Пусто/0 =
  // выключено. Дефолт 25 (типовое значение WARP).
  final _keepalive = TextEditingController(text: '25');

  bool _forceNew = false;
  bool _busy = false;

  // §130 — транспорт WARP: 'wireguard' (дефолт) | 'masque'. MASQUE использует
  // ECDSA-регистрацию и Outbound type:masque (другой пул выходных нод).
  String _transport = 'wireguard';
  // §393/SPEC 074 — дефолт 'auto': h3-нога с бюджетом 3s, фолбэк h2 (TCP).
  // Работает там, где QUIC/UDP резан (и за TCP-хопами цепочек); нога-победитель
  // запоминается на процесс. Пулы портов h3/h2 идентичны (warp_endpoints.json),
  // поэтому один endpoint честен для обеих ног.
  String _masqueNetwork = 'auto'; // auto | h3 (QUIC) | h2 (HTTP/2)
  final _masqueSni = TextEditingController(); // опц. SNI override
  // §130 — тюнинг ресурсов: idle-suspend (минуты) и QUIC keepalive (секунды).
  // Пусто → дефолт ядра (5m / 30s). Плейсхолдеры показывают дефолт.
  final _masqueIdle = TextEditingController(); // минуты
  final _masqueKeepAlive = TextEditingController(); // секунды
  // §305 — ручной override endpoint MASQUE (IP + порт). Пусто → endpoint из
  // регистрации. Данные (блоки/порты) читаются из warp_endpoints.json через
  // _picker. Порт — combo из masque_ports_h3/h2 по транспорту + свободный ввод.
  final _masqueIp = TextEditingController();
  final _masquePort = TextEditingController();
  final _ipv6 = Ipv6Watch();

  bool get _isMasque => _transport == 'masque';

  // §126/§136 — AmneziaWG обфускация (default off — обычный WARP).
  bool _obfuscate = false;

  WarpEndpointPicker? _picker; // §136 — для рандома endpoint/SNI
  // §136 — endpoint в поле = наше авто-значение (стартовый дефолт или
  // рандом), а не выбор юзера. §386 (01.11) — стартовый дефолт тоже авто:
  // выбранный из списка `engage…:2408` после рандома уже выбор юзера.
  bool _endpointAutoFilled = true;
  // §386 — последнее авто-значение. Комбобокс не даёт onChanged, поэтому
  // ручную правку/выбор из списка ловит listener на контроллере: текст ушёл от
  // последнего авто-значения → это уже не наше, флаг снимается.
  String _lastAutoEndpoint = WarpAccount.defaultEndpoint;
  // §386 — пресеты для combobox'ов (endpoint WG / IP MASQUE), из asset.
  List<String> _endpointsPreset = const [];
  // §305 — v6-endpoint подставляем только если в системе включён IPv6.
  bool _ipv6Enabled = false;
  // §305 — сервер из последней MASQUE-регистрации (placeholder пустого IP-поля,
  // показывает КУДА пойдёт подключение, если IP не вписан). Дефолт ядра, если
  // регистрации ещё не было.
  String _masqueRegServer = MasqueAccount.defaultServer;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (mounted) setState(() {});
    });
    _quick.addListener(_onQuick);
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_startQuick());
      });
    }
    // §386 — см. _lastAutoEndpoint. Заменяет прежний onChanged у TextField.
    _endpoint.addListener(() {
      if (_endpointAutoFilled && _endpoint.text != _lastAutoEndpoint) {
        setState(() => _endpointAutoFilled = false);
      }
    });
    _masqueIp.addListener(() => setState(() {})); // подсказки под адресом
    // §305 — IPv6 у сети устройства (гейтит v6-рандом endpoint): галка
    // Enable IPv6 говорит только об адресе туннеля.
    DeviceIpv6.available().then((v) {
      if (mounted) setState(() => _ipv6Enabled = v);
    });
    // §305 — сервер из закешированной MASQUE-реги → placeholder пустого IP-поля.
    SettingsStorage.getMasqueAccount().then((acc) {
      if (mounted && acc != null) {
        setState(() => _masqueRegServer = acc.server);
      }
    });
    // §136 — подтягиваем picker (SNI-пул для dropdown + рандом endpoint/SNI).
    WarpEndpointPicker.load().then((p) {
      if (!mounted) return;
      setState(() {
        _picker = p;
        _sniPool = p.sniPool;
        _masqueSniPool = p.masqueSniPool;
        _endpointsPreset = p.endpointsPreset; // §386
        // SNI при открытии — конкретный случайный домен (не «Random»); юзер
        // может выбрать другой/вписать свой или рерольнуть кубиком.
        if (_sni.text.trim().isEmpty) _sni.text = p.randomSni();
        // MASQUE SNI — имя, подобранное по стране; юзер может сменить,
        // очистить или бросить кубик.
        if (_masqueSni.text.trim().isEmpty) {
          _masqueSni.text = p.recommendedMasqueSni;
        }
        // §305 — дефолтный порт = первый из набора текущего транспорта.
        _syncDefaultMasquePort(p);
      });
      // Если юзер успел включить обфускацию до загрузки picker — заполняем.
      if (_obfuscate && _endpointReplaceable) _fillRandomEndpoint();
    });
  }

  Nat64Pool get _nat64 => _picker?.scan?.nat64 ?? const Nat64Pool();

  WarpServerLists _lists({required bool masque}) =>
      WarpServerLists(_picker?.scan,
          masque: masque, http: MasqueHttp.values.byName(_masqueNetwork));

  bool get _masqueGateway => _nat64.of(_masqueIp.text.trim()) != null;

  List<int> get _masquePorts => _masqueGateway
      ? _nat64.masquePorts
      : _picker?.masquePortsFor(_masqueNetwork) ?? const <int>[];

  /// Шлюзы NAT64 в конце списка адресов: в поле встаёт адрес, в списке — город.
  /// [value] — что писать в поле.
  List<DropdownMenuEntry<String>> _gatewayEntries(
          {required bool masque, required String Function(String host) value}) =>
      [
        for (final o in _lists(masque: masque).gateways)
          DropdownMenuEntry(
            value: value(o.host),
            label: value(o.host),
            labelWidget: Nat64GatewayLabel(o.gateway!),
          ),
      ];

  /// §136 — генерирует рандомный endpoint в поле (при включении обфускации).
  /// Помечает поле как авто-заполненное.
  void _fillRandomEndpoint() {
    final now = _endpoint.text.trim();
    final colon = now.lastIndexOf(':');
    final host = colon < 0
        ? now
        : now.substring(0, colon).replaceAll(RegExp(r'^\[|\]$'), '');
    // За шлюзом и в сети Zero Trust кубик меняет только порт.
    final ep = _lists(masque: false).keepsHost(host)
        ? switch (_lists(masque: false).random(
            (host: host, port: int.tryParse(now.substring(colon + 1)) ?? 0),
            Random.secure())) {
            final s? => hostPort(s.host, s.port),
            _ => null,
          }
        : _picker?.randomEndpoint(allowV6: _ipv6Enabled);
    if (ep != null) {
      setState(() {
        // §386 — сперва запоминаем авто-значение, потом пишем text: иначе
        // listener контроллера примет собственный рандом за ручную правку.
        _lastAutoEndpoint = ep;
        _endpoint.text = ep;
        _endpointAutoFilled = true;
      });
    }
  }

  /// §136 — кубик 🎲 у SNI: подставляет случайный домен из пула в поле.
  void _fillRandomSni() {
    final sni = _picker?.randomSni();
    if (sni != null && sni.isNotEmpty) {
      setState(() => _sni.text = sni);
    }
  }

  /// §305 — в пустое поле порта ставится первый порт набора; вписанный порт
  /// не меняется. Пустой набор → не трогаем.
  void _syncDefaultMasquePort([WarpEndpointPicker? picker]) {
    final ports = picker == null
        ? _masquePorts
        : picker.masquePortsFor(_masqueNetwork);
    if (ports.isEmpty || _masquePort.text.trim().isNotEmpty) return;
    _masquePort.text = '${ports.first}';
  }

  /// §305 — 🎲 у endpoint IP: случайный MASQUE-IP из блока + случайный порт из
  /// набора текущего транспорта.
  void _fillRandomMasqueIp() {
    if (_lists(masque: true).keepsHost(_masqueIp.text.trim())) {
      final s = _lists(masque: true).random((
        host: _masqueIp.text.trim(),
        port: int.tryParse(_masquePort.text) ?? 0,
      ), Random.secure());
      if (s != null) setState(() => _masquePort.text = '${s.port}');
      return;
    }
    // §305 — IP по текущему транспорту (h3 — только 4 живых хоста).
    final ip = _picker?.randomMasqueIp(network: _masqueNetwork);
    if (ip == null) return;
    final port = _picker?.randomMasquePortFor(_masqueNetwork);
    setState(() {
      _masqueIp.text = ip;
      if (port != null) _masquePort.text = '$port';
    });
  }

  /// §386 — пункт combobox-пресетов. Пометку "(recommended)" получает пункт,
  /// чьё значение равно ЯВНОМУ recommended-ключу asset'а (recommended_endpoint /
  /// recommended_host) — на любой позиции. Пустой [recommended] → без пометок.
  DropdownMenuEntry<String> _presetEntry(String value, String recommended) =>
      warpPresetEntry(value, recommended, getLocalText.s("(recommended)"));

  /// Адрес или блок с пометками под ним; выбор блока ставит случайный адрес
  /// из него.
  DropdownMenuEntry<String> _serverEntry(
          BuildContext context, WarpServerOption o) =>
      _noted(context, o.host, WarpServerLabel(o), warpServerNote(o));

  DropdownMenuEntry<String> _noted(
          BuildContext context, String value, Widget title, String? note) =>
      DropdownMenuEntry(
        value: value,
        label: value,
        labelWidget: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                title,
                if (note != null)
                  Text(note,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      );

  /// Список Endpoint у WireGuard: готовые адреса с портом, потом блоки.
  List<DropdownMenuEntry<String>> _endpointEntries(BuildContext context) => [
        for (final e in _endpointsPreset)
          _presetEntry(e, _picker?.recommendedEndpoint ?? ''),
        for (final o in _lists(masque: false).rows)
          if (o.block) _serverEntry(context, o),
      ];

  /// Предупреждение об IPv6 и строка о шлюзе под адресом [host].
  Widget _serverNotes(String host) {
    if (WarpServerLists.needsIpv6(host)) unawaited(_ipv6.start());
    return ValueListenableBuilder(
      valueListenable: _ipv6,
      builder: (_, ipv6, _) =>
          WarpServerNotes(host: host, nat64: _nat64, ipv6: ipv6),
    );
  }

  /// Какие серверы регистрации спрашивают и в каком порядке.
  Widget _registrationNote(BuildContext context) =>
      switch (_picker?.apiHosts ?? const <String>[]) {
        [final a, final b, ...] => Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              getLocalText.s(
                  "First %s, it is often easier to reach. Then %s, it works in most countries.",
                  Uri.parse(a).host,
                  Uri.parse(b).host),
              key: const ValueKey('warp-registration-hosts'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
        _ => const SizedBox.shrink(),
      };

  /// Список со своим вводом без лишних полей: IPv4 из 15 знаков и порт из
  /// пяти видны целиком на экране 360 dp.
  Widget _tightCombo({
    required TextEditingController controller,
    required double width,
    required String label,
    required String hint,
    required List<DropdownMenuEntry<String>> entries,
    required ValueChanged<String?> onSelected,
    bool digits = false,
  }) =>
      IconButtonTheme(
        data: IconButtonThemeData(
          style: IconButton.styleFrom(
            minimumSize: const Size(28, 48),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        // Ширину задаёт SizedBox: список шире узкого поля, пометки в строку.
        child: SizedBox(
          width: width,
          child: DropdownMenu<String>(
            controller: controller,
            enabled: !_busy,
            expandedInsets: EdgeInsets.zero,
            requestFocusOnTap: true,
            // Вписанное не подменяется похожим из списка.
            enableSearch: false,
            menuHeight: 280,
            keyboardType: digits ? TextInputType.number : TextInputType.url,
            inputFormatters: [
              if (digits) FilteringTextInputFormatter.digitsOnly,
            ],
            label: Text(label),
            inputDecorationTheme: const InputDecorationTheme(
              border: OutlineInputBorder(),
              isCollapsed: true,
              contentPadding: EdgeInsets.only(left: 8),
              suffixIconConstraints: BoxConstraints(minWidth: 28, minHeight: 48),
            ),
            hintText: hint,
            dropdownMenuEntries: entries,
            onSelected: onSelected,
          ),
        ),
      );

  /// true если в поле endpoint — пусто/наше авто-значение (не выбран и не
  /// вписан юзером → можно перезаписать). §386 (01.11) — сравнение с дефолтом
  /// снято: выбранный из списка `engage…:2408` — выбор, его не рандомим.
  bool get _endpointReplaceable =>
      _endpoint.text.trim().isEmpty || _endpointAutoFilled;

  /// §136 — снятие галки обфускации → все обфускация-поля в стандарт.
  /// Endpoint возвращаем к дефолту только если он был НАШИМ авто-рандомом
  /// (вписанный юзером свой IP:port не трогаем). QUIC-параметры (скрытые без
  /// галки) сбрасываем к дефолтам, чтобы повторное включение стартовало чисто.
  void _resetObfuscationFields() {
    setState(() {
      if (_endpointAutoFilled) {
        _lastAutoEndpoint = WarpAccount.defaultEndpoint;
        _endpoint.text = WarpAccount.defaultEndpoint;
      }
      _sni.text = _picker?.randomSni() ?? ''; // свежий случайный домен
      _masqIp = 'quic'; // §143
      _masqIb = 'chrome';
      _jc.text = '4';
      _jmin.text = '40';
      _jmax.text = '70';
    });
  }

  @override
  void dispose() {
    _license.dispose();
    _endpoint.dispose();
    _sni.dispose();
    _masqueSni.dispose();
    _masqueIdle.dispose();
    _masqueKeepAlive.dispose();
    _masqueIp.dispose();
    _masquePort.dispose();
    _ipv6.dispose();
    _jc.dispose();
    _jmin.dispose();
    _jmax.dispose();
    _keepalive.dispose();
    _tabs.dispose();
    _quick.removeListener(_onQuick);
    // A running flow keeps notifying; leave the notifier to the GC then.
    if (!_quick.isRunning) _quick.dispose();
    super.dispose();
  }

  // ───────────────────────────── quick start (Auto tab) ─────────────────────

  bool get _quickRunning => _quick.isRunning;

  void _onQuick() {
    if (mounted) setState(() {});
  }

  Future<void> _startQuick() => _afterQuick(_awake(_quick.run));

  Future<void> _retryQuick(QuickTransport? t) => _afterQuick(
      _awake(t == null ? _quick.run : () => _quick.retry(t)));

  /// The screen stays on while the candidates are tested: with the screen off
  /// the phone puts the app to sleep and the test stalls (owner 2026-12-10).
  /// Released as soon as the run ends, also when the wizard was closed.
  Future<QuickStartState> _awake(Future<QuickStartState> Function() run) async {
    if (_quickRunning) return run();
    await UrlLauncher.setKeepScreenOn(true);
    try {
      return await run();
    } finally {
      await UrlLauncher.setKeepScreenOn(false);
    }
  }

  /// After a run that added nodes: rebuild and save the config (the same
  /// [WarpWizardScreen.onAdded] as the manual path), `Connect` waits for it.
  Future<void> _afterQuick(Future<QuickStartState> f) async {
    final s = await f;
    if (s.steps[QuickStepId.addServers]!.state != QuickStepState.done) return;
    if (mounted) setState(() => _quickSaving = true);
    try {
      await widget.onAdded();
    } finally {
      if (mounted) setState(() => _quickSaving = false);
    }
  }

  Future<void> _connectQuick() async {
    final connect = widget.onConnect;
    Navigator.of(context).pop();
    if (connect != null) await connect();
  }

  Widget _buildAuto(BuildContext context) => WarpAutoTab(
        quick: _quick,
        onStart: () => unawaited(_startQuick()),
        onRetry: (t) => unawaited(_retryQuick(t)),
        onOk: () => Navigator.of(context).pop(),
        onConnect: widget.onConnect == null ? null : () => unawaited(_connectQuick()),
        saving: _quickSaving,
      );

  // ───────────────────────── §284 — WARP GENERATOR ─────────────────────────

  /// Генерирует случайные WARP-узлы (WG/AWG/h3/h2) в папку «WARP GENERATOR»
  /// и открывает её. Пробы не гоняет — пользователь тестирует штатной кнопкой
  /// Test в папке. Повторный запуск пересоздаёт папку.
  Future<void> _runGenerate() async {
    if (_picker?.scan == null || _busy) return;

    // §305 — параметры эксперимента (число нод + JSON-пул) на отдельном экране.
    final exp = await Navigator.of(context).push<({int count, ScanPool pool})>(
      MaterialPageRoute(builder: (_) => const WarpExperimentScreen()),
    );
    if (exp == null || !mounted) return;

    setState(() => _busy = true);
    int? folderIdx;
    try {
      folderIdx = await widget.subController.generateWarp(
          seedCount: exp.count, poolOverride: exp.pool);
    } catch (e) {
      if (mounted) {
        showSnack(getLocalText.s("Generation failed — no WARP account."));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;

    if (folderIdx == null) {
      showSnack(widget.subController.lastScanNote ??
          getLocalText.s("Generation failed — no WARP account."));
      return;
    }
    // Замечание при частичном результате (напр. MASQUE выпал — только WG в папке).
    final note = widget.subController.lastScanNote;
    if (note != null) showSnack(note);
    // §305 — открываем папку «WARP GENERATOR» ЗАМЕНОЙ визарда в стеке
    // (pushReplacement): после генерации визард не нужен, «назад» из папки
    // должен вести на Servers, а не обратно в визард.
    final entry = widget.subController.entries[folderIdx];
    await Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => FolderDetailScreen(
        entry: entry,
        controller: widget.subController,
      ),
    ));
  }

  /// Собирает [QuicParams] из Advanced-полей (с дефолтами при пустых/битых).
  /// SNI-поле обычно содержит конкретный домен; пустое → register подставит
  /// рандом из пула (fallback в контроллере).
  QuicParams _buildQuicParams() {
    return QuicParams(
      sni: _sni.text.trim(),
      ip: _masqIp,
      ib: _masqIb,
      jc: int.tryParse(_jc.text.trim()) ?? 4,
      jmin: int.tryParse(_jmin.text.trim()) ?? 40,
      jmax: int.tryParse(_jmax.text.trim()) ?? 70,
    );
  }

  Future<void> _register() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (_isMasque) {
        await _registerMasque();
        return;
      }
      // §386 (01.11) — null = юзер endpoint не выбирал (пусто или нетронутый
      // стартовый дефолт): addWarp сам решит (рандом при обфускации / ответ
      // Cloudflare). Выбранное значение, включая `engage…:2408`, едет как есть.
      final text = _endpoint.text.trim();
      final String? endpoint = text.isEmpty ||
              (_endpointAutoFilled && text == WarpAccount.defaultEndpoint)
          ? null
          : text;
      // §606 — форма host:port проверяется до запроса (обещание 025F).
      if (endpoint != null && !WarpAccount.isValidEndpoint(endpoint)) {
        showSnack(getLocalText.s("Endpoint must be host:port"));
        return;
      }
      final license = _license.text.trim();

      final account = await widget.subController.addWarp(
        licenseKey: license.isEmpty ? null : license,
        endpoint: endpoint,
        forceNew: _forceNew,
        obfuscate: _obfuscate,
        quicParams: _buildQuicParams(),
        // §304 — пусто/битое → null (keepalive не пишется); 0 явно выключает.
        persistentKeepalive: int.tryParse(_keepalive.text.trim()),
      );

      if (!mounted) return;
      final err = widget.subController.lastError;
      if (account == null || err != null) {
        showSnack(err != null
            ? err.render()
            : getLocalText.s("WARP registration failed"));
        return;
      }
      await widget.onAdded();
      if (!mounted) return;
      showSnack(account.warpPlus
          ? getLocalText.s("Added WARP+ node")
          : _license.text.trim().isEmpty
              ? getLocalText.s("Added WARP node")
              : getLocalText.s(
                  "Added WARP node without WARP+: Cloudflare did not accept the license key"));
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// §130 — регистрация MASQUE-транспорта (ECDSA + enroll).
  Future<void> _registerMasque() async {
    final sni = _masqueSni.text.trim();
    final ip = _masqueIp.text.trim().replaceAll(RegExp(r'^\[|\]$'), '');
    final port = _masquePort.text.trim();
    if (ip.isNotEmpty && !isValidWarpHost(ip)) {
      showSnack(getLocalText.s("Not a valid address."));
      return;
    }
    if (port.isNotEmpty && !isValidPort(int.tryParse(port))) {
      showSnack(getLocalText.s("Enter a port from 1 to 65535."));
      return;
    }
    final account = await widget.subController.addMasque(
      vhttp: _masqueNetwork,
      // Пустое поле — «не задано», а не «как в прошлый раз».
      sni: sni,
      idleTimeout: _durationOrNull(_masqueIdle.text, 'm') ?? '',
      keepAlive: _durationOrNull(_masqueKeepAlive.text, 's') ?? '',
      // §305 — ручной override endpoint. Пусто → сервер из регистрации.
      server: ip.isEmpty ? null : ip,
      port: int.tryParse(port),
      forceNew: _forceNew,
    );
    if (!mounted) return;
    final err = widget.subController.lastError;
    if (account == null || err != null) {
      showSnack(err != null
          ? err.render()
          : getLocalText.s("MASQUE registration failed"));
      return;
    }
    await widget.onAdded();
    if (!mounted) return;
    showSnack(getLocalText.s("Added MASQUE node"));
    Navigator.of(context).pop();
  }

  /// §130 — число из поля + единица → Go-duration (`"5m"`, `"30s"`). Пусто/ноль
  /// → null (ядро возьмёт свой дефолт). Только положительные целые.
  String? _durationOrNull(String raw, String unit) {
    final n = int.tryParse(raw.trim());
    if (n == null || n <= 0) return null;
    return '$n$unit';
  }

  // §219 — _showSnack вынесен в SnackHelper.showSnack (widgets/ui_helpers.dart).

  @override
  Widget build(BuildContext context) {
    final locked = _busy || _quickRunning || _quickSaving;
    return PopScope(
      canPop: !_quickRunning && !_quickSaving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(getLocalText.s("Get WARP")),
          actions: [
            TextButton(
              onPressed: locked ? null : () => Navigator.of(context).pop(),
              child: Text(getLocalText.s("Cancel")),
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(kTextTabBarHeight),
            child: IgnorePointer(
              ignoring: locked,
              child: TabBar(
                controller: _tabs,
                tabs: [
                  Tab(text: getLocalText.s("Auto")),
                  Tab(text: getLocalText.s("Manual")),
                ],
              ),
            ),
          ),
        ),
        body: _tabs.index == 0 ? _buildAuto(context) : _buildManual(context),
      ),
    );
  }

  /// The `Manual` tab: the wizard's fields as before the quick start.
  Widget _buildManual(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lists = _lists(masque: true);
    final masqueIp = _masqueIp.text.trim();
    return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 32).withSafeBottom(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WarpHeader(
              description: getLocalText.s("Registers a free WireGuard tunnel on Cloudflare. The private key is generated on this device and never leaves it."),
            ),
            const SizedBox(height: 16),
            // §130 — выбор транспорта WARP. WireGuard (дефолт) или MASQUE
            // (CONNECT-IP over HTTP/3/2 — другой пул выходных нод, иностранные IP).
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                    value: 'wireguard',
                    // l10n-exempt: protocol name
                    label: Text('WireGuard'),
                    icon: Icon(Icons.vpn_key_outlined)),
                ButtonSegment(
                    value: 'masque',
                    // l10n-exempt: protocol name
                    label: Text('MASQUE'),
                    icon: Icon(Icons.hub_outlined)),
              ],
              selected: {_transport},
              onSelectionChanged: _busy
                  ? null
                  : (sel) => setState(() => _transport = sel.first),
            ),
            // §284 — GENERATE: 100 случайных WARP-узлов → папка «WARP GENERATOR».
            // Виден только если в asset есть scan-пул.
            if (_picker?.scan != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _runGenerate,
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.science_outlined),
                label: Text(getLocalText.s("Make experiment")),
              ),
            ],
            const SizedBox(height: 16),
            // §130 — MASQUE: транспорт h3/h2 + опц. SNI. Обфускация и WG-Advanced
            // не применяются (MASQUE сам маскируется под HTTPS/QUIC).
            if (_isMasque) ...[
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        getLocalText.s("MASQUE tunnels IP over HTTP/3 (QUIC) to Cloudflare — standard HTTPS transport, and the exit IP is often in another country."),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _label('Transport'),
                          const SizedBox(width: 16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _masqueNetwork,
                              isDense: true,
                              decoration: const InputDecoration(
                                isDense: true,
                                border: OutlineInputBorder(),
                                contentPadding: EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 8),
                              ),
                              items: const [
                                DropdownMenuItem(
                                    value: 'auto',
                                    // l10n-exempt: protocol name
                                    child: Text('Auto (h3 → h2)')),
                                DropdownMenuItem(
                                    value: 'h3',
                                    // l10n-exempt: protocol name
                                    child: Text('HTTP/3 (QUIC)')),
                                DropdownMenuItem(
                                    value: 'h2',
                                    // l10n-exempt: protocol name
                                    child: Text('HTTP/2 (TCP)')),
                              ],
                              onChanged: _busy
                                  ? null
                                  : (v) => setState(() {
                                        _masqueNetwork = v ?? 'auto';
                                        _syncDefaultMasquePort();
                                      }),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _masqueNetwork == 'h2'
                            ? getLocalText.s("HTTP/2 over TCP — use where QUIC/UDP is blocked.")
                            : _masqueNetwork == 'auto'
                                ? getLocalText.s("Tries HTTP/3 first, falls back to HTTP/2 where QUIC/UDP is blocked — best for hop chains.")
                                : getLocalText.s("HTTP/3 over QUIC — the default, fastest path."),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                      // §305 — ручной endpoint IP:port. Пусто → сервер из
                      // регистрации. Порты РАЗДЕЛЬНЫ по транспорту (h3/h2 живут
                      // на разных) — combo подтягивает нужный набор из asset.
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          // §386 — combobox: device-verified h3-хосты + свободный
                          // ввод; кубик рядом (рандом IP из блока + порт).
                          // Порт узкий, стрелка у адреса без лишних полей:
                          // IPv4 из 15 знаков виден целиком на экране 360 dp.
                          Expanded(
                            child: LayoutBuilder(
                              builder: (ctx, c) => _tightCombo(
                                controller: _masqueIp,
                                width: c.maxWidth,
                                label: getLocalText.s("Endpoint IP"),
                                hint: _masqueRegServer,
                                entries: [
                                  for (final o in lists.rows)
                                    _serverEntry(context, o),
                                  ..._gatewayEntries(
                                      masque: true, value: (h) => h),
                                ],
                                onSelected: (v) => setState(() {
                                  if (v != null && lists.isBlock(v)) {
                                    _masqueIp.text =
                                        lists.randomIn(v, Random.secure()) ??
                                            '';
                                  }
                                  _syncDefaultMasquePort();
                                }),
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.casino_outlined),
                            style: IconButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(30, 48),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            tooltip: getLocalText.s("Pick another random IP:port"),
                            onPressed: _busy ? null : _fillRandomMasqueIp,
                          ),
                          _tightCombo(
                            controller: _masquePort,
                            width: 92,
                            label: getLocalText.s("Port"),
                            hint: '443',
                            digits: true,
                            entries: [
                              for (final p in lists.portsFor(masqueIp))
                                _noted(context, '$p', Text('$p'),
                                    warpPortNote(lists, masqueIp, p)),
                            ],
                            onSelected: (_) => setState(() {}),
                          ),
                        ],
                      ),
                      _serverNotes(masqueIp),
                      if (masqueIp.isNotEmpty)
                        WarpServerFixHint(
                          server: (
                            host: masqueIp,
                            port: int.tryParse(_masquePort.text.trim()) ?? 0,
                          ),
                          lists: lists,
                          onServer: (v) => setState(() {
                            _masqueIp.text = v.host;
                            if (v.port > 0) _masquePort.text = '${v.port}';
                          }),
                        ),
                      const SizedBox(height: 6),
                      Text(
                        getLocalText.s("Leave IP empty to use the server from registration. If it does not connect, try another address."),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                      const SizedBox(height: 12),
                      _label('SNI'),
                      // combo-box: пункты из sni_pool + свободный ввод. Пустое
                      // поле — то же рекомендованное имя: `addMasque` пишет его
                      // в узел сам. Имена Cloudflare в пуле последние.
                      MasqueSniField(
                        controller: _masqueSni,
                        enabled: !_busy,
                        pool: _masqueSniPool,
                        recommended: _picker?.recommendedMasqueSni ?? '',
                        hint: getLocalText.s("Leave empty for the default SNI"),
                        random: () => _picker?.randomMasqueSni() ?? '',
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _masqueIdle,
                              enabled: !_busy,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly
                              ],
                              decoration: _input('5').copyWith(
                                labelText: getLocalText.s("Idle timeout (min)"),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _masqueKeepAlive,
                              // keep-alive осмыслен для h3-ноги (QUIC) — есть
                              // и у 'h3', и у 'auto'.
                              enabled: !_busy && _masqueNetwork != 'h2',
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly
                              ],
                              decoration: _input('30').copyWith(
                                labelText: getLocalText.s("Keep-alive (sec)"),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        getLocalText.s("Idle timeout suspends the tunnel after inactivity to save battery; empty = never suspended (the core's default). Keep-alive pings the QUIC link (default 30 sec, HTTP/3 only). Leave empty for defaults."),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _forceNew,
                        onChanged: _busy
                            ? null
                            : (v) => setState(() => _forceNew = v ?? false),
                        title: Text(getLocalText.s("Re-register (force new account)")),
                        subtitle: Text(getLocalText.s("Ignore the cached account and register a fresh one.")),
                      ),
                      _registrationNote(context),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            // §126 — значимая опция (не прячем в Advanced): обфускация под DPI.
            if (!_isMasque)
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  CheckboxListTile(
                    value: _obfuscate,
                    onChanged: _busy
                        ? null
                        : (v) {
                            final on = v ?? false;
                            setState(() => _obfuscate = on);
                            if (on) {
                              // Включение → сразу рандомный endpoint в поле
                              // (если там дефолт/пусто/прошлый авто-рандом, но
                              // НЕ вписанный юзером вручную).
                              if (_endpointReplaceable) _fillRandomEndpoint();
                            } else {
                              // Выключение → всё в стандарт (без галки обфускация
                              // не применяется, поля не должны вводить в
                              // заблуждение).
                              _resetObfuscationFields();
                            }
                          },
                    title: Text(getLocalText.s("Add Amnezia obfuscation")),
                    subtitle: Text(getLocalText.s("Adds padding traffic so the WireGuard handshake carries no fixed size signature. Enable if the plain tunnel does not connect.")),
                  ),
                  // §143 — masquerade под выбранный протокол (id/ip/ib, ядро
                  // 009 генерит i1). Протокол/домен/браузер — в Advanced.
                  if (_obfuscate)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        getLocalText.s("Junk traffic masquerades as a real protocol. Pick protocol/domain in Advanced."),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    ),
                ],
              ),
            ),
            // §130 — WG-Advanced (license/endpoint/masquerade) только для
            // WireGuard-транспорта; MASQUE имеет свой блок выше.
            if (!_isMasque) ...[
            const SizedBox(height: 16),
            ExpansionPanelList.radio(
              elevation: 0,
              expandedHeaderPadding: EdgeInsets.zero,
              children: [
                ExpansionPanelRadio(
                  value: 'advanced',
                  canTapOnHeader: true,
                  headerBuilder: (_, _) =>
                      ListTile(title: Text(getLocalText.s("Advanced"))),
                  body: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _label('WARP+ license key'),
                        TextField(
                          controller: _license,
                          enabled: !_busy,
                          decoration: _input('Leave empty for free WARP'),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          getLocalText.s("WARP+ adds Argo Smart Routing (lower latency). Privacy is the same as free. Leave empty for free WARP."),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                        ),
                        const SizedBox(height: 12),
                        _label('Endpoint'),
                        // §386 — combobox: пункты из endpoints_preset (первый —
                        // рекомендуемый) + свободный ввод. Ручную правку/выбор
                        // ловит listener на _endpoint (initState).
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: LayoutBuilder(
                                builder: (ctx, c) => DropdownMenu<String>(
                                  controller: _endpoint,
                                  enabled: !_busy,
                                  width: c.maxWidth,
                                  requestFocusOnTap: true,
                                  // Вписанное не подменяется похожим.
                                  enableSearch: false,
                                  menuHeight: 280,
                                  hintText: WarpAccount.defaultEndpoint,
                                  onSelected: (v) {
                                    final l = _lists(masque: false);
                                    if (v == null || !l.isBlock(v)) return;
                                    final ip = l.randomIn(v, Random.secure());
                                    _endpoint.text = ip == null
                                        ? ''
                                        : hostPort(ip,
                                            l.portsFor(ip).firstOrNull ?? 2408);
                                  },
                                  dropdownMenuEntries: [
                                    ..._endpointEntries(context),
                                    ..._gatewayEntries(
                                        masque: false,
                                        value: (h) => hostPort(
                                            h, _nat64.wgPorts.firstOrNull ?? 2408)),
                                  ],
                                ),
                              ),
                            ),
                            // §136 — кубик: реролл рандомного endpoint (только
                            // его). Виден при обфускации.
                            if (_obfuscate)
                              IconButton(
                                icon: const Icon(Icons.casino_outlined),
                                tooltip: getLocalText.s("Pick another random IP:port"),
                                onPressed: _busy ? null : _fillRandomEndpoint,
                              ),
                          ],
                        ),
                        ListenableBuilder(
                          listenable: _endpoint,
                          builder: (context, _) {
                            final t = _endpoint.text.trim();
                            final end = t.indexOf(']');
                            return _serverNotes(
                                end > 1 ? t.substring(1, end) : '');
                          },
                        ),
                        const SizedBox(height: 6),
                        Text(
                          getLocalText.s("host:port of the Cloudflare peer. With obfuscation a random working IP:port is filled in — tap the dice to reroll, or type your own to pin a specific one."),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                        ),
                        // §304 — persistent keepalive. Держит туннель живым при
                        // простое (без него пинг WARP деградирует в err и коннект
                        // отваливается). Виден и для plain, и для AWG.
                        const SizedBox(height: 12),
                        _label('Persistent keepalive (s)'),
                        TextField(
                          controller: _keepalive,
                          enabled: !_busy,
                          keyboardType: TextInputType.number,
                          decoration: _input('25'),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          getLocalText.s("Keeps the tunnel alive while idle so it doesn't rot to timeouts (default 25). 0 = off."),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                        ),
                        // §143 — masquerade id/ip/ib (ядро 009 генерит i1).
                        if (_obfuscate) ...[
                          const SizedBox(height: 16),
                          // §623 — общий виджет с секцией Masquerade узла.
                          // Cloudflare-доменов в пуле НЕТ намеренно: SNI живёт
                          // внутри junk-приманки (не TLS), и на замере они
                          // резались — в отличие от MASQUE-пула, см. §136.
                          ListenableBuilder(
                            listenable: _sni,
                            builder: (context, _) => MasqueradeFields(
                              ip: _masqIp,
                              ib: _masqIb,
                              domain: _sni,
                              enabled: !_busy,
                              domainPool: _sniPool,
                              onRandomDomain: _fillRandomSni,
                              // Пустой домен у quic визард заполняет сам.
                              domainError: masqueradeDomainErrorText(
                                  masqueradeDomainError(_masqIp, _sni.text,
                                      emptyAllowed: true)),
                              onIpChanged: (v) => setState(
                                  () => _masqIp = v.isEmpty ? 'quic' : v),
                              onIbChanged: (v) => setState(
                                  () => _masqIb = v.isEmpty ? 'chrome' : v),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: _numField(_jc, 'Jc'),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _numField(_jmin, 'Jmin'),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _numField(_jmax, 'Jmax'),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 8),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _forceNew,
                          onChanged: _busy
                              ? null
                              : (v) => setState(() => _forceNew = v ?? false),
                          title: Text(getLocalText.s("Re-register (force new account)")),
                          subtitle: Text(getLocalText.s("Ignore the cached account and register a fresh one.")),
                        ),
                        _registrationNote(context),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            ],
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _busy ? null : _register,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.bolt),
              label: Text(_busy
                  ? getLocalText.s("Registering…")
                  : getLocalText.s("Register")),
            ),
          ],
        ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(text,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                )),
      );

  InputDecoration _input(String hint) => InputDecoration(
        hintText: hint,
        border: const OutlineInputBorder(),
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      );

  /// §136 — компактное числовое поле для Jc/Jmin/Jmax.
  Widget _numField(TextEditingController c, String label) => TextField(
        controller: c,
        enabled: !_busy,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        ),
      );
}
