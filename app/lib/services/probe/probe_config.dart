import 'dart:convert';

import '../copy_names.dart';
import '../../config/consts.dart' show kDirectOutboundTag;
import '../../models/node_spec.dart';
import '../../models/node_warning.dart';
import '../../models/singbox_entry.dart';
import '../../models/tls_policy.dart';
import '../app_log.dart';
import '../builder/detour_yields.dart' show yieldToBuildDetour;
import '../builder/post_steps.dart' show applyMixedCaseSni, applyTlsFragment, healTlsFragmentPair;
import '../builder/handshake_detour.dart';
import '../builder/node_successor.dart' show promoteNodes;
import '../builder/line_tags_gate.dart' show removeUnreadableLines;
import '../builder/omit_defaults.dart' show omitDefaults;
import '../contract/body_sanitizer.dart' show coreKnownAtLeast;
import '../builder/registry_gate.dart';
import '../builder/sniff_guard.dart' show probeSniffGuard;
import '../own_only_fields.dart';
import '../settings_storage.dart' show SettingsStorage;
import 'probe_detour.dart';

/// §236/§296 — probe-конфиг для headless-сессии: ВСЕ переданные ноды (включая
/// null-слоты для выключенных/битых) как outbounds/endpoints, БЕЗ inbound'ов
/// (openTun не вызывается), минимальный DNS (local) для резолва доменных
/// адресов.
///
/// §296 — вход обобщён с `FolderServers` до `List<NodeSpec?>` (общий probe над
/// всей подсистемой ServerList: папки передают `members.map((m)=>m.node)` —
/// nullable, unfiltered; подписки/серверы — `list.nodes`). Индекс в списке =
/// адрес результата (`onResult`), одинаково для всех видов.
///
/// Собственные chained-цепочки ноды (⚙ из raw) сохраняются, как в боевом
/// билдере. §730 — detour-политика источника применяется только по
/// необязательному плану ([ProbeDetourPlan], `probe_detour.dart`): без плана
/// узел тестируется напрямую, конфиг прежний байт в байт.
class ProbeConfig {
  const ProbeConfig({
    required this.configJson,
    required this.tagByIndex,
    required this.brokenByIndex,
    this.ownerByTag = const {},
  });

  /// null = нет ни одной тестируемой ноды (все слоты битые/список пуст).
  final String? configJson;

  /// index → tag ноды в probe-конфиге (по нему зовём probeUrlTest).
  final Map<int, String> tagByIndex;

  /// index → причина, почему нода НЕ попала в конфиг:
  /// 'broken' (null-слот / raw не парсится) | 'group' (узел-группа §322/§336,
  /// не тестируется) | 'invalid: …' (emit бросил либо гард реестра снял
  /// запись узла или его детура, §546).
  final Map<int, String> brokenByIndex;

  /// §723 — тег любой записи конфига (main или детур узла) → index узла.
  /// По нему отказ ядра на старте пробы (`initialize outbound[i] type[tag]`)
  /// находит узел, который надо вынуть.
  final Map<String, int> ownerByTag;
}

/// §606 — переменные шаблона для [buildProbeConfig]/[buildProbeBatches]:
/// из них probe берёт anti-DPI-настройки туннеля. Сбой чтения хранилища
/// пробу не валит: без переменных она идёт без фрагментации и mixed-case SNI.
Future<Map<String, String>> loadProbeVars() async {
  try {
    return await SettingsStorage.getAllVars();
  } catch (e) {
    AppLog.I.warning('Probe: template vars unavailable ($e)');
    return const {};
  }
}

/// Вердикт узла WARP с помощником, которого в пробе не воспроизвести: напрямую
/// его не проверяем — ответ был бы о другой стране.
const kProbeNeedsVpn = 'needs-vpn';

/// Тег локального DNS-резолвера в probe-конфиге.
const kProbeDnsTag = 'local-dns';

