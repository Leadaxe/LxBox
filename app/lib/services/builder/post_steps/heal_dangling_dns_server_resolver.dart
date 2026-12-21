part of '../post_steps.dart';

/// Post-step: §680 — `domain_resolver` DNS-сервера на неэмитированный тег.
///
/// ПРОБЛЕМА: после §680 список DNS-серверов принадлежит пользователю, тег,
/// на который ссылается `domain_resolver` (var `dom_resolver` шаблонного
/// сервера, inline-ключ), может в список не входить: новая версия шаблона
/// сменила дефолт var на сервер, которого у пользователя нет. Гарда в
/// [resolveTemplateDnsServerBody] нет — ядро отвергло бы конфиг на старте.
/// Лок «used by» закрывает только пользовательское удаление.
///
/// РЕШЕНИЕ: ключ `domain_resolver` (строка или `{server, …}`), указывающий на
/// тег вне `dns.servers`, снимается с предупреждением сборки. Ядро тогда
/// берёт `route.default_domain_resolver`. Ссылки на серверы, выпавшие из-за
/// висячего detour, сюда не доходят — их раньше лечит
/// [healDetourDroppedDnsRefs].
///
/// Мутирует [config]. Возвращает тексты предупреждений.
List<String> healDanglingDnsServerResolvers(Map<String, dynamic> config) {
  final dns = config['dns'];
  if (dns is! Map<String, dynamic>) return const [];
  final servers = dns['servers'];
  if (servers is! List) return const [];
  final tags = <String>{
    for (final s in servers)
      if (s is Map && s['tag'] is String) s['tag'] as String,
  };
  final warnings = <String>[];
  for (final s in servers) {
    if (s is! Map<String, dynamic>) continue;
    final ref = domainResolverServer(s['domain_resolver']);
    if (ref == null || tags.contains(ref)) continue;
    s.remove('domain_resolver');
    warnings.add(
        "DNS server '${s['tag']}': domain_resolver '$ref' dropped (not in list)");
  }
  return warnings;
}

/// Post-step: §695 итерация 4 — `domain_resolver` узла (`outbounds[]`,
/// `endpoints[]`) на тег вне `dns.servers`: сервер выключен, удалён или это
/// группа, опустевшая в сборке. Ядро не стартует на висячей ссылке.
///
/// Ссылка переводится на `route.default_domain_resolver` этого конфига
/// (после замены §419 — он уже указывает на существующий сервер); форма
/// значения (строка или `{server, …}`) сохраняется. Нет резолвера по
/// умолчанию — ключ снимается, ядро берёт свой. Только в конфиге: тело узла
/// в настройках не меняется, включённый сервер вернёт ссылку.
///
/// Вызывать после [healDanglingDnsResolvers]. Мутирует [config].
/// Возвращает тексты предупреждений.
List<String> healDanglingNodeDomainResolvers(Map<String, dynamic> config) {
  final dns = config['dns'];
  if (dns is! Map<String, dynamic>) return const [];
  final tags = <String>{
    for (final s in (dns['servers'] as List<dynamic>? ?? const []))
      if (s is Map && s['tag'] is String) s['tag'] as String,
  };
  final route = config['route'];
  final fallback = route is Map<String, dynamic>
      ? domainResolverServer(route['default_domain_resolver'])
      : null;
  final to = fallback != null && tags.contains(fallback) ? fallback : null;
  final warnings = <String>[];
  for (final section in const ['outbounds', 'endpoints']) {
    for (final o in (config[section] as List<dynamic>? ?? const [])) {
      if (o is! Map<String, dynamic>) continue;
      final value = o['domain_resolver'];
      final ref = domainResolverServer(value);
      if (ref == null || tags.contains(ref)) continue;
      final where = '$section "${o['tag'] ?? ''}"';
      if (to == null) {
        o.remove('domain_resolver');
        warnings.add("$where: domain_resolver '$ref' dropped (not in the "
            'config)');
      } else {
        o['domain_resolver'] = withDomainResolverServer(value, to);
        warnings.add("$where: domain_resolver '$ref' switched to '$to' in "
            'this config (not in the config)');
      }
    }
  }
  return warnings;
}
