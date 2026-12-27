import 'dart:convert';

import '../settings_storage.dart';
import '../subscription/input_helpers.dart' show isSubscriptionUrl;
import 'transport/request.dart';

/// Правка настроек, которую можно выполнить на копии (`EditTrial`).
final class EditRoute {
  const EditRoute({required this.checked, this.field});

  /// Спрашивать ли ядро. Нет — у того, что убирает и выключает, и у
  /// перестановок: испортить ими рабочий конфиг нельзя, а отказ не дал бы
  /// убрать негодное.
  final bool checked;

  /// Поле запроса, которое назвать в отказе; `null` — полей несколько.
  final String? field;
}

const _free = EditRoute(checked: false);

/// Правки, которые ядро может не принять: метод и путь → поле. Пустое поле —
/// его называет тело, если оно в нём одно.
const Map<String, String> kCheckedEdits = {
  'POST /rules': 'rule',
  'PATCH /rules/{id}': '',
  'POST /subs': 'input',
  'PATCH /subs/{id}': '',
  'POST /subs/{id}/nodes': 'nodes',
  'PATCH /nodes/{tag}': '',
  'POST /nodes/{tag}/copy': '',
  'POST /directions': '',
  'PATCH /directions/{tag}': '',
  'POST /mixins': '',
  'PATCH /mixins/{id}': '',
  'POST /chains': '',
  'PATCH /chains/{tag}': '',
  'POST /folders': '',
  'POST /folders/{id}/copy': '',
  'POST /folders/{id}/members': 'input',
  'PATCH /folders/{id}/members/{idx}': '',
  'PUT /settings/route_final': '',
  'PUT /settings/enabled_groups': '',
  'PUT /settings/vpn_mode': '',
  'PUT /settings/tun_apps': '',
  'PUT /settings/mtu': '',
  'PUT /settings/vars/{key}': 'value',
  'PUT /settings/dns_options/servers': 'servers',
  'PUT /settings/dns_options/rules': 'rules',
  'POST /settings/dns_options/servers': '',
  'PATCH /settings/dns_options/servers/{tag}': '',
  'POST /settings/dns_options/rules': '',
  'PATCH /settings/dns_options/rules/{key}': '',
};

/// Правки без вопроса ядру.
const Set<String> kFreeEdits = {
  'DELETE /rules/{id}',
  'POST /rules/reorder',
  'POST /rules/move',
  'DELETE /subs/{id}',
  'POST /subs/reorder',
  'DELETE /directions/{tag}',
  'POST /directions/reorder',
  'DELETE /mixins/{id}',
  'POST /mixins/reorder',
  'DELETE /chains/{tag}',
  'DELETE /folders/{id}',
  'POST /folders/{id}/members/reorder',
  'POST /folders/{id}/members/{idx}/ungroup',
  'POST /folders/{id}/members/{idx}/move',
  'POST /folders/{id}/move-server',
  'DELETE /folders/{id}/members/{idx}',
  'DELETE /settings/dns_options/servers/{tag}',
  'POST /settings/dns_options/servers/move',
  'DELETE /settings/dns_options/rules/{key}',
  'POST /settings/dns_options/rules/move',
};

/// Чтения, которые видят правки той же пачки ещё до их записи.
const Set<String> _reads = {
  'rules',
  'subs',
  'nodes',
  'directions',
  'mixins',
  'chains',
  'folders',
  'settings',
};

List<String> _segments(String path) => [
      for (final s in path.split('/'))
        if (s.isNotEmpty) s,
    ];

/// Дословные части главнее мест в скобках: `/rules/reorder` — не правило.
String? _find(Iterable<String> routes, String method, List<String> path) {
  String? best;
  var score = -1;
  for (final r in routes) {
    final at = r.indexOf(' ');
    if (r.substring(0, at) != method) continue;
    final want = _segments(r.substring(at + 1));
    if (want.length != path.length) continue;
    var hits = 0;
    var fits = true;
    for (var i = 0; i < want.length && fits; i++) {
      if (want[i].startsWith('{')) continue;
      fits = want[i] == path[i];
      hits++;
    }
    if (fits && hits > score) {
      best = r;
      score = hits;
    }
  }
  return best;
}

/// Чем вызов является для пробы на копии; `null` — это не правка настроек или
/// такая, которую на копии не выполнить: ходит в сеть, грузит подписку,
/// управляет VPN.
EditRoute? editRouteOf(DebugRequest req) {
  final path = _segments(req.path);
  if (_find(kFreeEdits, req.method, path) != null) return _free;
  final route = _find(kCheckedEdits.keys, req.method, path);
  if (route == null) return null;
  final named = kCheckedEdits[route]!;
  // Остальные переменные в конфиг не идут, а часть их действует сразу.
  if (route == 'PUT /settings/vars/{key}' &&
      !SettingsStorage.isConfigVar(path.last)) {
    return null;
  }
  final body = _bodyOf(req);
  if (body is! Map) {
    return EditRoute(checked: true, field: named.isEmpty ? null : named);
  }
  switch (route) {
    case 'POST /subs' || 'POST /folders/{id}/members':
      // Подписку надо скачать, а узлы от провайдера не судят.
      if (body['url'] != null) return null;
      final input = body['input'];
      if (input is String && input.split('\n').any((l) => _loads(l.trim()))) {
        return null;
      }
    case 'PATCH /subs/{id}':
      if (body.containsKey('url')) return null;
  }
  if (req.method == 'PATCH' && body.length == 1 && body['enabled'] == false) {
    return _free;
  }
  return EditRoute(
    checked: true,
    field: named.isNotEmpty
        ? named
        : body.length == 1
            ? '${body.keys.single}'
            : null,
  );
}

bool _loads(String line) =>
    isSubscriptionUrl(line) || line.toLowerCase().startsWith('lxbox://');

/// Чтение настроек: в пачке его выполняют на той же копии. Проба цепочки
/// (`…/probe`) идёт через работающее ядро.
bool readsSettings(DebugRequest req) {
  final path = _segments(req.path);
  return req.method == 'GET' &&
      path.isNotEmpty &&
      _reads.contains(path.first) &&
      path.last != 'probe';
}

Object? _bodyOf(DebugRequest req) {
  if (req.body.isEmpty) return const <String, dynamic>{};
  try {
    return jsonDecode(utf8.decode(req.body));
  } on FormatException {
    return null;
  }
}
