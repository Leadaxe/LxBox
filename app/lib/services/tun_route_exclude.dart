/// §691 — почему строка «Bypass the tunnel» не применяется. Одна проверка на
/// сборку (`healTunRouteExclude`) и на знак под полем в VPN Settings.
sealed class TunExcludeProblem {
  const TunExcludeProblem();
}

/// Не CIDR (адрес + `/N`): ядро не стартует на разборе префикса.
final class TunExcludeNotRange extends TunExcludeProblem {
  const TunExcludeNotRange();
}

/// Накрывает адрес самого TUN; [address] — этот адрес без маски.
final class TunExcludeCoversTunnel extends TunExcludeProblem {
  const TunExcludeCoversTunnel(this.address);

  final String address;
}

/// Причина для строки [line] при адресах TUN [own] (CIDR); null — годна.
TunExcludeProblem? tunExcludeProblem(String line, Iterable<String> own) {
  final prefix = TunPrefix.parse(line);
  if (prefix == null) return const TunExcludeNotRange();
  for (final a in own) {
    final tun = TunPrefix.parse(a.trim());
    if (tun != null && prefix.covers(tun.bytes)) {
      return TunExcludeCoversTunnel(a.trim().split('/').first);
    }
  }
  return null;
}

/// Префикс `адрес/N`: байты адреса и длина маски. Без `/N` — не префикс
/// (ядро `netip.ParsePrefix` его не примет).
class TunPrefix {
  const TunPrefix(this.bytes, this.bits);

  final List<int> bytes;
  final int bits;

  static TunPrefix? parse(String s) {
    final slash = s.indexOf('/');
    if (slash <= 0) return null;
    final host = s.substring(0, slash);
    final List<int> bytes;
    try {
      bytes = host.contains(':')
          ? Uri.parseIPv6Address(host)
          : Uri.parseIPv4Address(host);
    } on FormatException {
      return null;
    }
    final bits = int.tryParse(s.substring(slash + 1));
    if (bits == null || bits < 0 || bits > bytes.length * 8) return null;
    return TunPrefix(bytes, bits);
  }

  /// Адрес того же семейства, первые [bits] бит которого совпадают.
  bool covers(List<int> addr) {
    if (addr.length != bytes.length) return false;
    for (var i = 0; i < bits; i++) {
      final byte = i >> 3, mask = 0x80 >> (i & 7);
      if ((addr[byte] & mask) != (bytes[byte] & mask)) return false;
    }
    return true;
  }
}
