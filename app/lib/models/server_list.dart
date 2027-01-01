import 'package:collection/collection.dart';

import '../services/parser/body_decoder.dart';
import '../services/parser/parse_all.dart';
import '../services/parser/source_classify.dart';
import 'core_reject_verdict.dart';
import 'import_rule.dart';
import 'node_link.dart';
import 'node_spec.dart';
import 'node_warning.dart';
import 'source_dialect.dart';
import 'source_replace.dart';
import 'subscription_meta.dart';
import 'tls_policy.dart';

/// Контейнер узлов (§1 спеки 026). Sealed: `SubscriptionServers` (fetch по
/// URL) vs `UserServer` (paste/file/qr/manual) vs `FolderServers` (§234 —
/// папка ручных серверов, состав редактирует юзер). Хранится записями
/// `sources[]` контракта 1.0 — кодек `codec/source_record.dart` (§439).
sealed class ServerList {
  final String id; // uuid, стабилен на всём жизненном цикле
  final String name;
  final bool enabled;
  final String tagPrefix;
  final DetourPolicy detourPolicy;

  /// §636 — переопределение TLS-ручек. У подписки и папки — уровень
  /// источника, у одиночного сервера — узловой (сервер = свой источник).
  final TlsPolicy tls;
  final List<NodeSpec> nodes; // mutable: перезаписывается на refresh/reparse

  ServerList({
    required this.id,
    required this.name,
    required this.enabled,
    required this.tagPrefix,
    required this.detourPolicy,
    this.tls = TlsPolicy.none,
    List<NodeSpec>? nodes,
  }) : nodes = nodes ?? <NodeSpec>[];

  String get type;

  /// Фича 565 фаза B — свёртка источника в группу (§74). Бывает у папки и
  /// подписки; у одиночного сервера её нет.
  SourceReplace? get replace => null;
}

/// Фича 565 фаза B (§74 п.5) — корневые имена свёрток источников [lists]:
/// `tag` и у `both` двойник `<tag>-auto`, в порядке источников. Имена заняты
/// для Направлений и объявлены целями правил, `route.final` и опций
/// Направлений независимо от того, включён ли источник: выпавшую на сборке
/// группу снимают механизмы сборки, а не список целей.
List<String> sourceReplaceNames(Iterable<ServerList> lists) => [
      for (final l in lists)
        if (l.replace case final r?) ...r.names,
    ];

/// Статус последней попытки auto-update подписки.
enum UpdateStatus { never, ok, failed, inProgress }

/// §323 — что делать после **успешного авто**-обновления подписки. Ручной ⟳
/// сюда не относится: там юзер сам видит плашку и жмёт Apply.
///
/// Причина существования поля: до §323 автообновление шло тем же путём, что
/// ручная правка (`_persist` → `configDirty` → пересборка → `saveParsedConfig`
/// при живом туннеле → плашка «restart to apply»). Подписка почти всегда
/// меняет конфиг, интервал бывает 1 час — плашка вылезала раз в час у юзера,
/// который ничего не трогал.
enum SubscriptionOnUpdateAction {
  /// Пересобрать конфиг и записать. Туннель продолжает крутить старый —
  /// плашка «restart to apply» остаётся, применяет юзер. Default: ровно
  /// прежнее наблюдаемое поведение, поэтому миграция не нужна.
  rebuild,

  /// Пересобрать, записать и (если туннель up) `reloadVPN()` — ядро
  /// перечитывает конфиг in-place. Плашки нет. Цена: туннель дропается ~3с,
  /// in-flight TCP умирают (см. §030).
  reload,

  /// Ничего: ноды обновлены в списке, `configDirty` стоит. Конфиг пересоберётся
  /// на следующем обычном триггере (возврат на home, Start, ручной Apply).
  none;

  static SubscriptionOnUpdateAction fromJson(dynamic raw) =>
      SubscriptionOnUpdateAction.values.firstWhere(
        (a) => a.name == raw,
        orElse: () => SubscriptionOnUpdateAction.rebuild,
      );
}

/// §289 — per-subscription override идентичности HTTP-фетча (§118). Полный
/// слепок всех переменных: когда у подписки `identity != null` (режим Custom),
/// фетч использует ТОЛЬКО эти значения и полностью игнорирует глобальный
/// `SubscriptionIdentity`. `null` (режим Default) → глобальные значения, как §118.
///
/// Не каскад/не пофайловый fallback: либо весь глобальный набор, либо весь
/// локальный слепок. Инициализируется копией глобальных при включении Custom;
/// отбрасывается (→ null) при возврате в Default.
class SubscriptionIdentityOverride {
  /// User-Agent. Пусто → дефолт из глобала (брендированный `LxBox-android`,
  /// см. `resolveSubscriptionUserAgent`).
  final String userAgent;

  /// Слать ли `x-hwid` + device-meta заголовки при фетче.
  final bool sendHwid;

  /// `x-hwid` (UUIDv4). Заголовок не кладём если пусто (или `sendHwid == false`).
  final String hwid;

  /// device-meta заголовки. Пусто → соответствующий заголовок не кладём.
  final String deviceOs;
  final String verOs;
  final String deviceModel;

  const SubscriptionIdentityOverride({
    this.userAgent = '',
    this.sendHwid = false,
    this.hwid = '',
    this.deviceOs = '',
    this.verOs = '',
    this.deviceModel = '',
  });

  Map<String, dynamic> toJson() => {
        if (userAgent.isNotEmpty) 'user_agent': userAgent,
        'send_hwid': sendHwid,
        if (hwid.isNotEmpty) 'hwid': hwid,
        if (deviceOs.isNotEmpty) 'device_os': deviceOs,
        if (verOs.isNotEmpty) 'ver_os': verOs,
        if (deviceModel.isNotEmpty) 'device_model': deviceModel,
      };

  SubscriptionIdentityOverride copyWith({
    String? userAgent,
    bool? sendHwid,
    String? hwid,
    String? deviceOs,
    String? verOs,
    String? deviceModel,
  }) =>
      SubscriptionIdentityOverride(
        userAgent: userAgent ?? this.userAgent,
        sendHwid: sendHwid ?? this.sendHwid,
        hwid: hwid ?? this.hwid,
        deviceOs: deviceOs ?? this.deviceOs,
        verOs: verOs ?? this.verOs,
        deviceModel: deviceModel ?? this.deviceModel,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SubscriptionIdentityOverride &&
          userAgent == other.userAgent &&
          sendHwid == other.sendHwid &&
          hwid == other.hwid &&
          deviceOs == other.deviceOs &&
          verOs == other.verOs &&
          deviceModel == other.deviceModel);

  @override
  int get hashCode =>
      Object.hash(userAgent, sendHwid, hwid, deviceOs, verOs, deviceModel);
}

