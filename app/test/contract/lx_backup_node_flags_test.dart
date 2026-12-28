import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/lx_backup.dart';

import '../parser/engine_test_setup.dart';

// §656 (контракт 1.1.126, BACKUP.md) — поля записи узла в LX Backup:
// `skip_tailscale_presets` (старый `skip_presets` читается терпимо),
// `allow_local`, `allow_lan`, `allow_gateway`. Экспорт — только новые ключи и
// только `true`; импорт нового узла — значения файла; совпавший по телу узел —
// слияние «только `true`».

String _file(List<Map<String, dynamic>> sources) => jsonEncode({
  'lx_backup': 2,
  'exported_by': {'app': 'launcher', 'version': 'test'},
  'exported_at': '2026-10-16T00:00:00Z',
  'sources': sources,
});

const _wgBody = {
  'type': 'wireguard',
  'address': ['10.8.0.2/32'],
  'private_key': 'k',
  'peers': [
    {
      'address': '203.0.113.1',
      'port': 51820,
      'public_key': 'p',
      'allowed_ips': ['0.0.0.0/0'],
    },
  ],
};

Map<String, dynamic> _node(String tag, Map<String, Object> flags) => {
  'kind': 'server',
  'tag': tag,
  'enabled': true,
  'body': {..._wgBody, 'private_key': 'k-$tag'},
  ...flags,
};

List<ServerList> _apply(List<ServerList> lists, LxBackupFile file) =>
    mergeBackupServers(lists, file.servers, folders: file.folders).lists;