/// §518 — сколько naive-узлов допустимо в ОДНОМ probe-конфиге.
///
/// У naive инициализация outbound'а создаёт полный сетевой стек Chromium:
/// `protocol/naive/outbound.go` зовёт `cronet.NewNaiveClient` на КАЖДУЮ запись
/// при разборе конфига, а `Start()` → `NaiveClient.Start()` поднимает движок
/// (`cronet-go/naive_client.go`, блок `engineCount`: `engineCount = 1`, и при
/// `insecure_concurrency > 1` — ещё и умножается на concurrency). Один
/// probe-конфиг со всеми узлами списка (см. [buildProbeBatches]) поднимал
/// столько Chromium-стеков, сколько в списке naive-узлов, ОДНОВРЕМЕННО и в том
/// же процессе, что UI. При `SetupOptions.oomMemoryLimit` (§173/§271; «auto» на
/// типичном устройстве — 200-512 МБ, Go soft-limit = 3/4 от него) десяток
/// движков — профиль OOM: снаружи «приложение падает на проверке всех
/// серверов» (4PDA, §518).
///
/// 1, а не 2-4: замера на устройстве нет (сервера для репро нет), а цена
/// консервативного значения — только время прогона (по одному probeStart на
/// naive-узел, остальные протоколы по-прежнему одним конфигом). Поднимать
/// имеет смысл только по замеру RSS одного движка на живом naive-узле.
const kProbeMaxNaivePerConfig = 1;

/// §518 — ключ протокола naive: по нему гейтится [kProbeMaxNaivePerConfig].
/// Сверяемся с типом ЭМИТИРОВАННОЙ записи (`outbound.type`), а не с Dart-типом
/// узла: детур-цепочка узла (`raw.detours`) тоже уходит в конфиг и тоже может
/// быть naive, а её Dart-тип виден только обходом `chained`.
const _naiveOutboundType = 'naive';

/// §523 — сколько WireGuard/AmneziaWG endpoint'ов допустимо в ОДНОМ
/// probe-конфиге.
///
/// Проба — это дайл, и ядро будит ВСЕ endpoint'ы конфига, а не только тот, по
/// которому идёт `probeUrlTest`: `wireguard-go/device` на каждом поднимает
/// стартовые батчи горутин (`RoutineReadFromTUN`, `RoutineReceiveIncoming` и
/// очереди in/out/handshake) и, главное, предвыделяет пулы буферов
/// (`(*Device).PopulatePools`, `PreallocatedBuffersPerPool` — 128×64 КБ на
/// каждое семейство, v4+v6).
///
/// Замер на эмуляторе (профиль старта 24.09.2026, AVD 4 GB, Android 14,
/// ядро 1.14.1-lx.8; `heap_after.pb` vs `heap_3ep.pb`) — цена ЛИНЕЙНА по
/// endpoint'ам: `PopulatePools` держит 192.02 МБ на 11 endpoint'ах
/// (**≈17.5 МБ на endpoint**) и 59.04 МБ на 3 (19.7 МБ на endpoint); вместе с
/// `buf.newDefaultAllocator` два пула = 93% всего heap, inuse total
/// 311 МБ на 11 endpoint'ах против 112 МБ на 3. До передачи единого байта.
///
/// 4: 4×17.5 ≈ 70 МБ пулов + остальной heap probe-сессии (`cache.db` открыт
/// ВСЕГДА, allocator, роутер) укладывается под лимит памяти процесса
/// (`SetupOptions.oomMemoryLimit`, `BoxApplication.resolveMemoryLimitBytes`:
/// «auto» = 200 МБ ниже 3.5 GiB RAM, 384 МБ ниже 7 GiB, иначе 512 МБ; Go
/// soft-limit = 3/4 от него), тогда как 11 endpoint'ов (192 МБ только пулов)
/// его пробивают — тот же класс OOM, что у naive (§518). Лимит задаётся один
/// раз на процесс и у probe-сессии своего быть не может (§518), поэтому
/// единственная ручка — число endpoint'ов в конфиге.
const kProbeMaxWireguardPerConfig = 4;

/// §523 — ключ протокола WG/AWG: по нему гейтится
/// [kProbeMaxWireguardPerConfig]. AmneziaWG — тот ЖЕ тип endpoint'а с
/// awg-полями в корне (`emitWireguard`, `Awg.writeInto`), отдельного типа нет,
/// поэтому гейт ловит и его. Как и у naive, считаем ЭМИТИРОВАННЫЕ записи
/// (`endpoints[]`, не `outbounds[]`): детур-цепочка узла уходит в тот же
/// конфиг и тоже может быть WG.
const _wireguardEndpointType = 'wireguard';

