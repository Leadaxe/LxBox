/// Кодек записей `sources[]` контракта 1.0 для подписки, одиночного сервера
/// и папки с членами (§439 §1.2). Цепочка — `chain_record.dart`.
///
/// Запись = поля контракта (К) и рядом поля LxBox (L, ONE_NAMESPACE §1).
/// Кэш и производное не пишутся: `nodes[]` подписки живёт в `sub_cache/`,
/// узлы сервера и члена папки перечитываются из `origin.raw`. Член-группа
/// папки (`kind: auto`) — запись `codec/auto_group_record.dart`.
///
/// Чтение терпимо: форма нормализуется (ссылка строкой, `body` без
/// исходника, не тот тип скаляра), битое не бросает. Незнакомые ключи
/// попадают в [RecordRead.unknownKeys] путями (`fold`, `tag_policy.postfix`,
/// `identity.hash_device_model`); то, что прочитано не дословно (тег записи
/// разошёлся с текстом, отброшенный член папки или запись секции),
/// называется строкой в `notes`. Вызывающий решает, что из этого логировать.
library;

import 'dart:convert';

import '../../services/parser/body_decoder.dart';
import '../../services/parser/parse_all.dart';
import '../../services/parser/source_classify.dart';
import '../import_rule.dart';
import '../node_link.dart';
import '../node_spec.dart';
import '../tls_policy.dart';
import '../record_codec.dart' show RecordRead;
import '../core_reject_verdict.dart';
import '../server_list.dart';
import '../source_dialect.dart';
import '../subscription_meta.dart';
import 'auto_group_record.dart';
import 'node_link_record.dart';
import 'source_replace_record.dart';

const String kSourceKindSubscription = 'subscription';
const String kSourceKindServer = 'server';
const String kSourceKindFolder = 'folder';

/// Вид члена папки, чей текст не разобрался в узел.
const String kNodeKindUnsupported = 'unsupported';

/// `reason` неразобранного члена папки (та же строка, что у экспорта 438).
const String kMemberUnparsedReason =
    'the member text does not parse into a node';

// ─── запись ─────────────────────────────────────────────────────────────────

/// Источник LxBox → запись `sources[]`.
Map<String, dynamic> sourceToRecord(ServerList list) => switch (list) {
      SubscriptionServers() => _subscriptionToRecord(list),
      UserServer() => _serverToRecord(list),
      FolderServers() => _folderToRecord(list),
    };

Map<String, dynamic> _subscriptionToRecord(SubscriptionServers s) => {
      'kind': kSourceKindSubscription,
      'id': s.id,
      'name': s.name,
      'enabled': s.enabled,
      'url': s.url,
      if (s.tagPrefix.isNotEmpty) 'tag_policy': _tagPolicyToRecord(s.tagPrefix),
      if (s.identity != null) 'identity': s.identity!.toJson(),
      'update': {'interval_hours': s.updateIntervalHours},
      // §439 п. 10 — unix seconds; доли секунды TTL-очистке не нужны.
      if (s.disabledHashes.isNotEmpty)
        'disabled': {
          for (final e in s.disabledHashes.entries)
            e.key: e.value.millisecondsSinceEpoch ~/ 1000,
        },
      // Пишется и пустым: ключа нет — запись прежней версии ([networkNodes]).
      // Ни разу не скачанной подписке он не нужен.
      if (s.networkNodes case final known?
          when known.isNotEmpty || s.lastUpdated != null)
        'network_nodes': {
          for (final e in known.entries)
            e.key: e.value.millisecondsSinceEpoch ~/ 1000,
        },
      // Фича 478 / PARSING_PRINCIPLES §9.4 — вердикт ядра оверлеем тем же ключом, что и
      // `disabled`: рядом с отметкой выключения, симметрично в бэкапе (§221).
      if (s.nodeWarnings.isNotEmpty)
        'warnings': storedWarningsMapToJson(s.nodeWarnings),
      ..._detourLinkToRecord(s.detourPolicy),
      // Фича 565 фаза B — свёртка в группу (К, §74).
      if (s.replace != null) 'replace': sourceReplaceToRecord(s.replace!),
      // L — настройки LxBox.
      ..._detourPolicyToRecord(s.detourPolicy),
      ..._tlsToRecord(s.tls),
      // §565 / задача 570 — выбор члена групп ручного рода: сырой тег группы
      // → сырой тег члена. В бэкап не едет (lx_backup_slice, рантайм).
      if (s.groupDefaults.isNotEmpty)
        'group_defaults': Map<String, String>.of(s.groupDefaults),
      if (s.importRules.isNotEmpty)
        'import_rules': [for (final r in s.importRules) r.toJson()],
      if (!s.importRulesEnabled) 'import_rules_enabled': false,
      if (s.onUpdateAction != SubscriptionOnUpdateAction.rebuild)
        'on_update_action': s.onUpdateAction.name,
      // L — рантайм машины.
      if (s.meta != null) 'meta': s.meta!.toJson(),
      if (s.lastUpdated != null)
        'last_updated': s.lastUpdated!.toIso8601String(),
      if (s.lastUpdateAttempt != null)
        'last_update_attempt': s.lastUpdateAttempt!.toIso8601String(),
      if (s.lastUpdateStatus != UpdateStatus.never)
        'last_update_status': s.lastUpdateStatus.name,
      if (s.lastNodeCount != 0) 'last_node_count': s.lastNodeCount,
      if (s.totalNodeCount != 0) 'total_node_count': s.totalNodeCount,
      if (s.consecutiveFails != 0) 'consecutive_fails': s.consecutiveFails,
    };

