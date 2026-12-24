import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../models/parser_config.dart' show SpeedTestServer;
import '../../vpn/cc_channel.dart';
import '../../vpn/platform_channels.dart' show PlatformChannels;
import '../app_log.dart';
import '../subscription/user_agent.dart';

/// Замер скорости: вкладка Speed Test и `POST /diagnostics/speed-test`.
class SpeedTester {
  const SpeedTester();

  /// Ping, мс: 5 попыток, среднее без крайних. -1 — сервер не ответил.
  Future<double> ping(SpeedTestServer server) async {
    final url = server.pingUrl.isNotEmpty ? server.pingUrl : server.downloadUrl;
    final times = <int>[];
    for (var i = 0; i < 5; i++) {
      try {
        final sw = Stopwatch()..start();
        final response = await http
            .get(Uri.parse(url),
                headers: {'User-Agent': resolveAppUserAgent()})
            .timeout(const Duration(seconds: 5));
        sw.stop();
        if (response.statusCode < 400) {
          times.add(sw.elapsedMilliseconds);
        }
      } catch (e) {
        AppLog.I.debug('[speedtest] ping attempt $i failed: $e');
      }
    }

    if (times.isEmpty) return -1;
    times.sort();
    // Trimmed mean: drop min and max if we have 3+
    if (times.length >= 3) {
      final trimmed = times.sublist(1, times.length - 1);
      return trimmed.reduce((a, b) => a + b) / trimmed.length;
    }
    return times.reduce((a, b) => a + b) / times.length;
  }

  /// Download, Мбит/с: параллельные потоки с сервера [selected], при отказе —
  /// со следующих. [onUsed] — чей ответ засчитан. 0 — не скачалось ниоткуда.
  Future<double> download(
    List<SpeedTestServer> servers,
    int selected,
    int streams, {
    void Function(double mbps)? onProgress,
    void Function(SpeedTestServer server)? onUsed,
  }) async {
    final order = [
      selected,
      for (var i = 0; i < servers.length; i++)
        if (i != selected) i,
    ];
    for (final i in order) {
      final url = servers[i].downloadUrl;
      if (url.isEmpty) continue;
      try {
        final result = await _multiStreamDownload(url, streams, onProgress);
        if (result > 0) {
          onUsed?.call(servers[i]);
          return result;
        }
      } catch (e) {
        AppLog.I.debug('[speedtest] download (server $i) failed: $e');
      }
    }
    return 0;
  }

  Future<double> _multiStreamDownload(
      String url, int streams, void Function(double mbps)? onProgress) async {
    final client = http.Client();
    var total = 0;
    final sw = Stopwatch()..start();
    double mbps() => (total * 8 / 1000000) / (sw.elapsedMilliseconds / 1000.0);

    // Real-time UI update timer
    final uiTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (sw.elapsedMilliseconds > 500) onProgress?.call(mbps());
    });

    try {
      await Future.wait([
        for (var i = 0; i < streams; i++)
          _downloadStream(client, url, (n) => total += n),
      ]).timeout(const Duration(seconds: 15));
    } catch (_) {
      // Время вышло: считается скачанное.
    } finally {
      sw.stop();
      uiTimer.cancel();
      client.close();
    }
    return total == 0 ? 0 : mbps();
  }

  Future<void> _downloadStream(
      http.Client client, String url, void Function(int bytes) add) async {
    try {
      final request = http.Request('GET', Uri.parse(url))
        ..headers['User-Agent'] = resolveAppUserAgent();
      final response =
          await client.send(request).timeout(const Duration(seconds: 15));
      if (response.statusCode >= 400) {
        // Тело отказа (429, 403) — не замер: считалось бы как «0.0 Mbps», и до
        // следующего сервера не доходило.
        AppLog.I
            .debug('[speedtest] download rejected: HTTP ${response.statusCode}');
        return;
      }
      await for (final chunk in response.stream) {
        add(chunk.length);
      }
    } catch (e) {
      AppLog.I.debug('[speedtest] download stream aborted: $e');
    }
  }

  static const _uploadDeadline = Duration(seconds: 30);

  /// §634 — 2 параллельных потока по 5 МБ на upload-endpoint сервера, Мбит/с.
  /// Засчитываются только байты запросов, на которые сервер ответил < 400;
  /// потоки останавливаются по дедлайну, отправленное до него учитывается.
  /// -1 — сервер не принял ни одного запроса.
  Future<double> upload(SpeedTestServer server) async {
    final client = http.Client();
    var total = 0;
    final sw = Stopwatch()..start();
    try {
      await Future.wait([
        for (var i = 0; i < 2; i++)
          _uploadStream(
              client, server, 5 * 1024 * 1024, sw, (n) => total += n),
      ]);
    } finally {
      sw.stop();
      client.close();
    }
    if (total == 0) return -1;
    return (total * 8 / 1000000) / (sw.elapsedMilliseconds / 1000.0);
  }

  Future<void> _uploadStream(http.Client client, SpeedTestServer server,
      int total, Stopwatch sw, void Function(int bytes) add) async {
    final uri = Uri.parse(server.uploadUrl!);
    final headers = {
      'Content-Type': 'application/octet-stream',
      'User-Agent': resolveAppUserAgent(),
    };
    final chunk = (server.uploadChunkBytes ?? total).clamp(1, total);
    final data = Uint8List(chunk);
    var sent = 0;
    try {
      while (sent < total && sw.elapsed < _uploadDeadline) {
        final body = total - sent >= chunk
            ? data
            : Uint8List.sublistView(data, 0, total - sent);
        final request = server.uploadMethod == 'POST'
            ? client.post(uri, body: body, headers: headers)
            : client.put(uri, body: body, headers: headers);
        final response = await request.timeout(_uploadDeadline - sw.elapsed);
        if (response.statusCode >= 400) {
          AppLog.I.debug(
              '[speedtest] upload rejected: HTTP ${response.statusCode}');
          return;
        }
        sent += body.length;
        add(body.length);
      }
    } catch (e) {
      AppLog.I.debug('[speedtest] upload stream aborted: $e');
    }
  }
}

/// §634 — через какой выход ядро провело замер: соединения приложения к хосту
/// сервера, пока замер идёт (CommandClient, refcount §259).
class SpeedTestRoute {
  final _cc = CcChannel.instance;
  StreamSubscription<List<CcConnection>>? _sub;

  /// Выход, увиденный за последний замер; `null` — ядро не сообщило.
  String? observed;

  void start(String url, {required bool vpnUp}) {
    observed = null;
    final host = Uri.tryParse(url)?.host ?? '';
    if (!vpnUp || host.isEmpty) return;
    unawaited(_cc.acquireProfiler());
    _sub = _cc.connections.listen(
      (conns) {
        for (final c in conns) {
          final sameHost =
              c.domain == host || c.destination.startsWith('$host:');
          if (!sameHost || c.outbound.isEmpty) continue;
          if (c.packageName.isNotEmpty &&
              c.packageName != PlatformChannels.packageName) {
            continue;
          }
          observed = c.outbound;
        }
      },
      onError: (Object e, StackTrace _) =>
          AppLog.I.debug('[speedtest] connections stream error: $e'),
    );
  }

  void stop() {
    final sub = _sub;
    if (sub == null) return;
    _sub = null;
    unawaited(sub.cancel());
    unawaited(_cc.releaseProfiler());
  }
}
