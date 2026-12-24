import 'dart:async';

import '../../../vpn/cc_channel.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import '_shared.dart' show fieldBool, fieldString;

/// `/connections` — живые соединения ядра, как на экране Connections.
Future<DebugResponse> connectionsHandler(
    DebugRequest req, DebugContext ctx) async {
  final cc = CcChannel.instance;
  if (req.path == '/connections' && req.method == 'GET') {
    final q = (req.q('q') ?? '').trim().toLowerCase();
    final limit = int.tryParse(req.q('limit') ?? '100') ?? 0;
    if (limit < 1 || limit > 500) throw const BadRequest('limit: 1..500');
    final live = [
      for (final c in await _snapshot(cc))
        if (!c.isClosed && (q.isEmpty || _text(c).contains(q))) c,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return JsonResponse({
      'total': live.length,
      'connections': [for (final c in live.take(limit)) _json(c)],
    });
  }
  if (req.path == '/connections/close' && req.method == 'POST') {
    final body = strictBody(req, const {'id', 'all'});
    final id = (fieldString(body, 'id') ?? '').trim();
    final all = fieldBool(body, 'all') ?? false;
    if (id.isEmpty == !all) {
      throw const BadRequest('body: {"id": "..."} or {"all": true}');
    }
    final ok = all ? await cc.closeConnections() : await cc.closeConnection(id);
    if (!ok) throw const Conflict('not closed: VPN off or no such connection');
    return JsonResponse({'ok': true});
  }
  throw NotFound('connections: ${req.method} ${req.path}');
}

/// Список приходит потоком только при подписчике: первый кадр может быть
/// прошлым, поэтому берётся последний за короткое время.
Future<List<CcConnection>> _snapshot(CcChannel cc) async {
  var last = const <CcConnection>[];
  await cc.acquireProfiler();
  final sub = cc.connections.listen((c) => last = c, onError: (_) {});
  try {
    await Future<void>.delayed(const Duration(milliseconds: 1500));
  } finally {
    await sub.cancel();
    await cc.releaseProfiler();
  }
  return last;
}

String _text(CcConnection c) => [
      c.domain,
      c.destination,
      c.packageName,
      c.rule,
      c.outbound,
      ...c.chains,
    ].join('\n').toLowerCase();

Map<String, Object?> _json(CcConnection c) => {
      'id': c.id,
      if (c.packageName.isNotEmpty) 'app': c.packageName,
      if (c.domain.isNotEmpty) 'domain': c.domain,
      'destination': c.destination,
      'network': c.network,
      if (c.protocol.isNotEmpty) 'protocol': c.protocol,
      'rule': c.rule,
      'chain': c.chains.isEmpty ? [c.outbound] : c.chains,
      if (c.detours.isNotEmpty) 'detours': c.detours,
      if (!c.isStandardInbound) 'from': c.sourceLabel,
      'up': c.uplink,
      'down': c.downlink,
      'started_at': DateTime.fromMillisecondsSinceEpoch(c.createdAt, isUtc: true)
          .toIso8601String(),
    };