/// §439 п. 1–2 — `tag` берётся из разобранного узла (у сервера из нескольких
/// узлов — первого), исходник пишется целиком. `name` (с §243 пуст) и
/// `origin` модели не пишутся.
Map<String, dynamic> _serverToRecord(UserServer u) {
  final parsedTag = _firstNodeTag(u.nodes, u.rawBody);
  // Узла нет — имя записи остаётся, каким было.
  final tag = parsedTag.isEmpty ? u.nameHint : parsedTag;
  return {
    'kind': kSourceKindServer,
    'id': u.id,
    if (tag.isNotEmpty) 'tag': tag,
    'enabled': u.enabled,
    // Фича 478 — вердикт ядра на ручном сервере: рядом с `enabled`.
    if (u.warnings.isNotEmpty) 'warnings': storedWarningsToJson(u.warnings),
    if (u.rawBody.isNotEmpty) 'origin': _originToRecord(u.rawBody, u.dialect),
    ..._detourLinkToRecord(u.detourPolicy),
    ..._handshakeDetourToRecord(u.handshakeDetour),
    'warp_profile': ?u.warpProfile,
    // §578/§656 — пишется только `true` и только новые ключи.
    ..._recordFlagsToRecord(u.skipTailscalePresets, u.allowLocal, u.allowLan,
        u.allowGateway, u.ownRoutes, u.directViaDetour, u.disableTaildropCommands,
        u.disableTaildropAutosave),
    // §707 (контракт 1.1.160) — имя каталога состояния лаунчера, как есть.
    if (u.stateDirId.isNotEmpty) 'state_dir_id': u.stateDirId,
    // L — настройки LxBox.
    ..._detourPolicyToRecord(u.detourPolicy),
    ..._tlsToRecord(u.tls),
    if (u.tagPrefix.isNotEmpty) 'tag_policy': _tagPolicyToRecord(u.tagPrefix),
  };
}

Map<String, dynamic> _folderToRecord(FolderServers f) => {
      'kind': kSourceKindFolder,
      'id': f.id,
      'name': f.name,
      'enabled': f.enabled,
      if (f.tagPrefix.isNotEmpty) 'tag_policy': _tagPolicyToRecord(f.tagPrefix),
      ..._detourLinkToRecord(f.detourPolicy),
      // Фича 565 фаза B — свёртка в группу (К, §74).
      if (f.replace != null) 'replace': sourceReplaceToRecord(f.replace!),
      // L — настройки LxBox.
      ..._detourPolicyToRecord(f.detourPolicy),
      ..._tlsToRecord(f.tls),
      if (f.pingUrl != null) 'ping_url': f.pingUrl,
      if (f.pingTimeoutMs != null) 'ping_timeout_ms': f.pingTimeoutMs,
      // L — момент создания: его отдаёт Debug API `/folders`.
      'created_at': f.createdAt.toIso8601String(),
      'nodes': [for (final m in f.members) _memberToRecord(m, f.id)],
    };

