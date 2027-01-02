# Persistent Storage

The complete schema of what L×Box keeps on disk between launches. This document is the source of truth for the shape of those files and for the migration history. `ARCHITECTURE.md` links here.

User state lives in `lxbox_settings.json`; the catalog of presets, vars and sections lives in the template (see [`TEMPLATE.md`](./TEMPLATE.md)).

## `lxbox_settings.json` — full tree

> **Notation**:
> - `object{N keys}` — an object with N keys
> - `list[N]` — an array of N elements; a bare `list` is variable-length
> - `<TypeName>` — the element type of an array (shown separately below)
> - a `?` after the type means the field is optional

```
lxbox_settings.json                          # SettingsStorage (Dart), the main state file
│
├─ storage_version               int           §439 — the form of the document; 1 = contract 1.0 records, 2 = auto-group modes under the core names (§773), 3 = the IP version is not forced (strategies set by the old IPv6 switch read as «not set», the resolve strategy in the `traffic-processing` record), 4 = `handshake_detour_warmup: true` in a server's JSON means «always» (removed once from older documents, where it meant «in turn»).
│                                                No key = the 2.23.2 form, migrated on the next _load()
│
├─ vars                          object          template-vars override + app feature flags
│   └─ <key>: string                           ─ e.g. log_level, dns_final, debug_token,
│                                                auto_update_subs, last_known_version, ...
│
├─ sources[]                     list          §439/§509 — sources in the user's list order
│   └─ <record>                  object          discriminator: kind (contract 1.0 record + LxBox fields)
│       ├─ kind                  "subscription"|"server"|"folder"|"chain"|"auto"
│       │                        — subscription (SubscriptionServers) —
│       ├─ id, name, enabled, url
│       ├─ tag_policy            object?       {prefix} — the separator is part of the prefix ("PR ")
│       ├─ identity              object?       §289 — per-sub fetch identity
│       ├─ update                object        {interval_hours}
│       ├─ disabled              map?          §283/§400 — {node identity: unix seconds}
│       ├─ network_nodes         map?          LxBox — Tailscale / OpenConnect nodes already decided on
│       ├─ detour                NodeLink?     {folder_id?, tag} — the shared detour of the source
│       ├─ detour_policy         object?       LxBox: the flags, only when not default
│       ├─ import_rules[], import_rules_enabled, on_update_action     LxBox (§302, §323)
│       ├─ meta, last_updated, last_update_attempt, last_update_status,
│       │  last_node_count, total_node_count, consecutive_fails       LxBox runtime
│       │                        — server (UserServer) —
│       ├─ id, tag, enabled
│       ├─ origin                object        {kind: uri|wg_ini|ovpn|json, raw} — the original text, re-parsed on load
│       ├─ detour                NodeLink?     personal detour of the server
│       ├─ detour_policy         object?       LxBox: flags, only when not default
│       ├─ tag_policy            object?       LxBox: {prefix}, only when set
│       │                        — folder (FolderServers, §234) —
│       ├─ id, name, enabled, tag_policy?, detour?
│       ├─ detour_policy?, ping_url?, ping_timeout_ms?, created_at    LxBox
│       ├─ nodes[]               list          members in UI order:
│       │   ├─ kind: server      {tag, enabled, origin, detour?}
│       │   ├─ kind: unsupported {enabled, origin, reason, detour?} — text that does not parse
│       │   ├─ kind: auto        {tag, enabled, group{group_type, members[]?, strategy, members_rule?, pool_badge?}}; members carry type: node
│       │   └─ kind: chain       a hop chain of this folder, same record as a root chain; written after the
│       │                        servers. In memory it is a SourceChain with folderId = the folder id,
│       │                        placed right after its folder in the chain order
│       │                        — chain (SourceChain, §393 C) —
│       ├─ tag, enabled
│       ├─ label                 string?       LxBox display name
│       ├─ body                  object        {type: chain, idle_timeout?, strip_evasion?, strip?, rewrite?}
│       ├─ hops[]                list          NodeLinks in packet order
│       │                        — auto at the root (LinkGroup, link groups) —
│       ├─ tag, enabled
│       └─ group                 object        {group_type: urltest, members[], strategy}; a member is
│                                              {type: node|direction|folder|subscription, folder_id?, tag?}
│
├─ rules[]                       list          §030/§439 — route rules, contract 1.0 records
│   └─ <record>                  object          discriminator: kind
│       ├─ kind                  "inline"|"srs"|"preset"
│       ├─ id, name, enabled, num?              num — §370 ordering axis
│       ├─ body                  object?       the sing-box rule (inline, srs); outbound or action: reject
│       ├─ verbatim              true?         inline only — body kept as is (the former kind json, §225)
│       ├─ refs[]                list          srs — rule-set URLs (§434)
│       ├─ update_interval_hours int?          srs — §366 TTL, only when not default
│       ├─ ref, vars             string, object?  preset — preset_id and var overrides
│       ├─ dns                   object?       §117/§256/§755 — {enabled, serverTag, forceIpv4?, blockHttps?, fixedIps?}
│       └─ resolve               object?       §247 — {only, strategy?, serverTag?, …}
│
├─ dns                           object          §044/§061/§439 — DNS records
│   ├─ servers[]                 list          {kind: user|preset|template, …}; user with a template tag = override (§117/§695)
│   └─ rules[]                   list          {kind: user|preset|srs|template, …}
│
├─ mixins[]                      list?         §704 — user inserts into the final core config, in apply order
│   └─ <Mixin>                   object          {id, name, enabled, target, op, value}
│
├─ ping_options                  object          §040
│   ├─ url                       string?       global default URL
│   ├─ timeout_ms                int?          global default timeout
│   ├─ presets[]                 list?         pre-built URL options (template-side)
│   └─ groups                    object?         per-group override
│       └─ <groupTag>            object          {url?, timeout_ms?}
│
├─ route_final                   string        override sing-box route.final
├─ enabled_groups[]              list          §125 DEPRECATED — read only by the directions[] migration. Safe debris.
├─ directions[]                  list          §125 — routing directions (template→storage). See below.
│   └─ <item>                    object
│       ├─ tag                   string        §393 — the immutable id AND the only name; any tag (auto 'vpn-N' if omitted); vpn-1 cannot be deleted
│       ├─ label                 string        §405 — the display name ('' falls back to tag); only LxBox applies it, the launcher carries it silently
│       ├─ enabled               bool          on/off (vpn-1 is always true)
│       ├─ include_direct        bool          direct-out as a selector option
│       ├─ include_block         bool          §201 — block (dropping traffic) as a selector option; default false
│       ├─ node_filter           string        a regex over the node's final tag; '' means all
│       ├─ node_filter_invert    bool          §197 — inverts node_filter (the nodes that do NOT match); default false
│       ├─ default_filter        string        a regex; the first match becomes the default; '' means none
│       ├─ include[]             list          §393 — tags of OTHER directions offered as options (only those listed ABOVE are emitted)
│       ├─ interrupt_exist_connections  bool   selector.interrupt_exist_connections
│       └─ auto                  object?       null = the checkbox is OFF; an object yields the urltest twin <tag>-auto (its tag is derived)
│           ├─ url               string        urltest test endpoint
│           ├─ interval          string        duration ("5m")
│           ├─ tolerance         int           ms, uint16 (§161 — clamp 0..65535)
│           ├─ idle_timeout      string        duration ("30m")
│           ├─ interrupt_exist_connections  bool  urltest.interrupt_exist_connections
│           ├─ mode              string        §208 — 'least_test' (default when absent) | 'round_robin' | §612 'failover'
│           └─ balancer          object{3 keys}  §208 — {pool, pool_tolerance, sticky_hash[]}
├─ directions_migrated           bool          §125/§393 — the guard for the one-shot directions migration
├─ urltest_mode_migrated         bool          §612 — the guard for the one-shot passive_check → failover migration
├─ rule_set_tags_migrated        bool          §757 — the guard for the one-shot rewrite of rule_set references to old rule set tags
├─ folder_all_auto_nodes_removed bool         782 — the guard for the one-shot removal of "all nodes" folder auto nodes
├─ masque_rejects_restored       bool         the guard for switching on again the servers that 2.27.0 switched off by mistake; device-local
├─ last_global_update            ISO-8601      LEGACY (§593) — neither written nor read; kept known for old files
├─ presets_migrated              bool          §159 — the "default presets have been seeded" guard (fresh-install seed)
├─ late_presets_seeded           List<String>  §578 — late default presets already seeded once (e.g. tailscale)
├─ interrupt_connections_on_switch  bool       LEGACY (§143 §9) — removed toggle; the startup migration moves it into directions[] and deletes it
├─ node_sort_mode                string        §100 — the chosen node sort mode ('' means the template default)
├─ node_manual_order[]           list          §100 — the manual order of node tags (for mode=manual)
├─ profiler_retention_sec        int           §044 — the profiler's live-journal window, default 600 (10 min); NOT config-significant
├─ editor_magnifier              bool          §660 — the code editor's selection magnifier, default true; NOT config-significant
├─ editor_text_size              int           §767 — the code editor's text size correction, -4..+8 logical px, default 0; NOT config-significant
├─ mixin_target_suggestions      bool          §704 — the mixin form's Target autocomplete suggestions, default true; NOT config-significant
├─ home_show_speed               bool          §800 — the home traffic bar shows speed instead of volume, default false; NOT config-significant
├─ home_filters                  object        083 — the Home node-list filters per Direction + shared toggles; device-local, NOT in the backup
├─ node_budget                   int           §714 — the app-wide node budget, default 1000 (absent key), min 1, no upper limit
├─ warp_account                  object?       §025 — the cached WARP account (see the section below)
├─ masque_account                object?       §130 — the cached MASQUE-WARP account (see the section below)
├─ tun_apps                      object        §046 — split tunneling (see the section below)
├─ vpn_mode                      object?       §119 — the inbound mode (see the section below)
└─ native_prefs                  object        §189 — a MIRROR of the Android prefs (`boxvpn_boot.*`).
    │                                            The JSON is the source of truth (disk); native is the working copy.
    ├─ auto_start                bool          default false  — auto-start the VPN at boot
    ├─ keep_on_exit              bool          default true   — §188: do not kill the tun on a swipe-kill
    ├─ background_mode           string        default "never" — never|lazy|always (Doze behaviour)
    ├─ core_logs_enabled         bool          default false  — forwarding of the sing-box logs
    ├─ allow_bypass              bool          default false  — Allow VPN bypass (§069)
    ├─ auto_redirect             bool          default false  — auto-redirect
    ├─ memory_limit              string        default "auto" — §271/§705: memory threshold on the core's runtime memory (core lx.29+)
    │                                            (auto|off|"200"|"384"|"512"|"768" MB)
    ├─ notification_stop         bool          default true   — §707: the Stop button in the VPN notification
    ├─ notification_restart      bool          default true   — §707: the Restart button
    ├─ notification_send         bool          default true   — §707: the Send button (Taildrop)
    └─ app_theme_mode            string        default "system" — §707: system|light|dark; not mirrored to Kotlin

# §439 — the 2.23.2 keys (server_lists / chains / custom_rules / dns_options) and the
# keys with no readers (excluded_nodes / preset_ids_remapped / proxy_sources /
# app_rules / enabled_rules / rule_outbounds / node_overrides / show_detour_servers /
# vars.auto_rebuild; channels / channels_migrated are renamed) are converted or
# removed by the storage migration, once. See "Storage form and migration" below.
```

Every key is described in detail in the sections below.

## Disk layout

All paths are in the app's private data directory (`/data/data/<package>/`), split into five roots: `app_flutter/`, `files/`, `no_backup/`, `cache/` and `shared_prefs/`. On a device they are unreachable without root or the Debug API (`GET /state/storage`). Exports and received Taildrop files also go outside it (the last block of the tree).

Most writers write a sibling temporary file whose name ends in `.tmp` and rename it over the target, so a reader in another process sees the old file or the new one whole. A write killed halfway can leave such a file behind; the settings orphans (`lxbox_settings.json.<n>.tmp`) are swept on the next load, and workspace copies skip `*.tmp`. The temporary files are not listed below.

```
app_flutter/                                # getApplicationDocumentsDirectory() = Context.getDir("flutter")
├── lxbox_settings.json                     # [workspace]
├── lxbox_settings.json.bak                 # [device] the previous file, written by _atomicSave
├── lxbox_settings.json.v0.bak              # [device] §439 — the original 2.23.2-form file, copied once before the migration
├── rule_sets/                              # [workspace]
│   ├── <ruleId>.srs
│   └── <ruleId>.meta.json                  # §366 sidecar
├── workspaces.json                         # §417 — the workspace manifest: current, slots, pending
├── workspaces/                             # §417 — saved workspaces, one folder per name
│   └── <name>/                             #   exactly the [workspace] entries, plus the slot's own .v0.bak
│       ├── lxbox_settings.json
│       ├── lxbox_settings.json.v0.bak      # §439 — the slot's 2.23.2-form original, copied on its first Load
│       ├── rule_sets/
│       └── sub_cache/
├── nudges_state.json                       # [device] §356; until §776 support_state.json, moved on first read
├── applog.txt                              # [device]
└── corelog.txt                             # [device]

files/                                      # Context.filesDir = Dart getApplicationSupportDirectory();
                                            #   NOT the documents dir above (§414); the core's basePath and workingPath
├── singbox_config.json                     # [device] the core config; rebuilt after a workspace load
├── singbox_config.version                  # [device] versionCode of the app that wrote the config
├── start_after_rebuild                     # [device] a background start was refused for an old-version config or a config of replaced settings
├── last_build_records.json                 # [device] the build warnings of the saved config, for a start without a rebuild
├── rule_origins.json                       # [device] the last 4 builds: core rule → Rules tab entry, for hit counters
├── pending_group_picks.json                # [device] server picks made where the core does not see them, applied by the service after the core starts
├── pending_group_picks.lock                # [device] lock of the file above, shared by the window and the service
├── last_core_stop.json                     # [device] why the VPN was stopped because the core did not come up
├── core_hang_limit_ms                      # [device] Debug API only: exact core start limit
├── bg_update.properties                    # [device] due times and pending notices of the windowless update pass
├── notification_trace.json                 # [device] re-posts of the VPN notification, for the dump
├── bg_exit_journal.json                    # [device] the last 20 deaths of the VPN process, for the dump
├── stop_stuck_goroutines.txt               # [device] goroutine dump of the last hung VPN stop (≤ 1 MB)
├── cache.db                                # [device] libbox cache_file, rebuilt by the core
├── CrashReport-lxbox.log                   # [device] written by the core: stderr of the running core process
├── crash_reports/<timestamp>/              # [device] written by the core: go.log, metadata.json, configuration.json
├── oom_reports/<timestamp>/                # [device] written by the core: metadata.json, go.log, heap profiles
├── tailscale/<name>/                       # [device] §435/§445 — tsnet state of one Tailscale node (machine/node keys, login)
│   └── taildrop/                           #   incoming Taildrop files of that node (+ the core's *.deleted marks)
├── Taildrop/                               # [device] the old shared Taildrop inbox; moved into a node's taildrop/ once, then removed
├── tailscale_state.json                    # [device] §445 — index: workspace → node key → directory name in tailscale/
└── sub_cache/                              # [workspace] HttpCache — the raw subscription bodies (§027/§129)
    ├── <url.hashCode>
    └── <url.hashCode>.headers

no_backup/                                  # Context.noBackupFilesDir — outside the Android system backup
├── allow_tailscale_ssh                     # [device] empty file: the Tailscale SSH server is allowed (SecurityFeatures, VPN process);
│                                           #   in no backup, snapshot or workspace
├── ai_chat/                                # [device] the AI chat and the L×Box chat; in no backup, snapshot or workspace
│   ├── state.json, state.json.bak          #   device token, promo code, own model with its key, permissions
│   ├── chats/<key>.json                    #   one conversation with the assistant, up to 50
│   ├── answers/                            #   answers of the steps of the open conversation
│   ├── author.json                         #   consent, draft and letters of the L×Box chat
│   └── conversation.json.old               #   the conversation of an earlier build, until the next start
└── usage_stats/                            # [device] usage statistics counters, consent and ID
    ├── sessions.log                        #   tunnel journal (written by the service)
    ├── alive                               #   heartbeat of the running tunnel (service)
    ├── events.bg                           #   daily event counters of the service process
    ├── events.ui                           #   daily event counters of the window process
    ├── state.ui                            #   last values (window)
    ├── newbie                              #   was the first window start a fresh install (window)
    ├── first_start                         #   first tunnel of a fresh install (service)
    ├── since                               #   start of counting (window)
    ├── window                              #   retention days for the service; only while sending is on
    ├── share.json                          #   consent, random ID, send marks (window)
    └── sub_formats.json                    #   response kind per subscription ID (window)

cache/                                      # Context.cacheDir = Dart getTemporaryDirectory(); the system may clear it
├── core-tmp/                               # [device] the core's tempPath
├── bg-xfer/xfer-*.bin                      # [device] large call arguments and replies between the two processes
├── taildrop-save/<uuid>                    # [device] a Taildrop file on its way to the user's folder
├── share_plus/                             # [device] the share plugin's copy of the files being shared
└── <share and export files>                # [device] lxbox-dump-<ts>.json, profiles, lxbox_config.json, exports

shared_prefs/                               # Android SharedPreferences: boxvpn_boot, lxbox_native_cache,
                                            #   lxbox_automation (Kotlin) and FlutterSharedPreferences —
                                            #   see "SharedPreferences (Android)" below

Outside the app directory:
Downloads/ (MediaStore, Android 10+)        # a backup or rules export saved to Downloads; a received Taildrop file
                                            #   (saved by the user, or by autosave of the node)
<a place the user picks>                    # the system "Save as" dialog: a backup or rules export;
                                            #   a received Taildrop file on Android 7–9
```

`[workspace]` — part of a saved workspace (§417): copied into `workspaces/<name>/` on Save as and back on Load; the set is `WorkspaceStore.kSlotEntries`. `[device]` — stays with the device, never copied.

**Backups.** "Backup" in the table ("the app backup", "a backup", "the backup") means the backup file of the Backup screen and of the Debug API (`/backup/export`), not the Android system backup. For the system backup, none of the app's manifests sets `android:allowBackup`, `android:fullBackupContent` or `android:dataExtractionRules`, so the documented Android default applies: system backup and device-to-device transfer are allowed, and by default they leave out only `cache/` and `no_backup/` (plus the platform's code cache).

