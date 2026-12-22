import 'package:collection/collection.dart';

import '../../../models/background_mode.dart';
import '../../../models/dns_ref.dart';
import '../../../models/record_codec.dart';
import '../../l10n/locale_controller.dart';
import '../../listed_values.dart';
import '../../vpn_settings/vpn_settings_facade.dart';
import '../../settings_storage.dart';
import '../../template_loader.dart';
import '../../tun_stack.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import '_shared.dart';
import 'mtu.dart';

/// `/settings/*` — scoped writes на `SettingsStorage`. Не generic
/// `PUT /state/storage?key=X` по двум причинам:
///
/// 1. Некоторые ключи критичны и ломают доступ к Debug API
///    (`debug_token`, `debug_enabled`, `debug_port` — blocklist ниже).
/// 2. Для некоторых полей нужна модельная валидация / strict-type
///    (dns_options.servers — list of object), а не просто String.
///
/// Routes:
/// - `PUT    /settings/route_final`             body `{"outbound":"..."}`
/// - `GET|PUT /settings/mtu`                  размер пакета: туннель и узлы
/// - `PUT    /settings/vars/{key}`              body `{"value":"..."}`
/// - `DELETE /settings/vars/{key}`              — удалить var
/// - `PUT    /settings/dns_options/servers`     body `{"servers":[...]}`
/// - `PUT    /settings/dns_options/rules`       body `{"rules":[...]}`
/// - `GET|PUT /settings/vpn/allow_bypass`        body `{"enabled":bool}`
/// - `GET|PUT /settings/vpn/keep_on_exit`        body `{"enabled":bool}`
/// - `GET|PUT /settings/vpn/background_mode`     body `{"mode":"never|lazy|always"}`
/// - `GET|PUT /settings/node_budget`             body `{"value":int|null}`
/// - `POST   /settings/rebuild-config`          alias `/action/rebuild-config`
///
/// Все `PUT`/`POST` принимают `?rebuild=true`.
Future<DebugResponse> settingsHandler(DebugRequest req, DebugContext ctx) async {
  final path = req.path;

  switch (path) {
    case '/settings/route_final':
      if (req.method != 'PUT') throw _methodNotAllowed(req.method, path);
      return _putRouteFinal(req, ctx);

    case '/settings/node_sort':
      if (req.method == 'GET') return _getNodeSort();
      if (req.method == 'PUT') return _putNodeSort(req);
      throw _methodNotAllowed(req.method, path);

    case '/settings/enabled_groups':
      if (req.method == 'GET') return _getEnabledGroups();
      if (req.method == 'PUT') return _putEnabledGroups(req, ctx);
      throw _methodNotAllowed(req.method, path);

    case '/settings/vpn_mode':
      if (req.method == 'GET') return _getVpnMode();
      if (req.method == 'PUT') return _putVpnMode(req, ctx);
      throw _methodNotAllowed(req.method, path);

    case '/settings/dns_options/servers':
      if (req.method != 'PUT') throw _methodNotAllowed(req.method, path);
      return _putDnsServers(req, ctx);

    case '/settings/dns_options/rules':
      if (req.method != 'PUT') throw _methodNotAllowed(req.method, path);
      return _putDnsRules(req, ctx);

    case '/settings/rebuild-config':
      if (req.method != 'POST') throw _methodNotAllowed(req.method, path);
      return _rebuildConfig(ctx);

    case '/settings/config_locked':
      if (req.method != 'PUT') throw _methodNotAllowed(req.method, path);
      return _putConfigLocked(req);

    case '/settings/core_logs_enabled':
      if (req.method == 'GET') return _getCoreLogsEnabled();
      if (req.method == 'PUT') return _putCoreLogsEnabled(req);
      throw _methodNotAllowed(req.method, path);

    case '/settings/core_logs_verbose':
      if (req.method == 'GET') return _getCoreLogsVerbose();
      if (req.method == 'PUT') return _putCoreLogsVerbose(req);
      throw _methodNotAllowed(req.method, path);

    case '/settings/node_budget':
      if (req.method == 'GET') return _getNodeBudget();
      if (req.method == 'PUT') return _putNodeBudget(req);
      throw _methodNotAllowed(req.method, path);

    case '/settings/ping_options':
      if (req.method == 'GET') return _getPingOptions();
      if (req.method == 'PUT') return _putPingOptions(req, ctx);
      throw _methodNotAllowed(req.method, path);

    case '/settings/tun_apps':
      if (req.method == 'GET') return _getTunApps();
      if (req.method == 'PUT') return _putTunApps(req, ctx);
      throw _methodNotAllowed(req.method, path);

    case '/settings/mtu':
      if (req.method == 'GET') return getMtu(ctx);
      if (req.method == 'PUT') return putMtu(req, ctx);
      throw _methodNotAllowed(req.method, path);

    case '/settings/vpn/allow_bypass':
      if (req.method == 'GET') return _getAllowBypass();
      if (req.method == 'PUT') return _putAllowBypass(req);
      throw _methodNotAllowed(req.method, path);

    case '/settings/vpn/keep_on_exit':
      if (req.method == 'GET') return _getKeepOnExit();
      if (req.method == 'PUT') return _putKeepOnExit(req);
      throw _methodNotAllowed(req.method, path);

    case '/settings/vpn/background_mode':
      if (req.method == 'GET') return _getBackgroundMode();
      if (req.method == 'PUT') return _putBackgroundMode(req);
      throw _methodNotAllowed(req.method, path);
  }

  // /settings/ping_options/groups/{tag}
  if (path.startsWith('/settings/ping_options/groups/')) {
    final tag =
        path.substring('/settings/ping_options/groups/'.length);
    if (tag.isEmpty || tag.contains('/')) {
      throw NotFound('settings path: $path');
    }
    return switch (req.method) {
      'GET' => _getGroupPing(tag),
      'PUT' => _putGroupPing(tag, req, ctx),
      'DELETE' => _deleteGroupPing(tag, ctx),
      _ => throw _methodNotAllowed(req.method, path),
    };
  }

  // /settings/vars/{key}
  if (path.startsWith('/settings/vars/')) {
    final key = path.substring('/settings/vars/'.length);
    if (key.isEmpty || key.contains('/')) {
      throw NotFound('settings path: $path');
    }
    return switch (req.method) {
      'PUT' => _putVar(key, req, ctx),
      'DELETE' => _deleteVar(key, req, ctx),
      _ => throw _methodNotAllowed(req.method, path),
    };
  }

  throw NotFound('settings path: $path');
}

