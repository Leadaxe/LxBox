import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import '../services/builder/core_chain_capability.dart' show CoreVersionCache;
import '../services/builder/handshake_detour.dart';
import '../services/builder/tailscale_direct_detour.dart';
import '../services/node_link_address.dart';
import '../models/source_chain.dart';
import '../models/link_group.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../services/tag_resolver.dart';
import '../controllers/subscription_controller.dart';
import '../models/body_address.dart';
import '../models/codec/source_record.dart';
import '../models/core_reject_verdict.dart';
import '../services/error_format.dart';
import '../services/parser/body_decoder.dart' show SourceKind, decode;
import '../services/preset_nodes_view.dart';
import '../services/settings_storage.dart';
import '../services/template_loader.dart';
import '../widgets/handshake_detour_section.dart';
import '../widgets/ui_helpers.dart';
import '../models/direction.dart';
import '../models/home_state.dart';
import '../models/node_link.dart';
import '../models/node_spec.dart';
import '../models/node_warning.dart';
import '../models/server_list.dart';
import '../models/source_dialect.dart';
import '../models/template_vars.dart';
import '../models/tls_policy.dart';
import '../widgets/banner_palette.dart' show warningSeverityStyle;
import '../widgets/combo_field.dart' show ComboErrors;
import '../widgets/detour_path_line.dart';
import '../widgets/detour_target_picker.dart';
import '../widgets/emoji_picker_button.dart';
import '../widgets/lx_code_editor.dart';
import '../widgets/node_diagnostics_tab.dart';
import '../widgets/openconnect_form.dart';
import '../widgets/openvpn_form.dart';
import '../services/app_log.dart';
import '../services/parser/parse_all.dart' show parseAll;
import '../services/parser/unreadable_node.dart';
import '../services/subscription/input_helpers.dart' show isOpenVpnProfile;
import '../services/contract/form_source_sync.dart';
import '../services/debug/debug_registry.dart';
import '../services/detour_loops.dart';
import '../services/direction_facts.dart' show directSelectedNow, directionHasNoServers;
import '../widgets/tailscale_network_tab.dart';
import '../widgets/openconnect_status_tab.dart';
import '../services/tailscale_network.dart';
import '../services/l10n/locale_controller.dart';
import '../services/probe/probe_detour.dart';
import '../services/warp/device_ipv6.dart';
import '../services/warp/nat64_detour_hint.dart';
import '../services/warp/warp_server.dart';
import '../widgets/warp_http_field.dart';
import '../widgets/warp_server_fields.dart';
import '../services/warp/masque_http.dart';
import '../services/warp/masque_sni.dart';
import '../services/warp/warp_profile.dart';
import '../services/warp/warp_endpoint_picker.dart';
import '../widgets/masque_sni_field.dart';
import '../services/wireguard/masquerade_source.dart';
import '../services/wireguard/wg_ini_export.dart';
import '../widgets/masquerade_fields.dart';
import '../widgets/template_var_list.dart' show SettingsIsland;
import '../widgets/tls_policy_tiles.dart';
import '../widgets/auto_group_form.dart';
import 'lazy_persist_mixin.dart' show tellRecordGone;
import 'node_settings/auto_group_source.dart';
import 'node_settings/node_document.dart';
import 'node_settings/own_record.dart';
import 'settings_screen.dart' show SettingsScreen;
import 'subscription_detail_screen/widgets/node_notifications_view.dart';

import 'subscriptions_screen/entry_warnings.dart';
import 'target_delete_confirm.dart';
import '../widgets/focus_safe_tab_bar_view.dart';
import '../widgets/name_taken_dialog.dart';

/// Настройки одиночного сервера (UserServer) ИЛИ члена папки (§237).
/// Вкладки: **Settings** (Protocol/Server/Tag + эмодзи-пикер + Detour),
/// **Source** (§455 — `origin.raw` записи как есть, единственное место
/// правки; Save в AppBar сохраняет его), **JSON** (только чтение: то, что
/// уйдёт в ядро; кнопка Edit после предупреждения заменяет источник этим
/// JSON и уводит в Source), у WireGuard/AmneziaWG — **INI** (§686 п. 9: узел
/// в виде `.conf`, Edit INI заменяет им источник) и **Diagnostics** (§392). Ручная ⚙-detour-пометка
/// убрана — detour структурный (§091/G2a), ⚙ остаётся как обычный эмодзи.
///
/// §455 — узел, чей источник JSON (`origin.kind: json`), уходит в конфиг
/// дословно (`verbatim_body.dart`); гейты модели на нём не работают, ворота
/// — `CheckConfig` ядра при Save.
///
/// §237 — [memberIndex] != null → [entry] это ПАПКА, экран настраивает её
/// члена: нода из `members[memberIndex]`, save JSON → `updateMemberAt`,
/// detour → `setMemberDetour` (личный detour члена; политика папки
/// применяется к нему в builder'е).
class NodeSettingsScreen extends StatefulWidget {
  const NodeSettingsScreen({
    super.key,
    required this.entry,
    required this.index,
    required this.subController,
    this.memberIndex,
    this.initialTab = 0,
  });

  final SubscriptionEntry entry;
  final int index;
  final SubscriptionController subController;

  /// §237 — индекс члена папки; null = одиночный сервер (старое поведение).
  final int? memberIndex;

  /// §498/§501 — начальная вкладка (страховка открывает Diagnostics = 3).
  final int initialTab;

  /// Индекс вкладки Diagnostics: Settings, Source, JSON, Diagnostics. У узла
  /// Tailscale и OpenConnect перед Diagnostics стоит Network (§581, §764), у
  /// WireGuard/AmneziaWG — INI (§686 п. 9): экран сдвигает индекс сам.
  static const diagnosticsTabIndex = 3;

  @override
  State<NodeSettingsScreen> createState() => _NodeSettingsScreenState();
}

