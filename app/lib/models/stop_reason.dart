/// §279 Phase 0 — типизированная причина аварийного стопа/revoke туннеля.
///
/// Native-wire остаётся строковым (`errorReason` события `Stopped` + флаг
/// `revoked`, Kotlin не трогается); разбор строкового протокола происходит
/// ОДИН раз при ingestion в HomeController. UI ветвится по типу (dialog для
/// [StopPermissionLocation], snackbar для остальных), а не по string-хирургии.
/// Неопознанные строки проходят как [StopError] verbatim (passthrough).
library;

import '../services/l10n/get_local_text.dart';
import 'ui_msg.dart';
import '../services/l10n/locale_controller.dart';

sealed class StopReason {
  const StopReason();

  /// Wire-маркер §050 — `BoxService.stopAndAlert("alert:permission_location:…")`.
  static const _permissionLocationMarker = 'alert:permission_location:';

  /// Разбор stop-события. `null` — чистый user-stop (нет причины).
  ///
  /// [coreError] — сырой текст ядра без обёртки приложения (её префикс
  /// локализован); где причина несёт строку ядра, берётся он.
  static StopReason? fromEvent(
      {required bool revoked,
      required String? errorReason,
      String? coreError}) {
    if (revoked) return const StopRevoked();
    if (errorReason == null) return null;
    if (errorReason.contains(_permissionLocationMarker)) {
      return StopPermissionLocation(
        permissions:
            errorReason.replaceFirst(_permissionLocationMarker, '').trim(),
        raw: errorReason,
      );
    }
    final dnsIpOnly = StopDnsRuleIpOnly.parse(errorReason,
        coreError: coreError);
    if (dnsIpOnly != null) return dnsIpOnly;
    return StopError(errorReason);
  }

  /// §285 — тело рендера подкласса. [t] — локализатор: активная локаль для
  /// [message], пиненный английский [GetLocalText.en] для [renderEn].
  /// Публичный — переиспользуется композицией из ui_msg.dart (пофайловая
  /// приватность Dart).
  String messageWith(GetLocalText t);

  /// §285 — рендер причины в момент показа (активная локаль).
  String message() => messageWith(getLocalText);

  /// Machine-рендер (Debug API `lastStartError`, AppLog) — пиненный английский.
  String renderEn() => messageWith(GetLocalText.en);

  List<Object?> get props => const [];

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StopReason &&
          runtimeType == other.runtimeType &&
          _propsEqual(props, other.props));

  @override
  int get hashCode => Object.hashAll([runtimeType, ...props]);

  @override
  String toString() => '$runtimeType(${props.join(', ')})';
}