/// §518/§523 — probe-конфиг строится батчами: см. [kProbeMaxNaivePerConfig] и
/// [kProbeMaxWireguardPerConfig]. Совместимость: единственный батч, когда
/// дорогих узлов не больше лимитов — поведение до §518 дословно.
///
/// [coreVersion] — версия ядра для гейтов реестра (`min_core`), та же, что у
/// боевой сборки (`BuildSettings.coreVersion` ← `CoreVersionCache`).
///
/// [vars] — переменные шаблона (`SettingsStorage.getAllVars()`): §606 — из них
/// берутся глобальные anti-DPI-настройки туннеля (`tls_fragment*`,
/// `tls_mixed_case_sni`), чтобы проба шла тем же путём, что трафик.
///
/// [tlsByIndex] — §636: уровни TLS-политики узла (узел, источник) по индексу
/// в [nodes], те же, что сборка туннеля кладёт по тегу.
///
/// [detourPlan] — §730: detour источника по индексу в [nodes]. Для узла с
/// исходом «учтён» записи цели кладутся в конфиг рядом с узлом (своя копия
/// на каждый узел), хвост цепочки ссылается на цель. `null` — как до §730.
ProbeConfig buildProbeConfig(
  List<NodeSpec?> nodes, {
  String coreVersion = '',
  Map<String, String> vars = const {},
  Map<int, TlsLayers> tlsByIndex = const {},
  ProbeDetourPlan? detourPlan,
  bool mergeTwins = true,
}) =>
    buildProbeBatches(nodes,
            coreVersion: coreVersion,
            vars: vars,
            tlsByIndex: tlsByIndex,
            detourPlan: detourPlan,
            mergeTwins: mergeTwins)
        .firstOrNull ??
    ProbeConfig(
      configJson: null,
      tagByIndex: const {},
      brokenByIndex: _brokenOf(nodes, coreVersion, detourPlan),
    );

/// §518/§523 — раскладывает [nodes] на probe-конфиги так, чтобы в каждом было
/// не более [kProbeMaxNaivePerConfig] naive-записей И не более
/// [kProbeMaxWireguardPerConfig] WG/AWG-endpoint'ов. Узлы без того и другого
/// целиком лежат в ПЕРВОМ батче (как до §518 — один конфиг на весь список);
/// «дорогие» узлы набиваются в батч, пока выдерживают ОБА лимита, иначе
/// открывается следующий — смешанные батчи допустимы (4 WG и 1 naive в одном).
/// Порядок и полнота сохраняются: индексы узлов — исходные, объединение
/// `tagByIndex` всех батчей плюс `brokenByIndex` покрывает весь [nodes].
///
/// Узел неделим: если его собственная цепочка несёт больше записей, чем
/// лимит (naive через naive-детур, 5 WG через WG-детуры), он уезжает в
/// единственный батч целиком — гейт не может разорвать цепочку.
///
/// Пустой список — если тестировать нечего вовсе (все слоты битые/группы);
/// вердикты таких узлов тогда берутся из [buildProbeConfig].
List<ProbeConfig> buildProbeBatches(
  List<NodeSpec?> nodes, {
  String coreVersion = '',
  Map<String, String> vars = const {},
  Map<int, TlsLayers> tlsByIndex = const {},
  ProbeDetourPlan? detourPlan,
  bool mergeTwins = true,
}) {
  final built = <int, _Built>{};
  final broken = <int, String>{};
  for (var i = 0; i < nodes.length; i++) {
    final e = _buildOne(nodes[i], coreVersion, detourPlan?.at(i));
    if (e is String) {
      broken[i] = e;
    } else {
      built[i] = e as _Built;
    }
  }
  if (built.isEmpty) return const [];

  // Раскладка по батчам: «дорогие» узлы (naive §518 / WG-AWG §523) — порциями
  // по своим лимитам, всё остальное — в первый батч, как до §518. Батчи
  // смешанные: узел садится в текущий, пока ОБА лимита выдерживают, иначе
  // открывается следующий.
  final groups = <List<int>>[];
  final plain = <int>[];
  final costly = <int>[];
  for (final i in built.keys) {
    final b = built[i]!;
    ((b.naiveCount > 0 || b.wireguardCount > 0) ? costly : plain).add(i);
  }
  var naiveInCurrent = 0;
  var wireguardInCurrent = 0;
  for (final i in costly) {
    final b = built[i]!;
    final overflow = naiveInCurrent + b.naiveCount > kProbeMaxNaivePerConfig ||
        wireguardInCurrent + b.wireguardCount > kProbeMaxWireguardPerConfig;
    if (groups.isEmpty || overflow) {
      groups.add(<int>[]);
      naiveInCurrent = 0;
      wireguardInCurrent = 0;
    }
    groups.last.add(i);
    naiveInCurrent += b.naiveCount;
    wireguardInCurrent += b.wireguardCount;
  }
  if (plain.isNotEmpty) {
    // Не-naive/не-WG идут первым батчем; если дорогие батчи уже есть —
    // подсаживаем их к самому первому (у него лимиты уже учтены).
    if (groups.isEmpty) {
      groups.add(plain);
    } else {
      groups.first.insertAll(0, plain);
    }
  }
  // Внутри батча — исходный порядок узлов: `allocate` уникализирует
  // конфликтующие теги по порядку обхода ('Alpha', 'Alpha-2'), и без сортировки
  // подсадка не-naive в начало первого батча перевесила бы, какой из двух
  // одноимённых узлов получит суффикс.
  for (final g in groups) {
    g.sort();
  }
  // Первый батч несёт вердикты битых/групп — чтобы вызывающий отдал их один раз.
  return [
    for (var g = 0; g < groups.length; g++)
      _assemble(groups[g], built,
          brokenByIndex: g == 0 ? broken : const {},
          coreVersion: coreVersion,
          vars: vars,
          tlsByIndex: tlsByIndex,
          mergeTwins: mergeTwins),
  ];
}