class _NodeSettingsScreenState extends State<NodeSettingsScreen>
    with SingleTickerProviderStateMixin {
  /// Своя запись: номер в списке меняется и мимо экрана.
  late final OwnRecord _record =
      OwnRecord(widget.subController, widget.entry, widget.memberIndex);

  /// Записанное, с которым экран показан: от него считаются правки человека.
  Object? _shownState;
  String _shownRaw = '';

  late TextEditingController _tagCtrl;
  late TextEditingController _jsonCtrl;

  /// §455 — источник записи (`origin.raw`), редактируется на вкладке Source.
  late TextEditingController _sourceCtrl;

  /// §722 — вид источника записи (`origin.kind`): хранимое поле записи, по
  /// тексту не угадывается.
  SourceDialect _dialect = SourceDialect.uri;

  /// §722 D — все узлы записи (владелец, звенья цепочек, прочие корни) в
  /// порядке сборки: `main, detours…`. Владелец — первый.
  List<RecordNode> _recordNodes = const [];

  /// §722 D — поля Tag узлов записи кроме владельца (у него [_tagCtrl]),
  /// выровнены с `_recordNodes.skip(1)`.
  List<TextEditingController> _nodeTagCtrls = const [];

  /// §722 D — тело владельца (то же правило, что у вкладки JSON при N = 1):
  /// база для INI и полей Tailscale, когда вкладка JSON показывает массив.
  String _ownerJson = '';
  late TabController _tabs;
  static const _kSourceTab = 1;
  String _originalTag = '';
  String _scheme = '';
  String _serverInfo = '';
  NodeLink _detour = NodeLink.none;

  /// Помощник WARP MASQUE (`handshake_detour`) и доступен ли он сейчас.
  NodeLink _handshake = NodeLink.none;
  bool _handshakeMissing = false;

  /// «Allow Tailscale SSH server» в VPN Settings → Mode; `true` до чтения.
  bool _allowTailscaleSsh = true;

  /// IPv6 в сети телефона, без VPN: подсказка у Detour для шлюза NAT64.
  final _ipv6 = Ipv6Watch();
  // Узел = AmneziaWG (WireguardSpec с непустыми AWG-obfuscation полями). У WG и
  // AWG одинаковый protocol == 'wireguard'; различие — поле `awg`. Используется
  // только для подписи схемы «AmneziaWG (wireguard)».
  bool _isAwg = false;

  // §248 — Направления: секция Directions в пикере + рендер сохранённого Направления
  // detour как «⚙ <label>».
  List<Direction> _directions = const [];

  /// Фича 033 — группы из ссылок и цепочки: секция Auto groups пикера
  /// detour, проверка кольца и ⚠ у сохранённого detour на группу.
  List<LinkGroup> _linkGroups = const [];
  List<SourceChain> _chains = const [];

  /// §392 — разобранный узел для вкладки Diagnostics (probe-ветка собирает
  /// из него временный конфиг).
  NodeSpec? _node;

  /// §654 B2 — последнее тело формы OpenConnect, разобранное из Source: пока
  /// текст не объект, форма показывает его неактивной.
  Map<String, dynamic>? _ocLastBody;

  /// То же у формы OpenVPN.
  Map<String, dynamic>? _ovpnLastBody;

  /// Форма OpenVPN: строка Backup servers не читается — Save говорит этот
  /// текст и не пишет (в тексте Source набранной строки нет).
  String? _ovpnRowsError;

  /// Разбор + хранимый вердикт (`core_rejected` и др.) для секции
  /// Notifications во вкладке Diagnostics.
  List<NodeWarning> _notifications = const [];

  /// §578/§643/§656 — переключатель `Skip Tailscale presets` виден: узел
  /// `tailscale`, в шаблоне есть пресет с обходом узлов, чей `#filter`
  /// принимает этот узел (см. [skipTailscalePresetsToggleVisible]).
  bool _skipPresetsVisible = false;

  /// §656 — блок `Incoming connections from this tunnel` виден (см.
  /// [tunnelIngressTogglesVisible]).
  bool _tunnelIngressVisible = false;
  bool _ownRoutesVisible = false;
  // WireGuard с 0.0.0.0/0 или ::/0 в allowed_ips: нотис под `own_routes`.
  bool _announcesDefaultRoute = false;

  /// §581 — узел Tailscale: есть вкладка Network.
  bool _isTailscale = false;

  /// §764 — узел OpenConnect: есть вкладка Network (состояние шлюза).
  bool _isOpenConnect = false;

  /// §686 п. 9 — узел WireGuard/AmneziaWG: есть вкладка INI.
  bool _isWireguard = false;

  /// §686 п. 9 — `.conf` вкладки INI: обратный ход таблицы `conf` реестра
  /// по телу вкладки JSON; `lost` — ключи тела, которых в `.conf` нет.
  IniEmitResult? _ini;

  /// §623 — пул доменов маскировки (тот же, что у визарда WARP) для поля
  /// домена секции Masquerade узла WireGuard/AmneziaWG.
  WarpEndpointPicker? _picker;

  @override
  void initState() {
    super.initState();
    _tagCtrl = TextEditingController();
    _jsonCtrl = TextEditingController();
    _sourceCtrl = TextEditingController();
    // §581 — у узла Tailscale вкладка Network перед Diagnostics.
    final first = _member?.node ??
        (_record.entry.list.nodes.isEmpty ? null : _record.entry.list.nodes.first);
    _isTailscale = first is TailscaleSpec;
    // §686 п. 9 — у WireGuard/AmneziaWG вкладка INI после JSON.
    _isWireguard = first is WireguardSpec;
    // §764 — у OpenConnect вкладка Network перед Diagnostics.
    _isOpenConnect = first?.protocol == kOpenConnectScheme;
    final count = 4 +
        (_isTailscale ? 1 : 0) +
        (_isWireguard ? 1 : 0) +
        (_isOpenConnect ? 1 : 0);
    var initial = widget.initialTab.clamp(0, 3);
    if (initial == NodeSettingsScreen.diagnosticsTabIndex) {
      initial = count - 1;
    }
    _tabs = TabController(length: count, vsync: this, initialIndex: initial);
    widget.subController.addListener(_onSourcesChanged);
    unawaited(_load());
  }

  /// Экран закрывается: записи больше нет.
  bool _leaving = false;

  /// Список сменился, возможно мимо экрана (AI-чат, Debug API): экран
  /// перечитывает запись, поле с правкой человека остаётся как есть.
  void _onSourcesChanged() {
    // notifyListeners может прийти во время build.
    scheduleMicrotask(() {
      if (!mounted || _leaving) return;
      final now = _record.state;
      if (now == null || _record.index < 0) return _leaveDeleted();
      if (identical(now, _shownState)) return;
      if (_saving || !_ready) return setState(() {});
      _reloadKeepingEdits();
    });
  }

  void _reloadKeepingEdits() {
    final tag = _tagCtrl.text != _originalTag ? _tagCtrl.value : null;
    final source = _sourceCtrl.text != _shownRaw ? _sourceCtrl.value : null;
    final nodeTags = {
      for (var i = 0; i < _nodeTagCtrls.length; i++)
        if (_nodeTagCtrls[i].text != _recordNodes[i + 1].node.tag)
          _recordNodes[i + 1].node.tag: _nodeTagCtrls[i].value,
    };
    // Поля меняются до первого ожидания внутри.
    unawaited(_load());
    if (tag != null) _tagCtrl.value = tag;
    if (source != null) _sourceCtrl.value = source;
    for (final c in _nodeTagCtrls) {
      if (nodeTags[c.text] case final v?) c.value = v;
    }
  }

  /// Как у экрана удалённой папки; несохранённая правка пропала — сказать.
  void _leaveDeleted() {
    _leaving = true;
    if (_dirty) tellRecordGone(context, _originalTag);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null || !route.isActive) return;
      if (route.isCurrent) {
        Navigator.pop(context);
      } else {
        Navigator.of(context).removeRoute(route);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    widget.subController.removeListener(_onSourcesChanged);
    _tagCtrl.dispose();
    _jsonCtrl.dispose();
    _sourceCtrl.dispose();
    for (final c in _nodeTagCtrls) {
      c.dispose();
    }
    _ipv6.dispose();
    _tabs.dispose();
    super.dispose();
  }

  /// §455 — текст источника записи: raw члена папки или `rawBody` одиночного.
  String get _containerRaw {
    final member = _member;
    // §686 — у auto-узла текста нет: источник — его запись `kind: auto`.
    if (member != null) {
      final group = _autoGroup;
      if (group != null) {
        return autoGroupSourceText(member, group, _folderId);
      }
      return member.raw;
    }
    final list = _record.entry.list;
    return list is UserServer ? list.rawBody : '';
  }

  /// §722 — хранимый вид источника записи (член папки или одиночный).
  SourceDialect get _containerDialect {
    final member = _member;
    if (member != null) return member.dialect;
    final list = _record.entry.list;
    return list is UserServer ? list.dialect : SourceDialect.uri;
  }

  /// §237 — член папки, если экран открыт для него.
  /// §730 — detour источника этого узла для диагностики без VPN: у члена
  /// папки — по индексу члена, у одиночного сервера — его узел (индекс 0).
  /// Сохранённое состояние источника, а не несохранённая правка экрана.
  ProbeDetourRoute _probeDetourRoute() => probeDetourPlanOf(
        _record.entry.list,
        [for (final e in widget.subController.entries) e.list],
      ).at(_record.memberIndex ?? 0);

  FolderMember? get _member {
    final mi = _record.memberIndex;
    if (mi == null) return null;
    final list = _record.entry.list;
    if (list is! FolderServers) return null;
    if (mi < 0 || mi >= list.members.length) return null;
    return list.members[mi];
  }

  /// §686 — группа auto-узла папки (член `kind: auto`); `null` — иной узел.
  /// Решает тип узла, а не экран, откуда открыли карточку.
  /// Подпись вкладки источника — имя протокола узла (решение владельца
  /// 26.11.2026: «Source → OpenConnect (название протокола)»). У узла
  /// автовыбора и неизвестного типа — «Source».
  String get _sourceTabLabel {
    if (_autoGroup != null) return getLocalText.s("Source");
    if (_isAwg) return 'AmneziaWG'; // l10n-exempt: protocol name
    final p = _node?.shownProtocol ?? '';
    // l10n-exempt: protocol names
    const names = {
      'vless': 'VLESS',
      'vmess': 'VMess',
      'trojan': 'Trojan',
      'shadowsocks': 'Shadowsocks',
      'hysteria': 'Hysteria',
      'hysteria2': 'Hysteria2',
      'tuic': 'TUIC',
      'naive': 'NaïveProxy',
      'anytls': 'AnyTLS',
      'ssh': 'SSH',
      'socks5': 'SOCKS5',
      'socks4': 'SOCKS4',
      'socks4a': 'SOCKS4a',
      'http': 'HTTP',
      'https': 'HTTPS',
      'wireguard': 'WireGuard',
      'masque': 'MASQUE',
      'masque-client': 'MASQUE',
      'tailscale': 'Tailscale',
      'openconnect': 'OpenConnect',
      'openvpn-client': 'OpenVPN',
      'trusttunnel': 'TrustTunnel',
      'impair': 'impair',
    };
    return names[p] ?? getLocalText.s("Source");
  }

  AutoSelectSpec? get _autoGroup {
    final n = _member?.node;
    return n is AutoSelectSpec ? n : null;
  }

  String get _folderId {
    final list = _record.entry.list;
    return list is FolderServers ? list.id : '';
  }

  /// §686 — последняя группа, разобранная из Source: пока текст не объект,
  /// форма показывает её неактивной.
  AutoSelectSpec? _autoLastGroup;

  /// Экран прочитал запись: узел или причину, почему его нет.
  bool _ready = false;

  /// Узла у записи нет: вместо вкладок — причина, исходный текст и удаление.
  bool _unreadable = false;

  Future<void> _load() async {
    var ok = false;
    try {
      ok = await _loadNode();
    } catch (e) {
      AppLog.I.warning('Node Settings: the record is not shown: $e');
    }
    if (!mounted) return;
    setState(() {
      _ready = true;
      _unreadable = !ok;
      if (!ok) _showUnreadable();
    });
  }

  void _showUnreadable() {
    final member = _member;
    final list = _record.entry.list;
    _node = null;
    _recordNodes = const [];
    _shownState = _record.state;
    _sourceCtrl.text = _shownRaw = _containerRaw;
    _dialect = _containerDialect;
    _originalTag = unreadableName(
        member?.nameHint ?? (list is UserServer ? list.nameHint : ''),
        _containerRaw);
    _tagCtrl.text = _originalTag;
    _notifications = unreadableTextReasons(_containerRaw);
  }

  /// `false` — узла у записи нет.
  Future<bool> _loadNode() async {
    // v2: одиночный — узел уже распарсен в entry.list.nodes.first;
    // §237 член папки — из members[memberIndex].
    final NodeSpec node;
    final member = _member;
    if (member != null) {
      final n = member.node;
      if (n == null) return false;
      node = n;
    } else {
      final nodes = _record.entry.list.nodes;
      if (nodes.isEmpty) return false;
      node = nodes.first;
    }

    _node = node; // §392 — источник probe-ветки диагностики
    final emittedTag =
        TagResolver.displayTag(_record.entry.list.tagPrefix, node.tag);
    // Задача 791 ч. 4 — пометки своей записи (член папки / одиночный
    // сервер), не первого владельца тега: при одном теге у корня и у члена
    // папки иначе экран показал бы пометки чужой записи.
    final list = _record.entry.list;
    final List<StoredWarning>? stored = member != null
        ? member.warnings
        : list is UserServer
            ? list.warnings
            : null;
    _notifications = stored == null
        ? warningsForConfigTag(
            emittedTag,
            widget.subController.entries,
            emittedTagMap: widget.subController.lastEmittedTagMap,
            buildWarningsByTag: widget.subController.lastBuildWarningsByTag,
          )
        : recordNodeWarnings(
            node,
            stored,
            build: buildWarningsOfRecordNode(
              node,
              list.tagPrefix,
              emittedTagMap: widget.subController.lastEmittedTagMap,
              buildWarningsByTag: widget.subController.lastBuildWarningsByTag,
            ),
          );

    // §130 — AWG-детект: WireguardSpec с непустыми obfuscation-полями.
    _isAwg = node is WireguardSpec && node.awg != null;

    _originalTag = node.tag;
    // §130 — protocol у WG и AWG одинаков ('wireguard'); для AWG уточняем
    // подпись «AmneziaWG (wireguard)», чтобы юзер видел, что это AWG-разновидность.
    _scheme = _isAwg
        ? 'AmneziaWG (wireguard)' // l10n-exempt: protocol name
        : node.shownProtocol;
    // §435 — у безадресного узла нет «server:port»: Tailscale входит в
    // tailnet сам (tsnet), группа §322 — правило выбора. «:0» не показываем.
    _serverInfo = node is TailscaleSpec
        ? getLocalText.s("No address (Tailscale)")
        : node.isAddressless
            ? getLocalText.s("No address")
            // Порт 0 — узел без отдельного порта (OpenConnect: адрес шлюза
            // целиком в `server`, с портом внутри URL) — «:0» не дописываем.
            : addressText(node.server, node.port);
    // §455 — источник как есть; предпросмотр JSON — то, что уйдёт в ядро:
    // у записи вида `singbox` это объект узла (дословно), иначе emit()
    // модели. §722 — гейт тот же, что у сборки (`verbatimBodyOf`): вид
    // записи, не нюх текста; у Xray вкладка показывает sing-box-тело модели.
    final raw = _containerRaw;
    _shownState = _record.state;
    _shownRaw = raw;
    if (_sourceCtrl.text != raw) _sourceCtrl.text = raw; // курсор на месте
    _dialect = _containerDialect;
    Object? bodyOf(NodeSpec n) {
      if (_dialect != SourceDialect.singbox ||
          !n.rawSource.trimLeft().startsWith('{')) {
        return n.emit(TemplateVars.empty).map;
      }
      final body = jsonDecode(n.rawSource);
      // §456 — имя узла главнее `tag` в тексте.
      if (body is Map && n.tag.isNotEmpty) body['tag'] = n.tag;
      return body;
    }

    final Object? preview = node is AutoSelectSpec && member != null
        ? autoGroupJsonPreview(node) // §686
        : bodyOf(node);
    // §722 D — узлы записи: владелец и звенья его цепочки (у одиночного —
    // и прочие корни источника). Поля Tag не-владельцев — свои.
    _recordNodes = recordNodesOf(
        member != null ? [node] : _record.entry.list.nodes);
    for (final c in _nodeTagCtrls) {
      c.dispose();
    }
    _nodeTagCtrls = [
      for (final r in _recordNodes.skip(1))
        TextEditingController(text: r.node.tag),
    ];
    const enc = JsonEncoder.withIndent('  ');
    _ownerJson = enc.convert(preview);
    // §722 D — вкладка JSON одна: при N > 1 — массив тел записи в порядке
    // сборки (`main, detours…`), при N = 1 — тело, как прежде.
    _jsonCtrl.text = _recordNodes.length > 1
        ? enc.convert([
            preview,
            for (final r in _recordNodes.skip(1)) bodyOf(r.node),
          ])
        : _ownerJson;
    // §686 п. 9 — `.conf` из того же тела, что показывает вкладка JSON: у
    // тела sing-box JSON ключи вне таблицы переноса уходят в «Not in INI».
    _ini = node is WireguardSpec && preview is Map
        ? wireguardIniOf(Map<String, dynamic>.from(preview))
        : null;
    _autoLastGroup = null;
    if (_tagCtrl.text != _originalTag) _tagCtrl.text = _originalTag;
    // Вкладки видны сразу; остальное ниже дочитывается из хранилища.
    _ready = true;

    // Detour: одиночный — `entry.detourPolicy.overrideDetour`; §237 член —
    // личный `member.detour` (применяются builder'ом в server_list_build).
    // Раньше писали в JSON node.detour, но parseSingboxEntry это поле не
    // восстанавливает — терялось при save.
    _detour = member != null ? member.detour : _record.entry.overrideDetour;
    _handshake = _storedHandshake();

    // §248 — Направления для подписи «⚙ <label>» сохранённого Направления detour
    // (_pickDetour перечитывает свежий список перед показом пикера).
    _directions = await SettingsStorage.getDirections();
    _linkGroups = await SettingsStorage.getLinkGroups();
    _chains = await SettingsStorage.getChains();
    _handshakeMissing = await _helperMissing();
    // Запись уже перечитана заново: дальше — признаки прежнего узла.
    if (!identical(_node, node)) return true;

    // §656 — блок входящих из туннеля: своя запись и тип endpoint'а.
    final nodeBody = node.emit(TemplateVars.empty).map;
    _tunnelIngressVisible = tunnelIngressTogglesVisible(
      list: _record.entry.list,
      isMember: member != null,
      nodeBody: nodeBody,
    );
    _ownRoutesVisible = kTunnelRoutesNodeTypes.contains(nodeBody['type']);
    _announcesDefaultRoute = wireguardAnnouncesDefaultRoute(nodeBody);

    // §578/§643/§656 — видимость `Skip Tailscale presets`: узел `tailscale`
    // и пресеты с обходом узлов из шаблона, чей `#filter` принимает узел.
    try {
      final template = await TemplateLoader.load();
      _skipPresetsVisible = skipTailscalePresetsToggleVisible(
        list: _record.entry.list,
        isMember: member != null,
        nodeTag: node.tag,
        nodeBody: nodeBody,
        presets: template.selectableRules,
      );
    } catch (_) {
      _skipPresetsVisible = false; // шаблон не загрузился — без переключателя
    }

    // §239 — кандидаты живут в общем пикере (showDetourTargetPicker):
    // «свободные» одиночки + члены СВОЕЙ папки (для member-режима) + члены
    // других включённых папок.

    // §623 — пул доменов маскировки; не загрузился — поле без подсказок.
    if (tailscaleSshServerOn(node)) {
      _allowTailscaleSsh = await tailscaleSshAllowed();
    }
    if (_picker == null &&
        (node is WireguardSpec || isWarpMasque(node))) {
      try {
        _picker = await WarpEndpointPicker.load();
      } catch (_) {
        _picker = null;
      }
    }
    if (isWarpNode(node) && WarpServerLists.needsIpv6(node.server)) {
      unawaited(_ipv6.start());
    }
    return true;
  }

  /// §239 — открыть единый пикер цели detour.
  Future<void> _pickDetour() async {
    final list = _record.entry.list;
    final member = _member;
    // §248 — свежий список Направлений (мог измениться, пока экран открыт).
    _directions = await SettingsStorage.getDirections();
    _linkGroups = await SettingsStorage.getLinkGroups();
    _chains = await SettingsStorage.getChains();
    if (!mounted) return;
    final target = await showDetourTargetPicker(
      context,
      controller: widget.subController,
      directions: _directions,
      currentFolder:
          (member != null && list is FolderServers) ? list : null,
      selfBareTag: member?.node?.tag ?? '',
      selfDisplayTag: member == null
          ? TagResolver.displayTag(list.tagPrefix, _originalTag)
          : '',
      selfSourceId: list.id,
      linkGroups: _linkGroups,
      chains: _chains,
      holder: _detourHolder(),
    );
    if (target == null || !mounted) return;
    setState(() => _detour = target.link);
    await _persistDetour(target.link);
    // Запись сменилась только теперь: от неё зависит строка Tailscale.
    if (mounted) setState(() {});
  }

  NodeLink _storedHandshake() {
    final list = _record.entry.list;
    return _member?.handshakeDetour ??
        (list is UserServer ? list.handshakeDetour : NodeLink.none);
  }

  Future<bool> _helperMissing() async {
    final lists = [for (final e in widget.subController.entries) e.list];
    final fault = handshakeHelperFault(
      _handshake,
      holder: _detourHolder(),
      lists: lists,
      directions: _directions,
      linkGroups: _linkGroups,
      chains: _chains,
    );
    if (fault != null) return true;
    if (!_handshake.isRoot) return false;
    try {
      return await directionHasNoServers(_handshake.tag, _directions, lists);
    } catch (_) {
      return false; // шаблон не загрузился — отбор не посчитать
    }
  }

  /// Выбор помощника WARP: список тот же, что у detour, запись — сразу.
  Future<void> _pickHandshake() async {
    final list = _record.entry.list;
    final member = _member;
    _directions = await SettingsStorage.getDirections();
    _linkGroups = await SettingsStorage.getLinkGroups();
    _chains = await SettingsStorage.getChains();
    if (!mounted) return;
    final target = await showDetourTargetPicker(
      context,
      controller: widget.subController,
      directions: _directions,
      currentFolder: (member != null && list is FolderServers) ? list : null,
      selfBareTag: member?.node?.tag ?? '',
      selfDisplayTag: member == null
          ? TagResolver.displayTag(list.tagPrefix, _originalTag)
          : '',
      selfSourceId: list.id,
      linkGroups: _linkGroups,
      chains: _chains,
      holder: _detourHolder(),
      title: getLocalText.s("Handshake detour"),
      noneLabel: getLocalText.s("None"),
    );
    if (target == null || !mounted) return;
    final mi = _record.memberIndex;
    final err = mi != null
        ? await widget.subController
            .setMemberHandshakeDetour(_record.index, mi, target.link)
        : await widget.subController
            .setServerHandshakeDetour(_record.index, target.link);
    if (!mounted) return;
    if (err != null) _snack(err.render());
    _handshake = _storedHandshake();
    final missing = await _helperMissing();
    if (!mounted) return;
    setState(() => _handshakeMissing = missing);
  }

  Future<void> _setHandshakeWarmup(HandshakeWarmup to) => _editNode(() => widget
      .subController
      .setHandshakeWarmup(_record.index, _record.memberIndex, to));

  Future<void> _setHandshakeMode(HandshakeMode to) => _editNode(() => widget
      .subController
      .setHandshakeMode(_record.index, _record.memberIndex, to));

  /// Поле записи: пишется сразу, несохранённый текст узла не трогает.
  Future<void> _setWarpProfile(bool on) async {
    final err = await widget.subController
        .setWarpProfile(_record.index, _record.memberIndex, on);
    if (!mounted) return;
    if (err != null) return _snack(err.render());
    setState(() {});
  }

  Widget _warpProfileTile(WireguardSpec wg) {
    final block =
        warpProfileBlockOf(wg, coreVersion: CoreVersionCache.known);
    return SwitchListTile(
      key: const ValueKey('warp-profile'),
      secondary: const Icon(Icons.cloud_outlined, size: 20),
      title: Text(getLocalText.s("Official WARP format")),
      subtitle: Text(switch (block) {
        null => getLocalText.s(
            "Connects the way the Cloudflare app does. If WARP does not connect, turn this off."),
        WarpProfileBlock.headers => getLocalText.s(
            "Not available: the server has AmneziaWG headers (S1–S4, H1–H4) that WARP does not understand."),
        WarpProfileBlock.core => getLocalText.s(
            "Not available: needs VPN core %s or newer.", kWarpProfileMinCore),
      }),
      value: block == null && warpProfileOf(wg, _warpProfile),
      onChanged:
          block != null ? null : (v) => unawaited(_setWarpProfile(v)),
    );
  }

  bool? get _warpProfile {
    final list = _record.entry.list;
    return _member?.warpProfile ??
        (list is UserServer ? list.warpProfile : null);
  }

  /// Списки Server и Port; `null` — узел не WARP, либо в записи несколько
  /// узлов: их правят вкладкой Source.
  WarpServerLists? get _warpLists {
    final node = _node;
    if (node == null || _recordNodes.length != 1 || !isWarpNode(node)) {
      return null;
    }
    return WarpServerLists(_picker?.scan,
        masque: isWarpMasque(node),
        http: masqueHttpOf(node),
        handshake: _handshake.isNotEmpty,
        udp: handshakeOverUdp(CoreVersionCache.known, handshakeModeOf(node)));
  }

  Future<void> _setWarpServer(WarpServer s) => _editNode(() => widget
      .subController
      .setWarpServer(_record.index, _record.memberIndex, s.host, s.port));

  Future<void> _setMasqueHttp(MasqueHttp to) => _editNode(() => widget
      .subController
      .setMasqueHttp(_record.index, _record.memberIndex, to));

  /// Свой detour узла или общий у папки.
  NodeLink get _effectiveDetour => _detour.isEmpty && _underDetour
      ? _record.entry.list.detourPolicy.overrideDetour
      : _detour;

  Nat64Hint? _nat64Hint() {
    final lists = _warpLists;
    if (lists == null) return null;
    final own = _record.entry.list;
    final all = [for (final e in widget.subController.entries) e.list];
    final detour = _effectiveDetour;
    return nat64HintOf(
      host: _node!.server,
      pool: lists.nat64,
      detour: detour,
      detourName: detour.isEmpty ? '' : _detourDisplayPlain(detour),
      networkIpv6: _ipv6.value,
      lists: all,
      bridge: _detourBlocked
          ? null
          : () => nat64BridgeFor(_node!, own, all, lists.nat64),
    );
  }

  Future<void> _useBridge(Nat64Bridge b) async {
    setState(() => _detour = b.link);
    await _persistDetour(b.link);
  }

  /// Правка текста узла с этого экрана: пишется сразу, экран перечитывается.
  Future<void> _editNode(Future<UiMsg?> Function() edit) =>
      _lastEdit = _runEdit(edit);

  Future<void> _runEdit(Future<UiMsg?> Function() edit) async {
    if (_dirty) return _snack(getLocalText.s("Source has unsaved changes."));
    final err = await edit();
    if (!mounted) return;
    if (err != null) return _snack(err.render());
    await _load();
  }

  /// Что в узле несовместимо с помощником (переведённая причина).
  String? _handshakeConflict(NodeSpec node) {
    final folderDetour = _detour.isEmpty && _underDetour;
    final c = handshakeConflictOf(
      node.emit(TemplateVars.empty).map,
      hasDetour: _underDetour || node.chained != null,
      coreVersion: CoreVersionCache.known,
    );
    return c == null ? null : handshakeConflictText(c, folder: folderDetour);
  }

  /// §248 — подпись сохранённого detour: Направление → «⚙ <label>»; член
  /// СВОЕЙ папки (пара с `id` папки) — его тег; прочий узел — финальная форма
  /// тега (§439, [detourLinkDisplay]).
  String _detourDisplay(NodeLink stored) {
    final shown = _detourDisplayPlain(stored);
    // Фича 033 — кольцо возникло позже (группа изменилась): узел в составе
    // своей detour-группы, сборка снимает его оттуда.
    final loops = detourGroupLoops(stored.tag,
        holder: _detourHolder(),
        lists: [for (final e in widget.subController.entries) e.list],
        directions: _directions,
        linkGroups: _linkGroups,
        chains: _chains);
    return loops ? getLocalText.s("%s ⚠ leads back here", shown) : shown;
  }

  /// Ссылка на сам узел: член папки — пара, одиночный — финальная форма.
  List<NodeLink> _detourHolder() {
    final list = _record.entry.list;
    final mi = _record.memberIndex;
    if (mi != null && list is FolderServers) {
      return [?folderMemberAddress(list, mi)];
    }
    if (_originalTag.isEmpty) return const [];
    return [NodeLink(tag: TagResolver.displayTag(list.tagPrefix, _originalTag))];
  }

  String _detourDisplayPlain(NodeLink stored) {
    final list = _record.entry.list;
    return detourLinkDisplay(
      stored,
      directions: _directions,
      controller: widget.subController,
      folder: (_record.memberIndex != null && list is FolderServers)
          ? list
          : null,
    );
  }

  /// §752 — предупреждения последней сборки по этому узлу: config-тег из
  /// обратной карты сборки по самому узлу (суффикс дедупа), иначе display-тег
  /// с префиксом источника (как ⚠ строки члена папки, §739 итер. 3).
  List<NodeWarning> _lastBuildWarnings() {
    final node = _node;
    if (node == null) return const [];
    final c = widget.subController;
    final byTag = c.lastBuildWarningsByTag;
    if (byTag.isEmpty) return const [];
    String? tag;
    for (final e in c.lastEmittedTagMap.entries) {
      if (identical(e.value, node)) {
        tag = e.key;
        break;
      }
    }
    tag ??= TagResolver.displayTag(_record.entry.list.tagPrefix, node.tag);
    return byTag[tag] ?? const [];
  }

  /// §252 — полная цепочка хопов от цели detour вглубь (её собственный
  /// detour → …), по ходу пакета. Для превью «Phone → … → node → Internet».
  String _detourPath() {
    final list = _record.entry.list;
    return detourPathHops(
      _detour,
      controller: widget.subController,
      directions: _directions,
      folder: (_record.memberIndex != null && list is FolderServers)
          ? list
          : null,
    ).join(' → ');
  }

  /// §237 — единая точка записи detour: член папки → setMemberDetour,
  /// одиночный → overrideDetour + persistSources.
  Future<void> _persistDetour(NodeLink value) async {
    final mi = _record.memberIndex;
    if (mi != null) {
      final err =
          await widget.subController.setMemberDetour(_record.index, mi, value);
      if (err != null && mounted) {
        // §239 — отклонено (цикл/self): откатываем локальный выбор.
        setState(() => _detour = _member?.detour ?? NodeLink.none);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(err.render())));
      }
      return;
    }
    // Главное Направление не должно остаться без серверов: отказ — тем же
    // SnackBar'ом, что у отказа члена папки выше, выбор откатывается.
    final entry = _record.entry;
    final err = await widget.subController.mainDirectionDetourCheck(
        entry.withDetourPolicy(
            entry.detourPolicy.copyWith(overrideDetour: value)),
        [value]);
    if (err != null) {
      if (mounted) {
        setState(() => _detour = entry.overrideDetour);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(err.render())));
      }
      return;
    }
    entry.overrideDetour = value;
    await widget.subController.persistSources();
  }

  /// §090 G2b — вставка эмодзи из пикера в позицию курсора поля Tag.
  void _insertEmojiInto(TextEditingController ctrl, String emoji) {
    final text = ctrl.text;
    final sel = ctrl.selection;
    final start =
        (sel.start >= 0 && sel.start <= text.length) ? sel.start : text.length;
    final end = (sel.end >= 0 && sel.end <= text.length) ? sel.end : start;
    const space = ' ';
    final insert = '$emoji$space';
    final newText = text.replaceRange(start, end, insert);
    ctrl.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
    setState(() {});
  }

  /// §455 — Save вкладки Source: текст источника уходит в запись как есть.
  /// JSON — тег из поля Tag в тело (§435, `prepareNodeDocumentForSave`) и
  /// ворота ядра (`CheckConfig`): такой узел идёт в конфиг дословно, гейты
  /// модели его не проверяют. Ссылка — тег во фрагмент. INI — как есть.
  /// true — записано (§626: Save диалога Unsaved changes закрывает экран
  /// только при успехе).
  Future<bool> _saveSource() async {
    if (_ovpnRowsError case final error?) {
      _snack(error);
      return false;
    }
    final text = _sourceCtrl.text.trim();
    if (text.isEmpty) {
      _snack(getLocalText.s("Source is empty"));
      return false;
    }
    // §722 — Save на Source — вход текста: вид определяет движок, вставка
    // другого диалекта меняет вид записи. Тег — по правилу вида
    // (`prepareNodeDocumentForSave`); §575 — кроме узлов ничего не хранится.
    // §456 — поле Tag меняли: имя уходит в `tag` записи, текст не меняется.
    // Не меняли: имя решает контроллер.
    final prep = prepareNodeDocumentForSave(text, _tagCtrl.text,
        tagTouched: _tagCtrl.text.trim() != _originalTag);
    if (prep is NodeDocumentRejected) {
      _snack(prep.message);
      return false;
    }
    var ready = prep as NodeDocumentReady;
    // §722 D — поля Tag прочих узлов записи (аккордеон «Nodes in this
    // source»): каждый — переименование своего узла в тексте, ссылки на
    // него внутри текста переписываются.
    for (var i = 0; i < _nodeTagCtrls.length; i++) {
      final next = renameRecordNode(
          ready, _recordNodes[i + 1].node.tag, _nodeTagCtrls[i].text);
      if (next is NodeDocumentRejected) {
        _snack(next.message);
        return false;
      }
      ready = next as NodeDocumentReady;
    }
    final rejection = await coreRejectionOf(ready.text, ready.dialect);
    if (!mounted) return false;
    if (rejection != null) {
      _snack(getLocalText.s("The core rejected the node: %s", rejection));
      return false;
    }
    return _store(ready.text,
        // §456 — INI: имя — полем записи (`nameHint`).
        nameHint: ready.nameHint,
        dialect: ready.dialect,
        savedMessage: () => ready.droppedExtras
            ? getLocalText.s(
                "Only the nodes are saved. The rest of the input is not kept.")
            : _fieldErrors.isEmpty
                ? getLocalText.s("Saved")
                : getLocalText.s("Saved, except for one field. %s",
                    _fieldErrors.values.first));
  }

  /// §686 — Save вкладки Source auto-узла: запись разбирается строго и
  /// пишется тем же путём, что Save редактора группы (`updateAutoMemberAt`).
  /// Отказ — сообщение, запись и текст в редакторе не меняются.
  Future<bool> _saveAutoSource() async {
    final group = _autoGroup;
    final mi = _record.memberIndex;
    if (group == null || mi == null) return false;
    final parsed = parseAutoGroupSource(_sourceCtrl.text, _folderId, group);
    if (parsed is AutoGroupSourceRejected) {
      _snack(parsed.message);
      return false;
    }
    final ready = parsed as AutoGroupSourceReady;
    final err = await widget.subController.updateAutoMemberAt(
        _record.index, mi, ready.group,
        enabled: ready.enabled);
    if (!mounted) return err == null;
    if (err != null) {
      _snack(err.render());
      return false;
    }
    await _load();
    if (!mounted) return true;
    _snack(getLocalText.s("Saved"));
    return true;
  }

  /// §581 — Save choice вкладки Network: `exit_node` = [value] (`null` —
  /// поле убирается) в теле узла, дальше тем же путём, что Save вкладки
  /// Source (тег из поля Tag, проверка ядром, запись, пересборка).
  Future<void> _saveExitNode(String? value) => _saveTailscaleFields({
        'exit_node': value == null || value.isEmpty ? null : value,
      });

  /// §613 — поля тела узла с вкладки Network (Save choice, переключатели
  /// Settings, §706 Replace key): `null` убирает поле; запись — как Save
  /// вкладки Source. `true` — записано.
  Future<bool> _saveTailscaleFields(Map<String, Object?> fields) async {
    final raw = _containerRaw.trim();
    // §722 — в текст пишем только голое тело sing-box; иначе (Xray, ссылка,
    // документ) — тело модели с вкладки JSON, вид записи станет `singbox`.
    final base = _dialect == SourceDialect.singbox &&
            sourceKindOf(raw) == SourceKind.singboxOutbound
        ? raw
        : _ownerJson;
    final String text;
    try {
      text = withBodyFields(base, fields);
    } on FormatException catch (e) {
      _snack(getLocalText.s("Invalid JSON: %s", e.message));
      return false;
    }
    // Не записано (отмена окна имени, отказ ядра) — Source возвращается к
    // прежнему тексту: иначе правка осталась бы несохранённой, хотя
    // переключатель уже вернулся.
    final before = _sourceCtrl.text;
    _sourceCtrl.text = text;
    final saved = await _saveSource();
    if (!saved && mounted) _sourceCtrl.text = before;
    return saved;
  }

  /// §623 — выбор в секции Masquerade пишется сразу (как detour): ключи
  /// `ip`/`id`/`ib` в текст сохранённого источника (вид источника
  /// сохраняется, в отличие от Tailscale), дальше — как Save вкладки Source.
  /// Отказ (ядро, разбор) — Source возвращается к сохранённому тексту, строки
  /// секции остаются прежними.
  Future<void> _saveMasquerade(Masquerade m) async {
    final before = _containerRaw;
    _sourceCtrl.text = withMasquerade(before, m, dialect: _dialect);
    await _saveSource();
    if (mounted && _containerRaw == before) _sourceCtrl.text = before;
  }

  /// §623 — секция Masquerade узла WireGuard/AmneziaWG. Явный `i1`
  /// приоритетнее: тогда секция недоступна; так же — у упакованной ссылки и
  /// у источника, в который писать не умеем.
  Widget _buildMasqueradeSection(WireguardSpec node) {
    final fields = node.awg?.fields;
    final raw = _containerRaw;
    final String? reason;
    if (fields?['i1'] != null) {
      final ignored = masqueradeKeysPresent(raw, dialect: _dialect);
      reason = [
        getLocalText.s(
            "Masquerade is off: the node sets I1 explicitly, and I1 takes priority. Without I1 in Source this section becomes available."),
        if (ignored) getLocalText.s("The masquerade keys in Source are ignored."),
      ].join(' ');
    } else {
      reason = switch (masqueradeWritability(raw, dialect: _dialect)) {
        MasqueradeWritability.writable => null,
        MasqueradeWritability.packedLink => getLocalText.s(
            "This source is a packed link. Masquerade can be changed after Edit JSON turns the node into JSON."),
        MasqueradeWritability.unsupportedFormat =>
          getLocalText.s("Masquerade is not supported for this source format."),
      };
    }
    final picker = _picker;
    return ListenableBuilder(
      listenable: _sourceCtrl,
      builder: (context, _) => MasqueradeSection(
        value: Masquerade.fromFields(fields),
        unavailableReason: reason,
        sipBlocked: fields?['i2'] != null,
        // §788 — запись секции идёт через `_saveSource` и унесла бы с собой
        // несохранённые поля Tag (§626 `_dirty`), а не только текст Source.
        sourceDirty: _dirty,
        onSourceDirty: () =>
            _snack(getLocalText.s("Source has unsaved changes.")),
        domainPool: picker?.sniPool ?? const [],
        randomDomain: picker?.randomSni,
        onChanged: (m) => _lastEdit = _saveMasquerade(m),
      ),
    );
  }

  /// Записать [raw] источником узла (одиночный — `updateConnectionAt`, член
  /// папки — `updateMemberAt`) и перечитать экран.
  /// true — записано.
  Future<bool> _store(String raw,
      {String? nameHint,
      SourceDialect? dialect,
      required String Function() savedMessage}) async {
    try {
      // §237 — член папки: транзакционная правка raw (битый → откат).
      // §603 — одиночный сервер так же: битый источник не пишется.
      // Имя занято другим сервером — окно со свободным именем; отмена
      // оставляет правку на экране.
      final (:saved, error: err) = await saveWithFreeName(
        context,
        (name) => _record.memberIndex != null
            ? widget.subController.updateMemberAt(
                _record.index, _record.memberIndex!, raw,
                nameHint: name, dialect: dialect)
            : widget.subController.updateConnectionAt(_record.index, [raw],
                nameHint: name, dialect: dialect),
        nameHint: nameHint,
      );
      if (!mounted) return saved;
      if (err != null) {
        _snack(err.render());
        return false;
      }
      if (!saved) return false;
      if (_unreadable) {
        // Состав вкладок зависит от узла, а его до сих пор не было.
        _snack(savedMessage());
        unawaited(Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
          builder: (_) => NodeSettingsScreen(
            entry: _record.entry,
            index: _record.index,
            memberIndex: _record.memberIndex,
            subController: widget.subController,
          ),
        )));
        return true;
      }
      // Перечитать узел: Source показывает записанный текст, JSON — тело,
      // предупреждения — свежие.
      await _load();
      if (!mounted) return true;
      _snack(savedMessage());
      return true;
    } catch (e) {
      if (mounted) {
        _snack(getLocalText.s("Invalid JSON: %s", formatUserError(e).render()));
      }
      return false;
    }
  }

  /// §455 — кнопка Edit на вкладке JSON. У JSON-источника менять нечего —
  /// просто переход в Source. У ссылки/INI — предупреждение, затем источник
  /// заменяется предпросмотром (emit модели с тегом — валиден по построению,
  /// ворота ядра не нужны) и экран уводит в Source.
  Future<void> _editJson() async {
    if (_dialect.isJson) {
      _tabs.animateTo(_kSourceTab);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getLocalText.s("Edit JSON?")),
        content: Text(getLocalText.s(
            "The source will be replaced by this JSON and the node will go to the core as is. The app stops checking such a node: only the core validates it on save, and a mistake can leave it unable to connect. There is no way back to a link. Edit the source instead when you can.")),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(getLocalText.s("Cancel")),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(getLocalText.s("Continue")),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final stored = await _store(_jsonCtrl.text,
        dialect: SourceDialect.singbox, // §722 — тело модели = sing-box
        savedMessage: () => getLocalText.s("Source replaced with JSON"));
    if (!stored || !mounted) return;
    _tabs.animateTo(_kSourceTab);
  }

  /// §686 п. 9 — кнопка Edit INI на вкладке INI. У INI-источника менять
  /// нечего — переход в Source. Иначе предупреждение (с ключами, которых в
  /// `.conf` нет), источник заменяется текстом вкладки и экран уводит в
  /// Source. Тег и Detour — поля записи, замена их не трогает.
  Future<void> _editIni() async {
    if (_dialect == SourceDialect.wgIni) {
      _tabs.animateTo(_kSourceTab);
      return;
    }
    final ini = _ini;
    if (ini == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getLocalText.s("Edit INI?")),
        content: Text([
          getLocalText.s(
              "The source will be replaced by this INI. The tag and Detour stay as they are."),
          if (ini.lost.isNotEmpty)
            getLocalText.s("Not in INI: %s", ini.lost.join(', ')),
        ].join('\n\n')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(getLocalText.s("Cancel")),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(getLocalText.s("Continue")),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final stored = await _store(ini.text,
        nameHint: _originalTag,
        dialect: SourceDialect.wgIni,
        savedMessage: () => getLocalText.s("Source replaced with INI"));
    if (!stored || !mounted) return;
    _tabs.animateTo(_kSourceTab);
  }

  /// §686 п. 9 — Share `.conf`: файл во временном каталоге, имя от тега.
  Future<void> _shareIni() async {
    final ini = _ini;
    if (ini == null) return;
    final name = wireguardIniFileName(_originalTag);
    try {
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/$name';
      await File(path).writeAsString(ini.text);
      await SharePlus.instance.share(ShareParams(
        files: [XFile(path, mimeType: 'text/plain', name: name)],
      ));
    } catch (e) {
      _snack(formatUserError(e).render());
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  bool _saving = false;

  /// Ошибки полей со списком: вписанное в них не сохранено.
  final _fieldErrors = <Object, String>{};

  /// Последняя правка поля; Save её дожидается, иначе записал бы прежний
  /// текст поверх неё.
  Future<void> _lastEdit = Future.value();

  /// §626 — несохранённые правки: поле Tag (Settings) и текст Source
  /// отличаются от записанного. Detour, Masquerade, Skip Tailscale presets,
  /// переключатели входящих и поля вкладки Network пишутся сразу и правкой
  /// не считаются.
  bool get _dirty =>
      _ready &&
      (_tagCtrl.text != _originalTag ||
          _sourceCtrl.text != _shownRaw ||
          _ovpnRowsError != null ||
          _relayTagsEdited);

  /// §722 D — правлено поле Tag узла записи из аккордеона.
  bool get _relayTagsEdited {
    for (var i = 0; i < _nodeTagCtrls.length; i++) {
      if (_nodeTagCtrls[i].text != _recordNodes[i + 1].node.tag) return true;
    }
    return false;
  }

  /// Save в AppBar и в диалоге Unsaved changes.
  Future<bool> _save() async {
    if (_saving) return false;
    _saving = true;
    try {
      await _lastEdit;
      if (!mounted) return false;
      // Сохранять нечего, кроме негодного: «Saved» было бы неправдой.
      if (!_dirty && _fieldErrors.isNotEmpty) {
        _snack(_fieldErrors.values.first);
        return false;
      }
      return await (_autoGroup != null ? _saveAutoSource() : _saveSource());
    } finally {
      _saving = false;
    }
  }

  /// §626 — Back (системный, жест, стрелка AppBar): при правках общий
  /// диалог Discard / Keep / Save (§219). Загрузка и запись — без диалога.
  Future<void> _handleBack() async {
    if (_saving) return;
    if (!_dirty) {
      Navigator.pop(context);
      return;
    }
    final action = await showUnsavedChangesDialog(context); // §219
    if (!mounted) return;
    if (action == 'save') {
      if (await _save() && mounted) Navigator.pop(context);
    } else if (action == 'discard') {
      Navigator.pop(context);
    }
    // 'keep' / null (dismiss) — остаёмся.
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handleBack());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_tagCtrl.text.isNotEmpty
              ? _tagCtrl.text
              : getLocalText.s("Node Settings")),
          actions: [
            IconButton(
              tooltip: getLocalText.s("Save"),
              icon: const Icon(Icons.save),
              onPressed: () => unawaited(_save()),
            ),
          ],
          bottom: _unreadable ? null : TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: getLocalText.s("Node")),
              // Вкладка источника названа протоколом узла: у OpenConnect там
              // форма настроек, у остальных — исходный текст узла.
              Tab(text: _sourceTabLabel),
              // l10n-exempt: format name, locale-invariant
              const Tab(text: 'JSON'),
              // l10n-exempt: format name, locale-invariant
              if (_isWireguard) const Tab(text: 'INI'),
              if (_isTailscale || _isOpenConnect)
                Tab(text: getLocalText.s("Network")),
              NodeDiagnosticsTabLabel(warnings: _notifications),
            ],
          ),
        ),
        body: !_ready
            ? const Center(child: CircularProgressIndicator())
            : _unreadable
            ? _buildUnreadable(theme)
            : FocusSafeTabBarView(
                controller: _tabs,
                children: [
                  ComboErrors(
                      errors: _fieldErrors, child: _buildSettingsTab(theme)),
                  _buildSourceTab(theme),
                  _buildJsonTab(theme),
                  if (_isWireguard) _buildIniTab(theme),
                  if (_isTailscale)
                    TailscaleNetworkTab(
                      liveTag: TagResolver.displayTag(
                          _record.entry.list.tagPrefix, _originalTag),
                      body: _node is TailscaleSpec
                          ? (_node as TailscaleSpec).body
                          : const {},
                      onSaveExitNode: _saveExitNode,
                      onSaveFields: _saveTailscaleFields,
                      // §707 итер. 9 — поля Taildrop записи узла.
                      taildropFlags: (
                        commandsOff:
                            _recordFlag(NodeRecordFlag.disableTaildropCommands),
                        autosaveOff:
                            _recordFlag(NodeRecordFlag.disableTaildropAutosave),
                      ),
                      onSaveRecordFlag: _saveTaildropFlag,
                    ),
                  if (_isOpenConnect)
                    OpenConnectStatusTab(
                      liveTag: TagResolver.displayTag(
                          _record.entry.list.tagPrefix, _originalTag),
                    ),
                  // §392/§501 — диагностика + уведомления узла.
                  NodeDiagnosticsTab(
                    node: _node,
                    // §730 — detour источника в прогоне без VPN.
                    probeDetour: _probeDetourRoute(),
                    liveTag: TagResolver.displayTag(
                        _record.entry.list.tagPrefix, _originalTag),
                    warnings: _notifications,
                    scrollToNotifications: widget.initialTab ==
                        NodeSettingsScreen.diagnosticsTabIndex,
                  ),
                ],
              ),
      ),
    );
  }

  /// Поле Tag узла с эмодзи-пикером (§090 G2b). [enabled] — `false` у
  /// узла, чей тег в тексте источника этого вида не переписывается.
  Widget _buildTagField(TextEditingController ctrl,
      {Key? key, bool enabled = true}) {
    return TextField(
      key: key,
      controller: ctrl,
      enabled: enabled,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        border: const OutlineInputBorder(),
        labelText: getLocalText.s("Tag"),
        hintText: getLocalText.s("Display name in node list"),
        isDense: true,
        prefixIcon: const Icon(Icons.label_outline, size: 18),
        // §090 G2b — эмодзи-пикер: тап → палитра → вставка в курсор.
        suffixIcon: enabled
            ? EmojiPickerButton(onPick: (e) => _insertEmojiInto(ctrl, e))
            : null,
      ),
    );
  }

  /// §722 D — блок «Nodes in this source»: узлы записи аккордеоном (свёрнуты,
  /// заголовок — текущий тег и роль; раскрытый — поле Tag узла). Владелец —
  /// поле [_tagCtrl], прочие — [_nodeTagCtrls]. Теги не-владельцев
  /// переписываются только в JSON-источнике (sing-box/Xray).
  List<Widget> _buildRecordNodesBlock(ThemeData theme) {
    Widget tile(int i, RecordNode r, TextEditingController ctrl) {
      final role = i == 0
          ? getLocalText.s("Owner")
          : r.relay
              ? getLocalText.s("Relay")
              : null;
      final title = ctrl.text.isNotEmpty ? ctrl.text : r.node.tag;
      return Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: ValueKey('record-node-$i'),
          tilePadding: const EdgeInsets.symmetric(horizontal: 16),
          childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: role == null
              ? null
              : Text(role,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          children: [
            _buildTagField(ctrl,
                key: ValueKey('record-node-tag-$i'),
                enabled: i == 0 || _dialect.isJson),
          ],
        ),
      );
    }

    return [
      const SizedBox(height: 8),
      _sectionHeader(getLocalText.s("Nodes in this source"),
          getLocalText.s("Tap a node to rename it."), theme),
      tile(0, _recordNodes.first, _tagCtrl),
      for (var i = 1; i < _recordNodes.length; i++)
        tile(i, _recordNodes[i], _nodeTagCtrls[i - 1]),
    ];
  }

  Widget _buildSettingsTab(ThemeData theme) {
    if (_autoGroup != null) return _buildAutoGroupSettingsTab(theme);
    return ListView(
      padding:
          EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        _sectionHeader(
            getLocalText.s("Info"), getLocalText.s("Protocol and server details"), theme),
        // Лейбл в title, значение в subtitle (во всю ширину, перенос по словам).
        // Раньше длинное значение в `trailing` сжимало title до нуля и «Server»
        // переносился вертикально по буквам (напр. WARP-хост
        // engage.cloudflareclient.com:2408).
        ListTile(
          leading: const Icon(Icons.security, size: 20),
          title: Text(getLocalText.s("Protocol")),
          // §130 — для AWG subtitle = «AmneziaWG (wireguard)» (см. _scheme в _load).
          subtitle: Text(_scheme, style: theme.textTheme.bodyMedium),
        ),
        if (_warpLists case final lists?) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
            child: WarpServerFields(
              server: warpServerOf(_node!),
              lists: lists,
              onChanged: _setWarpServer,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: ValueListenableBuilder(
              valueListenable: _ipv6,
              builder: (context, ipv6, _) => WarpServerNotes(
                host: _node!.server,
                nat64: lists.nat64,
                ipv6: ipv6,
                detour: _effectiveDetour.isNotEmpty,
                handshake: _handshake.isNotEmpty,
              ),
            ),
          ),
          if (lists.masque)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: WarpHttpField(
                http: masqueHttpOf(_node!),
                server: warpServerOf(_node!),
                lists: lists,
                handshake: _handshake.isNotEmpty,
                onChanged: (h) => unawaited(_setMasqueHttp(h)),
                onServer: (s) => unawaited(_setWarpServer(s)),
              ),
            ),
        ] else ListTile(
          leading: const Icon(Icons.dns, size: 20),
          title: Text(getLocalText.s("Server")),
          subtitle: Text(_serverInfo, style: theme.textTheme.bodyMedium),
        ),
        if (_node case final node?
            when !_allowTailscaleSsh && tailscaleSshServerOn(node))
          _tailscaleSshNotice(theme),
        // §728 — http-прокси несёт только TCP (CONNECT): узел на UDP за ним
        // не соединится, а выбранный выходом сам он не передаст UDP приложений.
        if (_node is HttpSpec)
          Padding(
            key: const ValueKey('http-tcp-only-notice'),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(
              getLocalText.s(
                  "This proxy carries only TCP connections. Nodes with a TCP transport work through it fully; UDP-based nodes (Hysteria2, TUIC, WireGuard) do not."),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        if (_recordNodes.length > 1)
          ..._buildRecordNodesBlock(theme)
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: _buildTagField(_tagCtrl),
          ),
        if (_node case final WireguardSpec wg) ...[
          const SizedBox(height: 16),
          _sectionHeader(getLocalText.s("Masquerade"),
              getLocalText.s(
                "AmneziaWG 1.5 parameters: decoy packets before the WireGuard handshake."),
              theme),
          _buildMasqueradeSection(wg),
          if (isWarpWireguard(wg)) ...[
            const SizedBox(height: 16),
            // l10n-exempt: product name
            _sectionHeader('WARP',
                getLocalText.s("Only for Cloudflare WARP servers."), theme),
            _warpProfileTile(wg),
          ],
        ],
        // §322 — у узла автовыбора detour'а нет: он не соединение, а правило
        // выбора среди членов. Блок не рисуем вовсе (не «серым»).
        if (_member?.node?.isGroup != true) ...[
        const SizedBox(height: 16),
        _sectionHeader(
            getLocalText.s("Detour"), getLocalText.s("Route through another server first"), theme),
        ListTile(
          leading: const Icon(Icons.alt_route, size: 20),
          title: Text(getLocalText.s("Detour server")),
          enabled: !_detourBlocked,
          // §248 — Направление-цель рендерится как «⚙ <label>».
          subtitle: Text(_detourBlocked
              ? getLocalText.s("Not available with a handshake detour")
              : _detour.isEmpty
                  ? getLocalText.s("None (direct)")
                  : _detourDisplay(_detour)),
          trailing: const Icon(Icons.chevron_right),
          onTap: _detourBlocked ? null : () => unawaited(_pickDetour()),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          // §252 — полная цепочка «как пакет пойдёт»: цель → её собственный
          // detour → … (detourPathHops), а не только первый хоп.
          // §752 — detour снят последней сборкой (§739) — путь перечёркнут,
          // под ним «идёт напрямую»; слушает контроллер: после пересборки
          // вид меняется без перезахода.
          child: _detour.isEmpty
              ? Text(
                  getLocalText.s("Traffic goes directly to this server."),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                )
              : ListenableBuilder(
                  listenable: widget.subController,
                  builder: (context, _) => DetourPathLine(
                    path: getLocalText.s("Phone → %1\$s → %2\$s → Internet",
                        _detourPath(), _originalTag),
                    directText: getLocalText.s(
                        "Not applied: the detour is unavailable, traffic goes directly to this server."),
                    removed: detourRemovedWarning(_lastBuildWarnings(), inner: {
                      if (_node case final TailscaleSpec ts)
                        for (final (_, tag) in innerDetoursOf(
                            {...ts.body, 'type': 'tailscale'}))
                          if (tag != _detour.tag) tag,
                    }),
                  ),
                ),
        ),
        ..._buildDirectViaDetour(),
        ValueListenableBuilder(
          valueListenable: _ipv6,
          builder: (_, _, _) => switch (_nat64Hint()) {
            final hint? => Nat64DetourHint(
                hint: hint, onUse: (b) => unawaited(_useBridge(b))),
            null => const SizedBox.shrink(),
          },
        ),
        // У узла, который перестал быть WARP, строка остаётся, пока помощник
        // выбран: иначе его не снять, а узел из-за него вне конфига.
        if (_node case final node?
            when takesHandshakeDetour(node) || _handshake.isNotEmpty)
          _buildHandshake(node),
        // Запись из нескольких узлов правят вкладкой Source.
        if (_node case final node?
            when _recordNodes.length == 1 && isWarpMasque(node))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
            child: MasqueSniCombo(
              key: const ValueKey('masque-sni'),
              value: masqueSniOf(node),
              pool: _picker?.masqueSniPool ?? const [],
              recommended: _picker?.recommendedMasqueSni ?? '',
              random: _picker?.randomMasqueSni,
              onChanged: (s) => _editNode(() => widget.subController
                  .setMasqueSni(_record.index, _record.memberIndex, s)),
            ),
          ),
        // §636 — TLS: узловое переопределение ручек «TLS Fragmentation».
        const SizedBox(height: 16),
        ..._buildTlsSection(theme),
        ], // §322 — конец гейта detour-блока
        const SizedBox(height: 16),
        ..._buildSkipPresetsBlock(theme),
        ..._buildTunnelIngressBlock(theme),
      ],
    );
  }

  /// SSH-сервер в узле включён, а на устройстве не разрешён: ядро его не
  /// запустит. Тап ведёт к переключателю.
  Widget _tailscaleSshNotice(ThemeData theme) {
    final (color, icon) =
        warningSeverityStyle(context, WarningSeverity.warning);
    return ListTile(
      key: const ValueKey('tailscale-ssh-off'),
      dense: true,
      leading: Icon(icon, size: 20, color: color),
      title: Text(
        getLocalText.s("SSH server is off: allow it in VPN Settings → Mode"),
        style: theme.textTheme.bodySmall?.copyWith(color: color),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => unawaited(_openVpnMode()),
    );
  }

  Future<void> _openVpnMode() async {
    final home = DebugRegistry.I.home;
    if (home == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SettingsScreen(
        subController: widget.subController,
        homeController: home,
        initialTab: 2,
      ),
    ));
    final on = await tailscaleSshAllowed();
    if (mounted) setState(() => _allowTailscaleSsh = on);
  }

  /// Обычный detour с помощником WARP несовместим: пока помощник выбран, а
  /// detour — нет, строка detour приглушена.
  bool get _detourBlocked =>
      _handshake.isNotEmpty && _detour.isEmpty;

  /// Узел Tailscale с detour: прямые соединения тоже через него.
  List<Widget> _buildDirectViaDetour() {
    final node = _node;
    if (node is! TailscaleSpec) return const [];
    // Свой detour пишется после показа выбора, папочный меняют мимо экрана:
    // строка следит за записью.
    return [
      ListenableBuilder(
        listenable: widget.subController,
        builder: (_, _) {
          if (_record.state == null) return const SizedBox.shrink();
          if (!hasEffectiveDetour(
              _record.entry.list, _member?.node ?? node)) {
            return const SizedBox.shrink();
          }
          final block = directViaDetourBlockOf(node.body);
          return SwitchListTile(
            key: const ValueKey('node-direct-via-detour'),
            secondary: const Icon(Icons.swap_horiz, size: 20),
            title: Text(getLocalText.s("Direct connections via detour")),
            subtitle: Text(block?.text ??
                getLocalText.s(
                    "Off: devices connect to each other directly, bypassing the detour server. On: all Tailscale traffic goes through it.")),
            value: block == null
                ? _recordFlag(NodeRecordFlag.directViaDetour)
                : block == DirectViaDetourBlock.inJson,
            onChanged: block != null
                ? null
                : (v) => unawaited(
                    _setRecordFlag(NodeRecordFlag.directViaDetour, v)),
          );
        },
      ),
    ];
  }

  Widget _buildHandshake(NodeSpec node) {
    // Выбор в Направлении меняют и мимо этого экрана: подпись следит за ним.
    final home = DebugRegistry.I.home;
    return ListenableBuilder(
      listenable: Listenable.merge([home]),
      builder: (_, _) => _handshakeSection(node, home?.state),
    );
  }

  Widget _handshakeSection(NodeSpec node, HomeState? home) =>
      HandshakeDetourSection(
        helper: _handshake.isEmpty ? '' : _detourDisplayPlain(_handshake),
        conflict: _handshakeConflict(node),
        missing: _handshakeMissing,
        group: _handshake.isRoot &&
            (_directions.any((d) =>
                    d.tag == _handshake.tag || d.autoTag == _handshake.tag) ||
                _linkGroups.any((g) => g.tag == _handshake.tag) ||
                widget.subController.entries
                    .any((e) => e.list.replace?.tag == _handshake.tag)),
        directNow: _handshake.isRoot &&
            directSelectedNow(home, _handshake.tag) == true,
        onPick: () => unawaited(_pickHandshake()),
        warmup: handshakeWarmupOf(node),
        // В записи из нескольких узлов ключ ставится вкладкой Source.
        onWarmup: _recordNodes.length > 1
            ? null
            : (v) => unawaited(_setHandshakeWarmup(v)),
        mode: handshakeModeOf(node),
        modeSupported: handshakeBlockOn(CoreVersionCache.known) ?? true,
        onMode: _recordNodes.length > 1
            ? null
            : (v) => unawaited(_setHandshakeMode(v)),
      );

  /// §636 — узловая TLS-политика: член папки — `FolderMember.tls`, одиночный
  /// сервер — `UserServer.tls`. Читается при каждом build.
  TlsPolicy get _tls {
    final member = _member;
    if (member != null) return member.tls;
    return _record.entry.tls;
  }

  /// §636 — узел идёт через detour (личный или папочный): флаги TLS ему не
  /// пишутся (только first-hop), секция об этом говорит.
  bool get _underDetour {
    if (_detour.isNotEmpty) return true;
    final list = _record.entry.list;
    if (_member == null || list is! FolderServers) return false;
    final p = list.detourPolicy;
    return p.useDetourServers && p.overrideDetour.isNotEmpty;
  }

  List<Widget> _buildTlsSection(ThemeData theme) {
    final list = _record.entry.list;
    final folder = _member != null && list is FolderServers ? list : null;
    return [
      // §737 — без распознанного detour подзаголовок сам говорит, что под
      // detour ручки не действуют: detour из тела узла и звена цепочки
      // [_underDetour] не видит, а сборка пропускает любой.
      _sectionHeader(getLocalText.s("TLS"),
          _underDetour
              ? getLocalText.s("Override the global TLS settings for this server.")
              : getLocalText.s("Override the global TLS settings for this server. Not applied if the server has a detour."),
          theme),
      if (_underDetour)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Text(
            getLocalText.s("Not applied: traffic goes through a detour first. There the core's sniff guard decides (Core settings)."),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      TlsPolicyTiles(
        policy: _tls,
        inherited: folder?.tls ?? TlsPolicy.none,
        inheritedLevel: folder != null ? TlsLevel.folder : TlsLevel.global,
        // §665 — под detour уже «Not applied: …».
        inheritNotice: !_underDetour,
        onChanged: (v) => unawaited(_persistTls(v)),
      ),
    ];
  }

  /// §636 — запись сразу, как у detour: член папки → setMemberTls,
  /// одиночный → `entry.tls` + persistSources.
  Future<void> _persistTls(TlsPolicy value) async {
    final mi = _record.memberIndex;
    if (mi != null) {
      // Синхронная часть заменяет член до записи на диск — экран
      // перерисовывается сразу, не дожидаясь IO.
      final pending = widget.subController.setMemberTls(_record.index, mi, value);
      setState(() {});
      final err = await pending;
      if (err != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(err.render())));
        setState(() {});
      }
      return;
    }
    setState(() => _record.entry.tls = value);
    await widget.subController.persistSources();
  }

  /// §578/§656 — поле записи узла [flag], как хранит контейнер (одиночный —
  /// `UserServer`, член — `FolderMember`). Читается при каждом build.
  bool _recordFlag(NodeRecordFlag flag) {
    final member = _member;
    if (member != null) return flag.ofMember(member);
    final list = _record.entry.list;
    return list is UserServer && flag.ofServer(list);
  }

  /// §578/§656 — переключатель `Skip Tailscale presets`: узел не
  /// обслуживается пресетом `tailscale`
  /// (`#not @node.skip_tailscale_presets` в `#filter`).
  List<Widget> _buildSkipPresetsBlock(ThemeData theme) {
    if (!_skipPresetsVisible) return const [];
    return [
      SwitchListTile(
        key: const ValueKey('node-skip-presets'),
        secondary: const Icon(Icons.rule_folder_outlined, size: 20),
        title: Text(getLocalText.s("Skip Tailscale presets")),
        subtitle: Text(getLocalText
            .s("Presets will not add routing or DNS rules for this node.")),
        value: _recordFlag(NodeRecordFlag.skipTailscalePresets),
        onChanged: (v) => unawaited(
            _setRecordFlag(NodeRecordFlag.skipTailscalePresets, v)),
      ),
      const SizedBox(height: 16),
    ];
  }

  /// §656 (контракт 1.1.126) — входящие из туннеля: три поля записи узла,
  /// которые читает пресет `tunnel-ingress`. Без них пиры с той стороны
  /// туннеля получают reject.
  List<Widget> _buildTunnelIngressBlock(ThemeData theme) {
    if (!_tunnelIngressVisible) return const [];
    Widget flag(String key, IconData icon, NodeRecordFlag f, String title,
            String subtitle) =>
        SwitchListTile(
          key: ValueKey(key),
          secondary: Icon(icon, size: 20),
          title: Text(title),
          subtitle: Text(subtitle),
          value: _recordFlag(f),
          onChanged: (v) => unawaited(_setRecordFlag(f, v)),
        );
    return [
      _sectionHeader(
          getLocalText.s("Incoming connections from this tunnel"),
          getLocalText.s(
              "Peers on the other side of this tunnel can open connections to this device. Without the switches below they are rejected."),
          theme),
      flag(
          'node-allow-local',
          Icons.phone_android_outlined,
          NodeRecordFlag.allowLocal,
          getLocalText.s("Allow access to this device"),
          getLocalText.s(
              "Peers reach services on this device's tunnel address. The service sees them as 127.0.0.1, so everything that trusts localhost becomes reachable.")),
      flag(
          'node-allow-lan',
          Icons.lan_outlined,
          NodeRecordFlag.allowLan,
          getLocalText.s("Expose local network"),
          getLocalText.s("Peers reach private networks behind this device.")),
      flag(
          'node-allow-gateway',
          Icons.alt_route_outlined,
          NodeRecordFlag.allowGateway,
          getLocalText.s("Allow as gateway"),
          getLocalText.s(
              "Peers route any traffic through this device; it leaves through the outbound chosen in the Tunnel ingress preset.")),
      // Пресет `tunnel-routes`: в узел только его собственные сети.
      if (_ownRoutesVisible)
        flag(
          'node-own-routes',
          Icons.call_split_outlined,
          NodeRecordFlag.ownRoutes,
          getLocalText.s("Only its own networks"),
          getLocalText.s(
              "Send to this tunnel only the networks it announces. It works alongside the selected server and does not need to be chosen as a direction.")),
      if (_announcesDefaultRoute && _recordFlag(NodeRecordFlag.ownRoutes))
        Padding(
          key: const ValueKey('node-own-routes-default-route'),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            getLocalText.s(
                "This tunnel announces the default route, so it takes all traffic."),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.error),
          ),
        ),
      const SizedBox(height: 16),
    ];
  }

  /// §707 итер. 9 — поле Taildrop записи с вкладки Network: тот же путь,
  /// что прочие поля записи. `true` — записано.
  Future<bool> _saveTaildropFlag(NodeRecordFlag flag, bool value) async {
    final err = await widget.subController
        .setNodeRecordFlag(_record.index, _record.memberIndex, flag, value);
    if (!mounted) return err == null;
    if (err != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err.render())));
    }
    return err == null;
  }

  Future<void> _setRecordFlag(NodeRecordFlag flag, bool value) async {
    final err = await widget.subController
        .setNodeRecordFlag(_record.index, _record.memberIndex, flag, value);
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err.render())));
    }
    setState(() {});
  }

  /// §686 — Settings auto-узла: форма группы (общая с экраном создания).
  /// Источник истины — текст Source, как у формы OpenConnect: правка формы
  /// переписывает `tag` и `group` записи, правка текста руками доходит до
  /// формы; текст не объект — форма неактивна. Сохранение — Save экрана.
  /// Info, Masquerade, Detour и TLS у группы нет.
  Widget _buildAutoGroupSettingsTab(ThemeData theme) {
    final list = _record.entry.list;
    final candidates = list is FolderServers
        ? autoPoolCandidates(list)
        : const <AutoPoolCandidate>[];
    return ListView(
      padding: EdgeInsets.fromLTRB(
          16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        ListenableBuilder(
          listenable: _sourceCtrl,
          builder: (context, _) {
            final member = _member;
            final current = _autoGroup;
            if (member == null || current == null) {
              return const SizedBox.shrink();
            }
            final parsed =
                autoGroupFromSourceText(_sourceCtrl.text, _folderId, current);
            if (parsed != null) _autoLastGroup = parsed;
            final shown = parsed ?? _autoLastGroup ?? current;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (parsed == null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        getLocalText.s(
                            "The form is off: Source is not a valid JSON object."),
                        style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ),
                  AutoGroupForm(
                    key: const ValueKey('node-auto-group-form'),
                    value: shown,
                    candidates: candidates,
                    enabled: parsed != null,
                    onChanged: (g) {
                      final next = autoGroupSourceWith(
                          _sourceCtrl.text, member, g, _folderId);
                      if (next != _sourceCtrl.text) _sourceCtrl.text = next;
                    },
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  /// §654 B2 — форма OpenConnect над редактором Source (общий виджет с Add
  /// server). Источник истины — текст `_sourceCtrl`, как у секции Masquerade:
  /// правка поля переписывает текст (формат и порядок ключей прежние), правка
  /// текста руками обновляет форму. Текст не объект — форма неактивна.
  /// Сохранение — Save экрана.
  Widget _buildOpenConnectSourceForm(ThemeData theme) => ListenableBuilder(
        listenable: _sourceCtrl,
        builder: (context, _) {
          final body = formBodyFromSource(_sourceCtrl.text);
          if (body != null) _ocLastBody = body;
          final shown = body ?? _ocLastBody;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (body == null)
                Text(
                  getLocalText.s(
                      "The form is off: Source is not a valid JSON object."),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              if (shown != null)
                OpenConnectForm(
                  key: const ValueKey('node-openconnect-form'),
                  body: shown,
                  enabled: body != null,
                  showErrors: true,
                  onChanged: (b) {
                    final next = sourceWithFormBody(_sourceCtrl.text, b);
                    if (next != _sourceCtrl.text) _sourceCtrl.text = next;
                  },
                ),
            ],
          );
        },
      );

  /// Тело формы OpenVPN из текста Source: JSON-объект узла либо узел профиля
  /// `.ovpn` (тело разбора с `type` и `tag`). `null` — ни то ни другое.
  Map<String, dynamic>? _openVpnFormBody(String text) {
    final body = formBodyFromSource(text);
    if (body != null || !isOpenVpnProfile(text)) return body;
    final nodes = parseAll(decode(text), nameHint: _originalTag);
    if (nodes.isEmpty) return null;
    return {...nodes.first.emit(TemplateVars.empty).map, 'tag': _originalTag};
  }

  /// Форма OpenVPN над редактором Source — как форма OpenConnect выше. У
  /// узла из профиля `.ovpn` форма показывает разобранное тело, а правка
  /// поля заменяет профиль этим телом: правка узла заменяет источник целиком.
  Widget _buildOpenVpnSourceForm(ThemeData theme) => ListenableBuilder(
        listenable: _sourceCtrl,
        builder: (context, _) {
          final body = _openVpnFormBody(_sourceCtrl.text);
          if (body != null) _ovpnLastBody = body;
          final shown = body ?? _ovpnLastBody;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (body == null)
                Text(
                  getLocalText.s(
                      "The form is off: Source is not a valid JSON object or OpenVPN profile."),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              if (shown != null)
                OpenVpnForm(
                  key: const ValueKey('node-openvpn-form'),
                  body: shown,
                  enabled: body != null,
                  showErrors: true,
                  onRowsError: (e) => _ovpnRowsError = e,
                  onChanged: (b) {
                    final next = sourceWithFormBody(_sourceCtrl.text, b);
                    if (next != _sourceCtrl.text) _sourceCtrl.text = next;
                  },
                ),
            ],
          );
        },
      );

  /// §455 — вкладка Source: `origin.raw` как есть, единственное место правки.
  /// Запись, из которой узла не вышло: причина, исходный текст с правкой и
  /// удаление.
  Widget _buildUnreadable(ThemeData theme) {
    return ListView(
      key: const ValueKey('node-unreadable'),
      padding:
          EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        SettingsIsland(
          title: getLocalText.s("Notifications"),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: NodeNotificationsView(_notifications),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _sectionHeader(getLocalText.s("Source"),
            getLocalText.s("The node's original text. Save writes it as is."), theme),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: ListenableBuilder(
            listenable: _sourceCtrl,
            builder: (context, _) => LxTextCodeField(
              key: const ValueKey('node-source-editor'),
              controller: _sourceCtrl,
              minLines: 12,
              language: detectCodeLanguage(_sourceCtrl.text),
            ),
          ),
        ),
        ListTile(
          key: const ValueKey('node-unreadable-delete'),
          leading: Icon(Icons.delete_outline, color: theme.colorScheme.error),
          title: Text(getLocalText.s("Delete"),
              style: TextStyle(color: theme.colorScheme.error)),
          onTap: () => unawaited(_deleteUnreadable()),
        ),
      ],
    );
  }

  /// Удаление — теми же вопросами, что в списке Servers и в папке.
  Future<void> _deleteUnreadable() async {
    final c = widget.subController;
    final mi = _record.memberIndex;
    final String? target;
    if (mi == null) {
      target = await confirmSourceDelete(context, c, _record.entry);
    } else {
      final tags = await c.serverTargetTagsAt(_record.index, members: {mi});
      if (!mounted) return;
      final message = getLocalText.s(
          "Remove \"%s\" from this folder?",
          _originalTag.isEmpty
              ? getLocalText.s("Unreadable entry")
              : _originalTag);
      target = await confirmTargetDelete(
        context,
        title: getLocalText.s("Delete server?"),
        lead: message,
        message: message,
        tags: tags,
      );
    }
    if (target == null || !mounted) return;
    final index = _record.index;
    final at = _record.memberIndex;
    if (index < 0) return;
    _leaving = true;
    await (at == null
        ? c.removeAt(index, to: target)
        : c.removeMemberAt(index, at, to: target));
    if (mounted) Navigator.pop(context);
  }

  Widget _buildSourceTab(ThemeData theme) {
    // §686 — у auto-узла источник — запись группы, подписи вида нет.
    final isAuto = _autoGroup != null;
    final isOpenConnect = _node?.protocol == kOpenConnectScheme;
    final isOpenVpn = _node?.protocol == kOpenVpnScheme;
    final kindNote = switch (_dialect) {
      SourceDialect.singbox => getLocalText.s(
          "sing-box JSON: sent to the core as is. The core checks it on save."),
      SourceDialect.xray => getLocalText.s(
          "Xray JSON: kept as written; the app translates it for the core."),
      SourceDialect.wgIni => getLocalText.s(
          "WireGuard config: saved as is. The tag is stored separately."),
      SourceDialect.ovpn => getLocalText.s(
          "OpenVPN profile: saved as is. The tag is stored separately."),
      SourceDialect.uri =>
        getLocalText.s("Link: saved as is. The tag is stored separately."),
    };
    return ListView(
      padding:
          EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        // OpenConnect: шапка — что это за клиент (владелец 26.11.2026), под
        // ней форма; подпись про исходный текст — над полем текста.
        if (isOpenConnect)
          _sectionHeader(
              'OpenConnect', // l10n-exempt: protocol name
              getLocalText.s(
                  "SSL VPN client: Cisco AnyConnect (ocserv), Fortinet, Palo Alto GlobalProtect, Juniper / Pulse Secure."),
              theme)
        else if (isOpenVpn)
          _sectionHeader(
              'OpenVPN', // l10n-exempt: protocol name
              getLocalText.s("OpenVPN client. TUN profiles only."),
              theme)
        else
          _sectionHeader(getLocalText.s("Source"),
              getLocalText.s("The node's original text. Save writes it as is."), theme),
        if (isOpenConnect || isOpenVpn) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: isOpenVpn
                ? _buildOpenVpnSourceForm(theme)
                : _buildOpenConnectSourceForm(theme),
          ),
          Padding(
            key: isOpenVpn
                ? const ValueKey('openvpn-source-note')
                : const ValueKey('openconnect-source-note'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              getLocalText.s(
                  "Source — the node's original text. Save writes it as is."),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          // §614/§624 — редактор с подсветкой: язык по виду источника на
          // лету (вставили ссылку, `.conf` или JSON — подсветка сменилась).
          // Подпись — слева в строке кнопок поля (поиск, Format).
          child: ListenableBuilder(
            listenable: _sourceCtrl,
            builder: (context, _) => LxTextCodeField(
              key: const ValueKey('node-source-editor'),
              controller: _sourceCtrl,
              minLines: 12,
              language: detectCodeLanguage(_sourceCtrl.text),
              header: isAuto
                  ? null
                  : Text(
                      kindNote,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
            ),
          ),
        ),
      ],
    );
  }

  /// §455 — вкладка JSON: только чтение — то, что уйдёт в ядро (без префикса,
  /// detour и пост-шагов сборки). Кнопка Edit — см. [_editJson].
  Widget _buildJsonTab(ThemeData theme) {
    return ListView(
      padding:
          EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        _sectionHeader(getLocalText.s("Outbound JSON"),
            getLocalText.s("What the core receives. Read-only: edit the source instead."), theme),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          // §624 — Copy в строке кнопок над рамкой, не поверх текста.
          child: LxJsonView(
            text: _jsonCtrl.text,
            height: 420,
            stickyHeaders: true,
            actions: [
              IconButton(
                icon: const Icon(Icons.copy, size: 16),
                tooltip: getLocalText.s("Copy JSON"),
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: _jsonCtrl.text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(getLocalText.s("JSON copied"))),
                  );
                },
              ),
            ],
          ),
        ),
        // §686 — у группы нет тела узла, которое можно отдать ядру
        // дословно: правят форму или Source.
        // §722 D — при N > 1 вкладка показывает массив тел записи: одним
        // телом источник не заменить — правят Source.
        if (_autoGroup == null && _recordNodes.length > 1)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(
              getLocalText.s("Edit the Source tab"),
              key: const ValueKey('json-edit-source-hint'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          )
        else if (_autoGroup == null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: Text(getLocalText.s("Edit JSON")),
              onPressed: () => unawaited(_editJson()),
            ),
          ),
        ),
      ],
    );
  }

  /// §686 п. 9 — вкладка INI: только чтение — узел в виде `.conf`. Copy и
  /// Share `.conf` — в строке кнопок над рамкой, как Copy у JSON; под текстом
  /// — ключи тела, которых в `.conf` нет, и кнопка Edit INI ([_editIni]).
  Widget _buildIniTab(ThemeData theme) {
    final ini = _ini;
    final lost = ini?.lost ?? const <String>[];
    return ListView(
      padding:
          EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: LxJsonView(
            text: ini?.text ?? '',
            height: 420,
            language: LxCodeLanguage.ini,
            actions: [
              IconButton(
                icon: const Icon(Icons.copy, size: 16),
                tooltip: getLocalText.s("Copy"),
                visualDensity: VisualDensity.compact,
                onPressed: ini == null
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: ini.text));
                        _snack(getLocalText.s("INI copied"));
                      },
              ),
              IconButton(
                icon: const Icon(Icons.share, size: 16),
                tooltip: getLocalText.s("Share .conf"),
                visualDensity: VisualDensity.compact,
                onPressed: ini == null ? null : () => unawaited(_shareIni()),
              ),
            ],
          ),
        ),
        if (lost.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(
              getLocalText.s("Not in INI: %s", lost.join(', ')),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: Text(getLocalText.s("Edit INI")),
              onPressed: ini == null ? null : () => unawaited(_editIni()),
            ),
          ),
        ),
      ],
    );
  }

  Widget _sectionHeader(String title, String description, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
          Text(
            description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const Divider(),
        ],
      ),
    );
  }
}