BadRequest _methodNotAllowed(String method, String path) =>
    BadRequest('method $method not allowed on $path');

// ---------------------------------------------------------------------------
// route_final
// ---------------------------------------------------------------------------

Future<DebugResponse> _putRouteFinal(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'outbound'});
  final outbound = fieldString(body, 'outbound');
  if (outbound == null) {
    throw const BadRequest('field "outbound" required (empty string allowed)');
  }
  await SettingsStorage.saveRouteFinal(outbound);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'settings-route-final',
    'outbound': outbound,
    ...extras,
  });
}

// ---------------------------------------------------------------------------
// §163/§047 — top-level настройки без vars-доступа (нужен типизированный роут).
// ---------------------------------------------------------------------------

/// `GET /settings/node_sort` → `{"mode": str, "order": [str]}`.
Future<DebugResponse> _getNodeSort() async {
  final s = await SettingsStorage.getNodeSort();
  return JsonResponse({'ok': true, 'mode': s.mode, 'order': s.order});
}

/// `PUT /settings/node_sort` body `{"mode": str, "order"?: [str]}`. Режим
/// сортировки нод ([nodeSortModes]) + ручной порядок (для manual). Чужой режим
/// — 400; уже сохранённый принимается: ответ `GET` можно отправить обратно.
/// UI-only (не config-significant).
Future<DebugResponse> _putNodeSort(DebugRequest req) async {
  final body = strictBody(req, const {'mode', 'order'}, ignored: const {'ok'});
  final mode = fieldString(body, 'mode');
  if (mode == null) throw const BadRequest('field "mode" (string) required');
  if (!isNodeSortMode(mode) &&
      mode != (await SettingsStorage.getNodeSort()).mode) {
    throw BadRequest('mode must be one of: ${listedValuesText(nodeSortModes)}');
  }
  final order = fieldStringList(body, 'order') ?? const <String>[];
  await SettingsStorage.setNodeSort(mode, order);
  return JsonResponse({'ok': true, 'action': 'settings-node-sort', 'mode': mode, 'order_count': order.length});
}

/// `GET /settings/enabled_groups` → `{"groups": [str]}`.
Future<DebugResponse> _getEnabledGroups() async {
  final g = await SettingsStorage.getEnabledGroups();
  return JsonResponse({'ok': true, 'groups': g.toList()});
}

/// `PUT /settings/enabled_groups` body `{"groups": [str]}`. Членство preset-групп
/// в selector'е. Config-significant → `?rebuild=true` пересобирает конфиг.
Future<DebugResponse> _putEnabledGroups(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'groups'}, ignored: const {'ok'});
  final groups = fieldStringList(body, 'groups');
  if (groups == null) throw const BadRequest('field "groups" (string array) required');
  await SettingsStorage.saveEnabledGroups(groups.toSet());
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({'ok': true, 'action': 'settings-enabled-groups', 'count': groups.length, ...extras});
}

/// `GET /settings/vpn_mode` → текущий VpnModeConfig.
Future<DebugResponse> _getVpnMode() async {
  final m = await SettingsStorage.getVpnMode();
  return JsonResponse({'ok': true, 'vpn_mode': m.toJson()});
}

/// Имена полей `vpn_mode` в ответе → имена в `PUT`: принимаются оба.
const _vpnModeAliases = {
  'proxy_auth_enabled': 'proxy_auth',
  'proxy_username': 'proxy_user',
  'proxy_password': 'proxy_pass',
};

