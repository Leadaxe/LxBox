/// Официальный формат WARP у узла WireGuard: ключ ядра `"profile":
/// "cloudflare"`. Выбор человека лежит в записи узла (`warp_profile`:
/// `true` | `false` | нет поля) и важнее ключа в тексте узла; поля нет —
/// действует текст, а без него [kWarpProfileDefault].
library;

import '../../models/node_spec.dart';
import '../../models/template_vars.dart';
import '../contract/body_sanitizer.dart' show coreKnownAtLeast;
import '../usage_stats/usage_features.dart' show kWarpPeerPublicKey;

/// Поле записи узла, общее с лаунчером.
const String kWarpProfileRecordKey = 'warp_profile';

/// Ключ тела и его единственное значение.
const String kWarpProfileKey = 'profile';
const String kWarpProfileValue = 'cloudflare';

/// Что приложение делает с узлом WARP, пока человек не выбрал.
const bool kWarpProfileDefault = false;

/// Первая версия ядра с ключом.
const String kWarpProfileMinCore = '1.15.0-lx.1-rc.15';

/// Узел WARP по WireGuard: единственный пир с ключом Cloudflare.
bool isWarpWireguard(NodeSpec node) =>
    node is WireguardSpec &&
    node.peers.length == 1 &&
    node.peers.single.publicKey == kWarpPeerPublicKey;

/// Включён ли формат у узла: [chosen] — поле записи.
bool warpProfileOf(NodeSpec node, bool? chosen) =>
    chosen ??
    (node.emit(TemplateVars.empty).map[kWarpProfileKey] == kWarpProfileValue ||
        kWarpProfileDefault);

/// Заголовки и отступы AmneziaWG, которых WARP не понимает: с ними узел не
/// подключается ни в каком формате.
bool _foreignHeaders(Map<String, dynamic> body) {
  bool differs(String key, int plain) {
    final v = body[key];
    return v != null && '$v'.isNotEmpty && '$v' != '$plain';
  }

  return [
    for (var i = 1; i <= 4; i++) ...[differs('s$i', 0), differs('h$i', i)],
  ].contains(true);
}

/// Почему включённый формат не дойдёт до ядра; `null` — дойдёт. Версия ядра
/// ещё не известна — о ней не говорим.
enum WarpProfileBlock { core, headers }

WarpProfileBlock? warpProfileBlockOf(NodeSpec node, {String? coreVersion}) {
  if (_foreignHeaders(node.emit(TemplateVars.empty).map)) {
    return WarpProfileBlock.headers;
  }
  if (coreVersion != null &&
      coreVersion.isNotEmpty &&
      !coreKnownAtLeast(coreVersion, kWarpProfileMinCore)) {
    return WarpProfileBlock.core;
  }
  return null;
}

/// Выбор [chosen] в записи конфига [body] узла [node]. Ядру без ключа он не
/// пишется, узел остаётся; с заголовками не от WARP — тоже.
void applyWarpProfile(Map<String, dynamic> body, NodeSpec node, bool? chosen,
    {required String coreVersion}) {
  if (!isWarpWireguard(node)) return;
  final on = chosen ??
      (kWarpProfileDefault || body[kWarpProfileKey] == kWarpProfileValue);
  if (on &&
      coreKnownAtLeast(coreVersion, kWarpProfileMinCore) &&
      !_foreignHeaders(body)) {
    body[kWarpProfileKey] = kWarpProfileValue;
  } else {
    body.remove(kWarpProfileKey);
  }
}
