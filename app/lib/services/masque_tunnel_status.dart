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

/// Он же, пока туннель открывается через jump-сервер: шаги короткие.
const Duration kMasqueOpeningPollInterval = Duration(seconds: 1);

/// Опрос состояния одного узла. Идёт, пока VPN поднят и приложение на
/// переднем плане ([update]). `unimplemented`, `not_found` и
/// `invalid_argument` прекращают его насовсем, прочие отказы — нет.
/// `value == null` — показывать нечего.
class MasqueTunnelPoller extends ValueNotifier<CcMasqueStatus?> {
  MasqueTunnelPoller(this.tag, {this.fetch, this.jump = false}) : super(null);

  /// Тег узла в работающем конфиге. Другой узел — другой опросчик.
  final String tag;

  /// Узел открывается через jump-сервер.
  bool jump;

  /// Тесты: свой источник вместо [CcChannel.getMasqueStatus].
  @visibleForTesting
  final Future<CcMasqueStatus> Function(String tag)? fetch;

  Timer? _timer;
  Duration _interval = kMasqueStatusPollInterval;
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
    _start(kMasqueStatusPollInterval);
    unawaited(_poll());
  }

  void _start(Duration interval) {
    _timer?.cancel();
    _interval = interval;
    _timer = Timer.periodic(interval, (_) => unawaited(_poll()));
  }

  Future<void> _poll() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final st = await (fetch ?? CcChannel.instance.getMasqueStatus)(tag);
      if (!_active) return;
      value = st.keepFailureOf(value);
      final interval = jump && st.state == CcMasqueState.connecting
          ? kMasqueOpeningPollInterval
          : kMasqueStatusPollInterval;
      if (interval != _interval) _start(interval);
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

  /// По UDP через jump-сервер не вышло, туннель открыт по HTTP/2.
  udpFailed,

  /// Почему через jump-сервер открыться не удалось и что сделать.
  handshakeFailure,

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
///
/// [jump] — jump-сервер узла в работающем конфиге: пока туннеля нет, ядро его не
/// называет.
MasqueTunnelView? masqueTunnelView(CcMasqueStatus s,
    {required int nowUnix, String jump = ''}) {
  MasqueTunnelLine line(MasqueTunnelLineKind kind, String text) =>
      (kind: kind, text: text);
  String age(int unix) => wgAgeLabel(nowUnix - unix);

  final why = jump.isEmpty ? null : _handshakeFailureText(s, jump);
  List<MasqueTunnelLine> failure() => [
    if (why != null) line(MasqueTunnelLineKind.handshakeFailure, why),
    // Под понятной причиной текст ядра нужен, только когда она общая.
    if (s.lastError.isNotEmpty &&
        (why == null ||
            s.handshakeFailure == CcHandshakeFailure.helper ||
            s.handshakeFailure == CcHandshakeFailure.handshake)) ...[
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
      jump.isEmpty ? getLocalText.s("Connecting…") : _stageTitle(s, jump),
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
            switch (s) {
              CcMasqueStatus(handshakeUdp: 'ok') => getLocalText.s(
                  "Opened through %s over UDP", s.handshakeDetour),
              CcMasqueStatus(handshakeTunnel: 'ok') => getLocalText.s(
                  "Opened through %s over HTTP/2", s.handshakeDetour),
              _ => getLocalText.s("Opened through %s", s.handshakeDetour),
            },
          ),
        if (s.handshakeDetour.isNotEmpty &&
            s.handshakeUdp == 'failed' &&
            s.handshakeTunnel == 'ok')
          line(
            MasqueTunnelLineKind.udpFailed,
            getLocalText.s("UDP through %s did not work.", s.handshakeDetour),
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

String _stageTitle(CcMasqueStatus s, String jump) =>
    switch (s.handshakeStage) {
      CcHandshakeStage.udp =>
        getLocalText.s("Opening over UDP through %s…", jump),
      CcHandshakeStage.tunnel =>
        getLocalText.s("Opening through a temporary HTTP/2 tunnel…"),
      CcHandshakeStage.moving =>
        getLocalText.s("Moving to the direct line…"),
      _ => getLocalText.s("Connecting…"),
    };

/// `null` — кода нет или он незнаком: показывается текст ядра.
String? _handshakeFailureText(CcMasqueStatus s, String jump) =>
    switch (s.handshakeFailure) {
      CcHandshakeFailure.helper => getLocalText.s(
          "Could not connect through %s. Check that this server works.", jump),
      CcHandshakeFailure.noUdp => getLocalText.s(
          "%s carries no UDP, and the mode is UDP only. Set the mode to Auto or choose another jump server.",
          jump),
      CcHandshakeFailure.serverNoHttp2 => getLocalText.s(
          "This WARP address opens only through a jump server with UDP. Choose another WARP address or another jump server."),
      CcHandshakeFailure.serverNoHttp3 => getLocalText.s(
          "This WARP address does not accept HTTP/3. Choose another WARP address."),
      CcHandshakeFailure.handshake => getLocalText.s(
          "WARP was reached through %s but did not open the tunnel.", jump),
      CcHandshakeFailure.directLine => getLocalText.s(
          "Opened through %s, but your network does not pass UDP to WARP directly.",
          jump),
      _ => null,
    };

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
