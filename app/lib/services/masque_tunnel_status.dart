/// Туннель узла WARP по MASQUE (`masque-client`, ядро SPEC 203): опрос
/// `GetMasqueStatus` и перевод ответа в то, что показывает экран узла.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../vpn/cc_channel.dart';
import 'format_utils.dart' show formatTimeHm;
import 'l10n/locale_controller.dart';
import 'wg_peer_status.dart' show wgAgeLabel;

/// Источник состояния туннеля: ядро, в тестах — подставной.
typedef MasqueStatusFetch = Future<CcMasqueStatus> Function(String tag);

/// Тип узла в конфиге ядра.
const String kMasqueClientType = 'masque-client';

/// Интервал опроса, пока блок на экране.
const Duration kMasqueStatusPollInterval = Duration(seconds: 2);

/// Опрос состояния одного узла. Идёт, пока VPN поднят и приложение на
/// переднем плане ([update]). `unimplemented`, `not_found` и
/// `invalid_argument` прекращают его насовсем, прочие отказы — нет.
/// `value == null` — показывать нечего.
class MasqueTunnelPoller extends ValueNotifier<CcMasqueStatus?> {
  MasqueTunnelPoller(this.tag, {this.fetch}) : super(null);

  /// Тег узла в работающем конфиге. Другой узел — другой опросчик.
  final String tag;

  /// Тесты: свой источник вместо [CcChannel.getMasqueStatus].
  @visibleForTesting
  final Future<CcMasqueStatus> Function(String tag)? fetch;

  Timer? _timer;
  bool _inFlight = false;
  bool _stopped = false;
  bool _active = false;

  bool get polling => _timer != null;

  void update({required bool tunnelUp, required bool foreground}) {
    _active = tunnelUp && foreground && !_stopped;
    if (!_active) {
      _cancel();
      // Снимок прошлого запуска при новом подъёме показываться не должен.
      if (!tunnelUp) value = null;
      return;
    }
    if (_timer != null) return;
    _timer = Timer.periodic(
      kMasqueStatusPollInterval,
      (_) => unawaited(_poll()),
    );
    unawaited(_poll());
  }

  Future<void> _poll() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final st = await (fetch ?? CcChannel.instance.getMasqueStatus)(tag);
      if (_active) value = st;
    } on PlatformException catch (e) {
      if (!_active) return;
      if (e.code == CcStatusError.unimplemented ||
          e.code == CcStatusError.notFound ||
          e.code == CcStatusError.invalidArgument) {
        _stop();
      }
      value = null;
    } on MissingPluginException {
      if (!_active) return;
      _stop();
      value = null;
    } finally {
      _inFlight = false;
    }
  }

  void _stop() {
    _stopped = true;
    _active = false;
    _cancel();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _active = false;
    _cancel();
    super.dispose();
  }
}

enum MasqueTunnelDot { green, orange, grey }

enum MasqueTunnelLineKind {
  /// Время открытия туннеля.
  since,

  /// Через какой узел открыт туннель.
  openedThrough,

  /// Почему туннель идёт не по HTTP/3.
  http3Error,

  /// Ошибка, из-за которой туннеля сейчас нет.
  lastError,

  /// Прошлая ошибка при открытом туннеле — показывать приглушённо.
  earlierError,

  /// Спящий туннель откроется сам.
  wakesUp,
}

typedef MasqueTunnelLine = ({MasqueTunnelLineKind kind, String text});

/// Что показать в блоке туннеля: точка, название, мелкие строки по порядку.
class MasqueTunnelView {
  const MasqueTunnelView(this.dot, this.title, [this.lines = const []]);

  final MasqueTunnelDot dot;
  final String title;
  final List<MasqueTunnelLine> lines;
}

