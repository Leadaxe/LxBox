import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart' show X25519;

import '../usage_stats/usage_identity.dart' show newUsageId;

/// Задача 822 — ключи, которые создаёт само приложение: пара WireGuard и UUID.
/// Ни ядро, ни сеть не участвуют; созданное нигде не сохраняется.

typedef WireguardKeys = ({String privateKey, String publicKey});

/// Закрытый ключ — не 32 байта в base64. Сам ключ в текст не попадает.
class InvalidPrivateKey implements Exception {
  const InvalidPrivateKey();
  @override
  String toString() => 'private_key: 32 bytes in base64 are needed';
}

List<int> _secureBytes(int n) {
  final r = Random.secure();
  return [for (var i = 0; i < n; i++) r.nextInt(256)];
}

/// Новая пара в том виде, в каком её пишет `wg genkey` / `wg pubkey`.
Future<WireguardKeys> newWireguardKeys() async {
  final k = _secureBytes(32);
  k[0] &= 248;
  k[31] = (k[31] & 127) | 64;
  final private = base64.encode(k);
  return (privateKey: private, publicKey: await wireguardPublicKey(private));
}

/// Открытый ключ по закрытому.
Future<String> wireguardPublicKey(String privateKey) async {
  final List<int> seed;
  try {
    seed = base64.decode(base64.normalize(privateKey.trim()));
  } on FormatException {
    throw const InvalidPrivateKey();
  }
  if (seed.length != 32) throw const InvalidPrivateKey();
  final pair = await X25519().newKeyPairFromSeed(seed);
  final public = await pair.extractPublicKey();
  return base64.encode(public.bytes);
}

/// UUID v4 для VLESS, VMess и TUIC: это ключ, случайность криптостойкая
/// (`newUuidV4` для id записей — обычная).
String newSecretUuid() => newUsageId();
