// Задача 804 — Find & replace папки: план по членам в их собственном виде.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/import_rule.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/models/source_dialect.dart';
import 'package:lxbox/services/parser/source_classify.dart';
import 'package:lxbox/services/folder_find_replace.dart';

import '../parser/engine_test_setup.dart';

const _ini = '''[Interface]
PrivateKey = aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaA=
Address = 10.0.0.2/32
MTU = 1280
Jc = 4
Jmin = 40
Jmax = 70
S1 = 0
S2 = 0
H1 = 1
H2 = 2
H3 = 3
H4 = 4

[Peer]
PublicKey = bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbA=
Endpoint = a1.tribukvy.ltd:2408
AllowedIPs = 0.0.0.0/0
''';

const _uri =
    'wireguard://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaA%3D@a2.tribukvy.ltd:2408'
    '?address=10.0.0.2%2F32&allowedips=0.0.0.0%2F0&h1=1&h2=2&h3=3&h4=4&jc=4'
    '&jmax=70&jmin=40&mtu=1280&publickey=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbA%3D'
    '&s1=0&s2=0#WARP-2';

const _json = '''{
  "type": "wireguard",
  "tag": "WARP-3",
  "address": ["10.0.0.2/32"],
  "private_key": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaA=",
  "peers": [{"address": "a3.tribukvy.ltd", "port": 2408,
    "public_key": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbA=",
    "allowed_ips": ["0.0.0.0/0"]}],
  "jc": 4, "jmin": 40, "jmax": 70,
  "x_custom": "kept"
}''';

const _vless =
    'vless://11111111-2222-3333-4444-555555555555@ru.example.net:443?security=tls&sni=ru.example.net#RU-Moscow';

FolderServers _folder() => FolderServers(
      id: 'f1',
      name: 'WARP LTE',
      enabled: true,
      tagPrefix: '',
      detourPolicy: DetourPolicy.defaults,
      members: [
        FolderMember(raw: _ini, nameHint: 'WARP-1'),
        FolderMember(raw: _uri),
        FolderMember(raw: _json),
        FolderMember(raw: _vless),
        FolderMember(raw: 'not a server'),
      ],
    );

