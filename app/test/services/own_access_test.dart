import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/ai_chat/risky_calls.dart';
import 'package:lxbox/services/own_access.dart';

import '../parser/engine_test_setup.dart';

/// TASKS_LXBOX §294 — настройки, о которых спрашивают перед добавлением: в
/// каком бы виде ни пришёл сервер, и не у обычного сервера.
void main() {
  setUpAll(loadEngineSections);

  const ssh = '{"type":"tailscale","tag":"t","ssh_server":{"enabled":true}}';
  const login = OwnAccess.remoteLogin;
  const program = OwnAccess.runsProgram;
  const folder = OwnAccess.ownFolder;
  String b64(String s) => base64Url.encode(utf8.encode(s)).replaceAll('=', '');

  for (final (name, text, want) in <(String, Object, Set<OwnAccess>)>[
    ('document', ssh, {login}),
    ('another case', '{"type":"tailscale","SSH_Server":{"enabled":true}}', {login}),
    ('escaped name', r'{"type":"tailscale","\u0073sh_server":{"enabled":true}}', {login}),
    ('document in a string', jsonEncode({'text': ssh}), {login}),
    ('among links', 'ss://x@a.example:1\n$ssh', {login}),
    ('after another document', '{"a":"}"} $ssh', {login}),
    ('base64', base64.encode(utf8.encode(ssh)), {login}),
    ('link', 'lxbox://node/${b64(ssh)}', {login}),
    ('comments', '{ // mine\n"csd": {"wrapper_path": "/x"}}', {program}),
    ('cut', '{"type":"openconnect","hip": {"wrapper_path": "/x"', {program}),
    ('decoded', {'body': {'TNCC': {'wrapper_path': '/x'}}}, {program}),
    (
      'all',
      '[{"hip":{"wrapper_path":"/x"},"state_directory":"/y"},$ssh]',
      {login, program, folder}
    ),
    ('taildrop folder', '{"taildrop_directory":"/y"}', {folder}),
    (
      'switched off',
      '{"type":"tailscale","ssh_server":{"enabled":false},"csd":{},"state_directory":""}',
      <OwnAccess>{}
    ),
    ('ordinary', '{"type":"vless","server":"ssh_server.example","tag":"hip"}', <OwnAccess>{}),
    ('share link', 'vless://11111111-2222-4333-8444-555555555555@a.example:443#csd', <OwnAccess>{}),
    ('address', 'https://example.com/ssh_server', <OwnAccess>{}),
  ]) {
    test(name, () => expect(findOwnAccess(text), want));
  }

  test('помощник: разрешить SSH-сервер — удалённый вход, снять — нет', () {
    AiCall put(Object? body) => AiCall(
        method: 'PUT', api: '/settings/vpn/allow_tailscale_ssh', body: body);
    expect(aiOwnAccess(put({'enabled': true})), {login});
    expect(aiOwnAccess(put(null)), {login});
    expect(aiOwnAccess(put({'enabled': false})), isEmpty);
  });
}
