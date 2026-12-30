/// Класс вызова Debug API для чата-помощника: чтение выполняется сразу,
/// изменение — после карточки, опасное — после красной карточки.
enum AiCallClass { read, change, dangerous }

/// Не-GET маршруты Debug API и их класс. Любой `GET` — чтение, любой
/// `DELETE` — опасное; маршрут вне таблицы — изменение, то есть новый
/// маршрут без карточки не выполнится. Тест сверяет таблицу со справкой.
const Map<String, AiCallClass> kAiCallClasses = {
  // Проверки: ничего не сохраняют.
  'POST /assistant/check-url': AiCallClass.read,
  'POST /assistant/check-exit': AiCallClass.read,
  'POST /action/check-config': AiCallClass.read,
  'POST /action/urltest': AiCallClass.read,
  'POST /action/urltest-all': AiCallClass.read,
  'POST /nodes/test': AiCallClass.read,
  'POST /action/pathmtu': AiCallClass.read,
  'POST /diagnostics/url-check': AiCallClass.read,
  'POST /diagnostics/stun': AiCallClass.read,
  'POST /diagnostics/keys': AiCallClass.read,
  'POST /diagnostics/rule-sets': AiCallClass.read,
  'POST /diagnostics/dns': AiCallClass.read,
  'POST /diagnostics/whois': AiCallClass.read,
  'POST /diagnostics/route': AiCallClass.read,
  'POST /diagnostics/exits': AiCallClass.read,
  'POST /folders/{id}/probe': AiCallClass.read,
  'POST /tailscale/ping': AiCallClass.read,

  // Теряют данные, отправляют их наружу или меняют доступ к самому API.
  'PUT /config': AiCallClass.dangerous,
  'POST /backup/import': AiCallClass.dangerous,
  'PUT /settings/config_locked': AiCallClass.dangerous,
  'POST /impair/{tag}/set': AiCallClass.dangerous,
  'POST /impair/{tag}/schedule': AiCallClass.dangerous,
  'POST /logs/clear': AiCallClass.dangerous,
  'POST /action/clear-srs': AiCallClass.dangerous,
  'POST /usage/send': AiCallClass.dangerous,
  'POST /taildrop/send': AiCallClass.dangerous,
  'POST /taildrop/inbox/delete': AiCallClass.dangerous,

  'POST /action/start-vpn': AiCallClass.change,
  'POST /action/start-vpn-headless': AiCallClass.change,
  'POST /action/stop-vpn': AiCallClass.change,
  'POST /action/reconnect': AiCallClass.change,
  'POST /action/reload-vpn': AiCallClass.change,
  'POST /action/clear-error': AiCallClass.change,
  'POST /action/force-stop-vpn': AiCallClass.change,
  'POST /action/set-core-hang-limit': AiCallClass.change,
  'POST /action/set-transient-timeout': AiCallClass.change,
  'POST /action/reset-network': AiCallClass.change,
  'POST /action/clear-dns-cache': AiCallClass.change,
  'POST /connections/close': AiCallClass.change,
  'POST /subs/{id}/nodes': AiCallClass.change,
  // Тратят десятки мегабайт трафика человека.
  'POST /diagnostics/network-quality': AiCallClass.change,
  'POST /diagnostics/speed-test': AiCallClass.change,
  'POST /action/quic-knobs': AiCallClass.change,
  'POST /action/switch-node': AiCallClass.change,
  'POST /action/set-group': AiCallClass.change,
  'POST /action/rebuild-config': AiCallClass.change,
  'POST /action/refresh-subs': AiCallClass.change,
  'POST /action/download-srs': AiCallClass.change,
  'POST /action/toast': AiCallClass.change,
  'POST /action/emulate-error': AiCallClass.change,
  'POST /action/check-updates': AiCallClass.change,
  'POST /action/preview-empty-state': AiCallClass.change,
  'POST /warp': AiCallClass.change,
  'POST /warp/quick': AiCallClass.change,
  'POST /rules': AiCallClass.change,
  'PATCH /rules/{id}': AiCallClass.change,
  'POST /rules/reorder': AiCallClass.change,
  'POST /rules/move': AiCallClass.change,
  'POST /subs': AiCallClass.change,
  'PATCH /subs/{id}': AiCallClass.change,
  'POST /subs/{id}/refresh': AiCallClass.change,
  'POST /subs/reorder': AiCallClass.change,
  'POST /subs/{id}/rules': AiCallClass.change,
  'PATCH /subs/{id}/rules/{idx}': AiCallClass.change,
  'POST /subs/{id}/rules/reorder': AiCallClass.change,
  'PATCH /nodes/{tag}': AiCallClass.change,
  'POST /nodes/{tag}/copy': AiCallClass.change,
  'POST /assistant/exit': AiCallClass.change,
  'POST /assistant/connection': AiCallClass.change,
  'POST /directions': AiCallClass.change,
  'PATCH /directions/{tag}': AiCallClass.change,
  'POST /directions/reorder': AiCallClass.change,
  'POST /snapshots': AiCallClass.change,
  'POST /snapshots/{name}/restore': AiCallClass.dangerous,
  'POST /workspaces': AiCallClass.change,
  'PATCH /workspaces/{name}': AiCallClass.change,
  'POST /mixins': AiCallClass.change,
  'PATCH /mixins/{id}': AiCallClass.change,
  'POST /mixins/reorder': AiCallClass.change,
  'POST /groups': AiCallClass.change,
  'PATCH /groups/{tag}': AiCallClass.change,
  'POST /chains': AiCallClass.change,
  'PATCH /chains/{tag}': AiCallClass.change,
  'POST /folders': AiCallClass.change,
  'POST /folders/{id}/copy': AiCallClass.change,
  'POST /folders/{id}/members': AiCallClass.change,
  'PATCH /folders/{id}/members/{idx}': AiCallClass.change,
  'POST /folders/{id}/members/reorder': AiCallClass.change,
  'POST /folders/{id}/members/{idx}/ungroup': AiCallClass.change,
  'POST /folders/{id}/members/{idx}/move': AiCallClass.change,
  'POST /folders/{id}/move-server': AiCallClass.change,
  'POST /core_reject/banner/dismiss': AiCallClass.change,
  'POST /core_reject/prompt': AiCallClass.change,
  'POST /core_reject/cancel': AiCallClass.change,
  'POST /core_reject/reset': AiCallClass.change,
  'POST /core_reject/enable': AiCallClass.change,
  'POST /wifi_history': AiCallClass.change,
  'POST /profiler/live/start': AiCallClass.change,
  'POST /profiler/live/stop': AiCallClass.change,
  'POST /nudges/reset': AiCallClass.change,
  'POST /nudges/preview': AiCallClass.change,
  'POST /taildrop/inbox/save': AiCallClass.change,
  'POST /taildrop/inbox/cancel': AiCallClass.change,
  'PUT /taildrop/settings': AiCallClass.change,
  'PUT /settings/route_final': AiCallClass.change,
  'PUT /settings/node_sort': AiCallClass.change,
  'PUT /settings/vpn_mode': AiCallClass.change,
  'PUT /settings/ping_options': AiCallClass.change,
  'PUT /settings/ping_options/groups/{tag}': AiCallClass.change,
  'PUT /settings/tun_apps': AiCallClass.change,
  'PUT /settings/mtu': AiCallClass.change,
  'PUT /settings/vars/{key}': AiCallClass.change,
  'PUT /settings/dns_options/servers': AiCallClass.change,
  'PUT /settings/dns_options/rules': AiCallClass.change,
  'POST /settings/dns_options/servers': AiCallClass.change,
  'PATCH /settings/dns_options/servers/{tag}': AiCallClass.change,
  'POST /settings/dns_options/servers/move': AiCallClass.change,
  'POST /settings/dns_options/rules': AiCallClass.change,
  'PATCH /settings/dns_options/rules/{key}': AiCallClass.change,
  'POST /settings/dns_options/rules/move': AiCallClass.change,
  'POST /settings/rebuild-config': AiCallClass.change,
  'PUT /settings/core_logs_enabled': AiCallClass.change,
  'PUT /settings/core_logs_verbose': AiCallClass.change,
  'PUT /settings/app': AiCallClass.change,
  'PUT /settings/vpn/allow_bypass': AiCallClass.change,
  'PUT /settings/vpn/allow_tailscale_ssh': AiCallClass.change,
  'PUT /settings/vpn/keep_on_exit': AiCallClass.change,
  'PUT /settings/vpn/background_mode': AiCallClass.change,
};

