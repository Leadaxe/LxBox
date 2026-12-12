import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/stop_reason.dart';
import '../vpn/box_vpn_client.dart';

/// Плашка «Stopped: <причина>» сверху главного экрана: VPN остановлен, потому что
/// ядро не поднялось (старт или перезапуск отказал). Текст — причина, которую
/// служба VPN показала в уведомлении.
///
/// Источники: событие остановки, пока окно открыто, и запись службы VPN
/// ([BoxVpnClient.getLastCoreStop]) при открытии окна — тапом по уведомлению
/// об ошибке или с иконки. Гаснет крестиком (запись службы тоже снимается),
/// новым стартом и подъёмом VPN.
class CoreStopNotice extends ChangeNotifier {
  CoreStopNotice._();
  static final CoreStopNotice I = CoreStopNotice._();

  String _message = '';

  /// Причина остановки; пусто — плашки нет.
  String get message => _message;
  bool get active => _message.isNotEmpty;

  void show(String message) {
    if (message.isEmpty || message == _message) return;
    _message = message;
    notifyListeners();
  }

  /// Скрыть плашку (старт, подъём VPN). Запись службы снимает сама служба на
  /// удачном старте.
  void hide() {
    if (_message.isEmpty) return;
    _message = '';
    notifyListeners();
  }

  /// Крестик: плашку скрыть и запись службы снять — при следующем открытии
  /// окна она не вернётся.
  void dismiss({BoxVpnClient? vpn}) {
    hide();
    unawaited((vpn ?? BoxVpnClient.I).clearLastCoreStop());
  }

  /// Окно открылось при опущенном VPN: показать причину, если служба её
  /// сохранила.
  Future<void> pull({BoxVpnClient? vpn}) async {
    final m = await (vpn ?? BoxVpnClient.I).getLastCoreStop();
    if (m == null) return;
    // Тот же вид, что у события остановки, пока окно открыто
    // («Stopped: …» в языке приложения).
    final reason = StopReason.fromEvent(revoked: false, errorReason: m);
    if (reason != null) show(reason.message());
  }

  @visibleForTesting
  void resetForTest() => _message = '';
}
