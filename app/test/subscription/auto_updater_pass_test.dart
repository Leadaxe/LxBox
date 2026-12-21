// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lxbox/controllers/subscription_controller.dart';
import 'package:lxbox/models/server_list.dart';
import 'package:lxbox/services/settings_storage.dart';
import 'package:lxbox/services/subscription/auto_updater.dart';
import 'package:lxbox/services/subscription/sources.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../parser/engine_test_setup.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String tempRoot;
  _FakePathProvider(this.tempRoot);
  @override
  Future<String?> getApplicationSupportPath() async => '$tempRoot/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$tempRoot/docs';
}

/// §603 — проход AutoUpdater: один URL за проход запрашивается один раз
/// (§027F); повторный вызов во время идущего прохода сообщает, что пропущен.
void main() {
  setUpAll(loadEngineSections);

  late Directory tempDir;
  const url = 'https://same.example/sub';
  const body = 'vless://u1@h1.example:443?type=ws&security=tls#N1\n'
      'vless://u2@h2.example:443?type=ws&security=tls#N2\n';

  SubscriptionServers sub(String id, String u,
          {SubscriptionOnUpdateAction action =
              SubscriptionOnUpdateAction.none}) =>
      SubscriptionServers(
        id: id,
        name: id,
        enabled: true,
        tagPrefix: '',
        detourPolicy: DetourPolicy.defaults,
        url: u,
        onUpdateAction: action,
      );

  /// Подменный клиент: каждый запрос ждёт [release], пока держится — считает
  /// одновременные запросы всего и по хосту.
  ({
    MockClient client,
    Completer<void> release,
    Map<String, int> peakPerHost,
    int Function() peak,
    int Function() active,
    int Function() hits,
  }) gatedClient() {
    final release = Completer<void>();
    final activePerHost = <String, int>{};
    final peakPerHost = <String, int>{};
    var active = 0, peak = 0, hits = 0;
    final client = MockClient((req) async {
      hits++;
      active++;
      if (active > peak) peak = active;
      final h = req.url.host;
      activePerHost[h] = (activePerHost[h] ?? 0) + 1;
      if (activePerHost[h]! > (peakPerHost[h] ?? 0)) {
        peakPerHost[h] = activePerHost[h]!;
      }
      await release.future;
      active--;
      activePerHost[h] = activePerHost[h]! - 1;
      return http.Response(body, 200);
    });
    return (
      client: client,
      release: release,
      peakPerHost: peakPerHost,
      peak: () => peak,
      active: () => active,
      hits: () => hits,
    );
  }

  /// Ждёт событие: сколько идёт проход до запроса, зависит от машины. По
  /// сроку не бросает — падает содержательный expect после вызова.
  Future<void> until(bool Function() happened) async {
    final sw = Stopwatch()..start();
    while (!happened() && sw.elapsed < const Duration(seconds: 20)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  /// Выдержка перед «лишнего запроса нет»: у отсутствия события нет своего
  /// сигнала. Медленная машина такую проверку не роняет.
  Future<void> holdOff() =>
      Future<void>.delayed(const Duration(milliseconds: 200));

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('au_pass_');
    await Directory('${tempDir.path}/docs').create();
    await Directory('${tempDir.path}/support').create();
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SettingsStorage.resetCacheForTesting();
    fetchBackoffsForTesting = const [Duration.zero, Duration.zero];
  });

  tearDown(() async {
    fetchBackoffsForTesting = null;
    try {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  test('две подписки с одним URL → один запрос, узлы у обеих', () async {
    await SettingsStorage.saveServerLists([sub('a', url), sub('b', url)]);
    final c = SubscriptionController();
    var hits = 0;
    c.httpClientForTesting = MockClient((req) async {
      hits++;
      return http.Response(body, 200);
    });
    await c.init();
    await c.rehydrationDone;
    final updater = AutoUpdater(c);

    final ran = await updater.maybeUpdateAll(UpdateTrigger.manual, force: true);

    expect(ran, isTrue);
    expect(hits, 1, reason: 'второй записи того же URL хватает ответа первой');
    for (final e in c.entries) {
      final list = e.list as SubscriptionServers;
      expect(list.nodes, hasLength(2), reason: list.id);
      expect(list.lastUpdateStatus, UpdateStatus.ok, reason: list.id);
    }
  });

  test('первый фетч URL неудачен → вторая запись того же URL не идёт в сеть',
      () async {
    await SettingsStorage.saveServerLists([sub('a', url), sub('b', url)]);
    final c = SubscriptionController();
    var hits = 0;
    c.httpClientForTesting = MockClient((req) async {
      hits++;
      return http.Response('boom', 500);
    });
    await c.init();
    await c.rehydrationDone;

    await AutoUpdater(c).maybeUpdateAll(UpdateTrigger.manual, force: true);

    // 3 попытки ретрая одного фетча; второй фетч дал бы 6.
    expect(hits, 3);
  });

  test('вызов во время идущего прохода → false', () async {
    await SettingsStorage.saveServerLists([sub('a', url)]);
    final c = SubscriptionController();
    final started = Completer<void>();
    final release = Completer<void>();
    c.httpClientForTesting = MockClient((req) async {
      if (!started.isCompleted) started.complete();
      await release.future;
      return http.Response(body, 200);
    });
    await c.init();
    await c.rehydrationDone;
    final updater = AutoUpdater(c);

    final first = updater.maybeUpdateAll(UpdateTrigger.periodic, force: true);
    await started.future;
    final second =
        await updater.maybeUpdateAll(UpdateTrigger.manual, force: true);
    release.complete();

    expect(second, isFalse, reason: 'второй вызов ничего не обновил');
    expect(await first, isTrue);
  });

  test('ручной ⟳: не больше 10 загрузок всего и 4 с хоста, чужие хосты не ждут',
      () async {
    // 12 подписок одного хоста идут ПЕРВЫМИ: при двух вложенных семафорах
    // они заняли бы общие слоты, и шесть других хостов ждали бы.
    final subs = [
      for (var i = 0; i < 12; i++) sub('a$i', 'https://same.example:8443/s$i'),
      for (var i = 0; i < 6; i++) sub('o$i', 'https://h$i.example/sub'),
    ];
    await SettingsStorage.saveServerLists(subs);
    final c = SubscriptionController();
    final g = gatedClient();
    c.httpClientForTesting = g.client;
    await c.init();
    await c.rehydrationDone;

    final pass =
        AutoUpdater(c).maybeUpdateAll(UpdateTrigger.manual, force: true);
    await until(() => g.active() >= 10);
    await holdOff();
    expect(g.active(), 10, reason: 'общий лимит занят целиком');
    expect(g.peakPerHost['same.example'], 4);
    for (var i = 0; i < 6; i++) {
      expect(g.peakPerHost['h$i.example'], 1, reason: 'h$i не ждёт same');
    }
    g.release.complete();

    expect(await pass, isTrue);
    expect(g.peak(), 10);
    expect(g.peakPerHost['same.example'], 4);
    expect(g.hits(), 18, reason: 'каждый URL один раз, без ретраев');
    for (final e in c.entries) {
      final list = e.list as SubscriptionServers;
      expect(list.lastUpdateStatus, UpdateStatus.ok, reason: list.id);
      expect(list.nodes, hasLength(2), reason: list.id);
    }
  });

  test('ручной ⟳: реакция onUpdateAction один раз за проход', () async {
    await SettingsStorage.saveServerLists([
      for (var i = 0; i < 3; i++)
        sub('r$i', 'https://h$i.example/sub',
            action: SubscriptionOnUpdateAction.rebuild),
    ]);
    final c = SubscriptionController();
    c.httpClientForTesting =
        MockClient((req) async => http.Response(body, 200));
    await c.init();
    await c.rehydrationDone;
    final updater = AutoUpdater(c);
    c.bindAutoUpdater(updater);
    var reactions = 0;
    updater.bindOnUpdateReaction(({required reload}) async => reactions++);

    expect(await updater.maybeUpdateAll(UpdateTrigger.manual, force: true),
        isTrue);
    expect(reactions, 1);
  });

  test('ручной ⟳: halt посреди параллели — очередь не стартует, записей нет',
      () async {
    await SettingsStorage.saveServerLists([
      for (var i = 0; i < 6; i++)
        sub('s$i', 'https://same.example/s$i',
            action: SubscriptionOnUpdateAction.rebuild),
    ]);
    final c = SubscriptionController();
    final g = gatedClient();
    c.httpClientForTesting = g.client;
    await c.init();
    await c.rehydrationDone;
    final updater = AutoUpdater(c);
    var reactions = 0;
    updater.bindOnUpdateReaction(({required reload}) async => reactions++);

    final pass = updater.maybeUpdateAll(UpdateTrigger.manual, force: true);
    await until(() => g.active() >= 4);
    await holdOff();
    expect(g.active(), 4, reason: 'лимит хоста; двое ждут в очереди');
    updater.halt();
    g.release.complete();

    expect(await pass, isFalse);
    await holdOff();
    expect(g.hits(), 4, reason: 'загрузки из очереди после halt не стартуют');
    expect(reactions, 0);
    for (final e in c.entries) {
      final list = e.list as SubscriptionServers;
      expect(list.lastUpdateStatus, isNot(UpdateStatus.ok), reason: list.id);
      expect(list.nodes, isEmpty, reason: list.id);
    }
  });

  test('автотриггер — по одной: вторая загрузка ждёт первую и паузу', () async {
    await SettingsStorage.saveServerLists([
      sub('a', 'https://h1.example/sub'),
      sub('b', 'https://h2.example/sub'),
    ]);
    final c = SubscriptionController();
    final g = gatedClient();
    c.httpClientForTesting = g.client;
    await c.init();
    await c.rehydrationDone;
    final updater = AutoUpdater(c);

    final pass = updater.maybeUpdateAll(UpdateTrigger.periodic, force: true);
    await until(() => g.hits() >= 1);
    await holdOff();
    expect(g.peak(), 1);
    g.release.complete();
    UpdateStatus statusOf(String id) => c.entries
        .map((e) => e.list as SubscriptionServers)
        .firstWhere((l) => l.id == id)
        .lastUpdateStatus;
    await until(() => statusOf('a') == UpdateStatus.ok);
    expect(statusOf('a'), UpdateStatus.ok);
    await holdOff();
    // Первая применена, идёт пауза perSubscriptionDelay — второй запрос ещё
    // не ушёл. halt прерывает паузу, чтобы тест не ждал 10 с.
    expect(g.hits(), 1);
    updater.halt();
    expect(await pass, isFalse);
    expect(g.hits(), 1);
  });

  test('ключ хоста: без порта и пути, в нижнем регистре', () {
    expect(subscriptionHostKey('https://Sub.Example.com:8443/a/b?t=1'),
        'sub.example.com');
    expect(subscriptionHostKey('not a url'), 'not a url');
  });
}