/// Чего «Откатить всё» не вернёт: этого нет в снимке настроек.
const Set<String> _kBeyondUndo = {
  'DELETE /snapshots/{name}',
  'DELETE /workspaces/{name}',
  'POST /logs/clear',
  'POST /usage/send',
  'POST /taildrop/send',
  'POST /taildrop/inbox/delete',
  'PUT /settings/vpn/allow_tailscale_ssh',
};

/// Вернёт ли снимок настроек то, что вызов удалит.
bool aiUndoReturns(String method, String path) => !_kBeyondUndo.any((r) {
      final at = r.indexOf(' ');
      final want = _segments(r.substring(at + 1));
      final got = _segments(path);
      return r.substring(0, at) == method &&
          want.length == got.length &&
          [
            for (var i = 0; i < want.length; i++)
              want[i].startsWith('{') || want[i] == got[i],
          ].every((x) => x);
    });

/// Переменные самого Debug API: их запись — опасное изменение.
const Set<String> kAiDangerousVars = {
  'debug_enabled',
  'debug_token',
  'debug_port',
  'config_locked_for_debug',
};

List<String> _segments(String path) => [
      for (final s in path.split('/'))
        if (s.isNotEmpty) s,
    ];

String _decoded(String s) {
  try {
    return Uri.decodeComponent(s);
  } catch (_) {
    return s;
  }
}