/// Член папки: разобранный — `server` с тегом узла, нет — `unsupported` с
/// причиной, группа — `auto`. Член с пустым текстом тоже пишется: хранение
/// его не теряет.
Map<String, dynamic> _memberToRecord(FolderMember m, String folderId) {
  final node = m.node;
  if (node is AutoSelectSpec) return autoGroupMemberToRecord(m, node, folderId);
  return {
    'kind': node == null ? kNodeKindUnsupported : kSourceKindServer,
    if (node != null && node.tag.isNotEmpty)
      'tag': node.tag
    else if (node == null && m.nameHint.isNotEmpty)
      'tag': m.nameHint,
    'enabled': m.enabled,
    // Фича 478 — вердикт ядра на члене папки: рядом с `enabled`.
    if (m.warnings.isNotEmpty) 'warnings': storedWarningsToJson(m.warnings),
    if (m.raw.isNotEmpty) 'origin': _originToRecord(m.raw, m.dialect),
    if (m.detour.isNotEmpty) 'detour': nodeLinkToRecord(m.detour),
    ..._handshakeDetourToRecord(m.handshakeDetour),
    'warp_profile': ?m.warpProfile,
    if (node == null) 'reason': kMemberUnparsedReason,
    // §578/§656 — пишется только `true` и только новые ключи.
    ..._recordFlagsToRecord(m.skipTailscalePresets, m.allowLocal, m.allowLan,
        m.allowGateway, m.ownRoutes, m.directViaDetour, m.disableTaildropCommands,
        m.disableTaildropAutosave),
    if (m.stateDirId.isNotEmpty) 'state_dir_id': m.stateDirId, // §707 1.1.160
    ..._tlsToRecord(m.tls),
  };
}

/// §656 (контракт 1.1.126) — поля записи узла: только `true`; старый ключ
/// `skip_presets` не пишется никогда.
Map<String, dynamic> _recordFlagsToRecord(
        bool skipTailscalePresets, bool allowLocal, bool allowLan,
        bool allowGateway,
        bool ownRoutes,
        bool directViaDetour,
        bool disableTaildropCommands,
        bool disableTaildropAutosave) =>
    {
      if (skipTailscalePresets) 'skip_tailscale_presets': true,
      if (allowLocal) 'allow_local': true,
      if (allowLan) 'allow_lan': true,
      if (allowGateway) 'allow_gateway': true,
      // Пресет `tunnel-routes` — только `true`.
      if (ownRoutes) 'own_routes': true,
      if (directViaDetour) kDirectViaDetourKey: true,
      // §707 итер. 9 — Taildrop узла, тоже только `true`.
      if (disableTaildropCommands) 'disable_taildrop_commands': true,
      if (disableTaildropAutosave) 'disable_taildrop_autosave': true,
    };

/// §707 (контракт 1.1.160) — `state_dir_id`: строка как есть; пустая или не
/// строка — поля нет. Общий разбор хранения и LX-бэкапа.
String stateDirIdOf(Object? v) => v is String ? v : '';

/// §656 — терпимое чтение: `skip_presets` (до 1.1.126) читается как
/// `skip_tailscale_presets`; оба ключа — `true`, если хоть один `true`.
bool _skipTailscalePresetsOf(Map<String, dynamic> j) =>
    _bool(j['skip_tailscale_presets'], false) || _bool(j['skip_presets'], false);

/// §636 — TLS-политика: только заданные поля, пустая не пишется.
Map<String, dynamic> _tlsToRecord(TlsPolicy p) =>
    p.isEmpty ? const {} : {'tls': p.toJson()};

/// §439 п. 9 — у контракта разделитель внутри префикса, у модели снаружи.
Map<String, dynamic> _tagPolicyToRecord(String prefix) => {'prefix': '$prefix '};

/// Личный detour источника — ссылка записи (§439 п. 8), на любом виде.
Map<String, dynamic> _detourLinkToRecord(DetourPolicy p) => {
      if (p.overrideDetour.isNotEmpty)
        'detour': nodeLinkToRecord(p.overrideDetour),
    };

/// Помощник WARP MASQUE сервера и члена папки — ссылка записи.
Map<String, dynamic> _handshakeDetourToRecord(NodeLink l) =>
    {if (l.isNotEmpty) 'handshake_detour': nodeLinkToRecord(l)};

/// Флаги политики detour без ссылки; при умолчаниях поля нет.
Map<String, dynamic> _detourPolicyToRecord(DetourPolicy p) => {
      if (p.copyWith(overrideDetour: NodeLink.none) != DetourPolicy.defaults)
        'detour_policy': p.toJson(),
    };

