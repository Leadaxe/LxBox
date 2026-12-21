import 'dart:convert';
import 'dart:io' show InternetAddress;

import 'package:collection/collection.dart' show DeepCollectionEquality;
import 'package:flutter/widgets.dart';

import '../../config/consts.dart' show kDirectOutboundTag;
import '../../models/dns_ref.dart';
import '../../models/parser_config.dart' show WizardVar;
import '../../services/dns/tailscale_endpoint_options.dart' show TailscaleEndpointOption;
import '../../services/record_vars.dart';
import '../../widgets/outbound_picker.dart';
import '../../widgets/var_values_model.dart';
import '../../services/dns/dns_server_resolver.dart'
    show defaultDnsServerTag;
import '../../models/custom_rule.dart' show RuleDns;
import '../../services/builder/post_steps.dart'
    show resolveTemplateDnsServerBody;
import '../../services/dns/dns_server_holds.dart' show dnsListableTags;
import '../../services/l10n/locale_controller.dart';
import '../../services/builder/preset_expand.dart' show normalizeDnsDetour;
import '../dns_settings_screen/dns_server_copy.dart';
import '../../services/dns/resolved_server.dart';

/// §117 задача 4b — режимы формы создания/редактирования inline-сервера.
/// Значение = sing-box `type`. Прочие типы (`local`, `tcp`, `fakeip`,
/// `dhcp`, …) формой не выражаются — редактируются на JSON-вкладке.
/// §411 — `h3` (DoH3) в форме есть.
/// §312 — `group` (kernel SPEC 033): группа DNS-серверов с резервированием.
/// §435 — `tailscale` (NODE_SECTIONS.md §6): MagicDNS через узел tailnet,
/// вместо адреса — `endpoint` (тег узла), без `detour`.
/// §699 — `hosts`: записи «имя → адреса» (`predefined`), без адреса и
/// `detour`; в группу ставится ключом `hosts` (ядро SPEC 143).
const kDnsServerModes = [
  'udp',
  'tls',
  'https',
  'quic',
  'h3',
  'group',
  'tailscale',
  'hosts',
];

/// §435 — безадресные режимы формы: у них нет `server`/`server_port`/
/// `path`/`tls`/`domain_resolver`/`detour` — гейт «адрес обязателен» и
/// пикер detour их не касаются. §699 — `hosts` тоже (`path` у него —
/// файлы hosts, формой не правится).
const kDnsAddresslessModes = {'group', 'tailscale', 'hosts'};

/// §699 — запись сервера `hosts`: имя и его адреса (`predefined`).
typedef DnsHostsEntry = ({String name, List<String> addresses});

/// §411 — режимы, у которых есть HTTP-path (`/dns-query`): DoH и DoH3.
const kDnsPathModes = {'https', 'h3'};

/// §312 — режимы выбора цели DNS-группы (kernel SPEC 033).
const kDnsGroupModes = ['stable', 'fastest', 'parallel'];

/// §312 — валидация duration-полей группы (`error_ttl`/`win_ttl`).
/// Go-совместимый композит: `2m`, `90s`, `1h5m30s`. Пустая строка валидна
/// (ключ не пишется — ядро применит дефолт 2m/5m).
final kDnsDurationRe = RegExp(r'^(\d+h)?(\d+m)?(\d+s)?$');

bool isValidDnsDuration(String raw) {
  final v = raw.trim();
  if (v.isEmpty) return true;
  final m = kDnsDurationRe.firstMatch(v);
  return m != null && m[0] == v && v != '';
}

/// §312 — опция пикера членов DNS-группы.
class DnsMemberOption {
  const DnsMemberOption({
    required this.tag,
    required this.type,
    required this.enabled,
    this.selectable = true,
  });
  final String tag;
  final String type; // sing-box type (для подписи строки)
  final bool enabled; // false → «disabled — will be skipped» (drop-семантика)

  /// §695 правило 2 — запись включена: её можно добавить в состав. Не
  /// выбираемая показывается, только если уже стоит в составе.
  final bool selectable;
}

/// Дефолтный порт режима (sing-box применяет его сам при отсутствии
/// `server_port` — храним ключ только для нестандартных портов).
int defaultDnsPort(String mode) => switch (mode) {
  'tls' || 'quic' => 853,
  'https' || 'h3' => 443,
  _ => 53,
};

/// §117 задача 4 — единая точка истины для редактора DNS-сервера.
/// Паттерн 1:1 с [CustomRuleEditController] (§053 Stage 3): `ChangeNotifier`
/// + `isDirty()`/`snapshot()`, раздаётся вниз через [DnsServerEditScope].
///
/// Редактирует **ref-запись** DNS-сервера ([DnsServerRef]) — модель/сторадж/
/// эмиссия серверов не меняются (locked decision №10), это чистый UI поверх
/// задач 1–3.
///
/// **Что владеет controller:**
/// - `tagCtrl` (inline; locked при edit existing), `descCtrl`,
///   `bodyCtrl` (inline JSON — источник правды inline-сервера);
/// - `enabled`, `varValues` (template), распарсенный `body` (inline) +
///   `jsonError` (невалидный JSON в bodyCtrl → save блокируется);
/// - `snapshot()` / `isDirty()` — pure read из текущего state.
///
/// **Что НЕ владеет:** ничего требующего BuildContext (save/back/delete
/// диалоги, snackbar'ы) — это на screen State.
class DnsServerEditController extends ChangeNotifier {
  DnsServerEditController({
    required this.initialRef,
    this.resolved,
    this.templateWrapper,
    this.canonicalDescription = '',
    this.outboundOptions = const [],
    this.targetServers = const [],
    this.dnsServerTags = const [],
    this.dnsMemberOptions = const [],
    this.dnsHostsOptions = const [],
    this.tailscaleEndpoints = const [],
  }) {
    _init();
  }

