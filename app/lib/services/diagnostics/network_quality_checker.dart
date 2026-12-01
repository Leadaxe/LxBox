import '../../vpn/cc_channel.dart';
import 'network_quality.dart';

/// §778 — тест качества сети боевым ядром для вкладки Network Quality раздела
/// Diagnostics: экраны не ходят в канал ядра сами (граница слоёв).
class NetworkQualityChecker {
  NetworkQualityChecker({CcChannel? cc}) : _cc = cc ?? CcChannel.instance;

  final CcChannel _cc;

  /// Ход идущего теста: фаза и цифры.
  Stream<NetworkQualityReport> get progress => _cc.networkQualityProgress;

  /// Тест через исходящий [tag] с конфигом [configUrl].
  Future<NetworkQualityReport> run({required String configUrl, required String tag}) =>
      _cc.networkQualityTest(configUrl: configUrl, tag: tag);

  /// Отмена идущего теста.
  Future<void> stop() => _cc.stopNetworkQualityTest();
}