| File / directory | Written by | What is inside | Spec |
|---|---|---|---|
| `last_core_stop.json` | `LastCoreStop` (Kotlin, VPN process) | Why the VPN was stopped because the core did not come up (start or restart refused): `message` (the notification text), `core` (the raw core reply), `at` (ms). Deleted on the next successful start; the window shows it on top of the main screen when opened later. Not in the backup. | — |
| `core_hang_limit_ms` | `CoreHangLimits` (Kotlin, VPN process) | Debug API only (`POST /action/set-core-hang-limit`): an exact limit (ms) for the core to come up on start and on restart instead of the formula. Absent normally; `ms=0` deletes it. Not in the backup. | — |
| `workspaces.json` | `WorkspaceStore` (Dart) | The workspace manifest: `current` (the name of the workspace on the working paths), `slots[]` (`name`, `saved_at`), `pending` (a journal of an unfinished load — replayed on the next start; `scene_saved: true` once the working files are saved into `current`, so the replay does not copy them again). Absent until the first Save as. | [§417] |
| `workspaces/<name>/` | `WorkspaceStore` (Dart) | A saved workspace: a copy of `lxbox_settings.json`, `rule_sets/` and `sub_cache/`. Not `singbox_config.json` (rebuilt after a load) and not `cache.db` (open under a running core; the core rebuilds it). | [§417] |
| `lxbox_settings.json` | `SettingsStorage` (Dart) | App settings, vars, sources, rules, DNS, ping. **The main subject of this document.** | — |
| `lxbox_settings.json.v0.bak` | `SettingsStorage` (Dart) | §439 — the bytes of the 2.23.2-form file as they were before the storage migration. Written once (never overwritten), kept while the app is installed, not part of a workspace or a backup. `GET /backup/export?include=storage&from=v0_bak` returns it for downgrade tests. | [§439] |
| `singbox_config.json` | `ConfigFile` (Kotlin, window process; the VPN process reads it through `ConfigManager`) | The final sing-box JSON fed to libbox. Written on every config save (a build in the window or in the windowless update pass, import, the config editor, Debug API) through `singbox_config.json.tmp` and a rename; `experimental.clash_api` is stripped on write and on read. Not part of a workspace or the app backup. Lives in native `Context.filesDir` (`files/`), not in the documents dir — Dart reaches it via `BoxVpnClient.getFilesDir()` (§316/§414). | [§414] |
| `singbox_config.version` | `ConfigFile` (Kotlin, with every config write) | The `versionCode` of the app that wrote `singbox_config.json`, as text. Rewritten with every config write; a failed write keeps the old mark (one extra rebuild). A config without the mark, or with another `versionCode`, counts as written by another app version: the window's start check counts it as dirty and rebuilds it; a background start (boot, Quick Settings tile, Intent API) does not start the core, stops with a message and writes `start_after_rebuild`; the windowless update pass does not run and waits for the window. Not part of a workspace or the app backup. | — |
| `start_after_rebuild` | `ConfigFile` (Kotlin, VPN process) | The text `1`: a background start was refused because the config came from another app version, or was built from settings that were then replaced (a Workspaces slot load, a backup restore or import; see `pending_group_picks.json`). The window takes it when it next opens (the file is deleted as it is read), rebuilds the config and brings the VPN up itself. Any successful VPN start deletes it too. Not part of a workspace or the app backup. | — |
| `rule_origins.json` | `RuleOriginsStore` (Dart) | `{"builds": [{"sha": <fingerprint of the route and DNS rules of a built config>, "origins": <config rule → Rules tab entry>}]}`, the newest first, at most 4 builds: a build shown without saving does not wipe the map of the saved config. Written after every build. Read by the Rules tab to lay out the core's rule hit counters: the map whose fingerprint matches the saved config; none (built before the map existed or edited by hand) — no counters. Not part of a workspace or the app backup. | — |
| `last_build_records.json` | `BuildRecordsStore` (Dart) | The records of the last build that the screens read: the build warnings by config tag (⚠ on server rows), the codes addressed to a whole source (the «⚠ N» badge of a subscription or folder) the config tag → node map (`nodes`) and the config tag → auto-select group map (`groups`: pool badges, remembering a manual group pick) as references (source `id`, position in the source, chain hop depth, the node's tag, the config tag when it is not the plain prefixed one). Also `format` (2; a format 1 file, without `groups`, is dropped), `app` (version+build), `workspace` (the current slot name) and `config_sha256` (SHA-256 of the saved config text). Rewritten on every save of a config that came out of the last build (window and the windowless update pass); a build without warnings writes an empty set; a save of any other text (import, editor, Debug API) deletes the file. Read once on a cold start that does not rebuild: a different config hash, format, app version or slot, a corrupt file or a config locked through the Debug API — no records, silently; a warning whose code the contract registry does not know is dropped alone; a node reference that no longer matches is skipped. Not part of a workspace or a backup; removed only with the app data. | — |
| `pending_group_picks.json` | `PendingGroupPicks` (Dart, writes) · `PendingGroupPicks.kt` (`:bg`, applies) | `{"format": 1, "config_sha256": <SHA-256 of the config the members refer to>, "workspace": <slot>, "picks": {group config tag: member config tag}, "settings_replaced": <SHA-256 of the config on disk when the settings were replaced>}` (the last key only while a seed is due; older files hold `true`). A server picked where the core does not see it: a manual group's node screen with the VPN off; «Selected server» in a folder group's editor and a direction's «default server» filter (screen or Debug API), with the VPN on or off. The core takes a selector's member from `cache.db` before the config `default`, and only a pick in a running core writes `cache.db`. An empty member is known after the next build; it is also written empty when the disk config is not the last build's text (no matching `last_build_records.json`) or is locked in the Debug API. **Writes** the window: the pick, under the hash of the config on disk; before every save of a built config (window or windowless update pass, after the queued edits), a recompute of every pair from that text's `default`. A missing selector, no `default`, the `-auto` twin or `block` drop the pair. A save of any other text drops the pairs; a build in another slot clears them. A slot load or a backup restore or import drops the pairs and sets `settings_replaced`: the next build save puts a pair for every manual group of that build with a pick stored in the settings (not directions, not auto groups), resolved from `default` like any pair, and removes the key; the key survives a save of a non-build text. While the key is set and the config on disk still has that hash (or the key has no hash), the config counts as built from the replaced settings: the window's start check counts it as dirty; a background start (boot, Quick Settings tile, Intent API) does not start the core, stops with «Settings were replaced. Open the app once — the VPN starts then» and writes `start_after_rebuild`; a window Start that could not rebuild does not start either. A config locked in the Debug API is started from the window anyway, and the key's value becomes `locked-config` (matches no config; the seed still waits for a build); lifting the lock turns it back into an empty value (stale until a build). A tap on the already marked member of a manual group with the VPN off also writes a pair. **Applies** the VPN service after the core starts and after a reload, with or without the window. The config hash must match. The core is called without the lock. Per pair: the core already on the member — dropped; group or member gone, or not a selector — dropped; otherwise `selectOutbound`, dropped when accepted, kept when refused. Only pairs unchanged since the read are removed. The window calls the same function as a fallback when a core session starts; that pass keeps pairs whose group or member is missing, since the core may still run an older config. **Drops** a pick in the running core (node screen, main screen, the assistant). File changes go under the fcntl lock `pending_group_picks.lock` (read again, temporary file, rename). An empty set deletes the file unless `settings_replaced` is set (the service keeps the key and does nothing with it). Not part of a workspace or a backup. | — |
| `tailscale/<name>/` | the core (tsnet) | The state directory of one Tailscale node: `tailscaled.state` (machine and node keys, login), logs, `taildrop/` (the node's incoming Taildrop files, see below). Created by the core on the node's first start; the path comes from `state_directory`, which the build sets from `tailscale_state.json`. Deleted with the node (while the core is stopped) and when no workspace references it. Not part of a workspace copy or a backup. | [§435], [§445] |
| `tailscale_state.json` | `TailscaleStateStore` (Dart) | The index of Tailscale state directories: `slots` (workspace name → node key → directory name; the key is the server `id`, or the folder/subscription `id` + the raw tag; an endpoint reached through a node's `detour` adds `>` + the link tags), `legacy` (directories found when the index was created, kept while a workspace has no records), `explicit` (directories under `tailscale/` ever set by a node's own `state_directory`; never deleted, also after the node is removed). Renaming or moving a node rewrites the key, the directory name never changes. Save as copies a workspace's records, Delete drops them. Not part of a workspace copy or a backup. | [§445] |
| `tailscale/<name>/taildrop/` | the core (tsnet) · `Taildrop` (Kotlin, VPN process) | The incoming Taildrop files of one Tailscale node; the build sets the node's `taildrop_directory` to `<state_directory>/taildrop` unless the node sets its own (not written into the stored node). `*.partial` — a file still arriving, `<name>.deleted` — the core's deletion mark. A file leaves the inbox when it is saved (Downloads or a place the user picks) or deleted; with the node's autosave on, ready files go to Downloads before the core starts. Goes with the node's state directory. | — |
| `Taildrop/` | the core (before per-node inboxes) | The old shared inbox of all nodes. Before the core starts, the service moves its files (not `*.partial` or deletion marks) once into the inbox of the first Tailscale node of the config and removes the folder; its absence means the move is done. | — |
| `bg_update.properties` | `BackgroundUpdate` (Kotlin, window process) | Java properties of the windowless update pass, outside the settings (a write there would move the settings mtime and go into the backup): `next_due_at_ms` (when subscriptions are due; the "when" rule lives in Dart, which writes only this number), `notice_servers` / `notice_rule_sets` (what the pass updated, shown by the window and removed when taken), `rule_sets_attempt_ms` (the last rule-set update attempt), `usage_due_at_ms` / `usage_needs_tunnel` / `usage_not_roaming` (when usage statistics are due, whether sending needs the tunnel up, whether it waits for a network that is not roaming). The VPN process only reads it. Not part of a workspace or the app backup. | — |
| `notification_trace.json` | `NotificationTrace` (Kotlin, VPN process) | Re-posts of the VPN notification: `last` and `last_missing` (time, reason, whether it was present before, channel state), `counters` per reason, `since_ms`. Read into the support dump; survives the death of the VPN process. Never deleted, removed only with the app data. Not part of a workspace or the app backup. | — |
| `bg_exit_journal.json` | `ExitMarks` (Kotlin, VPN process, at its start) | A JSON array of the last 20 deaths of the VPN process that were not its own exit (the system keeps only 16 records per app, and closing the window pushes them out): time, pid, reason, status, description. New crashes found here are also counted by usage statistics. Read into the support dump. Not part of a workspace or the app backup. | — |
| `stop_stuck_goroutines.txt` | `StopTrace` (Kotlin, VPN process) | A first line with the date it was written and the app and core versions, the trace of the last VPN stop that hung on a step, plus the core's goroutine dump, cut at 1 MB. Overwritten by the next hang, never deleted. The support dump carries it as `stop_stuck_goroutines`. Not part of a workspace or the app backup. | — |
| `CrashReport-lxbox.log` | the core (`crashReportSource = "lxbox"`) | The stderr of the running core process. Empty after a clean run; non-empty means the previous run crashed: before the next core setup the VPN process deletes `cache.db` and clears `cache/core-tmp/`, then the core moves the report into `crash_reports/` and starts a new empty file. Not part of a workspace or the app backup. | — |
| `crash_reports/<timestamp>/` | the core | One core crash: `go.log` (the trace), `metadata.json` (core and Go versions, crash time), `configuration.json` (the config at the moment of the crash). The window keeps the 10 newest at its start and deletes the rest; it shows them in Debug and in the "core crashed" banner. Not part of a workspace or the app backup. | — |
| `oom_reports/<timestamp>/` | the core (oom-killer) | One memory snapshot taken when the core's oom-killer fired: `metadata.json` (memory stats), `go.log` and heap profiles (≈ 750 KB in all). The window keeps the 5 newest at its start and deletes the rest. Not part of a workspace or the app backup. | — |
| `no_backup/usage_stats/` | `UsageJournal` / `UsageEvents` (Kotlin) · `lib/services/usage_stats/` (Dart) | Usage statistics: what is counted and sent is described in [Usage statistics](spec/features/034-USAGE_STATISTICS/FEATURE.md). Every file has one writer. `sessions.log` — tunnel journal lines `s` / `e` / `c` (start, stop, a session cut at the retention window) and `W` / `M` / `O` / `N` (network kind: Wi-Fi, mobile, other, none), each with wall and elapsed ms (service). `alive` — one line rewritten every minute while the tunnel is up, so a killed process loses at most a minute (service). `events.bg` / `events.ui` — lines `<day> <dictionary number> <count>` of the service and of the window process. `state.ui` — lines `<key> <number>`, the last values (window). `newbie` — `1` if the first window start was a fresh install, written once (window). `first_start` — `<wall_ms> <install_ms>` of a newbie's first tunnel, or `-`, written once (service). `since` — the start of counting, written once (window). `window` — the number of days the service keeps the journal (30); exists only while sending is on, otherwise 2 days are kept. `share.json` — consent switches, the random ID and its date, send marks and the last result (window). `sub_formats.json` — subscription ID → response kind, only for existing subscriptions (window). Holds no addresses, names or error texts. Not part of a workspace, the app backup or the support dump; outside the Android system backup. | [Usage statistics](spec/features/034-USAGE_STATISTICS/FEATURE.md) |
| `cache/core-tmp/` | the core (`tempPath`) | The core's temporary directory. Cleared (the directory kept) together with deleting `cache.db` when the previous core run crashed. | — |
| `cache/bg-xfer/xfer-*.bin` | `BgControlProvider` (Kotlin, both processes) | A call argument or reply between the window and the VPN process larger than 256 KB (the Binder limit is ~1 MB): a config to check or format (may hold node keys), a profile. Deleted right after it is read; leftovers older than 10 minutes are swept at each process start. | — |
| `cache/taildrop-save/<uuid>` | `Taildrop` (Kotlin, VPN process) | A received Taildrop file downloaded from the core before it is copied to Downloads or to the place the user picked. Deleted when the save ends, success or not. | — |
| `cache/<share and export files>` | Dart (screens and services) | Files written for "Share" and for the support pack: `lxbox-dump-<ts>.json` (the support dump), pprof profiles and `goroutines-<ts>.txt` / `cpu-<ts>.pb` (Debug → profiling), `lxbox_config.json` (config screen), the backup, rules and node `.conf` exports. The app does not delete them; the system may clear `cache/`. On every "Share" the `share_plus` plugin copies the files into `cache/share_plus/` and empties that folder at the next share. | — |
| Downloads (MediaStore) | `MainActivity` · `Taildrop` (Kotlin) | Android 10+, no storage permission: a backup or rules export saved to Downloads, a received Taildrop file (saved by the user or by the node's autosave). A taken name gets a ` (1)` suffix. Outside the app's data. | — |
| A place the user picks | the system "Save as" dialog | A backup or rules export; a received Taildrop file on Android 7–9. Outside the app's data. | — |
| `sub_cache/<url.hashCode>` + `.headers` | `HttpCache` (Dart) | The raw body and headers of a subscription, for the offline rehydrate at startup. **The only persisted source of subscription nodes** — `nodes` is not stored, it is re-parsed from here on every launch. Lives in native `files/` (Dart App Support), not in the documents dir. | [§027], [§129] |
| `rule_sets/<ruleId>.srs` + `.meta.json` | `RuleSetDownloader` (Dart) | A cache of binary `.srs` rule-set files plus the §366 sidecar (`lastUpdated`, `etag`, `lastError`). The config references them by absolute path; the core never downloads them itself. | [§011] |
| `applog.txt` | `AppLog` (Dart) | The app-side warn/error log, JSON lines, a ring buffer of 200 lines / 64 KB. | [§038], [§043][043-applog] |
| `corelog.txt` | `AppLog` (Dart) | The sing-box warn/error log. Lines arrive from Kotlin over `EventChannel lxbox/coreLog` (`BoxService.coreLogDrainer`, in `List<String>` batches); `ClashLogPump` (a legacy name — NOT the Clash API, which was removed in §122) receives them and `AppLog.add(source: core)` writes them here through the same ring-buffer mechanism as `applog.txt`. TRACE and DEBUG are filtered out on the native side. 200 lines / 64 KB. | [§043][043-applog] |
| Android `SharedPreferences` | Kotlin (`BootReceiver`, `NativeCache`, `AutomationCache`); Flutter's file is only read once | Mirrors of settings for the moments without Dart, Kotlin's own run state, the automation cache. See the [“SharedPreferences”](#sharedpreferences-android) section below. | — |

---

## `lxbox_settings.json` — top-level

```jsonc
{
  "storage_version":    4,         // §439/§773 — the form of the document (no key = the 2.23.2 form)
  "vars":               { … },     // Map<String,String>
  "sources":            [ … ],     // §439 — subscription / server / folder records, then chain records
  "rules":              [ … ],     // §439 — route rule records: inline / srs / preset
  "dns":                { … },     // §439 — {servers[], rules[]} records
  "mixins":             [ … ],     // §704 — user inserts into the final core config (config-significant)
  "ping_options":       { … },
  "route_final":        "<tag>",   // override route.final
  "enabled_groups":     [ … ],     // §125 DEPRECATED (read only by the directions[] migration)
  "directions":         [ … ],     // §125 — routing directions (template→storage)
  "directions_migrated": true,     // §125/§393 — the guard for the one-shot directions migration
  "urltest_mode_migrated": true,   // §612 — the guard for the passive_check → failover migration
  "rule_set_tags_migrated": true,  // §757 — the guard for the rule_set tag references rewrite
  "last_global_update": "ISO-8601",// LEGACY (§593) — present only in old files
  "presets_migrated":   true,      // §159 — the "defaults seeded" guard (fresh-install seed)
  "late_presets_seeded": [ "tailscale" ], // §578 — late default presets seeded once
  "node_sort_mode":     "",        // §100
  "node_manual_order":  [ … ],     // §100
  "profiler_retention_sec": 600,   // §044 — the profiler's live-journal window (NOT config-significant)
  "editor_magnifier":   true,      // §660 — the code editor's selection magnifier (NOT config-significant)
  "editor_text_size":   0,         // §767 — the code editor's text size correction (NOT config-significant)
  "mixin_target_suggestions": true, // §704 — the mixin form's Target suggestions (NOT config-significant)
  "home_show_speed":    false,     // §800 — home traffic bar: speed (true) or volume (NOT config-significant)
  "node_budget":        1000,      // §714 — app-wide node budget; absent = 1000
  "warp_account":       { … },     // §025 — the cached WARP account (secrets)
  "masque_account":     { … },     // §130 — the cached MASQUE-WARP account (secrets)
  "tun_apps":           { … },     // §046 — split-tunneling
  "vpn_mode":           { … },     // §119 — the inbound mode
  "native_prefs":       { … }      // §189 — a mirror of boxvpn_boot.* (the JSON is the truth)
}
```

The in-memory cache is `SettingsStorage._cache` (lazily loaded). Writes are atomic through `JsonEncoder.withIndent('  ')`. §159 — on `_save()` nothing is removed: the input filter is the allowlist on backup import, and the only conversion of old keys is the storage migration inside `_load()` (§439, next section).

The per-key specs and shapes are in the sections below.

---

## Storage form and migration (§439)

`lxbox_settings.json` keeps node sources, chains, route rules and DNS records as
**contract 1.0 records** — the same records the LX Backup 1.0 file carries
(`contract/docs/ONE_NAMESPACE.md` §1, `BACKUP.md` §2). A record is the contract's
fields plus LxBox fields next to them (`import_rules`, `detour_policy`, `ping_url`,
`label`, `verbatim`, …). One codec reads and writes them for storage, the LX Backup,
the rules file and the Debug API: `lib/models/codec/` (`source_record.dart`,
`chain_record.dart`, `rule_record.dart`, `dns_record.dart`, `auto_group_record.dart`,
`node_link_record.dart`; `lib/models/record_codec.dart` re-exports them). The key
names live in `lib/services/settings_storage_keys.dart`.

Layers (§439 §2.5): the file layer (`settings_storage.dart`, `storage_migration/`)
reads and writes the document; the codec maps model ↔ record and is tolerant on
read; models are immutable values; repositories (`settings_storage/<entity>.dart`)
give typed get/save per entity and keep the invariants between records (the rule
axis, DNS references, the node-link registry); everything above — the builder,
screens, backup, Debug API — works on models only.

**LX Backup 1.0 is a slice of these records** (`lib/services/lx_backup_slice.dart`, one
table per record key). Contract fields travel. LxBox fields that are user settings
travel too: contract 1.0.1 declares them in `BACKUP.md` §2 "LxBox-side fields"
(`detour_policy`, `import_rules`, `import_rules_enabled`, `on_update_action` of a
subscription; `detour_policy`, `tag_policy` of a server; `detour_policy`, `ping_url`,
`ping_timeout_ms` of a folder; `label` of a chain; `group.members_rule`,
`group.pool_badge` of an auto node; `update_interval_hours` of an srs rule; `verbatim`;
`description` and `vars` of a DNS server). The launcher ignores them silently; the
LxBox import applies them, and a file without such a field does not reset the value of
a matching record. Runtime (`meta`, `last_*`, `consecutive_fails` of a subscription,
`created_at` of a folder, the node cache) is cut silently. Named losses
(`backup_local_only_dropped`) are left for a DNS rule of `kind: srs` and a JSON rule
whose text never parsed (`verbatim` without `body`); `kind: template` DNS rules are not
written. A key missing from the table is cut and named, so a new codec field
cannot leave or get lost silently.

### What changed against the 2.23.2 form

| 2.23.2 | 2.23.3 |
|---|---|
| `server_lists[]` with `type: subscription\|user\|folder` | `sources[]` with `kind: subscription\|server\|folder` |
| `chains[]` with `order` | `kind: chain` records at the tail of `sources[]`; the place is the record index |
| `custom_rules[]`, matchers in camelCase (`domainSuffixes`, `srsUrl`, `presetId`, `varsValues`) | `rules[]`, `body` with sing-box keys, `refs[]`, `ref`, `vars` |
| rule `kind: json` with the text in `json` | `kind: inline` + `verbatim: true`, the object in `body`; a JSON array of several objects stays one record with the array in `body` |
| `dns_options{servers[], rules[], rules_json}` | `dns{servers[], rules[]}`; `rules_json` removed |
| DNS `kind: inline` with `rule` / `varValues` / preset `tag` | `kind: user` with `body` / `vars` / preset `ref: "<preset_id>:<tag>"` |
| `tag_prefix: "PR"` | `tag_policy: {prefix: "PR "}` — one trailing space added on write, exactly one removed on read |
| `raw_body` string of a server, `raw` of a folder member | `origin{kind: uri\|wg_ini\|ovpn\|json, raw}` plus `tag` of the parsed node |
| `members[]` of a folder | `nodes[]` with `kind: server\|unsupported\|auto` |
| folder member `raw: "autogroup://…"` | `kind: auto` record with `group{group_type: urltest, members[], strategy}` |
| `disabled_hashes{identity: ISO-8601}` | `disabled{identity: unix seconds}` |
| `detour_policy.override_detour`, member `detour`, chain `hops[]` — final config tags as strings | `detour` / `hops[]` as NodeLinks `{folder_id?, tag}` |
| — | `storage_version: 1` |

Not written any more: `name` of a server (empty since §243), `origin` of a server
(`paste|file|qr|manual`, write-only diagnostics), `created_at` of a server.

### Migration in `_load()`

The marker is `storage_version`. A document without it, or with any of the 2.23.2
keys (`server_lists`, `chains`, `custom_rules`, `dns_options`), or with a folder
member `autogroup://…` (early 2.23.3 builds), is migrated inside `_load()`
(`settings_storage/io.dart`) right after the main file or `.bak` is parsed. App
start, a workspace load (`clearCache` → `_load`) and tests all pass through it.

1. `presetIdByDnsServerTag` from the template; a template load error does not stop
   the migration — preset DNS servers get `ref` = tag.
2. `migrateStorageDoc` (`storage_migration/migrate_storage.dart`, a pure function):
   the frozen 2.23.2 readers (`legacy_form_v0.dart`) → models → the record codec;
   node references → NodeLinks (`migrate_node_links.dart`, below); `autogroup://`
   members → `kind: auto` records (`migrateAutogroupMembers`); keys with no readers
   removed; `channels`/`channels_migrated` renamed to `directions`/`directions_migrated`
   when the new names are absent; auto-group modes renamed to form 2; the IP
   version step of form 3 (`ip_version_not_forced.dart`: `prefer_ipv4`, and
   `ipv4_only` with `ipv6_enabled` false or absent, become «not set» for
   `dns_strategy` and the root `resolve_strategy`; `ipv6_enabled` false is
   removed; a surviving root `resolve_strategy` moves into the `vars` of the
   `traffic-processing` record); the warm-up step of form 4 (`warmup_true_to_auto.dart`:
   `handshake_detour_warmup: true` leaves the JSON of every server and folder member,
   `false` stays); `storage_version: 4`. The steps are decided by the
   document's version, so a form-2 document (also a Workspaces slot, the
   `storage` block of the internal backup, the body of Debug `POST
   /backup/import`) gets only the steps after its form.
3. A copy of the original bytes goes to `lxbox_settings.json.v0.bak` — only when there
   is no copy yet (tmp + rename; the first original is never overwritten).
4. The new document is written by `_atomicSave` (§072); `.bak` then holds the old file.
5. One info line in AppLog; losses (unreadable records, unreadable json rules,
   non-numeric ports, DNS shapes older than §044) as a warning with names.

`configDirty` is not raised, except for renamed auto-group modes (form 2, below): the
migration does not change `config.json`. The golden
tests (`test/storage_migration/golden_config_test.dart`) build the config from two
2.23.2 fixtures before and after the migration and compare bytes.

| Crash | On disk | Next start |
|---|---|---|
| before step 3 | old file | migrates again |
| between 3 and 4 | old file + `.v0.bak` | migrates again, the copy is kept |
| inside the rename of step 4 | old or new file | migrates again, or nothing |
| after step 4 | new file, `.bak` = old file | nothing; a broken main file restores `.bak` of the old form and migrates it |

Idempotent: a document with the current `storage_version` and no legacy keys is not
touched.

**Form 2 — auto-group modes (§773).** The `mode` of an auto group
(`directions[].auto`, `sources[].replace.auto`, `sources[].nodes[kind=auto].group.strategy`)
is `fastest | balancer | hold | failover`; `fastest` is the default and is stored as a missing key (an explicit `fastest` is read). In form 1 it was
`least_test | round_robin | failover`, where `failover` meant hold. Since `failover`
changed meaning, a document is translated by its version, not by the value: below 2
(or no version) `least_test` → key removed (fastest), `round_robin → balancer`, `failover → hold`;
an unknown value and a missing `mode` stay as they are. The same step runs for the
`storage` block of the internal backup, the Debug `POST /backup/import` body and
workspace slots (they all go through `migrateStorageDoc`). LX Backup files with
`lx_backup` ≤ 3 get the same translation before parsing; the app writes `lx_backup: 4`.
When the on-disk migration translates at least one group, `configDirty` is raised: the
config of the previous build carries `mode: failover` for hold, which core lx.40 reads
as the ordered mode.
A document with both the version and 2.23.2 keys (2.23.2 installed over 2.23.3 data
with `adb install -r -d`) keeps its `sources`/`rules`/`dns` records and drops the
2.23.2 keys with a warning. A version higher than known is read as the current form,
unknown top-level keys are kept, an error goes to AppLog.

**Node references (`migrate_node_links.dart`).** Resolved against the state before
the migration: a detour inside a folder onto the tag of an enabled member becomes a
pair `{folder_id, tag}`; otherwise the final tag is looked up in a dictionary built
by the same node assembly as the builder (prefixes, unique tags, subscription nodes
from `sub_cache`); outside the dictionary the "prefix + tag" form is matched across
containers when exactly one candidate exists. Targets on disabled sources (a disabled
server, a member of a disabled folder, a node of a disabled subscription) are looked up
by the tags the build would give them once enabled, so they are not dangling.
Directions, `direct-out`, template service tags and chains stay root `{tag}`. Not found
or ambiguous — root `{tag}` with a warning. A member's detour onto a neighbour written
with the folder prefix (`EU de-1`, a hand edit) and the bare tag the 2.23.2 UI wrote
(`de-1`) become the same pair; 2.23.2 did not count the prefixed form as a folder chain
link (§239), so after the migration the neighbour leaves Direction groups by the
folder's register flags (an accepted config difference, §439 §6.6). A personal detour
onto the node itself and the edge that closed a ring inside a folder (2.23.2 did not
emit them) are removed with a warning.

**Autogroup members.** `RuleMembers` are kept; explicit members keyed by
`protocol|server|port|credential` become pairs by the nodes of the same folder (among
namesakes by key — the single enabled one). A key without a node, an ambiguous key, a
node without a tag or with a namesake tag, unreadable group text — warning, the
member is removed.

### Workspaces (§417)

A slot keeps its own copy of `lxbox_settings.json`. On Load, before the slot is copied
onto the scene, `WorkspaceStore` copies a slot file without `storage_version` to
`workspaces/<name>/lxbox_settings.json.v0.bak` (only when there is no copy); the scene
then migrates in `_load()`. The copy is not in `kSlotEntries` and never reaches the
scene. Sleeping slots are not migrated until loaded; Save as writes the new form.

### Inputs of the old form

| Input | Behaviour |
|---|---|
| `lxbox_settings.json` on disk | migration in `_load()` |
| a workspace slot | migration on Load plus a `.v0.bak` copy in the slot folder |
| internal backup (`app: lxbox`, `kind: backup`) from 2.23.2 or older | `BackupService` migrates the `storage` block before the category filter; the preview counts the migrated block |
| Debug `POST /backup/import` with a `storage` block without `storage_version` | migrated; `applied.migrated: true` and `applied.migration {info, warnings}` in the response; node references use the same dictionary as `_load()` (below the table) |
| LX Backup `lx_backup: 1` (0.x) | the legacy 0.x decoder, as before |
| rules file `kind: rules`, `format: 1` (§396) | the frozen readers of `legacy_form_v0.dart`; export writes `format: 2` |
| Debug `PUT /settings/dns_options/servers` and `/rules` | records only; the 2.23.2 kind refs and the pre-§043 full body → 400 with a sample record |

The internal backup restore, `POST /backup/import` and `replaceRaw` migrate node
references with the same dictionary as `_load()`: subscription bodies come from
`sub_cache` (`SettingsStorage.subscriptionBodiesForMigration`). Without them a chain
position on a subscription node stayed a root link, and the chain dropped out of the
config.

### Downgrade to 2.23.2

Android does not install a lower versionCode over an installed app, and uninstalling
removes the app data together with `.v0.bak`. For a user a downgrade is a clean
2.23.2 plus a restore from a file.

| Scenario | Result |
|---|---|
| clean 2.23.2 + internal backup made on 2.23.2 or older | restores as before |
| clean 2.23.2 + internal backup made on 2.23.3 | the 2.23.2 allowlist drops `sources`, `rules`, `dns`, `storage_version`: no sources, chains, rules or DNS records; directions, `vars`, WARP accounts and modes survive |
| clean 2.23.2 + LX Backup 1.0 or rules file `format: 2` | refused as newer than supported |
| 2.23.2 over 2.23.3 data (`adb install -r -d`) | empty source list, no rules, DNS re-seeded from the template; 2.23.2 leaves the 2.23.3 keys in the file. Back on 2.23.3 the document has both the version and 2.23.2 keys: the 2.23.2 keys are dropped, the records stay |

For test benches: `GET /backup/export?include=storage&from=v0_bak` returns `.v0.bak`
(the state at migration) in the internal backup envelope, which 2.23.2 accepts through
`POST /backup/import`. There is no UI button for it.

---

## `vars` — template-vars + app flags

A flat `Map<String, String>` (values are stringified on read). It serves both **template substitution** (any `@name` in `wizard_template.json` is filled in from here) and app feature flags — the two live in the same map.

§643 (contract 1.1.119, D-132): a template var with `wizard_ui: "internal"` is never stored — neither here nor in a preset rule's `vars`; the writer drops the key silently and the build ignores a stored value (the base is `default_value`). A `text_list` var with `unique: true` is stored without duplicate lines.

### Known keys

| Key | Default | Spec | What it does |
|---|---|---|---|
| `auto_update_subs` | `'true'` | [§027] | The global gate for auto-refreshing subscriptions. Manual refresh always works. |
| `auto_update_disabled_subs` | `'false'` | §337 | Also refresh disabled subscriptions, so their node snapshot does not go stale. It lives inside `auto_update_subs` and does not override `updateIntervalHours`. |
| `auto_reload_on_change` | `'false'` | §338 | Restart the VPN automatically on any config change, so no banner is left behind. It overrides the per-subscription `on_update_action`. |
| `auto_check_updates` | `'false'` | [§036], §395 | Polls GitHub Releases at startup. Off until the first-run prompt is answered — an unprompted request is the `Tracking` anti-feature under F-Droid's rules. |
| `last_update_check_at` | `''` | [§036] | The last polling timestamp, as UTC ISO-8601. |
| `last_known_version` | `''` | [§036] | The cached latest tag. |
| `home_direction` | `''` | task 724 | The tag of the Direction picked last on the home screen. Restored at launch if such a Direction exists, otherwise the first one is shown. Does not go into the core config. |
| `dismissed_update_version` | `''` | [§036], §390 | The tag the user dismissed with **Ignore** — the snackbar is not shown for it again. |
| `shown_crash_stamp` | `''` | §316 | The `name@mtime` of the core crash report whose home-screen banner has already been shown. It binds to a SPECIFIC file rather than being a counter, so a new crash shows the banner again. |
| `config_locked_for_debug` | `'false'` | [§037] | `generateConfig()` returns null silently. The user pins their own config through `PUT /config`. |
| `debug_enabled` | `'false'` | [§031] | The runtime toggle for the Debug API server. |
| `debug_token` | `''` | [§031] | The Bearer token for every `/api/*` call. |
| `debug_port` | `'9269'` | [§031] | The TCP port. Range 1024–49151. |
| `dns_final` | template | [§043][043-dns] | The final DNS resolver (`cloudflare_udp` / `google_udp` / `local_dns_resolver` / `yandex_udp`, or any tag from `dns.servers`). |
| `auto_record_wifi_history` | `'false'` | [§051] Phase 3 | The native `WifiNetworkObserver` pushes the current SSID/BSSID into `wifi_history` after more than 5 minutes on a network. Off by default, as a privacy default. The toggle is in App Settings → Diagnostics. |
| `probe_ms_green` | `'250'` | §236 | Test servers (folders): the upper bound of the “green” latency, in ms. NOT a config var (it does not mark the config dirty). |
| `probe_ms_yellow` | `'500'` | §236 | Test servers: the upper bound of the “yellow” latency, in ms. |
| `probe_ms_orange` | `'700'` | §236 | Test servers: the upper bound of the “orange” latency, in ms; anything above is red. |
| `wifi_history` | `'[]'` | [§051] Phase 3 | A JSON-encoded `[{ssid, bssid, last_seen}]` (see its own section below). |
| `automation_receive_enabled` | `'false'` | §047 | The Public Intent API: accepting broadcasts from Tasker and friends. Default OFF. |
| `appfunctions_enabled` | `'false'` | §721 | AI assistant control: Android AppFunctions (16+) `startVpn` / `stopVpn` / `getVpnStatus`. Default OFF. Mirrored to `boxvpn_boot.appfunctions_enabled`. |
| `automation_emit_lifecycle` | `'false'` | §047 | Emitting lifecycle events outwards. Default OFF. |
| `automation_emit_state` | `'false'` | §047 | Emitting state events. Default OFF. |
| `automation_emit_subs` | `'false'` | §047 | Emitting subscription events. Default OFF. |
| `automation_emit_health` | `'false'` | §047 | Emitting health events. Default OFF. |
| `automation_explainer_shown_v1` | `'false'` | §047 | One-shot: the automation explainer dialog has been shown. |
| `subscription_user_agent` | — | identity headers | The User-Agent used when fetching subscriptions. |
| `subscription_send_hwid` | absent = on | identity headers | Whether to send the hwid headers on a fetch. Only an explicit `'false'` turns it off (§658). |
| `subscription_hwid` | — | identity headers | The HWID (potentially identifying). |
| `subscription_device_os` | — | identity headers | The subscription's OS header. |
| `subscription_ver_os` | — | identity headers | The OS version header. |
| `subscription_device_model` | — | identity headers | The device model header. |
| `haptic_enabled` | `'true'` | §029 | Haptic feedback in the UI. It lives in `vars` (`HapticService.prefsKey`), NOT in SharedPreferences. |
| `auto_ping_on_start` | `'true'` | — | Ping the nodes automatically once the tunnel comes up (App Settings). Read in `ping_orchestration.dart`. |
| `notif_perm_prompted_v1` | `'false'` | §128 | One-shot: the notification permission prompt has been shown. |
| `wizard_update_check_v1` | `'false'` | §395 | One-shot: the update-check consent prompt has been shown. Its answer is what writes `auto_check_updates`. |
| `folder_auto_nodes_notice_v1` | — | 782 | Pending one-time notice of the "all nodes" folder auto node migration: a JSON list of `{tag, folder, rules, dns_servers, detours}` (rules count includes `route_final`). Set by the migration only when it removed something; the Home startup step removes the key before showing the dialog, so it shows once. A device key like the startup prompt flags (`startupPromptVarKeys`). |
| `allow_rotation` | `'false'` | [§220] | Releases the portrait lock: `'true'` yields an empty preferred-orientations list (the system's auto-rotate decides). The default is a hard portrait lock. |
| `dynamic_color` | `'false'` | §735 | Material You: `'true'` takes the theme seed from the system palette (`system_accent1_500`, Android 12+, not on TV); otherwise the app's indigo. App Settings → Appearance; the switch is hidden where the system has no palette. Not mirrored to Kotlin, not in LX Backup (an app flag, not a portable var). |
| `resolve_enabled` | template | §263/§265 | The gate for the route-resolve rule of the `traffic-processing` preset. A var of the `internal` section (not visible in VPN Settings), edited inside the rule through a ref-var. |
| `resolve_strategy` | — | — | Not stored at the root since form 3: the IP version of the common route-resolve is a var of the `traffic-processing` record (`rules[]` → `vars.resolve_strategy`, absent — «not set»). A root value of an older document or backup moves there. |
| `app_language` | `'system'` | §279 | The app language: `system` \| `en` \| `ru`. **The single source of truth** — this var, not SharedPreferences. |
| `<custom>` | — | — | Any user template vars set through the UI or `PUT /settings/vars/<key>`. |

> The authoritative list of app flags in code is `SettingsStorage._appFeatureFlagVars`; keep this table in sync with it.

A full replace (`replaceRaw` with `merge=false`: backup restore in Replace mode, `POST /backup/import`) keeps some device keys from the current storage when the incoming `vars` lack them: `debug_enabled` / `debug_token` / `debug_port` (§413, `SettingsStorage.debugApiVarKeys`) and the one-shot startup prompt flags `wizard_battery_v1`, `wizard_addtile_v1`, `wizard_update_check_v1`, `notif_perm_prompted_v1` and the pending notice `folder_auto_nodes_notice_v1` (§447, `SettingsStorage.startupPromptVarKeys`). None of these keys is in the import allowlist, so a file never brings them; import (both modes) skips them silently instead of reporting them as unknown keys (§600), while export still writes them.

A merge (`replaceRaw` with `merge=true`: backup restore in Merge mode, `POST /backup/import?merge=true`) adds what the receiver lacks and keeps what it has (§633, `lib/services/backup_merge.dart`): `vars` and every other scalar key keep the receiver's value, a key the receiver lacks comes from the file; `rules`, `directions`, `dns.servers`, `dns.rules`, `mixins` and `sources` are merged by record identity (mixin — `id` or `target`+`op`+`value`; preset rule — `ref`; other rules and DNS rules — `id` or content; directions, DNS servers, chains — tag; other sources — `id`), new records are appended, new user rules get `num` past the receiver's last user rule; a preset rule the receiver has keeps its state and parameters, a new one comes as in the file; `tun_apps` joins the packages and keeps the receiver's mode unless it is `off`. A record whose tag is taken by a receiver's chain or direction is skipped. Exception: when the receiver's routing equals a new install of this version (`_isFactoryRouting` in `settings_storage/backup_tun.dart`), the routing keys of the file (`kRoutingStorageKeys`) replace the receiver's whole, and the merge stats list them in `taken_from_file`.

`removeVar(k)` is not the same as `setVar(k, '')` — an empty string can be a legitimate value, while an absent key falls back to the default.

---

## `sources` — [§033], §439: node sources and chains

The list of sources in the order the user sees them: subscriptions, standalone servers,
folders and chains interleaved (see [`sources[]` — `kind: chain`](#chains--kind-chain-in-sources-393-c-spec-110)).
Before §439 the same data lived under `server_lists` (sealed on `type`) and `chains`;
the migration converts them once (see [Storage form and migration](#storage-form-and-migration-439)).

**§524 — ONE reader, ONE writer.** The file form has NOT changed; what changed is
above it. `settings_storage/sources_rules.dart` holds `_sourceEntriesOf(doc)` — the
single read of the array — and `_writeEntries(entries)` — the single writer.
`getServerLists()` and `getChains()` are *slices* of that read
(`whereType<ContainerEntry>` / `whereType<ChainEntry>`), not independent passes.
In memory the list is one ordered `List<SourceEntry>` (`models/source_entry.dart`,
members `ContainerEntry` / `ChainEntry` / `OpaqueEntry`).

Before §524 there were TWO writers over this one array — one for the records
without chains, one for the chain records — and each had to splice its own genus
into a context it could not see. Recovering that lost information cost a
key-matched slot algorithm (`_spliceSourceKind`), which produced §511 M1
(deleting shifted same-genus neighbours) and §511 M2 (one unreadable record
vetoed every drag). Both are impossible by construction now: the writer is handed
the whole list. `saveServerLists` / `setChains` survive as facades (they receive
half a list) and are the only callers that still match slots by key.

A record the codec cannot read (§141 P1.8c — a foreign or future `kind`, broken
JSON) is an `OpaqueEntry`: a full member of the list that keeps its slot and is
written back byte for byte, including keys no model holds.

The discriminator is `kind`. The record is read by `sourceFromRecord` /
`chainFromRecord` (`lib/models/codec/`). Reading is tolerant: a link given as a
string is a root link, a record with `body` and no `origin` (the launcher's form) is
read as a JSON outbound with the record's `tag`, unknown keys are collected by path,
and anything read not verbatim (a dropped member or section record) is a note in
AppLog. A record without `kind` or
`id` is skipped.

The repositories: `settings_storage/sources_rules.dart` rewrites the part without
chains (`saveServerLists`), `settings_storage/chains.dart` the chain part
(`setChains`); each writer keeps the other kind's slots. A mixed drag writes
the whole array (`reorderSources`).

### `kind: "subscription"` — `SubscriptionServers`

```jsonc
{
  "kind":                  "subscription",
  "id":                    "<uuid>",          // stable
  "name":                  "<display>",
  "enabled":               true,
  "url":                   "https://…",       // an online subscription. §129: a file
                                              // subscription becomes "file:<uuid>" (the
                                              // node snapshot lives in HttpCache under
                                              // that key; not a path, no access retained)
  "tag_policy":            { "prefix": "PR " }, // written only when a prefix is set; the
                                              // separator is part of the prefix (contract
                                              // form). The model keeps "PR": one trailing
                                              // space is added on write and exactly one is
                                              // removed on read, so a prefix with spaces set
                                              // through the Debug API survives.
  "identity": {                               // §289 — a per-sub override of the fetch
    "user_agent": "MyPanel/1.0",              // identity. Optional: absent means Default
    "send_hwid": true,                        // mode (the global SubscriptionIdentity).
    "hwid": "550e8400-...",                   // An object means Custom mode: the fetch uses
    "device_os": "android",                   // ONLY these values. Empty strings (user_agent/
    "ver_os": "14",                           // hwid/device_*) are not serialized.
    "device_model": "Pixel 7"
  },
  "update": { "interval_hours": 24 },         // always written. §129 special values: -1 = never
                                              // (ignore the server header; set automatically
                                              // for file: subscriptions), 0 = "As
                                              // subscription" (§685: the server header from
                                              // meta, 24 h without one), N>0 = every N h.
                                              // A fetch never overwrites the value. AutoUpdater
                                              // skips an effective interval ≤ 0. Absent on
                                              // read = 24.
  "disabled": {                               // §283/§400 — per-node disable (not written when
    "NL-42": 1784368800                       // empty). The key is the node's IDENTITY (contract
  },                                          // 0.10.0): the raw provider tag, made unique within
                                              // the source (first X, then X-2, X-3; the counter is
                                              // per-source and shared with the source's groups,
                                              // which take their names after all nodes; the tag
                                              // is taken BEFORE tag_policy). A group node (§322)
                                              // is keyed by its raw tag (made unique by the same
                                              // counter, after all nodes); a node with an empty
                                              // tag has no key and cannot be disabled per-node.
                                              // Node content (server,
                                              // port, credentials, SNI, transport) is NOT part of
                                              // it: a provider rotating the address under the same
                                              // name keeps the mark, renaming the node loses it.
                                              // The value is lastSeen in unix seconds for the TTL
                                              // GC (clamp(3×interval, 24 h, a month)) on a
                                              // successful refresh. A key that is 64 lowercase hex
                                              // is a legacy content hash written before §400: on
                                              // the source's first parse it migrates onto the
                                              // matching node's identity or is dropped.
  "network_nodes": {                          // Nodes that join the provider's network
    "Office": 1784368800                      // (off_in_subscription of the contract) and are
  },                                          // already decided on. A new one gets here together
                                              // with its `disabled` mark; the user turns it on by
                                              // dropping the mark, and a refresh leaves it on.
                                              // Key, value and GC as in `disabled`. No key and a
                                              // `last_updated`: a record of an older version, the
                                              // nodes it has count as decided. Not in a backup.
  "warnings": {                               // feature 478 — the core's verdict on a node, an
    "NL-42": [                                // overlay keyed exactly as `disabled` (the node's
      { "code": "core_rejected",              // identity) in local storage. Not written when empty.
        "params": {                           // The backup file strips the verdict (§489). See
                                              // "warnings (shared)" below
          "reason": "parse encryption: unknown encryption appearance"
        } }
    ]
  },
  "detour":                { "tag": "vpn-2" }, // the shared detour of the source, a NodeLink
                                              // (see "Node references" below); absent = none
  "detour_policy": {                          // LxBox. Written only when a flag differs from
    "register_detour_servers": false,         // the default; see "detour_policy" below
    "register_detour_in_auto": false,
    "use_detour_servers":      true,
    "replace_detour_chain":    false          // "detour_only_missing" is written only when true
  },
  "import_rules": [                           // §302 — rules over a node's emit JSON (not the body!).
    {                                         // Applied to ALREADY PARSED nodes, in order
      "conditions": [                         // (drag-reorder); the next rule sees the previous
        {                                     // one's patch. Optional (an empty list is not written).
          "path": "tls.utls.fingerprint",     // A condition: path (dot notation over the emit JSON;
          "op": "matches",                    // an EMPTY path searches the whole node), op ∈
          "pattern": "^hello(chrome)_\\d+$"   // {contains|equals|matches}; negate?/case_sensitive?
        }                                     // are written only when true. match ∈ {all|any}
      ],                                      // (the default all=AND; only any is written).
      "action": "replace",                    // action ∈ {replace, disable, enable}.
      "target_path": "tls.utls.fingerprint",  // REPLACE: target_path is required (never empty);
      "replacement": "$1"                     // replacement takes $1..$9 from the matches condition.
    },                                        // replace_mode ∈ {set|substitute} (only substitute
    {                                         // is written); substitute? is what to find in the value.
                                              // create_missing: only false is written (set skips nodes without the field).
      "conditions": [
        {"path": "tag", "op": "contains", "pattern": "⚡"}
      ],
      "action": "disable"                     // DISABLE marks the node → its identity (§400: the
    },                                        // tag, which a Replace patch does not touch) is put
    {                                         // into disabled on every refresh (rule > TTL GC).
      "conditions": [
        {"path": "", "op": "matches", "pattern": ".*"}
      ],                                      // §332 — ENABLE clears the mark from disabled,
      "action": "enable"                      // INCLUDING a manual one (§283). Order matters: the
    }                                         // last enable/disable that fires wins, so an
  ],                                          // enable-everything first is a reset before new
                                              // filters, while disable-everything plus enable-NL
                                              // is an allowlist.
                                              // The legacy flat {action, pattern, is_regex?, ...}
                                              // is read as a condition on tag (replace gains
                                              // substitute semantics); the first save rewrites it.
  "import_rules_enabled": false,              // §302 — the set's toggle; written ONLY when false.
  "on_update_action":      "reload",          // §323 — what to do after a SUCCESSFUL auto update:
                                              // "rebuild" (the default, key not written), "reload"
                                              // (plus an in-place core reload, a ~3 s gap), "none"
                                              // (the node list only). The manual ⟳ is not governed
                                              // by this.
  // LxBox runtime of the machine — written only when not default:
  "meta":                  { … },             // SubscriptionMeta from the HTTP headers, see below
  "last_updated":          "ISO-8601",        // on success
  "last_update_attempt":   "ISO-8601",        // any attempt
  "last_update_status":    "ok",              // never|ok|failed|inProgress; "never" is not written
  "last_node_count":       12,
  "total_node_count":      2000,              // §714 — size before the node-budget cut; written when not 0
  "consecutive_fails":     0                  // for the UI's "(N fails)"; freezing is in-memory
}
```

The `nodes` of a subscription are **not stored**: they are re-parsed from `sub_cache/`
(the raw body, §027/§129) on every launch.

### `kind: "server"` — `UserServer`

```jsonc
{
  "kind":          "server",
  "id":            "<uuid>",
  "warnings":      [                          // feature 478 — the core's verdict on this server,
    { "code": "core_rejected",                // next to `enabled: false`. Not written when empty.
      "params": { "reason": "…" } }           // See "warnings (shared)" below
  ],
  "tag":           "Tokyo",                   // the node's name (the first node, when the text holds
                                              // several). It beats whatever name origin.raw carries,
                                              // for every origin.kind. A rename
                                              // writes only this field and leaves origin.raw as it
                                              // arrived. No tag — the name comes from the text.
  "enabled":       true,
  "origin":        { "kind": "uri", "raw": "vless://…#Tokyo" },
                                              // the original input, byte for byte. kind is derived from
                                              // the text: a JSON object → json, a WG INI → wg_ini,
                                              // anything else → uri. The node is re-parsed from raw on load.
  "detour":        { "tag": "vpn-2" },        // personal detour, a NodeLink; absent = none
  "skip_tailscale_presets": true,            // §578/§656 — optional, only `true` is written; see below
  "allow_local":   true,                      // §656 — optional, only `true` is written; see below
  "allow_lan":     true,                      // §656
  "allow_gateway": true,                      // §656
  "direct_via_detour": true,                 // contract 1.1.306, Tailscale — optional, only `true` is written; see below
  "disable_taildrop_commands": true,          // §707 — optional, only `true` is written; see below
  "disable_taildrop_autosave": true,          // §707
  "state_dir_id":  "ts-ab12cd",               // §707, contract 1.1.160 — carried, not applied; see below
  "detour_policy": { … },                     // LxBox, only when a flag is not default
  "tag_policy":    { "prefix": "Home " }      // LxBox, only when set. The prefix is part of the
                                              // server's root address: changing it rewrites the
                                              // links that point at the server.
}
```

`name` (empty since §243), the `origin` of the model (`paste|file|qr|manual`) and
`created_at` are not written.

**`origin.kind: wg_ini` (§456).** A WireGuard `.conf` is stored as the file
text byte for byte, comments included — the source is the file, not a link made
out of it. The name lives in the record's `tag` and is applied on read, as for
every other kind (it also beats a `[Peer]` comment). Records made before
§456 hold the synthetic `wg://…#name` link (kind `uri`) and keep reading as
such; there is no migration, since the original file was never stored for them.

**`origin.kind: ovpn`.** An OpenVPN profile is stored as its text byte for byte,
like a `.conf`; the name lives in the record's `tag`. Saving the OpenVPN form
replaces the source with the JSON body, and the kind becomes `json`.

**`origin.kind: json` is a build mode (§455).** A server (or folder member)
whose source is a bare sing-box body (source kind `singbox_outbound`, §576)
goes into the config **verbatim**: the source
object itself, not the model's re-emission — the same rule the launcher applies
to a manual object. The model still parses it for the form, the list, the
identity and the warnings, but its gates do not run; the gate is the core
(`Libbox.checkConfig`) at Save in the node editor. `body` is a cache derived
from `origin.raw` and is **not written** for servers; a `body` found in an
imported backup is ignored and the node is re-parsed from `origin.raw`
(BACKUP §9 p.2). No flag: the kind is derived from the text, so replacing the
source with a JSON object (the editor's "Edit JSON" button) is what switches
the mode, and pasting a link back switches it off.

**The source of an own server and a folder member is stored in its own dialect.**
A bare body (a sing-box outbound or endpoint, an Xray outbound), a link, an INI
and an Amnezia link are stored as typed. A document (a sing-box object with
`outbounds` / `endpoints`, an Xray object with `outbounds`) is stored trimmed to
its node arrays: `route`, `dns`, `routing`, `log`, `inbounds` and the rest are
not kept. An array of bodies or of documents is an input form, not a storage
form: on input it is cut into records. On read the record derives its nodes from
the text: one node from a bare body; from a document — the owner (the first
entry that is neither a service outbound `direct` / `block` / `dns` nor a group
`selector` / `urltest`) and the entries it dials through (sing-box `detour`,
Xray `streamSettings.sockopt.dialerProxy`) as its chain. Only a bare sing-box
body goes to the core verbatim (the build mode above).

**Node record flags (§578, §656, contract 1.1.126).** Four bool fields of a
server and of a folder member, visible to a preset's node loop as
`@node.<field>` (`for_each_node` / `for_each_node_do`, §643). Only `true` is
written; a missing field is `false`. A subscription node has no record: all
four are always `false`.

- `skip_tailscale_presets` — the `tailscale` preset does not serve the node
  (its `#filter` reads the field). Until contract 1.1.126 the key was
  `skip_presets`: it is still read from storage and from a backup of any
  version (both keys present — `true` if either is `true`) and never written.
  The UI is the **Skip Tailscale presets** switch on the node screen, shown
  for a `tailscale` node when the `#filter` of some loop preset in the
  template accepts it with the field `false`.
- `allow_local`, `allow_lan`, `allow_gateway` — what the `tunnel-ingress`
  preset lets the peers of this client tunnel reach: services on the
  device's tunnel address, private networks, or anything through the
  device as a gateway. Without them the peers' connections are rejected.
  The UI is the **Incoming connections from this tunnel** block of three
  switches, shown for `wireguard` (and AWG), `openvpn-client` and
  `openconnect` nodes only; the values of other types are kept but no preset
  reads them.

The fields travel in a backup: on import a new node takes them from the file;
a node matched by its body takes `true` from the file, and a missing field
does not reset the local value (only `true` is stored, so absence cannot be
told from `false`). The Debug API returns them in the node record
(read-only).

**`direct_via_detour` (contract 1.1.306).** A bool field of a server and of a
folder member by the same rules (only `true` is written, travels in a backup),
for a Tailscale node: the direct connections between devices go through the
detour of the node. It holds no tag and never reaches the config: the build
writes `wireguard_dialer.detour` equal to the final `detour` of the node.

**Taildrop node fields (§707, contract 1.1.159).** Two more bool fields of a
server and of a folder member, by the same rules: only `true` is written, a
missing field is `false`, they do not go into the config, they travel in a
backup, and a subscription node has no record and no fields. The fields turn a
feature off: when Taildrop is allowed on the node, both features are on unless
the field says otherwise. `disable_taildrop` stays in the node body as a core
field.

- `disable_taildrop_commands` — do not accept clipboard and links sent from
  the user's own devices (sharees never count as own). Absent = accepted.
- `disable_taildrop_autosave` — do not save received files to Downloads
  without asking. Absent = saved; Android 10+.

The names `taildrop_commands` / `taildrop_autosave` of contract 1.1.157 are not
read (that version was never released). Kotlin does not read these fields.
Dart computes from them two sets of final tags of the nodes where a feature is
off and mirrors them into `boxvpn_boot` (`taildrop_commands_off_tags`,
`taildrop_autosave_off_tags`, see [SharedPreferences](#sharedpreferences-android)).
A tag missing from a set means the feature is on.

Two more fields of a tailscale node record (contract 1.1.160), on a root
server and on a folder member alike; a subscription node has no record and no
fields:

- `state_dir_id` (string) — the launcher's name for the node's state
  directory. LxBox does **not** apply it: our state directory is not tied to
  the tag or to this field, it is found through the index of §445
  (`tailscale_state.json` by the record `id`). The field is only carried:
  read and written as is (an empty string or a non-string = no field), goes
  into a backup unchanged. On import a node that matches by body keeps its own
  value (a value in the file does not overwrite it, a missing field does not
  clear it); a new node whose name is already held by another stored node gets
  a fresh `ts-` + 6 chars `[a-z0-9]`. Nodes without the field never get one
  generated. Moving a node between the root and a folder keeps the value; a
  root server split into several folder members keeps it on the first member
  only.
- `taildrop_double_copy` (`{peer_id, peer_name?}`) — applied by the launcher
  only. A known key (no unknown-field warning in storage or in a backup), not
  stored and not carried: it is dropped silently on read.

#### Node sections — removed (§575)

A free node no longer carries a config fragment of its own: the `sections` key
(route rules and DNS records a node used to hold, contract ## 13, [§435])
is gone from the model. A stored record with a non-empty `sections` key is
still read without error — the key is dropped and one line goes to the app
log (`node sections dropped: <tag>`) — and the key is not written back on the
next save. The Tailscale bundle (route rule, DNS server, DNS rule) that used
to travel with the node now comes from the `tailscale` template preset
(§578), not from storage. LX Backup import drops a non-empty `sections` field
the same way, with `backup_section_record_dropped` (§575, contract 1.1.85).

### `kind: "folder"` — `FolderServers` (§234)

A folder of manual servers: a container of members sharing one toggle, `tag_policy` and
detour. A subscription cannot be put into a folder, and there is no nesting.

```jsonc
{
  "kind":            "folder",
  "id":              "<uuid>",
  "name":            "<display>",
  "enabled":         true,                      // the toggle for the whole folder
  "tag_policy":      { "prefix": "F " },
  "detour":          { "tag": "vpn-2" },        // the folder's shared detour, a NodeLink
  "detour_policy":   { … },                     // LxBox, only when not default
  "ping_url":        "<url>",                   // LxBox, §284 — an optional override of the test URL
  "ping_timeout_ms": 3000,                      // LxBox, §284 — an optional override of the timeout
  "created_at":      "ISO-8601",                // LxBox; returned by Debug API /folders
  "nodes": [                                    // the order here is the order in the UI
    { "kind": "server", "tag": "Alpha", "enabled": true,
      "origin": { "kind": "uri", "raw": "vless://…#Alpha" },
      "detour": { "folder_id": "<this folder id>", "tag": "Jump" },    // §237 — personal detour
      "skip_tailscale_presets": true,                                  // §578/§656 — as on a server
      "disable_taildrop_autosave": true },                             // Taildrop — as on a server
    { "kind": "server", "tag": "Beta", "enabled": false,
      "origin": { "kind": "wg_ini", "raw": "[Interface]\n…" },
      "warnings": [ { "code": "core_rejected",
                      "params": { "reason": "…" } } ] },               // per-member toggle, and
                                                                       // feature 478's verdict
                                                                       // next to it (not written
                                                                       // when empty)
    { "kind": "unsupported", "enabled": true,
      "origin": { "kind": "uri", "raw": "foo://…" },
      "reason": "the member text does not parse into a node" },         // visible in the UI, editable
    { "kind": "server", "tag": "ts", "enabled": true,
      "origin": { "kind": "json", "raw": "{\"type\":\"tailscale\",…}" } },
    { "kind": "auto", "tag": "Auto", "enabled": true,                    // §322 — autoselect node
      "group": {
        "group_type": "urltest",
        "members": [ { "folder_id": "<this folder id>", "tag": "Alpha" } ],
        "strategy": { "mode": "least_test", "url": "…", "interval": "15m", "tolerance": 50,
                      "idle_timeout": "30m", "interrupt_exist_connections": false },
        "pool_badge": "…" } }                                            // LxBox, inside group, only when not default
  ]
}
```

`ping_url` and `ping_timeout_ms` (§284) are **the folder's own test options**, and they
override the global `ping_options` when Test is pressed inside the folder. When absent,
the global value is used. The “WARP GENERATOR” folder puts an IP URL here
(`1.1.1.1/cdn-cgi/trace`) — a test by IP, with no DNS.

A member's `origin.raw` is a self-contained parseable fragment (a URI, a WG INI or an
outbound JSON). A member made from a JSON node that dials through other entries of
its document (Xray `streamSettings.sockopt.dialerProxy`, sing-box `detour`) holds a
small document of the same dialect instead: the owner entry first, then every entry
it dials through, in dial order, each as in the source; a sing-box entry stays in its
own container (`outbounds` / `endpoints`), no other key of the source document is
kept. The nodes are reconstructed by re-parsing each text on load, as for a
server. On read the member `kind` does not decide anything (`server` and `unsupported`
read the same way); a member's non-empty `tag` names its node. In memory `nodes` holds only the enabled members, so
the builder needs no folder-specific branching.

**`kind: auto`** (§322, §439 track N2) — an autoselect node inside the folder.
`group.group_type` is always `urltest` on write; `strategy` has the shape of a
direction's `auto` (`$defs/directionAuto`: `mode`, `url`, `interval`, `tolerance`,
`idle_timeout`, `interrupt_exist_connections`, and `pool` / `pool_tolerance` /
`sticky_hash` for `round_robin` or when not default; an empty sticky list is written as
`["none"]`). Explicit membership is `group.members[]` — NodeLink pairs onto members of
the same folder. Membership by rule is `group.members_rule: {include, exclude}`
(regexes, not links); such a group has no `members`. `members_rule` and `pool_badge`
are LxBox-side fields inside `group` (contract 1.0.1, `BACKUP.md` §2); early 2.23.3
builds wrote them next to `group`, and that form is still read silently (`group` wins).
A non-empty `group.members` wins over `members_rule`. Tolerant read: a member `{tag}`
becomes a pair with the folder's id; `default` as a string becomes a pair when exactly
one member has that tag (a LxBox urltest group has no `default`, it is named as a loss);
`selector` is read as `urltest`, and the LX Backup import names it
`backup_group_degraded`. Before §439 the group was stored as the member text
`autogroup://…`; the migration converts it, and the URI form is gone. An `autogroup://`
member of a legacy 0.x backup file is imported as a group by the same conversion
(`storage_migration/legacy_autogroup.dart`); a key that matches no member (or several
enabled ones) is removed from the group with `backup_group_degraded`.
A folder member of `kind: chain` is not supported and is dropped with a note.

### `detour_policy` (shared)

```jsonc
{
  "register_detour_servers":  false,
  "register_detour_in_auto":  false,
  "use_detour_servers":       true,
  "replace_detour_chain":     false,           // §178 — false appends the detour as a tail, true replaces the whole chain
  "detour_only_missing":      true             // §245 — a node with its own detour skips the source's; written only when true
}
```

The last two flags are one setting, `DetourPolicy.chainMode`:

| `replace_detour_chain` | `detour_only_missing` | Mode on screen |
|---|---|---|
| `true` | ignored | Replace existing |
| `false` | absent or `false` | Add to all (default) |
| `false` | `true` | Only where missing |

A version that does not know `detour_only_missing` reads the third row as Add to all.

Written only when a flag differs from the default. The detour target itself is the
record's `detour` (a NodeLink), the model field `DetourPolicy.overrideDetour`.

### `warnings` (shared) — the core's verdict (feature 478, PARSING_PRINCIPLES §9.4)

A node's warnings are **not stored**: they are recomputed on every parse
(`NodeSpec.warnings`), and a subscription's nodes are not stored at all — only
`sub_cache/` and the disable overlay. Exactly one record breaks that rule, the
verdict `core_rejected`: the core refused the config and named this node, so
the app switched it off with the same switch a person uses and kept the core's
own words next to the off-mark.

```jsonc
{ "code": "core_rejected",
  "params": { "reason": "parse encryption: unknown encryption appearance" } }
```

No `path` and no severity — severity comes from the contract registry by code.
There is **no separate reason field**: "the app switched it off" is the node
being off **and** carrying `core_rejected`; no record next to an off-mark means
a person switched it off. `reason` is the core's text verbatim, with the
`initialize …[tag]: ` prefix removed.

| Record | The off-mark | Where the verdict goes |
|---|---|---|
| a subscription node | `sources[].disabled: {identity: unix}` | `sources[].warnings: {identity: [{code, params}]}` — an overlay under the **same key**, the node's identity (`node_hash.dart`) |
| a folder member | `nodes[].enabled: false` | `nodes[].warnings: [{code, params}]` |
| a standalone server | `enabled: false` on the source | `warnings: [{code, params}]` on the source |

On parse the stored record is added to the node's computed warnings (deduped by
`(code, path)`); a duplicate by code is replaced by the fresher one and the
verdict is put first — it is a verdict on the whole node, not a degradation of
one field. `warnings` is in the record allowlist and in the backup slice table
(§221). The **file** does not carry the insurance verdict (§489, owner's
decision 19.09.2026): a node the guard switched off is exported as enabled,
and an old backup that still has `core_rejected` is imported with the node on
and the verdict dropped. Local storage is unchanged — the verdict survives an
app restart on the device. GC of the subscription overlay happens with
`gcDisabledHashes`.

**The verdict is tied to the node's body**, and exactly two events remove it:

- **the body changed** — the record is erased **and** the node is switched back
  on, so the next start checks it again. No fingerprints are stored; the old
  and the new body are compared where both are in hand: a subscription refetch
  (`SubscriptionController._fetchEntryByRef`) and a hand edit of a node (the
  node editor's save, `updateConnectionAt`, `updateMemberAt`). What is compared
  is the canonical body — the node's `emit()` serialized with sorted keys
  (`canonicalNodeBody`) — not the tag identity (it does not depend on the body)
  and not `nodeIdentityKey` (it does not see TLS or transport, and that is
  exactly where a node tends to be unusable). No old body to compare against
  (an empty or unreadable subscription cache) also removes the verdict: an
  extra check by the core is cheaper than a repaired node left switched off;
- **a person switches the node back on** — the record is erased and the node is
  checked again at the next start.

The same body under a restart, a rehydration from cache, a refetch returning
the same text or a rebuild keeps the node off and the record standing. **A core
update does not clear verdicts** (owner's decision): a new core that would
accept the node is something the user checks with the toggle, and no "core
version last time" setting is kept. Nodes a person switched off — no
`core_rejected` next to the mark — are never touched; such a node does not
reach the config in the first place, so a verdict cannot appear on it.

### Node references — NodeLink (§439, D-112)

A reference to a node is `{folder_id?, tag}` (`lib/models/node_link.dart`,
`contract/docs/NODE_LINK.md`), never a final config tag. Carriers: `detour` of a
subscription, server or folder (`DetourPolicy.overrideDetour`), `detour` of a folder
member (`FolderMember.detour`), `hops[]` of a chain (`SourceChain.hops`) and
`group.members[]` of a `kind: auto` member.

| Target | Link |
|---|---|
| a folder member | `{folder_id: <folder id>, tag: <raw tag before tag_policy>}` |
| a subscription node or a subscription group | `{folder_id: <subscription id>, tag: <raw tag>}` |
| a standalone server | `{tag: <its final tag>}` |
| a direction, `direct-out`, a template service tag, another chain | `{tag}` |

- **Resolve** only at build, in a second pass once every source has final tags
  (`services/builder/node_link_resolve.dart`): `byFolder[id][raw tag]` for folders and
  subscriptions, root nodes, root names (directions and their `-auto`, service outbounds,
  chains). Screens build the same pool (`node_link_pool.dart`) to show final tags.
- **Fail-closed.** A detour that does not resolve, points at the node itself, or loops
  drops its carrier from the config with a warning, and the drop cascades to nodes that
  went through it; it never becomes a direct connection. A chain position that does not
  resolve drops the whole chain.
- **The registry** (`settings_storage/node_link_registry.dart`, one for all carriers):
  a rename (body edit), a move between containers, moving out of a folder, dissolving a
  folder, reordering namesakes and a change of a standalone server's prefix **rewrite**
  the links; deleting a node or a whole source **clears** them (the detour is removed,
  the position leaves the chain, the member leaves the auto node) and the Servers screen
  names the affected sources, chains and auto nodes in one SnackBar, group members
  counted apart from detours. A change of a folder's `tag_policy` or name does not
  change any address.
- **Tolerant read** on foreign inputs (the LX Backup import, the Debug API): S1 — a root
  `{tag}` inside a container onto its member becomes a pair; S3 — a pair carrying a
  group's final tag becomes its raw tag when exactly one candidate exists. Storage does
  not apply them: a root link onto a namesake of a member is legal.

### `meta` (optional)

From the subscription's HTTP headers ([§027]):

```jsonc
{
  "upload_bytes":          0,
  "download_bytes":        0,
  "total_bytes":           0,
  "expire_timestamp":      <unix>?,
  "support_url":           "…"?,
  "web_page_url":          "…"?,
  "profile_title":         "…"?,
  "update_interval_hours": 24?,
  "announce":              "…"?    // §648 — описание подписки (заголовок announce)
}
```

---

## `rules` — [§030], §439: route rules (inline / srs / preset)

Contract 1.0 records: metadata plus `body` — the sing-box rule as is. Before §439 the
list was `custom_rules` with camelCase matcher keys. Codec: `ruleToRecord` /
`ruleFromRecord` (`lib/models/codec/rule_record.dart`); on the storage path an inline
record whose body the model cannot express is read as a verbatim rule, not truncated.
Strings (`id`, `name`) are not trimmed: the name of an srs rule is the `rule_set` tag in
the config.

**The shared `num` field ([§370])** is the rule's position on a sparse ordering axis.
All kinds carry it. The layout: `0` is the head (`traffic-processing`), `950..990` are
the specific presets, `1000..1100` is the user-rule zone, and `1110..1150` are the broad
catch-alls; the step of 10 between template rules leaves room for future insertions (see
`ui.num` in TEMPLATE.md). The head is put back on `0` at every load, build and import,
unless its record has `vars.move_enabled: "true"`.

When the key is **absent**, the rule has not been numbered yet. Numbering happens on the
first load of the Routing screen (`markRuleOrder`): a preset takes its `num` from the
template by preset id, `traffic-processing` gets `0`, and everything else is numbered
consecutively from `1000` in the array's current order.

The rule order is a sort by `num` (ties keep the array's order). Dragging in the UI
recomputes the dragged rule's `num` as `target.num + 1`, shifting the neighbours only
when that value is taken (a lazy shift — it preserves the gaps and the template
anchors, see `rule_order.dart`).

### `kind: "inline"` — `CustomRuleInline`

```jsonc
{
  "kind":    "inline",
  "id":      "<uuid>",
  "name":    "<display>",
  "enabled": true,
  "num":     1000,                  // §370 — the position on the ordering axis
  "body": {
    "domain":           [ … ],      // OR group #1 (full match)
    "domain_suffix":    [ … ],
    "domain_keyword":   [ … ],
    "ip_cidr":          [ … ],
    "port":             [ 443 ],    // OR group #2: numbers (non-numeric ports are dropped)
    "port_range":       [ "8000:9000" ],
    "package_name":     [ … ],      // OR group #3
    "protocol":         [ … ],      // routing-rule level (subset of kKnownProtocols)
    "network":          [ "udp" ],
    "ip_is_private":    true,       // routing-rule level
    "source_ip_cidr":   [ … ],
    "source_ip_is_private": true,
    "inbound":          [ … ],
    "wifi_ssid":        [ … ],
    "wifi_bssid":       [ … ],
    "outbound":         "<tag>"     // or "action": "reject" instead of outbound
  },
  "dns":     { "enabled": true, "serverTag": "<dns-server tag>", "forceIpv4": true, "blockHttps": true },  // §117 task 3 + §256 + §755
  "resolve": { "only": false, "strategy": "ipv4_only", "serverTag": "",
               "disableCache": true, "disableOptimisticCache": true,
               "rewriteTtl": 60, "timeout": "5s", "clientSubnet": "…" }                 // §247
}
```

Only non-empty matchers are written. `name` is user-supplied and mutable.

OR semantics inside a category, AND between them. `protocol` and `ip_is_private` are not made headless — they are lifted to the routing-rule level.

`dns` ([§117] task 3, “DNS follows the rule”) is optional: the builder emits a mirror DNS rule `{rule_set: <the same headless one>, server: serverTag}` inside an atomic mirror group (ordered like the routing rules). Absent → the old behaviour. Since [§755] there is no port gate: `port`/`port_range` of an inline rule sit on the routing rule, not in the headless set, so every DNS aspect (mirror, `forceIpv4`, `fixedIps`, `blockHttps`) applies to the rule's domains on any port, protocol and `network`.

`dns.blockHttps` ([§755], Block HTTPS/SVCB records) is optional: a serverless rule `{rule_set|match, query_type: [HTTPS, SVCB], action: predefined, rcode: NOERROR}` emitted first among the rule's DNS rules (then Force IPv4, then the server or Fixed IP). Apps get no ECH config and send a plain SNI, so the domain rule sees the site name. It takes effect only when the rule has a domain condition (`domain`/`domain_suffix`/`domain_keyword`/`domain_regex`, or any srs rule); otherwise the stored value is kept but ignored. Absent → `false`.

`dns.forceIpv4` ([§256], the older form of IP version «IPv4 only») is optional and is read as `resolve.strategy: ipv4_only` when `resolve.strategy` is absent or `prefer_*`; the editor writes it next to `resolve.strategy: ipv4_only` for older builds and removes it otherwise. The rule's IP version (`resolve.strategy`): `ipv4_only` / `ipv6_only` add an empty answer to IPv6 / IPv4 queries (`ip_version: 6` / `4`) and a `resolve` with that strategy before the route rule; `prefer_*` — the `resolve` only. One empty-answer rule and one `resolve` even when both fields are present. The empty answer suppresses AAAA (IPv6) for the rule's match through a serverless rule `{rule_set|match, ip_version: 6, action: predefined, rcode: NOERROR}` (so the app cleanly takes the A record). It is **orthogonal** to `enabled` and `serverTag` — the suppressor answers locally and needs no DNS server, so a rule may carry `forceIpv4` alone (`enabled: false`, `serverTag: ""`). It is emitted BEFORE the server mirror (the §253 order), after Block HTTPS (§755). No port gate since §755.

`resolve` ([§247]) is optional: the builder emits a non-terminal route rule `{rule_set: <the same headless one>, action: resolve, …}` either BEFORE the terminal route (`only: false`, the flagship case — forcing `ipv4_only` for direct branches) or INSTEAD of it (`only: true`, an advanced fall-through). The gate: for inline rules it is emitted only when the domain group is non-empty (`resolveEligible`); for srs it is always emitted, since a `.srs` may contain domains.

#### `verbatim: true` — a raw sing-box rule (§225)

```jsonc
{ "kind": "inline", "id": "<uuid>", "name": "raw", "enabled": true, "num": 1001,
  "verbatim": true, "body": { "action": "sniff", "inbound": ["tun-in"] } }
```

The former rule kind `json` (the model `CustomRuleJson`). The body goes to the config as
is: `method: drop`, actions other than `reject`, logical rules, `rule_set` in the body.
`body` is one object or, for a rule of several parts (contract 1.1.215), an array of
objects: the parts go to `route.rules` in a row at the rule's place, under one name,
`enabled` and `num`. An array of one object is written as the object; non-objects in
an array are dropped on read, an array without objects drops the record. Text that
parses into neither an object nor an array of objects is
kept as `verbatim: true` without `body` (the build skips it; the text itself is in
`.v0.bak` when it came from 2.23.2).

### `kind: "srs"` — `CustomRuleSrs`

```jsonc
{
  "kind":    "srs",
  "id":      "<uuid>",
  "name":    "<display>",
  "enabled": true,
  "num":     1010,
  "refs":    [ "https://…/a.srs", "https://…/b.srs" ],   // §434 — all rule sets, always a list
  "update_interval_hours": 24,                           // §366 — TTL, written only when not default
  "body": {                                              // no domain matchers — they are in the .srs
    "port": [ … ], "port_range": [ … ], "package_name": [ … ], "protocol": [ … ],
    "network": [ … ], "ip_is_private": true, "wifi_ssid": [ … ], "outbound": "<tag>"
  },
  "dns":     { … },                                      // §117 task 3 + §256
  "resolve": { … }                                       // §247 (as for inline)
}
```

The `.srs` binary itself lives separately in `rule_sets/<id>.srs` (see the [file table](#disk-layout) above).

`refs` ([§434], contract ## 12 / D-100): one rule may carry several rule sets.
The builder registers a `rule_set` per URL (tags `<name>`, `<name>-2`, …) and emits
one route rule with the list of tags; a single URL still emits a string tag. Each URL
has its own cache file: index 0 is `rule_sets/<id>.srs`, index i is
`rule_sets/<id>~<i>.srs`, with its own `.meta.json`. The rule counts as downloaded only
when every file is cached; a partial download keeps the rule off. A legacy 0.12 backup
carries `rules[].ref` (first) plus `rules[].refs` (all, only with 2+), and the importer
reads `refs` before `ref`.

`dns` ([§117] task 3) works as it does for inline, except the mirror references an existing `.srs` tag plus the DNS-safe extra filters (`package_name` and wifi). It only works when the rule set contains domains — an IP-only list never matches in a DNS context.

### `kind: "preset"` — `CustomRulePreset`

```jsonc
{
  "kind":    "preset",
  "id":      "<uuid>",
  "name":    "<display, snapshot of preset.label>",
  "enabled": true,
  "num":     960,
  "ref":     "<preset_id from the template>",
  "vars":    { "<varName>": "<value>", "outbound": "<tag>" }
}
```

`name` is read-only in the UI (🔒) and is periodically synced with `preset.label` from the template. The contents are expanded on every `buildConfig` through `expandPreset` ([§033]). `outbound` is kept in `vars['outbound']` as a universal override ([§033] Expansion §5).

> **§265 — ref-var values do NOT live in `vars`.** When a preset declares a var
> as `{"ref":"<global>"}` (for example `traffic-processing` → `resolve_enabled` /
> `resolve_strategy`), its value lives in the **global** `vars` (top level,
> `setVar` / `getAllVars`) and NOT in the preset's `vars` — one source, so that
> editing it in the rule and in the owning section cannot diverge. The preset's `vars`
> must not contain ref names; `stripRefVarsFromVarsValues`
> (`normalize_pinned_presets.dart`) clears out stuck copies when Routing loads
> (otherwise the subtitle and Debug showed a stale value — `366beec`). See the
> “ref-vars” section of TEMPLATE.md.

### Backward-compat

The 2.23.2 form (`custom_rules`, camelCase keys, `srsUrl` + `srsUrls`, `presetId`,
`varsValues`, `kind: json`, the `target` alias of `outbound`, an absent `kind` = inline) is
read only by the frozen readers of `storage_migration/legacy_form_v0.dart`: the storage
migration and the rules file `format: 1`.

---

## `dns` — [§044], [§061], §439: DNS servers and rules

```jsonc
{
  "servers": [ <server record>, … ],
  "rules":   [ <rule record>,   … ]
}
```

Records of the contract 1.0 dictionary (`lib/models/codec/dns_record.dart`), typed by
the models `DnsServerRef` {inline·preset·template} and `DnsRuleRef`
{inline·srs·preset·template} (`lib/models/dns_ref.dart`). Every consumer — the
resolvers, the builder, the DNS screens, the backup — reads the models through
`settings_storage/network.dart`, not raw maps. Before §439 the key was `dns_options` with
the model's own words (`inline`, `rule`, `presetId`, `varValues`) and a dead `rules_json`.

### `dns.servers[i]`

§680 — the presence of the `dns.servers` key is the "seeded" mark: while it is
absent (the first launch) the resolver seeds the template's servers and writes
the key; once it exists the template servers are never re-added (an empty list
stays empty). New template servers show up in the catalog under (+), not in the
list. Read it with `SettingsStorage.hasDnsServersList()` — `getDnsServers()`
returns `[]` both for a missing key and for an empty list.

```jsonc
{ "kind": "user", "tag": "my-doh", "enabled": true,
  "body": { "type": "https", "server": "1.1.1.1" },     // a partial sing-box server WITHOUT tag
  "description": "…" }                                  // optional

{ "kind": "preset", "ref": "ru-direct:yandex_udp", "enabled": true }   // "<preset_id>:<tag inside the preset>"

{ "kind": "template", "tag": "google_doh", "enabled": true,
  "vars": { "<name>": "<value>" } }                      // §117 — the chosen var values
```

- `template` — a reference to a server from the template ([§117]: a `{vars, server}` wrapper, with the tag in `server.tag`). The user can override `enabled` and `description` and choose var values (`vars`: the `outbound` direction, the IP profile, the domain resolver — see TEMPLATE.md); the body is resolved from the template by substituting the `@var`s (`resolveTemplateDnsServerBody`).
- `preset` — a server declared by a template preset. The identity is `ref` = `<preset_id>:<tag inside the preset>`, split on the first `:`; a server of a `for_each_node` preset (§578, §643) is the exception: its tag is not namespaced (`<node tag>-dns`), so `ref` is the bare tag and no preset id is stored — the DNS screen takes the owner from the expanded preset body; that string is also the server's config tag (the builder namespaces preset tags, `namespacePresetTags`) and the model's `tag`, so `ref` and tag are one string. Auto-discovery fills the preset id when the server is added; a `ref` without `:` (the preset was not found) is the tag, and orphan cleanup follows. A repeated namespace written by early 2.23.3 builds (`ru-direct:ru-direct:dns_ru`) is read as `ru-direct:dns_ru` and never written.
- `user` — a user-defined server (the model's `inline`). `body` is required.

The tag lives **only** at the record level; the builder synthesizes `body.tag` back when assembling the config. **Render order in the UI:** `template` → `preset` → `user`.

### `dns.rules[i]`

```jsonc
{ "kind": "user", "name": "corp", "enabled": true,
  "body": { "domain_suffix": [".corp"], "server": "my-doh" } }   // the sing-box rule; enabled always written

{ "kind": "preset", "ref": "<preset_id>", "enabled": true }

{ "kind": "srs", "name": "<rule-set tag>", "id": "<uuid>",       // an LxBox kind
  "srsUrl": "https://…", "server": "<dns tag>", "rule": { … }, "body": { … }, "enabled": false }

{ "kind": "template", "name": "<template rule name>", "enabled": true }  // an LxBox kind
```

`template` rules — orphan cleanup: when the name is not found in the active template, the entry is discarded in `resolveDnsRulesList`. A `template` record without `enabled` reads as off. `srs` writes `enabled` only when false.

§439: the resolvers keep records of every kind. Before, `resolveDnsRulesList` dropped
`kind: user` as a §033 leftover and `resolveDnsServersList` dropped unknown kinds, and
both saved the result. Two build fixes came with the move to models: a user rule without
an `enabled` key is emitted, and an srs DNS rule reaches the config.

§257/§593: on a `kind: preset` rule record `enabled` is always written as `true` and never
read. The toggle for a preset's DNS block is the magic var `dns_enable`
(`rules[].vars` of the preset rule, see “Magic variables” in TEMPLATE.md). The entry
is only a **positional anchor** for the mirror group (§117) — it decides where the
preset's DNS rules sit inside `dns.rules`. The field stays in the record because it is
part of the contract's record shape; an old file carrying `false` is read as a plain anchor.

### Migration history

- v1.5.x: `dns_options.rules_json` — a single JSON string (`@Deprecated`), ignored since §061.
- v1.6.0 ([§061]): `dns_options.rules[]` — a structured list.
- v1.6.0 ([§043][043-dns]): `dns_options.servers[]` — the first kind refs. Back then tag, description and enabled lived inside `body`.
- v1.6.1 ([§044]): `dns_options.servers[]` — the clean schema. Tag, description and enabled were lifted to the ref level.
- v1.7.x ([§117]): template servers inside the template became `{description, enabled, vars?, server}` wrappers, and the `kind: template` ref gained `varValues`.
- §294: the kind refs typed by `DnsServerRef` / `DnsRuleRef`; the on-disk shape unchanged.
- §228/§229: remapping renamed `preset_id`s inside `custom_rules` (`bittorrent-direct`→`bittorrent`, `private-ip-direct`→`private-ip`, `block_unknown`→`unknown-traffic`); the migration was removed in §229.
- 2.23.3 ([§439]): `dns{servers, rules}` in the contract 1.0 dictionary; `rules_json` removed; the migration of pre-§044 server shapes (`_migrateLegacyDnsServers`) removed — the storage migration drops such records with a warning.

---

## `ping_options` — [§040]

```jsonc
{
  "url":        "https://…",          // global default URL
  "timeout_ms": <int>,                 // global default timeout
  "concurrency": <int>,                // [§713] parallel checks, 1..100; absent = 10
  "presets":   [ … ],                  // pre-built URL-options (template-side)
  "groups": {                          // a per-group override (optional)
    "<groupTag>": {
      "url":        "…"?,
      "timeout_ms": <int>?
    }
  }
}
```

The resolve chain in `HomeController`: `groups[tag]` → root → the template default.

CRUD helpers: `setGlobalPingUrl`, `setGlobalPingTimeout`, `setPingConcurrency`, `setGroupPing`, `clearGroupPing`. All of them are sugar over `getPingOptions` / `savePingOptions`, which read and write the whole object.

**`concurrency` — [§713].** How many servers the home-screen mass ping and the folder's Test servers measure at once. `getPingConcurrency` clamps a stored value into `1..100` and returns `10` when the key is absent or not a number; `setPingConcurrency(null)` removes the key (App Settings → General → Parallel checks → Reset to default). It is global only, there is no per-group override.

**The keys of `groups` are direction tags — [§408] holds them to living ones.** A key
counts as living when a direction with that `tag` exists (in any state, enabled or not)
or when it is that direction's urltest twin `<tag>-auto` — the same reading of "a
reference to a direction" the other heals use (§248). The UI only ever writes a plain
selector tag (the ping dialog keys the map by `state.selectedGroup`, which comes from
`selectorGroupTags` — selectors only, so never a chain and never a twin), but
`PUT /settings/ping_options/groups/{tag}` does not validate the tag and a hand-edited
backup carries whatever it carries.

The invariant is kept at two points:

- **Deleting a direction** drops its key and its `<tag>-auto` key in the same
  transaction that heals the other four kinds of reference (`route_final` and a rule's
  `outbound`, the detour references, `include[]`, the chain positions) — one write to
  disk. Unlike those four, the drop is **not** reported back to the user: they change the
  route, this only changes how the nodes of a direction that no longer exists were being
  measured. **Disabling** a direction and clearing its detour flag leave the override
  alone, exactly as they leave `include[]` alone (§393 A3): disabling is reversible,
  and switching the direction back on must return what was there.
- **Loading the set of directions** prunes orphans — any key with no living tag behind
  it. It runs inside `migrateDirectionsIfNeeded`, which every load path goes through
  (app start, an internal backup restore, `/backup/import`), for the same reason the
  "`vpn-1` exists" invariant lives there. There is no separate one-shot with its own
  guard on purpose: a restored archive brings `ping_options` back whole (it is in the
  §221 allowlist), and a guarded one-shot would have run once, before the restore, and
  never again. No ordering hazard: `directions` and `ping_options` share the one storage
  file and one `_load()`, so the set of directions is already final when the prune reads
  it.

Whenever the last key goes, the `groups` container goes with it rather than staying `{}`
— `ping_options` reaches the backup and `/state/storage`, where an empty container would
read as "there were per-direction overrides and they were all reset" rather than the
plain truth that there never were any.

**A `groups` entry travels in the portable backup too — [§409].** It rides inside the
direction it belongs to, as `directions[].ping_url` / `directions[].ping_timeout_ms`
(contract 0.12.6, declared in the schema and applied by LxBox only; the launcher carries
them silently). A missing key means there is no override; an empty URL or a
non-positive timeout is never written. Not to be confused with `auto.url` /
`auto.idle_timeout` of the same record: those configure the kernel's urltest twin, these
are the app's own measuring budget. On import the fields land in `groups[tag]` only for
directions the file actually **created** — a record whose tag is taken is skipped whole
(`backup_direction_exists`), and its budget is skipped with it, so a file never rewrites
the settings of a direction it did not create. The global `url` / `timeout_ms` are not
part of this: they are an app setting, and their home in the portable format is `vars`.

---

## `tun_apps` — [§046]

OS-level split tunneling: which applications go through the VPN tun and which go direct over cellular or Wi-Fi (bypassing sing-box entirely).

```jsonc
{
  "mode": "off" | "allow" | "deny",
  "packages": ["com.example.app", "ru.tinkoff.investing", ...]
}
```

| `mode` | What lands in `inbound[type=tun]` of the final config | Effect |
|---|---|---|
| `"off"` | (nothing is written) | Every app goes through the tun (the Android default) |
| `"allow"` | `"include_package": [...packages]` | Only the listed apps use the tun. The rest go direct |
| `"deny"`  | `"exclude_package": [...packages]` | Everything EXCEPT the listed apps uses the tun |

**The native layer** (`BoxVpnService.kt`) reads `options.includePackage` / `excludePackage` from libbox and calls `VpnService.Builder.addAllowedApplication` / `addDisallowedApplication`.

**The default for existing users** is `{mode: "off", packages: []}`, for backward compatibility. The migration runs unconditionally on the first `_load()` after an upgrade.

**Exposed in `/state/storage` with no scrubbing** — package names are not sensitive.

CRUD: `getTunApps()` / `setTunApps()` (a whole-object replace). API: `GET/PUT /settings/tun_apps` ([the Debug API reference](api/debug-api-reference.md)).

**Interaction with `package_name` rules in `rules`:** apps in the allow list (or outside the deny list) go through the tun and are then subject to the routing rules; apps outside the tun never reach sing-box at all, so no rule can affect them.

---

## `vpn_mode` — [§119]

The VPN's operating mode (how inbound traffic is treated): how the core captures traffic.

```jsonc
{
  "mode": "vpn" | "proxy" | "vpn_proxy",
  "proxy_protocol": "mixed" | "http" | "socks",
  "proxy_port": 2080,
  "proxy_listen": "127.0.0.1",           // any valid IPv4; anything invalid becomes 127.0.0.1
  "proxy_auth_enabled": true,
  "proxy_username": "user",
  "proxy_password": "<32 hex chars, or empty>"
}
```

`proxy_protocol` is the sing-box inbound `type` of the local proxy: `mixed` (HTTP plus SOCKS5 on one port, the default), `http` (HTTP only) or `socks` (SOCKS5 only).

| `mode` | The inbounds of the final config | `VpnService.establish()` | Effect |
|---|---|---|---|
| `"vpn"` | `tun-in` (auto_route) | yes | all system traffic goes through the tun (the current behaviour, **the default**) |
| `"proxy"` | `mixed-in` (no tun) | **no** (libbox never calls `openTun`) | a local HTTP+SOCKS port; applications are configured manually |
| `"vpn_proxy"` | `tun-in` + `mixed-in` | yes | system-wide capture AND a local port at the same time |

**The builder** (§120). The imperative `applyVpnMode` / `post_steps/vpn_mode.dart` has been **removed** — the whole inbound structure is now assembled declaratively:
- `proxy` yields only `mixed-in` (no `tun-in`); `vpn_proxy` yields `tun-in` plus `mixed-in`.
- `mixed-in` = `{type:mixed, tag:mixed-in, listen, listen_port, users?}`.

**Auth.** `users:[{username,password}]` is written only when `effectiveAuth && password != ""`. For any **non-loopback** listen address the auth is forced on (§120): a proxy reachable from the LAN without a password would be an open relay. The password can still be cleared by hand: the proxy then works without one, and the mode screen shows an orange warning under the field.

**Changing the mode changes the inbounds, so the VPN restarts fully** (inherited from the config-dirty machinery: the home banner's Apply, or a restart).

**The default for existing users:** an absent key means `mode=vpn` (the current behaviour), so no migration is needed.

CRUD: `getVpnMode()` / `setVpnMode()` (a whole-object replace).

**Native:** nothing changed in Kotlin — the proxy mode is achieved purely through the config (the foreground service, `protect` and the overrides stay as they were).

---

## `warp_account` — [§025]

The cached registered Cloudflare WARP account (the “Get WARP” button). The private key is generated on the device and never leaves it.

```jsonc
{
  "priv_key": "<base64 X25519 — A SECRET, never log it>",
  "peer_pub": "<base64 peer public key>",
  "client_v4": "172.16.0.2",
  "client_v6": "2606:4700:110::…",
  "client_id": "<base64, 3 bytes → the WireGuard reserved field>",
  "account_id": "…",
  "device_id": "…",
  "token": "<bearer — A SECRET, never log it>",
  "endpoint": "engage.cloudflareclient.com:2408",
  "created_at": "<ISO8601>",
  "license": "<a WARP+ key, or null>",
  "warp_plus": false
}
```

**Its purpose is idempotency.** On a repeated “Get WARP” (`reuse=true`, the default) the account is reused instead of registering a new one; *Re-register* creates a fresh one.

**Secrets.** `priv_key` and `token` are real secrets inside the app's local file. They are masked in logs and in the UI, but deliberately **not** scrubbed in `/state/storage` — see [Debug API exposure](#debug-api-exposure).

**`reserved`.** The `client_id` (base64, 3 bytes) is carried to the sing-box endpoint as a per-peer `reserved: [b0,b1,b2]`. Without it WARP drops the traffic.

CRUD: `getWarpAccount()` / `setWarpAccount(account?)` (null clears it). See [features/025](spec/tasks/025F-warp-integration/spec.md).

---

## `masque_account` — [§130]

The cached registered MASQUE-WARP account (Cloudflare's QUIC/CONNECT-IP transport, the flagship of v2.9.0). **A separate key pair** from the WireGuard one.

```jsonc
{
  "priv_key_der":  "<base64 DER — A SECRET, never log it>",
  "server_pub_der":"<base64 DER peer public>",
  "client_v4":     "…",
  "client_v6":     "…",
  "server":        "162.159.198.1",       // data-plane endpoint IP
  "port":          443,
  "device_id":     "…",
  "token":         "<bearer — A SECRET, never log it>",
  "created_at":    "<ISO8601>",
  "sni":           "…",
  "idle_timeout":  "…",
  "keep_alive":    "…"
}
```

**Secrets.** `priv_key_der` and `token` are real secrets in the local file; they are masked in logs (`AppLog`) and in the UI.

**§393 — the `network` key is gone from here.** The HTTP version (`h3`/`h2`) is a property of a node rather than of the registration, and it now lives in the node's `vhttp`.

**Not config-significant** — a MASQUE node reaches the config through an ordinary `UserServer` (a `type:masque` outbound from `MasqueSpec`; the build writes it as `masque-client` for core 1.15), so the account itself does not mark the config dirty.

CRUD: `getMasqueAccount()` / `setMasqueAccount(account?)` (null clears it, via `.remove('masque_account')`). It is part of the backup allowlist (`backup_service`).

> **Both of the debts noted here have been settled (§219).** `masque_account` is now present in `SettingsStorage.allowedTopLevelKeys` as well as in `backup_service`, so a backup import no longer drops it. The fact that `GET /state/storage` does not scrub `warp_account` / `masque_account` is a **deliberate decision**, not an oversight: the Debug API grants root access to secrets by design (`GET /backup/export` returns `exportRaw()` verbatim), so masking here would protect nothing while making diagnosis harder. Do not add scrubbing for these keys as a “security fix” — see [Debug API exposure](#debug-api-exposure).

---

## `wifi_history` — [§051] Phase 3

A JSON-encoded array of the networks the user has actually visited, used by the custom-rule editor (`Pick saved` picker) so that Wi-Fi rules can be written without typing an SSID by hand.

```jsonc
[
  {"ssid": "HomeWiFi", "bssid": "aa:bb:cc:dd:ee:ff", "last_seen": "2026-05-10T12:34:56.789Z"},
  {"ssid": "OfficeWiFi", "bssid": "11:22:33:44:55:66", "last_seen": "2026-05-09T08:15:32.000Z"},
  ...
]
```

| Field | Type | Notes |
|---|---|---|
| `ssid` | String | Required. Not normalised (case-sensitive — providers do it both ways). |
| `bssid` | String | May be empty. On upsert it is normalised to **lower case** and trimmed. The composite key is `(ssid, bssid)`. |
| `last_seen` | String (ISO-8601 UTC) | When it was last observed. `addToWifiHistory` refreshes it on upsert. |

**Capped at 50 entries** (the `_wifiHistoryCap` constant). LRU eviction, newest first (inserted at index 0), and the oldest falls off the tail on overflow.

**Where the entries come from:**
1. **Auto-record** (`auto_record_wifi_history=true`) — the native `WifiNetworkObserver` through a `NetworkCallback` listener. A stickiness debounce: the network is recorded only after more than 5 minutes on it.
2. **Manual** — from the editor UI: the `Add current` button (which reads sing-box's `readWIFIState` directly) and `Pick saved` (which picks from existing entries).
3. **The Debug API** — `POST /wifi_history` (for test fixtures, restores and the like) — see the [Debug API reference](api/debug-api-reference.md#wi-fi-history--wifi_history).

CRUD: `getWifiHistory()` / `addToWifiHistory(ssid, bssid)` / `removeFromWifiHistory(ssid, bssid)` / `clearWifiHistory()` in `SettingsStorage`.

**A privacy default** — `auto_record_wifi_history=false`. The user opts in through App Settings → Diagnostics. Silent network logging would be a privacy smell.

**Exposed in `/state/storage` with no scrubbing** — an SSID or BSSID is not sensitive in a settings context (if it is already visible in the rules, hiding it here would achieve nothing).

---

## `native_prefs` — [§189], a mirror of `boxvpn_boot.*`

A JSON mirror of the Android prefs that historically lived **only** in the native
`SharedPreferences` (`boxvpn_boot.*`). The implementation is `lib/services/settings_storage/native_prefs.dart`.

```jsonc
{
  "auto_start":        false,    // auto-start the VPN at boot
  "keep_on_exit":      true,     // §188 — do not kill the tun on a swipe-kill (default ON)
  "background_mode":   "never",  // never | lazy | always — the tunnel's Doze behaviour
  "core_logs_enabled": false,    // forwarding of the sing-box logs into Dart
  "allow_bypass":      false,    // §069 — Allow VPN bypass
  "auto_redirect":     false,    // auto-redirect
  "memory_limit":      "auto",   // §271/§705 — memory threshold on the core's runtime memory (core lx.29+; whole process before): auto (none) | MB as a string; legacy "off" is read as auto
  "notification_stop":    true,  // §707 — the buttons of the VPN notification; the notification
  "notification_restart": true,  //   updates at once on a change
  "notification_send":    true,
  "app_theme_mode":    "system"  // §707 — system | light | dark; in the backup, not mirrored to Kotlin
                                 //   (the native window follows the system night mode)
}
```

**The model is “disk is the truth, memory is a working copy”.** This section of
`lxbox_settings.json` is the **source of truth** (the disk). The native
`SharedPreferences` (`boxvpn_boot.*`) are a **working copy in memory**, needed for the
**Dart-less moments** when the Flutter engine is unavailable: `BOOT_COMPLETED`
(`BootReceiver`), a swipe `onTaskRemoved`, and `openTun` / `establish`. The native side
reads its own copy synchronously and **never writes the JSON** (the single exception is
the bootstrap seed, below).

**The write path is write-through.** Any `setX` writes to the JSON first and then
mirrors into native over the method channel. Every writer — the UI
(`vpn_mode_tab` / `settings_screen` / `app_settings_screen`), the import
(`backup_service`) and the Debug API handlers — goes through the single door
`SettingsStorage.setNativeBool` / `setNativeBackgroundMode` / `setNativeMemoryLimit`
(§271: native applies the limit to the running core immediately through
`Libbox.reloadSetupOptions`). Native writes that bypass this layer are ephemeral: the
`sync` at startup (below) rolls them back on the next launch.

**At startup** (`SettingsStorage.bootstrapAndSyncNativePrefs()`, called from
`main.dart` before the UI):
- if the `native_prefs` section is absent (the first launch after §189) → **bootstrap**:
  seed native ⇒ JSON (the only case of a native⇒JSON write);
- if it is present → **sync**: JSON ⇒ native, so the disk overwrites memory for any
  diverging key and the divergence repairs itself.

**Backup.** The block has one serializer — `SettingsStorage.exportNativePrefsBackup()`
/ `applyNativePrefsBackup()`: the field set, the defaults and the types live in one
place (`native_prefs.dart`). `backup_service` and the Debug handler delegate to it (they
used to duplicate it). The wire keys are stable, so old backups still import. The derived
`has_tun` (below) is **not** part of the backup block — it is a computed value, not a
setting.

> **`has_tun` ([§192]) — a seventh native key, NOT in the JSON section.**
> `boxvpn_boot.has_tun` (default `true`) is **derived** from [`vpn_mode`](#vpn_mode--119)
> (§119): `vpn` and `vpn_proxy` yield `true`, `proxy` yields `false`. It is mirrored when
> the mode changes (`vpn_mode_tab._setMode` → `SettingsStorage.setNativeHasTun`) and at
> startup (`bootstrapAndSyncNativePrefs`). It gates `VpnService.prepare()`: in proxy mode
> `prepare` is never called (it would pointlessly claim the VPN slot and revoke whatever
> VPN is active). The gate sits at six entry points (the `BootReceiver.hasTun(...)`
> check). Being a computed value, it lives only in native (`boxvpn_boot.has_tun`) and is
> **not** stored in the JSON `native_prefs` section — it is recomputed from `vpn_mode`.

> **`app_language` and `last_pushed_locale` ([§279]) — two more native keys NOT in the
> JSON section.** `boxvpn_boot.app_language` is a derived cache of the
> [`vars.app_language`](#vars--template-vars--app-flags) var (the JSON var is the source
> of truth; the cache is re-pushed by `setAppLanguage` and
> `bootstrapAndSyncNativePrefs`); the native surfaces (the notification shade, the QS
> tile, the shortcuts) need it while Flutter is dead. `last_pushed_locale` (in Kotlin's
> cache `lxbox_native_cache` since §707) holds the last value the app itself pushed into `LocaleManager` (Android 13+) and
> anchors the three-way “system versus storage” reconciliation. Both are a documented
> exception from `NativePrefsKeys`: membership would export them into the backup's
> `vpn_settings` block as a second representation of one setting (the backup home of
> `app_language` is `vars` alone).

---

## `directions` — [§125], the routing directions (template→storage)

The directions moved out of the static `wizard_template.json`
(§267 — `group_templates` plus `default_directions`; before §267 it was `preset_groups[]`)
and into storage. The template became a **seed** — the defaults for the first launch.
After the migration the set of directions lives in `directions[]` and is edited by the user
(Routing → the Directions tab → the direction editor).

- `tag` is the **immutable** id. It is generated on creation (the first free `vpn-N`) or
  supplied by the user — §393 lifted the fixed `vpn-1..vpn-10` vocabulary, so any tag is
  accepted as long as it is non-empty, not reserved (`direct-out`, `block`, `dns-out`…),
  not already taken and not colliding with an existing `<tag>-auto` twin (the rejection
  carries a machine reason: `empty` | `reserved` | `duplicate` | `auto_twin`).
  The user only edits `label`. The tag is the stable key for
  references (`route_final`, `ping_options`, a custom rule's outbound, a detour), which is
  exactly why it is read-only after creation; renaming a direction means changing its
  `label`. §405 — `label` is declared in the backup schema and
  **only LxBox applies it** (the "Support" column of the contract's `docs/BACKUP.md` §2, D-094):
  the launcher has no second name for a direction, so it neither applies the key nor
  warns about it — it carries it through silently.
  §274 — the `⚙ ` prefix in `label` is reserved as the detour-direction marker (like the
  ⚙ mark in detour server tags): flipping the `detour` flag renames the direction (set →
  `⚙ <label>`, unset → the prefix is stripped), and the normalisation lives in
  `Direction.copyWith` / `fromJson` (covering the editor, the Debug API and restores).
- `vpn-1` is privileged by product decision: always `enabled`, undeletable, and the
  default `route_final`. §393 removed the cap: there is **no limit** on the number of
  directions.
- `auto` (nullable) holds the urltest twin's parameters. `null` means the auto
  checkbox is OFF and `<tag>-auto` is not emitted. `auto.tag` is NOT stored (it is
  derived as `${tag}-auto`). The full shape: `{url, interval, tolerance, idle_timeout,
  interrupt_exist_connections, mode, balancer:{pool, pool_tolerance,
  sticky_hash[]}}`. The §208 fields — `mode` (`least_test` by default, or
  `round_robin`) and `balancer` (`pool` ≥ 1, default 3; `pool_tolerance`, a uint16,
  default 0; `sticky_hash[]` drawn from `process` / `domain` / `base_domain` /
  `base_domain|process|dest_ip` / `source_ip` / `dest_ip` / `dest_port` (other elements
  and chains are kept as written), default `[process,base_domain|process|dest_ip]`
  (`[process,domain]` before 21.12.2026), with `[]` meaning stickiness off) — are
  **always** serialized into storage, but the builder emits `mode` and `balancer` into
  the core's config **only** for `round_robin` (a `balancer` without round-robin kills
  the core's startup). An empty `sticky_hash` reaches the config as the sentinel
  `["none"]` (stickiness disabled, per the core's SPEC 019 contract).
- `detour` (a bool, default `false` — an absent key reads as false, and there is no
  migration; §248/§274) is **permission** to pick the direction as a detour target for
  servers, folders and subscriptions (the reference value is the `tag`; the §239 picker
  offers only flagged directions). Its role in rules is orthogonal: a flagged direction
  remains a valid target for `route_final` and for a custom rule's outbound (§274
  removed both the mutual exclusion of the roles and the `detour ⇒ include_block=false`
  invariant). Since 2026-12-13 `vpn-1` may carry the flag too and it is read as written;
  older versions drop it on read. A detour save that would leave `vpn-1` without servers
  is refused at save time (UI and Debug API), not on read.
- **Resolution in the builder**: every enabled direction emits a selector `<tag>` holding
  the nodes that survive `node_filter` (a regex over the final tag, §048 style) plus the
  `direct-out` and `block` options (per `include_direct` / `include_block`, §201); when
  `auto != null` and the node set is non-empty it additionally emits the urltest
  `<tag>-auto` (the direction's nodes only, with no direct/block/auto). `default` is the
  first node whose tag matches `default_filter`. An empty or invalid regex means all
  nodes.
- **Inversion through `node_filter_invert`** (§197): `true` puts into the direction the
  nodes whose tag does **NOT** match `node_filter` (an excluding filter). An empty
  `node_filter` makes the inversion moot (all nodes). Example: `node_filter:"bypass"`
  with `node_filter_invert:true` yields every node except those containing “bypass”.
- **An empty set after filtering** (the regex or the inversion cut everything) yields
  the fallback selector `outbounds: ["block","direct-out"]` with `default: "block"`
  (§201 — blocking is safer than letting traffic out past the VPN; direct stays as an
  option). The builder also writes a warning into the config banner (§200) when the
  subscription did have nodes. `block` is always present in `config.outbounds[]` as a
  system outbound and is valid as a `route_final`.
- **The migration** (one-shot, guarded by `directions_migrated`) seeds from
  `template.groupTemplates` (§267): `default_directions[i].default_enabled` or the legacy
  `enabled_groups[]` become `enabled` (vpn-1 is forced to true); `direction.include ∋
  direct` becomes `include_direct`; `direction.include ∋ auto` becomes `auto` from the
  auto template (the `@urltest_*` vars); and `default_filter` is `''`. The global
  `✨auto` preset is **not** migrated (it is no longer a direction — each direction makes
  its own twin). `enabled_groups[]` is deprecated once the migration has run.
- **§393 A2 — the key rename.** The list used to live under `channels` with the guard
  `channels_migrated`. Since §439 the rename belongs to the storage migration
  (`migrateStorageDoc`): on the file in `_load()` and on the import boundaries (internal
  backup, Debug API `/backup/import`) before `replaceRaw`, `channels` /
  `channels_migrated` become `directions` / `directions_migrated` when the new names are
  absent (the new name wins; a legacy pair next to a list sets the guard). A merge then
  works on the single `directions` name: live directions stay, the archive's new tags
  are appended (§633; before it the archive replaced the live list). The
  legacy pair is **not** in any allowlist. `migrateDirectionsIfNeeded` has three
  branches: `directions` present → no-op; `directions_migrated == true` with no list →
  migrated-and-empty, stamp the marker but do **not** re-seed; otherwise → seed from the
  template. `applyImport` still runs it right after `replaceRaw` — it covers the
  fresh-seed case when the archive carried no directions at all. Export writes the new
  names only.
- **Reference degradation** (healing): once a direction stops being a valid target of a
  given kind, references of that kind are healed straight in storage, **irreversibly**
  (§202 decision B, extended by §248 and adjusted by §274). Rule references
  (`route_final`, a custom rule's outbound) become `vpn-1` on deletion or disabling
  (setting the detour flag is NOT a heal trigger — per §274 the direction remains a rule
  target); detour references (`detour` of a source or a folder member) are removed (None)
  on deletion, disabling or clearing the detour flag. A “reference to a direction” is a
  root link `{tag}` with its `tag` OR `<tag>-auto`; a pair `{folder_id, tag}` addresses a
  node of a container and is never a direction (D-112), so healing leaves it alone. A backup restore does not
  re-run healing (the degradations are accepted — the builder collapses danglers at build
  time). Legacy `✨auto` references fall under the same rule. Details:
  [`spec/tasks/248F-detour-channels/`](spec/tasks/248F-detour-channels/).
- CRUD: `getDirections` / `setDirections` / `addDirection` / `updateDirection` /
  `deleteDirection` (throws for vpn-1) / `migrateDirectionsIfNeeded`.
- ⚠ **Mutate through `services/direction_mutations.dart`**, never directly (§275):
  `DirectionMutations.add/update/delete` perform the storage heal and the mirroring resync
  of the controller's in-memory `_entries` as one operation — otherwise the next
  `_persist()` resurrects the healed detour references. `addDirection`, `updateDirection`
  and `deleteDirection` are marked `@visibleForTesting`: calling them from `lib/` past the
  service is an analyze error. `setDirections` is a raw bulk overwrite with no healing
  (for persisting the whole list).

Specs: [`docs/spec/tasks/125F-configurable-channels/`](spec/tasks/125F-configurable-channels/),
[`docs/spec/tasks/248F-detour-channels/`](spec/tasks/248F-detour-channels/)
(the detour layer).

---

## `mixins` — §704, user inserts into the final core config

A list of stored operations over the final config, applied in list order as the
last build step (`applyMixins`, `lib/services/mixins/mixin_apply.dart`): after
`sanitizeOutboundGraph`, before `validateConfig`. No key = no mixins (`setMixins([])`
removes the key).

```jsonc
"mixins": [
  {
    "id": "uuid-v4",                          // generated; a backup import assigns a new one
    "name": "Hijack DNS from dns-in",         // may be empty: the list shows "target → op"
    "enabled": true,                          // a disabled mixin is skipped by the build
    "target": "route.rules[action=hijack-dns]", // path language of spec 704 §3; "" = the root
    "op": "before",                           // append|prepend|before|after|set|merge|remove
    "value": {"inbound": ["dns-in"], "action": "hijack-dns"} // any JSON; remove: true or ["key", "a.b"]
  }
]
```

- Writes go through `SettingsStorage.setMixins` (the whole list) and mark the
  config dirty (§113, config-significant). Reading is tolerant: a missing `id`
  gets a new one, broken fields fall back to defaults, an unknown `op` survives
  reading and becomes a build issue.
- A mixin that fails (no match, wrong target type, unparsable path, a duplicate
  tag in `inbounds` / `outbounds`+`endpoints` / `dns.servers`) is a fatal
  `MixinIssue` (`lib/models/validation.dart`) carrying `mixinId`: the config is
  not built, the mixin stays enabled.
- Backup category: Routing. LX Backup: root section `mixins` without `id`.
- Debug API: `/mixins` CRUD (`docs/api/debug-api-reference.md`).

Spec: [`docs/spec/tasks/704-config-mixins.md`](spec/tasks/704-config-mixins.md).

---

## Chains — `kind: chain` in `sources[]` (§393 C, SPEC 110)

A chain is a **source** — the same kind of thing as a subscription or a standalone
server, not a direction. It holds an explicit route (`you → hop 1 → hop 2 → …`)
and is emitted as one outbound of type `chain`. The model is `SourceChain`
(`models/source_chain.dart`); the record codec is `codec/chain_record.dart`.

```jsonc
{
  "kind":    "chain",
  "tag":     "chain-1",
  "enabled": true,
  "label":   "Work",                                     // LxBox, only when set
  "body":    { "type": "chain", "idle_timeout": "5m", "strip_evasion": false,
               "strip": { "tls.fragment": true }, "rewrite": { … } },
  "hops":    [ { "folder_id": "<subscription id>", "tag": "NL-1" }, { "tag": "Tokyo" } ]
}
```

Chain records sit in `sources[]` among subscriptions, servers and folders, in
the user's list order (BACKUP §4: the record order is normative). There is no
separate key and no position field: before §439 the list was `chains[]` with an `order`
index into the common source list, and the migration placed the records by that order
(at the tail). §509 stopped collapsing a later save back to that tail. §524 removed
the last reason it could come back: a chain is an ordinary member of the one
in-memory list (`ChainEntry`), so a save writes the array whole, in list order.

**A chain is a source, the same genus of thing as a standalone or auto server**
(owner, 24.09.2026). In a backup export it therefore rides the **Server lists**
category, not Routing (`services/backup_service.dart`). Reading an
older archive that was exported under Routing is unchanged: the chains live in
the same `sources[]` key either way.

- `tag` — the future outbound's tag, and the record's id. **Immutable** after
  creation, like `Direction.tag`: direction filters, `route_final` and the
  positions of *other* chains reference it. A tag is validated against **both**
  chains and directions — two outbounds sharing a tag kill the config.
- `label` — display name; empty falls back to `tag` (inventing a name for a chain
  the user did not name would lie about its contents). §405 — applied **only by
  LxBox**.
- `enabled` — a disabled chain is neither emitted nor pooled, like a disabled
  subscription. A reference to it from another chain degrades **that whole chain**
  (`chain_hop_missing`): a route missing a hop is a different route.
- `hops` — NodeLinks (see [Node references](#node-references--nodelink-439-d-112)) **in
  packet order**: `[0]` is the first hop from the client, the last one is the address
  the destination sees. This is deliberately **not** “who goes through whom” —
  `detour`'s arrow points the other way, and confusing the two builds a *working but
  wrong* route (SPEC 110 T3), a mistake the user only notices by geolocation. A
  position may be a node, a subscription group, a direction, a template service tag,
  or **another chain** — the latter only at position 0 and only one declared **above**
  in the list; that ordering is what rules out cycles between chains.
  The core's invariants (`protocol/chain/chain.go`): at least two positions,
  non-empty, no duplicates, no self-reference. Breaking **any** of them stops the
  **whole config** from starting, not just the one chain — hence `chainEmitError`
  checks them and a chain that fails is not emitted at all. A position that does not
  resolve at build drops the chain too.
- `body.idle_timeout` — how long a link with no live connections survives. Empty = the
  core's default (5m), `"0s"` = live until shutdown.
- `body.strip_evasion` — whether to strip one-sided DPI-evasion tricks off the links.
  Nullable for **tristate**, not for decoration: absent = the core's default (true),
  `false` = the user turned it off explicitly (the key is written). A plain bool could
  not tell the two apart, and an explicit “off” would silently become “default” if the
  core ever flipped its default.
- `body.strip` — a targeted patch on top of `strip_evasion`: `false` = do not strip,
  `true` = strip additionally. Keys only from `kChainStripKeys`
  (`tls.fragment`, `multiplex.padding`, `xhttp.padding`, `tls.utls`).
- `body.rewrite` — a JSON merge-patch (RFC 7396) over a node's options, keyed by
  outbound type, applied to links (position 1 onwards) after `strip`. **Not editable
  through the form and not meant to be**: a reduced form would silently drop an
  arbitrary patch across every protocol type. A `null` inside the patch **deletes** the
  key (RFC 7396), so it is stored and round-trips verbatim, with no “empty cleanup”.

The invariant “a position may reference only a chain **above**” is computed over the
mutual order of chains: a subscription between two chains is legal and breaks
no reference. The Servers screen draws the records in `sources[]` order.

**Core requirement**: `type: chain` needs sing-box-lx **v1.14.0-lx.27** or newer.

**Heal on deletion**: deleting a node or a source removes its **positions** from every
chain that used them through the node-link registry, and the Servers screen names the
affected chains — a route that silently got shorter must be noticed. A chain that drops
below two positions is not emitted until repaired. Deleting a chain on the Servers
screen removes its positions from other chains (§393 D2); `DELETE /chains/{tag}` in the
Debug API does not and lists them in `dangling_refs`. A subscription refresh never
touches positions.

**In backup**: the LX Backup 1.0 ([§438], §439) carries the record as is, `label`
included: it is an LxBox-side field declared by contract 1.0.1 (`BACKUP.md` §2), the
launcher ignores it, and a file without it does not reset the label of a matching
chain. Chains merge by `tag`; a local chain wins over an arriving namesake,
with a warning. A legacy 0.12 file carries a root `chains[]` section (contract 0.7.1).

---

## Other top-level keys

| Key | Type | Purpose |
|---|---|---|
| `route_final` | `String` | An override of `route.final` on top of the template (the chosen default outbound). `''` means the template default. A dangling reference (a deleted direction, or the legacy ✨auto) becomes `vpn-1` at build time (§125). |
| `enabled_groups` | `List<String>` | §125, **DEPRECATED** — replaced by `directions[]`. Read only by the one-shot migration; on disk it is harmless debris. |
| `last_global_update` | `String` (ISO-8601) | **LEGACY** (§593) — once the timestamp of the last global subscription refresh (§010F). The app neither writes nor reads it any more; it stays in the import allowlist so that an old storage file or backup carrying it is accepted without an “unknown keys” warning. |
| `presets_migrated` | `bool` | §159 — the “default presets have been seeded” guard (the fresh-install seed). The key's name is historical (it used to drive a legacy migration) and was reused so that users who had already migrated would not be seeded twice. `SettingsStorage.seedDefaultPresets` sets it to true (§644): the seed runs at app start, before every config build and on the Routing screen, so a Connect before the first Routing visit already gets the `default: true` presets; a preset already in `rules` is not duplicated. |
| `late_presets_seeded` | `List<String>` | §578 — the ids from `kLateDefaultPresetIds` (today `tailscale`) for which the one-time step `SettingsStorage.seedLateDefaultPresets` has run. The step adds a preset the template declares `default: true` to an install that already had its defaults seeded (`presets_migrated`), enabled and with the template's `num`, then records the id here: a preset the user deleted does not come back. A fresh install marks every late id as done in its first seed. The step runs before the build reads the rules and on the Routing screen. |
| `interrupt_connections_on_switch` | `bool` | **LEGACY** (§143 §9) — the removed VPN Settings → System toggle “Interrupt connections on switch”. The core drops a direction's connections on a switch by the direction's own `interrupt_exist_connections`. The one-time step `SettingsStorage.migrateInterruptOnSwitchIfNeeded` (in `main()` after the directions seed and in `BackupService.applyImport` after a restore) turns `interrupt_exist_connections` on in every direction where it is `false` when the key is `true`, then deletes the key whatever its value. The key stays in the import allowlist so that an old backup carrying it is accepted without an “unknown keys” warning. |
| `node_sort_mode` | `String` | §100 — the chosen node sort mode: `defaultOrder`, `latencyAsc`, `nameAsc` or `manual`. `''` means the template default. CRUD: `getNodeSort` / `setNodeSort` (written as a pair with `node_manual_order`). |
| `node_manual_order` | `List<String>` | §100 — the manual order of node tags (relevant in manual mode). Written together with `node_sort_mode`. |
| `profiler_retention_sec` | `int` | §044 — the retention window of the profiler's live journal (the rolling buffer), in seconds. Default `600` (10 minutes), the UI offers 60/600/3600, and valid values are `> 0`. **NOT** config-significant. CRUD: `getProfilerRetentionSec` / `setProfilerRetentionSec`. |
| `editor_magnifier` | `bool` | §660 — the selection magnifier of the code editor (sora), one setting for the whole app; the ⋮ menu of any editor toggles it. Default `true` (a missing key reads as `true`). **NOT** config-significant. Travels in the backup with the app settings. CRUD: `getEditorMagnifier` / `setEditorMagnifier`. |
| `editor_text_size` | `int` | §767 — text size correction of the code editor (sora) in logical pixels, from −4 to +8, added to the size each screen sets (the result is at least 8); one setting for the whole app, the Text size row in the ⋮ menu of any editor changes it. Default `0` (a missing key reads as `0`). **NOT** config-significant. Travels in the backup with the app settings. CRUD: `getEditorTextSize` / `setEditorTextSize`. |
| `node_budget` | `int` | §714 — the app-wide node budget: manual servers, enabled folder members and the nodes of enabled subscriptions together. Manual nodes are taken first and never cut; the rest is shared between enabled subscriptions equally with redistribution, and a subscription above its share keeps its first nodes (referenced nodes first) — the cut happens in the parse worker. Absent key = `1000`; a value below `1` reads as `1`; no upper limit. Changing it re-cuts subscriptions from the body cache. Travels in the backup with the app settings; not in LX Backup (its schema has no app-settings slot). CRUD: `getNodeBudget` / `setNodeBudget(null)` removes the key. |
| `home_filters` | `object` | Task 083 (changed 2026-12-03) — the filters of the Home node list, kept across restarts. `directions` maps a Direction tag to its match filters: `regex`, `regex_invert`, `protocols`, `protocols_invert`, `variants`, `variants_invert`, `subscriptions`, `subscriptions_invert`, `ping` (the raw text), `ping_enabled`; a Direction with nothing set is absent. `detour_enabled`, `detour_hide` and `show_non_matching` are the shared toggles. Written 500 ms after the last change, and at once when the app goes to the background. Deleting a Direction removes its entry. **NOT** config-significant. A device-local screen state like `native_prefs`: in no backup category, so never exported; skipped silently on import and kept by a replace. For the same reason it is not in `allowedTopLevelKeys`. CRUD: `getHomeFilters` / `setHomeFilters`. |
| `mixin_target_suggestions` | `bool` | §704 — the autocomplete suggestions under the Target field of the mixin form; the icon at the right of the field toggles them. Default `true` (a missing key reads as `true`). **NOT** config-significant. Travels in the backup with the app settings. CRUD: `getMixinTargetSuggestions` / `setMixinTargetSuggestions`. |
| `home_show_speed` | `bool` | §800 — the ↑ / ↓ chips of the home traffic bar show the current speed (`true`) or the session volume (`false`); a short tap on the bar toggles it. Default `false` (a missing key reads as `false`). **NOT** config-significant. Travels in the backup with the app settings. CRUD: `getHomeShowSpeed` / `setHomeShowSpeed`. |
| `urltest_passive_check` | `bool` | **Retired (§611)** — was §272 passive health checking (`urltest.passive_check`); core lx.12 removed the key. No longer written, emitted or exported to a backup; an old backup's value is skipped silently on import (`retiredTopLevelKeys`). Read once by the §612 migration (`SettingsStorage.migrateUrltestModeIfNeeded`, before the first build), which then deletes it. |
| `urltest_mode_migrated` | `bool` | §612 — the guard for the one-shot migration from `passive_check` to the `failover` mode. The raw `urltest_passive_check` `true` or absent (the old default) → the Directions' `auto`, the folds' `replace.auto` and the folders' `kind: auto` members (`group.strategy`, not `group_type: selector`) with `least_test` or no `mode` become `failover`; `false` → nothing changes; `round_robin` is never touched. Then `urltest_passive_check` is deleted and this key set to `true`. Exported with Routing (as `directions_migrated`): a backup made before §612 restores without it, and the next start migrates its groups. |
| `rule_set_tags_migrated` | `bool` | §757 (contract 1.1.182, TASKS_LXBOX §185) — the guard for the one-shot rewrite of hand-written `rule_set` references to the old tags of own rules' sets: in the bodies of route rules (`rules[]`, tree nodes and verbatim JSON) and in own DNS rules (`dns.rules[]`, `user` and `srs`). The first ref of a rule `name` and `name-N` (before §757), `name:<h8>` / `name:inline` (1.1.179–1.1.181) become the tags of contract 1.1.182 (`name:<stem>`; the root inline set is `name`); a bare `name` stays when the rule has its own root inline set. Runs before the first build, after a backup restore and a workspace switch; then this key is set to `true`. Exported with Routing: a backup made before §757 restores without it, and the rewrite runs again. |
| `masque_rejects_restored` | `bool` | The guard for the one-time step after 2.27.0: a server of any type that the app switched off with the core's `unknown outbound type: masque` is switched on again (the reason is always false: the core named a position in the config) and its verdict is removed (`SubscriptionController.restoreMasqueRejects`, called by the window before the first config build). A server switched off by hand or refused for another reason is not touched. **Not in the backup**: an import drops the core's verdicts anyway. A Workspaces slot keeps its own value. |
| `folder_all_auto_nodes_removed` | `bool` | Task 782 (feature 033, owner's decision 2026-12-01) — the guard for the one-shot removal of folder auto nodes in the "all nodes" mode: a `kind: auto` member of a folder record without `members[]` whose `members_rule` has empty `include` and `exclude` (in `group` or, dev form before 1.0.1, at node level). Each removed node is an app log line with its tag. In the same write every single target by name that pointed at a removed node (its bare tag or its final tag with the folder prefix, unless that form still names a live target) moves to `vpn-1` through the same retarget core as a Direction deletion: rule targets and preset `outbound` variables, `route_final`, DNS servers (`body.detour`, template `outbound` variables); the log line says how many moved and from which tag. Node links (detour, chain positions, group members) stay and are resolved by the build as links to a gone node. When something was removed, the same write sets `vars.folder_auto_nodes_notice_v1` for the one-time notice on Home. Rule nodes with a non-empty regex, explicit `members[]` and subscription groups are kept. Runs once before the first build; a backup restore and the Debug API import set the key without running it, so restored nodes stay. Not exported. |

> The structural keys have their own sections above: [`tun_apps`](#tun_apps--046), [`vpn_mode`](#vpn_mode--119), [`warp_account`](#warp_account--025), [`masque_account`](#masque_account--130). Together with this table that is the exhaustive list of current top-level keys in `lxbox_settings.json`. The registry that must match it is `SettingsStorage.allowedTopLevelKeys` (§159 — the allowlist filter for backup import): **a new key belongs in both**, or it survives an export and is silently dropped on restore. The exceptions are the device-local `native_prefs`, `home_filters` and `masque_rejects_restored`: a backup does not carry them.

---

## Legacy and removed keys

> **§159 — no migration on `_save()`, no DENY `.remove()`.** Keys from older versions
> are not converted on write. **§439** — the storage migration inside `_load()` runs once
> per document without `storage_version`: it converts the 2.23.2 keys, renames
> `channels`, and deletes the keys with no readers listed below. The strict allowlist
> (`SettingsStorage.replaceRaw`) drops anything else foreign on a backup import.

**The 2.23.2 form — converted by the storage migration (§439):**

| Key | Lived until | Replacement |
|---|---|---|
| `server_lists` | 2.23.2 | `sources[]` records `kind: subscription\|server\|folder` |
| `chains` | 2.23.2 | `kind: chain` records at the tail of `sources[]` |
| `custom_rules` | 2.23.2 | `rules[]` |
| `dns_options` | 2.23.2 | `dns{servers, rules}` |
| `channels`, `channels_migrated` | §393 A2 | `directions`, `directions_migrated` |

**Keys with no readers — deleted by the storage migration (§439):**

| Key | Lived until | Replacement |
|---|---|---|
| `dns_options.rules_json` | [§061] (an intermediate step) | `dns.rules[]` |
| `excluded_nodes` | §125 cleanup | the per-direction `node_filter` |
| `preset_ids_remapped` | §228 guard, migration removed in §229 | — |
| `proxy_sources` | up to v1.3.x | `sources` ([§033]) |
| `app_rules` | up to v1.3.2 | `rules` (kind=inline, with `package_name`) — [§030] |
| `enabled_rules` | up to [§030] | `rules` |
| `rule_outbounds` | up to v1.3.2 | `body.outbound` of a rule (or `vars.outbound` for a preset) |
| `node_overrides` | removed | — |
| `show_detour_servers` | removed | — |
| `vars.auto_rebuild` | up to §107 | — (a rebuild is always automatic) |

Keys of `vars` the app retired without losing a user's choice are listed in
`SettingsStorage.retiredVarKeys`. On a backup import they are dropped and named in
`dropped_keys`, but the restore summary does not count them. A value still in the
file changes nothing and is shown nowhere (`getAllVars` and the AI chat skip it).
The latest two are `wg_read_datagram_count` and `wg_send_by_mtu`: core 1.15 does
not use `lx.wg.buffers`.

---

## SharedPreferences (Android)

Not part of `lxbox_settings.json`. Files in `shared_prefs/`:

- `boxvpn_boot` — **mirrors** of settings that Kotlin reads without Dart (boot, a swipe, the tile, the service), and a few computed values pushed by the window (`BootReceiver`).
- `lxbox_native_cache` — **Kotlin's own state**, which the user does not configure (`NativeCache`). Dart does not know it; not in the app backup.
- `lxbox_automation` — the **automation cache**: the active node and group and the lists for the automation apps' condition and edit screens (`AutomationCache`). Written by the window through the VPN process; read by `LocaleConditionReceiver` and `LocaleApi` while the Flutter engine may be asleep.
- `FlutterSharedPreferences` — Flutter's `shared_preferences` file. Nothing is written there any more: at startup the theme moves once from its old key `flutter.app_theme_mode` into `native_prefs.app_theme_mode` (only when the settings have no theme yet), and the key is removed.

None of them is part of a workspace or the app backup (`boxvpn_boot` is rebuilt from `native_prefs` and the settings). The old files `lxbox_taildrop` and `lxbox_notification_buttons` are deleted without carrying values over, at every window start while they exist.

> **§189 — `boxvpn_boot.*` is now a MIRROR, not the original.** The native prefs
> (`auto_start` / `keep_vpn_on_exit` / `background_mode` / `core_logs_enabled` /
> `allow_bypass` / `auto_redirect` / the notification buttons, …) are a **working copy in memory** for the Dart-less
> moments (boot, a swipe `onTaskRemoved`, `openTun`). **The source of truth is the
> [`native_prefs`](#native_prefs--189-a-mirror-of-boxvpn_boot) section of
> `lxbox_settings.json` (the disk)**: every write is write-through (the JSON first, then
> mirrored into native), and the `sync` at startup (JSON ⇒ native) straightens out any
> divergence. The one exception is the computed `has_tun` ([§192]), which lives only here
> (derived from `vpn_mode` and never stored in the JSON).

> **A note (§159):** `haptic_enabled` used to be listed here by mistake — it actually
> lives in `vars` (`lxbox_settings.json`) and is read and written through
> `SettingsStorage.getVar` / `setVar` (see `HapticService.prefsKey`). It is accounted for
> as an app feature flag in the [`vars`](#vars--template-vars--app-flags) section.

| Key | Type | Source | Spec | Purpose |
|---|---|---|---|---|
| `boxvpn_boot.auto_start_vpn` | `Boolean` | Kotlin (mirrors the JSON) | [§189] | Auto-start the VPN at boot (when it was running before). |
| `boxvpn_boot.keep_vpn_on_exit` | `Boolean` | Kotlin (mirrors the JSON) | [§189]/§188 | Do not kill the tun on a swipe-kill. |
| `boxvpn_boot.background_mode` | `String` | Kotlin (mirrors the JSON) | [§189] | The foreground-service mode (`never` / `lazy` / `always`). |
| `boxvpn_boot.core_logs_enabled` | `Boolean` | Kotlin (mirrors the JSON) | [§189], [§043][043-applog] | Forward the sing-box logs into Dart. |
| `boxvpn_boot.core_logs_verbose` | `Boolean` | Kotlin (mirrors the JSON) | — | Keep the core's TRACE and DEBUG lines (switched live), default `false`. |
| `boxvpn_boot.memory_limit` | `String` | Kotlin (mirrors the JSON) | — | The core memory limit: `auto` (default; `off` is read the same) or a number of megabytes. Read when the core is set up in the VPN process. |
| `boxvpn_boot.allow_bypass` | `Boolean` | Kotlin (mirrors the JSON) | [§189]/§069 | Allow VPN bypass. The truth lives in `native_prefs`. |
| `boxvpn_boot.auto_redirect` | `Boolean` | Kotlin (mirrors the JSON) | [§189] | Auto-redirect. The truth lives in `native_prefs`. |
| `boxvpn_boot.has_tun` | `Boolean` | Kotlin (mirrors `vpn_mode`) | [§192] | **Computed**, default `true`. Gates `VpnService.prepare()`; not stored in the JSON. |
| `boxvpn_boot.app_language` | `String` | Kotlin (mirrors `vars.app_language`) | [§279] | `system` \| `en` \| `ru`. A derived cache for the native surfaces. |
| `boxvpn_boot.notification_stop` / `notification_restart` / `notification_send` | `Boolean` | Kotlin (mirrors the JSON) | §707 | The buttons of the VPN notification, default `true`. The truth lives in `native_prefs`. |
| `boxvpn_boot.taildrop_commands_off_tags` / `taildrop_autosave_off_tags` | `StringSet` | Kotlin (mirrors the node fields) | §707 | **Computed**: the final tags of the nodes with `disable_taildrop_commands` / `disable_taildrop_autosave`; a tag not in the set has the feature on. Pushed after a config build, on a switch change and at startup; not stored in the JSON. |
| `boxvpn_boot.direction_auto_tags` | `StringSet` | Kotlin (mirrors the Directions) | — | **Computed**: the auto group tags of the Directions (`<tag>-auto`). The service watches their node switches (the `ACTIVE_NODE_CHANGED` event with `reason=urltest`, the Auto switches counter) with the window closed. Pushed after a config build and at startup; absent until the first push (then the service takes every selector + `-auto` pair of the config); not stored in the JSON. |
| `boxvpn_boot.automation_emit_state` | `Boolean` | Kotlin (mirrors `vars.automation_emit_state`) | §047 | A copy of the State events switch for the service, default `false`. Pushed at startup and on every switch change. The VPN does not start after an update until the window opens, so the copy is there whenever the service runs the tunnel. |
| `boxvpn_boot.appfunctions_enabled` | `Boolean` | Kotlin (mirrors `vars.appfunctions_enabled`) | — | The "AI assistant control" switch (Android AppFunctions: start, stop, status), default `false`. |
| `lxbox_native_cache.clip_tag` / `clip_peer` / `clip_name` | `String` | Kotlin (`NativeCache`) | §707 | The last recipient of the Send window. Kotlin's own cache, not in the backup. |
| `lxbox_native_cache.vpn_desired`, `sticky_restart_count`, `sticky_restart_window_start`, `shortcut_relabel_pending` | — | Kotlin (`NativeCache`) | §707 | Kotlin's run state, moved out of `boxvpn_boot`; old values there are not carried over. |
| `lxbox_native_cache.last_pushed_locale` | `String` | Kotlin (`NativeCache`) | [§279] | The last value the app itself pushed into `LocaleManager` (Android 13+). |
| `lxbox_native_cache.core_version` / `core_version_stamp` | `String` / `Long` | Kotlin (`NativeCache`) | — | The core version and the package update time it was read for: the version line is shown without the tunnel, while the core in the VPN process loads lazily. A different stamp (the app was updated) — no value. |
| `lxbox_native_cache.tunnel_revoked` | `Boolean` | Kotlin (`NativeCache`) | — | The last stop came from `onRevoke` ("Taken by another VPN"). Kept on disk because the VPN process exits or restarts after a stop; cleared by a tunnel start. |
| `lxbox_native_cache.quic_gso_disabled` / `quic_ecn_disabled` | `Boolean` | Kotlin (`NativeCache`) | — | Debug API only (`POST /action/quic-knobs`): the quic-go GSO / ECN switches, applied to the core each time the VPN process loads it. Default `false`. |
| `lxbox_automation.active_node` / `active_group` | `String` | Kotlin (`AutomationCache`, written for Dart) | — | The active node and group as the window last reported them. |
| `lxbox_automation.all_nodes` / `all_groups` | `String` (JSON array of strings) | Kotlin (`AutomationCache`, written for Dart) | — | The node and group lists for the automation apps' edit screens. Left as is when the window sends no list. |
| `FlutterSharedPreferences` → `flutter.app_theme_mode` | `String` | Flutter (`ThemeNotifier`), read and removed once | — | The theme before it moved into `native_prefs.app_theme_mode`. Not written any more. |

The app theme is `native_prefs.app_theme_mode`, not mirrored into `boxvpn_boot`.

---

## Debug API exposure

`SettingsStorage.dumpCache()` returns a deep copy of the whole `_cache`. `GET /state/storage` ([§031]) uses it with a scrubber:

- `vars.debug_token` → `'***'`
- `sources[]` (§439) are read into models by the repository and written back by the record codec, with secrets replaced in place:
  - `url` of a subscription is masked (`maskSubscriptionUrl`)
  - `origin.raw` of a server is replaced by `origin.raw_bytes` (its length; an inline URI carries credentials)
  - `nodes[]` of a folder is replaced by `nodes_count` (§234 — a member's text carries credentials)
  - chain records go as they are (no secrets)
  - a record the repository cannot read is not in the dump: there is nothing to hide its secret with

The scrubber only handles the `vars` and `sources` keys; everything else (`meta.*`, `rules`, `dns`, the accounts) is returned as-is. Before §439 the scrubber looked for a `rawBody` key that storage never had (it was `raw_body`), so the length of a standalone server was not hidden.

> **Deliberate, not a debt (§219):** `warp_account` / `masque_account` (`priv_key`, `token`, `priv_key_der`) and `meta.support_url` / `meta.web_page_url` are **not** scrubbed in `GET /state/storage`. The Debug API grants root access to secrets by design — `GET /backup/export` returns `exportRaw()` verbatim — so masking here would protect nothing while making diagnosis harder. Do not add it as a “security fix”.

> **§159 — two DIFFERENT filtering models, deliberately not unified:**
> - **output** (`GET /state/storage`, `serializers/storage.dart`) is a **denylist**
>   with a scrubber: the developer sees everything and only secrets are hidden. A new
>   key is visible automatically.
> - **input** (a backup import, plus the Debug API `POST /backup/import`, through
>   `SettingsStorage.replaceRaw`) is a default-deny **allowlist**: only known keys are
>   written ([`allowedTopLevelKeys`] plus the app flags and the template vars), and
>   anything foreign is dropped. The same applies to `PUT /settings/ping_options`,
>   which strips unknown subkeys.
>
> Different jobs (show everything versus admit nothing foreign) call for different
> models. Do NOT “unify” them by mistake.

`PUT /settings/dns_options/servers` and `PUT /settings/dns_options/rules` accept only `dns{}` records of the contract 1.0 form (§439); the 2.23.2 kind refs (`kind: inline`, `varValues`, `presetId`, `rule`) and the pre-[§043][043-dns] full body return 400 with a sample record and leave storage untouched. The URL paths keep the old name: they are API addresses, not file keys. See [`api/debug-api-reference.md`](./api/debug-api-reference.md).

---

[§011]: ./spec/tasks/011F-local-ruleset-cache/spec.md
[§027]: ./spec/tasks/027F-subscription-auto-update/spec.md
[§414]: ./spec/tasks/414-config-dirty-check-files-dir.md
[§029]: ./spec/tasks/029F-haptic-feedback/spec.md
[§030]: ./spec/tasks/030F-custom-routing-rules/spec.md
[§031]: ./spec/tasks/031F-debug-api/spec.md
[§033]: ./spec/tasks/033F-preset-bundles/spec.md
[§036]: ./spec/tasks/036F-update-check/spec.md
[§037]: ./spec/tasks/037-debug-api-write-config-and-lock-rebuild.md
[§038]: ./spec/tasks/038F-crash-diagnostics/spec.md
[§040]: ./spec/tasks/040-per-group-ping-test-settings.md
[§408]: ./spec/tasks/408-ping-options-groups-heal.md
[§061]: ./spec/tasks/061-dns-rules-refactor/spec.md
[§044]: ./spec/tasks/044-dns-servers-clean-schema.md
[§046]: ./spec/tasks/046F-tunnel-apps-split-tunneling/spec.md
[§117]: ./spec/tasks/117F-dns-rework/spec.md
[§189]: ./spec/tasks/189-native-prefs-mirror-in-json.md
[§192]: ./spec/tasks/192-proxy-mode-prepare-revokes-foreign-vpn.md
[§279]: ./spec/tasks/279F-localization/spec.md
[§220]: ./spec/tasks/220-allow-rotation-setting.md
[043-applog]: ./spec/tasks/043F-applog-per-source-quotas/spec.md
[043-dns]: ./spec/tasks/043-dns-servers-refs-by-kind.md
[§438]: ./spec/tasks/438-lx-backup-1-0-read-write.md
[§439]: ./spec/tasks/439F-storage-contract-1-0/spec.md
[§370]: ./spec/tasks/370-rule-order-num-axis.md
[§434]: ./spec/tasks/434-srs-rule-multiple-rule-sets.md
[§435]: ./spec/tasks/435-node-sections-tailscale.md
[§445]: ./spec/tasks/445-tailscale-state-dir-lifecycle.md
[§755]: ./spec/tasks/755-block-https-svcb-records.md