  /// Исходная ref-запись (для edit — из `_servers`; для new — дефолтная
  /// inline-заготовка). База для dirty-сравнения и snapshot'а.
  final DnsServerRef initialRef;

  /// Display-модель редактируемого сервера. null = new-режим (inline).
  final ResolvedServer? resolved;

  /// §117-обёртка `{description, enabled, vars?, server}` из шаблона —
  /// для live-превью отрезолвленного тела на JSON-вкладке (kind=template).
  final Map<String, dynamic>? templateWrapper;

  /// Каноническое описание (template/preset) — в ref пишем description
  /// только если отличается (иначе резолв и так фоллбэчит на canonical).
  final String canonicalDescription;

  /// Направления для `type: outbound` vars и inline-detour пикера
  /// (Direct + активные Направления, решение №2).
  final List<OutboundOption> outboundOptions;

  /// Задача 790 — цели раздела Servers пикера detour.
  final List<RuleTargetServer> targetServers;

  /// Теги DNS-серверов для `type: dns_servers` vars (без самого себя).
  final List<String> dnsServerTags;

  /// §312 — опции пикера членов DNS-группы: ВСЕ серверы (включая disabled —
  /// drop-семантика №3: выбираем, но помечаем «will be skipped»), кроме
  /// самого себя; fakeip/hosts отфильтрованы источником (запрет ядра).
  final List<DnsMemberOption> dnsMemberOptions;

  /// §699 — опции блока Hosts формы группы: серверы типа `hosts` в порядке
  /// списка DNS-серверов (вид и `selectable` — как у [dnsMemberOptions]).
  /// Порядок опций задаёт порядок ключа `hosts` ([toggleGroupHosts]).
  final List<DnsMemberOption> dnsHostsOptions;

  /// §435 — узлы Tailscale для пикера `endpoint` сервера `tailscale`
  /// (display-теги; выключенные помечаются «will be skipped» — санитайзер
  /// сборки выбросит сервер на неэмитированный endpoint).
  final List<TailscaleEndpointOption> tailscaleEndpoints;

  // ─── Производные ─────────────────────────────────────────────────────

  bool get isNew => resolved == null;
  ServerKind get kind => resolved?.kind ?? ServerKind.inline;
  bool get locked => resolved?.locked ?? false;
  bool get forceIncluded => resolved?.forceIncluded ?? false;
  String get lockedByLabel => resolved?.lockedByLabel ?? '';

  /// §695 итерация 4 — кто держит выключение (без членства в группе).
  bool get disableLocked => resolved?.disableLocked ?? false;
  String get disableLockedByLabel => resolved?.disableLockedByLabel ?? '';

  ServerKind? get overrides => resolved?.overrides;
  bool get isUserOnly => resolved?.isUserOnly ?? true;
  List<WizardVar> get vars => resolved?.vars ?? const [];

  /// §695 — override шаблонной записи (inline с тегом шаблона): в ⋮ есть
  /// «Reset to template».
  bool get canResetToTemplate =>
      !isNew && kind == ServerKind.inline && overrides == ServerKind.template;

  /// §695 — тело шаблонной записи правится формой: отличается от тела
  /// шаблона с текущими vars → Save пишет override (inline с тем же тегом).
  bool get templateBodyEdited =>
      kind == ServerKind.template &&
      !const DeepCollectionEquality().equals(_body, _templateBody(_varValues));

  /// §695 — тело шаблонной записи с [varValues]: подстановка vars, detour в
  /// emit-форме (как у тайла), без ref-level полей. Без обёртки — тело
  /// display-модели.
  Map<String, dynamic> _templateBody(Map<String, String> varValues) {
    final wrapper = templateWrapper;
    final body = wrapper == null
        ? Map<String, dynamic>.from(resolved?.body ?? const {})
        : (resolveTemplateDnsServerBody(wrapper, varValues: varValues) ??
            <String, dynamic>{});
    if (wrapper != null) normalizeDnsDetour(body);
    _stripRefLevelFields(body);
    return body;
  }

  /// §695 — «Reset to template»: override снова шаблонная запись с тем же
  /// тегом; `enabled` и description сохраняются, vars — дефолты шаблона.
  DnsServerTemplate resetToTemplateSnapshot() {
    final desc = descCtrl.text.trim();
    return DnsServerTemplate(
      enabled: _enabled,
      tag: initialRef.tag,
      description:
          desc.isNotEmpty && desc != canonicalDescription ? desc : null,
    );
  }

  /// §682 — у шаблонного/пресетного сервера (и override) есть Duplicate.
  bool get canCopy =>
      !isNew && (kind != ServerKind.inline || overrides != null);

  /// §682 — у шаблонной/пресетной записи правка тега не переименовывает
  /// ссылку: Save сохраняет inline-копию с новым тегом, оригинал остаётся.
  bool get savesAsCopy =>
      !isNew &&
      kind != ServerKind.inline &&
      tagCtrl.text.trim() != initialRef.tag;

