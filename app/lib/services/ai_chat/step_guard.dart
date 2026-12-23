import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../models/tunnel_status.dart';
import '../../vpn/box_vpn_client.dart';
import '../settings_storage.dart';
import '../snapshots/snapshot_service.dart';

/// Чем приложение занято вокруг изменений помощника.
enum AiGuardPhase { idle, checking, waitingNetwork, restoring }

/// Есть ли связь с помощником; [noNetwork] — у телефона нет сети вовсе.
enum AiLink { ok, lost, noNetwork }

/// Сроки проверки связи после изменений.
final class AiGuardTimes {
  const AiGuardTimes({
    this.pingEvery = const Duration(seconds: 3),
    this.pingFor = const Duration(seconds: 30),
    this.networkEvery = const Duration(seconds: 1),
    this.networkFor = const Duration(seconds: 30),
    this.lateEvery = const Duration(seconds: 10),
  });

  final Duration pingEvery;
  final Duration pingFor;
  final Duration networkEvery;
  final Duration networkFor;

  /// Как часто смотреть, не вернулась ли сеть, когда проверка отложена.
  final Duration lateEvery;
}

/// Что откату нужно от приложения; в тестах — подставное.
class AiStepSystem {
  const AiStepSystem();

  Future<void> take(String name) => SnapshotService.I.take(name);

  /// `null` — вернулось всё; иначе настройки вернулись, а VPN нет, и почему.
  Future<String?> restore(String name) async {
    final s = await SnapshotService.I.read(name);
    if (s == null) throw StateError('snapshot is gone');
    try {
      await SnapshotService.I.restore(s);
      return null;
    } on SnapshotVpnError catch (e) {
      return 'VPN: ${e.reason}';
    }
  }

  Future<void> delete(String name) => SnapshotService.I.delete(name);

  /// Дождаться, пока VPN поднимется или остановится.
  Future<void> vpnSettled() async {
    final limit = DateTime.now().add(const Duration(seconds: 60));
    while (DateTime.now().isBefore(limit)) {
      final s = await BoxVpnClient().getVpnStatus();
      if (s != TunnelStatus.connecting && s != TunnelStatus.stopping) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  /// Есть ли у телефона сеть под туннелем. Не узнали — считаем, что есть.
  Future<bool> hasNetwork() async {
    try {
      final nets = await BoxVpnClient().getNetworkFacts();
      return nets.isEmpty ||
          nets.any((n) => n['type'] != 'vpn' && n['internet'] == true);
    } catch (_) {
      return true;
    }
  }

  /// Отпечаток того, что мог поменять человек: настройки, выбранные серверы,
  /// VPN включён или выключен.
  Future<String> fingerprint() async {
    await SettingsStorage.flushToDisk();
    final up =
        await BoxVpnClient().getVpnStatus() == TunnelStatus.connected;
    return aiStateFingerprint(await SettingsStorage.exportRaw(),
        await SnapshotService.I.currentPicks(), up);
  }
}

/// Поля, которые приложение пишет само: обновление подписок и журнал сетей
/// Wi-Fi. Забытое здесь поле стоит лишнего вопроса, но не потерянной правки.
const _ownFields = {
  'meta',
  'last_updated',
  'last_update_attempt',
  'last_update_status',
  'last_node_count',
  'total_node_count',
  'consecutive_fails',
  'warnings',
  'last_seen',
};

@visibleForTesting
String aiStateFingerprint(
    Map<String, dynamic> settings, Map<String, String> picks, bool vpnUp) {
  Object? clean(Object? v) => switch (v) {
        final Map m => {
            for (final k in m.keys.map((k) => '$k').toList()..sort())
              if (!_ownFields.contains(k))
                // Отметки выключенных узлов обновление переставляет по времени:
                // важно, какие узлы выключены.
                k: k == 'disabled' && m[k] is Map
                    ? ((m[k] as Map).keys.map((x) => '$x').toList()..sort())
                    : clean(m[k]),
          },
        final List l => [for (final x in l) clean(x)],
        _ => v,
      };
  return sha256
      .convert(utf8.encode(
          jsonEncode([clean(settings), clean(picks), vpnUp])))
      .toString();
}