/// Состояние → вид. `null` — ответа нет, блок не показывать.
///
/// При `up` любая `lastError` — прошлая, секунды не сравниваются: обрыв и
/// новое открытие попадают в одну. При `connecting` ошибка бывает давней,
/// поэтому возраст пишется всегда. `connecting` и `down` чередуются, и строки
/// ошибок у них одни и те же — иначе блок прыгал бы.
MasqueTunnelView? masqueTunnelView(CcMasqueStatus s, {required int nowUnix}) {
  MasqueTunnelLine line(MasqueTunnelLineKind kind, String text) =>
      (kind: kind, text: text);
  String age(int unix) => wgAgeLabel(nowUnix - unix);

  List<MasqueTunnelLine> failure() => [
    if (s.lastError.isNotEmpty) ...[
      line(
        MasqueTunnelLineKind.lastError,
        getLocalText.s("Last error, %s: %s", age(s.lastErrorUnix),
            masqueErrorText(s.lastError)),
      ),
      if (s.http3Error.isNotEmpty) _http3Line(s, age(s.http3ErrorUnix)),
    ],
  ];

  return switch (s.state) {
    '' => null,
    CcMasqueState.connecting => MasqueTunnelView(
      MasqueTunnelDot.grey,
      getLocalText.s("Connecting…"),
      failure(),
    ),
    CcMasqueState.down => MasqueTunnelView(
      MasqueTunnelDot.orange,
      getLocalText.s("Not connected, retrying"),
      failure(),
    ),
    CcMasqueState.asleep => MasqueTunnelView(
      MasqueTunnelDot.grey,
      getLocalText.s("Asleep"),
      [
        line(
          MasqueTunnelLineKind.wakesUp,
          getLocalText.s("Wakes up on the next request"),
        ),
      ],
    ),
    CcMasqueState.up => MasqueTunnelView(
      MasqueTunnelDot.green,
      s.transport.isEmpty
          ? getLocalText.s("Connected")
          : getLocalText.s("Connected · %s", _transportLabel(s.transport)),
      [
        if (s.connectedSinceUnix > 0)
          line(
            MasqueTunnelLineKind.since,
            getLocalText.s(
              "since %s",
              formatTimeHm(
                DateTime.fromMillisecondsSinceEpoch(s.connectedSinceUnix * 1000),
              ),
            ),
          ),
        if (s.handshakeDetour.isNotEmpty)
          line(
            MasqueTunnelLineKind.openedThrough,
            getLocalText.s("Opened through %s", s.handshakeDetour),
          ),
        // У туннеля по HTTP/3 отказ HTTP/3 — прошлое.
        if (s.transport != 'h3' && s.http3Error.isNotEmpty)
          _http3Line(s, age(s.http3ErrorUnix)),
        if (s.lastError.isNotEmpty)
          line(
            MasqueTunnelLineKind.earlierError,
            getLocalText.s(
              "Earlier error, %s: %s",
              age(s.lastErrorUnix),
              masqueErrorText(s.lastError),
            ),
          ),
      ],
    ),
    _ => MasqueTunnelView(MasqueTunnelDot.grey, s.state),
  };
}

/// Отказы открытия через jump-сервер (ядро rc.13) — понятной фразой, текст ядра
/// в скобках: в нём имя сервера и причина. Прочие ошибки — как есть.
String masqueErrorText(String error) {
  final plain = switch (error) {
    final e when e.contains('the jump server has to support IPv6') =>
      getLocalText.s(
          "The WARP address is IPv6, so the jump server has to support IPv6 too"),
    final e when e.contains('the server went silent after the first answer') =>
      getLocalText.s(
          "WARP stopped answering when the tunnel moved from the jump server to the direct line"),
    final e when e.contains('the server has no IPv4 or IPv6 address') =>
      getLocalText.s("No IP address found for the name of the WARP server"),
    _ => null,
  };
  return plain == null ? error : '$plain ($error)';
}

MasqueTunnelLine _http3Line(CcMasqueStatus s, String age) => (
  kind: MasqueTunnelLineKind.http3Error,
  text: getLocalText.s("HTTP/3 failed %s: %s", age, s.http3Error),
);

String _transportLabel(String transport) => switch (transport) {
  'h3' => 'HTTP/3',
  'h2' => 'HTTP/2',
  'h1' => 'HTTP/1.1',
  _ => transport,
};
