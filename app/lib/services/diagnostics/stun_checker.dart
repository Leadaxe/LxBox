import '../../vpn/cc_channel.dart';
import 'stun_test.dart';

/// §774 — STUN-проверка боевым ядром для вкладки STUN [UDP] раздела
/// Diagnostics: экраны не ходят в канал ядра сами (граница слоёв).
class StunChecker {
  StunChecker({CcChannel? cc}) : _cc = cc ?? CcChannel.instance;

  final CcChannel _cc;

  /// Фазы идущей проверки.
  Stream<StunProgress> get progress => _cc.stunProgress;

  /// Проверка [server] через исходящий [tag] ("" — исходящий по умолчанию).
  Future<StunResult> run({required String server, String tag = ''}) =>
      _cc.stunTest(server: server, tag: tag);

  /// Отмена идущей проверки.
  Future<void> stop() => _cc.stopStunTest();
}