const _eq = DeepCollectionEquality();

/// §439 п. 10 — отметка выключенного узла в записи хранится unix seconds:
/// равенство моделей сравнивает её с той же точностью (TTL-очистка от 24 ч
/// разницы в долях секунды не видит).
Map<String, int> _disabledSeconds(Map<String, DateTime> marks) => {
      for (final e in marks.entries)
        e.key: e.value.millisecondsSinceEpoch ~/ 1000,
    };

final class SubscriptionServers extends ServerList {
  final String url;
  final SubscriptionMeta? meta;
  final DateTime? lastUpdated;         // успешное обновление
  final DateTime? lastUpdateAttempt;   // любая попытка (fail или success)
  final UpdateStatus lastUpdateStatus;
  final int updateIntervalHours;
  final int lastNodeCount;

  /// Бюджет узлов — число узлов выдачи после разбора и import-правил, ДО
  /// обрезки по доле подписки ([lastNodeCount] — после). `0` — обрезки не
  /// было или запись старше поля: тогда полный размер = [lastNodeCount]
  /// ([nodeCountBeforeCut]). Рантайм машины, в бэкап не едет.
  final int totalNodeCount;

  /// Подряд фейлов с последнего успеха. Персистится, чтобы после рестарта
  /// показать юзеру "(3 fails)". Сбрасывается в 0 на успех. **Не используется
  /// для фризинга** — для этого есть in-memory `_failCounts` в `AutoUpdater`
  /// с maxFailsPerSession=5, которое сбрасывается на рестарт (спек §026).
  final int consecutiveFails;

  /// §283/§400 — per-node disable: идентичность ноды (тег, уникализированный
  /// внутри источника — см. services/node_hash.dart)
  /// → когда источник ноды последний раз видели в теле подписки (lastSeen —
  /// для TTL-очистки спящих отметок на успешном сетевом refresh). Оверлей
  /// поверх `nodes`: сами ноды остаются видны в UI (с toggle), но builder их
  /// не эмитит. Персистится (в отличие от nodes) и потому обязан жить в
  /// кодеке записи и в copyWith — поле без чтения молча терялось бы.
  final Map<String, DateTime> disabledHashes;

  /// Имена узлов, входящих в чужую сеть (Tailscale, OpenConnect), о которых
  /// решение уже есть (`services/subscription/network_nodes.dart`): ключ и
  /// время — как у [disabledHashes], очистка по тем же правилам. Новый такой
  /// узел сюда попадает вместе с отметкой выключения; включённый человеком
  /// остаётся здесь, и обновление его не выключает. `null` — запись прежней
  /// версии: имеющиеся узлы войдут сюда при первом разборе. В бэкап не едет
  /// (TASKS_LXBOX §292 п. 7).
  final Map<String, DateTime>? networkNodes;

  /// Фича 478 / PARSING_PRINCIPLES §9.4 — оверлей ХРАНИМЫХ предупреждений узлов тем же
  /// ключом, что и [disabledHashes]: тег-идентичность → записи
  /// `{code, params}`. Сегодня здесь живёт ровно `core_rejected` — вердикт
  /// ядра, который пересчётом по телу не воспроизводится; прочие
  /// предупреждения по-прежнему вычисляются при разборе и не хранятся.
  /// Персистится рядом с `disabled` → обязан жить в кодеке записи и в
  /// copyWith; ключ в slice-таблице остаётся (§221), в файл вердикт
  /// страховки не едет (§489).
  final Map<String, List<StoredWarning>> nodeWarnings;

  /// §289 — per-subscription override идентичности фетча. `null` = режим Default
  /// (глобальный `SubscriptionIdentity`); объект = режим Custom (полный слепок).
  /// Персистится → обязан жить в кодеке записи и copyWith (как §283
  /// `disabledHashes`).
  final SubscriptionIdentityOverride? identity;

  /// §302 — per-subscription правила обработки тела на импорте (REPLACE +
  /// DISABLE, см. import_rule.dart). Пустой список = поведение как сейчас.
  /// Часть записи подписки → едет в backup вместе с ней (инвариант §221);
  /// обязан жить в кодеке записи и copyWith (как §283 `disabledHashes`).
  final List<ImportRule> importRules;

  /// §302 — общий тумблер набора правил. `false` → все правила подписки
  /// игнорируются на импорте (не удаляя их). Плюс per-rule `ImportRule.enabled`.
  final bool importRulesEnabled;

  /// §323 — реакция на успешное **авто**-обновление (см.
  /// [SubscriptionOnUpdateAction]). Персистится → обязан жить в кодеке записи
  /// и copyWith (как §283 `disabledHashes`).
  final SubscriptionOnUpdateAction onUpdateAction;

  /// §561 — `dropped[]` ПОСЛЕДНЕГО разбора тела (D-088): записи, не ставшие
  /// узлами, с причиной. Показывается в сводке источника; на узлы подписки
  /// эти причины не вешаются. Живёт рядом с [nodes] и так же производно:
  /// кэш выдачи, в кодек записи и в бэкап не едет, в равенство не входит.
  /// После перезапуска восстанавливается разбором кэшированного тела
  /// (регидрация), на каждом новом разборе заменяется целиком.
  final List<NodeWarning> dropped;

  /// Фича 565 фаза B — свёртка подписки в группу; `null` — не свёрнута.
  @override
  final SourceReplace? replace;

  /// §565 / задача 570 — выбор члена у групп ручного рода (`selector`) этой
  /// подписки: сырой тег группы → сырой тег выбранного члена (адрес тот же,
  /// что у `default` группы папки, `auto_group_record.dart`). Группа подписки
  /// производна от тела, и её `default` провайдерский; выбор человека живёт
  /// здесь, рядом с записью источника, и переживает обновление тела и
  /// перезапуск. Сборка берёт его вместо провайдерского `default`
  /// ([withGroupDefaultsApplied]). Ключ записи `group_defaults`; в бэкап не
  /// едет (у `sourceSubscription` схемы поля для него нет — рантайм машины,
  /// как выбор селектора в ядре).
  final Map<String, String> groupDefaults;

  SubscriptionServers({
    required super.id,
    required super.name,
    required super.enabled,
    required super.tagPrefix,
    required super.detourPolicy,
    super.tls,
    required this.url,
    this.meta,
    this.lastUpdated,
    this.lastUpdateAttempt,
    this.lastUpdateStatus = UpdateStatus.never,
    this.updateIntervalHours = 24,
    this.lastNodeCount = 0,
    this.totalNodeCount = 0,
    this.consecutiveFails = 0,
    this.disabledHashes = const {},
    this.networkNodes = const {},
    this.nodeWarnings = const {},
    this.identity,
    this.importRules = const [],
    this.importRulesEnabled = true,
    this.onUpdateAction = SubscriptionOnUpdateAction.rebuild,
    this.dropped = const [],
    this.replace,
    this.groupDefaults = const {},
    super.nodes,
  }) {
    for (final node in nodes) {
      for (NodeSpec? hop = node; hop != null; hop = hop.chained) {
        hop.fromSubscription = true;
      }
    }
  }