  /// §682 — разрешённое тело с ТЕКУЩИМИ значениями формы (как в превью
  /// JSON): template — обёртка с выбранными vars, preset — тело пресета,
  /// inline (override) — тело формы.
  Map<String, dynamic> currentResolvedBody() {
    // §695 — у template тело формы (vars подставлены, правки формы поверх).
    if (kind == ServerKind.inline || kind == ServerKind.template) {
      return Map<String, dynamic>.of(_body);
    }
    return Map<String, dynamic>.of(resolved?.body ?? const {});
  }

  /// §682 — inline-копия текущего состояния формы под тегом [tag].
  DnsServerInline copySnapshot(String tag, {String? description}) =>
      dnsServerCopy(
        body: currentResolvedBody(),
        tag: tag,
        enabled: _enabled,
        description: description ?? descCtrl.text.trim(),
      );

  // ─── Text controllers / mutable state ────────────────────────────────

  late final TextEditingController tagCtrl;
  late final TextEditingController descCtrl;
  late final TextEditingController bodyCtrl;

  // §117 задача 4b — поля формы inline-сервера (UDP/DoT/DoH). Пишут в
  // канонический [_body]; JSON-вкладка синхронизируется текстом.
  late final TextEditingController addressCtrl;
  late final TextEditingController portCtrl;
  late final TextEditingController pathCtrl;
  late final TextEditingController sniCtrl;

  // §312 — duration-поля DNS-группы.
  late final TextEditingController errorTtlCtrl;
  late final TextEditingController winTtlCtrl;

  late bool _enabled;
  late Map<String, String> _varValues;

  /// §232 — реактивная модель для [TemplateVarListView] (per-key подписка
  /// полей). Persistence-истина остаётся [_varValues] (сериализуется в
  /// `varValues` ref'а только с явно заданными ключами) — модель сидируется
  /// vars+defaults и обновляется TVLV напрямую; [setVarValue] (onChanged)
  /// ведёт запись в [_varValues]. §161: пустое required попадает в модель
  /// display-only и до [_varValues] не доходит.
  late final VarValuesModel varModel;
  late Map<String, dynamic> _body;
  String? _jsonError;
  bool _disposed = false;

  /// Гард от петли: JSON-edit → tagCtrl.text → listener tagCtrl НЕ должен
  /// перезаписывать bodyCtrl (сбил бы курсор юзера в JSON-поле).
  bool _syncingFromJson = false;

  bool get enabled => _enabled;
  Map<String, String> get varValues => _varValues;
  String? get jsonError => _jsonError;

  /// Текущий inline-detour (`body['detour']`; locked decision №10 — живёт в
  /// body, не в varValues). Отсутствие ключа = direct-out (решение №2).
  String get inlineDetour {
    final d = _body['detour'];
    return d is String && d.isNotEmpty ? d : kDirectOutboundTag;
  }

  /// §117 задача 4b — режим формы: `udp`/`tls`/`https`, §411 — `quic`/`h3`,
  /// либо null когда `body.type` формой не выражается (local, dhcp, …) →
  /// JSON-only editing.
  String? get serverMode {
    final t = _body['type'];
    return t is String && kDnsServerModes.contains(t) ? t : null;
  }

  /// §312 — это DNS-группа? У неё нет адреса: вместо `server` — список
  /// участников. Отдельный признак, а не `serverMode != null`: `'group'`
  /// входит в [kDnsServerModes] наравне с udp/tls/https, и гейт «адрес
  /// обязателен для формного режима» ловил группу тоже (сохранение падало
  /// с «Server address is required» — v2.18.0).
  bool get isGroup => serverMode == 'group';

  /// §435 — это DNS-сервер `tailscale`? Адреса у него тоже нет: транспорт
  /// задаёт `endpoint` (узел tailnet). Тот же обход гейта «адрес обязателен»
  /// и пикера detour, что у группы ([kDnsAddresslessModes]).
  bool get isTailscale => serverMode == 'tailscale';

  /// §699 — это DNS-сервер `hosts`? Адреса нет, вместо него записи
  /// `predefined` ([hostsEntries]).
  bool get isHosts => serverMode == 'hosts';

  /// §435 — тег узла Tailscale (`body.endpoint`); пусто = не выбран.
  String get tailscaleEndpoint => _body['endpoint']?.toString() ?? '';

  /// §435 — `accept_default_resolvers`: пускать имена вне tailnet к
  /// резолверам по умолчанию (иначе ядро отвечает NXDOMAIN). Ключ
  /// материализуется только как `true`.
  bool get acceptDefaultResolvers => _body['accept_default_resolvers'] == true;

  /// Тип body как есть (для пометки «custom type — use JSON tab»).
  String get rawServerType => _body['type']?.toString() ?? '';

  /// Адрес — hostname (не IP)? Доменному серверу нужен `domain_resolver` —
  /// чем резолвить имя самого DNS-сервера (решение №4, как Safe DNS).
  bool get isHostnameAddress {
    final addr = _body['server']?.toString() ?? '';
    if (addr.isEmpty) return false;
    return InternetAddress.tryParse(addr) == null;
  }

  String get domainResolver => _body['domain_resolver']?.toString() ?? '';