Map<String, dynamic> _vpnModeBody(DebugRequest req) {
  final body = strictBody(
    req,
    const {
      'mode',
      'proxy_protocol',
      'proxy_port',
      'proxy_listen',
      'proxy_auth',
      'proxy_user',
      'proxy_pass',
      'system_proxy_enabled',
      'proxy_auth_enabled',
      'proxy_username',
      'proxy_password',
    },
    notes: const {
      'vpn_mode': 'send the fields of "vpn_mode" at the top level',
    },
  );
  for (final MapEntry(key: shown, value: name) in _vpnModeAliases.entries) {
    if (!body.containsKey(shown)) continue;
    if (body.containsKey(name)) {
      throw BadRequest('"$name" and "$shown" are the same field, send one');
    }
    body[name] = body.remove(shown);
  }
  return body;
}

/// `PUT /settings/vpn_mode` body — частичное обновление (copyWith поверх
/// текущего): `mode`/`proxy_protocol`/`proxy_port`/`proxy_listen`/`proxy_auth`/
/// `proxy_user`/`proxy_pass`/`system_proxy_enabled` (§629). Config-significant (меняет inbounds) → `?rebuild=true`.
Future<DebugResponse> _putVpnMode(DebugRequest req, DebugContext ctx) async {
  final body = _vpnModeBody(req);
  final cur = await SettingsStorage.getVpnMode();
  final mode = fieldString(body, 'mode');
  if (mode != null && !VpnModeConfig.isValidMode(mode)) {
    throw BadRequest(
        'mode must be one of: ${listedValuesText(VpnModeConfig.modes)}');
  }
  final listen = fieldString(body, 'proxy_listen');
  if (listen != null && !VpnModeConfig.isValidListenAddr(listen)) {
    throw BadRequest('invalid "proxy_listen" (IPv4 required): $listen');
  }
  // §292 — порт/протокол валидируются на модели (тот же инвариант, что UI),
  // иначе мусорный proxy_port/proxy_protocol доходит до sing-box inbounds.
  final port = fieldInt(body, 'proxy_port');
  if (port != null && !VpnModeConfig.isValidPort(port)) {
    throw BadRequest('invalid "proxy_port" (1024..65535 required): $port');
  }
  final protocol = fieldString(body, 'proxy_protocol');
  if (protocol != null && !VpnModeConfig.isValidProtocol(protocol)) {
    throw BadRequest(
        'invalid "proxy_protocol" (mixed|http|socks required): $protocol');
  }
  final requested = cur.copyWith(
    mode: mode,
    proxyProtocol: protocol,
    proxyPort: port,
    proxyListen: listen,
    proxyAuthEnabled: fieldBool(body, 'proxy_auth'),
    proxyUsername: fieldString(body, 'proxy_user'),
    proxyPassword: fieldString(body, 'proxy_pass'),
    systemProxyEnabled: fieldBool(body, 'system_proxy_enabled'),
  );
  // §293 — через фасад: несёт 3 инварианта (password-gen / auth-force /
  // setNativeHasTun-зеркало), которые раньше Debug пропускал → PUT mode=proxy
  // оставлял native has_tun устаревшим. Возвращает resolved config (пароль мог
  // сгенериться).
  final next = await VpnSettingsFacade.applyVpnMode(requested);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({'ok': true, 'action': 'settings-vpn-mode', 'vpn_mode': next.toJson(), ...extras});
}

// ---------------------------------------------------------------------------
// vars/{key}
// ---------------------------------------------------------------------------

/// Ключи, которые API не вправе перезаписать. Иначе пользователь
/// может заблокировать себе доступ (`debug_token`/`debug_enabled`/`debug_port`).
const Set<String> _varBlocklist = {
  'debug_token',
  'debug_enabled',
  'debug_port',
};

// §279 — per-key side-effect registry: ключи, чья запись обязана пройти через
// владеющий сервис (прецедент §275 — мутации только через владельца), а не
// голый setVar (иначе сторадж и живое состояние расходятся до рестарта).
// Generic-путь остаётся generic для остальных ключей.
final _varPutHooks = <String, Future<void> Function(String value)>{
  'app_language': (value) async {
    if (!SettingsStorage.appLanguageValues.contains(value)) {
      // §607 — список из того же множества, что проверка (с §452 там и zh).
      throw BadRequest('app_language must be one of: '
          '${SettingsStorage.appLanguageValues.map((v) => '"$v"').join(', ')}');
    }
    await LocaleController.I.set(value);
  },
};

final _varDeleteHooks = <String, Future<void> Function()>{
  // DELETE = сброс к дефолту через тот же пайплайн (ключ остаётся с 'system').
  'app_language': () => LocaleController.I.set('system'),
};

/// У переменной шаблона с закрытым списком годны только его значения: чужое
/// сборка отдаёт ядру как есть. Список тот же, что на экране настроек.
Future<void> _checkListedValue(String key, String value) async {
  final decl = (await TemplateLoader.load()).globalVar(key);
  if (decl == null || decl.acceptsValue(value)) return;
  throw BadRequest(
      '$key must be one of: ${listedValuesText(decl.optionValues)}');
}

