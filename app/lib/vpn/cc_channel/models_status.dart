part of '../cc_channel.dart';

/// §3.1 — статус от `writeStatus`. `uplink`/`downlink` — байтовая дельта за
/// интервал (B/s при interval=1s); `*Total` — накопленный объём.
class CcStatus {
  const CcStatus({
    this.uplink = 0,
    this.downlink = 0,
    this.uplinkTotal = 0,
    this.downlinkTotal = 0,
    this.memory = 0,
    this.memoryRuntime = 0,
    this.goroutines = 0,
    this.connectionsIn = 0,
    this.connectionsOut = 0,
  });

  final int uplink;
  final int downlink;
  final int uplinkTotal;
  final int downlinkTotal;
  final int memory;

  /// §705 (ядро lx.29, SPEC 148) — память Go-рантайма ядра в байтах: то, с
  /// чем ядро сравнивает порог Memory limit. [memory] — RSS всего процесса.
  /// 0 — старое ядро без поля.
  final int memoryRuntime;
  final int goroutines;
  final int connectionsIn;
  final int connectionsOut;

  /// §3.1 — НЕ сумма in+out вслепую (могут двоить); для бейджа активных
  /// предпочтительнее длина connections-снапшота. Здесь — справочно.
  int get connectionsTotal => connectionsIn + connectionsOut;

  factory CcStatus.fromMap(Map<String, dynamic> m) => CcStatus(
    uplink: _int(m['uplink']),
    downlink: _int(m['downlink']),
    uplinkTotal: _int(m['uplinkTotal']),
    downlinkTotal: _int(m['downlinkTotal']),
    memory: _int(m['memory']),
    memoryRuntime: _int(m['memoryRuntime']),
    goroutines: _int(m['goroutines']),
    connectionsIn: _int(m['connectionsIn']),
    connectionsOut: _int(m['connectionsOut']),
  );
}

/// §2.4 — плоский узел из `writeOutbounds` (outbound ИЛИ endpoint).
class CcOutbound {
  const CcOutbound({
    required this.tag,
    required this.type,
    required this.urlTestDelay,
    required this.urlTestTime,
    this.endpointState = '',
    this.idleSinceSeconds = 0,
    this.penalties = 0,
  });

  final String tag;
  final String type;

  /// Задержка в мс. 0 = не тестирован / не ответил — различать по `urlTestTime`.
  final int urlTestDelay;

  /// Unix-время последнего теста (0 = не тестирован).
  final int urlTestTime;

  /// §535 (ядро SPEC 097) — состояние WG/AWG-endpoint'а:
  /// `never_built` / `building` / `up` / `asleep` / `torn_down` / `down`.
  ///
  /// Пусто у всего остального И на любом пути, кроме `getOutbounds()`: поток
  /// `writeOutbounds` и дерево групп поле не несут (ядро заполняет его только
  /// в ответе `GetOutbounds`). Пусто = «состояние неизвестно», не ошибка.
  final String endpointState;

  /// §535 — секунд с последнего дайла через endpoint (0 вне `getOutbounds()`).
  final int idleSinceSeconds;

  /// §795 (ядро SPEC 168 §6.1) — штрафы узла в его группе (fastest), с
  /// учётом половинения; с 3 узел плохой. Только в ответе `getGroup`.
  final int penalties;

  factory CcOutbound.fromMap(Map<String, dynamic> m) => CcOutbound(
    tag: m['tag']?.toString() ?? '',
    type: m['type']?.toString() ?? '',
    urlTestDelay: _int(m['urlTestDelay']),
    urlTestTime: _int(m['urlTestTime']),
    // no-throw: старое ядро/поток без ключей → '' и 0 (состояние неизвестно).
    endpointState: m['endpointState']?.toString() ?? '',
    idleSinceSeconds: _int(m['idleSinceSeconds']),
    penalties: _int(m['penalties']),
  );
}

/// §535 — состояния WG/AWG-endpoint'а из `CcOutbound.endpointState`
/// (ядро SPEC 097). Строки ядра, не переводятся и в UI не показываются.
abstract final class CcEndpointState {
  /// Ленивый endpoint, дайлов ещё не было.
  static const neverBuilt = 'never_built';

  /// Идёт сборка (включая ожидание бюджета).
  static const building = 'building';

  /// Устройство собрано и бодрствует.
  static const up = 'up';

  /// Устройство собрано, уведено в Down.
  static const asleep = 'asleep';

  /// Устройство освобождено (разборка по idle_teardown или бюджетом).
  static const tornDown = 'torn_down';

  /// Ещё не стартовал или закрыт.
  static const down = 'down';

  /// §557 (SPEC 106) — выключен вручную: дайлы отвергаются, ничто его не
  /// будит до включения. Не «соберётся при дайле», поэтому не [isNotBuilt].
  static const disabled = 'disabled';