Map<int, String> _brokenOf(
  List<NodeSpec?> nodes,
  String coreVersion,
  ProbeDetourPlan? detourPlan,
) {
  final broken = <int, String>{};
  for (var i = 0; i < nodes.length; i++) {
    final e = _buildOne(nodes[i], coreVersion, detourPlan?.at(i));
    if (e is String) broken[i] = e;
  }
  return broken;
}

/// Собранные записи одного узла (main + его детур-цепочка), ещё без тегов.
class _Built {
  _Built(
    this.entries,
    this.mainIndexInEntries,
    this.detourCount,
    this.naiveCount,
    this.wireguardCount, {
    this.targetCount = 0,
    this.targetTls = const TlsLayers(),
    this.handshake = false,
  });

  /// Цель — помощник WARP (`handshake_detour`), а не detour.
  final bool handshake;

  /// `[target…, detours…, main]`: §730 — первыми [targetCount] записей цели
  /// detour источника (её родная цепочка, затем её main), без плана их нет.
  final List<SingboxEntry> entries;
  final int mainIndexInEntries;
  final int detourCount;

  /// §730 — сколько записей занимает цель detour источника (0 — не учтён).
  final int targetCount;

  /// §730 — уровни TLS цели (её источника), §636.
  final TlsLayers targetTls;

  /// §518 — сколько naive-записей несёт узел (сам + детуры).
  final int naiveCount;

  /// §523 — сколько WG/AWG-endpoint'ов несёт узел (сам + детуры). Узел через
  /// WG-детур уезжает в тот же батч вместе со своим endpoint'ом, поэтому
  /// считается по всей цепочке, а не по типу самого узла.
  final int wireguardCount;
}

