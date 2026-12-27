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
import '../../models/node_warning.dart' show RegistryWarning;
import '../../models/template_vars.dart';
import '../contract/body_sanitizer.dart'
    show coreAtLeast, coreKnownAtLeast, managedConflictOf;
import '../contract/registry.dart';
import '../contract/registry_warning.dart' show RegistryLang, registryLangForTag;
import '../l10n/locale_controller.dart';

const String kHandshakeDetourKey = 'handshake_detour';

/// Соединение по прямой линии до перехода на неё; в записи только `false`.
const String kHandshakeWarmupKey = 'handshake_detour_warmup';

/// Помощника нет в конфиге, он ведёт обратно к узлу или ключ не дошёл.
const String kHandshakeDetourUnavailableCode = 'handshake_detour_unavailable';

/// Ключ несовместим с самим узлом: свой detour, HTTP/2, профиль, адрес IPv6 (на
/// ядре старше порога реестра или без своего IPv6).
const String kHandshakeDetourConflictCode = 'handshake_detour_conflict';

/// Ядро ключа не знает.
const String kHandshakeDetourCoreUnsupportedCode =
    'handshake_detour_core_unsupported';

/// Цепочка выпала: WARP с помощником стоит в ней не первым.
const String kChainHopHandshakeDetourCode = 'chain_hop_handshake_detour';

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

/// Включён ли прогрев прямой линии: ключа нет — включён.
bool handshakeWarmupOf(NodeSpec node) =>
    node.emit(TemplateVars.empty).map[kHandshakeWarmupKey] != false;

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

FieldSchema? _registryField(Map<String, dynamic> body) =>
    ContractRegistry.I.isLoaded
        ? ContractRegistry.I
            .schemaFor('${body['type']}')
            ?.fields[kHandshakeDetourKey]
        : null;

/// Несовместимое с помощником в самом узле. Одно правило на сборку и экран
/// узла; [reason] — причина для отчёта сборки (EN).
///
/// Пары — данные реестра (`conflicts` поля `handshake_detour`); своё правило
/// ниже действует, пока реестр поля не знает, и для тела новой формы
/// (`masque-client`), которого в нём нет.
enum HandshakeConflict {
  detour('the server also has a detour'),
  profile('it works only with Cloudflare WARP'),
  http2('it works only over HTTP/3'),
  ipv6('it needs an IPv4 server address'),
  ownIpv6('with an IPv6 server address the node needs its own IPv6 address'),
  protocol('the protocol of the node does not support it');

  const HandshakeConflict(this.reason);
  final String reason;
}

HandshakeConflict? handshakeConflictOf(
  Map<String, dynamic> body, {
  required bool hasDetour,
  required String coreVersion,
}) {
  if (hasDetour) return HandshakeConflict.detour;
  if (!isMasqueBody(body)) return HandshakeConflict.protocol;
  final known = _registryField(body);
  if (known != null) {
    final c = managedConflictOf(
        {...body, kHandshakeDetourKey: 'helper'}, kHandshakeDetourKey,
        coreVersion: coreVersion);
    return c == null ? null : _kindOf(c) ?? HandshakeConflict.profile;
  }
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
      final since = _ipv6Since();
      if (since == null || !coreKnownAtLeast(coreVersion, since)) {
        return HandshakeConflict.ipv6;
      }
      // Без своего IPv6 ядро отвергает конфиг целиком.
      final address = body['address'];
      final own = address is List ? address : [address];
      if (!own.any((a) => a is String && a.contains(':'))) {
        return HandshakeConflict.ownIpv6;
      }
    }
  }
  return null;
}

List<Map<String, dynamic>> _registryConflicts() => ContractRegistry.I.isLoaded
    ? ContractRegistry.I
            .schemaFor(_oldType)
            ?.fields[kHandshakeDetourKey]
            ?.conflicts ??
        const []
    : const [];

/// Связь реестра → причина; `null` — связь незнакома.
HandshakeConflict? _kindOf(Map<String, dynamic> c) => switch (c['with']) {
      'detour' => HandshakeConflict.detour,
      'vhttp' => HandshakeConflict.http2,
      // Две связи с адресом: ядру старше порога и узлу без своего IPv6.
      'server' when c['unless_set'] != null => HandshakeConflict.ownIpv6,
      'server' => HandshakeConflict.ipv6,
      'profile' => HandshakeConflict.profile,
      _ => null,
    };

/// С какой версии ядра сервер бывает и с адресом IPv6 (`max_core` связи): тело
/// новой формы реестр сам не судит.
String? _ipv6Since() {
  for (final c in _registryConflicts()) {
    if (_kindOf(c) == HandshakeConflict.ipv6) return c['max_core'] as String?;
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
  final conflict = handshakeConflictOf(body,
      hasDetour: hasDetour, coreVersion: coreVersion);
  if (conflict != null) {
    return (code: kHandshakeDetourConflictCode, reason: conflict.reason);
  }
  final field = _registryField(body);
  final minCore = field?.minCore ?? kHandshakeDetourMinCore;
  if (!coreAtLeast(coreVersion, minCore)) {
    return (
      code: field?.onCoreUnsupported?.code ??
          kHandshakeDetourCoreUnsupportedCode,
      reason: 'core ${coreVersion.trim()} does not support it '
          '(needs $minCore or newer)',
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

/// Код отчёта об [d]. Причину несовместимой пары на языке интерфейса даёт
/// реестр (`reason_ru`), в параметре она на английском.
RegistryWarning handshakeDropCode(HandshakeDrop d) {
  String? shown;
  if (d.code == kHandshakeDetourConflictCode &&
      registryLangForTag(LocaleController.I.effectiveTag) == RegistryLang.ru) {
    for (final c in _registryConflicts()) {
      if (_kindOf(c)?.reason == d.reason) shown = c['reason_ru'] as String?;
    }
  }
  return RegistryWarning(
    code: d.code,
    params: {'tag': d.node, 'target': d.target, 'reason': d.reason},
    displayParams: {'reason': ?shown},
    ownerTag: d.node,
  );
}

/// Строка отчёта сборки об [d]; [target] — имя помощника для человека.
String handshakeDropLine(HandshakeDrop d, {String? target}) =>
    'WARP server "${d.node}" is left out of the config: its handshake detour '
    '"${target ?? d.target}" ${d.code == kHandshakeDetourUnavailableCode ? 'is not available' : 'cannot be used'}'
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
        code: kept
            ? kHandshakeDetourCoreUnsupportedCode
            : kHandshakeDetourUnavailableCode,
        reason: kept
            ? 'the version of the core is unknown'
            : 'the key did not reach the config',
      ));
      return true;
    });
  }
  return out;
}