  /// §565 / задача 570 — копия со [groupDefaults], наложенными на группы
  /// ручного рода: `manualDefault` группы — выбор человека. Без выбора —
  /// `this`. Оригиналы узлов не меняются (разбор их перезапишет).
  SubscriptionServers withGroupDefaultsApplied() {
    if (groupDefaults.isEmpty) return this;
    var changed = false;
    final next = <NodeSpec>[];
    for (final n in nodes) {
      final want = n is AutoSelectSpec && n.isManual ? groupDefaults[n.tag] : null;
      if (n is AutoSelectSpec && want != null && want != n.manualDefault) {
        next.add(n.copyWith(manualDefault: want));
        changed = true;
      } else {
        next.add(n);
      }
    }
    return changed ? copyWith(nodes: next) : this;
  }

  /// §302 — правила, реально применяемые на импорте: набор включён + правило
  /// включено + паттерн валиден. Пусто → тело подписки не трогается.
  List<ImportRule> get activeImportRules =>
      importRulesEnabled ? importRules.where((r) => r.isUsable).toList() : const [];

  /// Бюджет узлов — размер выдачи до обрезки (см. [totalNodeCount]).
  int get nodeCountBeforeCut =>
      totalNodeCount > lastNodeCount ? totalNodeCount : lastNodeCount;

  @override
  String get type => 'subscription';

  SubscriptionServers copyWith({
    String? name,
    bool? enabled,
    String? tagPrefix,
    DetourPolicy? detourPolicy,
    TlsPolicy? tls,
    String? url,
    SubscriptionMeta? meta,
    DateTime? lastUpdated,
    DateTime? lastUpdateAttempt,
    UpdateStatus? lastUpdateStatus,
    int? updateIntervalHours,
    int? lastNodeCount,
    int? totalNodeCount,
    int? consecutiveFails,
    Map<String, DateTime>? disabledHashes,
    Map<String, DateTime>? networkNodes,
    Map<String, List<StoredWarning>>? nodeWarnings,
    SubscriptionIdentityOverride? identity,
    bool clearIdentity = false,
    List<ImportRule>? importRules,
    bool? importRulesEnabled,
    SubscriptionOnUpdateAction? onUpdateAction,
    List<NodeSpec>? nodes,
    List<NodeWarning>? dropped,
    SourceReplace? replace,
    bool clearReplace = false,
    Map<String, String>? groupDefaults,
  }) =>
      SubscriptionServers(
        id: id,
        name: name ?? this.name,
        enabled: enabled ?? this.enabled,
        tagPrefix: tagPrefix ?? this.tagPrefix,
        detourPolicy: detourPolicy ?? this.detourPolicy,
        tls: tls ?? this.tls,
        url: url ?? this.url,
        meta: meta ?? this.meta,
        lastUpdated: lastUpdated ?? this.lastUpdated,
        lastUpdateAttempt: lastUpdateAttempt ?? this.lastUpdateAttempt,
        lastUpdateStatus: lastUpdateStatus ?? this.lastUpdateStatus,
        updateIntervalHours: updateIntervalHours ?? this.updateIntervalHours,
        lastNodeCount: lastNodeCount ?? this.lastNodeCount,
        totalNodeCount: totalNodeCount ?? this.totalNodeCount,
        consecutiveFails: consecutiveFails ?? this.consecutiveFails,
        disabledHashes: disabledHashes ?? this.disabledHashes,
        networkNodes: networkNodes ?? this.networkNodes,
        nodeWarnings: nodeWarnings ?? this.nodeWarnings,
        // §289 — clearIdentity: true снимает Custom (→ Default); иначе обычный
        // ?? (передача identity меняет слепок, null-аргумент сохраняет старый).
        identity: clearIdentity ? null : (identity ?? this.identity),
        importRules: importRules ?? this.importRules,
        importRulesEnabled: importRulesEnabled ?? this.importRulesEnabled,
        onUpdateAction: onUpdateAction ?? this.onUpdateAction,
        dropped: dropped ?? this.dropped,
        replace: clearReplace ? null : (replace ?? this.replace),
        groupDefaults: groupDefaults ?? this.groupDefaults,
        nodes: nodes ?? this.nodes,
      );

  /// Равенство записи (§439): `nodes` — кэш выдачи (`sub_cache/`), в
  /// значение подписки не входит.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SubscriptionServers &&
          id == other.id &&
          name == other.name &&
          enabled == other.enabled &&
          tagPrefix == other.tagPrefix &&
          detourPolicy == other.detourPolicy &&
          tls == other.tls &&
          url == other.url &&
          meta == other.meta &&
          lastUpdated == other.lastUpdated &&
          lastUpdateAttempt == other.lastUpdateAttempt &&
          lastUpdateStatus == other.lastUpdateStatus &&
          updateIntervalHours == other.updateIntervalHours &&
          lastNodeCount == other.lastNodeCount &&
          totalNodeCount == other.totalNodeCount &&
          consecutiveFails == other.consecutiveFails &&
          _eq.equals(_disabledSeconds(disabledHashes),
              _disabledSeconds(other.disabledHashes)) &&
          (networkNodes == null) == (other.networkNodes == null) &&
          _eq.equals(_disabledSeconds(networkNodes ?? const {}),
              _disabledSeconds(other.networkNodes ?? const {})) &&
          _eq.equals(nodeWarnings, other.nodeWarnings) &&
          identity == other.identity &&
          _eq.equals(importRules, other.importRules) &&
          importRulesEnabled == other.importRulesEnabled &&
          onUpdateAction == other.onUpdateAction &&
          replace == other.replace &&
          _eq.equals(groupDefaults, other.groupDefaults));

  @override
  int get hashCode => Object.hashAll([
        id,
        name,
        enabled,
        tagPrefix,
        detourPolicy,
        tls,
        url,
        meta,
        lastUpdated,
        lastUpdateAttempt,
        lastUpdateStatus,
        updateIntervalHours,
        lastNodeCount,
        totalNodeCount,
        consecutiveFails,
        _eq.hash(_disabledSeconds(disabledHashes)),
        networkNodes == null
            ? null
            : _eq.hash(_disabledSeconds(networkNodes!)),
        _eq.hash(nodeWarnings),
        identity,
        _eq.hash(importRules),
        importRulesEnabled,
        onUpdateAction,
        replace,
        _eq.hash(groupDefaults),
      ]);
}

