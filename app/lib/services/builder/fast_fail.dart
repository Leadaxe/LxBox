import 'core_chain_capability.dart' show CoreVersion;
import 'rule_origins.dart' show ruleOwner;

/// 814 — первое ядро с ключами `lx.fast_fail` и `tcp_lookahead` в линии 1.14.
const String kFastFailMinCore114 = '1.14.10-lx.57';

/// То же в линии 1.15. Порог свой: `1.15.0-lx.1-rc.5` новее любой
/// `1.14.x-lx.N`, а ключей не знает и конфиг с ними не загрузит.
const String kFastFailMinCore115 = '1.15.0-lx.1-rc.6';

/// 814 — знает ли ядро ключи быстрого отказа. Неразобранная версия, сборка
/// апстрима (без `-lx`) и линия вне таблицы — нет (контракт 1.1.237):
/// неизвестный ключ валит загрузку конфига. Новая линия — новая строка.
bool coreKnowsFastFail(String coreVersion) {
  final v = CoreVersion.parse(coreVersion);
  if (v == null) return false;
  final min = switch ((v.major, v.minor)) {
    (1, 14) => kFastFailMinCore114,
    (1, 15) => kFastFailMinCore115,
    _ => null,
  };
  return min != null && v.compareTo(CoreVersion.parse(min)!) >= 0;
}

/// Выключатель «Fast fail for unsupported traffic» пресета Traffic Processing.
const String kFastFailVar = 'fast_fail_enabled';

/// 814 — быстрый отказ: туннель, который по своим настройкам не может
/// доставить соединение (нет IPv6, адрес вне `allowed_ips`), отказывает
/// приложению сразу, и оно переходит на IPv4.
///
/// Пишет пару ключей: `lx.fast_fail: true` и `tcp_lookahead` на строку `sniff`
/// пресета Traffic Processing. Строка находится по владельцу [sniffOwner] (id
/// правила, [ruleOwner]): пользователь мог сдвинуть пресет вниз. Без имени дальше
/// идёт только IPv6: IPv4 ждёт имени, как раньше. Строки `sniff` из правил
/// пользователя не трогаются.
///
/// Ядро без этих ключей ([coreKnowsFastFail]) их не получает.
void applyFastFail(
  Map<String, dynamic> config, {
  required String coreVersion,
  required String? sniffOwner,
  bool enabled = true,
}) {
  if (!enabled || !coreKnowsFastFail(coreVersion)) return;

  final lx = config['lx'];
  config['lx'] = <String, dynamic>{
    if (lx is Map) ...lx.cast<String, dynamic>(),
    'fast_fail': true,
  };

  final route = config['route'];
  final rules = route is Map ? route['rules'] : null;
  if (rules is! List || sniffOwner == null) return;
  for (final r in rules) {
    if (r is! Map || r['action'] != 'sniff' || ruleOwner[r] != sniffOwner) {
      continue;
    }
    final inbound = r['inbound'];
    if (inbound is! List || !inbound.contains('tun-in')) return;
    // На самом объекте записи: по нему висит метка владельца (§771).
    r['tcp_lookahead'] = <String, dynamic>{
      'ip_version': <int>[6],
    };
    return;
  }
}
