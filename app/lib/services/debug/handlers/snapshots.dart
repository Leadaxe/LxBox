import '../../snapshots/snapshot_service.dart';
import '../../snapshots/snapshot_store.dart';
import '../../workspaces/workspace_store.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';

/// `/snapshots/*` — снапшоты: всё состояние приложения под именем и возврат к
/// нему без перезапуска приложения (802). Сверх рабочего пространства — собранный
/// конфиг, выбранные серверы, VPN включён или выключен.
///
/// - `GET    /snapshots`                → `{snapshots:[…]}`
/// - `POST   /snapshots`                → `{"name"}` → 201; имя занято → 409
/// - `POST   /snapshots/{name}/restore` → вернуть; снапшот остаётся
/// - `DELETE /snapshots/{name}`         → удалить
///
/// `ai_step`, `ai_start` и `ai_last` ведёт AI-чат: их можно только вернуть.
Future<DebugResponse> snapshotsHandler(
    DebugRequest req, DebugContext ctx) async {
  final s = req.uri.pathSegments;
  if (s.length == 1) {
    return switch (req.method) {
      'GET' => _list(),
      'POST' => _create(req),
      _ => throw BadRequest('method ${req.method} not allowed on /snapshots'),
    };
  }
  if (s.length == 3 && s[2] == 'restore' && req.method == 'POST') {
    return _restore(await _existing(s[1]));
  }
  if (s.length == 2 && s[1].isNotEmpty && req.method == 'DELETE') {
    _notOwn(s[1]);
    await _existing(s[1]);
    await SnapshotService.I.delete(s[1]);
    return _list();
  }
  throw NotFound('snapshots path: ${req.method} ${req.path}');
}

Future<SnapshotInfo> _existing(String name) async =>
    await SnapshotService.I.read(name) ?? (throw NotFound('snapshot: $name'));

void _notOwn(String name) {
  if (SnapshotService.isOwn(name)) {
    throw Conflict('snapshot "$name" belongs to the AI chat');
  }
}

Future<DebugResponse> _list({int status = 200}) async => JsonResponse({
      'snapshots': [
        for (final s in await SnapshotService.I.list())
          {
            'name': s.name,
            'saved_at': s.savedAt.toUtc().toIso8601String(),
            'workspace': s.workspace,
            'vpn_up': s.vpnUp,
            'size_bytes': await SnapshotStore.I.sizeBytes(s.name),
          },
      ],
    }, status: status);

Future<DebugResponse> _create(DebugRequest req) async {
  final raw = strictBody(req, const {'name'})['name'];
  if (raw is! String) throw const BadRequest('body must be {"name":"..."}');
  final name = raw.trim();
  final bad = WorkspaceStore.validateName(name);
  if (bad != null) throw BadRequest('invalid snapshot name: ${bad.name}');
  _notOwn(name);
  if (await SnapshotService.I.read(name) != null) {
    throw Conflict('snapshot "$name" already exists');
  }
  await SnapshotService.I.take(name);
  return _list(status: 201);
}

Future<DebugResponse> _restore(SnapshotInfo s) async {
  String? vpnError;
  try {
    await SnapshotService.I.restore(s);
  } on SnapshotVpnError catch (e) {
    vpnError = e.reason;
  }
  return JsonResponse({
    'ok': true,
    'restored': s.name,
    'vpn_up': s.vpnUp,
    'vpn_error': ?vpnError,
  });
}