void main() {
  setUpAll(loadEngineSections);

  test('servers counted, unreadable member left out', () {
    final f = _folder();
    expect(f.members.last.node, isNull);
    final plan = planFolderEdit(f, const FolderEditQuery());
    expect(plan.total, 4);
    // Пустое значение — все серверы; Enable — все уже включены.
    expect(plan.matched, 4);
    expect(plan.changes, 0);
  });

  test('domain replace over the whole server, every source keeps its form', () {
    final f = _folder();
    final plan = planFolderEdit(
        f,
        const FolderEditQuery(
          value: 'tribukvy.ltd',
          action: FolderEditAction.replace,
          find: 'tribukvy.ltd',
          replaceWith: 'limonix.pw',
        ));
    expect(plan.matched, 3);
    expect(plan.changes, 3, reason: plan.items.map((i) => i.reason).join(';'));
    final byIndex = {for (final i in plan.items) i.memberIndex: i};

    final ini = byIndex[0]!.newRaw!;
    expect(ini, contains('Endpoint = a1.limonix.pw:2408'));
    expect(ini, startsWith('[Interface]'));
    expect(sourceDialectOf(ini), SourceDialect.wgIni);

    final uri = byIndex[1]!.newRaw!;
    expect(uri, startsWith('wireguard://'));
    expect(uri, contains('a2.limonix.pw'));

    final json = jsonDecode(byIndex[2]!.newRaw!) as Map<String, dynamic>;
    expect((json['peers'] as List).first['address'], 'a3.limonix.pw');
    expect(json['x_custom'], 'kept', reason: 'verbatim body keeps unknown keys');
    expect(json['tag'], 'WARP-3');
  });

  test('empty Replace with: an address left broken stays as is', () {
    final plan = planFolderEdit(
        _folder(),
        const FolderEditQuery(
          value: 'tribukvy.ltd',
          action: FolderEditAction.replace,
          find: 'tribukvy.ltd',
        ));
    expect(plan.matched, 3);
    expect(plan.changes, 0);
    for (final it in plan.items) {
      expect(it.status, FolderEditStatus.stays);
      expect(it.reason, 'The server address is not valid after the change');
    }
  });

  test('empty Replace with removes a piece of the name', () {
    final plan = planFolderEdit(
        _folder(),
        const FolderEditQuery(
          field: 'tag',
          value: 'RU-',
          action: FolderEditAction.replace,
          targetField: 'tag',
          find: 'RU-',
        ));
    expect(plan.items.single.status, FolderEditStatus.change);
    expect(plan.items.single.newName, 'Moscow');
  });

  test('port outside 1..65535 stays as is', () {
    final plan = planFolderEdit(
        _folder(),
        const FolderEditQuery(
          field: 'tag',
          value: 'RU-',
          action: FolderEditAction.replace,
          targetField: 'server_port',
          replaceWith: '70000',
        ));
    expect(plan.items.single.status, FolderEditStatus.stays);
    expect(plan.items.single.reason, 'The port is not valid after the change');
  });

  test('set jc by field path, other values unchanged', () {
    final plan = planFolderEdit(
        _folder(),
        const FolderEditQuery(
          field: 'type',
          op: ImportRuleOperator.equals,
          value: 'wireguard',
          action: FolderEditAction.replace,
          targetField: 'jc',
          replaceWith: '6',
        ));
    expect(plan.changes, 3);
    final ini = plan.items.firstWhere((i) => i.memberIndex == 0).newRaw!;
    expect(ini, contains('Jc = 6'));
    expect(ini, contains('Jmin = 40'));
    final json = jsonDecode(
        plan.items.firstWhere((i) => i.memberIndex == 2).newRaw!) as Map;
    expect(json['jc'], 6);
  });

  test('list index path writes peers.0.address', () {
    final plan = planFolderEdit(
        _folder(),
        const FolderEditQuery(
          field: 'peers.0.address',
          value: 'a3.',
          action: FolderEditAction.replace,
          targetField: 'peers.0.address',
          replaceWith: 'x.limonix.pw',
        ));
    expect(plan.matched, 1);
    final json = jsonDecode(plan.items.single.newRaw!) as Map;
    expect((json['peers'] as List).first['address'], 'x.limonix.pw');
  });

  test('AWG MTU above 1280 in a .conf / link stays as is', () {
    final plan = planFolderEdit(
        _folder(),
        const FolderEditQuery(
          field: 'type',
          op: ImportRuleOperator.equals,
          value: 'wireguard',
          action: FolderEditAction.replace,
          targetField: 'mtu',
          replaceWith: '1400',
        ));
    final byIndex = {for (final i in plan.items) i.memberIndex: i};
    expect(byIndex[0]!.status, FolderEditStatus.stays);
    expect(byIndex[1]!.status, FolderEditStatus.stays);
    // sing-box объект пишется как есть.
    expect(byIndex[2]!.status, FolderEditStatus.change, reason: byIndex[2]!.reason + byIndex[2]!.lines.join());
  });

  test('disable with Not hits every server whose name lacks WARP', () {
    final plan = planFolderEdit(
        _folder(),
        const FolderEditQuery(
          field: 'tag',
          value: 'WARP',
          negate: true,
          action: FolderEditAction.disable,
        ));
    expect(plan.items.map((i) => i.memberIndex), [3]);
    expect(plan.items.single.enabledAfter, isFalse);
  });

  test('tag rename returns the new name', () {
    final plan = planFolderEdit(
        _folder(),
        const FolderEditQuery(
          field: 'tag',
          op: ImportRuleOperator.equals,
          value: 'RU-Moscow',
          action: FolderEditAction.replace,
          targetField: 'tag',
          replaceWith: 'RU-Moscow-1',
        ));
    expect(plan.items.single.status, FolderEditStatus.change);
    expect(plan.items.single.newName, 'RU-Moscow-1');
  });

  test('empty new name: the server stays, preview does not promise a change',
      () {
    for (final q in const [
      // Field tag, Find empty, Replace with empty: the whole name set to "".
      FolderEditQuery(
        field: 'tag',
        op: ImportRuleOperator.equals,
        value: 'RU-Moscow',
        action: FolderEditAction.replace,
        targetField: 'tag',
      ),
      // Find the whole name, Replace with empty.
      FolderEditQuery(
        field: 'tag',
        op: ImportRuleOperator.equals,
        value: 'RU-Moscow',
        action: FolderEditAction.replace,
        targetField: 'tag',
        find: 'RU-Moscow',
      ),
    ]) {
      final plan = planFolderEdit(_folder(), q);
      expect(plan.changes, 0);
      expect(plan.items.single.status, FolderEditStatus.stays);
      expect(plan.items.single.reason, "A server name can't be empty");
    }
  });

  test('field suggestions come from the folder servers', () {
    final paths = folderFieldPaths(_folder());
    expect(paths, contains('peers.0.address'));
    expect(paths, contains('jc'));
    expect(paths, contains('tag'));
    expect(paths, isNot(contains('type')));
  });

  test('writeJsonPath walks an existing list index, refuses one outside', () {
    final m = <String, dynamic>{
      'peers': [
        {'address': 'a'}
      ]
    };
    expect(writeJsonPath(m, 'peers.0.address', 'b'), isTrue);
    expect((m['peers'] as List).first['address'], 'b');
    expect(writeJsonPath(m, 'peers.3.address', 'c'), isFalse);
  });
}
