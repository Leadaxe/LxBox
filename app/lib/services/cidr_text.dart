/// Адрес или подсеть правила в виде, который разбирает ядро.
///
/// Адрес соединения показывается и копируется как `[v6]`, `[v6]:порт` или
/// `v4:порт`: скобки и порт снимаются, маска после скобок (`[v6]/48`)
/// сохраняется. Голому адресу дописывается `/32` (IPv4) или `/128` (IPv6).
/// Со скобками ядро правило не разбирает, и VPN не стартует.
String cidrOfAddressText(String s) {
  final bracketed = RegExp(r'^\[([^\]]*)\](?::\d+)?(/.*)?$').firstMatch(s);
  if (bracketed != null) s = '${bracketed[1]}${bracketed[2] ?? ''}';
  final v4Port = RegExp(r'^(\d{1,3}(?:\.\d{1,3}){3}):\d+$').firstMatch(s);
  if (v4Port != null) s = v4Port[1]!;
  if (!s.contains('/')) return s.contains(':') ? '$s/128' : '$s/32';
  return s;
}
