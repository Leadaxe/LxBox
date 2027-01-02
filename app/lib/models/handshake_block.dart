/// Ключи Handshake detour узла WARP MASQUE и блок `handshake` ядра.
///
/// Внутри приложения ключи плоские: в записи, в теле узла, в графе и до конца
/// сборки. Ядро с [kHandshakeBlockMinCore] берёт их блоком `handshake`:
/// складывает [foldHandshake] последним шагом сборки, а блок, вписанный в JSON
/// узла, раскладывает [unfoldHandshake] на чтении.
library;

const String kHandshakeDetourKey = 'handshake_detour';

/// Соединение по прямой линии до перехода на неё (`HandshakeWarmup`).
const String kHandshakeWarmupKey = 'handshake_detour_warmup';

/// Путь через jump-сервер (`HandshakeMode`).
const String kHandshakeModeKey = 'handshake_detour_mode';

const String kHandshakeBlockKey = 'handshake';

/// Ядро с блоком и с режимом; ядро младше блок не загружает.
const String kHandshakeBlockMinCore = '1.15.0-lx.1-rc.19';

/// Плоский ключ → ключ в блоке.
const Map<String, String> _inBlock = {
  kHandshakeDetourKey: 'detour',
  kHandshakeWarmupKey: 'warmup',
  kHandshakeModeKey: 'mode',
};

bool isMasqueBody(Map<String, dynamic> body) =>
    body['type'] == 'masque' || body['type'] == 'masque-client';

/// Тег jump-сервера в записи конфига, плоским ключом или блоком; `null` — не
/// задан.
String? handshakeDetourOf(Map<String, dynamic> body) {
  final block = body[kHandshakeBlockKey];
  for (final v in [
    body[kHandshakeDetourKey],
    if (block is Map && isMasqueBody(body)) block['detour'],
  ]) {
    if (v is String && v.isNotEmpty) return v;
  }
  return null;
}

/// Блок `handshake` узла [body] → плоские ключи, на месте. Записаны оба вида —
/// действует блок. Плоский `handshake_detour` остаётся, только если тега в блоке
/// нет: потеряв его, узел вышел бы со своей страной. Незнакомый ключ блока и
/// блок не объектом снимаются: ядро отвергло бы весь конфиг. `false` — блока нет.
bool unfoldHandshake(Map<String, dynamic> body) {
  if (!body.containsKey(kHandshakeBlockKey) || !isMasqueBody(body)) return false;
  final block = body.remove(kHandshakeBlockKey);
  if (block is! Map) return true;
  body
    ..remove(kHandshakeWarmupKey)
    ..remove(kHandshakeModeKey);
  for (final e in _inBlock.entries) {
    final v = block[e.value];
    if (v != null) body[e.key] = v;
  }
  return true;
}

/// Плоские ключи узла [body] → блок `handshake`, на месте. «auto» — то же, что
/// без ключа, и не пишется; пустого блока нет.
void foldHandshake(Map<String, dynamic> body) {
  unfoldHandshake(body);
  final block = <String, dynamic>{};
  for (final e in _inBlock.entries) {
    final v = body.remove(e.key);
    if (v != null && v != '' && (e.key == kHandshakeDetourKey || v != 'auto')) {
      block[e.value] = v;
    }
  }
  if (block.isNotEmpty) body[kHandshakeBlockKey] = block;
}
