import 'package:flutter/foundation.dart';

/// 801 (часть 2) — плашка «обновились подписки / наборы правил» после
/// автоматического обновления, которое не перезапускало туннель.
///
/// Живёт только в памяти: перезапуск приложения её забывает. Гаснет по тапу
/// или крестику и при успешном старте / reload'е VPN (обновление применено).
class SourceUpdateNotice extends ChangeNotifier {
  SourceUpdateNotice._();
  static final SourceUpdateNotice I = SourceUpdateNotice._();

  bool _subscriptions = false;
  bool _ruleSets = false;
  int _servers = 0;

  bool get active => _subscriptions || _ruleSets;
  bool get subscriptions => _subscriptions;
  bool get ruleSets => _ruleSets;

  /// Узлов включённых подписок на момент последнего автообновления подписок.
  int get servers => _servers;

  void reportSubscriptions(int servers) {
    _subscriptions = true;
    _servers = servers;
    notifyListeners();
  }

  void reportRuleSets() {
    _ruleSets = true;
    notifyListeners();
  }

  void clear() {
    if (!active) return;
    _subscriptions = false;
    _ruleSets = false;
    notifyListeners();
  }
}