Future<DebugResponse> _putVar(String key, DebugRequest req, DebugContext ctx) async {
  if (_varBlocklist.contains(key)) {
    throw Conflict('var "$key" is managed via App Settings UI only');
  }
  final body = strictBody(req, const {'value'});
  final sent = fieldString(body, 'value');
  if (sent == null) {
    throw const BadRequest('field "value" required (string)');
  }
  // 815 — прежние имена стека принимаются, в ответе — то, что записано.
  final value = key == kTunStackVar ? canonicalTunStack(sent) : sent;
  await _checkListedValue(key, value);
  final hook = _varPutHooks[key];
  if (hook != null) {
    await hook(value);
  } else {
    await SettingsStorage.setVar(key, value);
  }
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'settings-var-put',
    'key': key,
    'value': value,
    ...extras,
  });
}

Future<DebugResponse> _deleteVar(String key, DebugRequest req, DebugContext ctx) async {
  if (_varBlocklist.contains(key)) {
    throw Conflict('var "$key" is managed via App Settings UI only');
  }
  final hook = _varDeleteHooks[key]; // §279 — side-effect registry
  if (hook != null) {
    await hook();
  } else {
    await SettingsStorage.removeVar(key);
  }
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'settings-var-delete',
    'key': key,
    ...extras,
  });
}

// ---------------------------------------------------------------------------
// dns_options
// ---------------------------------------------------------------------------

/// Образец записи DNS-сервера для текста 400.
const String _dnsServerRecordSample =
    '{"kind":"user","tag":"my-dns","enabled":true,"body":{"type":"udp","server":"1.1.1.1"}}';

/// Образец записи DNS-правила для текста 400.
const String _dnsRuleRecordSample =
    '{"kind":"user","name":"corp","enabled":true,"body":{"domain_suffix":[".corp"],"server":"my-dns"}}';

/// Поля записей DNS по виду. Кодек читает хранение терпимо и незнакомый ключ
/// пропускает, поэтому вход API сверяется здесь.
const _dnsServerFields = {
  'user': {'kind', 'tag', 'enabled', 'body', 'description'},
  'preset': {'kind', 'ref', 'tag', 'enabled', 'description'},
  'template': {'kind', 'tag', 'enabled', 'vars', 'description'},
};
const _dnsRuleFields = {
  'user': {'kind', 'name', 'enabled', 'body'},
  'srs': {'kind', 'name', 'id', 'srsUrl', 'server', 'rule', 'body', 'enabled'},
  'preset': {'kind', 'ref', 'enabled'},
  'template': {'kind', 'name', 'enabled'},
};

/// Записи `dns.<key>[]` хранения: их берут из `/state/storage` и отправляют
/// обратно, поэтому такая запись не сверяется — в ней мог остаться ключ прежней
/// версии.
Future<List<Object?>> _storedDns(String key) async {
  final dns = (await SettingsStorage.exportRaw())['dns'];
  final list = dns is Map ? dns[key] : null;
  return list is List ? list : const [];
}

bool _isStored(List<Object?> stored, Object? record) =>
    stored.any((s) => const DeepCollectionEquality().equals(s, record));

/// §439 §3.4 — ключ формы 2.23.2 в записи 1.0 → 400. Кодек записей незнакомые
/// ключи пропускает, и template-сервер с `varValues` лёг бы без значений
/// переменных при ответе 200, а preset-правило с `presetId` получило бы 400 без
/// названия поля.
void _rejectLegacyDnsKeys(
  Map<dynamic, dynamic> record,
  List<String> legacyKeys,
  String sample,
  String kinds,
) {
  for (final key in legacyKeys) {
    if (record.containsKey(key)) {
      throw BadRequest('"$key" is the 2.23.2 storage form; expected a record '
          'like $sample ($kinds)');
    }
  }
}

/// §439 §3.4 — `{"servers": [<запись dns.servers[] 1.0>]}`: `kind`
/// `user|preset|template`, тег сервера — поле записи, у `preset` — `ref`
/// `<preset_id>:<tag>`. Каждая запись читается кодеком записей хранения;
/// нечитаемая (в том числе форма 2.23.2 `kind: inline` и снимок без `kind`) —
/// 400 с образцом формы записи.
Future<DebugResponse> _putDnsServers(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'servers'});
  if (!body.containsKey('servers')) {
    throw const BadRequest('field "servers" required (list of dns-server objects)');
  }
  final raw = body['servers'];
  if (raw is! List) {
    throw const BadRequest('field "servers" must be array');
  }
  final stored = await _storedDns('servers');
  final servers = <DnsServerRef>[];
  for (final (i, s) in raw.indexed) {
    if (s is! Map) {
      throw const BadRequest('each servers[i] must be an object');
    }
    // `vars` записи 1.0 — `varValues` формы 2.23.2.
    _rejectLegacyDnsKeys(s, const ['varValues'], _dnsServerRecordSample,
        'kind user|preset|template');
    final read = dnsServerFromRecord(s.cast<String, dynamic>());
    final server = read.value;
    if (server == null) {
      throw BadRequest('${read.dropped}; expected a record like '
          '$_dnsServerRecordSample (kind user|preset|template)');
    }
    if (!_isStored(stored, s)) {
      checkFields(s, _dnsServerFields[s['kind']]!, at: 'servers[$i]');
      final b = s['body'];
      if (b is Map && b.containsKey('tag') && b['tag'] != s['tag']) {
        throw BadRequest('field "servers[$i].body.tag" is not read; '
            'the server tag is "servers[$i].tag"');
      }
      if (server is DnsServerTemplate) {
        await _checkDnsServerVars(server, stored, at: 'servers[$i]');
      }
    }
    servers.add(server);
  }
  await SettingsStorage.saveDnsServers(servers);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'settings-dns-servers',
    'count': servers.length,
    ...extras,
  });
}