  /// Узел не поднят: ядро соберёт его при первом дайле (0,5–1 с).
  /// Это состояние, а не сбой, — UI не показывает тут таймаут.
  static bool isNotBuilt(String s) => s == neverBuilt || s == tornDown;
}

/// §613 — коды отказа `getWireGuardStatus` и `getMasqueStatus`
/// ([PlatformException.code]).
abstract final class CcStatusError {
  /// Тега нет в работающем конфиге.
  static const notFound = 'not_found';

  /// Узел другого типа.
  static const invalidArgument = 'invalid_argument';

  /// Сервис или узел не запущен.
  static const failedPrecondition = 'failed_precondition';

  static const unavailable = 'unavailable';

  /// Ядро без `with_lx_command` или без такого вызова.
  static const unimplemented = 'unimplemented';

  /// Прочее: нет клиента, транспорт.
  static const error = 'error';
}

/// §613 (ядро SPEC 114) — ответ `GetWireGuardStatus`: состояние узла
/// (строки [CcEndpointState]), простой и пиры в порядке конфига.
class CcWireGuardStatus {
  const CcWireGuardStatus({
    this.endpointState = '',
    this.idleSinceSeconds = 0,
    this.peers = const [],
  });

  final String endpointState;
  final int idleSinceSeconds;
  final List<CcWireGuardPeer> peers;

  factory CcWireGuardStatus.fromMap(Map<String, dynamic> m) =>
      CcWireGuardStatus(
        endpointState: '${m['endpoint_state'] ?? ''}',
        idleSinceSeconds: CcTailscalePeer._int(m['idle_since_seconds']),
        peers: [
          for (final p in CcChannel._asList(m['peers']))
            if (p is Map) CcWireGuardPeer.fromMap(CcChannel._asMap(p)),
        ],
      );
}

/// §613 — пир WG/AWG-узла (`PeerStatus` ядра). `lastHandshakeUnix` —
/// Unix-секунды, 0 — в текущей сессии хендшейка не было; `rx`/`tx` —
/// накопленные байты устройства, обнуляются при пересборке; `session*` — с
/// начала сессии (ядро SPEC 145, lx.27): обнуляются ещё и при включении или
/// пробуждении узла.
class CcWireGuardPeer {
  const CcWireGuardPeer({
    required this.publicKey,
    this.endpoint = '',
    this.lastHandshakeUnix = 0,
    this.rxBytes = 0,
    this.txBytes = 0,
    this.sessionRxBytes = 0,
    this.sessionTxBytes = 0,
  });

  final String publicKey;
  final String endpoint;
  final int lastHandshakeUnix;
  final int rxBytes;
  final int txBytes;
  final int sessionRxBytes;
  final int sessionTxBytes;

  /// Ключ сокращённо, как в логе ядра: символы 0–3 и 39–42 base64.
  String get shortKey => publicKey.length < 43
      ? publicKey
      : '${publicKey.substring(0, 4)}…${publicKey.substring(39, 43)}';

  factory CcWireGuardPeer.fromMap(Map<String, dynamic> m) => CcWireGuardPeer(
        publicKey: '${m['public_key'] ?? ''}',
        endpoint: '${m['endpoint'] ?? ''}',
        lastHandshakeUnix: CcTailscalePeer._int(m['last_handshake_unix']),
        rxBytes: CcTailscalePeer._int(m['rx_bytes']),
        txBytes: CcTailscalePeer._int(m['tx_bytes']),
        sessionRxBytes: CcTailscalePeer._int(m['session_rx_bytes']),
        sessionTxBytes: CcTailscalePeer._int(m['session_tx_bytes']),
      );
}

/// Состояния туннеля `masque-client` (ядро SPEC 203 §3). Строки ядра.
abstract final class CcMasqueState {
  /// Идёт попытка или ядро только что запущено.
  static const connecting = 'connecting';

  /// Туннель открыт. Что по нему идёт трафик, это не обещает.
  static const up = 'up';

  /// Последняя попытка не удалась, следующая ждёт паузы.
  static const down = 'down';

  /// Приостановлен, пока не нужен; откроется следующим обращением.
  static const asleep = 'asleep';
}

/// Шаги открытия через jump-сервер. Строки ядра.
abstract final class CcHandshakeStage {
  static const udp = 'udp';
  static const tunnel = 'tunnel';

  /// Переход на прямую линию.
  static const moving = 'moving';
}

/// Почему открытие через jump-сервер не удалось. Строки ядра.
abstract final class CcHandshakeFailure {
  /// Сам jump-сервер не отвечает или не пускает дальше.
  static const helper = 'helper';