/// `origin{kind, raw}`: §722 — `kind` — ХРАНИМЫЙ диалект записи
/// (`singbox | xray | uri | wg_ini | ovpn`, контракт 1.1.165), не вывод из текста;
/// `raw` — байт в байт.
Map<String, dynamic> _originToRecord(String raw, SourceDialect dialect) =>
    {'kind': dialect.code, 'raw': raw};

/// §722 — диалект записи при чтении: новое значение `origin.kind` — как есть;
/// `uri` — как есть, если текст не JSON (§11 п.6: поле Origin могло положить
/// JSON под `uri`); старое `json`, пусто, чужое — миграция движком
/// ([migrateLegacyDialect], JSON без вида → `singbox`). Записывается
/// обратно при первом сохранении.
SourceDialect dialectFromRecord(Map<String, dynamic> j, String raw) {
  final origin = j['origin'];
  final code = origin is Map ? origin['kind'] : null;
  final stored = SourceDialect.fromCode(code);
  if (stored != null && stored != SourceDialect.uri) return stored;
  if (stored == SourceDialect.uri) {
    final migrated = migrateLegacyDialect(raw);
    return migrated.isJson ? migrated : SourceDialect.uri;
  }
  // Записи без исходника (форма лаунчера: `body` с тегом) — тело sing-box.
  return migrateLegacyDialect(raw);
}

/// §480/§482 — ВИД ИСТОЧНИКА текста именем реестра (`source_kind`):
/// `singbox_outbound`, `xray_config`, `uri_lines` и прочие — ФОРМА текста
/// (голое тело / документ / массив), видная движку за одну проверку. Пусто —
/// текст ни на что не похож (пустой, битый JSON). Диалект записи этим не
/// решается (§722: поле записи `dialect`).
///
/// Опознание одно на всё приложение — движок (`engine/document.dart`): свой
/// разбор формы здесь завёл бы второй сниффер, и разъехался бы он молча.
String sourceKindOf(String raw) {
  if (raw.trim().isEmpty) return '';
  final decoded = decode(raw);
  return switch (decoded) {
    JsonConfig(:final source) => source.kind,
    IniConfig() => 'wireguard_conf',
    ProfileConfig() => 'openvpn_profile',
    AmneziaConfig() => 'amnezia_link',
    UriLines() => 'uri_lines',
    DecodeFailure() => '',
  };
}

String _firstNodeTag(List<NodeSpec> nodes, String raw) {
  final parsed = nodes.isNotEmpty ? nodes : _parseNodes(raw);
  return parsed.isEmpty ? '' : parsed.first.tag;
}

List<NodeSpec> _parseNodes(String raw) {
  if (raw.trim().isEmpty) return const [];
  try {
    return parseAll(decode(raw), own: true);
  } catch (_) {
    return const [];
  }
}

/// §456 (28.11.2026) — непустой `tag` записи главнее имени из `origin` у
/// любого вида. `null` — тега нет, имя даёт текст.
String? _recordTag(Map<String, dynamic> j) {
  final tag = j['tag'];
  return tag is String && tag.isNotEmpty ? tag : null;
}

// ─── чтение ─────────────────────────────────────────────────────────────────

/// Поля записей. Поле, которого API не меняет, называет причину в
/// `test/services/debug/record_fields_api_test.dart`.
const Set<String> kRecordSubscriptionKeys = {
  'kind', 'id', 'name', 'enabled', 'url', 'tag_policy', 'identity', 'update',
  'disabled', 'network_nodes', 'warnings', 'detour', 'detour_policy',
  'import_rules',
  'import_rules_enabled', 'on_update_action', 'meta', 'last_updated',
  'last_update_attempt', 'last_update_status', 'last_node_count',
  'total_node_count', 'consecutive_fails', 'replace', 'group_defaults', 'tls',
};

const Set<String> kRecordServerKeys = {
  'kind', 'id', 'tag', 'enabled', 'warnings', 'origin', 'body', 'detour',
  'handshake_detour', 'warp_profile',
  'sections', 'skip_presets', 'skip_tailscale_presets', 'allow_local',
  'allow_lan', 'allow_gateway', 'own_routes', 'disable_taildrop_commands',
  kDirectViaDetourKey,
  'disable_taildrop_autosave',
  // §707 (контракт 1.1.160): `state_dir_id` переносится; `taildrop_double_copy`
  // применяет только лаунчер — известен, но молча пропускается.
  'state_dir_id', 'taildrop_double_copy',
  'detour_policy', 'tag_policy', 'tls',
};

