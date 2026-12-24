// 802 — имя ключа для человека: у ключей подписки её имя и номер.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_text.dart';
import 'package:lxbox/services/ai_chat/secret_labels.dart';
import 'package:lxbox/services/ai_chat/secret_sources.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/parser/uri_parsers.dart';
import 'package:lxbox/services/settings_storage.dart';

import '../../contract_paths.dart';
import '../assistant/assistant_fixtures.dart';

String _uuid(int n) => '11111111-2222-4333-8444-${'$n'.padLeft(12, '0')}';
String _link(int key, String name) =>
    'vless://${_uuid(key)}@$name.example.com:443?security=tls#$name';

void main() {
  late AiSecretLabels labels;
  late AiSecretCollector collector;

  setUpAll(loadTestRegistry);
  setUp(() async {
    await setUpTempStorage();
    labels = AiSecretLabels();
    collector = AiSecretCollector(labels);
    DebugRegistry.I.sub = SubscriptionController();
  });
  tearDown(() {
    DebugRegistry.I.sub?.dispose();
    DebugRegistry.I.sub = null;
  });

  SubscriptionServers sub(String name, List<String> links) =>
      subscription(name, [for (final l in links) parseUri(l)!])
          .copyWith(name: name);

  Future<void> collect(List<ServerList> lists) async {
    await SettingsStorage.saveServerLists(lists);
    DebugRegistry.I.sub!
        .debugSetEntries([for (final l in lists) SubscriptionEntry(list: l)]);
    await collector.collect();
  }

  /// Имя, под которым ключ виден на карточке.
  String nameOf(String value) =>
      aiSecretName(labels.usesOf('/x', labels.maskText(value)).single.secret);

  test('один ключ на всю подписку', () async {
    await collect([
      sub('Liberty VPN', [for (var i = 0; i < 29; i++) _link(1, 'n$i')]),
    ]);
    expect(nameOf(_uuid(1)), 'Liberty VPN, key 1');
    // Ссылка самой подписки — без номера.
    final url = labels.maskText('https://example.com/Liberty VPN');
    expect(
        aiPresent(labels, labels.maskText(_link(1, 'n5'))),
        'vless://[Liberty VPN, key 1]@n5.example.com:443?security=tls#n5');
    expect(url, isNotEmpty);
    final own = labels.toJson()['secrets'] as List;
    expect([for (final s in own.cast<List>()) if (s.length < 5) s[2]],
        contains('Liberty VPN'));
  });

  test('четыре ключа: 29, 4, 1 и 1 сервер; порядок сменился, ключ новый',
      () async {
    final links = [
      for (var i = 0; i < 29; i++) _link(1, 'a$i'),
      for (var i = 0; i < 4; i++) _link(2, 'b$i'),
      _link(3, 'c'),
      _link(4, 'd'),
    ];
    await collect([sub('Liberty VPN', links)]);
    void check() => expect([
          for (var i = 1; i < 5; i++) nameOf(_uuid(i)),
        ], [
          for (var i = 1; i < 5; i++) 'Liberty VPN, key $i',
        ]);
    check();
    await collect([
      sub('Liberty VPN', [_link(5, 'e'), ...links.reversed]),
    ]);
    check();
    expect(nameOf(_uuid(5)), 'Liberty VPN, key 5');
    // Перезапуск: номера прежние, следующий — дальше.
    labels = AiSecretLabels.fromJson(
        jsonDecode(jsonEncode(labels.toJson())) as Map<String, dynamic>);
    collector = AiSecretCollector(labels);
    await collect([
      sub('Liberty VPN', [_link(6, 'f'), ...links]),
    ]);
    check();
    expect(nameOf(_uuid(6)), 'Liberty VPN, key 6');
  });

  test('ss и vmess: ссылка и пара в base64 — тот же ключ, не новый номер',
      () async {
    String b64(String s) => base64.encode(utf8.encode(s));
    String vmess(String host) => 'vmess://${b64(jsonEncode({
          'v': '2', 'ps': host, 'add': '$host.example.com', 'port': '443',
          'id': _uuid(1), 'net': 'tcp',
        }))}';
    final ss = 'ss://${b64('aes-256-gcm:shared-password')}@s.example.com:8388#s';
    await collect([
      sub('Mix', [vmess('v1'), vmess('v2'), ss]),
    ]);
    expect(nameOf(vmess('v1')), 'Mix, key 1');
    expect(nameOf(vmess('v2')), 'Mix, key 1');
    expect(nameOf('shared-password'), 'Mix, key 2');
    expect(nameOf(ss), 'Mix, key 2');
  });

  test('отдельный сервер и сервер в папке — имя сервера; общий ключ — имя '
      'подписки, в двух подписках — первой', () async {
    await collect([
      userServer('u1', parseUri(_link(1, 'alone'))!),
      userServer('u2', parseUri(_link(3, 'shared'))!),
      folder('f', 'Home', [
        FolderMember(
            raw: _link(2, 'inside'),
            node: parseUri(_link(2, 'inside')),
            enabled: true),
      ]),
      sub('First', [_link(3, 'x'), _link(4, 'y')]),
      sub('Second', [_link(4, 'z'), _link(5, 'w')]),
    ]);
    expect([for (var i = 1; i < 6; i++) nameOf(_uuid(i))], [
      'alone',
      'inside',
      'First, key 1',
      'First, key 2',
      'Second, key 1',
    ]);
  });

  test('имя в прежнем разговоре не меняется', () async {
    labels = AiSecretLabels.fromJson({
      'delimiter': '⟦testtest⟧',
      'secrets': [
        [_uuid(1), 'named', 'Spain'],
      ],
    });
    collector = AiSecretCollector(labels);
    await collect([
      sub('Liberty VPN', [_link(1, 'es'), _link(2, 'nl')]),
    ]);
    expect([nameOf(_uuid(1)), nameOf(_uuid(2))],
        ['Spain', 'Liberty VPN, key 1']);
  });
}