  void _init() {
    final r = resolved;
    final ref = initialRef;
    tagCtrl = TextEditingController(text: r?.tag ?? ref.tag);
    descCtrl = TextEditingController(
      text: r?.description ?? ref.description ?? '',
    );
    _enabled = ref.enabled;
    _varValues = ref is DnsServerTemplate
        ? Map<String, String>.of(ref.varValues)
        : <String, String>{};
    // §232 — модель для TVLV: все vars с fallback на default (контракт TVLV:
    // «отсутствующий ключ» не различим от пустого — сидируем всё).
    varModel = VarValuesModel({
      for (final v in vars) v.name: _varValues[v.name] ?? v.defaultValue,
    });
    // Inline body: для существующего — resolved.body без синтезированного
    // tag'а; для new — заготовка из initialRef.
    Map<String, dynamic> body;
    if (kind == ServerKind.inline) {
      final src = r != null
          ? r.body
          : (ref is DnsServerInline ? ref.body : const <String, dynamic>{});
      body = Map<String, dynamic>.from(src);
      _stripRefLevelFields(body);
    } else if (kind == ServerKind.template) {
      // §695 — форма тела у шаблонной записи: тело шаблона с vars записи.
      body = _templateBody(_varValues);
    } else {
      body = const {};
    }
    _body = body;
    bodyCtrl = TextEditingController(
      text: kind == ServerKind.inline ? _encodeBodyWithTag() : '',
    );
    addressCtrl = TextEditingController(
      text: _body['server']?.toString() ?? '',
    );
    portCtrl = TextEditingController(
      text: _body['server_port'] is int ? '${_body['server_port']}' : '',
    );
    pathCtrl = TextEditingController(text: _body['path']?.toString() ?? '');
    final tls = _body['tls'];
    sniCtrl = TextEditingController(
      text: tls is Map ? (tls['server_name']?.toString() ?? '') : '',
    );
    // §312 — групповые duration-поля.
    errorTtlCtrl = TextEditingController(
      text: _body['error_ttl']?.toString() ?? '',
    );
    winTtlCtrl = TextEditingController(
      text: _body['win_ttl']?.toString() ?? '',
    );
    tagCtrl.addListener(_onTagChanged);
    descCtrl.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    if (_disposed) return;
    notifyListeners();
  }

  /// Tag — поле sing-box-сервера: показываем его в JSON-вкладке. Правка
  /// Tag в Params пересинхронизирует JSON-текст (кроме случая, когда сама
  /// правка пришла из JSON — гард [_syncingFromJson]).
  void _onTagChanged() {
    if (_disposed) return;
    if (kind == ServerKind.inline && !_syncingFromJson) {
      _syncJsonFromBody();
    }
    notifyListeners();
  }

  /// Полное тело для JSON-вкладки: `tag` (из tagCtrl) первым ключом +
  /// body. description/enabled — ref-level, в sing-box-тело не входят.
  String _encodeBodyWithTag() => const JsonEncoder.withIndent(
    '  ',
  ).convert({'tag': tagCtrl.text.trim(), ..._body});

  @override
  void dispose() {
    _disposed = true;
    varModel.dispose();
    tagCtrl
      ..removeListener(_onTagChanged)
      ..dispose();
    descCtrl
      ..removeListener(_onTextChanged)
      ..dispose();
    bodyCtrl.dispose();
    addressCtrl.dispose();
    portCtrl.dispose();
    pathCtrl.dispose();
    sniCtrl.dispose();
    errorTtlCtrl.dispose();
    winTtlCtrl.dispose();
    super.dispose();
  }

  // ─── Mutators ────────────────────────────────────────────────────────

  void setEnabled(bool v) {
    if (_enabled == v) return;
    _enabled = v;
    notifyListeners();
  }

  /// §441 (Н3/Н4) — значение пишется подрезанным; пустое или равное
  /// умолчанию переменной снимает ключ: выбор умолчания — сброс к шаблону.
  void setVarValue(String name, String value) {
    WizardVar? decl;
    for (final v in vars) {
      if (v.name == name) {
        decl = v;
        break;
      }
    }
    // §643 (D-132) — `unique` у `text_list`: дубли снимаются при сохранении;
    // `internal` в запись не пишется.
    final before =
        kind == ServerKind.template ? _templateBody(_varValues) : null;
    final stored = recordVarValueToStore(
      value,
      decl == null
          ? null
          : RecordVarDecl(
              name: decl.name,
              defaultValue: decl.defaultValue,
              type: decl.type,
              isInternal: decl.isInternal,
              unique: decl.unique,
            ),
    );
    if (stored == null) {
      _varValues.remove(name);
    } else {
      _varValues[name] = stored;
    }
    // §695 — смена var меняет ключи тела шаблона; правки формы в других
    // ключах остаются.
    if (before != null) {
      final after = _templateBody(_varValues);
      const eq = DeepCollectionEquality();
      for (final k in {...before.keys, ...after.keys}) {
        if (eq.equals(before[k], after[k])) continue;
        if (after.containsKey(k)) {
          _body[k] = after[k];
        } else {
          _body.remove(k);
        }
      }
      _syncFormFromBody();
      _syncJsonFromBody();
    }
    notifyListeners();
  }