/// Собирает записи одного узла. Возвращает [_Built] или строку-вердикт.
///
/// [route] — §730: при «учтён» к записям узла спереди добавляются записи
/// цели; REPLACE снимает родную цепочку узла (как `skipDetour` боевой
/// сборки).
Object _buildOne(NodeSpec? node, String coreVersion, [ProbeDetourRoute? route]) {
  if (node == null) return 'broken';
  // §336 — группа (§322) не тестируется: её emitRaw — заготовка urltest с
  // пустым outbounds (члены дописывает только боевой билдер), ядро валит
  // на ней ВЕСЬ probe-конфиг «missing tags». Члены группы лежат в том же
  // контейнере и тестируются поштучно.
  if (node.isGroup) return 'group';
  // §435 — Tailscale: адреса нет, а probe-конфиг поднимал бы tsnet ради
  // пинга (вход в tailnet по auth_key, каталог состояния). Не тестируем;
  // на Home у узла «—» вместо задержки.
  if (node is TailscaleSpec) return 'no-address';
  if (route?.kind == ProbeDetourKind.needsVpn) return kProbeNeedsVpn;
  try {
    final target =
        route?.kind == ProbeDetourKind.applied ? route!.target : null;
    final raw = node.getEntries(null,
        skipDetour: target != null && route!.replace);
    // §730 — цель со своей родной цепочкой (если её источник не снимает
    // цепочки): свежие map на каждый вызов, копия на каждый узел.
    final targetRaw = target?.getEntries(null,
        skipDetour: route!.targetSkipChain);
    // Помощник WARP сам идёт через другой узел.
    final viaRaw = target == null ? null : route!.targetVia?.getEntries(null);
    if (viaRaw != null && viaRaw.main.tag == targetRaw!.main.tag) {
      return kProbeNeedsVpn; // тёзки: ссылку внутри цели не развести
    }
    final targetEntries = targetRaw == null
        ? const <SingboxEntry>[]
        : <SingboxEntry>[
            ...?viaRaw?.all,
            ...targetRaw.detours,
            targetRaw.main,
          ];
    if (viaRaw != null) targetRaw!.main.map['detour'] = viaRaw.main.tag;
    // Зеркалим ServerListBuild: детуры первыми (main ссылается на tag).
    final entries = <SingboxEntry>[
      ...targetEntries,
      ...raw.detours,
      raw.main,
    ];
    // Задача 824 — проба поднимает узел так же, как боевой конфиг.
    entries.forEach(stripOwnOnlyFields);
    // §546 — гард реестра, как у боевой сборки (`build_config.dart`): эмиттер
    // значений не судит, и без гарда probe был бы единственным путём в ядро
    // мимо реестра. Тело переписывается на месте. Снятая запись — узел не
    // тестируется целиком: у снятого детура main сослался бы на тег, которого
    // в конфиге нет, а ядро на этом отвергло бы весь батч.
    //
    // Вход `other`, а не `bodySourceOf(node)`: тело здесь всегда из `emit()`,
    // а боевая сборка метит `singbox` только дословное тело UserServer/члена
    // папки; узел JSON-подписки там идёт как `other`, `bodySourceOf` же
    // назвал бы его `singbox`.
    //
    // Реестр не загружен — гард снимает только запись без `type`, остальное
    // идёт как есть (деградированный путь, спека 546 → «Риски»).
    final helper = targetRaw != null && route!.handshake;
    if (helper) {
      // Старой форме узла и ядру без версии ключ неизвестен: конфиг пробы
      // ядро отвергло бы целиком.
      if (handshakeRefusal(raw.main.map,
                  hasDetour: false, coreVersion: coreVersion) !=
              null ||
          !coreKnownAtLeast(coreVersion, kHandshakeDetourMinCore)) {
        return kProbeNeedsVpn;
      }
      raw.main.map[kHandshakeDetourKey] = targetRaw.main.tag;
    }
    final gate = applyRegistryGate(entries, coreVersion: coreVersion);
    if (helper && handshakeDetourOf(raw.main.map) == null) {
      return kProbeNeedsVpn; // реестр ключа не знает и снял его
    }
    if (gate.dropped.isNotEmpty) return 'invalid: ${_dropReason(gate)}';
    var naive = 0;
    var wireguard = 0;
    for (final e in entries) {
      // §518 — снимаем insecure_concurrency ТОЛЬКО в пробе: в замере задержки
      // пул изолированных сессий не нужен, а Chromium-движки он множит
      // линейно (`engineCount = concurrency`). Тело боевого конфига не
      // затрагивается: `emit` отдаёт свежую map на каждый вызов (§307).
      if (e.map['type'] == _naiveOutboundType) {
        naive++;
        e.map.remove('insecure_concurrency');
      }
      // §523 — WG/AWG: endpoint, а не outbound (`emitWireguard` → [Endpoint]).
      // Сверяемся с `type` записи, но и с её видом — чтобы гейт не считал
      // outbound, у которого `type` совпал бы случайно (напр. из patchedJson).
      if (e is Endpoint && e.map['type'] == _wireguardEndpointType) {
        wireguard++;
      }
    }
    return _Built(
      entries,
      entries.length - 1,
      raw.detours.length,
      naive,
      wireguard,
      targetCount: targetEntries.length,
      targetTls: route?.targetTls ?? const TlsLayers(),
      handshake: helper,
    );
  } catch (e) {
    return 'invalid: $e';
  }
}

/// Причина снятия для `brokenByIndex`: тег записи и коды реестра по ней;
/// у записи без `type` кодов по тегу нет — берём строку отчёта.
String _dropReason(RegistryGateReport gate) {
  final d = gate.dropped.first;
  final codes = <String>{
    for (final w in (gate.warningsByEmittedTag[d.tag] ?? const <NodeWarning>[])
        .whereType<RegistryWarning>())
      w.code,
  };
  if (codes.isNotEmpty) return '${d.tag}: ${codes.join(', ')}';
  return gate.warnings.firstOrNull ?? '${d.tag}: dropped by registry';
}

