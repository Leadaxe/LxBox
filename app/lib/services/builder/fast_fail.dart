import '../contract/body_sanitizer.dart' show coreAtLeast;

/// 814 — первая версия ядра с ключами `lx.fast_fail` и `tcp_lookahead`.
/// `null` — в закреплённом ядре их нет, ключи не пишутся.
///
/// Заполняется при бампе `app/android/libbox.version` на первое ядро с этими
/// ключами — версией ЭТОГО ядра, из его линии: `1.15.0-lx.1-rc.5` по сравнению
/// новее любой `1.14.x-lx.N`, а ключей не знает, и порог из линии 1.14 уронил
/// бы на нём загрузку конфига.
const String? kFastFailMinCore = null;

/// 814 — быстрый отказ: туннель, который по своим настройкам не может
/// доставить соединение (нет IPv6, адрес вне `allowed_ips`), отказывает
/// приложению сразу, и оно переходит на IPv4.
///
/// Пишет пару ключей: `lx.fast_fail: true` и `tcp_lookahead` на строку `sniff`
/// пресета Traffic Processing — она первая в `route.rules`. Без имени дальше
/// идёт только IPv6: IPv4 ждёт имени, как раньше. Строки `sniff` из правил
/// пользователя не трогаются.
///
/// Ядро ниже [minCore] и ядро неизвестной версии ключей не получают:
/// неизвестный ключ валит загрузку конфига.
void applyFastFail(
  Map<String, dynamic> config, {
  required String coreVersion,
  String? minCore = kFastFailMinCore,
}) {
  if (minCore == null || coreVersion.isEmpty) return;
  if (!coreAtLeast(coreVersion, minCore)) return;

  final lx = config['lx'];
  config['lx'] = <String, dynamic>{
    if (lx is Map) ...lx.cast<String, dynamic>(),
    'fast_fail': true,
  };

  final route = config['route'];
  final rules = route is Map ? route['rules'] : null;
  if (rules is! List || rules.isEmpty) return;
  final head = rules.first;
  if (head is! Map || head['action'] != 'sniff') return;
  final inbound = head['inbound'];
  if (inbound is! List || !inbound.contains('tun-in')) return;
  // На самом объекте записи: по нему висит метка владельца (§771).
  head['tcp_lookahead'] = <String, dynamic>{
    'ip_version': <int>[6],
  };
}
