/// Задача 821 — обычный адрес `http(s)://`, который на деле HTTP(S)-прокси:
/// порт или логин написаны явно, пути нет, параметров нет, кроме единственного
/// `sni` у `https`. Ответ — та же ссылка схемой прокси (логин, пароль, `sni` и
/// имя после `#` как написаны), иначе `null`.
///
/// Путь или другие параметры — другой протокол с похожей записью (TrustTunnel,
/// naive), подписка или ссылка на сайт. Порт ищется в тексте: `Uri` считает
/// `:443` у `https` незаданным. Пустой `sni` — всё равно что не написан; `sni`
/// дважды или у `http` (TLS нет) — не прокси.
String? proxyLinkOfBareUrl(String url) {
  if (!url.startsWith('http')) return null;
  final m = _bareHostUrl.firstMatch(url);
  if (m == null) return null;
  final [scheme!, authority!, sni, name] = m.groups([1, 2, 3, 4]);
  if (!authority.contains('@') && !_explicitPort.hasMatch(authority)) {
    return null;
  }
  if (sni != null && scheme != 'https') return null;
  final query = sni == null || sni.isEmpty ? '' : '?sni=$sni';
  return 'proxy-$scheme://$authority$query${name ?? ''}';
}

final _bareHostUrl =
    RegExp(r'^(https?)://([^/?#\s]+)/?(?:\?sni=([^&#\s]*))?(#.*)?$');
final _explicitPort = RegExp(r'^(?:\[[^\]]+\]|[^:\[\]]+):\d+$');

/// Задача 821 — вставлены две и больше строк, и каждая — прокси по
/// [proxyLinkOfBareUrl]: тот же список ссылками прокси. Строки-комментарии `#`
/// пропускаются. Иначе `null`: одиночный
/// адрес и смесь с другими строками остаются на прежнем пути.
String? proxyListOfBareUrls(String text) {
  final links = <String>[];
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final link = proxyLinkOfBareUrl(line);
    if (link == null) return null;
    links.add(link);
  }
  return links.length < 2 ? null : links.join('\n');
}
