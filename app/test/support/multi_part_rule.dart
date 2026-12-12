/// Пример владельца (12.12.2026): одно правило из семи частей — шесть подмен
/// адреса `route-options` и маршрут IPv6-подсетей Telegram в `warp-v6`.
library;

const String kOwnerTelegramV6 = '''
[
  {"ip_cidr":["149.154.175.53/32","149.154.175.50/32"],"action":"route-options","override_address":"2001:b28:f23d:f001::a"},
  {"ip_cidr":["149.154.167.51/32","149.154.167.50/32"],"action":"route-options","override_address":"2001:67c:4e8:f002::a"},
  {"ip_cidr":["149.154.167.151/32"],"action":"route-options","override_address":"2001:67c:4e8:f002::b"},
  {"ip_cidr":["149.154.175.100/32"],"action":"route-options","override_address":"2001:b28:f23d:f003::a"},
  {"ip_cidr":["149.154.167.91/32","149.154.167.92/32"],"action":"route-options","override_address":"2001:67c:4e8:f004::a"},
  {"ip_cidr":["91.108.56.130/32","91.108.56.100/32"],"action":"route-options","override_address":"2001:b28:f23f:f005::a"},
  {"ip_cidr":["2001:b28:f23d::/48","2001:b28:f23c::/48","2001:b28:f23f::/48","2001:67c:4e8::/48","2a0a:f280::/32"],"action":"route","outbound":"warp-v6"}
]''';

/// Тот же пример, седьмая часть ведёт в Направление правила (`@outbound`,
/// контракт 1.1.216).
final String kOwnerTelegramViaOut =
    kOwnerTelegramV6.replaceFirst('"outbound":"warp-v6"', '"outbound":"@outbound"');