/// Переменные template-сервера с закрытым списком: чужое значение — 400. Уже
/// сохранённое у сервера с этим тегом не сверяется.
Future<void> _checkDnsServerVars(
  DnsServerTemplate server,
  List<Object?> stored, {
  required String at,
}) async {
  final template = await TemplateLoader.load();
  final had = stored
      .whereType<Map>()
      .where((s) => s['kind'] == 'template' && s['tag'] == server.tag)
      .firstOrNull?['vars'];
  for (final MapEntry(:key, :value) in server.varValues.entries) {
    final decl = dnsServerVarDecl(template, server.tag, key);
    if (recordValueFits(decl, value)) continue;
    if (had is Map && had[key] == value) continue;
    throw BadRequest('$at.vars.$key must be one of: '
        '${listedValuesText(decl!.optionValues)}');
  }
}

Future<DebugResponse> _putDnsRules(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'rules'});
  // §439 §3.4 — `{"rules": [<запись dns.rules[] 1.0>, …]}`: `kind`
  // `user|preset|srs|template`, читает кодек записей хранения. Форма 2.23.2
  // (`kind: inline`, `presetId`) и строка `rules_json` — 400.
  final arr = body['rules'];
  if (arr is! List) {
    throw const BadRequest('field "rules" required (array of dns rule records)');
  }
  final stored = await _storedDns('rules');
  final rules = <DnsRuleRef>[];
  for (final (i, r) in arr.indexed) {
    if (r is! Map) {
      throw const BadRequest('each rules[i] must be an object');
    }
    // `ref` записи 1.0 — `presetId` формы 2.23.2.
    _rejectLegacyDnsKeys(r, const ['presetId'], _dnsRuleRecordSample,
        'kind user|preset|srs|template');
    final read = dnsRuleFromRecord(r.cast<String, dynamic>());
    final rule = read.value;
    if (rule == null) {
      throw BadRequest('${read.dropped}; expected a record like '
          '$_dnsRuleRecordSample (kind user|preset|srs|template)');
    }
    if (!_isStored(stored, r)) {
      checkFields(r, _dnsRuleFields[r['kind']]!, at: 'rules[$i]');
      // §593 — `enabled` записи пресета не читается.
      if (r['kind'] == 'preset' && r['enabled'] == false) {
        throw BadRequest('field "rules[$i].enabled" is not read for a preset '
            'record: its DNS is turned off by the preset variable "dns_enable"');
      }
    }
    rules.add(rule);
  }
  await SettingsStorage.saveDnsRulesList(rules);
  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'settings-dns-rules',
    'count': rules.length,
    ...extras,
  });
}

// ---------------------------------------------------------------------------
// config_locked (§037) — toggle auto-rebuild lock
// ---------------------------------------------------------------------------

/// `PUT /settings/config_locked` — body `{"locked": true|false}`. Когда
/// `true`, `SubscriptionController.generateConfig()` возвращает null
/// silently → UI-driven rebuild'ы не перетирают config записанный через
/// `PUT /config`. Default — `false` (обычный flow).
Future<DebugResponse> _putConfigLocked(DebugRequest req) async {
  final body = strictBody(req, const {'locked'});
  final value = body['locked'];
  if (value is! bool) {
    throw const BadRequest('body must be {"locked": true|false}');
  }
  await SettingsStorage.setConfigLockedForDebug(value);
  return JsonResponse({
    'ok': true,
    'action': 'settings-config-locked',
    'locked': value,
  });
}

// ---------------------------------------------------------------------------
// core_logs_enabled (§043) — toggle sing-box log forwarding в AppLog/core.
// Storage хранится в SharedPreferences (`boxvpn_boot.core_logs_enabled`)
// потому что `BoxApplication.initialize` читает его до старта Flutter engine
// (через `BootReceiver.isCoreLogsEnabled`). Доступ через MethodChannel.
//
// Применяется ТОЛЬКО при полном рестарте процесса — `Libbox.setup` с флагом
// `debug` вызывается один раз за жизнь процесса (см. `BoxApplication.kt`,
// гард `if (initialized) return`). Stop/start VPN не помогает: service
// пересоздаётся, но Application/libbox остаются. Caller должен убить процесс
// (force-stop через системные настройки, либо UI-кнопка Quit, которая зовёт
// MethodChannel `quitApp` → `Process.killProcess` + `exitProcess(0)`).
// ---------------------------------------------------------------------------

