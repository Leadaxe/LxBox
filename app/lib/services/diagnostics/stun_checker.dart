import '../../vpn/cc_channel.dart';
import 'connection_test.dart';
import 'stun_test.dart';

/// §774 — STUN-проверка боевым ядром для вкладки STUN [UDP] раздела
/// Diagnostics: экраны не ходят в канал ядра сами (граница слоёв).
class StunChecker {
  StunChecker({CcChannel? cc}) : _cc = cc ?? CcChannel.instance;

  final CcChannel _cc;

  /// Фазы идущей проверки.
  Stream<StunProgress> get progress => _cc.stunProgress;

  /// Этапы проверки по правилам маршрутизации (пустой тег, ядро lx.42+).
  Stream<TestStage> get stages => _cc.stunStages;

  /// Проверка [server] через исходящий [tag] ("" — по правилам маршрутизации).
  Future<StunResult> run({required String server, String tag = ''}) =>
      _cc.stunTest(server: server, tag: tag);

  /// Отмена идущей проверки.
  Future<void> stop() => _cc.stopStunTest();
}
