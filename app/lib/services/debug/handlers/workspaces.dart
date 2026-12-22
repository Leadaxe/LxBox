import '../../workspaces/workspace_controller.dart';
import '../../workspaces/workspace_store.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';

/// `/workspaces/*` — рабочие пространства (§417): копия текущих настроек под
/// именем, переименование, удаление. Адрес записи — имя.
///
/// - `GET    /workspaces`        → `{current, workspaces:[…]}`
/// - `POST   /workspaces`        → `{"name"}`: копия текущего состояния → 201;
///                                 текущее пространство не меняется
/// - `PATCH  /workspaces/{name}` → `{"name": новое}`
/// - `DELETE /workspaces/{name}` → удалить; текущее нельзя (409)
Future<DebugResponse> workspacesHandler(
    DebugRequest req, DebugContext ctx) async {
  final s = req.uri.pathSegments;
  try {
    if (s.length == 1) {
      return switch (req.method) {
        'GET' => await _list(),
        'POST' => await _create(req),
        _ => throw BadRequest('method ${req.method} not allowed on /workspaces'),
      };
    }
    if (s.length != 2 || s[1].isEmpty) {
      throw NotFound('workspaces path: ${req.path}');
    }
    return switch (req.method) {
      'PATCH' => await _rename(s[1], req),
      'DELETE' => await _delete(s[1]),
      _ => throw BadRequest(
          'method ${req.method} not allowed on /workspaces/{name}'),
    };
  } on WorkspaceError catch (e) {
    throw switch (e.kind) {
      WorkspaceErrorKind.notFound => NotFound('workspace: ${e.name}'),
      WorkspaceErrorKind.exists =>
        Conflict('workspace "${e.name}" already exists'),
      WorkspaceErrorKind.isCurrent =>
        Conflict('workspace "${e.name}" is the current one'),
      WorkspaceErrorKind.invalidName =>
        BadRequest('invalid workspace name: ${e.nameError?.name}'),
    };
  }
}

Future<DebugResponse> _list({int status = 200}) async {
  final m = await WorkspaceStore.I.readManifest();
  return JsonResponse({
    'current': m.current,
    'workspaces': [
      // До первой загрузки у текущего пространства папки нет, но оно есть.
      if (!m.hasSlot(m.current))
        {'name': m.current, 'current': true, 'saved_at': null, 'size_bytes': 0},
      for (final slot in m.slots)
        {
          'name': slot.name,
          'current': slot.name == m.current,
          'saved_at': slot.savedAt.toUtc().toIso8601String(),
          'size_bytes': await WorkspaceStore.I.slotSizeBytes(slot.name),
        },
    ],
  }, status: status);
}

String _name(DebugRequest req) {
  final name = strictBody(req, const {'name'})['name'];
  if (name is! String) throw const BadRequest('body must be {"name":"..."}');
  return name;
}

/// Смена пространства держит файлы сцены: копия посреди неё смешала бы два.
void _notSwitching() {
  final ws = WorkspaceController.I;
  if (ws.busy || ws.switching) {
    throw const Conflict('a workspace is being loaded, try again');
  }
}

Future<DebugResponse> _create(DebugRequest req) async {
  final name = _name(req);
  _notSwitching();
  await WorkspaceController.I.copyTo(name);
  return _list(status: 201);
}

Future<DebugResponse> _rename(String old, DebugRequest req) async {
  final name = _name(req);
  _notSwitching();
  await WorkspaceController.I.rename(old, name);
  return _list();
}

Future<DebugResponse> _delete(String name) async {
  _notSwitching();
  await WorkspaceController.I.delete(name);
  return _list();
}