ProbeConfig _assemble(
  List<int> indexes,
  Map<int, _Built> built, {
  required Map<int, String> brokenByIndex,
  String coreVersion = '',
  Map<String, String> vars = const {},
  Map<int, TlsLayers> tlsByIndex = const {},
  bool mergeTwins = true,
}) {
  final tlsByTag = <String, TlsLayers>{};
  final outbounds = <Map<String, dynamic>>[
    {'type': 'direct', 'tag': kDirectOutboundTag},
  ];
  final endpoints = <Map<String, dynamic>>[];
  final tagByIndex = <int, String>{};
  final ownerByTag = <String, int>{};
  final usedTags = <String>{kDirectOutboundTag, kProbeDnsTag};

  String allocate(String base) {
    final b = base.isEmpty ? 'node' : base;
    if (usedTags.add(b)) return b;
    final candidate = nextCopyLabel(b, usedTags.contains);
    usedTags.add(candidate);
    return candidate;
  }

  for (final i in indexes) {
    final b = built[i]!;
    final t = b.targetCount;
    // §730 — цель detour источника: теги уникализируются, ссылки её родной
    // цепочки переводятся на новые теги (копия цели на каждый узел даёт
    // суффиксы `-2`, и сырой `detour` звена указал бы на чужую копию).
    if (t > 0) {
      final renamed = <String, String>{};
      for (var k = 0; k < t; k++) {
        final old = b.entries[k].tag;
        final fresh = allocate(old);
        renamed.putIfAbsent(old, () => fresh);
        b.entries[k].map['tag'] = fresh;
      }
      for (var k = 0; k < t; k++) {
        final map = b.entries[k].map;
        final d = map['detour'];
        final to = d is String ? renamed[d] : null;
        if (to != null) {
          map['detour'] = to;
          yieldToBuildDetour(map);
        }
      }
    }
    // Детуры первыми (main ссылается на tag) — порядок [_Built.entries].
    for (var k = t; k < t + b.detourCount; k++) {
      b.entries[k].map['tag'] = allocate(b.entries[k].tag);
    }
    final main = b.entries[b.mainIndexInEntries];
    final mainTag = allocate(main.tag);
    main.map['tag'] = mainTag;
    if (b.detourCount > 0) {
      main.map['detour'] = b.entries[t].tag;
      // Контракт 1.1.84 (§81) — detour назначен в обход buildConfig: поля,
      // уступающие ему (`tls.fragment`, `listen_port`), снимаются тем же
      // вопросом к реестру. Кода нет — у probe-сессии нет уведомлений узла.
      yieldToBuildDetour(main.map);
    }
    if (t > 0 && b.handshake) {
      main.map[kHandshakeDetourKey] = b.entries[t - 1].tag;
    } else if (t > 0) {
      // §730 / §073 — APPEND: цель хвостом родной цепочки; REPLACE (или
      // цепочки нет): узел сразу на цель. Уступки — как у родной цепочки.
      final tail = b.detourCount > 0
          ? b.entries[t + b.detourCount - 1]
          : main;
      tail.map['detour'] = b.entries[t - 1].tag;
      yieldToBuildDetour(tail.map);
    }
    for (final e in b.entries) {
      switch (e) {
        case Outbound():
          outbounds.add(e.map);
        case Endpoint():
          endpoints.add(e.map);
      }
    }
    tagByIndex[i] = mainTag;
    for (final e in b.entries) {
      ownerByTag[e.tag] = i;
    }
    // §636 — уровни TLS узла: его main и родная цепочка.
    final layers = tlsByIndex[i];
    if (layers != null && !layers.isEmpty) {
      for (final e in b.entries.skip(t)) {
        tlsByTag[e.tag] = layers;
      }
    }
    // §730 — у цели уровни её источника, как в туннеле.
    if (t > 0 && !b.targetTls.isEmpty) {
      for (final e in b.entries.take(t)) {
        tlsByTag[e.tag] = b.targetTls;
      }
    }
  }

  if (tagByIndex.isEmpty) {
    return ProbeConfig(
      configJson: null,
      tagByIndex: tagByIndex,
      brokenByIndex: brokenByIndex,
    );
  }

  // §729 — тот же `lx.sniff_guard`, что у туннеля (без `persist`): без блока
  // ядро с lx.34 не прячет рукопожатие узла за сниффящим релеем, и проба
  // показала бы такой узел мёртвым.
  final sniffGuard = probeSniffGuard(vars, coreVersion: coreVersion);
  final config = <String, dynamic>{
    if (sniffGuard != null) 'lx': {'sniff_guard': sniffGuard},
    'log': {'level': 'error'},
    'dns': {
      'servers': [
        {'type': 'local', 'tag': kProbeDnsTag},
      ],
    },
    'outbounds': outbounds,
    if (endpoints.isNotEmpty) 'endpoints': endpoints,
    'route': {
      // Адреса серверов бывают доменами — ядру нужен резолвер по умолчанию.
      'default_domain_resolver': kProbeDnsTag,
    },
  };
  // §606 (решение владельца) — те же post-steps, что у туннеля
  // (`build_config.dart`, после уступок detour): иначе «пинг есть, VPN нет»
  // (§363). Уступка §574 сохраняется — detour у main назначен и уступки сняты
  // выше, а оба шага сами пропускают outbound с `detour`.
  applyTlsFragment(config, vars, byTag: tlsByTag);
  healTlsFragmentPair(config, coreVersion: coreVersion);
  applyMixedCaseSni(config, vars, byTag: tlsByTag);
  // Контракт 1.1.254 — форма узла под ядро, как у туннеля. Туннель узла ядро
  // с rc.16 поднимает и ждёт само, до замера и в пределах его срока.
  promoteNodes(config, coreVersion: coreVersion);
  omitDefaults(config, coreVersion: coreVersion);
  removeUnreadableLines(config, coreVersion: coreVersion);
  if (mergeTwins) _mergeKeyTwins(config, tagByIndex);
  return ProbeConfig(
    configJson: jsonEncode(config),
    tagByIndex: tagByIndex,
    brokenByIndex: brokenByIndex,
    ownerByTag: ownerByTag,
  );
}