/// §219 — origin: write-only диагностические метаданные (пишутся в JSON /
/// видны в `/state/subs`, но нигде не влияют на поведение и не показываются
/// в UI). В текущем коде присваиваются только `paste` и `manual`; `file`
/// (file:-подписки идут как SubscriptionServers с `url:'file:<uuid>'`, §129) и
/// `qr` (сканер — незавершённый задел) не присваиваются. Значения оставлены:
/// удаление ломает десериализацию старых записей (есть orElse→manual, но
/// история origin потерялась бы) и задел QR-фичи.
enum UserSource { paste, file, qr, manual }

final class UserServer extends ServerList {
  /// §219 — write-only диагностика. Записью 1.0 не хранится (§439: имя
  /// `origin` занято контрактом): после чтения записи — умолчание `manual`.
  final UserSource origin;

  final String rawBody; // оригинал paste'а для reparse в случае багов

  /// §722 — диалект [rawBody], поле записи `origin.kind`. Ставится на входе
  /// текста (`source_classify.dart`); не задан в конструкторе — это вход, и
  /// вид определяет движок ([sourceDialectOf]). Копии ([copyWith]) и чтение
  /// записи несут хранимое значение.
  final SourceDialect dialect;

  /// Фича 478 / PARSING_PRINCIPLES §9.4 — хранимые предупреждения ручного сервера:
  /// сегодня ровно `core_rejected`. Персистится рядом с `enabled` (ключ
  /// `warnings` записи источника). В бэкап вердикт страховки не едет (§489).
  final List<StoredWarning> warnings;

  /// §578/§656 — поле записи `skip_tailscale_presets` (бывший
  /// `skip_presets`, контракт 1.1.126): узел не обслуживается пресетом
  /// `tailscale`, чей `#filter` читает поле. Хранится только `true`.
  final bool skipTailscalePresets;

  /// §656 (контракт 1.1.126) — поля записи `allow_local` / `allow_lan` /
  /// `allow_gateway`: что разрешено пиру клиентского туннеля (пресет
  /// `tunnel-ingress`). Хранится только `true`.
  final bool allowLocal;
  final bool allowLan;
  final bool allowGateway;

  /// Поле записи `own_routes`: в узел идут только его собственные сети
  /// (пресет `tunnel-routes`, `preferred_by`). Хранится только `true`.
  final bool ownRoutes;

  /// Поле записи [kDirectViaDetourKey] (узел Tailscale): прямые соединения
  /// между устройствами — тоже через detour узла. Хранится только `true`.
  final bool directViaDetour;

  /// §707 итер. 9 (контракт 1.1.159) — поля записи
  /// `disable_taildrop_commands` (НЕ принимать буфер и ссылки от своих
  /// устройств) и `disable_taildrop_autosave` (НЕ класть принятое в Downloads
  /// без вопроса). По умолчанию оба выключены = функции включены (при Allow
  /// Taildrop). В конфиг не идут; хранится только `true`.
  final bool disableTaildropCommands;
  final bool disableTaildropAutosave;

  /// §707 (контракт 1.1.160) — поле записи `state_dir_id`: имя каталога
  /// состояния узла tailscale у лаунчера. У нас НЕ применяется (каталог
  /// состояния держит индекс §445 по `id` записи), только переносится без
  /// потерь. Пусто — поля нет.
  final String stateDirId;

  /// Помощник WARP MASQUE (`handshake_detour` записи): узел, через который
  /// открывается туннель; трафик потом идёт напрямую. [NodeLink.none] — нет.
  /// Действует на узлы MASQUE сервера. Цель недоступна — узел в конфиг не
  /// идёт: ссылку не гасят ни удаление цели, ни Направление.
  final NodeLink handshakeDetour;

  /// Официальный формат WARP (`warp_profile` записи): выбор человека, `null` —
  /// не выбирал. Действует на узлы WARP по WireGuard.
  final bool? warpProfile;

  /// Имя из записи (`tag`), как `FolderMember.nameHint`: у разобранного узла
  /// имя своё, а это нужно записи, из которой узла не вышло, — иначе первое же
  /// сохранение стёрло бы её имя.
  final String nameHint;

  UserServer({
    required super.id,
    required super.name,
    required super.enabled,
    required super.tagPrefix,
    required super.detourPolicy,
    super.tls,
    this.origin = UserSource.manual,
    this.rawBody = '',
    this.warnings = const [],
    this.skipTailscalePresets = false,
    this.allowLocal = false,
    this.allowLan = false,
    this.allowGateway = false,
    this.ownRoutes = false,
    this.directViaDetour = false,
    this.disableTaildropCommands = false,
    this.disableTaildropAutosave = false,
    this.stateDirId = '',
    this.handshakeDetour = NodeLink.none,
    this.warpProfile,
    this.nameHint = '',
    SourceDialect? dialect,
    super.nodes,
  }) : dialect = dialect ?? sourceDialectOf(rawBody);

  @override
  String get type => 'user';

  UserServer copyWith({
    String? name,
    bool? enabled,
    String? tagPrefix,
    DetourPolicy? detourPolicy,
    TlsPolicy? tls,
    UserSource? origin,
    String? rawBody,
    SourceDialect? dialect,
    List<StoredWarning>? warnings,
    List<NodeSpec>? nodes,
    bool? skipTailscalePresets,
    bool? allowLocal,
    bool? allowLan,
    bool? allowGateway,
    bool? ownRoutes,
    bool? directViaDetour,
    bool? disableTaildropCommands,
    bool? disableTaildropAutosave,
    String? stateDirId,
    NodeLink? handshakeDetour,
    bool? Function()? warpProfile,
    String? nameHint,
  }) =>
      UserServer(
        id: id,
        name: name ?? this.name,
        enabled: enabled ?? this.enabled,
        tagPrefix: tagPrefix ?? this.tagPrefix,
        detourPolicy: detourPolicy ?? this.detourPolicy,
        tls: tls ?? this.tls,
        origin: origin ?? this.origin,
        rawBody: rawBody ?? this.rawBody,
        dialect: dialect ?? this.dialect,
        warnings: warnings ?? this.warnings,
        skipTailscalePresets: skipTailscalePresets ?? this.skipTailscalePresets,
        allowLocal: allowLocal ?? this.allowLocal,
        allowLan: allowLan ?? this.allowLan,
        allowGateway: allowGateway ?? this.allowGateway,
        ownRoutes: ownRoutes ?? this.ownRoutes,
        directViaDetour: directViaDetour ?? this.directViaDetour,
        disableTaildropCommands:
            disableTaildropCommands ?? this.disableTaildropCommands,
        disableTaildropAutosave:
            disableTaildropAutosave ?? this.disableTaildropAutosave,
        stateDirId: stateDirId ?? this.stateDirId,
        handshakeDetour: handshakeDetour ?? this.handshakeDetour,
        warpProfile: warpProfile == null ? this.warpProfile : warpProfile(),
        nameHint: nameHint ?? this.nameHint,
        nodes: nodes ?? this.nodes,
      );