  /// §117 inline-detour: пишет/стирает `body['detour']`. `direct-out` →
  /// ключ стирается (дефолт = отсутствие ключа; на билде normalizeDnsDetour
  /// сделал бы то же — храним каноничную форму сразу).
  void setInlineDetour(String tag) {
    if (tag == kDirectOutboundTag || tag.isEmpty) {
      _body.remove('detour');
    } else {
      _body['detour'] = tag;
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  // ─── §117 задача 4b — форма inline-сервера (UDP/DoT/DoH) ─────────────
  // Поля пишут в канонический _body; JSON-вкладка пересинхронизируется
  // текстом (затирает невалидный недонабранный JSON — осознанный trade-off:
  // валидный _body — последний источник правды).

  /// Переключение режима UDP/DoT/DoH/DoQ/DoH3/Group/Tailscale. Адрес/detour
  /// сохраняются между транспортными режимами; порт со старого дефолта
  /// снимается (ключ уходит — sing-box применит дефолт нового режима);
  /// path/tls чистятся под режим.
  /// §312 — переход В группу чистит транспортные поля (у группы их нет),
  /// переход ИЗ группы чистит групповые.
  /// §435 — то же для `tailscale`: вход чистит транспорт (и групповые поля),
  /// уход чистит `endpoint`/`accept_default_resolvers`.
  /// §699 — уход из группы снимает и `hosts`; вход в `hosts` ставит
  /// `predefined: {}`, уход из него снимает `predefined` и `path`.
  void setServerMode(String mode) {
    if (!kDnsServerModes.contains(mode)) return;
    final old = serverMode;
    if (old == mode) return;
    _body['type'] = mode;
    // Уход из безадресного режима — его поля чистятся первыми, куда бы ни
    // шли (group → tailscale и обратно не должны тащить чужие ключи).
    if (old == 'group') {
      _body
        ..remove('servers')
        ..remove('hosts')
        ..remove('mode')
        ..remove('error_ttl')
        ..remove('win_ttl');
      errorTtlCtrl.text = '';
      winTtlCtrl.text = '';
    }
    if (old == 'tailscale') {
      _body
        ..remove('endpoint')
        ..remove('accept_default_resolvers');
    }
    if (old == 'hosts') {
      _body
        ..remove('predefined')
        ..remove('path');
    }
    if (kDnsAddresslessModes.contains(mode)) {
      // §312 — у группы только servers/hosts/mode/error_ttl/win_ttl;
      // §435 — у tailscale только endpoint/accept_default_resolvers;
      // §699 — у hosts только predefined/path.
      _body
        ..remove('server')
        ..remove('server_port')
        ..remove('path')
        ..remove('tls')
        ..remove('domain_resolver')
        ..remove('detour');
      if (mode == 'group') {
        _body['servers'] = _body['servers'] is List
            ? _body['servers']
            : <String>[];
      }
      if (mode == 'hosts') {
        _body['predefined'] = _body['predefined'] is Map
            ? _body['predefined']
            : <String, dynamic>{};
      }
      addressCtrl.text = '';
      portCtrl.text = '';
      pathCtrl.text = '';
      sniCtrl.text = '';
      _syncJsonFromBody();
      notifyListeners();
      return;
    }
    // Порт: стандартный для старого режима → убираем (дефолт нового);
    // нестандартный (юзер вводил) — сохраняем.
    final port = _body['server_port'];
    if (old != null && (port == null || port == defaultDnsPort(old))) {
      _body.remove('server_port');
      portCtrl.text = '';
    }
    if (!kDnsPathModes.contains(mode)) _body.remove('path');
    if (mode == 'udp') _body.remove('tls');
    if (!kDnsPathModes.contains(mode)) pathCtrl.text = '';
    if (mode == 'udp') sniCtrl.text = '';
    _syncJsonFromBody();
    notifyListeners();
  }

  // ─── §312 — форма DNS-группы (kernel SPEC 033) ───────────────────────

  /// Члены группы из body (порядок хранится как введён; ядру не значим).
  List<String> get groupMembers => [
    for (final m in (_body['servers'] as List<dynamic>? ?? const []))
      if (m is String && m.isNotEmpty) m,
  ];

  /// Режим выбора цели; дефолт ядра — stable (ключ не материализуем).
  String get groupMode {
    final m = _body['mode'];
    return m is String && kDnsGroupModes.contains(m) ? m : 'stable';
  }

  String get groupErrorTtl => _body['error_ttl']?.toString() ?? '';
  String get groupWinTtl => _body['win_ttl']?.toString() ?? '';

  /// §312 — ошибки duration-полей (форма показывает hint, save не блокируем:
  /// невалидное значение просто не пишется в body — ядро применит дефолт).
  bool get groupErrorTtlInvalid => !isValidDnsDuration(errorTtlCtrl.text);
  bool get groupWinTtlInvalid => !isValidDnsDuration(winTtlCtrl.text);

  void toggleGroupMember(String tag, bool on) {
    if (tag.isEmpty || tag == tagCtrl.text.trim()) return;
    final members = groupMembers;
    if (on && !members.contains(tag)) {
      members.add(tag);
    } else if (!on) {
      members.remove(tag);
    } else {
      return;
    }
    _body['servers'] = members;
    _syncJsonFromBody();
    notifyListeners();
  }

  /// §695 — группа без членов: Save не проходит (ядро и валидатор
  /// `EmptyDnsGroup` отвергли бы пустой `servers[]`).
  bool get groupHasNoMembers => isGroup && groupMembers.isEmpty;

  /// §699 — серверы `hosts` группы (ключ `hosts`, ядро SPEC 143): строка или
  /// список (Listable ядра), без пустых.
  List<String> get groupHosts => dnsListableTags(_body['hosts']);

  /// §699 — отметка сервера `hosts` в блоке Hosts группы. Ключ пишется в
  /// порядке списка DNS-серверов ([dnsHostsOptions]), не в порядке кликов:
  /// у ядра отвечает первый по порядку, кто знает имя. Теги вне опций
  /// (JSON-вкладка, сервер удалён) идут следом в прежнем порядке. Пусто —
  /// ключ снимается.
  void toggleGroupHosts(String tag, bool on) {
    if (tag.isEmpty || tag == tagCtrl.text.trim()) return;
    final cur = groupHosts;
    if (on == cur.contains(tag)) return;
    final picked = on
        ? {...cur, tag}.toList()
        : {for (final t in cur) if (t != tag) t}.toList();
    final order = <String, int>{};
    for (final o in dnsHostsOptions) {
      order.putIfAbsent(o.tag, () => order.length);
    }
    final known = [for (final t in picked) if (order.containsKey(t)) t]
      ..sort((a, b) => order[a]!.compareTo(order[b]!));
    final next = [
      ...known,
      for (final t in picked) if (!order.containsKey(t)) t,
    ];
    if (next.isEmpty) {
      _body.remove('hosts');
    } else {
      _body['hosts'] = next;
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  /// `stable` (дефолт ядра) → ключ уходит; прочие пишутся явно.
  void setGroupMode(String mode) {
    if (!kDnsGroupModes.contains(mode) || groupMode == mode) return;
    if (mode == 'stable') {
      _body.remove('mode');
    } else {
      _body['mode'] = mode;
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  /// Duration-поле: валидное непустое → пишем; пустое/невалидное → ключ
  /// уходит (дефолт ядра), форма показывает hint по [groupErrorTtlInvalid].
  void onErrorTtlChanged(String raw) {
    final v = raw.trim();
    if (v.isEmpty || !isValidDnsDuration(v)) {
      _body.remove('error_ttl');
    } else {
      _body['error_ttl'] = v;
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  void onWinTtlChanged(String raw) {
    final v = raw.trim();
    if (v.isEmpty || !isValidDnsDuration(v)) {
      _body.remove('win_ttl');
    } else {
      _body['win_ttl'] = v;
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  // ─── §699 — форма DNS-сервера `hosts` ────────────────────────────────
  // Тело: `{type: hosts, predefined: {имя: [адреса]}, path?}`. Записи форма
  // читает из body напрямую (геттеры) — JSON-edit отражается без отдельной
  // синхронизации. `path` формой не правится (только JSON-вкладка).

  /// §699 — записи `predefined` в порядке тела; адреса — строка или список
  /// (Listable ядра).
  List<DnsHostsEntry> get hostsEntries {
    final p = _body['predefined'];
    if (p is! Map) return const [];
    return [
      for (final e in p.entries)
        (name: e.key.toString(), addresses: dnsListableTags(e.value)),
    ];
  }

  /// §699 — файлы hosts из `path` (строка или список); без `path` ядро
  /// читает системный `/etc/hosts`.
  List<String> get hostsPaths =>
      isHosts ? dnsListableTags(_body['path']) : const [];

  /// §699 — сервер `hosts` без записей и без `path`: Save не проходит.
  bool get hostsHasNoEntries =>
      isHosts && hostsEntries.isEmpty && hostsPaths.isEmpty;

  /// §699 — имя записи в каноничной форме (ядро сравнивает без регистра).
  static String normalizeHostsName(String raw) => raw.trim().toLowerCase();

  /// §699 — ошибка имени в диалоге записи или null: непустое, без пробелов,
  /// `/` и `:` (значит, и без `://`), ещё нет в списке. [editing] — имя
  /// правимой записи: её собственное имя дублем не считается.
  String? hostsNameError(String raw, {String? editing}) {
    final name = normalizeHostsName(raw);
    if (name.isEmpty) return getLocalText.s("Enter a name");
    if (name.contains(RegExp(r'\s')) ||
        name.contains('/') ||
        name.contains(':')) {
      return getLocalText.s("No spaces, \"/\" or \":\" in a name");
    }
    final own = editing == null ? null : normalizeHostsName(editing);
    if (name != own &&
        hostsEntries.any((e) => normalizeHostsName(e.name) == name)) {
      return getLocalText.s("\"%s\" is already in the list", name);
    }
    return null;
  }

  /// §699 — адреса поля диалога: непустые строки.
  static List<String> hostsAddressLines(String raw) => [
        for (final l in raw.split('\n'))
          if (l.trim().isNotEmpty) l.trim(),
      ];

  /// §699 — ошибка поля адресов (как Fixed IP §683): первая строка, которая
  /// не IPv4/IPv6, или пустое поле; null — годно.
  static String? hostsAddressesError(String raw) {
    final lines = raw.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i].trim();
      if (l.isEmpty) continue;
      if (RuleDns.ipRecordType(l) == null) {
        return getLocalText.s("Line %d: not an IPv4 or IPv6 address", i + 1);
      }
    }
    if (hostsAddressLines(raw).isEmpty) {
      return getLocalText.s("Enter an IP address");
    }
    return null;
  }

  /// §699 — записать запись: имя в нижнем регистре, адреса списком.
  /// [replacing] — имя правимой записи: новая встаёт на её место (в том
  /// числе при смене имени); иначе запись с тем же именем заменяется на
  /// месте, новая — в конец.
  void putHostsEntry(String name, List<String> addresses,
      {String? replacing}) {
    final key = normalizeHostsName(name);
    if (key.isEmpty) return;
    final entries = <DnsHostsEntry>[...hostsEntries];
    var idx = replacing == null
        ? -1
        : entries.indexWhere((e) => e.name == replacing);
    if (idx < 0) {
      idx = entries.indexWhere((e) => normalizeHostsName(e.name) == key);
    }
    final DnsHostsEntry entry =
        (name: key, addresses: List<String>.of(addresses));
    if (idx < 0) {
      entries.add(entry);
    } else {
      entries[idx] = entry;
      for (var i = entries.length - 1; i >= 0; i--) {
        if (i != idx && normalizeHostsName(entries[i].name) == key) {
          entries.removeAt(i);
        }
      }
    }
    _body['predefined'] = <String, dynamic>{
      for (final e in entries) e.name: e.addresses,
    };
    _syncJsonFromBody();
    notifyListeners();
  }

  /// §699 — снять запись [name]; `predefined` остаётся (пустым `{}`).
  void removeHostsEntry(String name) {
    final p = _body['predefined'];
    if (p is! Map || !p.containsKey(name)) return;
    _body['predefined'] = <String, dynamic>{
      for (final e in p.entries)
        if (e.key != name) e.key.toString(): e.value,
    };
    _syncJsonFromBody();
    notifyListeners();
  }

  // ─── §435 — форма DNS-сервера `tailscale` (NODE_SECTIONS.md §6) ──────
  // Тело: `{type: tailscale, endpoint: <тег узла>, accept_default_resolvers?:
  // true}` — без `server`/`detour`. Полей-контроллеров нет: форма читает
  // [tailscaleEndpoint]/[acceptDefaultResolvers] прямо из body, поэтому
  // JSON-edit отражается в ней без отдельной синхронизации.

  /// Тег узла Tailscale. Пусто → ключ уходит (сервер без endpoint санитайзер
  /// сборки выбросит с warning; форма save блокирует — см. экран).
  void setTailscaleEndpoint(String tag) {
    final t = tag.trim();
    if (t.isEmpty) {
      _body.remove('endpoint');
    } else {
      _body['endpoint'] = t;
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  /// `accept_default_resolvers`: true пишется явно, false = ключ уходит
  /// (дефолт ядра — NXDOMAIN для имён вне tailnet).
  void setAcceptDefaultResolvers(bool v) {
    if (v) {
      _body['accept_default_resolvers'] = true;
    } else {
      _body.remove('accept_default_resolvers');
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  /// Адрес сервера. Для DoH/DoH3 принимает и URL-вставку
  /// (`https://host/dns-query` → server=host, path=/dns-query); режим h3
  /// при вставке сохраняется (§411), остальные переводятся в https.
  /// Hostname-адрес автоматически получает `domain_resolver` (дефолт
  /// google_udp — решение №4); IP-адрес — теряет его.
  void onAddressChanged(String raw) {
    var addr = raw.trim();
    if (addr.startsWith('https://')) {
      final uri = Uri.tryParse(addr);
      if (uri != null && uri.host.isNotEmpty) {
        addr = uri.host;
        addressCtrl.text = addr;
        addressCtrl.selection = TextSelection.collapsed(offset: addr.length);
        if (uri.path.isNotEmpty && uri.path != '/') {
          _body['path'] = uri.path;
          pathCtrl.text = uri.path;
        }
        if (!kDnsPathModes.contains(serverMode)) setServerMode('https');
      }
    }
    if (addr.isEmpty) {
      _body.remove('server');
    } else {
      _body['server'] = addr;
    }
    if (isHostnameAddress) {
      if (domainResolver.isEmpty) {
        // §680 — только серверы списка; пригодность — по опциям членов
        // группы (в них нет fakeip/hosts). Без опций типы неизвестны.
        final memberTags = {for (final o in dnsMemberOptions) o.tag};
        final def = defaultDnsServerTag(dnsServerTags,
            eligible: memberTags.isEmpty ? null : memberTags.contains);
        if (def.isNotEmpty) _body['domain_resolver'] = def;
      }
    } else {
      _body.remove('domain_resolver');
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  /// Порт. Пусто/невалидно → ключ уходит (sing-box применит дефолт режима).
  void onPortChanged(String raw) {
    final port = int.tryParse(raw.trim());
    if (port == null || port < 1 || port > 65535) {
      _body.remove('server_port');
    } else {
      _body['server_port'] = port;
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  /// DoH/DoH3 path. Пусто → ключ уходит (sing-box дефолт /dns-query).
  void onPathChanged(String raw) {
    final p = raw.trim();
    if (p.isEmpty) {
      _body.remove('path');
    } else {
      _body['path'] = p.startsWith('/') ? p : '/$p';
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  /// TLS SNI (DoT/DoH с IP-адресом — каким именем проверять сертификат).
  /// §530/§604 — меняется только `tls.server_name`: прочие поля `tls` (`insecure`,
  /// `alpn`, `utls`… с JSON-вкладки) живут. Пусто → снимается `server_name`;
  /// tls-блок уходит, только если в нём не осталось ничего, кроме `enabled`.
  void onSniChanged(String raw) {
    final sni = raw.trim();
    final cur = _body['tls'];
    final tls = cur is Map
        ? Map<String, dynamic>.from(cur)
        : <String, dynamic>{};
    if (sni.isEmpty) {
      tls.remove('server_name');
      if (tls.keys.every((k) => k == 'enabled')) {
        _body.remove('tls');
      } else {
        _body['tls'] = tls;
      }
    } else {
      tls['enabled'] = true; // §530: чужое false при заданном SNI не держим
      tls['server_name'] = sni;
      _body['tls'] = tls;
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  /// Domain resolver для hostname-адреса (дропдаун существующих серверов).
  void setDomainResolver(String tag) {
    if (tag.isEmpty) {
      _body.remove('domain_resolver');
    } else {
      _body['domain_resolver'] = tag;
    }
    _syncJsonFromBody();
    notifyListeners();
  }

  void _syncJsonFromBody() {
    bodyCtrl.text = _encodeBodyWithTag();
    _jsonError = null;
  }

  /// После валидного JSON-edit'а подтягиваем поля формы (programmatic
  /// `.text` не триггерит onChanged у TextField — петли нет).
  void _syncFormFromBody() {
    final addr = _body['server']?.toString() ?? '';
    if (addressCtrl.text != addr) addressCtrl.text = addr;
    final port = _body['server_port'] is int ? '${_body['server_port']}' : '';
    if (portCtrl.text != port) portCtrl.text = port;
    final path = _body['path']?.toString() ?? '';
    if (pathCtrl.text != path) pathCtrl.text = path;
    final tls = _body['tls'];
    final sni = tls is Map ? (tls['server_name']?.toString() ?? '') : '';
    if (sniCtrl.text != sni) sniCtrl.text = sni;
    // §312 — групповые поля.
    final ettl = _body['error_ttl']?.toString() ?? '';
    if (errorTtlCtrl.text != ettl) errorTtlCtrl.text = ettl;
    final wttl = _body['win_ttl']?.toString() ?? '';
    if (winTtlCtrl.text != wttl) winTtlCtrl.text = wttl;
    // §435 — поля tailscale (`endpoint`/`accept_default_resolvers`) форма
    // читает из body напрямую (геттеры), контроллеров у них нет —
    // notifyListeners ниже перерисует пикер с новым `ValueKey`.
  }

  /// JSON-вкладка (inline): парс на каждый edit. Валидный объект →
  /// становится текущим body (со strip'ом ref-level полей, та же логика
  /// что в бывшем server_editor_sheet); невалидный → jsonError, save
  /// блокируется, последний валидный body сохраняется.
  ///
  /// `tag` — часть sing-box-тела: правка tag в JSON синхронизирует поле
  /// Tag (rename каскадит по ссылкам на save — §117 задача 4b).
  void onBodyTextChanged(String text) {
    try {
      final parsed = jsonDecode(text);
      if (parsed is! Map<String, dynamic>) {
        _jsonError = 'Body must be a JSON object';
      } else {
        final jsonTag = parsed['tag']?.toString().trim() ?? '';
        if (jsonTag.isNotEmpty && jsonTag != tagCtrl.text.trim()) {
          _syncingFromJson = true;
          tagCtrl.text = jsonTag;
          _syncingFromJson = false;
        }
        parsed.remove('tag');
        _stripRefLevelFields(parsed);
        _body = parsed;
        _jsonError = null;
        _syncFormFromBody();
      }
    } catch (e) {
      _jsonError = 'Invalid JSON';
    }
    notifyListeners();
  }

  // ─── Snapshot / dirty ────────────────────────────────────────────────

  /// Текущее состояние формы как ref-запись. Не валидирует tag
  /// (это делает save flow на screen State).
  DnsServerRef snapshot() {
    final desc = descCtrl.text.trim();
    // template/preset: description в ref — только override (иначе резолв
    // фоллбэчит на canonical).
    final override =
        desc.isNotEmpty && desc != canonicalDescription ? desc : null;
    return switch (kind) {
      ServerKind.inline => DnsServerInline(
          enabled: _enabled,
          tag: tagCtrl.text.trim(),
          description: desc.isNotEmpty ? desc : null,
          body: Map<String, dynamic>.of(_body),
        ),
      // §695 — правленое тело шаблонной записи = override с тем же тегом.
      ServerKind.template when templateBodyEdited => DnsServerInline(
          enabled: _enabled,
          tag: initialRef.tag,
          description: override,
          body: Map<String, dynamic>.of(_body),
        ),
      ServerKind.template => DnsServerTemplate(
          enabled: _enabled,
          tag: initialRef.tag,
          varValues: Map<String, String>.of(_varValues),
          description: override,
        ),
      ServerKind.preset => DnsServerPreset(
          enabled: _enabled,
          tag: initialRef.tag,
          presetId: switch (initialRef) {
            DnsServerPreset(:final presetId) => presetId,
            _ => '',
          },
          description: override,
        ),
    };
  }

  bool isDirty() => savesAsCopy || snapshot() != initialRef;
}

/// §044/§117: tag/description/enabled живут на ref-level, UI-аннотации не
/// персистятся — strip из body (та же логика, что была в server_editor_sheet).
void _stripRefLevelFields(Map<String, dynamic> body) {
  body
    ..remove('tag')
    ..remove('description')
    ..remove('enabled')
    ..remove('_origin')
    ..remove('_kind')
    ..remove('_overrides')
    ..remove('_preset_label')
    ..remove('_preset_id');
}

/// §117 задача 4 — InheritedNotifier для раздачи controller'а вниз по tree
/// без prop-drilling (паттерн [CustomRuleEditScope]).
class DnsServerEditScope extends InheritedNotifier<DnsServerEditController> {
  const DnsServerEditScope({
    super.key,
    required DnsServerEditController super.notifier,
    required super.child,
  });

  static DnsServerEditController of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<DnsServerEditScope>();
    assert(scope != null, 'DnsServerEditScope.of: no scope in context');
    return scope!.notifier!;
  }
}
