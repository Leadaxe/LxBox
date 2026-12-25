// 802 — карточка удаления: сколько серверов уйдёт с папкой или подпиской,
// говорит приложение.
import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/auto_select.dart';
import 'package:lxbox/models/node_spec.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/screens/ai_chat/ai_chat_delete_loss.dart';
import 'package:lxbox/services/ai_chat/batch_runner.dart';
import 'package:lxbox/services/contract/group_genus.dart';
import 'package:lxbox/services/debug/debug_registry.dart';
import 'package:lxbox/services/l10n/locale_controller.dart';

import '../parser/engine_test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadEngineSections);

  FolderServers folder(String id, int servers) => FolderServers(
        id: id,
        name: 'Работа',
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        members: [
          for (var i = 0; i < servers; i++)
            FolderMember(raw: 'trojan://p@10.0.0.$i:443#n$i'),
          FolderMember.auto(AutoSelectSpec(
            id: 'pick',
            tag: 'Pick',
            label: 'Pick',
            genus: GroupGenus.manual,
            membership: const ExplicitMembers([]),
          )),
        ],
      );

  setUp(() {
    DebugRegistry.I.sub = SubscriptionController()
      ..debugSetEntries([
        SubscriptionEntry(list: folder('f5', 5)),
        SubscriptionEntry(list: folder('f1', 1)),
        SubscriptionEntry(list: folder('f0', 0)),
        SubscriptionEntry(
            list: SubscriptionServers(
              id: 's40',
              name: 'X',
              enabled: true,
              tagPrefix: '',
              detourPolicy: DetourPolicy.defaults,
              url: 'https://example.com/sub',
            ),
            nodeCount: 40),
      ]);
  });
  tearDown(() {
    DebugRegistry.I.sub?.dispose();
    DebugRegistry.I.sub = null;
    LocaleController.I.resetForTesting();
  });

  String? loss(String api, [String method = 'DELETE']) =>
      aiDeleteLoss(AiCall(method: method, api: api));

  test('папка и подписка; авто-узел не сервер', () {
    expect(loss('/folders/f5'), 'Folder “Работа” and 5 servers in it');
    // Через /subs папка уходит вместе с серверами, что бы ни просили.
    expect(loss('/subs/f5?keep_servers=true'),
        'Folder “Работа” and 5 servers in it');
    expect(loss('/folders/f5?target=vpn-1&keep_servers=true'),
        'Folder “Работа”. 5 servers from it become standalone.');
    expect(loss('/folders/f1'), 'Folder “Работа” and 1 server in it');
    expect(loss('/subs/s40?rebuild=true'), 'Subscription “X” and its 40 servers');
  });

  test('нечего сказать', () {
    for (final api in ['/folders/f0', '/folders/no', '/folders/f5/members/0',
        '/rules/f5', '/subs', '%']) {
      expect(loss(api), isNull, reason: api);
    }
    expect(loss('/folders/f5', 'PATCH'), isNull);
  });

  test('по-русски', () async {
    await LocaleController.I.bootstrap('ru');
    expect(loss('/folders/f5'), 'Папка «Работа» и 5 серверов в ней');
    expect(loss('/folders/f1'), 'Папка «Работа» и 1 сервер в ней');
    expect(loss('/folders/f5?keep_servers=true'),
        'Папка «Работа». 5 серверов из неё станут одиночными');
    expect(loss('/subs/s40'), 'Подписка «X» и 40 её серверов');
  });
}
