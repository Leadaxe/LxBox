// Отказ сервера (HTTP 429) — не замер: тест идёт к следующему серверу.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/parser_config.dart' show SpeedTestServer;
import 'package:lxbox/services/diagnostics/speed_tester.dart';

void main() {
  test('тело ответа 429 не считается скачанным', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) {
      final refused = r.uri.path == '/refused';
      r.response.statusCode = refused ? 429 : 200;
      r.response.add(List.filled(refused ? 100 : 200000, 0));
      r.response.close();
    });
    SpeedTestServer at(String path) => SpeedTestServer.fromJson({
          'id': path,
          'name': path,
          'download_url': 'http://127.0.0.1:${server.port}/$path',
        });
    const tester = SpeedTester();
    expect(await tester.download([at('refused')], 0, 2), 0);
    SpeedTestServer? used;
    final mbps = await tester.download([at('refused'), at('ok')], 0, 2,
        onUsed: (s) => used = s);
    expect(mbps, greaterThan(0));
    expect(used?.id, 'ok');
  });
}
