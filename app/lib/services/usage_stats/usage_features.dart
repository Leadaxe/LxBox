import 'dart:convert';

import '../../models/custom_rule.dart';
import '../../models/direction.dart' show UrltestMode;
import '../../models/node_spec.dart';
import '../../models/rule_tree.dart';
import '../../models/server_list.dart';
import '../../models/source_dialect.dart';
import '../../models/source_entry.dart';
import '../settings_storage.dart';
import 'usage_dictionary.dart';

/// Открытый ключ пира WARP Cloudflare — общий у всех серверов WARP.
const kWarpPeerPublicKey = 'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=';

/// Статистика использования — снимок функций из сохранённых настроек.
///
/// Чистая функция: документ настроек активного рабочего пространства →
/// сырые значения записей словаря с источником `settings` (флаг 0/1, код
/// варианта, количество для корзины, доля изменённых настроек для уровня).
/// Кодирование в отчёт — `encodeValue` (`usage_report.dart`).
///
/// Значением никогда не становится то, что человек ввёл сам (адреса, теги,
/// имена, домены, SSID, пакеты, ключи): только счёт, «есть / нет» или код из
/// фиксированного списка.
///
/// Не считаются здесь: виды ответа подписок 701–704, 707 и публичный список 705
/// (`usage_formats.dart`), устройство 954–957 (`usage_device.dart`) — их
/// добавляет `buildUsageStatsView`; 706 здесь — только по серверам и членам
/// папок из файла WireGuard, подписку с таким ответом добавляет он же.
Map<int, num> collectSettingsFeatures({
  required Map<String, dynamic> doc,
  required UsageDictionary dictionary,
  required Map<String, dynamic> template,
  List<ServerList>? liveLists,
  int workspaces = 0,
}) {
  final out = <int, num>{};
  final vars = <String, String>{
    for (final e in ((doc['vars'] as Map?) ?? const {}).entries)
      '${e.key}': '${e.value}',
  };
  final native = (doc['native_prefs'] as Map?) ?? const {};
  final entries = SettingsStorage.sourceEntriesOf(doc);
  final lists = liveLists ?? SettingsStorage.serverListsOf(doc);
  final rules = SettingsStorage.customRulesOf(doc);

  // --- Авто-группы, сделанные человеком (1–4) -------------------------------
  final modes = {for (final m in UrltestMode.values) m: 0};
  for (final e in entries) {
    if (e is GroupEntry) modes[e.group.params.mode] = modes[e.group.params.mode]! + 1;
    if (e is ContainerEntry) {
      final l = e.list;
      if (l is FolderServers) {
        for (final m in l.members) {
          final n = m.node;
          if (n is AutoSelectSpec && !n.isManual) {
            modes[n.params.mode] = modes[n.params.mode]! + 1;
          }
        }
      }
      final r = l.replace;
      if (r != null && r.hasAuto) {
        final md = r.autoOrDefault.mode;
        modes[md] = modes[md]! + 1;
      }
    }
  }
  out[1] = modes[UrltestMode.fastest]!;
  out[2] = modes[UrltestMode.balancer]!;
  out[3] = modes[UrltestMode.hold]!;
  out[4] = modes[UrltestMode.failover]!;

  // --- Узлы всех источников ---------------------------------------------------
  final nodes = <NodeSpec>[];
  var total = 0;
  for (final l in lists) {
    switch (l) {
      case SubscriptionServers():
        final own = l.nodes.where(_isServer).toList();
        nodes.addAll(own);
        total += own.isNotEmpty ? own.length : l.lastNodeCount;
      case UserServer():
        final own = l.nodes.where(_isServer).toList();
        nodes.addAll(own);
        total += own.length;
      case FolderServers():
        for (final m in l.members) {
          final n = m.node;
          if (n != null && _isServer(n)) {
            nodes.add(n);
            total++;
          }
        }
    }
  }
  final protocols = nodes.map((n) => n.protocol).toSet();

  // --- WARP (100–103) ----------------------------------------------------------
  final warp = doc['warp_account'];
  out[100] = warp is Map && '${warp['priv_key'] ?? ''}'.isNotEmpty ? 1 : 0;
  out[101] = warp is Map && warp['warp_plus'] == true ? 1 : 0;
  final masque = doc['masque_account'];
  out[102] = masque is Map && '${masque['priv_key_der'] ?? ''}'.isNotEmpty ? 1 : 0;
  out[103] = nodes.where((n) => n.protocol == 'masque').length;

  // --- Tailscale и WireGuard (200–251) ----------------------------------------
  final ts = nodes.whereType<TailscaleSpec>().toList();
  out[200] = nodes.where((n) => n.protocol == 'tailscale').length;
  out[201] = ts.any((n) => '${n.body['exit_node'] ?? ''}'.isNotEmpty) ? 1 : 0;
  out[202] = ts.any((n) => n.body['accept_routes'] == true) ? 1 : 0;
  final wg = nodes.whereType<WireguardSpec>();
  out[250] = wg.where((n) => n.awg == null).length;
  out[251] = wg.where((n) => n.awg != null).length;
  // WARP (110) — WireGuard-серверы с ключом пира Cloudflare: один на все
  // серверы WARP, откуда бы они ни пришли (своя регистрация, подписка, папка).
  out[110] = wg
      .where((n) => n.peers.any((p) => p.publicKey == kWarpPeerPublicKey))
      .length;

  // --- Приложения (300–303) ----------------------------------------------------
  final tunApps = (doc['tun_apps'] as Map?) ?? const {};
  final appsMode = switch (tunApps['mode']) {
    'allow' => 1,
    'deny' => 2,
    _ => 0,
  };
  out[300] = appsMode;
  out[301] = appsMode == 0 ? 0 : ((tunApps['packages'] as List?)?.length ?? 0);

  // --- Правила (400–483) -------------------------------------------------------
  final conditionKeys = <String>{};
  final appsInRules = <String>{};
  var rulesWithApps = 0;
  var formRules = 0, jsonRules = 0, srsRules = 0;
  final presetsOn = <String>{};
  CustomRulePreset? traffic;
  for (final r in rules) {
    switch (r) {
      case CustomRulePreset():
        if (r.presetId == 'traffic-processing') traffic = r;
        if (r.enabled) presetsOn.add(r.presetId);
      case CustomRuleTree():
        if (r.kind == CustomRuleKind.srs) {
          srsRules++;
        } else {
          formRules++;
        }
        final apps = <String>{};
        for (final (_, leaf) in ruleTreeLeaves(r.root)) {
          conditionKeys.addAll(leaf.conditions.keys);
        }
        apps
          ..addAll(r.conditionValues(kRuleKeyPackageName))
          ..addAll(r.conditionValues(kRuleKeyPackageNameRegex));
        if (apps.isNotEmpty) rulesWithApps++;
        appsInRules.addAll(apps);
      case CustomRuleJson():
        jsonRules++;
        final apps = <String>{};
        try {
          _walkJsonRule(jsonDecode(r.json), conditionKeys, apps);
        } catch (_) {}
        if (apps.isNotEmpty) rulesWithApps++;
        appsInRules.addAll(apps);
    }
  }
  out[302] = rulesWithApps;
  out[303] = appsInRules.length;
  for (final e in dictionary.entries) {
    final key = e.key;
    if (key == null) continue;
    if (e.number >= 400 && e.number <= 449) {
      out[e.number] = presetsOn.contains(key) ? 1 : 0;
    } else if (e.number >= 460 && e.number <= 499) {
      out[e.number] = conditionKeys.contains(key) ? 1 : 0;
    } else if (e.number >= 620 && e.number <= 699) {
      out[e.number] = protocols.contains(key) ? 1 : 0;
    }
  }
  out[414] = _presetChangedShare(traffic, template);
  out[450] = formRules;
  out[451] = jsonRules;
  out[452] = srsRules;

  // --- DNS (500–501) -----------------------------------------------------------
  // Теги сравниваются, но не отправляются.
  final nodeDns = {
    for (final n in nodes)
      if (const {'tailscale', 'openvpn-client', 'openconnect'}
          .contains(n.protocol))
        '${n.tag}-dns',
  };
  out[500] = _dnsFinalCode(
      dictionary[500], vars['dns_final'] ?? 'dns_shield', nodeDns);
  final dns = doc['dns'];
  final dnsServers = dns is Map ? dns['servers'] : null;
  out[501] = dnsServers is List
      ? dnsServers.where((s) => s is Map && s['kind'] == 'user').length
      : 0;

  // --- Серверы (600–605) -------------------------------------------------------
  out[600] = total;
  out[601] = lists.whereType<SubscriptionServers>().length;
  out[602] = lists.whereType<UserServer>().length;
  out[603] = SettingsStorage.chainsOf(doc).length;
  out[604] = lists.whereType<FolderServers>().length;
  out[605] = entries.whereType<GroupEntry>().length;

  // --- Подписки (700, 706) -----------------------------------------------------
  out[700] = vars['auto_update_subs'] == 'false' ? 0 : 1;
  final wgFile = lists.any((l) =>
      (l is UserServer && l.dialect == SourceDialect.wgIni) ||
      (l is FolderServers &&
          l.members.any((m) => m.dialect == SourceDialect.wgIni)));
  out[706] = wgFile ? 1 : 0;

  // --- Обход DPI (750–752) -----------------------------------------------------
  out[750] = vars['tls_fragment'] == 'true' ? 1 : 0;
  out[751] = vars['tls_record_fragment'] == 'true' ? 1 : 0;
  out[752] = vars['tls_mixed_case_sni'] == 'true' ? 1 : 0;

  // --- Режим (800–802) ---------------------------------------------------------
  final vpnMode = (doc['vpn_mode'] as Map?) ?? const {};
  out[800] = switch (vpnMode['mode']) {
    'proxy' => 1,
    'vpn_proxy' => 2,
    _ => 0,
  };
  out[801] = vars['ipv6_enabled'] == 'true' ? 1 : 0;
  out[802] = switch (native['background_mode']) {
    'lazy' => 1,
    'always' => 2,
    _ => 0,
  };

  // --- Приложение (850–855) ----------------------------------------------------
  out[850] = workspaces;
  out[851] = vars['automation_receive_enabled'] == 'true' ? 1 : 0;
  out[853] = vars['appfunctions_enabled'] == 'true' ? 1 : 0;
  out[855] = vars['debug_enabled'] == 'true' ? 1 : 0;

  // --- Уровни изменения (900–924) ----------------------------------------------
  final templateDefaults = <String, String>{
    for (final s in (template['sections'] as List? ?? const []))
      for (final v in ((s as Map)['vars'] as List? ?? const []))
        if ((v as Map)['name'] is String)
          v['name'] as String: '${v['default_value'] ?? ''}',
  };
  for (final e in dictionary.entries) {
    if (e.type != UsageEntryType.level || e.settings.isEmpty) continue;
    if (e.number == 905) continue;
    var changed = 0;
    for (final name in e.settings) {
      final v = vars[name];
      if (v != null && v != (templateDefaults[name] ?? '')) changed++;
    }
    out[e.number] = changed / e.settings.length;
  }
  out[905] = _vpnModeChangedShare(vpnMode);
  out[910] = _changedShare([
    // Старое `off` значит то же, что `auto`.
    _ch(native['memory_limit'] == 'off' ? 'auto' : native['memory_limit'], 'auto'),
    _ch(native['background_mode'], 'never'),
    _ch(native['keep_on_exit'], true),
    _ch(native['allow_bypass'], false),
    _ch(native['auto_redirect'], false),
  ]);
  out[920] = _changedShare([
    _ch(vars['region'], 'auto'),
    _ch(native['auto_start'], false),
    _ch(vars['auto_reload_on_change'], 'false'),
    _ch(native['notification_stop'], true),
    _ch(native['notification_restart'], true),
    _ch(native['notification_send'], true),
    _ch(vars['auto_check_updates'], 'false'),
    _ch(vars['auto_ping_on_start'], 'true'),
    _ch((doc['ping_options'] as Map?)?['concurrency'],
        SettingsStorage.pingConcurrencyDefault),
    _ch(doc['node_budget'], SettingsStorage.nodeBudgetDefault),
    _ch(vars['haptic_enabled'], 'true'),
  ]);
  out[921] = _changedShare([
    _ch(native['app_theme_mode'], 'system'),
    _ch(vars['dynamic_color'], 'false'),
    _ch(vars['allow_rotation'], 'false'),
    _ch(vars['node_list_two_columns'], 'true'),
    _ch(vars['app_language'], 'system'),
  ]);
  out[922] = _changedShare([
    _ch(vars['auto_update_subs'], 'true'),
    _ch(vars['auto_update_disabled_subs'], 'false'),
    _typed(vars['subscription_user_agent']),
    _ch(vars['subscription_send_hwid'], 'true'),
    // x-hwid создаётся случайно при первом запуске: «изменено» не
    // определить, считается неизменённым.
    false,
    _typed(vars['subscription_device_os']),
    _typed(vars['subscription_ver_os']),
    _typed(vars['subscription_device_model']),
  ]);
  out[923] = _changedShare([
    _ch(vars['automation_receive_enabled'], 'false'),
    _ch(vars['appfunctions_enabled'], 'false'),
    _ch(vars['appfunctions_allow_changes'], 'false'),
    _ch(vars['automation_emit_lifecycle'], 'false'),
    _ch(vars['automation_emit_state'], 'false'),
    _ch(vars['automation_emit_subs'], 'false'),
  ]);
  out[924] = _changedShare([
    _ch(vars['debug_enabled'], 'false'),
    _ch(vars['debug_port'], '${SettingsStorage.debugPortDefault}'),
    _ch(vars['config_locked_for_debug'], 'false'),
    _ch(native['core_logs_enabled'], false),
    _ch(native['core_logs_verbose'], false),
    _ch(vars['auto_record_wifi_history'], 'false'),
  ]);
  return out;
}

