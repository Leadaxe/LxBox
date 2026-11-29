import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lxbox/services/warp/warp_client.dart';
import 'package:lxbox/services/warp/warp_reg_diagnostics.dart';
import 'package:lxbox/services/warp/warp_reg_transport.dart';

/// Порядок попыток регистрации WARP (015-WARP, быстрый старт, P23/P24):
/// все хосты как есть, потом второй круг — только хостам, упавшим на TLS.
void main() {
  const devices = 'https://api.devices.cloudflare.com';
  const legacy = 'https://api.cloudflareclient.com';
  const dHost = 'api.devices.cloudflare.com';
  const lHost = 'api.cloudflareclient.com';

  final reg = jsonEncode({
    'id': 'device-123',
    'token': 'tok-abc',
    'account': {'id': 'acc-456', 'warp_plus': false},
    'config': {
      'client_id': base64.encode([1, 2, 3]),
      'peers': [
        {
          'public_key': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbA=',
          'endpoint': {'host': 'engage.cloudflareclient.com:2408'},
        },
      ],
      'interface': {
        'addresses': {'v4': '172.16.0.2', 'v6': '2606:4700:110::2'},
      },
    },
  });

  setUp(WarpRegDiagnostics.reset);

  test('оба хоста молчат на TLS → второй круг; ответивший держит режим '
      'для license', () async {
    final t = _FakeTransport({
      (dHost, WarpRegMode.plain): WarpRegStage.tls,
      (lHost, WarpRegMode.plain): WarpRegStage.tls,
      (dHost, WarpRegMode.split): WarpRegStage.tls,
    }, reg);
    final acc = await WarpClient(transport: t, apiHosts: [devices, legacy])
        .register(nowIso8601: 'now', licenseKey: 'LIC');
    expect(acc.deviceId, 'device-123');
    expect(t.calls, [
      'POST $dHost plain',
      'POST $lHost plain',
      'POST $dHost split',
      'POST $lHost split',
      'PATCH $lHost split',
    ]);
    final a = WarpRegDiagnostics.last.value!;
    expect(a.ok, isTrue);
    expect(a.bypassed, isTrue);
    expect(a.splitUsed, isTrue);
    expect(a.finalHost, lHost);
    expect(a.toJson()['split_method'], isNotNull);
    expect(a.userLines().join(' '), isNot(contains('split')));
  });

  test('DNS и TCP во второй круг не идут', () async {
    final t = _FakeTransport({
      (dHost, WarpRegMode.plain): WarpRegStage.dns,
      (lHost, WarpRegMode.plain): WarpRegStage.tcp,
    }, reg);
    await expectLater(
      WarpClient(transport: t, apiHosts: [devices, legacy])
          .register(nowIso8601: 'now'),
      throwsA(isA<WarpException>()
          .having((e) => e.attempt?.ok, 'attempt.ok', false)),
    );
    expect(t.calls, ['POST $dHost plain', 'POST $lHost plain']);
    final a = WarpRegDiagnostics.last.value!;
    expect(a.splitUsed, isFalse);
    expect(a.userLines(), [
      '$dHost — DNS: boom',
      '$lHost — TCP: boom',
    ]);
  });

  test('второй круг — только хосту, упавшему на TLS', () async {
    final t = _FakeTransport({
      (dHost, WarpRegMode.plain): WarpRegStage.tcp,
      (lHost, WarpRegMode.plain): WarpRegStage.tls,
    }, reg);
    await WarpClient(transport: t, apiHosts: [devices, legacy])
        .register(nowIso8601: 'now');
    expect(t.calls,
        ['POST $dHost plain', 'POST $lHost plain', 'POST $lHost split']);
    expect(WarpRegDiagnostics.last.value!.bypassed, isTrue);
  });

  test('HTTP-ответ без 200 — итог, второго круга нет; стадия HTTP', () async {
    final t = _FakeTransport({}, reg, status: 429);
    await expectLater(
      WarpClient(transport: t, apiHosts: [devices, legacy])
          .register(nowIso8601: 'now'),
      throwsA(isA<WarpException>()),
    );
    expect(t.calls, ['POST $dHost plain']);
    expect(WarpRegDiagnostics.last.value!.userLines(),
        ['$dHost — HTTP: code 429']);
  });

  test('ответ 200 без id/token — стадия Response', () async {
    final t = _FakeTransport({}, '{"x":1}');
    await expectLater(
      WarpClient(transport: t, apiHosts: [devices, legacy])
          .register(nowIso8601: 'now'),
      throwsA(anything),
    );
    expect(WarpRegDiagnostics.last.value!.userLines(),
        ['$dHost — Response: not a valid registration']);
  });

  test('обычный путь: без второго круга, bypassed=false', () async {
    final t = _FakeTransport({}, reg);
    await WarpClient(transport: t, apiHosts: [devices, legacy])
        .register(nowIso8601: 'now');
    final a = WarpRegDiagnostics.last.value!;
    expect(a.ok, isTrue);
    expect(a.bypassed, isFalse);
    expect(a.splitUsed, isFalse);
  });
}

class _FakeTransport extends WarpRegTransport {
  _FakeTransport(this.fails, this.body, {this.status = 200});
  final Map<(String, WarpRegMode), WarpRegStage> fails;
  final String body;
  final int status;
  final calls = <String>[];

  @override
  bool get supportsSplit => true;

  @override
  Future<http.Response> send(String method, Uri uri,
      {required Map<String, String> headers,
      String? body,
      required WarpRegMode mode,
      required Duration timeout,
      WarpHostAttempt? record}) async {
    calls.add('$method ${uri.host} ${mode.name}');
    final stage = fails[(uri.host, mode)];
    if (stage != null) {
      for (final s in WarpRegStage.values) {
        if (s == stage) break;
        record?.add(s, 1);
      }
      record?.add(stage, 1, 'boom');
      throw WarpStageException(stage, 'boom');
    }
    record?.httpStatus = status;
    record?.add(WarpRegStage.http, 1, status == 200 ? null : 'code $status');
    return http.Response(method == 'PATCH' ? '{}' : this.body, status);
  }
}
