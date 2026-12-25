// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/dump_builder.dart';
import 'package:lxbox/services/masque_tunnel_status.dart';
import 'package:lxbox/vpn/cc_channel.dart';
import 'package:lxbox/vpn/platform_channels.dart';

/// Туннель `masque-client` (ядро SPEC 203): разбор ответа, вид по состоянию,
/// остановка опроса, раздел отладочного отчёта.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(PlatformChannels.methods);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  group('ответ ядра', () {
    test('проброс тега, все поля', () async {
      late MethodCall seen;
      messenger.setMockMethodCallHandler(channel, (call) async {
        seen = call;
        return {
          'state': 'up',
          'transport': 'h2',
          'connected_since_unix': 1700000000,
          'last_error': 'e1',
          'last_error_unix': 1699999990,
          'http3_error': 'e3',
          'http3_error_unix': 1699999995,
          'handshake_detour': 'DE',
        };
      });
      final s = await CcChannel.instance.getMasqueStatus('warp');
      expect(seen.method, 'ccGetMasqueStatus');
      expect(seen.arguments, {'tag': 'warp'});
      expect(s.toJson(), {
        'state': 'up',
        'transport': 'h2',
        'connected_since_unix': 1700000000,
        'last_error': 'e1',
        'last_error_unix': 1699999990,
        'http3_error': 'e3',
        'http3_error_unix': 1699999995,
        'handshake_detour': 'DE',
      });
    });

    test('пустой ответ и ядро без handshake_detour — пустые поля', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      final s = await CcChannel.instance.getMasqueStatus('warp');
      expect(s.toJson(), const CcMasqueStatus().toJson());
      expect(
        CcMasqueStatus.fromMap(const {'state': 'up'}).handshakeDetour,
        isEmpty,
      );
    });
  });

  group('вид по состоянию', () {
    const now = 1700001000;
    MasqueTunnelView v(CcMasqueStatus s) => masqueTunnelView(s, nowUnix: now)!;
    List<MasqueTunnelLineKind> kinds(CcMasqueStatus s) => [
      for (final l in v(s).lines) l.kind,
    ];

    test('up: ошибка — прошлая, даже в ту же секунду', () {
      const s = CcMasqueStatus(
        state: 'up',
        transport: 'h3',
        connectedSinceUnix: now - 10,
        lastError: 'reset',
        lastErrorUnix: now - 10,
        http3Error: 'old',
        http3ErrorUnix: now - 60,
      );
      expect(v(s).dot, MasqueTunnelDot.green);
      expect(kinds(s), [
        MasqueTunnelLineKind.since,
        MasqueTunnelLineKind.earlierError,
      ]);
    });

    test('up по h2: причина есть — строка, нет — нет строки', () {
      const base = CcMasqueStatus(
        state: 'up',
        transport: 'h2',
        connectedSinceUnix: now,
      );
      expect(kinds(base), [MasqueTunnelLineKind.since]);
      const withReason = CcMasqueStatus(
        state: 'up',
        transport: 'h2',
        connectedSinceUnix: now,
        http3Error: 'no answer',
        http3ErrorUnix: now - 5,
      );
      expect(kinds(withReason), [
        MasqueTunnelLineKind.since,
        MasqueTunnelLineKind.http3Error,
      ]);
      expect(v(withReason).lines.last.text, contains('no answer'));
    });

    test('up через помощника', () {
      const s = CcMasqueStatus(state: 'up', handshakeDetour: 'DE');
      expect(kinds(s), [MasqueTunnelLineKind.openedThrough]);
    });

    test('connecting и down — одни и те же строки ошибок', () {
      CcMasqueStatus s(String state) => CcMasqueStatus(
        state: state,
        lastError: 'timeout',
        lastErrorUnix: now - 7200,
        http3Error: 'no answer',
        http3ErrorUnix: now - 7203,
      );
      final c = v(s('connecting'));
      final d = v(s('down'));
      expect(c.dot, MasqueTunnelDot.grey);
      expect(d.dot, MasqueTunnelDot.orange);
      expect(c.lines, d.lines);
      expect(kinds(s('down')), [
        MasqueTunnelLineKind.lastError,
        MasqueTunnelLineKind.http3Error,
      ]);
      expect(v(const CcMasqueStatus(state: 'connecting')).lines, isEmpty);
    });

    test('отказы jump-сервера — понятной фразой и текстом ядра', () {
      for (final (error, plain) in [
        (
          'handshake through de: EOF; the server address is IPv6, '
              'the jump server has to support IPv6',
          'has to support IPv6 too'
        ),
        (
          'move to the direct line: the server went silent after the first answer',
          'stopped answering'
        ),
        ('the server has no IPv4 or IPv6 address: warp.example', 'No IP address'),
      ]) {
        expect(masqueErrorText(error), allOf(contains(plain), contains('($error)')));
      }
      expect(masqueErrorText('timeout'), 'timeout');
    });

    test('asleep, незнакомое, пустое', () {
      const asleep = CcMasqueStatus(state: 'asleep', lastError: 'x');
      expect(v(asleep).dot, MasqueTunnelDot.grey);
      expect(kinds(asleep), [MasqueTunnelLineKind.wakesUp]);
      final odd = v(const CcMasqueStatus(state: 'paused_by_core'));
      expect((odd.dot, odd.title), (MasqueTunnelDot.grey, 'paused_by_core'));
      expect(masqueTunnelView(const CcMasqueStatus(), nowUnix: now), isNull);
    });
  });

  group('опрос', () {
    for (final (code, stops) in [
      (CcStatusError.unimplemented, true),
      (CcStatusError.notFound, true),
      (CcStatusError.invalidArgument, true),
      (CcStatusError.failedPrecondition, false),
    ]) {
      test('$code: ${stops ? 'остановлен' : 'идёт дальше'}', () {
        fakeAsync((async) {
          var calls = 0;
          final p = MasqueTunnelPoller(
            'warp',
            fetch: (_) async {
              if (++calls == 1) throw PlatformException(code: code);
              return const CcMasqueStatus(state: 'up');
            },
          )..update(tunnelUp: true, foreground: true);
          async.elapse(kMasqueStatusPollInterval * 2);
          expect(calls, stops ? 1 : 3);
          expect(p.polling, !stops);
          expect(p.value?.state, stops ? null : 'up');
          // Возврат на экран остановленный опрос не оживляет.
          p.update(tunnelUp: true, foreground: true);
          expect(p.polling, !stops);
          p.dispose();
        });
      });
    }

    test('фон и выключенный VPN; поздний ответ не показывается', () {
      fakeAsync((async) {
        var calls = 0;
        Completer<CcMasqueStatus>? hung;
        final p = MasqueTunnelPoller(
          'warp',
          fetch: (_) {
            calls++;
            return hung?.future ??
                Future.value(const CcMasqueStatus(state: 'up'));
          },
        )..update(tunnelUp: true, foreground: true);
        async.flushMicrotasks();
        p.update(tunnelUp: true, foreground: false);
        async.elapse(kMasqueStatusPollInterval * 3);
        expect((calls, p.value?.state), (1, 'up'));

        hung = Completer();
        p.update(tunnelUp: true, foreground: true);
        async.elapse(kMasqueStatusPollInterval * 3);
        expect(calls, 2, reason: 'зависший вызов не копит новых');
        p.update(tunnelUp: false, foreground: true);
        hung.complete(const CcMasqueStatus(state: 'down'));
        async.flushMicrotasks();
        expect(p.value, isNull);
        p.dispose();
      });
    });
  });

  group('отладочный отчёт', () {
    late Map<String, Future<Object?> Function(Object? args)> native;
    setUp(() {
      native = {
        'getVpnStatus': (_) async => 'Started',
        'ccGetOutbounds': (_) async => [
          {'tag': 'warp', 'type': 'masque-client'},
          {'tag': 'wg', 'type': 'wireguard'},
          {'tag': 'warp2', 'type': 'masque-client'},
        ],
      };
      messenger.setMockMethodCallHandler(
        channel,
        (c) async => native[c.method]?.call(c.arguments),
      );
    });

    test('VPN выключен — null, ядро не спрашивали', () async {
      native['getVpnStatus'] = (_) async => 'Stopped';
      native['ccGetOutbounds'] = (_) async => fail('лишний вызов');
      expect(await DumpBuilder.masqueStatusSection(), isNull);
    });

    test('ответ одного узла, код отказа другого, чужие типы мимо', () async {
      native['ccGetMasqueStatus'] = (a) async => (a as Map)['tag'] == 'warp'
          ? {'state': 'up', 'transport': 'h3'}
          : throw PlatformException(code: CcStatusError.unimplemented);
      final r = (await DumpBuilder.masqueStatusSection())!;
      expect(r, hasLength(2));
      expect([r[0]['tag'], r[0]['state']], ['warp', 'up']);
      expect(r[1], {'tag': 'warp2', 'error': 'unimplemented'});
    });

    test('зависший узел не держит отчёт и не прячет остальных', () async {
      native['ccGetMasqueStatus'] = (a) => (a as Map)['tag'] == 'warp'
          ? Completer<Object?>().future
          : Future.value({'state': 'down'});
      final r = (await DumpBuilder.masqueStatusSection(
        limit: const Duration(milliseconds: 100),
      ))!;
      expect(r[0], {'tag': 'warp', 'error': 'timeout'});
      expect(r[1]['state'], 'down');
    });

    test('зависло само ядро — одна запись с причиной', () async {
      native['ccGetOutbounds'] = (_) => Completer<Object?>().future;
      expect(
        await DumpBuilder.masqueStatusSection(
          limit: const Duration(milliseconds: 100),
        ),
        [
          {'error': 'timeout'},
        ],
      );
    });
  });
}