/// Узел-сервер, не авто-группа и не ручной выбор.
bool _isServer(NodeSpec n) => n is! AutoSelectSpec;

/// Значение задано и отличается от умолчания.
bool _ch(Object? value, Object def) => value != null && '$value' != '$def';

/// Поле, которое человек вводит сам: изменено, если не пусто.
bool _typed(String? value) => value != null && value.trim().isNotEmpty;

double _changedShare(List<bool> changed) =>
    changed.where((c) => c).length / changed.length;

/// Ключи условий и приложения правила, написанного JSON (объект или массив,
/// логические правила — вглубь). Значения, кроме пакетов, не читаются; имена
/// пакетов только считаются.
void _walkJsonRule(Object? node, Set<String> keys, Set<String> apps) {
  if (node is List) {
    for (final x in node) {
      _walkJsonRule(x, keys, apps);
    }
    return;
  }
  if (node is! Map) return;
  for (final e in node.entries) {
    final k = '${e.key}';
    if (k == 'rules') {
      _walkJsonRule(e.value, keys, apps);
      continue;
    }
    keys.add(k);
    if (k == kRuleKeyPackageName || k == kRuleKeyPackageNameRegex) {
      final v = e.value;
      if (v is String) apps.add(v);
      if (v is List) apps.addAll(v.map((x) => '$x'));
    }
  }
}