Future<DebugResponse> _getCoreLogsEnabled() async {
  // §189 — из JSON-зеркала native_prefs (истина).
  final enabled =
      await SettingsStorage.getNativeBool(NativePrefsKeys.coreLogsEnabled);
  return JsonResponse({'enabled': enabled});
}

Future<DebugResponse> _putCoreLogsEnabled(DebugRequest req) async {
  final body = strictBody(req, const {'enabled'});
  final value = body['enabled'];
  if (value is! bool) {
    throw const BadRequest('body must be {"enabled": true|false}');
  }
  // §189 — через NativePrefs (JSON + зеркало; не эфемерно при sync).
  await SettingsStorage.setNativeBool(NativePrefsKeys.coreLogsEnabled, value);
  return JsonResponse({
    'ok': true,
    'action': 'settings-core-logs-enabled',
    'enabled': value,
    'note':
        'saved; force-stop & reopen the app to apply (Libbox.setup is '
        'one-shot per process — stop/start VPN does NOT re-apply)',
  });
}

// ---------------------------------------------------------------------------
// core_logs_verbose (§345) — live-снятие TRACE/DEBUG-фильтра. В отличие от
// core_logs_enabled применяется мгновенно (volatile в BoxService); при
// выключенном core_logs_enabled бессилен — ядро не форвардит логи вообще.
// ---------------------------------------------------------------------------

Future<DebugResponse> _getCoreLogsVerbose() async {
  final enabled =
      await SettingsStorage.getNativeBool(NativePrefsKeys.coreLogsVerbose);
  return JsonResponse({'enabled': enabled});
}

Future<DebugResponse> _putCoreLogsVerbose(DebugRequest req) async {
  final body = strictBody(req, const {'enabled'});
  final value = body['enabled'];
  if (value is! bool) {
    throw const BadRequest('body must be {"enabled": true|false}');
  }
  await SettingsStorage.setNativeBool(NativePrefsKeys.coreLogsVerbose, value);
  return JsonResponse({
    'ok': true,
    'action': 'settings-core-logs-verbose',
    'enabled': value,
    'note': 'applies immediately (no VPN restart); '
        'no effect while core_logs_enabled is off',
  });
}

// ---------------------------------------------------------------------------
// node_budget — общий лимит узлов приложения.
// ---------------------------------------------------------------------------

/// `GET /settings/node_budget` → `{"value": int, "default": int, "min": int}`.
Future<DebugResponse> _getNodeBudget() async {
  final v = await SettingsStorage.getNodeBudget();
  return JsonResponse({
    'ok': true,
    'value': v,
    'default': SettingsStorage.nodeBudgetDefault,
    'min': SettingsStorage.nodeBudgetMin,
  });
}

/// `PUT /settings/node_budget` body `{"value": int|null}`: `null` снимает
/// ключ (= дефолт), ниже минимума → минимум. Подписки перерезаются из кэша
/// тела контроллером подписок (слушает значение бюджета).
Future<DebugResponse> _putNodeBudget(DebugRequest req) async {
  final body = strictBody(req, const {'value'}, ignored: const {'ok', 'default', 'min'});
  if (!body.containsKey('value')) {
    throw const BadRequest('field "value" (number or null) required');
  }
  final raw = body['value'];
  if (raw != null && raw is! num) {
    throw const BadRequest('field "value" must be number or null');
  }
  await SettingsStorage.setNodeBudget((raw as num?)?.toInt());
  final v = await SettingsStorage.getNodeBudget();
  return JsonResponse(
      {'ok': true, 'action': 'settings-node-budget', 'value': v});
}

// ---------------------------------------------------------------------------
// ping_options (§040) — global + per-group test settings.
// ---------------------------------------------------------------------------

/// `GET /settings/ping_options` — full structure (`{url?, timeout_ms?, groups?}`).
/// Empty map если не set'нуто (caller fall-through на template default).
Future<DebugResponse> _getPingOptions() async {
  final opts = await SettingsStorage.getPingOptions();
  return JsonResponse(opts);
}

const _pingFields = {'url', 'timeout_ms', 'presets', 'groups', 'concurrency'};

void _checkPingItem(Object? v, Set<String> known, String at) {
  if (v is! Map) throw BadRequest('field "$at" must be object');
  checkFields(v, known, at: at);
}

