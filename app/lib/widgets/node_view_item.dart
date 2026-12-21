import '../models/node_warning.dart';
import '../services/networks_direction.dart' show TailnetNote, TailnetRowState;
import '../services/openconnect_auth.dart' show OpenConnectRowKind;

export '../services/openconnect_auth.dart' show OpenConnectRowKind;

/// Immutable view-model для одной node row на главной (или другом screen'е
/// который захочет переиспользовать `NodeRow`).
///
/// Все derived values для рендера — вычисляются в caller'е
/// (`home/widgets/node_list.dart` itemBuilder: ping из `state.lastDelay`,
/// urltest из `state.urltestNowOf` (CommandClient, §122), proto из
/// `state.configModel.protocolOf`, matches из `NodeFilter.passes`) и пакуются
/// сюда. `NodeRow` widget — pure render от этой модели, не делает state lookup
/// внутри.
///
/// Spec: docs/spec/tasks/068-node-view-item-extract.md
class NodeViewItem {
  const NodeViewItem({
    required this.tag,
    this.displayLabel,
    required this.active,
    required this.highlighted,
    required this.delay,
    this.delayIsForeign = false,
    required this.pingBusy,
    required this.tunnelUp,
    required this.busy,
    required this.urltestNow,
    this.selectedLabel,
    required this.hasDetour,
    required this.protocolLabel,
    this.outboundType,
    this.noInternetRoute = false,
    this.isDirectionAuto = false,
    this.autoGroupLabel,
    this.matches = true,
    this.isSickRoot = false,
    this.notificationWarnings,
    this.endpointState = '',
    this.tailnetState,
    this.tailnetNote,
    this.openConnectKind = OpenConnectRowKind.none,
    this.openConnectText = '',
  });

  /// Tag ноды или group selector (например `vpn-1`, `✨auto`).
  final String tag;

  /// Имя строки для показа, когда член списка — другое Направление: его label
  /// (`Germany`), а [tag] уходит в подзаголовок. `null` → показываем [tag].
  final String? displayLabel;

  /// `tag == state.activeInGroup` — выделение selected outbound в группе.
  final bool active;

  /// `tag == state.highlightedNode` — UI highlight (selection without switch).
  final bool highlighted;

  /// Последний ping result в ms. `null` если untested. Negative — ERR.
  final int? delay;

  /// §325 — [delay] измерен в ДРУГОМ Направлении (в текущем ноду ещё не пинговали).
  /// Замеры ведутся по Направлениям, потому что ping-URL и таймаут резолвятся
  /// per-group (§040); показываем чужое число как ориентир, но помечаем — оно
  /// получено другим тестом. `NodeRow` рисует такой бейдж приглушённо со
  /// значком `~`.
  final bool delayIsForeign;

  /// True если ping in-flight для этой ноды (`state.pingBusy[tag] == '…'`).
  final bool pingBusy;

  /// §535 (ядро SPEC 097) — состояние WG/AWG-endpoint'а: `never_built`,
  /// `building`, `up`, `asleep`, `torn_down`, `down`. Пусто = узел не
  /// endpoint либо состояние неизвестно; тогда бейдж ведёт себя как раньше.
  ///
  /// `never_built`/`torn_down`/`asleep` — это НЕ сбой: ядро поднимет узел
  /// на первом дайле (0,5–1 с), поэтому вместо таймаута показываем словами,
  /// что узел ещё не собран или спит.
  final String endpointState;

  /// Tunnel up — определяет enabled state кнопок ping/activate.
  final bool tunnelUp;

  /// Global busy flag (tunnel switching, config rebuild) — disable interactions.
  final bool busy;

  /// Для urltest-group selectors — текущий выбранный member tag (показывается
  /// строкой `→ <tag>` ниже имени группы). `null` если это не group или
  /// urltest не выбрал ничего.
  final String? urltestNow;

  /// Обращение 262 — у Направления внутри Направления: что выбрано в нём,
  /// уже готовым именем (сервер, Направление, «Direct»). Показывается после
  /// тега строкой `→ <имя>`. `null` — не вложенное Направление или выбора нет.
  final String? selectedLabel;

  /// True если у ноды есть chained detour outbound. Влияет на context menu
  /// (показываем «Copy detour» / «Copy server + detour»).
  final bool hasDetour;

  /// §322 — `tag` — auto-двойник НАПРАВЛЕНИЯ (`vpn-N-auto`), а не узел автовыбора
  /// подписки/папки. Ядру оба — `urltest`, различает только тег (его генерит
  /// билдер Направления). Двойнику положены подмена имени на «✨ Auto» и пин в
  /// верхнюю секцию; группе §322 — своё имя и обычное место в списке.
  final bool isDirectionAuto;

  /// §322 — метка узла автовыбора: `🎯 [3]` / `🚦 [15/7]`. Рисуется в
  /// подзаголовке ПЕРЕД «→ выбранный», вместо протокола: своего протокола у
  /// группы нет. `null` — обычный узел (показывает [protocolLabel]).
  final String? autoGroupLabel;

  /// Compact protocol label (например `'VLESS + TLS'`, `'Hy2 + TLS'`, `'WG'`).
  /// Показывается справа от имени ноды серым. `null` → не показываем.
  final String? protocolLabel;

  /// §125 — outbound-type из сохранённого конфига (`ParsedConfig[tag].type`):
  /// `direct` / `urltest` → служебная нода (подменяется label «Direct»/«Auto»
  /// + иконкой). `null` или иной тип → обычная прокси-нода (показываем tag).
  final String? outboundType;

  /// §718 — узел без маршрута в интернет (`ParsedConfig.hasNoInternetRoute`):
  /// не пингуется, вместо задержки — «no route».
  final bool noInternetRoute;

  /// §048 — результат фильтра: `false` → render с opacity 0.4 (non-matching
  /// под фильтром, юзер видит весь pool но понимает что подходит).
  /// Default `true` — caller'ы без §048 filter поведения получают normal
  /// rendering без изменений.
  final bool matches;

  /// §355 — нода мертва И от неё зависят другие (DNS-серверы/ноды через
  /// detour/Направления): ⚠-метка у имени, тап по ней открывает sheet со списком
  /// пострадавших (caller передаёт onSickTap). Просто мёртвая нода без
  /// зависимых метку не получает — фильтр от шума.
  final bool isSickRoot;

  /// §502 — уведомления узла для значка в строке протокола. `null` — служебная
  /// строка (Direct / Auto / Block), значок не рисуется; пустой список — узел
  /// без уведомлений.
  final List<NodeWarning>? notificationWarnings;

  /// Задача 579 — строка псевдо-направления NETWORKS: на месте задержки
  /// состояние узла Tailscale, без выбора узла и замера. `null` — обычная
  /// строка.
  final TailnetRowState? tailnetState;

  /// §608 — предупреждение Tailscale-узла (exit node офлайн, срок ключа).
  /// В строке узла с exit — на месте подписи состояния endpoint'а, в строке
  /// NETWORKS — на месте `running`. `null` — предупреждать не о чем.
  final TailnetNote? tailnetNote;

  /// §654 C — метка узла openconnect: ждёт входа (второй фактор / SSO) или
  /// ошибка ядра ([openConnectText]). На месте подписи состояния endpoint'а.
  final OpenConnectRowKind openConnectKind;
  final String openConnectText;
}
