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

import '../../models/handshake_block.dart';
import '../../models/node_spec.dart';
import '../../models/node_warning.dart' show RegistryWarning;
import '../../models/template_vars.dart';
import '../contract/body_sanitizer.dart'
    show coreAtLeast, coreKnownAtLeast, managedConflictOf;
import '../contract/registry.dart';
import '../contract/registry_warning.dart' show RegistryLang, registryLangForTag;
import '../l10n/locale_controller.dart';

export '../../models/handshake_block.dart';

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

/// Действует ли на узле помощник: MASQUE своей моделью или телом новой формы.
bool takesHandshakeDetour(NodeSpec node) =>
    node is MasqueSpec || (node is UnknownTypeSpec && node.type == _newType);

/// Прогрев прямой линии (ядро с rc.18): через раз, при каждом открытии,
/// никогда.
enum HandshakeWarmup {
  auto('auto', null),
  always(true, true),
  never(false, false);

  const HandshakeWarmup(this.api, this.body);

  /// Значение в Debug API.
  final Object api;

  /// Значение ключа в теле узла; `null` — ключа нет.
  final bool? body;

  /// По значению тела или Debug API; `null` — такого нет.
  static HandshakeWarmup? of(Object? v) => switch (v) {
        null || 'auto' => auto,
        true => always,
        false => never,
        _ => null,
      };
}

/// Прогрев узла: ключа нет — [HandshakeWarmup.auto].
HandshakeWarmup handshakeWarmupOf(NodeSpec node) =>
    HandshakeWarmup.of(
        node.emit(TemplateVars.empty).map[kHandshakeWarmupKey]) ??
    HandshakeWarmup.auto;

/// Путь через jump-сервер (ядро с rc.19): сначала UDP, не вышло — временный
/// туннель по HTTP/2; только UDP; сразу туннель.
enum HandshakeMode {
  auto(null),
  h3('h3'),
  h2('h2');

  const HandshakeMode(this.body);

  /// Значение ключа в теле узла; `null` — ключа нет. В Debug API — [name].
  final String? body;

  /// По значению тела или Debug API; `null` — такого нет.
  static HandshakeMode? of(Object? v) => switch (v) {
        null || 'auto' => auto,
        'h3' => h3,
        'h2' => h2,
        _ => null,
      };
}

/// Режим узла: ключа нет — [HandshakeMode.auto].
HandshakeMode handshakeModeOf(NodeSpec node) =>
    HandshakeMode.of(node.emit(TemplateVars.empty).map[kHandshakeModeKey]) ??
    HandshakeMode.auto;

/// Ядро [coreVersion] знает режим и блок; `null` — версия ещё не известна.
bool? handshakeBlockOn(String? coreVersion) =>
    coreVersion == null || coreVersion.isEmpty
        ? null
        : coreKnownAtLeast(coreVersion, kHandshakeBlockMinCore);

/// Handshake detour открывает туннель по UDP jump-сервера (ядро с
/// [kHandshakeBlockMinCore], режим не HTTP/2): годятся и адреса WARP «только
/// HTTP/3».
bool handshakeOverUdp(String? coreVersion, HandshakeMode mode) =>
    mode != HandshakeMode.h2 && handshakeBlockOn(coreVersion) == true;

/// Последний шаг сборки, после графа и всех проверок: узлам `masque-client`
/// ядра с [kHandshakeBlockMinCore] ключи пишутся блоком `handshake`, прочим —
/// плоскими и без режима. Меняет [config] на месте.
void foldHandshakes(Map<String, dynamic> config,
    {required String coreVersion}) {
  final on = handshakeBlockOn(coreVersion) ?? false;
  for (final e in config['endpoints'] as List<dynamic>? ?? const []) {
    if (e is! Map<String, dynamic> || e['type'] != _newType) continue;
    if (on) {
      foldHandshake(e);
    } else {
      unfoldHandshake(e);
      e.remove(kHandshakeModeKey);
    }
  }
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
/// Пары — данные реестра (`conflicts` поля `handshake_detour`), у старой и у
/// новой формы узла свои.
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
  final c = managedConflictOf(
      {...body, kHandshakeDetourKey: 'helper'}, kHandshakeDetourKey,
      coreVersion: coreVersion);
  return c == null ? null : _kindOf(c) ?? HandshakeConflict.profile;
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
      'vhttp' || 'version' => HandshakeConflict.http2,
      // Две связи с адресом: ядру старше порога и узлу без своего IPv6.
      'server' when c['max_core'] != null => HandshakeConflict.ipv6,
      'server' => HandshakeConflict.ownIpv6,
      // `type` — связь новой формы, которая судится всегда: нет profile.
      'profile' || 'type' => HandshakeConflict.profile,
      _ => null,
    };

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
      // Тёзка другого типа (`block` шаблона) — не узел WARP.
      if (e is! Map<String, dynamic> || !isMasqueBody(e)) return false;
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