const Set<String> kRecordFolderKeys = {
  'kind', 'id', 'name', 'enabled', 'tag_policy', 'detour', 'detour_policy',
  'ping_url', 'ping_timeout_ms', 'created_at', 'nodes', 'replace', 'tls',
};

const Set<String> kRecordMemberKeys = {
  'kind', 'tag', 'enabled', 'warnings', 'origin', 'body', 'detour', 'reason',
  'handshake_detour', 'warp_profile',
  'sections', 'skip_presets', 'skip_tailscale_presets', 'allow_local',
  'allow_lan', 'allow_gateway', 'own_routes', 'disable_taildrop_commands',
  kDirectViaDetourKey,
  'disable_taildrop_autosave',
  'state_dir_id', 'taildrop_double_copy', // §707 (контракт 1.1.160)
  'tls',
};

const Set<String> _detourPolicyKeys = {
  'register_detour_servers', 'register_detour_in_auto', 'use_detour_servers',
  'replace_detour_chain', 'detour_only_missing',
};

const Set<String> _identityKeys = {
  'user_agent', 'send_hwid', 'hwid', 'device_os', 'ver_os', 'device_model',
};

/// Запись `sources[]` → источник LxBox. Запись цепочки читает
/// `chainFromRecord`; здесь она, как и запись без `id`, — отброс с причиной.
///
/// §575 — ключ `sections` у своего сервера и у члена папки читается только
/// затем, чтобы отметить находку в [notes] (`node sections dropped: <tag>`):
/// в модель значение не попадает.
///
/// Ссылки на узлы читаются как лежат (строка — корневой ссылкой): подъём
/// `{tag}` до пары (S1) и финального тега группы до сырого (S3) делают входы
/// чужой формы — импорт файла и Debug API (`codec/node_link_record.dart`).
/// Хранение их не применяет: писатель хранения пишет пары, а корневая ссылка
/// на тёзку члена законна (узел в корне), и подъём увёл бы её на другой узел.
RecordRead<ServerList> sourceFromRecord(
  Map<String, dynamic> j, {
  List<String>? notes,
}) {
  final kind = j['kind'];
  if (kind is! String || kind.isEmpty) {
    return const RecordRead.drop('source without kind');
  }
  if (kind != kSourceKindSubscription &&
      kind != kSourceKindServer &&
      kind != kSourceKindFolder) {
    return RecordRead.drop('source kind "$kind" is not read by sourceFromRecord');
  }
  final id = j['id'];
  if (id is! String || id.trim().isEmpty) {
    return RecordRead.drop('source ($kind) without id');
  }
  final unknown = <String>[];
  final ServerList list = switch (kind) {
    kSourceKindSubscription => _subscriptionFromRecord(j, id, notes, unknown),
    kSourceKindServer => _serverFromRecord(j, id, notes, unknown),
    _ => _folderFromRecord(j, id, notes, unknown),
  };
  return RecordRead.ok(list, unknownKeys: unknown..sort());
}

SubscriptionServers _subscriptionFromRecord(
  Map<String, dynamic> j,
  String id,
  List<String>? notes,
  List<String> unknown,
) {
  final where = 'subscription "$id"';
  _collectUnknown(j, kRecordSubscriptionKeys, '', unknown);
  final update = j['update'];
  final interval = update is Map ? update['interval_hours'] : null;
  if (update is Map) {
    _collectUnknown(update, const {'interval_hours'}, 'update.', unknown);
  }
  return SubscriptionServers(
    id: id,
    name: _string(j['name']),
    enabled: _bool(j['enabled'], true),
    tagPrefix: _prefixFromRecord(j['tag_policy'], unknown),
    detourPolicy: _detourPolicyFromRecord(j, unknown),
    tls: TlsPolicy.fromJson(j['tls']),
    url: _string(j['url']),
    meta: _metaFromRecord(j['meta'], where, notes),
    lastUpdated: _date(j['last_updated']),
    lastUpdateAttempt: _date(j['last_update_attempt']),
    lastUpdateStatus: UpdateStatus.values.firstWhere(
      (s) => s.name == j['last_update_status'],
      orElse: () => UpdateStatus.never,
    ),
    updateIntervalHours: interval is num ? interval.toInt() : 24,
    lastNodeCount: _int(j['last_node_count'], 0),
    totalNodeCount: _int(j['total_node_count'], 0),
    consecutiveFails: _int(j['consecutive_fails'], 0),
    disabledHashes: _disabledFromRecord(j['disabled']),
    networkNodes: j['network_nodes'] is Map || j['last_updated'] == null
        ? _disabledFromRecord(j['network_nodes'])
        : null,
    nodeWarnings: storedWarningsMapFromJson(j['warnings']),
    identity: _identityFromRecord(j['identity'], unknown),
    importRules: _importRulesFromRecord(j['import_rules'], where, notes),
    importRulesEnabled: _bool(j['import_rules_enabled'], true),
    onUpdateAction: SubscriptionOnUpdateAction.fromJson(j['on_update_action']),
    replace: sourceReplaceFromRecord(j['replace'], unknown),
    groupDefaults: _groupDefaultsFromRecord(j['group_defaults']),
  );
}

