import 'package:flutter/material.dart';

import '../../../controllers/subscription_controller.dart';
import '../../../models/direction.dart';
import '../../../models/node_link.dart';
import '../../../models/node_warning.dart';
import '../../../models/server_list.dart';
import '../../../models/source_replace.dart';
import '../../../models/tls_policy.dart';
import '../../source_replace_screen.dart';
import '../../../services/subscription/input_helpers.dart';
import '../../../services/subscription/user_agent.dart';
import '../../../widgets/detour_path_line.dart';
import '../../../widgets/detour_target_picker.dart' show detourLinkDisplay;
import '../detour_mode.dart';
import '../subscription_detail_format.dart';
import '../../../services/l10n/locale_controller.dart';
import '../../../widgets/safe_bottom.dart';
import '../../../widgets/tls_policy_tiles.dart';
import '../../../widgets/dpad_radio_group.dart';

/// Settings tab: tag-prefix field, detour-mode radio group (+ sub-options) and
/// the subscription-info block. Extracted verbatim from `_buildSettingsTab` /
/// `_buildSubscriptionInfo`. All mutation/persist/dialog logic stays in the
/// screen and is wired in via the callbacks below.
class SubscriptionSettingsTab extends StatelessWidget {
  const SubscriptionSettingsTab({
    super.key,
    required this.entry,
    this.folderMode = false,
    this.directions = const [],
    this.detourPathHopsOf,
    required this.hasDetour,
    this.hasDetourLinks,
    required this.detourMode,
    required this.onTagPrefixChanged,
    this.onTagPrefixCommitted,
    required this.onSetDetourMode,
    required this.onRegisterDetourServersChanged,
    required this.onRegisterDetourInAutoChanged,
    required this.onShowOverrideDetourPicker,
    required this.onDetourChainModeChanged,
    required this.onCopyUrl,
    required this.onShowIntervalPicker,
    required this.onShowOnUpdateActionPicker,
    this.autoReloadOnChange = false,
    required this.onRefreshNow,
    required this.onEditSource,
    // §289 — per-subscription fetch identity (nullable: папка не рисует секцию).
    this.onToggleCustomIdentity,
    this.onEditIdentityUserAgent,
    this.onIdentitySendHwidChanged,
    this.onEditIdentityHwid,
    this.onRegenerateIdentityHwid,
    this.onEditIdentityDeviceOs,
    this.onEditIdentityVerOs,
    this.onEditIdentityDeviceModel,
    this.onReplaceChanged,
    this.otherSources = const [],
    this.onTlsChanged,
    this.buildResults,
    this.overrideDetourRemoved,
  });

  /// §752 — источник итогов сборки (контроллер подписок): строка пути
  /// перерисовывается после пересборки без перезахода. `null` — не слушаем.
  final Listenable? buildResults;

  /// §752 — код последней сборки, снявший detour источника у его узлов
  /// (`detour_unavailable`, §739), иначе `null`. Нет колбэка — путь рисуется
  /// по выбору, как до §752.
  final RegistryWarning? Function()? overrideDetourRemoved;

  /// §636 — TLS-политика источника изменена (запись сразу). Нет колбэка —
  /// секция не рисуется.
  final ValueChanged<TlsPolicy>? onTlsChanged;

  /// Фича 565 фаза B — свёртка источника в группу сохранена (`null` — снята).
  /// Нет колбэка — секция не рисуется.
  final Future<void> Function(SourceReplace? replace)? onReplaceChanged;

  /// §568 / задача 570 — все источники (для занятых имён группы свёртки).
  final List<ServerList> otherSources;

  final SubscriptionEntry entry;

  /// §338 — глобальная галка «автоперезапуск при смене настроек» включена: она
  /// перекрывает per-subscription выбор, строку «On update» не рисуем. Поле
  /// подписки при этом не тронуто — выключение галки вернёт её значение.
  final bool autoReloadOnChange;

  /// §239 — true для папки (§234): адаптированные detour-тексты («servers'
  /// own detours» вместо «subscription detour servers»).
  final bool folderMode;

  /// §248 — Направления для подписи «⚙ <label>» Направления override-цели
  /// (экран грузит SettingsStorage.getDirections и передаёт сюда).
  final List<Direction> directions;

  /// §252 — разворот цели в цепочку хопов «как пакет пойдёт» (detourPathHops
  /// с controller'ом экрана). null → показываем один хоп (как раньше).
  final List<String> Function(NodeLink stored)? detourPathHopsOf;
  final bool hasDetour;