/// `PUT /settings/ping_options` — overwrite целиком. Body: `{url?, timeout_ms?,
/// groups?}`. Caller передаёт final shape; ничего не мержится.
Future<DebugResponse> _putPingOptions(
    DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, _pingFields);
  // Минимальная валидация — структуры, не URL'ов (sing-box сам не валидирует
  // а delay-call'ом упадёт если URL невалиден).
  if (body.containsKey('url') && body['url'] is! String) {
    throw const BadRequest('field "url" must be string if present');
  }
  if (body.containsKey('timeout_ms') && body['timeout_ms'] is! num) {
    throw const BadRequest('field "timeout_ms" must be number if present');
  }
  if (body.containsKey('groups') && body['groups'] is! Map) {
    throw const BadRequest('field "groups" must be object if present');
  }
  // §713 — параллельность проверки серверов; диапазон приводит читатель.
  if (body.containsKey('concurrency') && body['concurrency'] is! num) {
    throw const BadRequest('field "concurrency" must be number if present');
  }
  // Запись заменяет настройки целиком: ключ, которого никто не читает, стёр бы
  // прежнее значение.
  final stored = await SettingsStorage.getPingOptions();
  if (!isShown([stored], 'groups', body['groups'])) {
    for (final e in (body['groups'] as Map? ?? const {}).entries) {
      _checkPingItem(e.value, const {'url', 'timeout_ms'}, 'groups.${e.key}');
    }
  }
  final presets = body['presets'];
  if (presets != null && !isShown([stored], 'presets', presets)) {
    if (presets is! List) {
      throw const BadRequest('field "presets" must be array if present');
    }
    for (final (i, p) in presets.indexed) {
      _checkPingItem(p, const {'id', 'name', 'url'}, 'presets[$i]');
    }
  }
  await SettingsStorage.savePingOptions(body);
  await _reloadHomePingOptions(ctx);
  return JsonResponse({
    'ok': true,
    'action': 'settings-ping-options',
    'url': body['url'],
    'timeout_ms': body['timeout_ms'],
    'groups_count': (body['groups'] is Map) ? (body['groups'] as Map).length : 0,
  });
}

/// `GET /settings/ping_options/groups/{tag}` — override этой группы или 404.
Future<DebugResponse> _getGroupPing(String tag) async {
  final opts = await SettingsStorage.getPingOptions();
  final groups = opts['groups'];
  if (groups is! Map<String, dynamic> || !groups.containsKey(tag)) {
    throw NotFound('group_ping: $tag');
  }
  return JsonResponse(groups[tag] as Map<String, dynamic>);
}

/// `PUT /settings/ping_options/groups/{tag}` — body `{url?, timeout_ms?}`.
/// Минимум одно поле должно быть. Read-modify-write через `setGroupPing`.
Future<DebugResponse> _putGroupPing(
    String tag, DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'url', 'timeout_ms'});
  String? url;
  int? timeoutMs;
  if (body.containsKey('url')) {
    final v = body['url'];
    if (v is! String) throw const BadRequest('field "url" must be string');
    url = v;
  }
  if (body.containsKey('timeout_ms')) {
    final v = body['timeout_ms'];
    if (v is! num) throw const BadRequest('field "timeout_ms" must be number');
    timeoutMs = v.toInt();
  }
  if (url == null && timeoutMs == null) {
    throw const BadRequest('at least one of "url" / "timeout_ms" required');
  }
  await SettingsStorage.setGroupPing(tag, url: url, timeoutMs: timeoutMs);
  await _reloadHomePingOptions(ctx);
  return JsonResponse({
    'ok': true,
    'action': 'settings-ping-options-group-put',
    'group': tag,
    'url': ?url,
    'timeout_ms': ?timeoutMs,
  });
}

/// `DELETE /settings/ping_options/groups/{tag}` — снять override этой группы.
Future<DebugResponse> _deleteGroupPing(String tag, DebugContext ctx) async {
  await SettingsStorage.clearGroupPing(tag);
  await _reloadHomePingOptions(ctx);
  return JsonResponse({
    'ok': true,
    'action': 'settings-ping-options-group-delete',
    'group': tag,
  });
}

/// HomeController должен перечитать ping_options после write через Debug API
/// — иначе in-memory cache отстаёт. Если controller не registered (early
/// startup) — silently skip; нечего refreshing.
Future<void> _reloadHomePingOptions(DebugContext ctx) async {
  try {
    final home = ctx.registry.home;
    if (home != null) await home.reloadPingOptions();
  } catch (_) {
    // не критично — следующий ping/urltest'оф dialog refresh'нёт
  }
}

// ---------------------------------------------------------------------------
// rebuild-config alias
// ---------------------------------------------------------------------------

Future<DebugResponse> _rebuildConfig(DebugContext ctx) async {
  // §037: явный 409 если lock включён.
  if (await SettingsStorage.getConfigLockedForDebug()) {
    throw const Conflict(
      'config_locked_for_debug=true — rebuild blocked. '
      'PUT /settings/config_locked {"locked":false} to unlock first.',
    );
  }
  final sub = ctx.requireSub();
  final home = ctx.requireHome();
  final json = await sub.generateConfig();
  if (json == null) {
    throw UpstreamError(
        'generate failed: ${sub.lastError?.renderEn() ?? ''}');
  }
  final saved = await home.saveParsedConfig(json);
  if (!saved) {
    throw const UpstreamError('saveParsedConfig returned false');
  }
  return JsonResponse({
    'ok': true,
    'action': 'settings-rebuild-config',
    'config_bytes': json.length,
  });
}

// ─── §046: tun_apps ─────────────────────────────────────────────────────────