/// §565 / задача 570 — `group_defaults`: карта «тег группы → тег члена»;
/// нестроковое и пустое отбрасывается молча (форма терпимая, как `disabled`).
Map<String, String> _groupDefaultsFromRecord(Object? raw) {
  if (raw is! Map) return const {};
  final out = <String, String>{};
  raw.forEach((k, v) {
    if (k is String && k.isNotEmpty && v is String && v.isNotEmpty) {
      out[k] = v;
    }
  });
  return out;
}

/// §439 п. 1 — узлы перечитываются из текста; имя первого — `tag` записи
/// (§456).
UserServer _serverFromRecord(
  Map<String, dynamic> j,
  String id,
  List<String>? notes,
  List<String> unknown,
) {
  final where = 'server "$id"';
  _collectUnknown(j, kRecordServerKeys, '', unknown);
  // §722 — источник хранится в своём диалекте как есть (документ —
  // документом, §11 п.6: обрезка на входе текста, не при чтении).
  final raw = _rawOf(j, '', unknown);
  final dialect = dialectFromRecord(j, raw);
  final tag = _recordTag(j);
  // Подсказкой разбора [tag] не идёт: контейнеры `vpn://` раздали бы её всем
  // узлам, а имя записи — только у первого.
  final nodes = _parseNodes(raw);
  if (tag != null && nodes.isNotEmpty) nodes.first.applyRecordName(tag);
  _noteSectionsDropped(j['sections'], where, notes);
  return UserServer(
    id: id,
    name: '',
    enabled: _bool(j['enabled'], true),
    warnings: storedWarningsFromJson(j['warnings']),
    tagPrefix: _prefixFromRecord(j['tag_policy'], unknown),
    detourPolicy: _detourPolicyFromRecord(j, unknown),
    tls: TlsPolicy.fromJson(j['tls']),
    rawBody: raw,
    dialect: dialect,
    nameHint: tag ?? '',
    skipTailscalePresets: _skipTailscalePresetsOf(j),
    allowLocal: _bool(j['allow_local'], false),
    allowLan: _bool(j['allow_lan'], false),
    allowGateway: _bool(j['allow_gateway'], false),
    ownRoutes: _bool(j['own_routes'], false),
    directViaDetour: _bool(j[kDirectViaDetourKey], false),
    disableTaildropCommands: _bool(j['disable_taildrop_commands'], false),
    disableTaildropAutosave: _bool(j['disable_taildrop_autosave'], false),
    stateDirId: stateDirIdOf(j['state_dir_id']),
    handshakeDetour:
        nodeLinkFromRecord(j['handshake_detour']) ?? NodeLink.none,
    warpProfile: _boolOrNull(j['warp_profile']),
    // Список растущий: контроллер дописывает узлы на месте (как fromJson).
    nodes: [...nodes],
  );
}

