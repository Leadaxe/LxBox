import 'dart:io';

import '../punycode.dart';

/// Задача 822 — что человек написал в поле инструмента: домен или IP. Из
/// адреса сайта берётся имя, порт и путь отбрасываются.
class NetTarget {
  const NetTarget(this.value, {this.ip});

  /// Домен строчными в ASCII без точки в конце или IP.
  final String value;
  final InternetAddress? ip;

  bool get isIp => ip != null;
  String get kind => isIp ? 'ip' : 'domain';

  /// `null` — ни домен, ни IP. Слово без точки — не сайт, кроме `localhost`.
  static NetTarget? parse(String input) {
    var s = input.trim();
    if (s.isEmpty || s.contains(RegExp(r'\s'))) return null;
    final scheme = s.indexOf('://');
    if (scheme >= 0) s = s.substring(scheme + 3);
    s = s.split(RegExp(r'[/?#]')).first;
    s = s.substring(s.lastIndexOf('@') + 1);
    final bracketed = RegExp(r'^\[([^\]]+)\](?::\d+)?$').firstMatch(s);
    if (bracketed != null) s = bracketed[1]!;
    if (InternetAddress.tryParse(s) case final a?) {
      return NetTarget(a.address, ip: a);
    }
    s = s.replaceFirst(RegExp(r':\d+$'), '');
    if (InternetAddress.tryParse(s) case final a?) {
      return NetTarget(a.address, ip: a);
    }
    s = domainToAscii(s.toLowerCase());
    if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    final labels = s.split('.');
    if (s.isEmpty ||
        s.length > 253 ||
        labels.length < 2 && s != 'localhost' ||
        labels.any((l) => l.isEmpty || l.length > 63) ||
        !RegExp(r'^[a-z0-9._-]+$').hasMatch(s) ||
        // Только цифры — недописанный IP, а не домен.
        RegExp(r'^\d+$').hasMatch(labels.last)) {
      return null;
    }
    return NetTarget(s);
  }
}

/// Адрес внутри подсети [cidr] (без маски — ровно этот адрес). Кривая
/// запись — `false`.
bool ipInCidr(InternetAddress ip, String cidr) {
  final slash = cidr.indexOf('/');
  final net =
      InternetAddress.tryParse(slash < 0 ? cidr : cidr.substring(0, slash));
  if (net == null || net.type != ip.type) return false;
  final a = ip.rawAddress;
  final b = net.rawAddress;
  final bits =
      slash < 0 ? a.length * 8 : int.tryParse(cidr.substring(slash + 1)) ?? -1;
  if (bits < 0 || bits > a.length * 8) return false;
  for (var i = 0; i < bits ~/ 8; i++) {
    if (a[i] != b[i]) return false;
  }
  final rest = bits % 8;
  if (rest == 0) return true;
  final shift = 8 - rest;
  return a[bits ~/ 8] >> shift == b[bits ~/ 8] >> shift;
}

const _privateNets = [
  '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '100.64.0.0/10',
  '169.254.0.0/16', 'fc00::/7', 'fe80::/10', //
];
const _stubNets = ['0.0.0.0/8', '127.0.0.0/8', '::/128', '::1/128'];

/// Адрес домашней или внутренней сети.
bool isPrivateIp(InternetAddress ip) => _privateNets.any((n) => ipInCidr(ip, n));

/// Адрес-заглушка: по нему сайта быть не может.
bool isStubIp(InternetAddress ip) => _stubNets.any((n) => ipInCidr(ip, n));
