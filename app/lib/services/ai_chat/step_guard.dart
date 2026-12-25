import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../controllers/home_controller.dart';
import '../../models/tunnel_status.dart';
import '../../vpn/box_vpn_client.dart';
import '../config_dirty_check.dart';
import '../config_staleness.dart';
import '../core_reject/core_reject_state.dart';
import '../debug/debug_registry.dart';
import '../pending_group_picks.dart';
import '../settings_storage.dart';
import '../snapshots/snapshot_service.dart';

/// Чем приложение занято вокруг изменений помощника.
/// [inLine] — ждёт, пока настройки меняет другой разговор.
enum AiGuardPhase { idle, inLine, checking, waitingNetwork, restoring }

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
    this.vpnGrace = const Duration(seconds: 3),
  });

  final Duration pingEvery;
  final Duration pingFor;
  final Duration networkEvery;
  final Duration networkFor;

  /// Как часто смотреть, не вернулась ли сеть, когда проверка отложена.
  final Duration lateEvery;

  /// Сколько ждать, пока команда VPN без `wait` хотя бы начнётся: до этого
  /// проверка прошла бы ещё через прежнее соединение.
  final Duration vpnGrace;
}

/// VPN до пачки: по нему видно, что перезапуск ядра заказан и не кончился.
typedef AiVpnMark = ({int reloadsSent, int? reloadsDone, TunnelStatus status});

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

  /// Цел ли снапшот: сборка с одним разговором, запущенная между делом, стирает
  /// чужие.
  Future<bool> has(String name) async =>
      await SnapshotService.I.read(name) != null;

  Future<AiVpnMark> vpnMark() async => (
        reloadsSent: DebugRegistry.I.home?.reloadCount ?? 0,
        reloadsDone: await BoxVpnClient().getReloadsDone(),
        status: await BoxVpnClient().getVpnStatus(),
      );

  /// Отметка «сколько раз VPN подключался» — чтобы узнать, не включал ли его
  /// потом человек.
  Object? vpnStarts() {
    final home = DebugRegistry.I.home;
    return (home, home?.connectCount ?? 0);
  }

  /// Остался ли VPN выключенным с отметки [starts]: сейчас выключен, никто его
  /// не включал и чужой VPN не занял место. Идущую остановку дождаться.
  Future<bool> vpnLeftOff(Object? starts) async {
    final vpn = BoxVpnClient();
    var status = await vpn.getVpnStatus();
    for (var i = 0; i < 50 && status == TunnelStatus.stopping; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      status = await vpn.getVpnStatus();
    }
    if (status != TunnelStatus.disconnected) return false;
    if (starts is! (HomeController?, int)) return false;
    final home = DebugRegistry.I.home;
    // Импорт бэкапа пересоздаёт главный экран: у нового счёт с нуля.
    final before = identical(home, starts.$1) ? starts.$2 : 0;
    return (home?.connectCount ?? 0) == before &&
        !await vpn.isForeignVpnActive();
  }

  /// Дождаться, пока VPN поднимется, остановится или кончит перезапуск,
  /// заказанный после [mark]. Ответ — менялось ли с VPN что-нибудь.
  /// [starting] — старт заказан: выключенный VPN — ещё не итог.
  Future<bool> vpnSettled(AiVpnMark mark, {bool starting = false}) async {
    final from = DateTime.now();
    final limit = from.add(const Duration(seconds: 60));
    while (true) {
      final now = await vpnMark();
      final sent = now.reloadsSent - mark.reloadsSent;
      final done = (now.reloadsDone ?? 0) - (mark.reloadsDone ?? 0);
      final busy = now.status == TunnelStatus.connecting ||
          now.status == TunnelStatus.stopping ||
          starting &&
              now.status == TunnelStatus.disconnected &&
              DateTime.now().difference(from) < const Duration(seconds: 10) ||
          // Статус при перезапуске ядра не меняется.
          now.status == TunnelStatus.connected && sent > 0 && done < sent;
      if (!busy || DateTime.now().isAfter(limit)) {
        final moved = sent > 0 || done > 0 || now.status != mark.status;
        if (moved && now.status == TunnelStatus.connected) await _picksGiven();
        return moved;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  /// Служба отдаёт ядру выбор серверов не сразу после подъёма: до этого
  /// отпечаток увидел бы прежний.
  Future<void> _picksGiven() async {
    for (var i = 0; i < 30; i++) {
      final left = await PendingGroupPicks.read();
      if (left.values.every((m) => m.isEmpty)) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  /// Работает ли VPN на том, что сейчас сохранено. Пока нет, проверка связи
  /// ничего не говорит об изменениях: оборвать её они могут позже.
  /// [wait] — дождаться ядра, если оно как раз перезапускается; иначе ответ
  /// «ещё нет».
  Future<bool> applied({bool wait = true}) async {
    HomeController? home;
    for (var i = 0; i < 50; i++) {
      home = DebugRegistry.I.home;
      if (home == null ||
          SettingsStorage.configDirty ||
          await BoxVpnClient().getVpnStatus() != TunnelStatus.connected) {
        return false;
      }
      final saved = await ConfigDirtyCheck.readSavedConfig();
      if (saved == null) return false;
      switch (await home.savedConfigVerdict(saved)) {
        case StalenessVerdict.fresh:
          return true;
        case StalenessVerdict.stale:
          return false;
        case StalenessVerdict.unknown: // ядро ещё перезапускается
          if (!wait) return false;
          await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    return home != null && !home.state.configChangedNeedRestart;
  }

  /// Выполнить пачку [body] и заметить правки настроек, которые сделала не она:
  /// человек мог уйти с экрана чата и менять их сам.
  Future<T> watched<T>(Future<T> Function() body, void Function() onEdit) async {
    String? last;
    String of(Map<String, dynamic> s) => aiStateFingerprint(s, const {}, false);
    last = of(await SettingsStorage.exportRaw());
    SettingsStorage.saveObserver = (s) {
      final next = of(s);
      if (next == last) return;
      last = next;
      if (Zone.current[#aiBatch] != true) onEdit();
    };
    SettingsStorage.editObserver = () {
      if (Zone.current[#aiBatch] != true) onEdit();
    };
    try {
      return await runZoned(body, zoneValues: {#aiBatch: true});
    } finally {
      SettingsStorage.saveObserver = null;
      SettingsStorage.editObserver = null;
    }
  }

  /// Есть ли у телефона сеть под туннелем. Не узнали — считаем, что есть.
  Future<bool> hasNetwork() async {
    try {
      return await BoxVpnClient().hasNetwork() ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Отпечаток того, что мог поменять человек: настройки, выбранные серверы,
  /// VPN включён или выключен.
  Future<String> fingerprint() async {
    // Страховка старта ещё выключает негодные серверы: это не правка человека.
    for (var i = 0; i < 300 && CoreRejectState.I.guardActive; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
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
  'wifi_history',
};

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
  String sha(Object? v) =>
      sha256.convert(utf8.encode(jsonEncode(v))).toString();
  return [
    sha(clean(settings)),
    picks.isEmpty ? '' : sha(clean(picks)),
    vpnUp ? 'on' : 'off',
  ].join(':');
}

/// Настройки — из [settings], снятого сразу после пачки; выбор серверов и VPN —
/// из [later], когда VPN успокоился.
String aiPrintOf({required String settings, required String later}) {
  final a = settings.split(':'), b = later.split(':');
  return a.length == 3 && b.length == 3 ? '${a[0]}:${b[1]}:${b[2]}' : settings;
}

/// Выбранные серверы в отпечатке.
String aiPicksOf(String print) =>
    print.split(':').elementAtOrNull(1) ?? '';

/// Менял ли человек что-то между отпечатками. [vpn] — считать ли правкой
/// включённый или выключенный VPN: сразу после изменений он мог упасть и сам,
/// от них же. Выбор серверов без ядра неизвестен и правкой не считается.
bool aiEdited(String before, String after, {required bool vpn}) {
  final a = before.split(':'), b = after.split(':');
  if (a.length != 3 || b.length != 3) return before != after;
  return a[0] != b[0] ||
      a[1].isNotEmpty && b[1].isNotEmpty && a[1] != b[1] ||
      vpn && a[2] != b[2];
}
