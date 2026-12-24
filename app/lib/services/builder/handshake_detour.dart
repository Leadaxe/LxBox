/// `handshake_detour` узла WARP MASQUE (ядро, SPEC 204): туннель открывается
/// через другой узел (помощник), трафик потом идёт напрямую, страна выхода —
/// страна помощника.
///
/// Главное правило (решение владельца 24.12.2026): узел, у которого помощник
/// задан, без этого ключа в конфиг не попадает НИКОГДА — он молча вышел бы со
/// своей страной. Помощник недоступен, ключ несовместим с узлом, ядро старое —
/// узел остаётся вне конфига с кодом и причиной.
///
/// Ссылка лежит в записи (`UserServer.handshakeDetour`,
/// `FolderMember.handshakeDetour`), тег пишет второй проход сборки
/// (`node_link_resolve.dart`). Ключ, вписанный в тело узла руками или пришедший
/// из подписки, — чужой тег: он не действует, и узел тоже остаётся вне конфига.
library;

import 'dart:convert';
import 'dart:io' show InternetAddress, InternetAddressType;

import '../../models/node_spec.dart';
import '../contract/body_sanitizer.dart' show coreAtLeast;
import '../contract/registry.dart';

const String kHandshakeDetourKey = 'handshake_detour';

/// Помощника нет в конфиге, он ведёт обратно к узлу или ключ не дошёл.
const String kHandshakeDetourUnavailableCode = 'handshake_detour_unavailable';

/// Ключ несовместим с самим узлом: свой detour, HTTP/2, адрес IPv6, профиль.
const String kHandshakeDetourConflictCode = 'handshake_detour_conflict';

/// Первая версия ядра с ключом. Действует, пока реестр контракта о ключе не
/// знает: дальше порог (`min_core`) судит он.
const String kHandshakeDetourMinCore = '1.15.0-lx.1-rc.10';

const _oldType = 'masque';
const _newType = 'masque-client';

bool isMasqueBody(Map<String, dynamic> body) =>
    body['type'] == _oldType || body['type'] == _newType;

/// Действует ли на узле помощник: MASQUE своей моделью или телом новой формы.
bool takesHandshakeDetour(NodeSpec node) =>
    node is MasqueSpec || (node is UnknownTypeSpec && node.type == _newType);

/// Значение ключа в записи конфига; `null` — не задан.
String? handshakeDetourOf(Map<String, dynamic> body) {
  final v = body[kHandshakeDetourKey];
  return v is String && v.isNotEmpty ? v : null;
}

/// Ключ в исходнике узла (тело JSON, вписанное руками или из подписки).
/// Модель и реестр его снимают, поэтому смотрим в исходник.
String? sourceHandshakeDetourOf(NodeSpec node) {
  if (!takesHandshakeDetour(node)) return null;
  if (node is UnknownTypeSpec) return handshakeDetourOf(node.body);
  final src = node.rawSource;
  if (!src.contains('"$kHandshakeDetourKey"')) return null;
  try {
    final body = jsonDecode(src);
    return body is Map<String, dynamic> ? handshakeDetourOf(body) : null;
  } catch (_) {
    // Пометки автора в JSON: ключ виден, значение — нет.
    return kHandshakeDetourKey;
  }
}

/// Отказ узлу с помощником: код и причина (EN).
typedef HandshakeRefusal = ({String code, String reason});

/// Несовместимое с помощником в самом узле. Одно правило на сборку, экран узла
/// и Debug API; [reason] — причина для отчёта сборки (EN).
enum HandshakeConflict {
  detour('the server also has a detour'),
  profile('it works only with Cloudflare WARP'),
  http2('it works only over HTTP/3'),
  ipv6('it needs an IPv4 server address');

  const HandshakeConflict(this.reason);
  final String reason;
}