/// Протоколы, где сервер держит один сеанс на ключ: две копии узла в одной
/// пробе выбивают друг друга, и живой узел получает таймаут.
const _oneSessionTypes = {_wireguardEndpointType, 'masque', 'masque-client'};

/// Одинаковые записи таких узлов сливаются в одну: цель detour кладётся в
/// пробу копией на каждый узел и ещё раз — сама, если её тоже проверяют.
/// Ссылки и [tagByIndex] переводятся на оставшуюся. Выключается `mergeTwins`,
/// когда ссылки между узлами расставит вызывающий.
void _mergeKeyTwins(Map<String, dynamic> config, Map<int, String> tagByIndex) {
  const links = ['detour', kHandshakeDetourKey];
  final lists = [
    for (final k in ['outbounds', 'endpoints'])
      if (config[k] case final List<Map<String, dynamic>> l) l,
  ];
  // Слились цели — могли стать одинаковыми и те, кто через них идёт.
  while (true) {
    final first = <String, String>{};
    final merged = <String, String>{};
    for (final l in lists) {
      l.removeWhere((e) {
        if (!_oneSessionTypes.contains(e['type'])) return false;
        final tag = e['tag'] as String;
        final kept =
            first.putIfAbsent(jsonEncode({...e}..remove('tag')), () => tag);
        if (kept == tag) return false;
        merged[tag] = kept;
        return true;
      });
    }
    if (merged.isEmpty) return;
    for (final l in lists) {
      for (final e in l) {
        for (final k in links) {
          if (merged[e[k]] case final to?) e[k] = to;
        }
      }
    }
    tagByIndex.updateAll((_, tag) => merged[tag] ?? tag);
  }
}

/// §284 — минимальный headless-конфиг для WARP-скана: БЕЗ нод (сырая проба идёт
/// по IP напрямую, теги не нужны), только `direct` + local DNS, чтобы ядро
/// поднялось. `openTun` не вызывается (нет inbound'ов, §119-инвариант).
String buildScanProbeConfigJson() => jsonEncode(<String, dynamic>{
      'log': {'level': 'error'},
      'dns': {
        'servers': [
          {'type': 'local', 'tag': kProbeDnsTag},
        ],
      },
      'outbounds': [
        {'type': 'direct', 'tag': kDirectOutboundTag},
      ],
      'route': {'default_domain_resolver': kProbeDnsTag},
    });