  /// §670 — есть ли звенья, которые регистрируют галки «Register detour …».
  /// null — те же, что [hasDetour] (подписка: родные цепочки). Папка
  /// передаёт `folderHasDetourLinks`: личный detour на узел вне папки
  /// радио Detour даёт, а звена — нет.
  final bool? hasDetourLinks;
  final DetourMode detourMode;

  final ValueChanged<String> onTagPrefixChanged;

  /// §393 A6 — префикс ДОПЕЧАТАН (поле потеряло фокус либо submit), а не
  /// «изменился ещё на один символ». Каскад на Направления считается только
  /// здесь: [onTagPrefixChanged] стреляет на КАЖДОЕ нажатие, и heal по нему
  /// переписал бы regex-фильтры промежуточными огрызками (`RU:` → `R` → `RU`
  /// при наборе `RU: v2`), уничтожив их за несколько символов.
  final ValueChanged<String>? onTagPrefixCommitted;
  final ValueChanged<DetourMode> onSetDetourMode;
  final ValueChanged<bool> onRegisterDetourServersChanged;
  final ValueChanged<bool> onRegisterDetourInAutoChanged;
  final VoidCallback onShowOverrideDetourPicker;
  final ValueChanged<DetourChainMode> onDetourChainModeChanged;
  final VoidCallback onCopyUrl;
  final VoidCallback onShowIntervalPicker;

  /// §323 — пикер реакции на авто-обновление.
  final VoidCallback onShowOnUpdateActionPicker;
  final VoidCallback onRefreshNow;
  final VoidCallback onEditSource; // §129 — сменить источник (online↔file)

  // §289 — Fetch identity (секция «Custom identity»). Nullable: секция видна
  // только для SubscriptionServers, папка (folderMode) их не передаёт и не
  // рисует блок — колбэки не зовутся.
  final ValueChanged<bool>? onToggleCustomIdentity;
  final VoidCallback? onEditIdentityUserAgent;
  final ValueChanged<bool>? onIdentitySendHwidChanged;
  final VoidCallback? onEditIdentityHwid;
  final VoidCallback? onRegenerateIdentityHwid;
  final VoidCallback? onEditIdentityDeviceOs;
  final VoidCallback? onEditIdentityVerOs;
  final VoidCallback? onEditIdentityDeviceModel;

  /// §248 — подпись override-цели: Направление → «⚙ <label>»; член своей
  /// папки (пара с `id` папки) — его тег; прочая ссылка — тег (§439,
  /// [detourLinkDisplay]).
  String _overrideDisplay() {
    final list = entry.list;
    return detourLinkDisplay(
      entry.overrideDetour,
      directions: directions,
      folder: folderMode && list is FolderServers ? list : null,
    );
  }

  /// §252 — цепочка хопов цели по ходу пакета (или один хоп, если экран не
  /// прокинул разворот).
  String _overridePath() {
    final hops = detourPathHopsOf?.call(entry.overrideDetour);
    if (hops == null || hops.isEmpty) return _overrideDisplay();
    return hops.join(' → ');
  }