void main() {
  setUpAll(loadEngineSections);

  test('warp_profile: новый узел берёт из файла; совпавший — тоже, а без поля '
      'в файле держит своё', () {
    LxBackupFile file(Object? v) => parseLxBackup(_file([
          _node('a', {'warp_profile': ?v}),
          {
            'kind': 'folder',
            'id': 'f',
            'name': 'F',
            'nodes': [
              _node('m', {'warp_profile': ?v}),
            ],
          },
        ]));
    List<bool?> of(List<ServerList> l) => [
          l.whereType<UserServer>().single.warpProfile,
          l.whereType<FolderServers>().single.members.single.warpProfile,
        ];
    for (final v in [true, false]) {
      final first = _apply(const [], file(v));
      expect(of(first), [v, v]);
      expect(of(_apply(first, file(null))), [v, v]);
      expect(of(_apply(first, file(!v))), [!v, !v]);
    }
    expect(of(_apply(const [], file(null))), [null, null]);
  });

  group('импорт: чтение полей', () {
    test('свой сервер: skip_presets читается как skip_tailscale_presets', () {
      final file = parseLxBackup(
        _file([
          _node('a', {'skip_presets': true}),
          _node('b', {'skip_presets': false, 'skip_tailscale_presets': true}),
          _node('c', {
            'allow_local': true,
            'allow_lan': true,
            'allow_gateway': true,
          }),
        ]),
      );
      final byTag = {for (final s in file.servers) s.name: s};
      expect(byTag['a']!.skipTailscalePresets, isTrue);
      expect(byTag['b']!.skipTailscalePresets, isTrue);
      final c = byTag['c']!;
      expect(
        [c.skipTailscalePresets, c.allowLocal, c.allowLan, c.allowGateway],
        [false, true, true, true],
      );
      expect(
        file.warnings.where(
          (w) =>
              w.detail.contains('skip_presets') || w.detail.contains('allow_'),
        ),
        isEmpty,
        reason: 'ключи объявлены — без backup_unknown_field',
      );
    });

    test('новый узел получает все четыре поля из файла', () {
      final lists = _apply(
        const [],
        parseLxBackup(
          _file([
            _node('a', {'skip_presets': true, 'allow_gateway': true}),
          ]),
        ),
      );
      final u = lists.single as UserServer;
      expect(u.skipTailscalePresets, isTrue);
      expect(u.allowGateway, isTrue);
      expect(u.allowLocal, isFalse);
      expect(u.allowLan, isFalse);
    });

    test('член папки: поля из файла, старый ключ терпимо', () {
      final lists = _apply(
        const [],
        parseLxBackup(
          _file([
            {
              'kind': 'folder',
              'id': 'f1',
              'name': 'F',
              'nodes': [
                _node('m', {'skip_presets': true, 'allow_lan': true}),
              ],
            },
          ]),
        ),
      );
      final m = (lists.single as FolderServers).members.single;
      expect(m.skipTailscalePresets, isTrue);
      expect(m.allowLan, isTrue);
      expect(m.allowLocal, isFalse);
      expect(m.allowGateway, isFalse);
    });
  });

  group('импорт: совпавший по телу узел — только true', () {
    test('свой сервер: true из файла ставится, своё true не сбрасывается', () {
      final first = _apply(
        const [],
        parseLxBackup(
          _file([
            _node('a', {'allow_local': true, 'skip_tailscale_presets': true}),
          ]),
        ),
      );
      final second = _apply(
        first,
        parseLxBackup(
          _file([
            _node('a', {'allow_lan': true, 'allow_gateway': true}),
          ]),
        ),
      );
      expect(second, hasLength(1), reason: 'совпал по телу — не дублируется');
      final u = second.single as UserServer;
      expect(
        [u.skipTailscalePresets, u.allowLocal, u.allowLan, u.allowGateway],
        [true, true, true, true],
      );

      final third = _apply(second, parseLxBackup(_file([_node('a', {})])));
      final v = third.single as UserServer;
      expect(
        [v.skipTailscalePresets, v.allowLocal, v.allowLan, v.allowGateway],
        [true, true, true, true],
        reason: 'отсутствие полей в файле своё true не сбрасывает',
      );
    });

    test('член папки: слияние в пределах папки', () {
      Map<String, dynamic> folder(Map<String, Object> flags) => {
        'kind': 'folder',
        'id': 'f1',
        'name': 'F',
        'nodes': [_node('m', flags)],
      };
      final first = _apply(
        const [],
        parseLxBackup(
          _file([
            folder({'allow_gateway': true}),
          ]),
        ),
      );
      final second = _apply(
        first,
        parseLxBackup(
          _file([
            folder({'skip_presets': true}),
          ]),
        ),
      );
      final m = (second.single as FolderServers).members.single;
      expect(m.allowGateway, isTrue);
      expect(m.skipTailscalePresets, isTrue);
      final third = _apply(second, parseLxBackup(_file([folder({})])));
      final n = (third.single as FolderServers).members.single;
      expect([n.skipTailscalePresets, n.allowGateway], [true, true]);
    });
  });

  test('экспорт: только новые ключи и только true', () async {
    const raw =
        '[Interface]\nPrivateKey = '
        'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=\n'
        'Address = 10.8.0.2/32\n\n[Peer]\n'
        'PublicKey = xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=\n'
        'Endpoint = 203.0.113.1:51820\nAllowedIPs = 0.0.0.0/0\n';
    final out = await buildLxBackup(
      lists: [
        UserServer(
          id: 's1',
          name: '',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          rawBody: raw,
          skipTailscalePresets: true,
          allowLan: true,
        ),
        FolderServers(
          id: 'f1',
          name: 'F',
          enabled: true,
          tagPrefix: '',
          detourPolicy: DetourPolicy.defaults,
          members: [FolderMember(raw: raw, allowGateway: true)],
        ),
      ],
      rules: const [],
      vars: const {},
    );
    final sources = ((jsonDecode(out.json) as Map)['sources'] as List)
        .cast<Map>();
    final server = sources.firstWhere((s) => s['kind'] == 'server');
    expect(server['skip_tailscale_presets'], true);
    expect(server['allow_lan'], true);
    expect(server.containsKey('skip_presets'), isFalse);
    expect(server.containsKey('allow_local'), isFalse);
    expect(server.containsKey('allow_gateway'), isFalse);
    final member =
        ((sources.firstWhere((s) => s['kind'] == 'folder')['nodes']) as List)
                .single
            as Map;
    expect(member['allow_gateway'], true);
    for (final k in [
      'skip_presets',
      'skip_tailscale_presets',
      'allow_local',
      'allow_lan',
    ]) {
      expect(member.containsKey(k), isFalse, reason: k);
    }
  });

  // §707 итер. 9 (контракт 1.1.159) — поля Taildrop узла, знак «выключено».
  group('disable_taildrop_commands / disable_taildrop_autosave', () {
    test(
      'импорт: новый узел и член папки получают поля, без предупреждений',
      () {
        final file = parseLxBackup(
          _file([
            _node('a', {'disable_taildrop_commands': true}),
            {
              'kind': 'folder',
              'id': 'f1',
              'name': 'F',
              'nodes': [
                _node('m', {'disable_taildrop_autosave': true}),
              ],
            },
          ]),
        );
        expect(
          file.warnings.where((w) => w.detail.contains('taildrop_')),
          isEmpty,
        );
        final lists = _apply(const [], file);
        final u = lists.whereType<UserServer>().single;
        expect(
          [u.disableTaildropCommands, u.disableTaildropAutosave],
          [true, false],
        );
        final m = lists.whereType<FolderServers>().single.members.single;
        expect(
          [m.disableTaildropCommands, m.disableTaildropAutosave],
          [false, true],
        );
      },
    );

    test(
      'совпавший узел: true из файла ставится, отсутствие не сбрасывает',
      () {
        final first = _apply(
          const [],
          parseLxBackup(
            _file([
              _node('a', {'disable_taildrop_autosave': true}),
            ]),
          ),
        );
        final second = _apply(
          first,
          parseLxBackup(
            _file([
              _node('a', {'disable_taildrop_commands': true}),
            ]),
          ),
        );
        final u = second.single as UserServer;
        expect(
          [u.disableTaildropCommands, u.disableTaildropAutosave],
          [true, true],
        );
        final third = _apply(second, parseLxBackup(_file([_node('a', {})])));
        final v = third.single as UserServer;
        expect(
          [v.disableTaildropCommands, v.disableTaildropAutosave],
          [true, true],
        );
      },
    );

    test('имена 1.1.157 не читаются: умолчание «включено»', () {
      final file = parseLxBackup(
        _file([
          _node('a', {'taildrop_commands': true, 'taildrop_autosave': true}),
        ]),
      );
      final u = _apply(const [], file).single as UserServer;
      expect(
        [u.disableTaildropCommands, u.disableTaildropAutosave],
        [false, false],
      );
    });

    test('экспорт: только true', () async {
      const raw =
          '[Interface]\nPrivateKey = '
          'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=\n'
          'Address = 10.8.0.2/32\n\n[Peer]\n'
          'PublicKey = xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=\n'
          'Endpoint = 203.0.113.1:51820\nAllowedIPs = 0.0.0.0/0\n';
      final out = await buildLxBackup(
        lists: [
          UserServer(
            id: 's1',
            name: '',
            enabled: true,
            tagPrefix: '',
            detourPolicy: DetourPolicy.defaults,
            rawBody: raw,
            disableTaildropAutosave: true,
          ),
        ],
        rules: const [],
        vars: const {},
      );
      final server = ((jsonDecode(out.json) as Map)['sources'] as List)
          .cast<Map>()
          .single;
      expect(server['disable_taildrop_autosave'], true);
      expect(server.containsKey('disable_taildrop_commands'), isFalse);
    });
  });

  // §707 (контракт 1.1.160) — `state_dir_id` только переносится,
  // `taildrop_double_copy` (поле лаунчера) молча пропускается.
  group('state_dir_id / taildrop_double_copy', () {
    final idRe = RegExp(r'^ts-[a-z0-9]{6}$');

    test('импорт: новый узел и член папки получают имя из файла', () {
      final file = parseLxBackup(
        _file([
          _node('a', {'state_dir_id': 'home'}),
          {
            'kind': 'folder',
            'id': 'f1',
            'name': 'F',
            'nodes': [
              _node('m', {'state_dir_id': 'ts-abc123'}),
            ],
          },
        ]),
      );
      expect(
        file.warnings.where((w) => w.detail.contains('state_dir_id')),
        isEmpty,
      );
      final lists = _apply(const [], file);
      expect(lists.whereType<UserServer>().single.stateDirId, 'home');
      expect(
        lists.whereType<FolderServers>().single.members.single.stateDirId,
        'ts-abc123',
      );
    });

    test('совпавший узел своё имя не меняет, отсутствие не сбрасывает', () {
      final first = _apply(
        const [],
        parseLxBackup(
          _file([
            _node('a', {'state_dir_id': 'own'}),
          ]),
        ),
      );
      final second = _apply(
        first,
        parseLxBackup(
          _file([
            _node('a', {'state_dir_id': 'other'}),
          ]),
        ),
      );
      expect((second.single as UserServer).stateDirId, 'own');
      final third = _apply(second, parseLxBackup(_file([_node('a', {})])));
      expect((third.single as UserServer).stateDirId, 'own');
      // Свой узел без поля имени не получает.
      final bare = _apply(const [], parseLxBackup(_file([_node('b', {})])));
      final fromFile = _apply(
        bare,
        parseLxBackup(
          _file([
            _node('b', {'state_dir_id': 'x'}),
          ]),
        ),
      );
      expect((fromFile.single as UserServer).stateDirId, '');
    });

    test('новый узел с занятым именем получает другое ts-xxxxxx', () {
      final first = _apply(
        const [],
        parseLxBackup(
          _file([
            _node('a', {'state_dir_id': 'home'}),
          ]),
        ),
      );
      final lists = _apply(
        first,
        parseLxBackup(
          _file([
            _node('b', {'state_dir_id': 'home'}),
            {
              'kind': 'folder',
              'id': 'f1',
              'name': 'F',
              'nodes': [
                _node('m', {'state_dir_id': 'home'}),
              ],
            },
          ]),
        ),
      );
      final servers = lists.whereType<UserServer>().toList();
      expect(servers.first.stateDirId, 'home');
      final b = servers[1].stateDirId;
      final m = lists
          .whereType<FolderServers>()
          .single
          .members
          .single
          .stateDirId;
      expect(b, matches(idRe));
      expect(m, matches(idRe));
      expect(b, isNot(m));
    });

    test('StateDirNames: пустое не генерирует, свободное держит', () {
      final names = StateDirNames({'a'});
      expect(names.adopt(''), '');
      expect(names.adopt('b'), 'b');
      expect(names.adopt('b'), matches(idRe));
    });

    test('taildrop_double_copy: без предупреждения, не применяется', () {
      final file = parseLxBackup(
        _file([
          _node('a', {
            'taildrop_double_copy': {'peer_id': 'n1', 'peer_name': 'pc'},
          }),
        ]),
      );
      expect(
        file.warnings.where((w) => w.detail.contains('taildrop_double')),
        isEmpty,
      );
      expect(_apply(const [], file).single, isA<UserServer>());
    });

    test('экспорт: state_dir_id как есть, taildrop_double_copy нет', () async {
      const raw =
          '[Interface]\nPrivateKey = '
          'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=\n'
          'Address = 10.8.0.2/32\n\n[Peer]\n'
          'PublicKey = xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=\n'
          'Endpoint = 203.0.113.1:51820\nAllowedIPs = 0.0.0.0/0\n';
      UserServer srv(String id, String dir) => UserServer(
        id: id,
        name: '',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        rawBody: raw,
        stateDirId: dir,
      );
      final out = await buildLxBackup(
        lists: [srv('s1', 'ts-q1w2e3')],
        rules: const [],
        vars: const {},
      );
      final server = ((jsonDecode(out.json) as Map)['sources'] as List)
          .cast<Map>()
          .single;
      expect(server['state_dir_id'], 'ts-q1w2e3');
      expect(server.containsKey('taildrop_double_copy'), isFalse);
      final none = await buildLxBackup(
        lists: [srv('s2', '')],
        rules: const [],
        vars: const {},
      );
      final s2 = ((jsonDecode(none.json) as Map)['sources'] as List)
          .cast<Map>()
          .single;
      expect(s2.containsKey('state_dir_id'), isFalse);
    });
  });

  // §707 итер. 9 (контракт 1.1.158, D-141) — секция native_prefs.
  group('native_prefs', () {
    test('экспорт: объект с ключами секции', () async {
      final out = await buildLxBackup(
        lists: const [],
        rules: const [],
        vars: const {},
        nativePrefs: const {
          'auto_start': true,
          'memory_limit': 'auto',
          'notification_restart': false,
          'app_theme_mode': 'dark',
          'not_a_key': 1,
        },
      );
      final np = (jsonDecode(out.json) as Map)['native_prefs'] as Map;
      expect(np, {
        'auto_start': true,
        'memory_limit': 'auto',
        'notification_restart': false,
        'app_theme_mode': 'dark',
      });
    });

    test('экспорт без секции — ключа нет', () async {
      final out = await buildLxBackup(
        lists: const [],
        rules: const [],
        vars: const {},
      );
      expect(
        (jsonDecode(out.json) as Map).containsKey('native_prefs'),
        isFalse,
      );
    });

    test('импорт: известные ключи с типом схемы, без backup_unknown_field', () {
      final raw = jsonDecode(_file(const [])) as Map<String, dynamic>;
      raw['native_prefs'] = {
        'keep_on_exit': false,
        'background_mode': 'lazy',
        'notification_send': false,
        'app_theme_mode': 'light',
        'auto_start': 'yes', // не тот тип
      };
      final file = parseLxBackup(jsonEncode(raw));
      expect(file.nativePrefs, {
        'keep_on_exit': false,
        'background_mode': 'lazy',
        'notification_send': false,
        'app_theme_mode': 'light',
      });
      expect(file.warnings.where((w) => w.code == kWarnUnknownField), isEmpty);
      expect(
        file.warnings
            .where((w) => w.detail == 'native_prefs.auto_start')
            .map((w) => w.code),
        [kWarnFieldTypeMismatch],
      );
    });

    test('импорт: неизвестный ключ секции — backup_unknown_field', () {
      final raw = jsonDecode(_file(const [])) as Map<String, dynamic>;
      raw['native_prefs'] = {'shiny': true};
      final file = parseLxBackup(jsonEncode(raw));
      expect(file.nativePrefs, isEmpty);
      expect(file.warnings.map((w) => w.code), contains(kWarnUnknownField));
    });
  });
}