/// Код DNS final: шаблонный сервер — по имени, DNS узла Tailscale, OpenVPN
/// или OpenConnect (`<node>-dns`) — 30, любое другое значение — «своё» (99).
int _dnsFinalCode(UsageEntry? e, String tag, Set<String> nodeDns) {
  if (e != null) {
    for (final v in e.values) {
      if (v.code < 30 && v.label == tag) return v.code;
    }
  }
  if (nodeDns.contains(tag)) return 30;
  return 99;
}

/// Доля изменённых настроек пресета Traffic Processing.
double _presetChangedShare(
  CustomRulePreset? rule,
  Map<String, dynamic> template,
) {
  if (rule == null) return 0;
  Map? preset;
  for (final r in (template['selectable_rules'] as List? ?? const [])) {
    if (r is Map && r['preset_id'] == rule.presetId) preset = r;
  }
  final vars = [
    for (final v in (preset?['vars'] as List? ?? const []))
      if (v is Map && v['name'] is String) v,
  ];
  if (vars.isEmpty) return 0;
  var changed = 0;
  for (final v in vars) {
    final cur = rule.varsValues[v['name']];
    if (cur != null && cur != '${v['default_value'] ?? ''}') changed++;
  }
  return changed / vars.length;
}

/// Доля изменённых настроек режима (группа «VPN mode», 9 настроек):
/// хранятся в `vpn_mode`, не в переменных шаблона.
double _vpnModeChangedShare(Map vpnMode) => _changedShare([
      _ch(vpnMode['mode'], 'vpn'),
      _ch(vpnMode['proxy_protocol'], 'mixed'),
      _ch(vpnMode['proxy_listen'], '127.0.0.1'),
      _ch(vpnMode['proxy_port'], 2080),
      _ch(vpnMode['proxy_username'], 'user'),
      _typed(vpnMode['proxy_password'] as String?),
      _ch(vpnMode['proxy_auth_enabled'], true),
      _ch(vpnMode['system_proxy_enabled'], false),
      // Порт системного прокси выводится из порта прокси, своего значения
      // у него нет.
      false,
    ]);
