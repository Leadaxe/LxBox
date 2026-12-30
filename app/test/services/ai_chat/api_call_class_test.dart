import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/api_call_class.dart';
import 'package:lxbox/services/debug/context.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/debug/handlers/help.dart';
import 'package:lxbox/services/debug/transport/request.dart';
import 'package:lxbox/services/debug/transport/response.dart';

void main() {
  Future<Set<String>> helpRoutes() async {
    final resp = await helpHandler(
      DebugRequest(
        method: 'GET',
        uri: Uri.parse('/help?format=json'),
        headers: const {},
        body: Uint8List(0),
        receivedAt: DateTime.utc(2026),
      ),
      DebugContext(
        registry: DebugRegistry.I,
        appStartedAt: DateTime.utc(2020),
      ),
    ) as JsonResponse;
    return {
      for (final e in ((resp.body as Map)['endpoints'] as List).cast<Map>())
        for (final m in '${e['method']}'.split('|')) '$m ${e['path']}',
    };
  }

  test('каждый маршрут справки, кроме GET и DELETE, есть в таблице', () async {
    final missing = [
      for (final r in await helpRoutes())
        if (!r.startsWith('GET ') &&
            !r.startsWith('DELETE ') &&
            !kAiCallClasses.containsKey(r.split('?').first))
          r,
    ];
    expect(missing, isEmpty, reason: 'назовите класс вызова в таблице');
  });

  test('в таблице нет маршрутов, которых нет в справке', () async {
    final help = {for (final r in await helpRoutes()) r.split('?').first};
    final extra = kAiCallClasses.keys.where((k) => !help.contains(k)).toSet();
    // Второе имя пересборки, в справке не описано.
    expect(extra, {'POST /settings/rebuild-config'});
  });

  test('классы', () {
    AiCallClass c(String r) {
      final p = r.split(' ');
      return classifyAiCall(p[0], p[1]);
    }

    expect(c('GET /backup/export'), AiCallClass.read);
    expect(c('POST /assistant/check-url'), AiCallClass.read);
    expect(c('POST /folders/abc/probe'), AiCallClass.read);
    expect(c('PATCH /rules/abc'), AiCallClass.change);
    expect(c('POST /rules/reorder'), AiCallClass.change);
    expect(c('PUT /settings/vars/mtu'), AiCallClass.change);
    expect(c('PUT /settings/vars/debug_token'), AiCallClass.dangerous);
    expect(c('PUT /settings/vars/%64ebug_token'), AiCallClass.dangerous);
    expect(c('PUT /config'), AiCallClass.dangerous);
    expect(c('DELETE /subs/abc'), AiCallClass.dangerous);
    expect(c('delete /never/seen'), AiCallClass.dangerous);
    expect(c('POST /never/seen'), AiCallClass.change);
    expect(aiCallIsListed('POST', '/never/seen'), isFalse);
  });

  test('чего «Откатить всё» не вернёт', () {
    for (final (m, p) in [
      ('DELETE', '/workspaces/Home'), ('DELETE', '/snapshots/x'),
      ('POST', '/logs/clear'), ('POST', '/taildrop/send'),
      ('POST', '/taildrop/inbox/delete'), ('POST', '/usage/send'),
      ('PUT', '/settings/vpn/allow_tailscale_ssh'), //
    ]) {
      expect(aiUndoReturns(m, p), isFalse, reason: '$m $p');
    }
    for (final (m, p) in [
      ('DELETE', '/subs/a'), ('DELETE', '/folders/f/members/0'),
      ('DELETE', '/rules/r'), ('DELETE', '/settings/dns_options/servers/t'),
      ('PUT', '/config'), ('POST', '/backup/import'), //
    ]) {
      expect(aiUndoReturns(m, p), isTrue, reason: '$m $p');
    }
  });
}
