/// Адреса в записи «слова через пробел» → CIDR (контракт 1.1.251,
/// нормализаторы `cidr_netmask` и `cidr_ifconfig`). Пустой ответ — значения
/// нет: слово не адрес либо маска негодна.
library;

import 'dart:io' show InternetAddress, InternetAddressType;
import 'dart:typed_data' show Uint8List;

/// «сеть [маска] [шлюз …]» → сеть в CIDR. Маска — непрерывная; без неё —
/// один адрес; запись, уже несущая `/`, остаётся. Слово `net_gateway` или
/// `net_gateway_ipv6` где угодно после первого — маршрут мимо туннеля, в
/// туннель такая строка не ведёт (контракт 1.1.252).
String cidrFromNetmask(String value) {
  final words = _words(value);
  if (words.isEmpty) return '';
  if (words
      .skip(1)
      .any((w) => w == 'net_gateway' || w == 'net_gateway_ipv6')) {
    return '';
  }
  final slash = words[0].indexOf('/');
  if (slash >= 0) {
    final addr = InternetAddress.tryParse(words[0].substring(0, slash));
    final tail = words[0].substring(slash + 1);
    final bits = _prefixRe.hasMatch(tail) ? int.parse(tail) : -1;
    if (addr == null || bits < 0 || bits > addr.rawAddress.length * 8) {
      return '';
    }
    return _masked(addr, bits);
  }
  final addr = InternetAddress.tryParse(words[0]);
  if (addr == null) return '';
  var bits = addr.rawAddress.length * 8;
  if (words.length > 1 && _isV4(addr) && words[1] != 'default') {
    final ones = _maskBits(words[1]);
    if (ones == null) return '';
    bits = ones;
  }
  return _masked(addr, bits);
}

/// «свой адрес, маска либо адрес другой стороны» → свой адрес в CIDR.
/// Второе слово — маска, когда это непрерывная маска (`255.…`); иначе это
/// другая сторона точка-точка, и префикс — один адрес.
String cidrFromIfconfig(String value) {
  final words = _words(value);
  final addr = words.isEmpty ? null : InternetAddress.tryParse(words[0]);
  if (addr == null) return '';
  var bits = addr.rawAddress.length * 8;
  if (words.length > 1 && _isV4(addr) && words[1].startsWith('255.')) {
    bits = _maskBits(words[1]) ?? bits;
  }
  return '${addr.address}/$bits';
}

final RegExp _space = RegExp(r'\s+');
final RegExp _prefixRe = RegExp(r'^(0|[1-9]\d{0,2})$');

List<String> _words(String v) {
  final t = v.trim();
  return t.isEmpty ? const [] : t.split(_space);
}

bool _isV4(InternetAddress a) => a.type == InternetAddressType.IPv4;

/// Длина непрерывной маски IPv4; `null` — это не маска.
int? _maskBits(String word) {
  final a = InternetAddress.tryParse(word);
  if (a == null || !_isV4(a)) return null;
  final m = a.rawAddress.fold(0, (acc, b) => (acc << 8) | b);
  final host = ~m & 0xffffffff;
  return (host & (host + 1)) == 0 ? 32 - host.bitLength : null;
}

String _masked(InternetAddress a, int bits) {
  final raw = Uint8List.fromList(a.rawAddress);
  for (var i = 0; i < raw.length; i++) {
    final keep = (bits - i * 8).clamp(0, 8);
    raw[i] &= (0xff << (8 - keep)) & 0xff;
  }
  return '${InternetAddress.fromRawAddress(raw).address}/$bits';
}