  /// Режим «только UDP», а UDP jump-сервер не несёт.
  static const noUdp = 'no_udp';

  static const serverNoHttp2 = 'server_no_http2';
  static const serverNoHttp3 = 'server_no_http3';

  /// До WARP дошли, туннель он не открыл.
  static const handshake = 'handshake';

  /// Не удался переход на прямую линию.
  static const directLine = 'direct_line';
}

/// Ответ `GetMasqueStatus` (ядро SPEC 203). `*Unix` — Unix-секунды, 0 — не
/// было. Успешная попытка ошибок не стирает. Незнакомое [state] хранится как
/// пришло.
class CcMasqueStatus {
  const CcMasqueStatus({
    this.state = '',
    this.transport = '',
    this.connectedSinceUnix = 0,
    this.lastError = '',
    this.lastErrorUnix = 0,
    this.http3Error = '',
    this.http3ErrorUnix = 0,
    this.handshakeDetour = '',
    this.handshakeUdp = '',
    this.handshakeTunnel = '',
    this.handshakeMoved = false,
    this.handshakeFailure = '',
    this.handshakeStage = '',
  });

  final String state;

  /// `h3` / `h2` / `h1`; пусто, если [state] не `up`.
  final String transport;
  final int connectedSinceUnix;

  /// Последняя неудачная попытка или обрыв открытого туннеля.
  final String lastError;
  final int lastErrorUnix;

  /// Почему HTTP/3 в последний раз уступил HTTP/2.
  final String http3Error;
  final int http3ErrorUnix;

  /// Узел, через который открыт туннель (ключ `handshake_detour`). Пусто без
  /// ключа и если [state] не `up`.
  final String handshakeDetour;

  /// Последнее открытие через jump-сервер (ядро с rc.19; на ядре младше поля
  /// пусты). Пока [state] `connecting` — открытие, которое идёт.
  ///
  /// UDP jump-сервера: пусто (не пробовали), `ok`, `failed`.
  final String handshakeUdp;

  /// Временный туннель по HTTP/2: пусто, `failed` (не открылся), `open`
  /// (открылся, основной туннель через него — нет), `ok`.
  final String handshakeTunnel;

  /// Соединение перешло на прямую линию.
  final bool handshakeMoved;

  /// Почему открытие не удалось: [CcHandshakeFailure]; пусто, пока идёт и
  /// после удачного.
  final String handshakeFailure;

  /// Шаг идущего открытия: [CcHandshakeStage]; пусто, когда ничего не идёт.
  final String handshakeStage;

  factory CcMasqueStatus.fromMap(Map<String, dynamic> m) => CcMasqueStatus(
        state: '${m['state'] ?? ''}',
        transport: '${m['transport'] ?? ''}',
        connectedSinceUnix: _int(m['connected_since_unix']),
        lastError: '${m['last_error'] ?? ''}',
        lastErrorUnix: _int(m['last_error_unix']),
        http3Error: '${m['http3_error'] ?? ''}',
        http3ErrorUnix: _int(m['http3_error_unix']),
        handshakeDetour: '${m['handshake_detour'] ?? ''}',
        handshakeUdp: '${m['handshake_detour_udp'] ?? ''}',
        handshakeTunnel: '${m['handshake_detour_tunnel'] ?? ''}',
        handshakeMoved: m['handshake_detour_moved'] == true,
        handshakeFailure: '${m['handshake_detour_failure'] ?? ''}',
        handshakeStage: '${m['handshake_detour_stage'] ?? ''}',
      );

  /// Тот же ответ с причиной [prev]: пока идёт новая попытка, ядро отдаёт текст
  /// прошлой ошибки уже без её кода.
  CcMasqueStatus keepFailureOf(CcMasqueStatus? prev) =>
      prev == null ||
              state != CcMasqueState.connecting ||
              handshakeFailure.isNotEmpty ||
              prev.lastError != lastError ||
              prev.lastErrorUnix != lastErrorUnix
          ? this
          : CcMasqueStatus.fromMap({
              ...toJson(),
              'handshake_detour_failure': prev.handshakeFailure,
            });

  /// Поля ответа ядра как есть, для отладочного отчёта.
  Map<String, Object?> toJson() => {
        'state': state,
        'transport': transport,
        'connected_since_unix': connectedSinceUnix,
        'last_error': lastError,
        'last_error_unix': lastErrorUnix,
        'http3_error': http3Error,
        'http3_error_unix': http3ErrorUnix,
        'handshake_detour': handshakeDetour,
        'handshake_detour_udp': handshakeUdp,
        'handshake_detour_tunnel': handshakeTunnel,
        'handshake_detour_moved': handshakeMoved,
        'handshake_detour_failure': handshakeFailure,
        'handshake_detour_stage': handshakeStage,
      };
}