  /// Равенство записи (§439): `nodes` выводятся из [rawBody]; `name` (с §243
  /// пуст) и [origin] записью 1.0 не хранятся и в значение сервера не входят.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UserServer &&
          id == other.id &&
          enabled == other.enabled &&
          tagPrefix == other.tagPrefix &&
          detourPolicy == other.detourPolicy &&
          tls == other.tls &&
          rawBody == other.rawBody &&
          dialect == other.dialect &&
          _eq.equals(warnings, other.warnings) &&
          skipTailscalePresets == other.skipTailscalePresets &&
          allowLocal == other.allowLocal &&
          allowLan == other.allowLan &&
          allowGateway == other.allowGateway &&
          ownRoutes == other.ownRoutes &&
          directViaDetour == other.directViaDetour &&
          disableTaildropCommands == other.disableTaildropCommands &&
          disableTaildropAutosave == other.disableTaildropAutosave &&
          stateDirId == other.stateDirId &&
          handshakeDetour == other.handshakeDetour &&
          warpProfile == other.warpProfile);

  @override
  int get hashCode => Object.hash(id, enabled, tagPrefix, detourPolicy, tls,
      rawBody, dialect, _eq.hash(warnings), skipTailscalePresets, allowLocal,
      allowLan, allowGateway, ownRoutes, directViaDetour, disableTaildropCommands,
      disableTaildropAutosave, stateDirId, handshakeDetour, warpProfile);
}

/// §722 D — узел записи и его роль: `relay` — звено цепочки (на него
/// ссылаются как на detour внутри этой записи), иначе владелец.
typedef RecordNode = ({NodeSpec node, bool relay});

/// §722 D — все узлы записи своего сервера/члена папки в порядке сборки
/// (`NodeEntries.main + detours`): каждый корень [roots], за ним его звенья
/// `chained` вглубь. Один и тот же объект узла второй раз не попадает.
List<RecordNode> recordNodesOf(Iterable<NodeSpec> roots) {
  final out = <RecordNode>[];
  final seen = <NodeSpec>{};
  bool add(NodeSpec n) {
    for (final s in seen) {
      if (identical(s, n)) return false;
    }
    seen.add(n);
    return true;
  }

  for (final root in roots) {
    if (!add(root)) continue;
    out.add((node: root, relay: false));
    var link = root.chained;
    while (link != null && add(link)) {
      out.add((node: link, relay: true));
      link = link.chained;
    }
  }
  return out;
}

/// §234 — член папки: самодостаточный парсируемый фрагмент (URI-строка,
/// WG-INI, JSON-outbound) + per-member toggle. Инвариант member ↔ нода 1:1
/// обеспечивается на импорте (контроллер сплитит вход по нодам); если raw
/// всё же парсится в несколько нод, берём первую.
final class FolderMember {
  final String raw;
  final bool enabled;

  /// §722 — диалект [raw], поле записи `origin.kind` (как у
  /// `UserServer.dialect`): не задан в конструкторе — вход, вид от движка.
  final SourceDialect dialect;

  /// Фича 478 / PARSING_PRINCIPLES §9.4 — хранимые предупреждения члена: сегодня ровно
  /// `core_rejected`. Персистится рядом с [enabled] (ключ `warnings`
  /// записи члена). В бэкап вердикт страховки не едет (§489).
  final List<StoredWarning> warnings;

  /// §456 — имя члена, хранимое полем записи (`tag`): оно главнее имени из
  /// [raw] у любого вида. Пусто — имя даёт текст.
  final String nameHint;

  /// §237 — личный detour члена: ссылка на узел (D-112; [NodeLink.none] —
  /// нет). Аналог `DetourPolicy.overrideDetour` одиночного сервера; политика
  /// папки применяется к нему как подписка к родной цепочке (см.
  /// server_list_build). Сосед по папке — пара с `id` этой папки.
  final NodeLink detour;

  /// §578/§656 — поля записи, как у `UserServer`:
  /// `skip_tailscale_presets`, `allow_local`, `allow_lan`, `allow_gateway`,
  /// `own_routes`.
  final bool skipTailscalePresets;
  final bool allowLocal;
  final bool allowLan;
  final bool allowGateway;

  /// Поле записи `own_routes`: в узел идут только его собственные сети
  /// (пресет `tunnel-routes`, `preferred_by`). Хранится только `true`.
  final bool ownRoutes;

  /// Поле записи [kDirectViaDetourKey] (узел Tailscale): прямые соединения
  /// между устройствами — тоже через detour узла. Хранится только `true`.
  final bool directViaDetour;

  /// §707 итер. 9 — `disable_taildrop_commands` /
  /// `disable_taildrop_autosave`, как у
  /// `UserServer`.
  final bool disableTaildropCommands;
  final bool disableTaildropAutosave;

  /// §707 (контракт 1.1.160) — `state_dir_id`, как у `UserServer`: только
  /// перенос, не применяется (§445).
  final String stateDirId;

  /// Помощник WARP MASQUE, как у `UserServer.handshakeDetour`.
  final NodeLink handshakeDetour;

  /// Как у `UserServer.warpProfile`.
  final bool? warpProfile;

  /// §636 — узловое переопределение TLS-ручек члена.
  final TlsPolicy tls;

  /// Распарсенная нода фрагмента; null = битый raw (member виден в UI как
  /// нечитаемый, юзер может отредактировать/удалить).
  final NodeSpec? node;

  FolderMember({
    required this.raw,
    this.enabled = true,
    this.warnings = const [],
    this.detour = NodeLink.none,
    this.nameHint = '',
    this.skipTailscalePresets = false,
    this.allowLocal = false,
    this.allowLan = false,
    this.allowGateway = false,
    this.ownRoutes = false,
    this.directViaDetour = false,
    this.disableTaildropCommands = false,
    this.disableTaildropAutosave = false,
    this.stateDirId = '',
    this.handshakeDetour = NodeLink.none,
    this.warpProfile,
    this.tls = TlsPolicy.none,
    SourceDialect? dialect,
    NodeSpec? node,
  })  : dialect = dialect ??
            (raw.trim().isEmpty ? SourceDialect.uri : sourceDialectOf(raw)),
        node = node ?? _parseFirst(raw, nameHint);