Future<DebugResponse> _getTunApps() async {
  final cfg = await SettingsStorage.getTunApps();
  return JsonResponse(cfg.toJson());
}

/// `PUT /settings/tun_apps` — overwrite shape целиком.
/// Body: `{"mode":"off|allow|deny", "packages":["pkg1","pkg2",...]}`.
/// Дубликаты в `packages` schлопываются (idempotent). Невалидные fields → 400.
///
/// Изменения требуют **full VPN restart** для apply (Android tun creates только
/// при `establish()`). Response включает `rebuild_needed: true` как hint клиенту
/// что нужно вызвать `POST /action/rebuild-config` + restart VPN.
Future<DebugResponse> _putTunApps(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'mode', 'packages'});

  final mode = body['mode'];
  // §293 — валидатор на модели (единый источник с storage-сеттером).
  if (mode is! String || !TunAppsConfig.isValidMode(mode)) {
    throw const BadRequest('field "mode" must be one of: off|allow|deny');
  }

  final pkgsRaw = body['packages'];
  if (pkgsRaw is! List) {
    throw const BadRequest('field "packages" must be array of strings');
  }
  // §606 — дедуп ЗДЕСЬ, до ответа: хранилище пишет уникальные имена, и
  // `count` по сырому списку расходился с сохранённым.
  final pkgs = <String>{};
  // Sing-box внутри Android передаёт package в getPackageInfo — там
  // допускается широкий range символов. Отбрасываем явно невалидное:
  // пустые строки + что-то совсем не похожее на package (`/`, whitespace).
  final pkgRe = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)*$');
  for (final p in pkgsRaw) {
    if (p is! String) {
      throw BadRequest('packages[] must be strings; got ${p.runtimeType}');
    }
    final t = p.trim();
    if (t.isEmpty) continue;
    if (!pkgRe.hasMatch(t)) {
      throw BadRequest('invalid package name: $t');
    }
    pkgs.add(t);
  }

  final cfg = TunAppsConfig(mode: mode, packages: pkgs.toList());
  await SettingsStorage.setTunApps(cfg);

  final extras = await maybeRebuild(req, ctx);
  return JsonResponse({
    'ok': true,
    'action': 'settings-tun-apps',
    'mode': mode,
    'count': pkgs.length,
    'rebuild_needed': true,
    ...extras,
  });
}

// ─── §052: VPN Settings → System tab toggles ────────────────────────────────
// Storage / apply семантика — native (SharedPreferences), не lxbox_settings.json.
// Apply timing: allow_bypass / background_mode → next openTun (start/reload);
// keep_on_exit → effect at app exit (нет live reload).

Future<DebugResponse> _getAllowBypass() async {
  final v = await SettingsStorage.getNativeBool(NativePrefsKeys.allowBypass);
  return JsonResponse({'enabled': v});
}

Future<DebugResponse> _putAllowBypass(DebugRequest req) async {
  final body = strictBody(req, const {'enabled'});
  final value = body['enabled'];
  if (value is! bool) {
    throw const BadRequest('body must be {"enabled": true|false}');
  }
  await SettingsStorage.setNativeBool(NativePrefsKeys.allowBypass, value);
  return JsonResponse({
    'ok': true,
    'action': 'settings-vpn-allow-bypass',
    'enabled': value,
    'note': 'reload VPN to apply (allowBypass set at next establish())',
  });
}

Future<DebugResponse> _getKeepOnExit() async {
  final v = await SettingsStorage.getNativeBool(NativePrefsKeys.keepOnExit);
  return JsonResponse({'enabled': v});
}

Future<DebugResponse> _putKeepOnExit(DebugRequest req) async {
  final body = strictBody(req, const {'enabled'});
  final value = body['enabled'];
  if (value is! bool) {
    throw const BadRequest('body must be {"enabled": true|false}');
  }
  await SettingsStorage.setNativeBool(NativePrefsKeys.keepOnExit, value);
  return JsonResponse({
    'ok': true,
    'action': 'settings-vpn-keep-on-exit',
    'enabled': value,
  });
}

Future<DebugResponse> _getBackgroundMode() async {
  final m = await SettingsStorage.getNativeBackgroundMode();
  return JsonResponse({'mode': BackgroundMode.fromNative(m).wireValue});
}

Future<DebugResponse> _putBackgroundMode(DebugRequest req) async {
  final body = strictBody(req, const {'mode'});
  final raw = body['mode'];
  if (raw is! String) {
    throw const BadRequest('body must be {"mode": "never"|"lazy"|"always"}');
  }
  // §293 — валидатор на enum (единый источник; fromNative молча fallback'ит,
  // а write-путь обязан отвергать мусор).
  if (!BackgroundMode.isValid(raw)) {
    throw BadRequest('mode must be one of: never|lazy|always (got "$raw")');
  }
  final mode = BackgroundMode.fromNative(raw);
  await SettingsStorage.setNativeBackgroundMode(mode.wireValue);
  return JsonResponse({
    'ok': true,
    'action': 'settings-vpn-background-mode',
    'mode': mode.wireValue,
    'note': 'applied on next VPN connect',
  });
}
