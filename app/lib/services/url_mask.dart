/// Маскирует URL подписки до `scheme://host/***`.
///
/// Провайдер-credentials обычно живут в path/token части URL
/// (`https://provider/sub/<secret>`), поэтому при выдаче в логи / debug
/// API / шеринг по умолчанию светим только host. Если нужен полный URL
/// (reveal=true в debug API) — caller сам решит.
///
/// Централизовано здесь (night T2-3), чтобы controllers не тянули
/// `debug/serializers/` только ради одной функции.
String maskSubscriptionUrl(String raw) {
  if (raw.isEmpty) return '';
  // §129 — файловая подписка: `file:<uuid>` не несёт секретов (это локальный
  // ключ кэша), но и хоста у него нет. Светим как `file:<local>`, не `***`.
  if (raw.startsWith('file:')) return 'file:<local>';
  final u = Uri.tryParse(raw);
  if (u == null) return '***';
  if (u.host.isEmpty) return '***';
  return '${u.scheme}://${u.host}/***';
}

/// Сайты, где страница открыта всем: ссылку на них не прячут («ссылки с
/// гитхаба, википедии и прочих публичных источников скрывать и кодировать не
/// надо», решение владельца 24.12.2026). У поставщика подписок ключ стоит прямо
/// в пути, поэтому остальные адреса сюда не относятся. Gist тоже: секретный по
/// адресу не отличить от открытого. Тот же список — у лаунчера, названия — в
/// `docs/AI_CHAT_PROTOCOL.md`.
const _publicHosts = {
  'github.com',
  'raw.githubusercontent.com',
  'gitlab.com',
  'codeberg.org',
  'bitbucket.org',
  't.me',
  '4pda.to',
  'youtube.com',
  'youtu.be',
  'play.google.com',
  'f-droid.org',
};
const _publicZones = ['.github.io', '.wikipedia.org'];

/// Параметр, которым открывают закрытое: `?token=` у raw.githubusercontent.com,
/// `secret`, `pass` в ссылке Telegram на прокси.
final _linkKeyRe = RegExp(
    r'[?&#;][^=&#;\s]*(?:token|key|secret|pass|pwd|sig|auth|session|code)'
    r'[^=&#;\s]*=([^&#;\s]+)',
    caseSensitive: false);

/// Ссылка внутри ссылки (`?url=https://…`), и закодированная тоже.
final _innerLinkRe =
    RegExp(r'[a-z][a-z0-9+.\-]*(?::|%3A)(?:/|%2F){2}[^&#;\s]+', caseSensitive: false);

/// Что скрыть в ссылке [url] на открытый сайт или в ссылке `tg://`: ключи в
/// параметрах и вписанную внутрь ссылку, если она не такая же открытая.
/// `null` — сайт не из списка, ссылка прячется как у подписки.
List<({int start, int end})>? publicLinkKeys(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return null;
  final web = u.scheme == 'https' || u.scheme == 'http';
  if (!web && u.scheme != 'tg') return null;
  final host = u.host.toLowerCase().replaceFirst(RegExp(r'^(?:www|m)\.'), '');
  if (web &&
      !_publicHosts.contains(host) &&
      !_publicZones.any(host.endsWith)) {
    return null;
  }
  final out = <({int start, int end})>[];
  for (final m in _innerLinkRe.allMatches(url, url.indexOf('://') + 3)) {
    String inner;
    try {
      inner = Uri.decodeComponent(m[0]!);
    } on ArgumentError {
      inner = '';
    }
    if (publicLinkKeys(inner)?.isEmpty ?? false) continue;
    out.add((start: m.start, end: m.end));
  }
  for (final m in _linkKeyRe.allMatches(url)) {
    final from = m.end - m[1]!.length;
    if (out.any((k) => from < k.end && m.end > k.start)) continue;
    out.add((start: from, end: m.end));
  }
  return out..sort((a, b) => a.start - b.start);
}

/// Адрес подписки для ответов API: ссылка на открытый сайт — целиком, кроме
/// пароля и ключей в параметрах; остальные — [maskSubscriptionUrl].
String shownSubscriptionUrl(String raw) {
  final keys = publicLinkKeys(raw);
  if (keys == null) return maskSubscriptionUrl(raw);
  var out = raw;
  for (final k in keys.reversed) {
    out = out.replaceRange(k.start, k.end, '***');
  }
  return out.replaceFirst(RegExp(r'://[^/?#\s@]+@'), '://***@');
}

/// §638 — скрыть сетевые адреса в произвольном тексте ошибки (IPv4, IPv6,
/// доменные имена) → `***`; порт и остальной текст остаются.
///
/// Нужен для `VPN_ERROR(tunnel_error)`: сырая ошибка ядра вида
/// `dial tcp 1.2.3.4:443: i/o timeout` уходит broadcast'ом любому
/// подписчику Automation и не должна раскрывать адрес сервера.
String maskNetworkAddresses(String raw) {
  if (raw.isEmpty) return raw;
  var s = raw.replaceAll(_bracketV6Re, '[***]');
  s = s.replaceAllMapped(_bareV6Re, (m) {
    final t = m[0]!;
    // Время `12:34:56` и подобное — не адрес: нужен `::` или ≥3 двоеточий.
    final colons = ':'.allMatches(t).length;
    return (t.contains('::') || colons >= 3) ? '***' : t;
  });
  s = s.replaceAll(_v4Re, '***');
  s = s.replaceAll(_hostRe, '***');
  return s;
}

final _bracketV6Re = RegExp(r'\[[0-9A-Za-z:.%]*:[0-9A-Za-z:.%]*\]');
final _bareV6Re =
    RegExp(r'(?<![\w:.])(?:[0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f]{0,4}(?![\w:])');
final _v4Re = RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b');
final _hostRe = RegExp(
    r'\b(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}\b');
