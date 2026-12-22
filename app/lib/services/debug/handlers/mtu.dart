import 'dart:convert';

import '../../../controllers/subscription_controller.dart';
import '../../../models/node_spec.dart';
import '../../../models/server_list.dart';
import '../../../models/template_vars.dart';
import '../../settings_storage.dart';
import '../../template_loader.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';
import '_body.dart';
import '_shared.dart';

const _kTunMtuVar = 'tun_mtu';

/// Узлы, у которых размер пакета — поле самого узла.
bool _hasMtu(NodeSpec n) => n is WireguardSpec || n is MasqueSpec;

typedef _Place = ({int entry, int? member, NodeSpec node, bool own});

/// Все узлы с полем `mtu`: свои серверы, члены папок и узлы подписок (их
/// приносит подписка, менять нельзя).
Iterable<_Place> _places(SubscriptionController sub) sync* {
  for (final (i, e) in sub.entries.indexed) {
    final list = e.list;
    if (list is FolderServers) {
      for (final (m, member) in list.members.indexed) {
        final n = member.node;
        if (n != null && _hasMtu(n)) {
          yield (entry: i, member: m, node: n, own: true);
        }
      }
      continue;
    }
    for (final n in list.nodes) {
      if (_hasMtu(n)) {
        yield (entry: i, member: null, node: n, own: list is UserServer);
      }
    }
  }
}

Object? _mtuOf(NodeSpec n) => n.emit(TemplateVars.empty).map['mtu'];

/// `GET /settings/mtu` — размер пакета везде, где приложение его задаёт.
Future<DebugResponse> getMtu(DebugContext ctx) async {
  final sub = ctx.requireSub();
  final template = await TemplateLoader.load();
  final set = await SettingsStorage.getVar(_kTunMtuVar, '');
  return JsonResponse({
    'tun': int.tryParse(
        set.isEmpty ? template.globalVar(_kTunMtuVar)?.defaultValue ?? '' : set),
    'nodes': [
      for (final p in _places(sub))
        {
          'node': p.node.tag,
          'type': p.node.protocol,
          // null — в узле не задан, размер выбирает ядро.
          'mtu': _mtuOf(p.node),
          'source_id': sub.entries[p.entry].id,
          'member': ?p.member,
          'editable': p.own,
        },
    ],
  });
}

/// `PUT /settings/mtu` — `{"tun": 1400}` или `{"node": "<tag>", "mtu": 1280}`.
Future<DebugResponse> putMtu(DebugRequest req, DebugContext ctx) async {
  final body = strictBody(req, const {'tun', 'node', 'mtu'});
  final tun = fieldInt(body, 'tun');
  final tag = fieldString(body, 'node');
  final mtu = fieldInt(body, 'mtu');
  if ((tun == null) == (tag == null) || (tag == null) != (mtu == null)) {
    throw const BadRequest(
        'send {"tun": <size>} or {"node": "<tag>", "mtu": <size>}');
  }
  if (tun != null) {
    if (tun < 1280 || tun > 65535) throw const BadRequest('tun: 1280..65535');
    await SettingsStorage.setVar(_kTunMtuVar, '$tun');
    return JsonResponse({
      'ok': true,
      'action': 'settings-mtu',
      'tun': tun,
      ...await maybeRebuild(req, ctx),
    });
  }
  if (mtu! < 576 || mtu > 9000) throw const BadRequest('mtu: 576..9000');
  final sub = ctx.requireSub();
  final found = [
    for (final p in _places(sub))
      if (p.node.tag == tag) p,
  ];
  if (found.isEmpty) {
    throw NotFound('node "$tag" with an MTU of its own (wireguard, masque); '
        'GET /settings/mtu lists them');
  }
  if (found.length > 1) {
    throw Conflict('node "$tag": ${found.length} nodes have this name; '
        'edit one with PATCH /subs/{id} or /folders/{id}/members/{idx}');
  }
  final p = found.single;
  if (!p.own) {
    throw Conflict('node "$tag" comes from a subscription and cannot be edited');
  }
  final before = _mtuOf(p.node);
  if (before != mtu) {
    // Тот же путь, что Save вкладки JSON экрана узла.
    final text = jsonEncode({...p.node.emit(TemplateVars.empty).map, 'mtu': mtu});
    final list = sub.entries[p.entry].list;
    final source = await checkNodeRaw(text,
        currentRaw: p.member == null
            ? (list as UserServer).rawBody
            : (list as FolderServers).members[p.member!].raw,
        current: p.node,
        force: false);
    final err = p.member == null
        ? await sub.updateConnectionAt(p.entry, [source.text],
            dialect: source.dialect)
        : await sub.updateMemberAt(p.entry, p.member!, source.text,
            dialect: source.dialect);
    if (err != null) throw BadRequest('mtu rejected: ${err.renderEn()}');
  }
  return JsonResponse({
    'ok': true,
    'action': 'settings-mtu',
    'node': tag,
    'before': before,
    'mtu': mtu,
    ...await maybeRebuild(req, ctx),
  });
}
