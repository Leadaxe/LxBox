// Задача 822 — ключи: известный вектор X25519 (RFC 7748 §6.1).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/diagnostics/key_tools.dart';

String _b64(String hex) => base64.encode([
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);

void main() {
  test('открытый ключ по закрытому', () async {
    final private = _b64(
        '77076d0a7318a57d3c16c17251b26645df4c2f92ebc0992ac177fba51db92c2a');
    final public = _b64(
        '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a');
    expect(await wireguardPublicKey(private), public);
    expect(await wireguardPublicKey(' ${private.replaceAll('=', '')}\n'), public);
  });

  test('не ключ — ошибка без самого текста', () async {
    for (final bad in ['', 'secret-text', base64.encode(List.filled(31, 7))]) {
      await expectLater(
          wireguardPublicKey(bad),
          throwsA(isA<InvalidPrivateKey>().having(
              (e) => '$e', 'text', bad.isEmpty ? isNotEmpty : isNot(contains(bad)))));
    }
  });

  test('новая пара: вид wg genkey, открытый соответствует закрытому', () async {
    final a = await newWireguardKeys();
    final b = await newWireguardKeys();
    expect(a.privateKey, isNot(b.privateKey));
    final raw = base64.decode(a.privateKey);
    expect([raw.length, raw[0] & 7, raw[31] >> 6], [32, 0, 1]);
    expect(await wireguardPublicKey(a.privateKey), a.publicKey);
  });

  test('UUID v4', () {
    final re = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
    expect(newSecretUuid(), matches(re));
    expect(newSecretUuid(), isNot(newSecretUuid()));
  });
}