FolderServers _folderFromRecord(
  Map<String, dynamic> j,
  String id,
  List<String>? notes,
  List<String> unknown,
) {
  final where = 'folder "$id"';
  _collectUnknown(j, kRecordFolderKeys, '', unknown);
  final members = <FolderMember>[];
  final rawNodes = j['nodes'];
  if (rawNodes is List) {
    for (var i = 0; i < rawNodes.length; i++) {
      final m = _memberFromRecord(rawNodes[i], id, where, i, notes, unknown);
      if (m != null) members.add(m);
    }
  }
  final pingUrl = j['ping_url'];
  final pingTimeout = j['ping_timeout_ms'];
  return FolderServers(
    id: id,
    name: _string(j['name']),
    enabled: _bool(j['enabled'], true),
    tagPrefix: _prefixFromRecord(j['tag_policy'], unknown),
    detourPolicy: _detourPolicyFromRecord(j, unknown),
    tls: TlsPolicy.fromJson(j['tls']),
    members: members,
    // Пустой адрес — «брать глобальный», как у legacy-чтения.
    pingUrl: pingUrl is String && pingUrl.trim().isNotEmpty
        ? pingUrl.trim()
        : null,
    pingTimeoutMs: pingTimeout is num ? pingTimeout.toInt() : null,
    createdAt: _date(j['created_at']),
    replace: sourceReplaceFromRecord(j['replace'], unknown),
  );
}

/// Член папки. Вид записи (`kind`) на чтении не решает: `server`
/// и `unsupported` читаются одинаково, запись без вида — тоже. `auto` —
/// член-группа; `chain` папка LxBox не держит — отброс с строкой в [notes].
FolderMember? _memberFromRecord(
  Object? raw,
  String folderId,
  String folderWhere,
  int index,
  List<String>? notes,
  List<String> unknown,
) {
  final where = '$folderWhere: nodes[$index]';
  final path = 'nodes[$index].';
  if (raw is! Map) {
    notes?.add('$where: not an object, dropped');
    return null;
  }
  final j = raw.cast<String, dynamic>();
  final kind = j['kind'];
  if (kind == kNodeKindAuto) {
    return autoGroupMemberFromRecord(j,
            folderId: folderId,
            where: where,
            notes: notes,
            unknown: unknown,
            path: path)
        .member;
  }
  if (kind is String &&
      kind != kSourceKindServer &&
      kind != kNodeKindUnsupported) {
    notes?.add('$where: kind "$kind" is not supported in a folder, dropped');
    return null;
  }
  _collectUnknown(j, kRecordMemberKeys, path, unknown);
  // §722 — источник члена в своём диалекте как есть.
  final text = _rawOf(j, path, unknown);
  final dialect = dialectFromRecord(j, text);
  final hint = _recordTag(j);
  _noteSectionsDropped(j['sections'], where, notes);
  final member = FolderMember(
    raw: text,
    dialect: dialect,
    enabled: _bool(j['enabled'], true),
    warnings: storedWarningsFromJson(j['warnings']),
    detour: nodeLinkFromRecord(j['detour']) ?? NodeLink.none,
    nameHint: hint ?? '',
    skipTailscalePresets: _skipTailscalePresetsOf(j),
    allowLocal: _bool(j['allow_local'], false),
    allowLan: _bool(j['allow_lan'], false),
    allowGateway: _bool(j['allow_gateway'], false),
    ownRoutes: _bool(j['own_routes'], false),
    directViaDetour: _bool(j[kDirectViaDetourKey], false),
    disableTaildropCommands: _bool(j['disable_taildrop_commands'], false),
    disableTaildropAutosave: _bool(j['disable_taildrop_autosave'], false),
    stateDirId: stateDirIdOf(j['state_dir_id']),
    handshakeDetour:
        nodeLinkFromRecord(j['handshake_detour']) ?? NodeLink.none,
    warpProfile: _boolOrNull(j['warp_profile']),
    tls: TlsPolicy.fromJson(j['tls']),
  );
  return member;
}

/// Текст узла: `origin.raw`; у записи без исходника (форма лаунчера) —
/// `body` с тегом записи, сериализованный как JSON-outbound.
String _rawOf(Map<String, dynamic> j, String path, List<String> unknown) {
  final origin = j['origin'];
  if (origin is Map) {
    _collectUnknown(origin, const {'kind', 'raw'}, '${path}origin.', unknown);
    final raw = origin['raw'];
    if (raw is String && raw.isNotEmpty) return raw;
  }
  final body = j['body'];
  if (body is! Map) return '';
  final tag = j['tag'];
  return jsonEncode({
    if (tag is String && tag.isNotEmpty) 'tag': tag,
    for (final e in body.entries)
      if (e.key != 'tag' && e.key != 'detour') '${e.key}': e.value,
  });
}

