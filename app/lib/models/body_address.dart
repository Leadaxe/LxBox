/// Адрес узла из sing-box-тела: корневые `server` / `server_port`, а у тела
/// со списком `servers[]` (профиль OpenVPN с несколькими `remote`, корневого
/// `server` в нём нет) — первая запись списка. Тем же адресом заполнены поля
/// Server / Port формы OpenVPN.
///
/// `server` пуст — адреса в теле нет; `port` — `null`, когда порт не назван.
({String server, int? port}) bodyAddress(Map<String, dynamic> body) {
  final root = _addressOf(body);
  if (root.server.isNotEmpty) return root;
  final servers = body['servers'];
  if (servers is List && servers.isNotEmpty && servers.first is Map) {
    return _addressOf(servers.first as Map);
  }
  return root;
}

/// Адрес для показа — один на все экраны, списки и окна выбора:
/// `адрес:порт`; порт не назван (`null` или 0, как у OpenConnect) — только
/// адрес; адреса нет (Tailscale, группа) — пустая строка.
String addressText(String server, int? port) => server.isEmpty
    ? ''
    : port == null || port <= 0
        ? server
        : '$server:$port';

({String server, int? port}) _addressOf(Map<dynamic, dynamic> map) {
  final server = map['server'];
  final port = map['server_port'];
  return (
    server: server is String ? server : '',
    port: port is num ? port.toInt() : null,
  );
}
