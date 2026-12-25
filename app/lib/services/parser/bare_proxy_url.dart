/// Задача 821 — обычный адрес `http(s)://`, который на деле HTTP(S)-прокси:
/// пути и параметров нет, а порт или логин написаны явно. Ответ — та же ссылка
/// схемой прокси (логин, пароль и имя после `#` как написаны), иначе `null`.
///
/// Путь или параметры — другой протокол с похожей записью (TrustTunnel, naive),
/// подписка или ссылка на сайт. Порт ищется в тексте: `Uri` считает `:443` у
/// `https` незаданным.
String? proxyLinkOfBareUrl(String url) {
  if (!url.startsWith('http')) return null;
  final m = _bareHostUrl.firstMatch(url);
  if (m == null) return null;
  final authority = m.group(2)!;
  if (!authority.contains('@') && !_explicitPort.hasMatch(authority)) {
    return null;
  }
  return 'proxy-${m.group(1)}://$authority${m.group(3) ?? ''}';
}

final _bareHostUrl = RegExp(r'^(https?)://([^/?#\s]+)/?(#.*)?$');
final _explicitPort = RegExp(r'^(?:\[[^\]]+\]|[^:\[\]]+):\d+$');