bool _propsEqual(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// §276 — VPN-слот забрало другое приложение (native onRevoke).
final class StopRevoked extends StopReason {
  const StopRevoked();

  @override
  String messageWith(GetLocalText t) => t.s("Another VPN app took the system VPN slot (e.g. an always-on VPN). Start again to reconnect.");
}

/// §050 — стоп из-за отсутствующего location-permission (API 30+ требует
/// выдачу через Settings). UI показывает dialog с кнопкой Open Settings.
final class StopPermissionLocation extends StopReason {
  /// Comma-joined список permission'ов из native (payload для диалога).
  final String permissions;

  /// Полный errorReason verbatim — [message] обязан воспроизводить
  /// сегодняшнюю строку byte-в-byte (Debug API `lastStartError`).
  final String raw;

  const StopPermissionLocation({required this.permissions, required this.raw});

  @override
  List<Object?> get props => [permissions, raw];

  @override
  String messageWith(GetLocalText t) => t.s("Stopped: %s", raw);
}

/// §519 — принудительный стоп по истечении safety-таймаута фазы `connecting`
/// (`HomeController._armTransientTimeout`). Причина СИНТЕЗИРУЕТСЯ приложением:
/// native/ядро при этом молчат, `errorReason` пустой — до §519 из-за этого
/// `lastStartError` оставался пустым, и снаружи (Debug API, дамп, поддержка)
/// остановка выглядела «молча не соединяется».
///
/// [seconds] — сам порог (он ПЕРЕМЕННЫЙ: база плюс надбавка за endpoint'ы),
/// [endpoints] — число wireguard/AWG-endpoint'ов, из которого порог выведен:
/// без него не отличить «ядро зависло» от «endpoint'ов больше, чем бюджета».
final class StopStartTimeout extends StopReason {
  final int seconds;
  final int endpoints;

  const StopStartTimeout({required this.seconds, required this.endpoints});

  @override
  List<Object?> get props => [seconds, endpoints];

  @override
  String messageWith(GetLocalText t) => t.s(
      "Start timed out after %1\$d s (post-start did not finish, %2\$d endpoints)",
      seconds,
      endpoints);
}

/// Задача 791 ч. 7 — страховка «ядро отвергло конфиг» (фича 478) выключила
/// узел, а пересобрать конфиг без него не смогла. Причину СИНТЕЗИРУЕТ
/// приложение: ни один старт её не принёс. [detail] — ошибка сборки, если
/// она её оставила; `null` — только сама строка.
final class StopGuardRebuildFailed extends StopReason {
  final UiMsg? detail;
  const StopGuardRebuildFailed([this.detail]);

  @override
  List<Object?> get props => [detail];

  @override
  String messageWith(GetLocalText t) {
    final d = detail?.renderWith(t) ?? '';
    return d.isEmpty
        ? t.s("Couldn't rebuild the config after the core rejected it")
        : t.s("Couldn't rebuild the config after the core rejected it: %s",
            d);
  }
}

/// Прочие причины стопа — диагностический passthrough native/kernel-строки.
final class StopError extends StopReason {
  final String detail;
  const StopError(this.detail);

  @override
  List<Object?> get props => [detail];

  @override
  String messageWith(GetLocalText t) => t.s("Stopped: %s", detail);
}

/// Ядро не стартует: DNS-правило ссылается на набор правил из одних
/// IP-адресов (`validate dns rule[N]: Legacy Address Filter Fields…`,
/// `dns/router.go`). Так бывает, когда у правила вкладки Rules с набором
/// `.srs` из одних адресов включены DNS-опции: содержимое файла приложение
/// не разбирает, поэтому такую DNS-опцию не прячет.
///
/// [index] — позиция в `dns.rules` отправленного конфига. [ruleName] —
/// имя правила, выпустившего эту запись; приходит позже, после чтения
/// карты происхождения правил (`HomeController`), `null` — не найдено.
final class StopDnsRuleIpOnly extends StopReason {
  final int index;
  final String raw;
  final String? ruleName;

  const StopDnsRuleIpOnly({
    required this.index,
    required this.raw,
    this.ruleName,
  });

  static final _re =
      RegExp(r'validate dns rule\[(\d+)\]: Legacy Address Filter Fields');

  /// [raw] — [coreError], если в нём есть та же строка ядра: Debug API
  /// остаётся английским и при русском интерфейсе (префикс обёртки
  /// `errorReason` переведён).
  static StopDnsRuleIpOnly? parse(String errorReason, {String? coreError}) {
    final m = _re.firstMatch(errorReason);
    if (m == null) return null;
    final core = coreError;
    final raw = core != null && _re.hasMatch(core) ? core : errorReason;
    return StopDnsRuleIpOnly(index: int.parse(m.group(1)!), raw: raw);
  }

  StopDnsRuleIpOnly withRuleName(String name) =>
      StopDnsRuleIpOnly(index: index, raw: raw, ruleName: name);

  @override
  List<Object?> get props => [index, raw, ruleName];

  @override
  String messageWith(GetLocalText t) {
    final name = ruleName;
    if (name != null && name.isNotEmpty) {
      return t.s(
          "Rule “%s” stops the VPN from starting: its DNS options use a rule-set of IP addresses only. Turn off DNS options in this rule.",
          name);
    }
    return t.s(
        "A rule with DNS options uses a rule-set of IP addresses only, so the VPN cannot start. Turn off DNS options in rules whose rule-set lists IP addresses only.");
  }

  /// Debug API и AppLog получают и текст ядра: по нему поддержка видит,
  /// какая запись DNS отвергнута.
  @override
  String renderEn() => '${messageWith(GetLocalText.en)} ($raw)';
}