  /// §439 — член-группа (запись `kind: auto`, `codec/auto_group_record.dart`):
  /// текста нет, узел — сама группа. detour и секций у группы не бывает.
  ///
  /// Контракт 1.1.66 — у группы тела нет, и её `warnings` (например
  /// `group_member_missing`) пересчитать нечем: они едут как есть.
  FolderMember.auto(AutoSelectSpec group,
      {bool enabled = true, List<StoredWarning> warnings = const []})
      : this(raw: '', enabled: enabled, node: group, warnings: warnings);

  static NodeSpec? _parseFirst(String raw, String nameHint) {
    if (raw.trim().isEmpty) return null;
    try {
      final nodes = parseAll(decode(raw), own: true);
      if (nodes.isEmpty) return null;
      return nodes.first..applyRecordName(nameHint);
    } catch (_) {
      return null;
    }
  }

  FolderMember copyWith({
    String? raw,
    SourceDialect? dialect,
    bool? enabled,
    List<StoredWarning>? warnings,
    NodeLink? detour,
    String? nameHint,
    bool? skipTailscalePresets,
    bool? allowLocal,
    bool? allowLan,
    bool? allowGateway,
    bool? ownRoutes,
    bool? directViaDetour,
    bool? disableTaildropCommands,
    bool? disableTaildropAutosave,
    String? stateDirId,
    NodeLink? handshakeDetour,
    bool? Function()? warpProfile,
    TlsPolicy? tls,
  }) =>
      FolderMember(
        raw: raw ?? this.raw,
        dialect: dialect ?? this.dialect,
        enabled: enabled ?? this.enabled,
        warnings: warnings ?? this.warnings,
        detour: detour ?? this.detour,
        nameHint: nameHint ?? this.nameHint,
        skipTailscalePresets: skipTailscalePresets ?? this.skipTailscalePresets,
        allowLocal: allowLocal ?? this.allowLocal,
        allowLan: allowLan ?? this.allowLan,
        allowGateway: allowGateway ?? this.allowGateway,
        ownRoutes: ownRoutes ?? this.ownRoutes,
        directViaDetour: directViaDetour ?? this.directViaDetour,
        disableTaildropCommands:
            disableTaildropCommands ?? this.disableTaildropCommands,
        disableTaildropAutosave:
            disableTaildropAutosave ?? this.disableTaildropAutosave,
        stateDirId: stateDirId ?? this.stateDirId,
        handshakeDetour: handshakeDetour ?? this.handshakeDetour,
        warpProfile: warpProfile == null ? this.warpProfile : warpProfile(),
        tls: tls ?? this.tls,
        // Смена raw или имени → re-parse в конструкторе; иначе нода та же.
        node: raw == null && nameHint == null ? node : null,
      );

  /// Равенство записи (§439): [node] выводится из [raw]; у члена-группы
  /// текста нет, и значением служит сама группа.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FolderMember &&
          raw == other.raw &&
          dialect == other.dialect &&
          enabled == other.enabled &&
          _eq.equals(warnings, other.warnings) &&
          detour == other.detour &&
          _name == other._name &&
          skipTailscalePresets == other.skipTailscalePresets &&
          allowLocal == other.allowLocal &&
          allowLan == other.allowLan &&
          allowGateway == other.allowGateway &&
          ownRoutes == other.ownRoutes &&
          directViaDetour == other.directViaDetour &&
          disableTaildropCommands == other.disableTaildropCommands &&
          disableTaildropAutosave == other.disableTaildropAutosave &&
          stateDirId == other.stateDirId &&
          handshakeDetour == other.handshakeDetour &&
          warpProfile == other.warpProfile &&
          tls == other.tls &&
          _sameGroup(node, other.node));

  /// §456 — имя для равенства: имя разобранного узла, без узла — [nameHint].
  /// Заданное в конструкторе и взятое из текста имя неразличимы. Группу
  /// сравнивает [_sameGroup].
  String get _name =>
      node is AutoSelectSpec ? '' : (node?.tag ?? nameHint);

  static bool _sameGroup(NodeSpec? a, NodeSpec? b) => a is AutoSelectSpec
      ? b is AutoSelectSpec && a.sameGroupAs(b)
      : b is! AutoSelectSpec;

  @override
  int get hashCode => Object.hash(
      raw,
      dialect,
      enabled,
      _eq.hash(warnings),
      detour,
      _name,
      skipTailscalePresets,
      allowLocal,
      allowLan,
      allowGateway,
      ownRoutes,
      directViaDetour,
      disableTaildropCommands,
      disableTaildropAutosave,
      stateDirId,
      handshakeDetour,
      warpProfile,
      tls);
}

/// §234 — папка ручных серверов: контейнер членов с общим toggle,
/// tag_prefix и detour-политикой на всех. Подписка в папку не кладётся
/// (у подписки составом владеет источник). `nodes` (база) = ноды только
/// включённых членов — builder работает без folder-ветвлений.
final class FolderServers extends ServerList {
  final List<FolderMember> members;

  /// Поле LxBox записи (`created_at`, §439): его отдаёт Debug API `/folders`.
  final DateTime createdAt;

  /// §284 — опции теста этой папки (override глобальных ping_options). null =
  /// брать глобальное значение. Хранятся в самом объекте папки (едут в backup).
  /// Папка «WARP GENERATOR» ставит IP-URL сюда, чтобы Test шёл без DNS.
  final String? pingUrl;
  final int? pingTimeoutMs;

  /// Фича 565 фаза B — свёртка папки в группу; `null` — не свёрнута.
  @override
  final SourceReplace? replace;

  FolderServers({
    required super.id,
    required super.name,
    required super.enabled,
    required super.tagPrefix,
    required super.detourPolicy,
    super.tls,
    List<FolderMember>? members,
    DateTime? createdAt,
    this.pingUrl,
    this.pingTimeoutMs,
    this.replace,
  })  : members = members ?? <FolderMember>[],
        createdAt = createdAt ?? DateTime.now(),
        super(nodes: [
          for (final m in members ?? const <FolderMember>[])
            if (m.enabled && m.node != null) m.node!,
        ]);

  @override
  String get type => 'folder';

  /// Сколько членов выключено (для строки «N servers · M off»).
  /// §455 — raw-тексты членов, выровненные с [nodes] (тот же фильтр
  /// enabled+parsed, тот же порядок).
  List<String> get memberRaws => [
        for (final m in members)
          if (m.enabled && m.node != null) m.raw,
      ];

  /// §722 — диалекты членов, выровненные с [nodes]: сборка решает по ним,
  /// идёт ли член в конфиг дословно (`origin.kind: singbox`).
  List<SourceDialect> get memberDialects => [
        for (final m in members)
          if (m.enabled && m.node != null) m.dialect,
      ];

  int get disabledCount => members.where((m) => !m.enabled).length;

