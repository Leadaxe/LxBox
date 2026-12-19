import '../contract/body_sanitizer.dart' show coreAtLeast;
import 'rule_origins.dart' show ruleOwner;

/// 814 — первая версия ядра с ключами `lx.fast_fail` и `tcp_lookahead`.
/// `null` — в закреплённом ядре их нет, ключи не пишутся.
///
/// Заполняется при бампе `app/android/libbox.version` на первое ядро с этими
/// ключами — версией ЭТОГО ядра, из его линии: `1.15.0-lx.1-rc.5` по сравнению
/// новее любой `1.14.x-lx.N`, а ключей не знает, и порог из линии 1.14 уронил
/// бы на нём загрузку конфига.
const String? kFastFailMinCore = null;

/// Выключатель «Fast fail for unsupported traffic» пресета Traffic Processing.
/// Пока порог пуст, в окне правила его нет: он ничего бы не менял.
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
/// Ядро ниже [minCore] и ядро неизвестной версии ключей не получают:
/// неизвестный ключ валит загрузку конфига.
void applyFastFail(
  Map<String, dynamic> config, {
  required String coreVersion,
  required String? sniffOwner,
  bool enabled = true,
  String? minCore = kFastFailMinCore,
}) {
  if (!enabled) return;
  if (minCore == null || coreVersion.isEmpty) return;
  if (!coreAtLeast(coreVersion, minCore)) return;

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