/// §439 п. 9 — снимается ровно один хвостовой пробел (не `trimRight`):
/// префикс с пробелами, заданный через Debug API, не теряется.
String _prefixFromRecord(Object? policy, List<String> unknown) {
  if (policy is! Map) return '';
  _collectUnknown(policy, const {'prefix'}, 'tag_policy.', unknown);
  final p = policy['prefix'];
  if (p is! String) return '';
  return p.endsWith(' ') ? p.substring(0, p.length - 1) : p;
}

DetourPolicy _detourPolicyFromRecord(
  Map<String, dynamic> j,
  List<String> unknown,
) {
  final raw = j['detour_policy'];
  final p = raw is Map ? raw : const <String, dynamic>{};
  _collectUnknown(p, _detourPolicyKeys, 'detour_policy.', unknown);
  const d = DetourPolicy.defaults;
  return DetourPolicy(
    registerDetourServers:
        _bool(p['register_detour_servers'], d.registerDetourServers),
    registerDetourInAuto:
        _bool(p['register_detour_in_auto'], d.registerDetourInAuto),
    useDetourServers: _bool(p['use_detour_servers'], d.useDetourServers),
    overrideDetour: nodeLinkFromRecord(j['detour']) ?? NodeLink.none,
    chainMode: DetourPolicy.chainModeOf(
      replace: _bool(p['replace_detour_chain'], d.replaceDetourChain),
      onlyMissing: _bool(p['detour_only_missing'], d.detourOnlyMissing),
    ),
  );
}

SubscriptionIdentityOverride? _identityFromRecord(
  Object? raw,
  List<String> unknown,
) {
  if (raw is! Map) return null;
  _collectUnknown(raw, _identityKeys, 'identity.', unknown);
  return SubscriptionIdentityOverride(
    userAgent: _string(raw['user_agent']),
    sendHwid: _bool(raw['send_hwid'], false),
    hwid: _string(raw['hwid']),
    deviceOs: _string(raw['device_os']),
    verOs: _string(raw['ver_os']),
    deviceModel: _string(raw['device_model']),
  );
}

/// Отметки выключенных узлов: unix seconds → момент UTC. Пустой ключ и
/// значение не числом пропускаются: отметка без времени бесполезна для TTL.
Map<String, DateTime> _disabledFromRecord(Object? raw) {
  if (raw is! Map || raw.isEmpty) return const {};
  final out = <String, DateTime>{};
  raw.forEach((k, v) {
    final key = '$k';
    if (key.isEmpty || v is! num) return;
    out[key] =
        DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000, isUtc: true);
  });
  return out;
}

SubscriptionMeta? _metaFromRecord(
  Object? raw,
  String where,
  List<String>? notes,
) {
  if (raw is! Map) return null;
  try {
    return SubscriptionMeta.fromJson(raw.cast<String, dynamic>());
  } catch (_) {
    notes?.add('$where: meta does not read, dropped');
    return null;
  }
}

List<ImportRule> _importRulesFromRecord(
  Object? raw,
  String where,
  List<String>? notes,
) {
  if (raw is! List || raw.isEmpty) return const [];
  final out = <ImportRule>[];
  for (var i = 0; i < raw.length; i++) {
    final r = raw[i];
    try {
      if (r is! Map) throw const FormatException('not an object');
      out.add(ImportRule.fromJson(r.cast<String, dynamic>()));
    } catch (_) {
      notes?.add('$where: import_rules[$i] does not read, dropped');
    }
  }
  return out;
}

/// §575 — ключ `sections` не читается в модель; непустая запись отмечается
/// строкой в [notes] (`node sections dropped: <tag>`).
void _noteSectionsDropped(Object? raw, String where, List<String>? notes) {
  if (raw is! Map || raw.isEmpty) return;
  notes?.add('node sections dropped: $where');
}

// ─── помощники ──────────────────────────────────────────────────────────────

void _collectUnknown(
  Map<dynamic, dynamic> j,
  Set<String> known,
  String prefix,
  List<String> out,
) {
  for (final k in j.keys) {
    if (!known.contains(k)) out.add('$prefix$k');
  }
}

String _string(Object? v) => v is String ? v : '';

bool _bool(Object? v, bool fallback) => v is bool ? v : fallback;

bool? _boolOrNull(Object? v) => v is bool ? v : null;

int _int(Object? v, int fallback) => v is num ? v.toInt() : fallback;

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;