  /// §237 — личные detour'ы, выровненные с [nodes] (тот же фильтр
  /// enabled+parsed, тот же порядок). Builder применяет их пер-нодно.
  /// §636 — узловые TLS-политики членов, выровненные с [nodes].
  List<TlsPolicy> get nodeTls => [
        for (final m in members)
          if (m.enabled && m.node != null) m.tls,
      ];

  /// Помощники WARP MASQUE членов, выровненные с [nodes].
  List<NodeLink> get nodeHandshakeDetours => [
        for (final m in members)
          if (m.enabled && m.node != null) m.handshakeDetour,
      ];

  /// Выбор официального формата WARP членами, выровнен с [nodes].
  List<bool?> get nodeWarpProfiles => [
        for (final m in members)
          if (m.enabled && m.node != null) m.warpProfile,
      ];

  List<NodeLink> get nodeDetours => [
        for (final m in members)
          if (m.enabled && m.node != null) m.detour,
      ];

  FolderServers copyWith({
    String? name,
    bool? enabled,
    String? tagPrefix,
    DetourPolicy? detourPolicy,
    TlsPolicy? tls,
    List<FolderMember>? members,
    String? pingUrl,
    int? pingTimeoutMs,
    bool clearPing = false,
    SourceReplace? replace,
    bool clearReplace = false,
  }) =>
      FolderServers(
        id: id,
        name: name ?? this.name,
        enabled: enabled ?? this.enabled,
        tagPrefix: tagPrefix ?? this.tagPrefix,
        detourPolicy: detourPolicy ?? this.detourPolicy,
        tls: tls ?? this.tls,
        createdAt: createdAt,
        members: members ?? this.members,
        pingUrl: clearPing ? null : (pingUrl ?? this.pingUrl),
        pingTimeoutMs: clearPing ? null : (pingTimeoutMs ?? this.pingTimeoutMs),
        replace: clearReplace ? null : (replace ?? this.replace),
      );

  /// Равенство записи (§439): `nodes` выводятся из [members].
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FolderServers &&
          id == other.id &&
          name == other.name &&
          enabled == other.enabled &&
          tagPrefix == other.tagPrefix &&
          detourPolicy == other.detourPolicy &&
          tls == other.tls &&
          _eq.equals(members, other.members) &&
          createdAt == other.createdAt &&
          pingUrl == other.pingUrl &&
          pingTimeoutMs == other.pingTimeoutMs &&
          replace == other.replace);

  @override
  int get hashCode => Object.hash(id, name, enabled, tagPrefix, detourPolicy,
      tls, _eq.hash(members), createdAt, pingUrl, pingTimeoutMs, replace);
}

/// §248 — сброс detour-ссылок на Направление [tag] (или его auto-двойник
/// `<tag>-auto`) у одного списка: `detourPolicy.overrideDetour` + личные
/// `FolderMember.detour`. Ссылка на Направление — корневая `{tag}` (D-112);
/// пара адресует узел контейнера и Направлением не бывает, поэтому омонимов
/// здесь нет. Возвращает копию с изменениями (null = нечего лечить) + счётчик.
///
/// `handshakeDetour` не гасится: без ссылки узел WARP вышел бы со своей
/// страной. Она остаётся висячей, и сборка узел в конфиг не берёт.
///
/// Общее ядро: storage-heal (`_healDetourDirectionRefs`) и in-memory ресинк
/// `SubscriptionController.syncDetourDirectionRefsCleared` обязаны сбрасывать
/// одинаково, иначе следующий `_persist()` воскресит вылеченную ссылку.
({ServerList? healed, int count}) clearDetourDirectionRefs(
    ServerList l, String tag) {
  final autoTag = '$tag-auto';
  bool matches(NodeLink v) => v.isRoot && (v.tag == tag || v.tag == autoTag);

  var count = 0;
  ServerList next = l;
  if (matches(l.detourPolicy.overrideDetour)) {
    final p = l.detourPolicy.copyWith(overrideDetour: NodeLink.none);
    next = switch (l) {
      SubscriptionServers s => s.copyWith(detourPolicy: p),
      UserServer u => u.copyWith(detourPolicy: p),
      FolderServers f => f.copyWith(detourPolicy: p),
    };
    count++;
  }
  if (next is FolderServers) {
    var membersChanged = false;
    final ms = next.members.map((m) {
      if (matches(m.detour)) {
        membersChanged = true;
        count++;
        return m.copyWith(detour: NodeLink.none);
      }
      return m;
    }).toList();
    if (membersChanged) next = next.copyWith(members: ms);
  }
  return (healed: count > 0 ? next : null, count: count);
}

/// §609 — переписать корневые detour-ссылки списка [l] по [retarget]
/// (старый тег → новый): `detourPolicy.overrideDetour` + личные
/// `FolderMember.detour` и `handshakeDetour` сервера и члена. Пара (узел
/// контейнера) не трогается. Общее ядро storage-переименования цепочки и in-memory ресинка контроллера.
({ServerList? healed, int count}) retargetDetourRefs(
    ServerList l, Map<String, String> retarget) {
  NodeLink? to(NodeLink v) {
    if (!v.isRoot) return null;
    final t = retarget[v.tag];
    return t == null ? null : NodeLink(tag: t);
  }

  var count = 0;
  ServerList next = l;
  final override = to(l.detourPolicy.overrideDetour);
  if (override != null) {
    final p = l.detourPolicy.copyWith(overrideDetour: override);
    next = switch (l) {
      SubscriptionServers s => s.copyWith(detourPolicy: p),
      UserServer u => u.copyWith(detourPolicy: p),
      FolderServers f => f.copyWith(detourPolicy: p),
    };
    count++;
  }
  if (next is UserServer) {
    final h = to(next.handshakeDetour);
    if (h != null) {
      next = next.copyWith(handshakeDetour: h);
      count++;
    }
  }
  if (next is FolderServers) {
    var membersChanged = false;
    final ms = next.members.map((m) {
      final d = to(m.detour);
      final h = to(m.handshakeDetour);
      if (d == null && h == null) return m;
      membersChanged = true;
      if (d != null) count++;
      if (h != null) count++;
      return m.copyWith(detour: d, handshakeDetour: h);
    }).toList();
    if (membersChanged) next = next.copyWith(members: ms);
  }
  return (healed: count > 0 ? next : null, count: count);
}

/// Как [DetourPolicy.overrideDetour] источника сочетается с detour, который у
/// узла уже есть (§073/§245). Порядок пути — от телефона.
enum DetourChainMode {
  /// Имеющаяся цепочка отброшена: телефон → override → узел.
  replace,

  /// Умолчание: телефон → override → имеющаяся цепочка → узел.
  append,

  /// Узел с родной цепочкой override не получает; без неё — как [append].
  onlyMissing,
}