/// Адреса WARP, на которых туннель с помощником не открывается никогда
/// (замеры ядра 24.12.2026): временный туннель идёт к тому же серверу по
/// HTTP/2, а они на HTTP/2 не отвечают. Сборка адрес не меняет, экран узла
/// предлагает `recommended_host` из `warp_endpoints.json`.
const Set<String> kHandshakeDetourDeadHosts = {'162.159.198.1'};

HandshakeConflict? handshakeConflictOf(
  Map<String, dynamic> body, {
  required bool hasDetour,
}) {
  if (hasDetour) return HandshakeConflict.detour;
  final old = body['type'] == _oldType;
  final profile = body['profile'];
  final cloudflare = profile == 'cloudflare' ||
      (old && (profile == null || profile == ''));
  if (!cloudflare) return HandshakeConflict.profile;
  final version = body['version'];
  if (old
      ? body['vhttp'] == 'h2'
      : (version is num && (version == 1 || version == 2))) {
    return HandshakeConflict.http2;
  }
  final server = body['server'];
  if (server is String) {
    final host = server.replaceAll(RegExp(r'^\[|\]$'), '');
    if (InternetAddress.tryParse(host)?.type == InternetAddressType.IPv6) {
      return HandshakeConflict.ipv6;
    }
  }
  return null;
}

/// Почему узел с телом [body] не примет ключ на ядре [coreVersion]; `null` —
/// примет. Ядро на такой паре отвергло бы конфиг целиком. [hasDetour] — узел
/// сам идёт через другой узел (личный detour, detour папки, родная цепочка).
HandshakeRefusal? handshakeRefusal(
  Map<String, dynamic> body, {
  required bool hasDetour,
  required String coreVersion,
}) {
  final conflict = handshakeConflictOf(body, hasDetour: hasDetour);
  if (conflict != null) {
    return (code: kHandshakeDetourConflictCode, reason: conflict.reason);
  }
  final registryJudges = ContractRegistry.I.isLoaded &&
      ContractRegistry.I
          .describesRootField('${body['type']}', kHandshakeDetourKey);
  if (!registryJudges && !coreAtLeast(coreVersion, kHandshakeDetourMinCore)) {
    return (
      code: kHandshakeDetourUnavailableCode,
      reason: 'core ${coreVersion.trim()} does not support it '
          '(needs $kHandshakeDetourMinCore or newer)',
    );
  }
  return null;
}

/// Узел WARP, оставленный вне конфига из-за помощника. [target] — помощник,
/// как он назван в ссылке или в конфиге.
typedef HandshakeDrop = ({
  String node,
  String target,
  String code,
  String reason,
});

/// Строка отчёта сборки об [d].
String handshakeDropLine(HandshakeDrop d) =>
    'WARP server "${d.node}" is left out of the config: its handshake detour '
    '"${d.target}" ${d.code == kHandshakeDetourConflictCode ? 'cannot be used' : 'is not available'}'
    ' — ${d.reason}. Without it the server would exit in its own country. '
    '[${d.code}]';

/// Последняя сверка перед цепочками и граф-санитайзером: записи узлов
/// [carriers] (тег → помощник), потерявшие ключ по пути или оставшиеся в
/// старой форме, которой ключ неизвестен (версия ядра не определена),
/// снимаются из [config]. Возвращает снятых.
List<HandshakeDrop> dropLostHandshakes(
  Map<String, dynamic> config,
  Map<String, String> carriers,
) {
  final out = <HandshakeDrop>[];
  if (carriers.isEmpty) return out;
  for (final key in const ['outbounds', 'endpoints']) {
    final list = config[key];
    if (list is! List) continue;
    list.removeWhere((e) {
      if (e is! Map<String, dynamic>) return false;
      final target = carriers[e['tag']];
      if (target == null) return false;
      final kept = handshakeDetourOf(e) != null;
      if (kept && e['type'] == _newType) return false;
      out.add((
        node: '${e['tag']}',
        target: target,
        code: kHandshakeDetourUnavailableCode,
        reason: kept
            ? 'the core version is unknown'
            : 'the key did not reach the config',
      ));
      return true;
    });
  }
  return out;
}