/// Подходит ли [path] под [pattern] с местами `{name}`; число совпавших
/// дословно частей или `-1`. Дословная часть главнее места: `/rules/reorder`
/// не читается как `/rules/{id}`.
int _match(List<String> pattern, List<String> path) {
  if (pattern.length != path.length) return -1;
  var literal = 0;
  for (var i = 0; i < pattern.length; i++) {
    if (pattern[i].startsWith('{')) continue;
    if (pattern[i] != _decoded(path[i])) return -1;
    literal++;
  }
  return literal;
}

/// Записан ли маршрут в таблице (у `GET` и `DELETE` класс задаёт метод).
bool aiCallIsListed(String method, String path) =>
    method == 'GET' || method == 'DELETE' || _lookup(method, path) != null;

AiCallClass? _lookup(String method, String path) {
  final parts = _segments(path);
  AiCallClass? best;
  var bestScore = -1;
  for (final e in kAiCallClasses.entries) {
    final space = e.key.indexOf(' ');
    if (e.key.substring(0, space) != method) continue;
    final score = _match(_segments(e.key.substring(space + 1)), parts);
    if (score > bestScore) {
      bestScore = score;
      best = e.value;
    }
  }
  return best;
}

/// Класс вызова. [path] — без query.
AiCallClass classifyAiCall(String method, String path) {
  final m = method.toUpperCase();
  if (m == 'GET') return AiCallClass.read;
  if (m == 'DELETE') return AiCallClass.dangerous;
  final parts = _segments(path);
  if (parts.length >= 3 &&
      parts[0] == 'settings' &&
      parts[1] == 'vars' &&
      kAiDangerousVars.contains(_decoded(parts[2]))) {
    return AiCallClass.dangerous;
  }
  return _lookup(m, path) ?? AiCallClass.change;
}