/// Политика применения detour-серверов (§1.3 спеки 026, перенесено из 018).
/// Хранится на `ServerList`, применяется inline в `buildConfig`.
class DetourPolicy {
  final bool registerDetourServers;
  final bool registerDetourInAuto;
  final bool useDetourServers;
  /// Ссылка на узел, через который идёт источник (D-112); [NodeLink.none] —
  /// override не задан.
  final NodeLink overrideDetour;
  /// §073/§245 — поведение [overrideDetour] у узлов, у которых detour уже есть.
  final DetourChainMode chainMode;

  const DetourPolicy({
    this.registerDetourServers = false,
    this.registerDetourInAuto = false,
    this.useDetourServers = true,
    this.overrideDetour = NodeLink.none,
    this.chainMode = DetourChainMode.append,
  });

  static const defaults = DetourPolicy();

  bool get replaceDetourChain => chainMode == DetourChainMode.replace;

  bool get detourOnlyMissing => chainMode == DetourChainMode.onlyMissing;

  /// Политика для узла [node]: в режиме [DetourChainMode.onlyMissing] узел с
  /// родной цепочкой ссылку источника не получает. Все, кто решает «идёт ли
  /// узел через override», спрашивают здесь; у папки — после
  /// `FolderDetourPlan.policyFor`.
  DetourPolicy forNode(NodeSpec node) =>
      detourOnlyMissing && overrideDetour.isNotEmpty && node.chained != null
          ? copyWith(overrideDetour: NodeLink.none)
          : this;

  /// Режим из пары флагов записи. Старые файлы второго флага не знают.
  static DetourChainMode chainModeOf(
          {required bool replace, required bool onlyMissing}) =>
      replace
          ? DetourChainMode.replace
          : onlyMissing
              ? DetourChainMode.onlyMissing
              : DetourChainMode.append;

  /// Флаги политики именами записи. Ссылку [overrideDetour] кодек записи
  /// (`codec/source_record.dart`) переносит полем `detour`.
  ///
  /// `detour_only_missing` пишется, только когда включён: запись прочих
  /// режимов прежняя, а версия без этого поля читает новый режим как append
  /// (`replace_detour_chain: false`).
  Map<String, dynamic> toJson() => {
        'register_detour_servers': registerDetourServers,
        'register_detour_in_auto': registerDetourInAuto,
        'use_detour_servers': useDetourServers,
        'replace_detour_chain': replaceDetourChain,
        if (detourOnlyMissing) 'detour_only_missing': true,
      };

  DetourPolicy copyWith({
    bool? registerDetourServers,
    bool? registerDetourInAuto,
    bool? useDetourServers,
    NodeLink? overrideDetour,
    DetourChainMode? chainMode,
  }) =>
      DetourPolicy(
        registerDetourServers:
            registerDetourServers ?? this.registerDetourServers,
        registerDetourInAuto:
            registerDetourInAuto ?? this.registerDetourInAuto,
        useDetourServers: useDetourServers ?? this.useDetourServers,
        overrideDetour: overrideDetour ?? this.overrideDetour,
        chainMode: chainMode ?? this.chainMode,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DetourPolicy &&
          registerDetourServers == other.registerDetourServers &&
          registerDetourInAuto == other.registerDetourInAuto &&
          useDetourServers == other.useDetourServers &&
          overrideDetour == other.overrideDetour &&
          chainMode == other.chainMode);

  @override
  int get hashCode => Object.hash(registerDetourServers, registerDetourInAuto,
      useDetourServers, overrideDetour, chainMode);
}

/// Ключ поля записи узла Tailscale: прямые соединения через detour. Имя ждёт
/// контракта, поэтому живёт только здесь; им же поле зовётся в Debug API.
const String kDirectViaDetourKey = 'direct_via_detour';

/// §578/§656 — поле записи узла (свой сервер и член папки, TEMPLATE_LANG
/// §6.6): bool, хранится только `true`. У узла подписки записи нет.
enum NodeRecordFlag {
  skipTailscalePresets,
  allowLocal,
  allowLan,
  allowGateway,
  ownRoutes,

  /// Узел Tailscale: прямые соединения через его detour.
  directViaDetour,

  /// §707 итер. 9 — Taildrop, знак «выключено» (`true` = функция снята):
  /// в конфиг не идут (правка не поднимает `configDirty`), итоговые теги
  /// выключенных уходят в зеркало `boxvpn_boot`.
  disableTaildropCommands,
  disableTaildropAutosave;

  /// Поле влияет на собранный конфиг (через пресеты).
  bool get inConfig =>
      this != disableTaildropCommands && this != disableTaildropAutosave;

  bool ofServer(UserServer u) => switch (this) {
        skipTailscalePresets => u.skipTailscalePresets,
        allowLocal => u.allowLocal,
        allowLan => u.allowLan,
        allowGateway => u.allowGateway,
        ownRoutes => u.ownRoutes,
        directViaDetour => u.directViaDetour,
        disableTaildropCommands => u.disableTaildropCommands,
        disableTaildropAutosave => u.disableTaildropAutosave,
      };

  bool ofMember(FolderMember m) => switch (this) {
        skipTailscalePresets => m.skipTailscalePresets,
        allowLocal => m.allowLocal,
        allowLan => m.allowLan,
        allowGateway => m.allowGateway,
        ownRoutes => m.ownRoutes,
        directViaDetour => m.directViaDetour,
        disableTaildropCommands => m.disableTaildropCommands,
        disableTaildropAutosave => m.disableTaildropAutosave,
      };

  UserServer onServer(UserServer u, bool v) => switch (this) {
        skipTailscalePresets => u.copyWith(skipTailscalePresets: v),
        allowLocal => u.copyWith(allowLocal: v),
        allowLan => u.copyWith(allowLan: v),
        allowGateway => u.copyWith(allowGateway: v),
        ownRoutes => u.copyWith(ownRoutes: v),
        directViaDetour => u.copyWith(directViaDetour: v),
        disableTaildropCommands => u.copyWith(disableTaildropCommands: v),
        disableTaildropAutosave => u.copyWith(disableTaildropAutosave: v),
      };

  FolderMember onMember(FolderMember m, bool v) => switch (this) {
        skipTailscalePresets => m.copyWith(skipTailscalePresets: v),
        allowLocal => m.copyWith(allowLocal: v),
        allowLan => m.copyWith(allowLan: v),
        allowGateway => m.copyWith(allowGateway: v),
        ownRoutes => m.copyWith(ownRoutes: v),
        directViaDetour => m.copyWith(directViaDetour: v),
        disableTaildropCommands => m.copyWith(disableTaildropCommands: v),
        disableTaildropAutosave => m.copyWith(disableTaildropAutosave: v),
      };
}