  /// Фича 565 фаза B (§74) — строка свёртки: режим и имя группы, тап —
  /// редактор.
  Widget _replaceTile(BuildContext context, ThemeData theme) {
    final r = entry.replace;
    final mode = switch (r?.mode) {
      null => '',
      ReplaceMode.manual => getLocalText.s("Manual"),
      ReplaceMode.auto => getLocalText.s("Auto"),
      ReplaceMode.both => getLocalText.s("Both"),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(getLocalText.s("Replace with a group"),
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.bold,
            )),
        const Divider(),
        ListTile(
          key: const ValueKey('source-replace-tile'),
          contentPadding: EdgeInsets.zero,
          title: Text(r == null ? getLocalText.s("Off") : r.tag),
          subtitle: Text(r == null
              ? getLocalText.s(
                  "Directions and rules see one group instead of every server")
              : mode),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final res = await openSourceReplaceEditor(
              context,
              initial: r,
              defaultTag: entry.displayName,
              // §568 / задача 570 — предупреждение о занятом имени.
              takenTags: replaceTagOwnersOf(
                sources: otherSources,
                selfId: entry.list.id,
                directions: directions,
              ),
            );
            if (res != null) await onReplaceChanged!(res.replace);
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16).withSafeBottom(context),
      children: [
        Text(getLocalText.s("Tag prefix"), style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.bold,
        )),
        const SizedBox(height: 4),
        Text(
          folderMode
              ? getLocalText.s("Prefix applied to every server tag in this folder (e.g. \"BL:\" → \"BL: Frankfurt\"). Lets a routing direction match the whole folder by regex.")
              : getLocalText.s("Prefix applied to every tag from this subscription (e.g. \"BL:\" → \"BL: Frankfurt\"). Used to distinguish servers from different subscriptions and resolve name collisions."),
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          // §393 A6 — Focus поверх поля: уход фокуса = «допечатал», момент,
          // когда каскад на Направления считать безопасно (см.
          // [onTagPrefixCommitted]).
          child: Focus(
            onFocusChange: (has) {
              if (!has) onTagPrefixCommitted?.call(entry.tagPrefix);
            },
            child: TextFormField(
              initialValue: entry.tagPrefix,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: getLocalText.s("Prefix"),
                hintText: getLocalText.s("empty = no prefix"),
                isDense: true,
              ),
              // done снимает фокус → коммит приходит одним путём (через
              // Focus выше). Свой onFieldSubmitted тут дал бы ВТОРОЙ вызов
              // на то же событие.
              textInputAction: TextInputAction.done,
              onChanged: onTagPrefixChanged,
            ),
          ),
        ),
        const SizedBox(height: 24),
        if (onReplaceChanged != null && entry.list is! UserServer) ...[
          _replaceTile(context, theme),
          const SizedBox(height: 24),
        ],
        if (hasDetour) ...[
          Text(getLocalText.s("Detour servers"), style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.bold,
          )),
          const Divider(),
          // Тернарный mode (radio): три mutually-exclusive варианта над парой
          // полей entry.{useDetourServers, overrideDetour}. Mapping:
          //   use      → useDetour=true,  override=''
          //   override → useDetour=true,  override='<tag>'
          //   none     → useDetour=false, override=''
          // register'ы (sub-options для mode=use) хранятся независимо, не
          // обнуляются при переключении mode'а — юзер вернётся в use, флаги
          // на месте.
          DpadRadioGroup<DetourMode>(
            groupValue: detourMode,
            onChanged: (m) => onSetDetourMode(m!),
            child: Column(children: [
              RadioListTile<DetourMode>(
                value: DetourMode.use,
                title: Text(folderMode
                    ? getLocalText.s("Use servers' own detours")
                    : getLocalText.s("Use subscription detour servers")),
                subtitle: Text(folderMode
                    ? getLocalText.s("Members connect through their personal detours")
                    : getLocalText.s("Nodes connect through detour servers")),
              ),
              // §096 — register-тоглы под Use (нативные детуры используются).
              if (detourMode == DetourMode.use &&
                  (hasDetourLinks ?? hasDetour))
                _registerToggles(context),
              RadioListTile<DetourMode>(
                value: DetourMode.override,
                title: Text(getLocalText.s("Add detour")),
                subtitle: Text(entry.overrideDetour.isEmpty
                    ? getLocalText.s("Append an outbound to the end of the chain")
                    : switch (entry.detourChainMode) {
                        DetourChainMode.replace => getLocalText.s(
                            "Replace existing → %s", _overrideDisplay()),
                        DetourChainMode.append => getLocalText.s(
                            "Add to all → %s", _overrideDisplay()),
                        DetourChainMode.onlyMissing => getLocalText.s(
                            "Only where missing → %s", _overrideDisplay()),
                      }),
              ),
              // Sub-tiles под «Add detour»: outbound picker + выбор режима.
              // §073/§245 — [DetourChainMode], по умолчанию append.
              if (detourMode == DetourMode.override) ...[
                Padding(
                  padding: const EdgeInsets.only(left: 24),
                  child: ListTile(
                    title: Text(getLocalText.s("Outbound")),
                    subtitle: Text(entry.overrideDetour.isEmpty
                        ? getLocalText.s("(tap to choose)")
                        : _overrideDisplay()),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onShowOverrideDetourPicker,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 24),
                  child: DpadRadioGroup<DetourChainMode>(
                    groupValue: entry.detourChainMode,
                    onChanged: (v) => onDetourChainModeChanged(v!),
                    child: Column(children: [
                      RadioListTile<DetourChainMode>(
                        value: DetourChainMode.replace,
                        title: Text(getLocalText.s("Replace existing")),
                        subtitle: Text(folderMode
                            ? getLocalText.s("Outbound → server, without existing detours")
                            : getLocalText.s("Outbound → server, without the subscription detour")),
                      ),
                      RadioListTile<DetourChainMode>(
                        value: DetourChainMode.append,
                        title: Text(getLocalText.s("Add to all")),
                        subtitle: Text(folderMode
                            ? getLocalText.s("Outbound → server, unless its own Detour server is set")
                            : getLocalText.s("Outbound → subscription detour → server")),
                      ),
                      RadioListTile<DetourChainMode>(
                        value: DetourChainMode.onlyMissing,
                        title: Text(getLocalText.s("Only where missing")),
                        subtitle: Text(folderMode
                            ? getLocalText.s("Outbound → server, if it has no detour at all")
                            : getLocalText.s("Outbound → server, if it has no detour")),
                      ),
                    ]),
                  ),
                ),
                // §096 — в режимах append и onlyMissing нативные детуры
                // подписки остаются в цепочке → register-тоглы осмысленны
                // и тут.
                if (entry.detourChainMode != DetourChainMode.replace &&
                    (hasDetourLinks ?? hasDetour))
                  _registerToggles(context),
              ],
              RadioListTile<DetourMode>(
                value: DetourMode.none,
                title: Text(getLocalText.s("Don't use detour servers")),
                subtitle: Text(getLocalText.s("Nodes connect directly, detour skipped")),
              ),
            ]),
          ),
        ] else ...[
          // §111 — у подписки нет родных detour-цепочек: полный radio
          // (Use/Add/None) вырождается — Use≡None, register-тоглы и Replace
          // неприменимы. Вместо него один пикер поверх тех же полей
          // DetourPolicy: выбор тага → useDetourServers=true + override
          // (builder: APPEND на пустой цепочке = 1-hop), None → override=''.
          Text(getLocalText.s("Detour"), style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.bold,
          )),
          const SizedBox(height: 4),
          Text(
            folderMode
                ? getLocalText.s("Servers in this folder have no detours yet. You can still route all of them through one of your servers, or set personal detours per server (tap a server on the Servers tab).")
                : getLocalText.s("This subscription has no detour servers of its own. You can still route all its nodes through one of your servers."),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.alt_route, size: 20),
            title: Text(getLocalText.s("Detour server")),
            // §730 — показывать то, что применит сборка: при APPEND и
            // use_detour_servers=false (хвост режима None из старых версий)
            // `server_list_build` снимает ссылку, узлы идут напрямую — экран
            // не должен рисовать путь через цель. Выбор в пикере ставит
            // use_detour_servers=true, и detour применяется сразу (и в тесте).
            subtitle: entry.overrideDetour.isEmpty ||
                    !(entry.useDetourServers ||
                        entry.detourChainMode == DetourChainMode.replace)
                ? Text(getLocalText.s("None — nodes connect directly"))
                // detour — ВХОДНОЙ (трафик идёт через него ПЕРВЫМ, потом в
                // ноды подписки, потом наружу). §252 — полная цепочка «как
                // пакет пойдёт»: цель → её собственный detour → … (та же
                // детализация, что у одиночного сервера в Node Settings).
                // §752 — detour снят сборкой: путь перечёркнут + «напрямую».
                : ListenableBuilder(
                    listenable: buildResults ?? const _NoListenable(),
                    builder: (context, _) => DetourPathLine(
                      path: getLocalText.s(
                          "Phone → %s → Nodes → Internet", _overridePath()),
                      directText: getLocalText.s(
                          "Not applied: the detour is unavailable, nodes connect directly."),
                      removed: overrideDetourRemoved?.call(),
                    ),
                  ),
            trailing: const Icon(Icons.chevron_right),
            onTap: onShowOverrideDetourPicker,
          ),
        ],
        // §636 — TLS: переопределение ручек «TLS Fragmentation» для всех
        // серверов источника. У одиночного сервера — на экране узла.
        if (onTlsChanged != null && entry.list is! UserServer) ...[
          const SizedBox(height: 24),
          Text(getLocalText.s("TLS"), style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.bold,
          )),
          const SizedBox(height: 4),
          Text(
            folderMode
                ? getLocalText.s("Override the global TLS settings for all servers of this folder. Not applied to servers with a detour.")
                : getLocalText.s("Override the global TLS settings for all servers of this subscription. Not applied to servers with a detour."),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const Divider(),
          TlsPolicyTiles(policy: entry.tls, onChanged: onTlsChanged!),
        ],
        if (entry.list is SubscriptionServers) ...[
          const SizedBox(height: 24),
          Text(getLocalText.s(1, "Subscription"), style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.bold,
          )),
          const Divider(),
          _buildSubscriptionInfo(context, theme),
          const SizedBox(height: 24),
          // §289 — per-subscription fetch identity (Default/Custom override).
          Text(getLocalText.s("Fetch identity"), style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.bold,
          )),
          const Divider(),
          ..._buildFetchIdentity(context, theme),
        ],
      ],
    );
  }

  /// §289 — секция Fetch identity подписки. Тумблер «Custom identity» (off =
  /// глобальная идентичность §118), при Custom — полный блок полей (UA, HWID,
  /// device-meta), читающий значения из `entry.identity`. Форма полей —
  /// зеркало глобального таба (app_settings_screen → Subscriptions).
  List<Widget> _buildFetchIdentity(BuildContext context, ThemeData theme) {
    final cs = theme.colorScheme;
    final id = entry.identity; // null = Default
    return [
      SwitchListTile(
        secondary: const Icon(Icons.badge_outlined),
        title: Text(getLocalText.s("Custom identity")),
        subtitle: Text(getLocalText.s(
            "Override global fetch identity for this subscription.")),
        value: entry.hasCustomIdentity,
        onChanged: onToggleCustomIdentity,
      ),
      if (id != null) ...[
        ListTile(
          leading: const Icon(Icons.badge_outlined),
          title: Text(getLocalText.s("Custom User-Agent")),
          subtitle: Text(
            id.userAgent.isEmpty
                ? getLocalText.s("Default · %s", resolveSubscriptionUserAgent())
                : id.userAgent,
            style: TextStyle(
              fontStyle: id.userAgent.isEmpty ? FontStyle.italic : null,
            ),
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: onEditIdentityUserAgent,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            getLocalText.s("Some panels pick the format by User-Agent. If a subscription loads but nodes fail, try another client's UA (for example Happ) — some panels send full configs only to specific apps."),
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
        ),
        SwitchListTile(
          title: Text(getLocalText.s("Send HWID")),
          subtitle: Text(getLocalText.s("Send x-hwid + device headers on every subscription fetch — for panels with HWID device limits (Remnawave). On by default.")),
          secondary: const Icon(Icons.devices_outlined),
          value: id.sendHwid,
          onChanged: onIdentitySendHwidChanged,
        ),
        if (id.sendHwid) ...[
          _editRow(
            context,
            icon: Icons.tag,
            label: 'HWID · x-hwid',
            value: id.hwid,
            monospace: true,
            onEdit: onEditIdentityHwid,
            extra: IconButton(
              icon: const Icon(Icons.refresh, size: 20),
              tooltip: getLocalText.s("Regenerate"),
              onPressed: onRegenerateIdentityHwid,
            ),
          ),
          _editRow(context,
              icon: Icons.android, label: 'x-device-os', value: id.deviceOs,
              onEdit: onEditIdentityDeviceOs),
          _editRow(context,
              icon: Icons.numbers, label: 'x-ver-os', value: id.verOs,
              onEdit: onEditIdentityVerOs),
          _editRow(context,
              icon: Icons.phone_android,
              label: 'x-device-model',
              value: id.deviceModel,
              onEdit: onEditIdentityDeviceModel),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              getLocalText.s("These headers identify your device to the panel. Defaults come from the device — override any of them (empty = device default)."),
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ],
    ];
  }

  /// §289 — строка редактируемого заголовка идентичности (зеркало `_editRow`
  /// глобального таба). `onEdit`/`extra` — nullable-колбэки родителя.
  Widget _editRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    required VoidCallback? onEdit,
    bool monospace = false,
    Widget? extra,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(label),
      subtitle: Text(
        value.isEmpty ? getLocalText.s("(empty)") : value,
        style: TextStyle(
          fontFamily: monospace ? 'monospace' : null,
          fontSize: monospace ? 12 : null,
          color: value.isEmpty
              ? Theme.of(context).colorScheme.onSurfaceVariant
              : null,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?extra,
          IconButton(
            icon: const Icon(Icons.edit_outlined, size: 20),
            tooltip: getLocalText.s("Edit"),
            onPressed: onEdit,
          ),
        ],
      ),
    );
  }

  /// §096/§026 — register-тоглы detour-серверов. Показываются когда нативные
  /// детуры в игре: режим **Use** ИЛИ **Add detour** с Add to all / Only
  /// where missing. Прячутся при Replace existing / None (нативных детуров нет — регистрировать
  /// нечего).
  /// Делают detour-сервера видимыми как ноды (selector) / в ✨auto. Флаги
  /// хранятся независимо от режима — переключение Use↔Add detour их не теряет.
  Widget _registerToggles(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 24),
        child: Column(children: [
          SwitchListTile(
            title: Text(getLocalText.s("Register detour servers")),
            subtitle: Text(getLocalText.s("Add detour servers to proxy groups (visible in node list)")),
            value: entry.registerDetourServers,
            onChanged: onRegisterDetourServersChanged,
          ),
          SwitchListTile(
            title: Text(getLocalText.s("Register detour in auto group")),
            subtitle: Text(getLocalText.s("Include detour servers in the Direction's auto group")),
            value: entry.registerDetourInAuto,
            // §670 — в `-auto` звено идёт только из селектора: без первой
            // галки второй нечего добавлять.
            onChanged: entry.registerDetourServers
                ? onRegisterDetourInAutoChanged
                : null,
          ),
        ]),
      );

  Widget _buildSubscriptionInfo(BuildContext context, ThemeData theme) {
    final list = entry.list as SubscriptionServers;
    final cs = theme.colorScheme;
    final label = statusLabel(list);
    final color = statusColor(list, cs);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // §129 — источник подписки. Клик по строке → сменить источник
        // (online URL ↔ файл). Для онлайн — copy-иконка справа (копировать URL);
        // для файла показываем имя (снапшот в кэше, сырого URL нет).
        Builder(builder: (context) {
          final isFile = isFileSubscription(list.url);
          return ListTile(
            leading: Icon(isFile ? Icons.insert_drive_file_outlined : Icons.link,
                size: 20),
            // l10n-exempt: 'URL' is locale-invariant
            title: Text(isFile ? getLocalText.s("Source: local file") : 'URL'),
            subtitle: Text(isFile ? entry.displayName : list.url,
                maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: isFile
                ? const Icon(Icons.edit, size: 18)
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.content_copy, size: 18),
                        tooltip: getLocalText.s("Copy URL"),
                        visualDensity: VisualDensity.compact,
                        onPressed: onCopyUrl,
                      ),
                      const Icon(Icons.edit, size: 18),
                    ],
                  ),
            onTap: onEditSource,
          );
        }),
        // §129/§685 — Update interval: -1 = никогда; 0 = «As subscription»
        // (серверный заголовок, без него 24 ч); >0 = раз в N часов.
        ListTile(
          leading: const Icon(Icons.sync, size: 20),
          title: Text(getLocalText.s("Update interval")),
          subtitle: Text(switch (list.updateIntervalHours) {
            < 0 => getLocalText.s("Don't auto-update (manual only)"),
            0 => asSubscriptionIntervalSubtitle(list.meta?.updateIntervalHours),
            final h => getLocalText.s("%1\$dh (auto-refresh every %2\$s)", h, intervalHuman(h)),
          }),
          trailing: const Icon(Icons.edit, size: 18),
          onTap: onShowIntervalPicker,
        ),
        // §323 — что делать после обновления подписки.
        // §338 — при включённой глобальной галке «автоперезапуск при смене
        // настроек» выбор перекрыт (всё применяется сразу) → строку скрываем.
        if (!autoReloadOnChange)
          ListTile(
            leading: const Icon(Icons.play_circle_outline, size: 20),
            title: Text(getLocalText.s("On update")),
            subtitle: Text(switch (list.onUpdateAction) {
              SubscriptionOnUpdateAction.rebuild =>
                getLocalText.s("Rebuild config — apply manually"),
              SubscriptionOnUpdateAction.reload =>
                getLocalText.s("Rebuild and reload core — brief connection drop"),
              SubscriptionOnUpdateAction.none =>
                getLocalText.s("Do nothing — apply on next rebuild"),
            }),
            trailing: const Icon(Icons.edit, size: 18),
            onTap: onShowOnUpdateActionPicker,
          ),
        ListTile(
          leading: Icon(statusIcon(list), size: 20, color: color),
          title: Text(label, style: TextStyle(color: color)),
          subtitle: Text(subscriptionStatusSubtitle(list)),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: OutlinedButton.icon(
            onPressed: onRefreshNow,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(getLocalText.s("Refresh now")),
          ),
        ),
      ],
    );
  }
}

/// §752 — пустой [Listenable] для строки пути без источника итогов сборки.
class _NoListenable implements Listenable {
  const _NoListenable();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
