# L×Box architecture

This document describes the structure of the L×Box Flutter application, the boundaries of responsibility, the data flows and the native side.

The current parser and builder version is **v2** (spec 026, phase 5 completed in v1.3.0). Details are in [spec/tasks/026F-parser-v2](./spec/tasks/026F-parser-v2/spec.md).

---

## Supported platforms

| Parameter | Value |
|----------|----------|
| Android minSdk | **24** (Android 7.0) |
| Android targetSdk | `flutter.targetSdkVersion` — set by the pinned Flutter (`app/android/flutter.version`, 3.47.1 → API 36); not overridden in `build.gradle.kts` |
| Android compileSdk | `flutter.compileSdkVersion` — same source (3.47.1 → API 36) |
| JVM | Java 17 |
| NDK | `flutter.ndkVersion` — the NDK the pinned Flutter asks for; not hardcoded in `build.gradle.kts` |

### Support tiers

| Tier | Android | Status |
|------|---------|--------|
| **Primary** | 11+ (API 30+) | Tested, every feature works, production-ready |
| **Best-effort** | 7.0–10 (API 24–29) | It compiles, installs, and the basic VPN functionality should work |
| **Unsupported** | <7 (API <24) | Installation is blocked by `minSdk=24`; below 24 Flutter itself refuses (the engine's floor) |

> **Android TV (§372).** The app declares itself TV-compatible
> (`uses-feature leanback` / `touchscreen`, both `required="false"`, plus a
> `LEANBACK_LAUNCHER` intent filter), but it remains **best-effort**: the UI is
> designed for touch and there is no separate leanback interface. Two platform
> quirks to keep in mind when editing:
> TV firmware has **no DocumentsUI**, yet the intent never goes unhandled —
> the system stub `frameworkpackagestubs` intercepts it and silently cancels
> the selection (`resolveActivity` finds it, there is no error, the result is empty).
> That is why every picker goes through
> [`services/file_import.dart`](../app/lib/services/file_import.dart),
> which asks the platform (`hasRealFilePicker`, rejecting the stubs by package
> name) **before** launching the picker and suggests the clipboard or a URL.
> Do not rely on a `file_picker` error code — on TV there will not be one.
> Control comes from a **remote**: anything without a focusable node is
> unreachable, so clickable elements need an `InkWell` or a button. Details:
> [§372](spec/tasks/372-android-tv-support.md).

> **The renderer (§131).** On `Build.VERSION.SDK_INT < 31` (Android ≤11) Flutter
> is forced off Impeller and onto **Skia** (`getFlutterShellArgs` →
> `--enable-impeller=false` in [`MainActivity`](../app/android/app/src/main/kotlin/com/leadaxe/lxbox/MainActivity.kt)).
> The Impeller shaders crash older GPU drivers (Adreno 3xx → a SIGSEGV in `libsc-a3xx.so`).
> Impeller is kept on Android 12+. The gate is by OS version rather than by GPU, since
> Flutter has no clean runtime GPU detection. Details: [§131](spec/tasks/131-impeller-adreno-gpu-crash.md).

### Why 24 is the minSdk

- **24 is the absolute floor**: Flutter supports API 24 at the lowest (`FlutterExtension.minSdkVersion = 24` — unchanged through 3.47.x, the pin currently in use), and libbox.aar is built with `minSdkVersion=23`. Below 24 the app cannot be built at all.
- Historically `minSdk=26` was in place from v1.4.0 (“Android 8.0+” in the 1.3.x release notes); it was lowered to 24 in §233 at users' request, since nothing in the code depended on API 26.
- **The VpnService API** (`setMetered`, `setUnderlyingNetworks`) is available from API 29+, with fallbacks for older versions.
- **`ActivityManager.getHistoricalProcessExitReasons`** (API 30+) is needed for silent-kill detection in diagnostics.
- **`NotificationChannel`** (API 26+) sits behind `SDK_INT >= O` gates; both notification builders handle it.
- **`BoxApplication.fixAndroidStack`** is enabled on exactly API 24–25 — a workaround for those versions.

### The `Build.VERSION.SDK_INT` checks

In Kotlin (DefaultNetworkMonitor, ServiceNotification, BoxApplication and others) the version guards are the working tier mechanism.

---

## Overview

L×Box is an Android VPN client built on **sing-box** (through **libbox**). The full cycle:
subscriptions → parsing → config → the VPN tunnel → control through the **libbox CommandClient**.

### The core: the `sing-box-lx` fork

The VPN core is our fork [`Leadaxe/sing-box-lx`](https://github.com/Leadaxe/sing-box-lx)
(upstream sing-box plus AmneziaWG, XHTTP and the LxBox features), controlled through the
libbox CommandClient. The AAR is downloaded by `scripts/fetch-libbox.sh` from the fork's
GitHub Releases, and the version is pinned in `app/android/libbox.version`.

**The full picture — the build tags, the gotchas of a version bump and the rc history — is in
[`KERNEL.md`](KERNEL.md).**

### The layers and their responsibilities

Four layers with one-directional dependencies: **UI → State → Services → Platform**
(never the other way round). Logic never lives in `build()`, and the UI never touches
Platform directly — only through the controllers.

```
┌──────────────────────────────────────────────────────────────────────┐
│  UI   lib/screens · lib/widgets                                        │
│  Thin screens: composition + lifecycle + setState; the logic lives in │
│  a presenter/view-model. The pattern: <screen>.dart (a StatefulWidget │
│  owning the state and every Navigator.push) + <screen>/widgets|tabs/ +│
│  a presenter/VM. Subscribed through AnimatedBuilder/ListenableBuilder.│
├──────────────────────────────────────────────────────────────────────┤
│  STATE   lib/controllers — ChangeNotifier brokers                     │
│  HomeController  — VPN/CommandClient/nodes/ping/heartbeat (part mixins:│
│    config_io · heartbeat · ping_orchestration · dependency_health ·    │
│    node_selection)                                                     │
│  SubscriptionController — entries, fetch, generateConfig (+ parts:     │
│    folder_ops · link_notice · node_budget_ops · subscription_entry)    │
│  view-models: NodeFilterViewModel · CustomRuleEditController           │
│  An immutable HomeState + copyWith (the _unset sentinel) + ParsedConfig│
├──────────────────────────────────────────────────────────────────────┤
│  SERVICES   lib/services · lib/models · lib/config                     │
│  Parser v2 (parser/) · Builder (builder/) · subscription/ ·            │
│  settings_storage/ · traffic_profiler/ · debug/ (HTTP Debug API) ·     │
│  dns/ · chains/ · probe/ · lx_backup (+ parts) · app_log ·             │
│  the caches (AppInfoCache·HttpCache) ·                                 │
│  ConfigNode/ParsedConfig (§091).                                        │
│  Sealed models: NodeSpec · SingboxEntry · CustomRule · ValidationIssue.│
├──────────────────────────────────────────────────────────────────────┤
│  PLATFORM / NATIVE                                                      │
│  Dart: vpn/box_vpn_client — MethodChannel + status/coreLog Stream;      │
│  vpn/cc_channel — libbox CommandClient; vpn/platform_channels — names. │
│  Kotlin: VpnPlugin (the bridge) → BoxVpnService (Android VpnService) + │
│  BoxService (libbox runtime, §049-split) + DefaultNetworkMonitor        │
│  (§087 network-reset) + LocalResolver + WifiInfoReader.                │
└──────────────────────────────────────────────────────────────────────┘
```

**The facade invariant (§291):** a domain exposes a **facade** and knows nothing about its
consumers (no `DebugContext`, widgets or intents appear in its signatures); the external
adapters (Debug HTTP, the Automation broadcast, the UI) know the transport and the security
but not what they grant access to; a shared operation is declared once and every adapter
reduces to calling the facade. The reference shapes: `DirectionMutations` (an atomic
heal plus resync, with the raw statics `@visibleForTesting`), `SubscriptionController`
(which owns the server-list mutations, with Debug and Automation delegating to it),
`ProbeController` (`services/probe/` — a shared probe over the whole ServerList subsystem:
the thresholds, the ping and the pure decisions, plus the `probeNodesOf` adapter;
`ProbeGateMixin` is the shared VPN gate), `DnsController` (`services/dns/` — `load()` into a
snapshot plus `stage()` over the DNS section, leaving the screen thin), and
`VpnSettingsFacade` (`services/vpn_settings/` — `applyVpnMode` carries the password-gen,
auth-force and `has_tun`-mirror invariants for the UI **and** for Debug). The typed storage models are the sealed `DnsServerRef` and `DnsRuleRef` (§294).
The full invariant plus the strangler plan is in `docs/spec/tasks/291F-layered-architecture-facades/`.

The native side has a second boundary, between the VPN service and the UI — they are two
processes, `:bg` and `:ui` (§747); see
[Process boundary: VPN service side vs UI side](#process-boundary-vpn-service-side-vs-ui-side).

**Known layer violations (debt, no user-visible effect; audit 591, re-checked in task 740,
2026-11-17).** Task 740 removed the two recorded ones (`dns_controller` and
`debug/handlers/chains` importing `screens/`): the pure helpers moved down
(`services/dns/dns_server_resolver.dart` + `resolved_server.dart`, `services/chains/`,
`models/outbound_option.dart`, `services/parser/parse_env_snapshot.dart`), the UI helpers
moved up (`widgets/ui_helpers.dart`, `app_theme_seed.dart`, `template_aware_state.dart`,
`home_return_observer.dart`; the `NodeSortMode` icons are the `NodeSortModeIcon` extension
in `screens/home/widgets/nodes_header.dart`, so `models/home_state.dart` no longer imports
`material`). What remains:

- `services/` → `screens/`: one import — `services/debug/handlers/taildrop.dart` →
  `screens/node_settings/exit_node_store.dart`. Nothing in `services/` or `models/`
  imports `widgets/`.
- `services/` → `controllers/`: 16 imports in 12 files — `debug/` (`context`,
  `debug_registry`, the `folders`/`nodes`/`subs`/`core_reject`/`chains` handlers, the
  `subs` serializer), `core_reject/core_reject_{host,runner}`, `subscription/auto_updater`,
  `direction_mutations`. Some only use `SubscriptionEntry`, a type declared in the
  controller's library.
- `models/` ↔ `services/` is a cycle inside one layer (43 imports from `models/` in 22 files,
  344 the other way).
- `vpn/` → `services/`: `cc_channel.dart` imports `app_log`, `selector_info`,
  `diagnostics/connection_test`; `box_vpn_client.dart` imports `app_log` and
  `l10n/app_language_reconcile`.
- **“The UI never touches Platform directly” is not what the code does:** 28 files under
  `screens/` and `widgets/` import `vpn/box_vpn_client` or `vpn/cc_channel` directly. This is
  a recorded divergence between the rule and the code; whether to add facades or to relax
  the rule is the owner's decision.

They are recorded here rather than fixed: the owner's rule is not to touch what works.

**The event brokers (push, bottom-up):** §122 moved the UI's control channel onto the
libbox **CommandClient** (a server-stream push instead of Timer polling). The push channels:
the native status `Stream<TunnelStatusEvent>` (the tunnel's lifecycle), the `lxbox/coreLog`
stream (→ `AppLog` → `TrafficProfiler`) and the CommandClient streams over an EventChannel.
`lxbox/cc/*` (status · outbounds · groups · connections · dns — `vpn/cc_channel.dart`).
Unary pull survives in a couple of places — `getGroups()` (a lifeline where the groups push
is leaky) — plus the top-down imperatives (`urlTestOutbound`, `selectOutbound`, `closeConnection`).
The heartbeat is a watchdog over the **silence** of the status stream, with no HTTP polling.
The detailed flows are in the [Data flows](#data-flows) section.

### The invariant: TWO channels of differing reliability (status versus data) — do NOT mix them up

A fundamental separation; breaking it produces bugs of the form “Connected, but the Channel
and Nodes are empty after a swipe” (see §185):

| Channel | What it carries | Reliability / lifecycle |
|---|---|---|
| **The VpnService status broadcast** (the native `Stream<TunnelStatusEvent>` / `BROADCAST_STATUS`) | ONLY the tunnel's **global status** (Connected/Stopped/Connecting/error) | **RELIABLE, always present.** Purely native (an Android Service), it survives the death of the Flutter engine (a swipe-kill under keep-VPN). It is the single source of truth for the status. |
| **The CommandClient streams** (`lxbox/cc/*`: groups · connections · outbounds · status-tick) | **The data shown on screen**: groups and nodes, connections, traffic, per-app | **EPHEMERAL.** Bound to the Flutter engine: the subscriptions live in Dart and the refcount in native. The service and the core live independently of them. |

**keep-VPN-on-exit does NOT stop the core** — that is the CORRECT behaviour (`BoxService.onTaskRemoved` under keep is a no-op, and the core plus the CommandServer keep running). A swipe kills only the UI engine; the status keeps arriving over the broadcast, while the CommandClient data must come back up on the next launch.

**The lifecycle of the CommandClient clients — THREE native↔Dart synchronisation points:**
1. **Going into the background** (the engine is alive) — put screen and status to sleep (`pauseScreen` / `pauseStatus`); leave the profiler alone (it keeps recording in the background, §164).
2. **Returning from the background** (the engine is alive) — bring them back up, in pairs (`resumeScreen` / `resumeStatus`).
3. **A cold start of Flutter** (a new engine) — reset the native CommandClient state to clean (refcount=0, drop the dangling subscriptions and sinks) and let the new UI connect from scratch. The reliable hook is `onAttachedToEngine` (Dart may have died abruptly on a swipe without unsubscribing).

**The profiler keeps its buffer in Dart** (`TrafficProfiler`), while its native `profilerClient` lives on in the background (§164 does not pause it). The consequence: a recording exists only while the Flutter engine is alive — by design the profiler records while the app is open. On a cold start the native side is reset.

### The “cohesion over line count” principle (§089)

The goal of the §089 structural refactor was **a single responsibility plus cohesion**, not
a line count. Six hundred lines are legitimate when the file is one cohesive responsibility.
Large files are decomposed through `part` or `mixin` (the same library, so library-private
access is preserved) or by extracting widget subtrees. The documented large exceptions
(where a split would add risk without benefit):

| File | Lines (2026-11-17) | Why it stays whole |
|---|---|---|
| `services/traffic_profiler.dart` (+ `traffic_profiler/internal.dart`, `models.dart`) | 896 | A stateful singleton: receiving the CC connections and DNS streams, diffing snapshots, confidence and the dual SSE fan-out — all through shared private state and one `ChangeNotifier` contract; the models and internals are already split out. |
| `models/custom_rule.dart` | 1423 | Sealed into `Inline`/`Srs`/`Preset`; the size is inherent to three structurally different kinds. |
| `services/settings_storage.dart` (+ 11 parts) | 1374 | A facade of thin delegates; the domains already live in `settings_storage/*.dart` (reviewed in task 740, left whole). |
| `vpn/box_vpn_client.dart` (+ `method_names`, `timeouts`, `models` parts) | 1121 | A thin typed facade, one method per native call (reviewed in task 740; only `MemoryInfo`/`CoreCheck` moved to the `models` part). |
| `android/.../VpnPlugin.kt` | 2106 | One `MethodCallHandler` contract; splitting it would scatter the channel contract across files (cutting `onMethodCall` into handlers is a listed next step of task 740). |

**Reviewed and split in task 740 (2026-11-17):** `services/lx_backup.dart` 4891 → 1041
(+ `lx_backup/{constants,models,export,decode_0x,decode_10,merge}.dart` by stage);
`controllers/subscription_controller.dart` 4002 → 3000 (+ `folder_ops.dart` with
`_FolderOpsMixin`, `link_notice.dart`); `controllers/home_controller.dart` 2235 → 2029
(+ `_DependencyHealthMixin`, `_NodeSelectionMixin`); `vpn/cc_channel.dart` 2192 → 958
(the DTOs into `cc_channel/models_{tailscale,status,traffic,probe}.dart`, the native
method names into `cc_channel/method_names.dart`). The status automaton of
`HomeController` and the CRUD/fetch/build core of `SubscriptionController` stay in
the main files on purpose.

The table is the set of *reviewed* exceptions, not the set of large files.
Nothing enforces the principle: as of 2026-11-17, 33 of the 609 Dart files under `app/lib`
exceed 1000 lines (`find app/lib -name '*.dart' | xargs wc -l | sort -rn`), the
largest being `services/parser/engine/interpreter.dart` (4446),
`services/contract/body_sanitizer.dart` (3088), `controllers/subscription_controller.dart`
(3000), `services/parser/engine/emitter.dart` (2031), `controllers/home_controller.dart`
(2029), `widgets/tailscale_network_tab.dart` (1851), `screens/folder_detail_screen.dart`
(1848), `services/builder/build_config.dart` (1764), `services/parser/json_parsers.dart`
(1744) and `models/node_spec.dart` (1743). Apart from the files named above, none has
been reviewed against the principle; they are debt, not documented exceptions.

### ConfigNode / ParsedConfig (§091 — implemented)

`ConfigCache` + `ConfigIntrospection` + reverse-map `subscriptionsOfTag`
are collapsed into `ParsedConfig` — a `Map<tag, ConfigNode{tag, type, section, detour,
isMarkedDetour, detourRefCount, raw, transportLabel, securityLabel}>`,
It is parsed once per change of `configRaw` (the `HomeState.configModel` field);
the pings are a separate dynamic layer, joined at render time (`NodeViewItem`).
Membership of a subscription is a **prefix filter** over the emitted tag
(`screens/home/source_lookup.dart`), with no membership in node lists. That removed a whole
class of “the UI reverse-parses the display tag” bugs (§077/§079/§080).

`transportLabel` and `securityLabel` (§102/§103) are eager labels for a node's subtitle
(protocol · transport · security: `tcp`/`ws`/`grpc`/`h2`/`httpupgrade`/`quic`/`xhttp`;
`TLS`/`Reality` plus `+Vision` when `flow=xtls-rprx-vision`; for WireGuard, the
obfuscation level `awg`/`awg2`). They are computed once inside `ParsedConfig.parse`,
not in getters. See [`spec/tasks/091`](./spec/tasks/091-config-node-model.md),
[`102`](./spec/tasks/102-subtitle-transport-variant.md),
[`103`](./spec/tasks/103-variant-filter-chips.md).

---

## The three-layer Parser v2 pipeline

> Every guard along this pipeline — the points where a value is dropped,
> normalised, defaulted or a node degraded so that the core does not reject
> the whole config — is catalogued in [`GUARDS.md`](GUARDS.md), by layer,
> with `file:line` and the core error each one prevents.

```
UI / Controller
  │  paste / URL / QR / file  →  SubscriptionSource
  ▼
parseFromSource(source)  ─┐
  │ HTTP fetch (UrlSource)│  → ParseResult{ nodes, meta, rawBody, headers }
  │ body_decoder + parsers│
  └───────────────────────┘
  ▼
SourceEntry (sealed, §524)  —  ContainerEntry | ChainEntry | OpaqueEntry
  │  ONE ordered list of `sources[]` records in memory, all genera together:
  │  subscriptions, servers, folders and chains, in the order the user sees.
  │  `sourceKey` = `id:<uuid>` (container) / `chain:<tag>` (chain); identity is
  │  unchanged — the key only covers both. OpaqueEntry carries a record the codec
  │  cannot read (§141 P1.8c) verbatim and keeps its slot. The order IS the data:
  │  chain acyclicity ("a hop may only point UP") is read off this list.
  │
  ├─ ContainerEntry → ServerList (sealed)
  │                     SubscriptionServers | UserServer | FolderServers
  └─ ChainEntry     → SourceChain (the chain outbound, SPEC 110)
  ▼
ServerList (sealed)  —  SubscriptionServers | UserServer | FolderServers
  │ .build(ctx: EmitContext)
  │   ├─ applies tagPrefix + allocateTag
  │   ├─ per-node emit(vars) → SingboxEntry (Outbound | Endpoint)
  │   ├─ applies detour policy (register/use/override); a NodeLink detour is
  │   │  deferred: its final tag is resolved in a second pass once every source
  │   │  has emitted (§439, node_link_resolve.dart — fail-closed)
  │   └─ registers in selector / auto-proxy-out groups
  ▼
buildConfig(lists, settings)
  │ template (assets/wizard_template.json)
  │ post-steps (in execution order):
  │   1. server_list_build   → outbounds/endpoints from the ServerList
  │   2. applyAllCustomRules → one pass over customRules in storage order
  │                            (dispatched by kind → the preset/inline/srs handler);
  │                            the registry receives the rule_sets and routing rules
  │                            in storage order; the DNS aspects go into UnifiedApplyResult
  │                            (spec 030 + 033 + 062)
  │   3. flush registry      → config.route.{rule_set, rules}
  │   4. applyTlsFragment, applyMixedCaseSni  → TLS obfuscation (spec 028)
  │   5. applyCustomDns      → dns.servers/rules from the template plus the bundle extras
  │   6. validator → ValidationResult{ fatal[], warnings[] }
  ▼
BuildResult{ config, configJson, validation, emitWarnings, generatedVars }
  │
  ▼
HomeController.saveParsedConfig(configJson)  →  native VpnService
```

**Invariants:**
- Each `NodeSpec` has round-trip `parseUri(spec.toUri()) ≈ spec`.
- Polymorphic `emit(vars)` — WireGuard → Endpoint, others → Outbound.
- `EmitContext.allocateTag(baseTag)` guarantees global uniqueness across all lists.
- Warnings bubble up: at parse time into `NodeSpec.warnings`, at emit time appended by the emit. (The XHTTP fallback to `httpupgrade` was removed in §097 — the transport is now native.)

### Node parse pipeline: mapper → sanitizer → model (spec 472)

A link used to reach the model through a per-protocol parser that carried its
own value rules, while JSON input carried a second copy of the same rules. The
pipeline below replaces both with one route — the same one the launcher uses.
It was rolled out one protocol per step; every scheme and every input has now
moved (steps 2–8), and `parseUri` dispatches by scheme. What remains outside is
the **sing-box body** input, and by construction: its body is already a sing-box
map, so the step-1 pass judges it verbatim — it needs no mapper, only a route
from the same map into the model.

Since feature 480 the mapper is no longer a set of hand-written translators but
a single **engine** executing registry sections, and the same table drives the
reverse direction — the link the app emits:

```
input ─► detect (registry) ─► engine, by the section of the recognised source kind ─┐
   link / base64 / list / Xray JSON / INI (wg-quick)                                │
                                                                                    ▼
                                   raw map ─► registry sanitizer ─► clean map ─► parseSingboxEntry ─► NodeSpec
                                       │                                                                  │
                                       └─► warnings (code, path, value) ──────────────────────────────────┘

NodeSpec ─► emitter, from the SAME table ─► link            (round trip: parse → emit → parse)

sing-box body ──► (already a sing-box map: the step-1 pass judges it verbatim)
```

- **Detect** picks the **source kind** (a bare link, base64, a list of links,
  an Xray object, an INI config) from the registry, not from a hand-written
  chain of `if`s. The kinds themselves are data too — `source_kinds.json` in
  the vendored registry (`app/assets/contract/registry/source_kinds.json`; the
  form started as our draft, there is no copy left in `contract_draft/`). The
  loader also accepts the older name `sources.json` as a fallback
  (`engine/section_loader.dart`). "Source" on its own means a *subscription* in this
  codebase, hence the `kind`. The branches, in the order they are tried —
  a lower number wins, and the last one is the catch-all:

  | # | Kind | Mapper |
  |---|---|---|
  | 10 | `amnezia_link` | `conf` (unwrapped to one INI text per WG/AWG container, not re-detected) |
  | 20 | `base64_wrapped` | — (unwrapped, then re-detected) |
  | 30 / 32 / 40 / 50 | `singbox_config_array`, `singbox_outbound_array`, `singbox_outbound`, `singbox_config` | `singbox` |
  | 31 / 33 / 34 / 35 | `xray_config_array`, `xray_outbound_array`, `xray_outbound`, `xray_config` | `xray` |
  | 60 | `wireguard_conf` | `conf` |
  | 100 | `uri_lines` | `uri` |

  Xray is told from sing-box by `protocol` against the other's `type`. The
  numbers, not the markers, settle an ambiguous object: a lone outbound
  carrying **both** keys is taken by `xray_outbound` (34) before
  `singbox_outbound` (40) is tried, whereas the two whole-config branches
  (35, 50) each exclude a top-level `type` explicitly. All four Xray shapes
  are accepted on paste, not only the array of configs — a lone outbound, a
  bare array of outbounds and a full config with `outbounds` used to be
  answered with "No valid outbounds in JSON".
- **Engine** (`parser/engine/`) translates the dialect and **judges nothing**:
  parameter aliases, userinfo, port, name, TLS and transport — all in sing-box
  key layout. It holds **no protocol name at all**, comments included
  (`test/parser/engine_no_scheme_names_test.dart`): a scheme's rule lives in
  its registry section, shared with the launcher, so a divergence between the
  two apps is fixed by editing the table rather than by patching both sides.
  Deviations LxBox must keep live as overlays in `assets/contract_draft/`, each
  one a complete copy of the registry entry plus a `_why`.
  The only warnings the engine raises are about the *translation* losing or
  relocating something (`ws_early_data_converted`, `ech_ignored`) — the body no
  longer holds those values, so the sanitizer has nothing to say about them.
- **Emitter** builds the link from that same table, which is what makes the
  round trip hold: a field the parser learns to read is a field the emitter
  writes back, with no second list to keep in step. What a key is *spelled* as
  on the way out is the entry's own business (`emit_as`, `emit.names`) — the
  two spellings of a boolean, `1` and `true`, are different links to a live
  panel.
- `unknown_key` judges a key by what the **section declares**, not by what the
  run happened to read: an entry skipped by its `when`, or belonging to another
  form of the same input, is still a declaration. Otherwise a container form —
  which the lexer spreads into a flat layer of names — would report the very
  keys the node was built from.
- **Sanitizer** (`contract/body_sanitizer.dart`) is the single judge of values.
  Core gates (`min_core`, `platform`) are off at parse time: they depend on the
  running core, the node does not.
- **Edit point** (`contract/body_edit.dart`, §577) is the single place a
  registry rule edits a node body. A build entry carries `authored`
  (`SingboxEntry.authored`, set by `ServerListBuild` where `verbatimBodyOf`
  put the body; the four conditions of §576), parsing reads the same property
  as `parsingAuthoredBody`. On an authored body only hard rules edit (no
  string `type`, the node core gate, a registry rule or relation with
  `core_rejects`); every other rule leaves the body as written and gives its
  code with `applied: false`. The registry gate, the detour yields and the
  uTLS / REALITY heals go through it; global TLS settings do not (they are the
  user's settings, not registry rules).
- **`parseSingboxEntry`** is the only "map → model" route. It is fed the
  **clean** map, so the model is a typed view of what will reach the core.
  It is also, by construction, **the list of body keys LxBox can read** — it
  reads them one by one, by hand. The launcher has no such list (its body stays
  a map all the way through the registry), and the asymmetry has a cost: a key
  nobody wrote a line for vanishes in silence, while the emitter still writes
  that field back for everything it does know. Five such losses surfaced by
  accident during spec 472 alone, plus `tls.certificate` in #140. Since §476
  the list's completeness is a **test**, not a habit:
  `test/contract/body_fields_roundtrip_test.dart` generates bodies filling every
  field of every registry schema and runs each through the same round trip —
  sanitizer, `parseSingboxEntry`, `emit()` — so a field the parser stops reading
  fails the build and is named. What stays outside the trip is listed with a
  reason in `kNotModelled`, and the list is checked for staleness too. Details
  in [`GUARDS.md`](GUARDS.md#the-guard-over-the-guards--no-field-falls-out-of-the-round-trip-476).
- `rawSource` is unchanged: a link keeps its link, JSON keeps its JSON
  (§454–§456).
- A node parsed by the pipeline **skips** the second `emit()`-based annotation
  pass (`annotateWithRegistry`). Not because of duplicates — those are deduped
  by `(code, path)` — but because of `value`: the pipeline's sanitizer sees the
  link's raw value (`fp=HelloChrome_120`), the `emit()` pass sees the
  canonicalised one (`chrome`), and which survived would be decided by call
  order rather than by a rule.

- The three §453 TCP keep-alive keys travel in `UriMapping.extensionFields`,
  which the pipeline merges into the body **before** the sanitizer. They used
  to bypass it — the registry filed them under `dialer.json` → `skipped` and an
  unlisted key is dropped with `unknown_key`, which would have cost the user's
  own setting. Since contract 1.1.6 (§474) `dialer.json` describes them as
  fields and they are judged like everything else; the separate map stays only
  because their *source* is separate (link parameters outside the protocol's
  schema, collected by a shared helper). QUIC schemes pass no such map at all:
  TCP keep-alive is meaningless over UDP, and `Hysteria2Spec`/`TuicSpec` have
  no field for it.

Migrated so far: **trojan**, **vless**, **vmess**, **shadowsocks**,
**hysteria2**, **tuic**, **anytls**, **naive**, **http(s) proxy**, **socks**
and **ssh**. Since §562 the dispatcher holds no scheme names: `parseUri` maps
the link's spelling to a body type through `registrySchemeType`
(`mappers/uri_pipeline.dart`), a map built once per registry load from the
`detect.scheme_in` of every `mappers.uri` section plus the `aliases` of those
protocols (`wg` lives only there). A spelling can carry more than a name —
`naive+quic` differs from `naive+https` by `quic: true`, `proxy-https` from
`proxy-http` by the `tls` block, `socks4` from `socks` by `version` — and that
difference is the section's `scheme_sets` on the way in and `emit.form_from` on
the way out, not the dispatcher's. A section whose `forms[]` include a form the
link engine cannot run (`space: ini`, the base64 `.conf` link) is routed to its
own parser by that form, and the `vpn://` container and provider service lines
are recognised by `source_kinds.json`. Without a loaded registry no link is
parsed; `engine_no_scheme_names_test` forbids scheme literals in the dispatcher.

OpenVPN profiles add one more input space, `directives`: a line is a name and
arguments, keys sit in `<name>` blocks (`engine/directive_space.dart`). The
lexer knows no directive names; which one goes where is the registry section
`openvpn-client.json` → `mappers.ovpn`, and anything it does not declare comes
out as a code. The profile runs through the same interpreter as the links.

Step 7 brought over the last two schemes — **masque** and **wireguard/AWG** —
and with them the **second input of the same scheme, the INI text**
(`wg-quick`). A mapper takes the source text, so an INI mapper differs from a
link mapper only in how it reads the input: the output is the same sing-box
map. After §480 the table itself is the registry section for the `conf` source
kind (`registry/protocols/wireguard.json` → `mappers.conf`, our divergences in
the overlay `contract_draft/conf/wireguard.json`); the engine executes it
through the bridge `engine/engine_mapper.dart` → `mapIniViaEngine`, entry point
`parseIniViaPipeline`. The synthetic `wg://` URI that used to stand between
the INI and the parser is gone; `rawSource` stays the INI text byte for byte
(§456). Amnezia's `vpn://` is not a third input but a **container**: it unpacks
the profile into ready INI texts and hands each to the same mapper.

Step 8 brought over the **Xray-JSON** input, and with it the last path that
carried its own value rules. It is the one input whose source dialect is an
**object**, not text: the mapper takes a `Map`, so it has its own pair of types
and its own entry point (`parseXrayViaPipeline`) while the pipeline body stays
shared. After §480 the per-scheme table is the registry section for the `xray`
source kind (`registry/protocols/<scheme>.json` → `mappers.xray`; the xray
overlays were removed in §533, so the registry is the only source), executed
through the bridge `engine/engine_mapper.dart` → `mapJsonViaEngine`; the
section's own `detect` picks the record, so there is no dispatcher by protocol
name left in the code. Three things differ, all of them from the shape of the
input:

1. The mapper runs **outside** the pipeline — parsing a subscription element
   (node order §321, dedup §404, `dialerProxy` chains, names §310/§322) belongs
   to `parseXrayElement`, which calls it and hands the pipeline a ready map.
2. `label` is computed by the caller: an Xray node is named by its **element**
   (`remarks` plus the §322 rules), not by a URI fragment.
3. The `drop_node` verdict travels back out (`XrayDropVerdict`): a bare `null`
   cannot tell "the registry rejected this record" from "there is no body", and
   `dropped[]` belongs to the caller.

`rawSource` stays the pretty-printed **Xray** object, byte for byte (§454) —
the sing-box map is the pipeline's working form, not what the provider sent.
That is also how the step-1 pass over verbatim bodies still recognises that an
Xray node is not its business: the object has no `type` key.

One consequence is worth naming: the `encryption` form check now removes the
node **at parse time** on this input too, as it already did for links and
sing-box bodies (§477). Before step 8 such a node collected the code but stayed
in the list as a working one, and only the build gate took it out.

**QUIC brought one structural change** (step 5). `tls.utls` and `tls.reality`
are forbidden on QUIC schemes, and until this step the *emitter* stripped them
(`TlsSpec.toSingboxForQuic`) — earlier than the sanitizer, which looked at
`emit()`. The registry rule therefore never saw the blocks, and a hand-written
pass (`forbiddenTlsBlockWarnings`, §469) had to report them. On the pipeline
the blocks reach the sanitizer in the mapper's raw map, `forbidden_for` +
`forbidden_codes` removes them and reports `tls_not_applicable_quic` itself,
one code per block. The emitter keeps its strip — a node edited in the Settings
form can still acquire a fingerprint — but it is no longer the only thing
standing between the block and the config.

A mapper takes the link's **raw text**, not a `Uri`: for vmess and shadowsocks
the link is not a URI at all — `vmess://` carries base64 where a URI keeps its
authority, and `Uri` lower-cases authority, which destroys the payload. The two
URI-shaped schemes call `Uri.tryParse` in their own first line. For the same
reason the tag fallback for a nameless link is built from the **body type**
(`shadowsocks`), not from the scheme (`ss`) — the tag is the node's identity.

---

## Wizard template (`assets/wizard_template.json`)

An asset template read once through `TemplateLoader.load()` (a singleton, deep-copied on each read).

### The template's sections

| Section | Role | Example / where it is used |
|---|---|---|
| `parser_config` | A legacy block (`version`, `parser.reload`); the app does not read it (§593) | Stays in the template for its shape only |
| `dns_options.servers` | The canonical DNS servers (system/google/cloudflare/quad9/adguard). Storage keeps `dns.servers[]` records (§439). | Resolved into bodies by `resolveDnsServersBodies` |
| `dns_options.rules` | The default DNS rules. Storage keeps `dns.rules[]` records (§061 dns-rules-refactor, formerly feature §041; §439). | Resolved by `resolveDnsRulesList` |
| `ping_options`, `speed_test_options` | UI features (HomeScreen, SpeedTest) | Never reach the sing-box config |
| `group_templates` + `default_directions` | §125/§267/§393 — the **SEED** for `directions[]` (on the first launch). The builder reads `directions[]` from storage. |
| `config` | The base of the sing-box config: log, inbounds, the route skeleton | Deep-copied at the start of `buildConfig` |
| `sections[].vars[]` | The UI's global variables — chapter `core` / `routing` / `dns` | Rendered by `TemplateVarListView` |
| `selectable_rules` | The catalog of preset rules (legacy inline plus bundle — spec 033) | The Presets tab on the Routing screen |

### Selectable rules — two modes

A preset in `selectable_rules[]` works in one of two modes:

**Legacy (up to v1.4.x, with no `preset_id`):**
```json
{
  "label": "BitTorrent direct",
  "default": true,
  "rule": { "protocol": ["bittorrent"], "outbound": "direct-out" }
}
```
The user copies it into a `CustomRule(kind: inline | srs)` through `selectableRuleToCustom` — the contents are copied by value.

**Bundle (v1.5+, with `preset_id` set) — spec 033:**
```json
{
  "preset_id": "ru-direct",
  "label": "Russian domains direct",
  "default": true,

  "vars": [
    {"name": "out", "type": "outbound", "default_value": "direct-out", "title": "Outbound"},
    {"name": "dns_server", "type": "dns_servers", "required": false, "default_value": "yandex_doh", "title": "Transport"},
    {"name": "dns_ip", "type": "enum", "default_value": "77.88.8.88", "options": [
      {"title": "77.88.8.88 · Safe", "value": "77.88.8.88"}, ...
    ]}
  ],
  "rule_set":    [ { "tag": "ru-domains", "type": "inline", "format": "domain_suffix", "rules": [...] } ],
  "dns_rule":    { "rule_set": "ru-domains", "server": "@dns_server" },
  "rule":        { "rule_set": "ru-domains", "outbound": "@out" },
  "dns_servers": [
    {"type": "https", "tag": "yandex_doh", "server": "77.88.8.88", "port": 443, "path": "/dns-query", "tls": {"enabled": true, "server_name": "safe.dot.dns.yandex.net"}, "detour": "@out"},
    ...
    {"type": "udp",   "tag": "yandex_udp", "server": "@dns_ip", "server_port": 53, "detour": "@out"}
  ]
}
```
`CustomRule(kind: preset)` stores a **thin reference** — just `{presetId, varsValues}`. The expansion (`preset_expand.dart`):
1. Resolves the variables from `varsValues` (or from `default_value` when the key is absent; a `required` var with no value aborts the expansion).
2. Recursively substitutes `@var` into `rule_set`, `dns_rule`, `rule` and `dns_servers`.
3. Filters `dns_servers` down to the single one whose `tag == vars['dns_server']`.
4. If `@out` resolves to `"direct-out"`, removes `detour` from the DNS servers (direct needs none).

Merging the fragments from different `CustomRule(kind: preset)` entries is an identical-skip by tag plus first-wins with a warning for real conflicts.

### Vars

`WizardVar` is shared between the global `sections[].vars[]` and the preset-local `selectable_rules[i].vars[]`. The supported types:

| `type` | UI | Substitution |
|---|---|---|
| `bool` | SwitchListTile | `"true"` / `"false"` → Dart bool |
| `text` | A TextField (plus a combo popup when `options` exist) | a string |
| `enum` | A dropdown mapping `title → value` | a string (the `value`) |
| `secret` | A TextField with an eye toggle plus Generate | a string |
| `outbound` (preset only) | An OutboundPicker | a string (a tag) |
| `dns_servers` (preset only) | A dropdown over `preset.dns_servers[].tag` | a string (a tag) |

**`options`** accepts two formats (kept legacy-compatible): a string literal (`"foo"` ≡ `{title: "foo", value: "foo"}`) or an object.

**`required: bool`** (default `true`) — an optional var gets a “— (none)” entry in the UI; choosing it clears the value.

### How the layers connect

```
wizard_template.json
  │  load (TemplateLoader)  →  WizardTemplate (in memory, shared)
  │
  ├── config       ──► _substituteVars(@global vars)                          ──► base config
  ├── customRules (one list of mixed kinds — preset/inline/srs)
  │    │  applyAllCustomRules — a single pass in storage order
  │    │  dispatched by kind. Cross-preset rule_set dedup happens through
  │    │  RuleSetRegistry.tryRegisterRuleSet (identical-skip / first-wins).
  │    │  (spec 062 — preset and inline used to run as two passes and the
  │    │   cross-kind ordering between them was lost)
  │    ├── kind: preset
  │    │    └─ expandPreset (pure) ──► PresetFragments
  │    │       └─ register rule_sets in registry; routing rule (if route enabled);
  │    │           DNS aspect (if dns enabled) → UnifiedApplyResult.{dnsRules, dnsServers}
  │    ├── kind: inline
  │    │    └─ a headless rule_set with non-empty match fields plus a routing rule
  │    │       (the tag auto-suffixed through registry.addRuleSet) (spec 030)
  │    └── kind: srs
  │         └─ a local rule_set at the cached path plus a routing rule (spec 030)
  ├── dns{} (storage) ──► applyCustomDns(template + extras)                   ──► config.dns
  ├── directions[] (storage) ──► _buildDirectionGroups(per-direction node_filter) ──► config.outbounds
  │   (§125/§267: the directions come from directions[], seeded from group_templates plus default_directions; with the block/direct options)
  └── sources[] kind: chain (storage) ──► the chain outbounds (type: chain, SPEC 110) ──► config.outbounds
      (§393 C: a chain is a SOURCE — an explicit route through 2+ hops, in packet order;
       §439: hops are NodeLinks resolved to final tags, an unresolved hop drops the chain)
```

**Why DoH/DoT in a bundle hardcode `server: "77.88.8.88"` plus `tls.server_name`:**
In sing-box 1.12 a DNS server of type `https` or `tls` addressed by hostname requires a `domain_resolver` (the tag of another server), otherwise the config does not load.

`@dns_ip` applies **only** to the UDP server — replacing the IP for DoH/DoT would break TLS (a certificate mismatch).

---

## The source tree

The structure after §089: thin screens with `<screen>/` subfolders, controllers split into
parts, and the large services separated by responsibility through `part`s. The per-file roles follow.
The tree describes the structure and the key files, not every file (609 Dart files under
`app/lib` as of 2026-11-17); a directory listed here holds more files than it names.

### `app/lib/`

```
main.dart                    # Entry point: ThemeNotifier, MaterialApp,
                             #   home: HomeScreen, navigatorObservers:[homeReturnObserver]
                             #   (there are no named routes — navigation is imperative)
```

#### `vpn/` — the Dart side of the native bridge

```
box_vpn_client.dart          # BoxVpnClient.I — a typed wrapper over the
                             #   MethodChannel/EventChannel; every call is
                             #   timeout-wrapped + safe-default; onStatusChanged stream
box_vpn_client/method_names.dart  # part: _Methods — a mirror of when(call.method) from VpnPlugin.kt
box_vpn_client/timeouts.dart      # part: _Timeouts — per-method Duration (status 3s, start 30s…)
box_vpn_client/models.dart        # part (§740): MemoryInfo, CoreCheck
cc_channel.dart              # §122 CcChannel.instance — the Dart client of the libbox CommandClient (it replaced
                             #   ClashApiClient): push streams for status/outbounds/groups/connections/dns (§180)
                             #   over the EventChannel lxbox/cc/* plus the imperatives (urlTestOutbound, getRules,
                             #   the getGroups unary pull, selectOutbound, closeConnection); the fan-out goes through
                             #   a broadcast (ONE native sink per channel, the §122 sink-leak guard)
cc_channel/method_names.dart # part (§740): _CcMethods — the 57 native method names CcChannel calls
cc_channel/models_*.dart     # parts (§740): the DTOs — tailscale · status · traffic · probe
cc_openconnect.dart          # §654 C the models of the lxbox/cc/openconnect stream (endpoints, pending challenge, tunnel)
platform_channels.dart       # §141 PlatformChannels — every MethodChannel/EventChannel name plus the Sora
                             #   editor viewType and channel prefix (§740: moved here from services/)
pprof_profile.dart           # §207 PprofProfile — one pprof profile: native pathAndQuery, file name, UI label
```

#### `config/`

```
config_parse.dart            # JSON5/JSONC → canonical JSON (for libbox) plus pretty-print (for the editor)
consts.dart                  # kAutoOutboundTag (✨auto), kDetourTagPrefix (⚙) — a mirror of wizard_template
```

#### `models/` — typed data (sealed hierarchies, no I/O)

```
node_spec.dart               # the sealed NodeSpec (11 variants: Vless/Vmess/Trojan/Shadowsocks/…)
                             #   Hysteria2/Naive/Tuic/Ssh/Socks + Wireguard + Masque §130); getEntries detour-chain;
                             #   the Awg value object (§097): the AWG/AWG2 fields of WireguardSpec (jc/jmin/jmax/
                             #   s1–s4/h1–h4/i1–i5), round-tripping parse/emit; null means ordinary WG
node_spec_emit.dart          # emit() per variant (NodeSpec → SingboxEntry); toUri() goes through the engine emitter
                             #   (uriViaEngineRequired, registry mapper sections) — hand-written only toUriTailscale
singbox_entry.dart           # sealed SingboxEntry = Outbound | Endpoint (WireGuard, Tailscale → Endpoint)
record_codec.dart            # §439 — re-exports codec/: the contract 1.0 record codec of storage, backup, rules file, Debug API
codec/                       # §439 — model ↔ record, pure functions, tolerant read
  source_record.dart         #   subscription / server / folder with nodes[] (server, unsupported)
  chain_record.dart          #   kind: chain — body{type: chain, …} + hops[] links
  auto_group_record.dart     #   folder member kind: auto — group{group_type, members, strategy, members_rule?, pool_badge?}
  rule_record.dart           #   rules[] — body in sing-box keys, refs/ref/vars, verbatim; splitJsonRuleArrays
  dns_record.dart            #   dns.servers[] (user/preset/template), dns.rules[] (user/preset/srs/template)
  node_link_record.dart      #   NodeLink ↔ {folder_id?, tag}; tolerant S1/S3 lifts
  record_read.dart           #   RecordRead — value or drop reason plus unknown body keys
node_link.dart               # §439 (D-112) NodeLink {folderId, tag} — a reference to a node; empty folderId = root
node_entries.dart            # NodeEntries{main, detours} — the result of getEntries
emit_context.dart            # the abstract EmitContext: allocateTag/addEntry plus selector and auto registration
template_vars.dart           # TemplateVars — the emit parameter, no fields since §593
tls_spec.dart                # TlsSpec + RealitySpec (utls/reality/alpn) → toSingbox()
transport_spec.dart          # the sealed TransportSpec (Ws/Grpc/Http/HttpUpgrade/Xhttp); XHTTP is a native
                             #   emit (§097, the core's with_xhttp: mode/x_padding_bytes/no_grpc_header)
node_warning.dart            # sealed NodeWarning + WarningSeverity (parse/emit warnings)
validation.dart              # sealed ValidationIssue + ValidationResult (dangling refs/empty urltest → fatal)
parser_config.dart           # the wizard_template.json models: WizardTemplate/PresetGroup/SelectableRule/WizardVar
custom_rule.dart             # the sealed CustomRule = Inline|Srs|Preset (routing rules; →§090, see the Overview)
server_list.dart             # sealed ServerList = SubscriptionServers | UserServer | FolderServers; DetourPolicy.overrideDetour
source_entry.dart            # §524 sealed SourceEntry = ContainerEntry | ChainEntry | OpaqueEntry — ONE list
                             #   record over sources[]; sourceKey/kind/enabled; the supertype the order lives on
                             #   and FolderMember.detour are NodeLinks (§439)
subscription_meta.dart       # SubscriptionMeta — the userinfo headers (traffic/expire/title/update-interval)
app_info.dart                # AppInfo — the metadata of installed applications (fetched natively)
background_mode.dart         # the BackgroundMode enum (never|lazy|always) — the tunnel's Doze behaviour
tunnel_status.dart           # TunnelStatus enum + TunnelStatusEvent (native status mapping + errorReason)
debug_entry.dart             # DebugEntry plus DebugSource/Level/Filter (a unified log line)
home_state.dart              # immutable HomeState + copyWith; configModel: ParsedConfig (§091,
                             #   re-parsed on a configRaw change); NodeSortMode (default/latency/name/
                             #   manual — §100: manual in the carousel and the menu, the mode plus the manual order
                             #   persisted in settings_storage); memoized sortedNodes; no Flutter
                             #   import (the sort-mode icons are NodeSortModeIcon in screens/home/widgets/nodes_header.dart)
outbound_option.dart         # §740 OutboundOption — an outbound tag or the reject sentinel for OutboundPicker
config_node.dart             # §091 ConfigNode plus ParsedConfig — the structural metadata of the assembled
                             #   config's nodes (type/section/detour/isMarkedDetour/detourRefCount/raw);
                             #   the §102/§103 eager transportLabel/securityLabel (the transport slot plus
                             #   TLS/Reality/+Vision, awg/awg2); parsed once per change of configRaw
direction.dart               # §125/§393 Direction — the routing directions (arbitrary tags, no cap; vpn-1 cannot be deleted)
source_chain.dart            # §393 C SourceChain — a hop chain as a SOURCE (SPEC 110): hops (NodeLinks, §439)
                             #   in packet order, strip/rewrite; the place is the record index in sources[]
auto_select.dart             # §322 the membership of an auto-select node (a folder) plus its parameters
import_rule.dart             # §302 ImportRule — the rules applied to a subscription's nodes on import
dns_ref.dart                 # §294/§439 typed models of dns.servers[]/rules[] (DnsServerRef, DnsRuleRef)
memory_limit_setting.dart    # §271 the core's memory limit (SetupOptions.oomMemoryLimit)
stop_reason.dart             # §279 a typed reason for an emergency stop or a revoke
traffic_snapshot.dart        # a snapshot of the traffic aggregates for the home screen
ui_msg.dart                  # UiMsg — a user-facing message with lazy rendering
```

#### `controllers/` — the ChangeNotifier state brokers

```
home_controller.dart         # the main VPN broker: _state/_vpn/_cc; the status handler; start/stop/
                             #   reconnect/reload; CommandClient groups (push + getGroups-pull);
                             #   the selection setters; the lifecycle
home_controller/config_io.dart          # part _ConfigIoMixin: load/saveParsedConfig, import, configChangedNeedRestart
home_controller/heartbeat.dart          # part _HeartbeatMixin: a watchdog over the silence of the CommandClient status stream
                             #   (§122, with no HTTP polling) plus dead-tunnel detection
home_controller/ping_orchestration.dart # part _PingMixin: single/group/mass URLTest, ten workers, epoch cancellation
home_controller/dependency_health.dart  # part _DependencyHealthMixin (§740): the §355 detour graph of the active config
home_controller/node_selection.dart     # part _NodeSelectionMixin (§740): node/group selection, pull-to-refresh of groups
subscription_controller.dart            # the subscriptions: List<ServerList>, add/remove/rename/toggle/move
                                        #   (§098 drag-reorder), fetch, buildConfig; §101 — rehydrationDone
                                        #   (fixing the startup race between rehydrate and bootstrap) plus an empty-fetch guard
                                        #   (an HTTP 200 with 0 nodes does not wipe the cached ones)
subscription_controller/subscription_entry.dart # part SubscriptionEntry: a ChangeNotifier wrapper over an immutable ServerList
subscription_controller/folder_ops.dart  # part _FolderOpsMixin (§740): folder and member operations (§234), WARP node generation
subscription_controller/link_notice.dart # part (§740): NodeLinkSubject, NodeLinkNotice
subscription_controller/node_budget_ops.dart # part: the §714 node budget
subscription_controller/cache_rehydrate.dart · core_reject_ops.dart
                                         # own libraries: §652 rehydrate from cache in an isolate · feature 478 verdicts
```

#### `screens/` — the UI (a thin screen plus its subfolder)

```
home_screen.dart             # the composition root (518 lines): it owns the brokers and the side effects
home/node_list_presenter.dart   # the §089 presenter: the §048 filter/split plus the §070 frozen-sort cache plus
                                #   the chip options; §103 variantsOfTag plus the canonical order of the variant chips
home/node_filter_view_model.dart# a ChangeNotifier VM: the regex/protocol/variants(§103)/sub/ping filters,
                                #   one !-negate per category (§096) plus the detour tri-state (a checkbox,
                                #   §096), plus the §083 per-direction memory
home/node_filter.dart           # a pure NodeFilter helper (the match predicates plus the inverts) plus extractEmojis
home/node_actions.dart          # the node's long-press actions; §099 — the copy-JSON variants (node /
                                #   server+detours(N)) moved into a dropdown inside View JSON
home/home_menus.dart            # showSortOptionsMenu (+ Custom/manual §100) + showPingSettings
home/home_dialogs.dart          # the top-level dialog and snackbar functions (update/permission/battery/revoked)
home/restore_backup.dart        # empty-state quick-restore flow (SAF)
home/source_lookup.dart         # the §091/§235 prefix filter: which sources (subscriptions, folders) own a
                                #   display tag; it replaced the §077 reverse map over node lists
home/direction_filters.dart     # §083 an immutable snapshot of a direction's match filters (plus the §103 variants)
home/filter_widgets.dart        # the filter chip and row widgets (the §095 viz-toggle chips, the §096 NegateToggle)
home/widgets/                   # node_list · home_controls · home_drawer (the nav hub) · nodes_header ·
                             #   traffic_bar · status_chip · progress_banner · filter_panel (§095
                             #   Filter mode: the Regex/Protocol/Subscribes/Settings tabs plus the summary chips)
                             #   · add_server_cta
routing_screen.dart          # the routing config (598 lines) plus LazyPersistMixin and _RoutingSrsCacheMixin (a part)
routing_screen/                 # widgets/ (custom_rule/preset_catalog/route_final/routing_group/srs_status) + menus
dns_settings_tab.dart        # the DNS tab of Routing (§655; was the DNS Settings screen) plus DnsTabWrites;
                             #   dns_settings_screen/ holds the editors and widgets/ (the server resolver
                             #   moved to services/dns/ in §740)
custom_rule_edit_screen.dart # CustomRule editor (456) + custom_rule_edit/ (edit_controller, tabs/, sections/, widgets/)
subscription_detail_screen.dart # a subscription's details (431 lines, a TabController) plus widgets/ (settings/source/meta)
subscriptions_screen.dart    # the subscription list (445 lines) plus widgets/ and the helpers (clipboard/paste/share/context)
stats_screen.dart            # the TabBarView host: Overview + Connections + LiveEvents (§288 removed PerAppTrace)
stats_screen/overview_tab.dart  # the Overview tab plus overview_models
stats_screen/                   # §264-266 Traffic Processing: trace_explorer + profiler_filter(+_sheet,
                             #   profiler_filters) + aggregate_detail_sheet ·
                             #   memory_detail_sheet · routing_section (the details are in features/044)
connection_detail/              # §662 one connection card for Conns and the profiler feed:
                             #   detail_data (adapters from CcConnection / TrafficEvent) + detail_sheet
live_events_tab.dart         # the Stats “Profiler” subtab (371 lines): event_tile/recording_header/unattributed_banner
tun_apps_tab.dart            # the per-app VPN routing subtab (384 lines) — shared by Stats and Routing
app_settings_screen.dart     # the application settings (516 lines): the General and Diagnostics tabs plus update_section
backup_screen.dart           # the snapshot export/import (229 lines) plus export_card/import_card/preview
lazy_persist_mixin.dart      # LazyPersistMixin — deferred persistence on the settings screens (flushed on exit); an edit is laid over the current storage (services/outside_edits.dart), outside changes are reread
# the monolithic single screens (no subfolder, 60–505 lines): about · add_server_wizard ·
#   app_picker · auto_group_edit (§322, an auto-select node) · direction_edit (§125/§393) ·
#   chain_edit (§393 C — the hop-chain editor, d&d over positions) ·
#   config · connections · crash_reports (§316, the core's Go panics) · debug ·
#   dns_server_edit · folder_detail (§234, a server folder mirroring
#   subscription_detail) · node_settings · oom_reports (§318, the core's OOM snapshots) ·
#   outbound_view · settings · speed_test · vpn_mode_tab (§119) ·
#   warp_experiment (§284, the endpoint generator) · warp_wizard (§130, the WARP/MASQUE wizard)
# owner_navigation.dart            # §258 the shared jump from a config tag to its owner screen
# probe_gate_mixin.dart            # §296 the probe's VPN gate: two CommandServers per process are impossible
```

#### `services/` — the service layer

```
parser/                      # Parser v2 (text → NodeSpec)
  body_decoder.dart          #   Layer-1: raw body → sealed DecodedBody (source kind from the registry's source_kinds.json, hand-written fallback without a registry; JsonFlavor removed in §483)
  amnezia_link.dart          #   an Amnezia vpn:// link → WG/AWG INI texts (base64url plus qCompress, §110)
  parse_all.dart             #   Layer-2: exhaustive switch DecodedBody → List<NodeSpec> (per-line null-skip)
  uri_parsers.dart           #   barrel + parseUri scheme-dispatcher
  uri_parsers/<proto>.dart   #   per-protocol entry points: each one only names the pipeline table for its scheme
                             #   (vless/vmess/trojan/ss/hy2/naive/tuic/ssh/socks/wg/masque) — since §480 they hold
                             #   no rules of their own
  mappers/uri_pipeline.dart  #   §472: the shared pipeline (mapper → RegistrySanitizer → parseSingboxEntry) and its
                             #   entry points parseUriViaPipeline / parseIniViaPipeline / parseXrayViaPipeline
  mappers/uri_mapper.dart    #   UriMapping — what a mapper hands the pipeline
  mappers/draft_sections.dart#   §480: which draft/overlay sections the loader reads (Flutter assets cannot be listed)
  engine/                    #   §480: the mapper ENGINE — it executes the registry's mapper sections, so a scheme's
                             #   rule is data (registry/protocols/<scheme>.json → mappers.<source kind>, our
                             #   divergences in assets/contract_draft/), not Dart. engine_mapper.dart is the bridge
                             #   (mapViaEngine / mapIniViaEngine / mapJsonViaEngine); section_loader + section read
                             #   the sections, lexer/decoders/document/source_space parse the input, interpreter
                             #   executes the records, emitter writes a link back
  json_parsers.dart          #   parseXrayElement + parseSingboxEntry (round-trip)
  singbox_config.dart        #   §368: a sing-box config or an array of them → nodes, groups and detours
                             #   (at parity with the Xray branch: two passes, dedup, synonyms)
  ini_parser.dart            #   §472 step 7: WireGuard INI → the `conf` section of the registry → the same pipeline
                             #   (the synthetic wg:// URI is gone; rawSource stays the INI text, §456)
  transport.dart             #   parseTransport (query→TransportSpec) only — §480 W7/W8: the reverse
                             #   direction (body→URI) is the mapper section inverting the same table,
                             #   and the handwritten transportToQuery is gone
  uri_utils.dart             #   shared: base64-safe decode, newUuidV4, tagFromLabel, packet-encoding
                             #   an allow-list, normalizeWGKey (32-byte base64 canon, D-030)
                             #   (§473/§472 step 7: the AWG MTU default and warning live in the registry)
contract/                    # §460 the contract registry inside the app (contract 1.1.0, TASKS_LXBOX §24)
  registry.dart              #   ContractRegistry.I — loads assets/contract/ (rootBundle behind an AssetLoader,
                             #   loadFromDirectory in tests); BodySchema by singbox_type with the refs expanded
                             #   (tls / multiplex / dialer inlined flat into the `__dialer` slot; transports by
                             #   the transport.type discriminator); WarningText per code from warnings.json
  body_sanitizer.dart        #   RegistrySanitizer.sanitize(body, scheme, coreVersion, platform) → SanitizeResult:
                             #   unknown_key, type/enum/format/bounds, on_invalid (drop/coerce/drop_node),
                             #   conflicts/requires, forbidden_for, min_core, platform, advisory, all_or_nothing.
                             #   Defaults are NOT materialised (PARSING_PRINCIPLES §2.4), key order stays as it came in
                             #   (`order` governs the emitter — that is wave W2), `tag`/`detour`/`type` untouched
  registry_warning.dart      #   the render side of RegistryWarning (the class itself lives in models/node_warning.dart,
                             #   because NodeWarning is sealed): title_<lang>/text_<lang> from the registry, ru for a
                             #   Russian UI and en otherwise, {path}/{value}/{param} substitution, severity by code
  parse_warnings.dart        #   the sanitiser at PARSE time — TWO passes, both appending RegistryWarning(path, value)
                             #   to node.warnings so the ⚠ on a subscription row names the field:
                             #     annotateAllFromRawBody  §472 step 1 — over the VERBATIM provider map. A node that
                             #       came as JSON keeps that map in rawSource (§455), and it still holds what the typed
                             #       parser strips on the way into the model: a key outside the schema, a blacklisted
                             #       flow, a TLS field the scheme forbids. Before step 1 such a node carried no codes at
                             #       all — only the build gate knew them, so the user read them in the build report
                             #       rather than on the node row (§470). A URI/INI node has no verbatim map (rawSource
                             #       is a link or an INI text) and this pass skips it; Xray-JSON is skipped too — its
                             #       rawSource is an XRAY object, and the mapper to a sing-box map is step 8 of §472
                             #     annotateAllWithRegistry §460 W2a — over emit() of the already built NodeSpec, which
                             #       is what URI/INI nodes are judged by, and what catches values the PARSE itself put
                             #       there (normalisation, all_or_nothing defaults)
                             #   The verbatim pass runs FIRST: on an equal (code, path) the earlier record wins, and its
                             #   value names what lay in the body rather than what the parse turned it into. The body is
                             #   NOT touched by either pass (the copy the sanitiser returns is discarded — cleaning stays
                             #   with the build gate), the core gates are off (applyCoreGates: false — min_core/platform
                             #   judge a build against a running core, not a parse), and dedup is by (code, path): a
                             #   hand-written class that names a field closes only that field, one without a path closes
                             #   its code entirely. Called from parseAll, the one funnel every input goes through
  warning_codes.dart         #   kWarningCodes: hand-written NodeWarning class → contract code, plus warningCodeOf()
                             #   and handwrittenWarningPath() — the field a hand-written class stands for, where the
                             #   class field IS that path. Lives in lib because both the conformance runners and the
                             #   parse-time dedup read them
  contract_docs.dart         #   §460 W2b contractWarningDocUrl(code) — the address of the page about a warning
                             #   code in OUR mirror of the contract docs (docs/contract/warnings.md#<code>, branch
                             #   main). The anchor is the code verbatim: gendocs emits an explicit <a id="<code>"></a>
builder/                     # NodeSpec + template → sing-box config
  build_config.dart          #   buildConfig() orchestrator → BuildResult; _BuildCtx (EmitContext + tag allocator)
  registry_gate.dart         #   §460 applyRegistryGate — the registry sanitiser over every node entry after
                             #   list.build(ctx) and before the post-steps; warnings → emitWarnings with the
                             #   registry text, drop_node removes the entry. Registry not loaded → no-op.
                             #   §577: an authored entry is edited only by hard rules (contract/body_edit.dart);
                             #   a soft code keeps the body and reports `(not applied)`
  server_list_build.dart     #   the per-subscription emit: the detour policy, tag allocation, selector/auto registration
  verbatim_body.dart         #   §455/§576 verbatimBodyOf — a node goes to the core VERBATIM (its rawSource, detour
                             #   stripped, an empty tag filled with the model tag) when all four hold: (1) the
                             #   container is an own server or a folder member; (2) the node is not an auto-select
                             #   group; (3) the record's source kind is exactly `singbox_outbound`; (4) the node's
                             #   text parses as a JSON object. Everything else, subscriptions included, goes
                             #   through the model
  if_engine.dart             #   the §120 typed template engine: var substitution plus the #if construct
  preset_expand.dart         #   expandPreset (CustomRulePreset → fragments, @var) + mergeFragments (§033);
                             #   §265: the globalVars parameter — ref-vars {"ref":…} take their value from the global scope
  rule_order.dart            #   §370 the sparse `num` axis that orders all rules (replaced the §264 `pinned` presets)
  rule_set_registry.dart     #   the registry of route.rule_set plus route.rules; it enforces tag uniqueness
  validator.dart             #   validateConfig: dangling refs, empty urltest → ValidationResult
  post_steps.dart            #   a barrel (part): the post-processing steps below
  post_steps/tls_transforms.dart  #   applyMixedCaseSni + applyTlsFragment (§028)
  post_steps/custom_rules.dart    #   applyAllCustomRules (preset/inline/srs in storage order, §062)
  post_steps/dns_rules.dart       #   applyCustomDns / resolveDnsRulesList (§061+§033)
  post_steps/dns_servers.dart     #   resolveDnsServersList/Bodies (§043+§044)
  node_link_resolve.dart     #   §439 NodeLinkTargets + resolveDeferredDetours — the second pass over detour links:
                             #   byFolder[id][raw tag], root nodes and names; an unresolved/self/ring detour drops its
                             #   carrier with a warning (cascading), never a direct connection
  node_link_pool.dart        #   §439 computeNodeLinkPool — the same targets for screens (final tags for display)
  post_steps/heal_dangling_resolve_servers.dart # §247 degrading broken server references in resolve rules
  post_steps/heal_legacy_dns_strategy.dart      # §246 a hotfix for an incompatible pair in dns.rules
  dns_ip_rules.dart                            # §692 IP conditions leave dns.rules
  post_steps/heal_unknown_utls_fingerprints.dart# §281 insurance against an unknown uTLS fingerprint
  post_steps/heal_invalid_reality.dart          # §343 insurance against a malformed REALITY block (short_id)
  post_steps/tun_packages.dart    #   applyTunPackages — the OS split tunnel (§046, the last step)
subscription/                # fetching and auto-updating subscriptions
  sources.dart               #   sealed SubscriptionSource (Url/File/Clipboard/Inline/Qr) + fetch (3-try backoff;
                             #   Proxy mode: one more try through the app's own proxy, path from usage_sender);
                             #   §129 a file subscription: url=file:<uuid> (input_helpers.isFileSubscription) reads
                             #   from the cache, not the network; switching online↔file is transactional
  auto_updater.dart          #   a five-trigger refresh plus a per-sub interval, retry/fail caps and dedup (§027)
  http_cache.dart            #   an on-disk cache of the last raw body plus headers (the offline rehydrate);
                             #   §101 — an atomic tmp→rename write (kill-safe under an unawaited save)
  input_helpers.dart         #   isSubscriptionUrl/isDirectLink (including awg://, §097)/isWireGuardConfig/isFileSubscription
settings_storage.dart        # the facade over lxbox_settings.json — thin delegates into the part files
settings_storage/io.dart            #   the atomic load/save/recovery (main→.bak→{}, §072); §439 the storage migration
                                    #   inside _load() with the one-time lxbox_settings.json.v0.bak copy
settings_storage/vars.dart          #   the vars domain plus the Wi-Fi history (§051)
settings_storage/sources_rules.dart #   §524 the ONE reader (_sourceEntriesOf) and the ONE writer (_writeEntries)
                                    #   of sources[]; getServerLists/getChains are slices of it. rules[] (§439)
settings_storage/chains.dart        #   §393 C/§439/§509 chain records in sources[] — §524: a FACADE by genus
                                    #   (chain tag gate, hop heal); _spliceSourceKind is gone
settings_storage/node_link_registry.dart # §439 (D-113/D-114) rewrite links on rename/move, clear them on delete
settings_storage/network.dart       #   route_final/dns{} models (DnsServerRef/DnsRuleRef)/ping_options (§040/§061/§439)
settings_storage/backup_tun.dart    #   the snapshot (§031) plus the tun-apps split tunnel (§046)
settings_storage/directions.dart    #   §125/§393 the directions (Direction CRUD plus the vpn-1 seed)
settings_storage/native_prefs.dart  #   NativePrefsKeys — the bridge into the Kotlin side's SharedPreferences
settings_storage/vpn_mode.dart      #   §119 the VPN mode (the per-app allow/deny lists)
settings_storage/warp.dart          #   §025/§130 the WARP/MASQUE accounts plus the generator's pool
traffic_profiler.dart        # the TrafficProfiler singleton (1243 lines, see the Overview): the rolling buffer and SSE
traffic_profiler/models.dart        #   part: TrafficEvent/Session + enums + JSON
traffic_profiler/internal.dart      #   part: the _ConnSnapshot correlation structure (§180's _DnsAccumulator and §044's _ConnMeta are gone)
debug/                       # localhost HTTP Debug API (§031)
  bootstrap.dart             #   applyDebugApiSettings — builds the DebugContext and restarts the server
  debug_registry.dart        #   nullable refs to the controllers (bound in HomeScreen.initState)
  context.dart               #   DebugContext — per-handler injection (requireHome/Sub, clock, log, config)
  contract/errors.dart       #   sealed DebugError (NotFound/Unauthorized/Conflict/…) — transport-agnostic
  transport/server.dart      #   DebugServer — an HttpServer on 127.0.0.1, the Router plus pipeline, the lifecycle
  transport/request.dart     #   DebugRequest — immutable snapshot, body read once (maxBodyBytes)
  transport/response.dart    #   sealed DebugResponse (Json/RawJson/Bytes/Stream/Error)
  transport/router.dart      #   longest-prefix mount/resolve
  transport/pipeline.dart    #   onion-chain middleware runner
  transport/config.dart      #   DebugServerConfig (port/token/timeout/maxBody/unauth-paths)
  transport/middleware/      #   error_mapper · access_log · host_check · auth · timeout
  handlers/                  #   /state /settings /action /profiler /rules /subs /config /logs /device
                             #     /files /diag /backup /wifi_history /help /ping /warp /directions (§275/§393)
                             #     /chains + /chains/{tag}/probe (§393 C — CRUD plus the layered probe)
                             #     /folders (§238) /pool (§208) (plus the _shared CRUD helpers)
  serializers/               #   home_state · storage (the denylist scrubber over sources[] records) · rules · subs (URL masking)
                             #   · chains (tag/enabled + source_chain canon)
warp/                        # §025/§130 WARP plus the MASQUE transport (it feeds warp_wizard_screen)
  warp_client.dart           #   registration with Cloudflare (POST /reg): the X25519 private key never leaves the device
  warp_account.dart          #   the WARP account (client_id→reserved, the keys)
  warp_endpoint_picker.dart  #   the pool of WARP endpoints plus a random endpoint/SNI (§148, curated)
  device_ipv6.dart           #   may the server address be IPv6: a global IPv6 (2000::/3) on a non-tunnel interface; failure → IPv4
  scan/                      #   the §284/§305 node generator: random seeding (IP × port × protocol)
  masque_account.dart · masque_keys.dart · masquerade_params.dart  #   §130 MASQUE (Cloudflare QUIC/CONNECT-IP)
settings_storage_keys.dart   # §439 the top-level storage keys (storage_version, sources, rules, dns)
storage_migration/           # §439 — the 2.23.2 form → contract 1.0 records
  legacy_form_v0.dart        #   the frozen 2.23.2 readers (ServerList/CustomRule/SourceChain/DNS refs); also rules file format 1
  migrate_storage.dart       #   migrateStorageDoc — a pure function over the document; dead keys, channels rename, report
  migrate_node_links.dart    #   final tags → NodeLinks by the pre-migration state (sub_cache bodies for subscriptions)
  legacy_autogroup.dart      #   the frozen autogroup:// reader: members keyed by identity → pairs (migration and 0.x import)
  ip_version_not_forced.dart #   form 3: strategies set by the old IPv6 switch → not set; root resolve_strategy → the traffic-processing record (also for a backup file)
node_link_address.dart       # §439 node addresses of containers (raw tags) for the registry and the pickers
lx_backup_slice.dart         # §439 the LX Backup 1.0 slice table: contract / setting / runtime per record key; declared = LxBox field of contract 1.0.1
app_log.dart                 # AppLog ChangeNotifier-singleton: per-source ring buffers + persistent warn/error (§043)
app_info_cache.dart          # AppInfoCache — a session cache of AppInfo by package plus a revision ValueNotifier
json_clone.dart              # deepCopyJson/deepCloneJson/deepEqualsJson (§089 P6 — shared by the builder and backup)
format_utils.dart            # formatBytes/formatDuration/formatTime (the canonical formatters)
relative_time.dart           # relativeTime(now, past) — "2h ago" (pure and testable)
url_mask.dart                # maskSubscriptionUrl — scheme://host/*** for logs and sharing
tag_resolver.dart            # §085 TagResolver — the single owner of the display tag (displayTag/isDetour)
rule_name_resolver.dart      # §165 — mapping the core's rule.String() (lossy and truncated) onto
                             #   rules[].name for Stats → Open now, by rule and Conns; with normalisation
template_loader.dart         # the wizard_template.json loader (a singleton, deep-copied per build)
rule_set_downloader.dart     # download+cache remote .srs (parallel, atomic tmp+rename, retry)
backup_service.dart          # exporting and importing a full settings snapshot (§031)
update_checker.dart          # the GitHub release check plus the dismissed-version guard (see §090 on the half-wired stub)
node_emoji.dart              # §094 emoji tags: the palette, the protocol-default emoji and insertion into rawBody
haptic_service.dart · community_servers_loader.dart · dump_builder.dart · url_launcher.dart ·
config_dirty_check.dart · error_humanize.dart · error_format.dart · parse_hints.dart ·
clash_log_pump.dart · logcat_reader.dart · stderr_reader.dart · exit_info_reader.dart ·
selectable_to_custom.dart · version_info.dart · wifi_history_listener.dart  # helpers
automation/                  # the §047 Dart side of automation (complementing the Kotlin Locale/Tasker plugin):
  automation_dispatcher.dart #   the dispatcher of incoming commands (start/stop/toggle/select-node/…)
  event_emitter.dart         #   the outgoing events (VPN up/down, sub-refresh) with throttling (OFF by default)
  handlers.dart              #   the command handlers on top of the controllers
l10n/                        # the §279/§285 localization subsystem (see the Localization section)
  get_local_text.dart        #   GetLocalText (the natural-key engine: .s/.plural, printf, fallback to the key); GetLocalText.en
  plural_resolver.dart       #   PluralResolver plus En/RuPluralResolver (the CLDR plural forms)
  locale_controller.dart     #   LocaleController — the owner of the locale-switch pipeline plus the dictionary
  template_overlay.dart      #   TemplateOverlay.apply/extract — the pre-parse overlay of the template
  app_language_reconcile.dart#   the three-way reconciliation between LocaleManager and storage (Android 13+)
project_links.dart           # §362 — the single source of the project's links plus the @placeholders
install_source.dart          # §390 — the install channel (github/play/fdroid): a dart-define, otherwise
                             #   by installingPackageName. It decides the updateUrl (where to send the user for an update)
lxbox_chat/                  # the L×Box chat (LxboxChat.I): what has arrived from the feed, dots; its letters are ai_chat/letters.dart
nudges/                      # the §105/§356/§357 nudges feed plus the active-time counter
  nudge_service.dart         #   the feed's models (i18n/since_version/mark_read) plus selection/markArrived/markRead
  nudge_nav.dart             #   the §357 pseudo-protocol lxbox://action:payload (route:/add:)
  nudge_state.dart           #   persisting the feed state (NudgeState.I): read/arrived/baseline; moves support_state.json once
  active_time_tracker.dart   #   the usage counter: the §187 native uptime plus the legacy wall clock
process_name.dart            # §154 — resolving a package to a process name (the profiler's attribution)
profile_dump_writer.dart     # §207 — serializing a pprof dump (goroutine/CPU) to disk
lx_backup.dart               # LX Backup: the entry into parsing, the import-target filter, shared coercions
lx_backup/                   # §740 parts by stage: constants · models · export · decode_0x · decode_10 · merge
# Subdirectories not itemised above, one line each:
chains/                      # §393 C the pure chain-editor helpers: form validation, hop candidates, hop targets (§740)
core_reject/                 # feature 478 — parsing the core's start refusal, the verdict, the retry runner
diagnostics/                 # §687 the connection test model, node diagnostics, the §725 Path MTU probe
dns/                         # DnsController facade, LX Backup dns section, server resolver and holds (§740)
mixins/                      # §704 mixins: path language, apply to the final config, preview, suggestions
probe/                       # §393/§296 ProbeController and the probe runner, layered chain probe
tailscale_state/             # §445 the index of Tailscale state directories (tailscale_state.json)
transfer/                    # §622 phone → TV settings transfer: code, envelope, sender, receiver
vpn_settings/                # §293 VpnSettingsFacade — the single point applying the VPN mode
wireguard/                   # §623 WG/AWG masquerade in the source text, WG INI export
workspaces/                  # §417 Workspaces: named copies of the app state (store + controller)
parser/parse_env_snapshot.dart # §740 ParseEnvSnapshot — the main isolate's parse singletons handed to a worker
parser/uri_lines_split.dart  # §772 a link list of 2000+ lines parsed in parts on several isolates inside the parse worker
```

#### `widgets/` — the cross-screen widgets

```
node_row.dart                # a node's row: the ACTIVE pill, the top-severity notification badge (§502, tap → warnings sheet),
                             #   the protocol label and the ping (it takes a NodeViewItem)
node_view_item.dart          # NodeViewItem — an immutable view row (static metadata plus the dynamics, §068)
emoji_picker_button.dart     # §094 — the emoji palette popup (node_settings, the add-server wizard)
reorder_grab_strip.dart      # §098 — one grab strip for drag-reorder (the routing and DNS rules ·
                             #   subscriptions · the node list in manual-sort mode, §098/§100)
outbound_picker.dart · template_var_list.dart ·
wifi_entry.dart · wifi_manual_add_dialog.dart · wifi_permission_dialog.dart · wifi_saved_picker_sheet.dart
ui_helpers.dart · app_theme_seed.dart · template_aware_state.dart · home_return_observer.dart
                             # §740 moved up from services/: snackbar helpers, the §735 theme seed,
                             #   the template re-read mixin on a locale change, the §076 NavigatorObserver
```

### `app/android/app/src/main/kotlin/com/leadaxe/lxbox/`

```
MainActivity.kt              # a FlutterActivity, the only component of the :ui process (§747): it registers VpnPlugin;
                             #   the /utils and /wifi_history channels; VPN-consent flow; QS-tile/shortcut quick
                             #   actions (settings and tunnel state are asked from :bg through BgClient);
                             #   ends the :ui process when the window is finished
editor/SoraEditorPlatformView.kt # §624 — the native code editor (sora-editor) as a platform view behind
                             #   every JSON field; the factory is registered in MainActivity; see “Native code editor”
vpn/VpnPlugin.kt             # the Flutter plugin (:ui): the MethodCallHandler for every /method — every handler that
                             #   needs the service side or the core is forwarded to :bg by name (§747, BgClient);
                             #   the status EventChannel; the lxbox/coreLog and lxbox/cc/* channels are fed with ready
                             #   frames of the event channel; the copy of TunnelState; app-icon encoding
vpn/StreamSinks.kt           # §747 :bg — the sinks of the window data streams (10 × lxbox/cc/*): the core clients write
                             #   into them, BgEventPipe.Sink turns a value into a frame; set by streamListen/streamCancel
vpn/UiLaunchRequests.kt      # §740 openConnectOpenRequest / taildropOpenRequest: MainActivity writes, VpnPlugin reads
vpn/AutomationBridge.kt      # the §047 seam into Dart (:ui): the Dart channel, sendAutomationBroadcast
vpn/AutomationRelay.kt       # §747 :bg — a native automation command / the native Stop as an event-channel frame
vpn/ProcessRole.kt           # §747 which process this is: :ui, :bg or unnamed (an error)
vpn/BgControlProvider.kt     # §747 the :ui → :bg channel: ContentProvider.call() with a reply, in :bg
vpn/BgMethods.kt             # §747 the service half of the VpnPlugin handlers (settings, tunnel state, stop/quit,
                             #   Path MTU, Taildrop, openconnect)
vpn/BgCcMethods.kt           # §747 the handlers that go to the core: the cc* calls of the screen client, the probe,
                             #   formatConfig / checkConfig / getCoreVersion
vpn/BgClient.kt              # §747 :ui — the ordered lane of calls, long calls answered by a frame, forward(),
                             #   the reader of the event channel
vpn/BgCodec.kt               # §747 MethodChannel values ↔ ByteArray (StandardMessageCodec), the ready EventChannel
                             #   envelope, BgError; EventFrames — the frame of the event channel
vpn/BgEvents.kt              # §747 the tunnel snapshot on the wire (BROADCAST_STATUS, tunnelSnapshot), launch extras
vpn/BgEventPipe.kt           # §747 :bg — the event channel to the window: one pipe, one writer thread, PipeQueues
                             #   (replies kept, snapshots coalesced, events and log bounded), BgEventPipe.Sink
vpn/BgLifecycle.kt           # §747 ending :bg when nothing needs it (BgLifecycle, bgMayExit); UiPresence
vpn/UiHold.kt                # §747 :bg — keeps the window process alive while the tunnel is up (a binding to
                             #   UiKeepAliveService, the empty service of :ui)
vpn/ConfigFile.kt            # §747 the config file: atomic write, read — used by both processes
vpn/AutomationCache.kt       # §740 the single access point of the lxbox_automation prefs file
vpn/BoxCommandClient.kt      # §122 — the screen client of the core through the libbox CommandClient (§745), in :bg (§747):
                             #   statusClient/screenClient/profilerClient; the addCommand subscription plus the write* commands
                             #   (§163/§164, the setStatusInterval power model). It replaced Clash HTTP
vpn/ScreenCoreSession.kt     # §745/§747 the holder of the screen client: ensure() when Started and the window is attached;
                             #   closed first when the command server closes, and when the window detaches
vpn/ServiceCommandClient.kt  # §745 the service-role client (held by CoreSession): openconnect, the notification
                             #   node label, Taildrop sending and saving
vpn/CommandClientShared.kt   # §745 what both clients share: the lxbox-cc lane, the no-op handler, the emitters,
                             #   the core-type → map converters, the unary calls both roles need
vpn/CoreSession.kt           # §742 the holder of the service-role client
vpn/BoxVpnService.kt         # the Android VpnService plus the PlatformInterface side (the thin §049 split):
                             #   service commands (Intents) in the companion; tunnel state lives in TunnelState (§742);
                             #   openTun (Builder.establish, allowBypass §069, the per-app routes); it forwards into BoxService
                             #   §119: libbox calls openTun ONLY when a tun inbound exists
                             #   (with vpn_mode=proxy and a config without a tun there is no openTun, no establish and no VPN slot)
                             #   The foreground/protect/override paths are tun-agnostic, so proxy mode is config-only and Kotlin is untouched
vpn/BoxService.kt            # CommandServerHandler — it owns the libbox runtime (fileDescriptor/commandServer)
                             #   AtomicReference, serviceScope); startSingbox/doStop/serviceReload; setStatus broadcast
vpn/BoxApplication.kt        # Application, runs in both processes (§747): onCreate = initCommon, then initServiceSide
                             #   in :bg or initUiSide in :ui; ensureLibbox() — Libbox.setup, lazy, :bg only;
                             #   singletons wifiObserver (:ui), wifiStateCache
vpn/CrashRecovery.kt         # §334 — “the previous run crashed” (a non-empty CrashReport-lxbox.log in
                             #   tempPath). The detection must run STRICTLY before Libbox.setup, which archives it
vpn/PlatformInterfaceWrapper.kt # libbox PlatformInterface: localDNS→LocalResolver, findConnectionOwner, readWIFIState
vpn/PProfClient.kt           # §207 — the libbox PProfServer (goroutine/CPU dumps, ports 6060..6065; loopback only)
vpn/DefaultNetworkMonitor.kt # §087: detect genuine iface switch (prev!=new), debounce 1500ms → resetNetwork
vpn/DefaultNetworkListener.kt# a ConnectivityManager.NetworkCallback inside a coroutine actor (ported from SagerNet)
vpn/LocalResolver.kt         # LocalDNSTransport — DNS queries bound to the underlying network (not the tun)
vpn/PathMtuProbe.kt          # §725 channel path_mtu (:ui) → the probe in :bg: one ICMP echo with DF on the physical network (bindSocket + protect), past the tun and the core
vpn/PathMtuPacket.kt         # §725 the size and bytes of that echo, pure: the probed size is the whole IP packet, the kernel adds only the IP header
vpn/ConfigManager.kt         # :bg: the cached config text (invalidated by configSaved) + the notification labels
vpn/ServiceNotification.kt   # the foreground-service notification (typed SPECIAL_USE on API 34+); the §182 action buttons
vpn/VpnStatus.kt             # the Stopped/Starting/Started/Stopping enum (the native side of the status)
vpn/BootReceiver.kt          # the BOOT_COMPLETED auto-start plus the boxvpn_boot mirror (every access through prefs())
vpn/NativeCache.kt           # §707 Kotlin's own cache, the lxbox_native_cache prefs file
vpn/VpnWatchdog.kt           # §428 the dead-hand alarm that restarts a tunnel whose process died
vpn/ProbeSession.kt          # §236 a headless probe (:bg): a temporary CommandServer plus a tun-less config while the
                             #   VPN is off
vpn/Taildrop*.kt             # §707 Taildrop: sending, receiving into Downloads, notifications, service files,
                             #   the Share and Send-clipboard activities (TaildropClip holds the clipboard feeds)
vpn/StopTrace.kt · SerialLane.kt · CacheDbLockRetry.kt · L10n.kt · LocaleChangedReceiver.kt ·
  NotificationButtons.kt · OpenConnectCallbackServer.kt
                             # §668 stop trace · §732 ordered core calls · §703 cache.db retry · §279 native locale ·
                             #   §707 notification buttons · §654 C SSO loopback listener
LanTransferSender.kt         # §622 sending settings to a TV past our own tunnel
appfunctions/                # §721/§750 Android AppFunctions behind a toggle: VPN start/stop/status, address and exit
                             #   checks, exits, app search (native) + getApiHelp/callApi (gateway to the Debug API handlers)
vpn/LxBoxTileService.kt      # the QS tile toggle (§032) with optimistic rendering
vpn/QuickShortcuts.kt        # dynamic launcher shortcuts (Connect/Disconnect)
vpn/QuickAction.kt           # connect/disconnect/toggle through the window: accepted only from the app itself —
                             #   via the non-exported alias .QuickActionActivity, or (shortcuts pinned by an older
                             #   version) when the system names our package as the launcher
vpn/LxBoxIntentReceiver.kt   # the §047 raw broadcast API: nine incoming actions, an optional permission gate, setEnabled
vpn/WifiInfoReader.kt        # §051 the single source of the Wi-Fi SSID/BSSID (a permission preflight, a sealed Result)
vpn/WifiStateCache.kt        # §569 API 31+: NetworkCallback(FLAG_INCLUDE_LOCATION_INFO) → cached SSID/BSSID for WifiInfoReader
vpn/WifiNetworkObserver.kt   # §051 auto-record: NetworkCallback → WifiHistoryBridge → Dart onWifiSeen
vpn/PermissionUtils.kt · Extensions.kt  # the SDK-gated permission check; small Kotlin extensions

automation/                  # the §047 Locale/Tasker plugin (FIRE_SETTING/QUERY_CONDITION) — see ../docs/AUTOMATION.md
automation/LocaleApi.kt              #   the twofortyfouram standard's constants plus JSON bundle (de)serialization
automation/LocaleSettingReceiver.kt  #   FIRE_SETTING → the shared action handlers (start/stop/toggle directly)
automation/LocaleConditionReceiver.kt#   QUERY_CONDITION → TunnelState.status and the active cache → a result code (SATISFIED)
automation/LocaleQuickActionActivity.kt # a one-tap Start/Stop/Toggle (Theme.NoDisplay, a headless setResult plus finish)
automation/LocaleSettingEditActivity.kt # the “Custom…” edit screen: a RadioGroup of commands plus a selector
automation/LocaleConditionEditActivity.kt # the condition edit screen (VPN up / active node= / active group=)
```

---

## Data flows

### 1. Starting the VPN

```
User tap Start (toggle button)
  │  HapticService.onConnectTap()
  ↓
HomeScreen._startWithAutoRefresh()
  │  (no HTTP fetch — auto-update is a separate concern, spec 027)
  ↓
HomeController.start()
  ↓
BoxVpnClient.startVPN() → MethodChannel → VpnPlugin
  ↓
BoxVpnService.onStartCommand()
  ├─ resetScope() → fresh serviceScope
  ├─ startForeground notification
  └─ serviceScope.launch {
       startCommandServer()
       DefaultNetworkMonitor.start(serviceScope)
       Libbox.newService(config) → libbox creates tunnel
     }
  ↓
Broadcast STATUS_CHANGED → "Started"
  ↓
EventChannel → Dart: HomeController._handleStatusEvent()
  ├─ state.configChangedNeedRestart = false
  ├─ HapticService.onVpnConnected() — medium impact
  └─ AutoUpdater.onVpnConnected() — triggers refresh after 2 min
  ↓
CommandClient: connectScreen() → the groups push stream (selectors only) plus
  getGroups() as a unary pull (deterministic filling, since the push is leaky)
  ↓
UI updates: group dropdown, node list, traffic bar
```

#### When the core refuses the config (feature 478)

The core validates the config **as a whole** and refuses to start on the first
node it cannot accept, naming it: `initialize outbound[3] vless[🇩🇪 Frankfurt]:
parse encryption: unknown encryption appearance`. One node from a provider
would otherwise cost the user every node, so the start above has a second
branch. There is no pre-start check — a successful start costs nothing:

```
Start
└─ реальный старт ядра (первый, сигнальный)
   ├─ принято → VPN поднят → конец
   └─ отказ
      ├─ ошибка не про узел / без тега / тег не сопоставился → ошибка, как сейчас → конец
      └─ ошибка называет узел → выключить узел + причина
         └─ цикл check (тихо, без туннеля): пересобрать конфиг → checkConfig
            ├─ назван узел → выключить + причина → следующий круг
            │  └─ после 10 кругов → диалог
            │     ├─ Keep checking → следующий круг, дальше без предела
            │     └─ Stop → конец, VPN не поднят, выключенные остаются выключенными
            ├─ ошибка не про узел / тот же тег назван повторно → ошибка → конец
            └─ чисто → реальный старт ядра (второй, финальный)
               ├─ принято → VPN поднят → плашка «выключено N» → конец
               └─ отказ → ошибка, как сейчас → конец
                  (если ошибка называет узел — он тоже выключается с причиной,
                   но третьего старта нет: следующее нажатие Start начнёт заново)
```

Two real core starts per press, signalling and final; everything between them
is `Libbox.checkConfig` with no tunnel and no service. The loop is finite by
construction — each round switches one node off, and a round with nothing to
switch off breaks out (PARSING_PRINCIPLES §9.5).

The automaton (`services/core_reject/core_reject_guard.dart`) is pure: the
core, the config build and the storage reach it through the `CoreRejectHost`
interface, implemented over the controllers in
`screens/home/core_reject_host.dart`. The core's error arrives asynchronously
on the status event, so the real start is awaited through a completer
(`HomeController.startAndAwaitVerdict`). The error string is parsed by PARSING_PRINCIPLES
§9.1–§9.2 (`core_error_parse.dart`) and the tag is resolved to its source node
through `BuildResult.nodeByEmittedTag`, the reverse map the same build
produced (§9.3) — so a derived entry (a chain hop, a folder member, WARP, a
subscription prefix) leads back to the node the user owns. Starts with no UI
(auto-start, the §428 watchdog, the QS tile, the §047 Intent API) have no
dialog, so the round limit stands and the answer is always Stop. The stored
verdict is in `STORAGE.md`; the invariants are in `GUARDS.md`.

### 2. Adding a subscription and auto-config

```
Paste/QR/file → SubscriptionsScreen._add() | _pasteFromClipboard()
  ↓
SubscriptionController.addFromInput(text)
  ├─ isSubscriptionUrl → add SubscriptionServers entry + _fetchEntry
  ├─ isWireGuardConfig → parseWireguardIni → UserServer entry
  ├─ isDirectLink → parseUri → UserServer entry
  └─ isJsonOutbound → parseAll(decode(json)) → UserServer entries
  ↓
_persist() — writes to lxbox_settings.json
  ↓
_regenerateAndSave() — auto (v1.3.1+)
  ├─ generateConfig() — no HTTP, local assembly only
  └─ homeController.saveParsedConfig(config)
        ├─ changed = canonical(new) != canonical(state.configRaw)   (§116 text diff)
        ├─ needRestart = changed && (tunnelUp || prev)              (§323 — no longer sticky
        │                                                            when changed == false)
        └─ if (needRestart && tunnelUp): ask the core                (§324)
              formatConfig(saved + OverrideOptions) vs runningConfigRaw
                fresh   → needRestart = false   (cosmetic-only difference)
                stale   → keep
                unknown → keep (conservative: core could not answer)
  ↓
UI refreshes row (subtitle: "<PROTOCOL> server") + snackbar
  ↓
If tunnelUp: pink "Config changed — restart VPN" banner (spec 003 §8a)
```

### 3. Subscription auto-update (spec 027)

```
Trigger: appStart | vpnConnected+2min | periodic(1h) | vpnStopped | manual(force)
  ↓
AutoUpdater.maybeUpdateAll(trigger, force)
  ├─ if _running → skip (dedup)
  ├─ candidates = entries.filter(_shouldUpdate)
  │   └─ _shouldUpdate: enabled ∧ !frozen(fails>=5) ∧ !minRetry(15min) ∧ (force ∨ interval elapsed)
  │       (§129: the auto-updater skips subscriptions with url=file:<uuid> — they are read from the cache)
  └─ for entry in candidates:
       ├─ _inFlight.contains(url) → skip
       ├─ refreshEntry(entry, trigger)  → _fetchEntryByRef
       │    ├─ lastUpdateStatus==inProgress → skip (crash-safe guard)
       │    ├─ mark inProgress + persist
       │    ├─ parseFromSource(UrlSource)
       │    ├─ HttpCache.save(url, body, headers)
       │    └─ copyWith(lastUpdated, lastUpdateStatus, nodes, consecutiveFails)
       └─ sleep 10s ± 2s (between subs)
```

### 4. Subscription metadata

```
HTTP Response Headers:
  profile-title: base64:...           → subscription display name
  subscription-userinfo: upload=N; ...→ traffic quota + expire
  profile-update-interval: 24         → updateIntervalHours
  support-url: https://t.me/...
  profile-web-page-url: https://...
  content-disposition: filename="..." → fallback for title (v1.3.0+)
  ↓
Stored in SubscriptionMeta → SubscriptionServers.{name, meta, updateIntervalHours}
  ↓
Displayed in:
  - Subscription list row: "124 nodes · 🔄 24h · 🕐 3h ago · (2 fails)"
  - Subscription detail → Subscription block (URL, interval picker, status, refresh)
  - Source tab: live GET with headers view
```

### 5. Persistent storage

L×Box's state lives in two places with different semantics:

- **`wizard_template.json`** is the **catalog**: what exists at all (the presets, vars, sections and defaults).
- **`lxbox_settings.json`** is the **user state**: what the user chose and configured (the vars overrides, sources, rules, and so on). Since §439 sources, chains, rules and DNS records are stored as contract 1.0 records ([STORAGE.md](STORAGE.md#storage-form-and-migration-439)).

#### Where a setting lives

1. A setting is anything the user chooses. Every setting lives in
   `lxbox_settings.json`. A setting of a node, folder, subscription or rule is
   a field of its record. The backup, the import, the Debug API and the UI know
   this file and nothing else.
2. Kotlin runs without Flutter: at boot, in the VPN service, in the
   notification. It reads one mirror, the SharedPreferences file `boxvpn_boot`,
   and Dart fills it: the JSON first, then the mirror, with a full resync on
   every start. Kotlin does not write a setting and does not open the JSON. A
   value Kotlin needs that is computed from settings (`has_tun`, the final tags
   of the nodes with Taildrop options) goes into the same mirror and nowhere
   else.
3. Kotlin's internal cache is one SharedPreferences file, `lxbox_native_cache`:
   what Kotlin chose or remembered by itself and the user never configured.
   Kotlin writes and reads it, Dart does not know about it, it is not backed
   up. A broken or empty file is an empty cache.
4. Kotlin opens exactly three files in `shared_prefs/`, each through one access
   point (§740): `boxvpn_boot` (`BootReceiver.prefs()` — the settings mirror,
   Dart writes, Kotlin reads), `lxbox_native_cache` (`NativeCache` — Kotlin
   writes and reads) and `lxbox_automation` (`AutomationCache` — the §047 cache
   of the active node/group and the node/group lists: Dart pushes it through
   `setAutomationActiveState`, the Locale receivers and edit screens read it
   while the engine may be asleep; runtime state, not a setting). The fourth file,
   `FlutterSharedPreferences`, belongs to Dart's `shared_preferences` plugin and is
   read only for the one-time move of the theme key (§707 iter. 9). A new key for
   Kotlin is a line in the key list of one of these files, not a new
   `getSharedPreferences`.
5. Dart's state and caches (`sub_cache/`, logs, `nudges_state.json`) are
   files of their own and do not go into the JSON.

```
   UI · Debug API · backup import
              │ write
              ▼
     lxbox_settings.json ─────────── the only place a setting lives;
       (SettingsStorage)             an entity's setting = a field of its record
          │           │
   read   │           │ push: the keys Kotlin needs + values computed from them
   (Dart) ▼           ▼
   in-memory cache   SharedPreferences boxvpn_boot ── the only mirror, Dart writes
                              │ read only
                              ▼
                 Kotlin without Flutter: boot auto-start · VPN service · notification
                              │ its own choices (last recipient, restart guard, …)
                              ▼
                   SharedPreferences lxbox_native_cache ── Kotlin's cache, Kotlin writes

   not settings → memory / own files: sub_cache/, applog, in-flight Taildrop files
```

#### Catalog (template, bundled in APK)

```
app/assets/wizard_template.json     # rootBundle.loadString(), template_loader.dart
├── parser_config           # §026 — legacy, not read by the app (§593)
├── dns_options             # §043+§044 — default DNS servers + rules
├── ping_options            # §040 — default URL + presets
├── speed_test_options      # §015 — speed-test endpoints
├── group_templates         # §267 — the magic_nodes registry plus the direction/auto templates (the SEED for directions)
├── default_directions[]    # §267 — the direction seed (vpn-1..2); the builder reads directions[] from storage
├── sections[]              # §022 — the Wizard UI chapters (the vars grouped by topic)
├── config                  # the native sing-box section with @var placeholders
│   ├── log / dns / inbounds / endpoints / outbounds / experimental
│   └── route               #   rules[] / rule_set[] / final / default_domain_resolver
└── selectable_rules[]      # §033 — the preset catalog: block-ads, ru-direct, and the rest
                            #   ru-inside, bittorrent-direct, private-ip-direct
```

#### Contract registry (bundled in APK, §460)

```
app/assets/contract/VERSION              # the contract version (1.1.0)
app/assets/contract/registry/*.json      # tls, transports, multiplex, dialer, warnings, allowlists…
app/assets/contract/registry/protocols/  # the body schema per protocol (vless, naive, wireguard…)
```

`assets/contract/` is a **mirror** of the vendored copy `app/contract/`, laid down by
`tool/sync_contract.sh`. The copy is committed too (its source of truth is still the launcher
repo; without the copy CI skipped the corpus), and the registry has to reach the APK — CI and the F-Droid buildserver have no launcher
checkout, and a missing asset directory fails `flutter build` outright. So the files the app
reads are mirrored into `assets/contract/`, and `tool/check_contract_lock.dart` refuses a mirror that drifted from the
copy. Flutter asset directories are not recursive, hence `registry/` and `registry/protocols/`
are declared separately in `pubspec.yaml`.

**The flow.** `main()` calls `ContractRegistry.I.load()` before `runApp` (its own try/catch — a
load failure is logged and the app runs without the registry, as it did before §460). Then, in
every `buildConfig`, `applyRegistryGate` runs the schema sanitiser over each `outbounds[]`/
`endpoints[]` entry produced from node sources: unknown keys and values the core would reject go
away before the config reaches libbox, and the warnings carry the registry's own text in the UI
language. Direction groups and the template's service outbounds are not node bodies and are not
touched. A valid config comes out byte-identical — the gate removes, it does not rewrite or
reorder.

**The documentation mirror (`docs/contract/`, §460 W2b).** The same script lays down a second
mirror — the pages `contract/docs/generated/**`, byte for byte, into the committed `docs/contract/`
at the repo root. These pages are written by the launcher's `tools/gendocs` generator out of the
registry; we do not keep a generator of our own, because the registry here is the same one under
the same `contract.lock`. The mirror exists so that the "Learn more" link on a warning card points
into our repository: the release APK matches `main`, and the launcher's own pages run ahead of the
contract the installed build was compiled against. The pages do **not** go into the APK — the text,
the cause and the remedy already live in the registry and are shown offline; the link is for
someone who wants the whole page. `docs/contract/README.md` is the only file the script writes
itself (contract version, the `contract.lock` sha, "do not edit by hand"); the pages carry no added
header, or they would not be byte-identical. `contractWarningDocUrl(code)`
(`services/contract/contract_docs.dart`) builds the address; the anchor is the code itself, since
gendocs emits an explicit `<a id="<code>"></a>` before each section. Two guards watch the mirror:
`tool/check_contract_lock.dart` compares it file-by-file with the copy, and
`test/contract/docs_mirror_test.dart` checks that every registry code still has an anchor and that
the README names the version that ships in the APK.

#### The user state (on the device)

```
<getApplicationDocumentsDirectory>/
├── lxbox_settings.json     # SettingsStorage (Dart) — the main state file:
│                           #   storage_version (§439) / vars / sources[] (subscriptions, servers,
│                           #   folders, then chains) / rules[] / dns{} / ping_options /
│                           #   route_final / directions[] (§125/§393, replaces enabled_groups) /
│                           #   last_global_update (legacy, §593) / presets_migrated / directions_migrated
├── lxbox_settings.json.v0.bak  # §439 — the 2.23.2-form original, copied once before the migration
├── rule_sets/              # §011 — the cache of binary .srs files (+ §366 .meta.json sidecars)
│   └── <ruleId>.srs
├── workspaces.json         # §417 — the workspace manifest (current, slots, pending)
├── workspaces/<name>/      # §417 — saved workspaces: a copy of lxbox_settings.json,
│                           #   rule_sets/ and sub_cache/ — the working paths above never move
├── applog.txt              # §038/§043 — JSON lines, a 200-line / 64 KB ring
└── corelog.txt             # §043 — JSON lines, a 200-line / 64 KB ring

<Context.filesDir>/         # native `files/` = Dart getApplicationSupportDirectory() —
│                           # NOT the documents dir (Android: app_flutter/) (§316/§414)
├── singbox_config.json     # ConfigManager (Kotlin) — the final sing-box JSON
├── singbox_config.version  # §768 — versionCode of the app that wrote the config; another
│                           #   version → the window rebuilds it, a background start refuses
├── start_after_rebuild     # §768 — a background start waits for that rebuild; the window
│                           #   takes it and starts the VPN after rebuilding
├── cache.db                # libbox cache_file (basePath = filesDir)
└── sub_cache/              # HttpCache — the raw body plus headers of the subscriptions;
    └── <url.hashCode>{,.headers}   # the only persisted source of subscription nodes (§027/§129)

SharedPreferences (Android), shared_prefs/:
├── boxvpn_boot                          # the MIRROR, Dart writes, Kotlin reads
│   ├── auto_start_vpn, keep_vpn_on_exit, background_mode,
│   │   core_logs_enabled, core_logs_verbose, allow_bypass, auto_redirect,
│   │   memory_limit, notification_stop, notification_restart,
│   │   notification_send                # a copy of the native_prefs JSON section;
│   │                                    # the truth lives in lxbox_settings.json
│   └── has_tun, app_language, appfunctions_enabled,
│       taildrop_commands_off_tags,
│       taildrop_autosave_off_tags,
│       direction_auto_tags,
│       automation_emit_state            # derived from settings, live only here
└── lxbox_native_cache                   # Kotlin's own cache, Kotlin writes and reads, not backed up
    ├── clip_tag, clip_peer, clip_name   #   the last recipient of the Send window
    └── vpn_desired, sticky_restart_count, sticky_restart_window_start,
        last_pushed_locale, shortcut_relabel_pending
└── lxbox_automation                     # AutomationCache (§047): Dart pushes, the Locale plugin reads
    └── active_node, active_group, all_nodes, all_groups   # runtime state, not settings, not backed up

FlutterSharedPreferences — the Dart plugin's file, read once for the legacy theme key.
```

##### The three storage levels of the native prefs

The Android settings of the `native_prefs` section (`auto_start`, `keep_on_exit`,
`background_mode`, `core_logs_enabled`, `core_logs_verbose`, `allow_bypass`,
`auto_redirect`, `memory_limit`, and the notification buttons
`notification_stop`, `notification_restart`, `notification_send`) live at
three levels (§189 / §192). `native_prefs` holds the phone's own settings; the
keys Kotlin needs are mirrored, `app_theme_mode` is not.

| Level | Where | Role |
|---|---|---|
| **disk / the truth** | `lxbox_settings.json` → the `native_prefs` section | the source of truth |
| **memory** | the native `SharedPreferences` `boxvpn_boot.*` | a working copy for the **Dart-less** moments |
| **in-memory** | `SettingsStorage._cache` | a lazily loaded cache of the JSON inside the Dart process |

**Why a native copy is needed:** some code runs when the Flutter engine is
unavailable, and Kotlin reads the mirror only, never the JSON — `BOOT_COMPLETED` (the
`BootReceiver` auto-start), a swipe `onTaskRemoved` (the keep-on-exit decision),
and `openTun`/`establish` (allow_bypass, per-app). These points read the native copy **synchronously**.

**The write-through path plus the sync at startup:** any `SettingsStorage.setNativeBool` or
`setNativeBackgroundMode` writes the JSON first and then mirrors into native (over the method
channel); native **never** writes the JSON. At startup (`bootstrapAndSyncNativePrefs()` from
`main.dart`): no section means bootstrap (a native⇒JSON seed, the only native⇒JSON write);
a section present means sync (JSON⇒native, the disk overwrites memory and the divergence
repairs itself). Every writer (the UI, the `backup_service` import, the Debug API) must go
through this layer — direct native writes are ephemeral (the sync rolls them back).
[`lib/services/settings_storage/native_prefs.dart`](../app/lib/services/settings_storage/native_prefs.dart).

**`has_tun` (§192)** is a mirror key **derived** from `vpn_mode` (§119):
`vpn` and `vpn_proxy` yield `true`, `proxy` yields `false`. It is mirrored on a mode change and
at startup; it gates `VpnService.prepare()` (in proxy mode `prepare` is never called — it would
pointlessly claim the VPN slot and revoke another active VPN). Being computed, it is neither in
the backup block nor in the `native_prefs` JSON section — it lives only in `boxvpn_boot.has_tun`.

#### Builder (template + user-state → final config)

`build_config.dart` merges the template's `config` section plus `selectable_rules[*]` (through `expandPreset`) and the storage state into the final config.

**Idle-suspend (§128/§215, the core's SPEC 020).** Configuring the threshold (the template variable `wg_idle_suspend`, §709; until §709 the storage key `route_idle_suspend`).

The storage migration (`SettingsStorage`, §439): a document without `storage_version`
is converted inside `_load()` — the frozen 2.23.2 readers (`storage_migration/legacy_form_v0.dart`)
read `server_lists` / `chains` / `custom_rules` / `dns_options` into models, the record
codec writes `sources[]` / `rules[]` / `dns{}`, node references become NodeLinks, folder
members `autogroup://` become `kind: auto` records, keys with no readers are removed and
`channels` is renamed; the original bytes go to `lxbox_settings.json.v0.bak` once. The same
`migrateStorageDoc` runs on the old-form inputs: a workspace slot, the internal backup, Debug
`POST /backup/import`. `config.json` built from one state before and after the migration is
byte-identical (golden tests). Details: [STORAGE.md](STORAGE.md#storage-form-and-migration-439).

Removed earlier: `migrateProxySources` (`proxy_sources` → `server_lists`), `_absorbLegacyAppRules`,
the `enabled_rules` / `rule_outbounds` conversion (§159); `_migrateLegacyDnsServers`
(pre-§044 DNS server shapes, §439).

Sensitive fields are filtered on `GET /state/storage` by the denylist scrubber in `services/debug/serializers/storage.dart`.

---

### 6.5. Traffic profiler (§044 / §048)

`TrafficProfiler` is a singleton ChangeNotifier holding a system-wide
rolling buffer of events. Everything is in memory; persistence is deliberately absent. Spec: [`docs/spec/tasks/044F-per-app-traffic-profiler/spec.md`](./spec/tasks/044F-per-app-traffic-profiler/spec.md).

```
              ┌────────────────────────────────────────┐
              │  TrafficProfiler (singleton)            │
              │   _active: Session? + _completed: Q[5]  │
              └────────────────────────────────────────┘
                     ▲                    ▲
                     │ events             │ events
                     │                    │
        ┌────────────┴────────┐  ┌────────┴──────────────────────┐
        │ DNS stream (§180)   │  │ Connections push (§168)       │
        │  CcChannel.dnsQueries│  │  CcChannel.connections        │
        │  (profilerClient,   │  │  (profilerClient,             │
        │   SPEC 018)         │  │   diff vs prev snapshot)      │
        └─────────────────────┘  └────────────────────────────────┘
                     │                    │
                     ▼                    ▼
        dnsResolve/dnsFail         TCP/UDP open/close events
        attribution FROM THE CORE   attribution from the core
        (processInfo) + cnameChain (CcConnection.packageName,
        + dnsServer/outbound(rc.10) chains §174, detours §178)

              ┌────────────────────────────────────────┐
              │ _globalRollingBuffer  (append-only)     │
              │  +  byDomain / byIp aggregates          │
              │     (computed on-demand)                │
              └────────────────────────────────────────┘
                     │
        ┌────────────┴───────────────────────────────────────────┐
        ▼                              ▼                         ▼
  Profiler tab              Debug API /profiler/live*    SSE /profiler/live/stream
  (TraceExplorer:           (start, stop, state,          (a live push for
   the stream/Aggregated +  live, unattributed)           external clients)
   the per-app filter)
```

> The per-app session layer was removed in **§288**: the `App` tab, the `Session` class and
> the routes `/profiler/{start,stop,active,sessions,session/<id>,stream}` are gone.
> Only the system-wide mode remains; one application's traffic is inspected through the
> per-app filter on the Profiler tab.

**The event sources (§180/§044 — with NO core-log parsing):**
- **The DNS stream (§180, the core's SPEC 018)** — `CcChannel.dnsQueries` (the `lxbox/cc/dns` channel, `subscribeDNSQueries`), with the attribution coming from the core.
- **The connections stream (§168)** — the CommandClient `connections` push (`CcChannel.connections` through the background `profilerClient`).
- The connection-issue classifier: `dnsTimeout` (the structural `q.failed` from the DNS stream) plus `tcpReset` (a heuristic).

**Global, system-wide recording (§048).** The **Profiler** tab (formerly Live) in Statistics is the only mode.

**Memory bounds:**
- `_globalRollingBuffer`: a retention window (§044, 10 minutes by default) plus a hard cap of 20000.

**UI plumbing (§160/§044):**
- `StatsScreen` has three tabs: Stats / Conns / **Profiler** (system-wide, formerly Live). The `App` tab was removed in §288.
- The `TraceExplorer` engine: a control row (pause · retention · grouping · the filter window).

**Coupling (important for extraction):**
- **`CcChannel` (the CommandClient) is the only source.** The profiler listens to `CcChannel.connections` plus `CcChannel.dnsQueries`.
- **The core's contract (SPEC 017/018).** The `chain()`, `detour()` and `DnsQuery.*` fields are native methods of the libbox AAR.

---

### 6.6. WARP / MASQUE (§025 · §130)

The Cloudflare WARP integration (`services/warp/`, the wizard `screens/warp_wizard_screen.dart`, storage in `settings_storage/warp.dart`):

- **WARP over WireGuard (§025).** `WarpClient` registers the device itself (a POST to Cloudflare); the private key never leaves the phone.
- **MASQUE (§130, the flagship of v2.9.0).** Separate cryptography (`masque_keys.dart` — ECDSA P-256, not the WireGuard keys).
- **The endpoint generator (§284/§305).** The **“Make experiment”** button in the wizard (`services/warp/scan/`).
- **The endpoint pool (§305, device-verified).** `assets/warp_endpoints.json` is grouped by transport:
  - `wireguard`: `v4_cidr` · `v6_cidr` · `ports` (2408/500/1701/4500 — the verified ones) · `ports_extra` · `zero_trust_cidr` (also in `masque`; last in the lists, never random)
  - `masque` (§420): общие `hosts_preset` + `recommended_host` (оба транспорта) · `reliable_ports` (пометка в списке Port; при h3 и Auto кубик берёт только их) · `hosts_v6` + `h3.hosts_v6` (только для списков) · `h3.hosts_extra` (h3-only) · `h2.v4_cidr` + `h2.exclude` · `h3.ports` / `h2.ports` · `sni_pool`. Старые плоские ключи (`v4_cidr`, `h3_v4_cidr`, `ports_h3/h2`) читаются как фолбэк.

  The physics of MASQUE (tested for real through a working tunnel): **h2** works on every port.

### 6. AppLog (per-source ring buffers, §043)

`AppLog` keeps in-memory ring buffers **per source** — `app=1000`, `core=500`.

```
HomeController/UI                    Sing-box (Go goroutines)
       │                                       │
       │ AppLog.I.info(...)                    │ writeDebugMessage(line)
       │   source: app                         │   ↓
       │                              [PlatformInterface override]
       │                              BoxService.writeDebugMessage:
       │                                ├─ strip ANSI escapes
       │                                ├─ skip TRACE/DEBUG (volume reduction)
       │                                └─ BgEventPipe.logLine  (:bg → pipe → :ui, §747)
       │                                       │
       │                              EventChannel "lxbox/coreLog"
       │                                       │
       │                              ClashLogPump.attach() listener
       │                                       │ parseLevel (regex \bWARN\b etc.)
       │                                       │ AppLog.I.log(level, msg, source: core)
       ▼                                       ▼
┌─────────────────────────────────────────────────────┐
│           AppLog (singleton)                          │
│                                                       │
│  Map<DebugSource, List<DebugEntry>> _entriesBySource  │
│   ├─ app:  [...] cap 300                              │
│   └─ core: [...] cap 500                              │
│                                                       │
│  log(level, msg, source) — O(1) amortized insert      │
│    + per-source trim                                  │
│  entries — an O(n×k) k-way merge on read (k=2)        │
│  entriesForSource(s) — O(1) direct lookup             │
│                                                       │
│  Persistent (warn/error only):                        │
│    app  → applog.txt                                  │
│    core → corelog.txt                                 │
└─────────────────────────────────────────────────────┘
       │                                       │
       │ /logs?source=...&level=...&q=...      │ DebugScreen
       │ /logs/app   /logs/core                │ (segmented "All/Core/App",
       │ /logs/clear?source=...                │  level filter chips,
       ▼                                       ▼ search field)
   Debug API                            Flutter UI
```

**Key design rules:**
- The core calls `BoxService.writeDebugMessage` from any thread; the line goes into the bounded log queue of `BgEventPipe` (only while Dart listens to `lxbox/coreLog`) and reaches the window as a frame of the event channel, in batches of up to 200 lines — see “Process boundary”.
- Forwarding is gated by the `Libbox.setup(SetupOptions{debug: ...})` flag (read from the `BootReceiver` prefs).

### 7. The detour dependency graph (§355)

```
activeConfigRaw (on change) ──► DependencyGraph.fromConfig (models/dependency_graph.dart)
                              the statics: node/dns --detour--> node|direction; the group membership
delayByDirection (measurements) ──┐
groups stream (the selection) ──┴─► HomeController._recomputeDependencyHealth()
                              computeSick: a dead node (every measurement is ERR) → a BFS upward
                              along the reverse edges (a selector's choice infects the direction;
                              a urltest is sick only when its whole membership is dead — §308
                              heals itself)
  ↓ (only when the result changes)
HomeState.sickRoots (a root → the affected DNS entries and nodes, with the via path)
  ├─ NodeRow: a ⚠ mark next to the root's name → tap → dependency_sheet
  └─ a DNS victim appears → lastError = DnsViaDeadNodeMsg (a banner; it clears once every
     DNS victim is gone)
```

No new network activity: only the events that already exist.
The health model and the non-goals are in [the §355 spec](spec/tasks/355-detour-dependency-health-warnings.md).

---

## Dart `BoxVpnClient` API surface

A thin client over three channels (`com.leadaxe.lxbox/methods` plus two EventChannels).

**Singleton + DI:**
- In production it is `BoxVpnClient.I` (or `BoxVpnClient()`, an alias of the singleton kept for backward compatibility).
- Tests — `BoxVpnClient.forTest(methods: mock, events: mock)`. `@visibleForTesting`.

**The method groups** (in the same order as the `_Methods` constants):

| Group | Methods | Notes |
|---|---|---|
| Config | `saveConfig` / `getConfig` | `getConfig` falls back to `'{}'` so the builder can parse without a null check |
| VPN lifecycle | `startVPN` / `stopVPN` / `reloadVPN` / `resetNetwork` / `getVpnStatus` / `getCoreVersion` / `quitApp` | — |
| Settings (the boot prefs and native toggles) | auto_start, keep_on_exit, core_logs_enabled, allow_bypass, auto_redirect | — |
| Per-app routing | `getInstalledApps` / `getAppIcon` / `getAppInfo` | Icons are lazy — `getInstalledApps` returns none |
| System helpers | `isIgnoringBatteryOptimizations` / `open*Settings` / `*NotificationPermission` / `*NearbyWifiPermission` | — |
| Quick Settings | `requestAddTile` | API 33+ |

**Status stream design:**

```dart
late final Stream<TunnelStatusEvent> onStatusChanged = _events
    .receiveBroadcastStream()
    .map(...)
    .asBroadcastStream();
```

`late final` matters: before v1.4.0 every getter created a new stream and the native `EventChannel` leaked sinks.

**Timeout policy:**

Every MethodChannel call is wrapped in a `.timeout()` with a per-method value.

| Category | Timeout | Why |
|---|---|---|
| status / settings | 3s | Lightweight read/write of preferences |
| config | 5s | File I/O |
| app metadata (per-package) | 5s | One PackageManager query |
| The installed-apps list | 15 s | `PackageManager.getInstalledApplications` is expensive |
| startVPN | 30s | System dialog timing + libbox setup |
| stopVPN | 10 s | It blocks until `setStatus(Stopped)` |
| reloadVPN / resetNetwork | 5-10s | Wait for `serviceReload` / `closeAll + DNS flush + dialer rebind` |
| requestAddTile | 10s | System dialog confirmation |

**On a timeout** it logs into `AppLog` and falls back to a safe default (for example `tunnel: disconnected`).

---

## Native Architecture (Kotlin)

### Class layout (§049 F1 split)

In the §049 audit we ported the pattern from the SagerNet reference (`bg/BoxService.kt`, commit 3b3883e, libbox 1.12).

```
┌─────────────────────────────────────────┐  ┌────────────────────────────────────┐
│ BoxApplication : Application            │  │ VpnPlugin : MethodCallHandler      │
│  • onCreate (registered in Manifest)    │  │  • setMethodCallHandler            │
│  • §334 CrashRecovery ← STRICTLY BEFORE setup │ • its own statusSink (status_events) │
│    one event, two subscribers: the cleanup here, │ • coreLog + 10 × lxbox/cc/*: frames │
│    the §316 banner in Dart, from the archive │    of the :bg event channel (§747)  │
│  • ensureLibbox(): Libbox.setup, lazy   │  │ • registers AutomationBridge       │
│    and only in :bg (§747)               │  │ • getVpnStatus asks :bg for the    │
│  • Singleton WifiNetworkObserver (:ui)  │  │   tunnel snapshot (§747)           │
│  • Singleton WifiStateCache (§569)      │  │ • forwards service-side handlers   │
│  • §747 onCreate runs one side only     │  │   to BgMethods through BgClient    │
└─────────────────────────────────────────┘  └────────────────────────────────────┘
                                                           │ start/stop intent
                                                           ▼
┌─────────────────────────────────────────────────────────────────────────────────┐
│ BoxVpnService : VpnService, PlatformInterfaceWrapper                            │
│  • Android lifecycle (onCreate/onStartCommand/onRevoke/onDestroy)               │
│  • PlatformInterface impl: defaultNetwork / processInfo / readWIFIState         │
│  • openTun()  ← libbox calls back through PlatformInterface                     │
│  • field: private val service = BoxService(this, this)  ← THIS line is the F1   │
│  • forwards lifecycle: onStartCommand → service.startSingbox(intent), etc.      │
└─────────────────────────────────────────────────────────────────────────────────┘
                                          │ owns
                                          ▼
┌─────────────────────────────────────────────────────────────────────────────────┐
│ BoxService : CommandServerHandler   (plain class, NOT a Service)                │
│  • libbox state: AtomicReference<ParcelFileDescriptor> fileDescriptor           │
│                  AtomicReference<CommandServer>          commandServer          │
│  • serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)              │
│  • startSingbox(intent) / doStop() / serviceReload() / receiver{stop,reload,..} │
│  • CommandServer(this, platformInterface)  ← 2 different Java instances:        │
│       CSH=BoxService  PI=BoxVpnService  (mirrors reference; reduces refnum-42   │
│       JNI race surface compared with prior `CommandServer(this, this)`)         │
│  • status broadcasts via BROADCAST_STATUS → VpnPlugin.statusReceiver → sink     │
└─────────────────────────────────────────────────────────────────────────────────┘
```

**Why the split:** before §049 `BoxVpnService` implemented both `PlatformInterface` and `CommandServerHandler`.

### Process boundary: VPN service side vs UI side

**The app runs as two named processes** (§747): `:ui` — the window (`MainActivity`, the Flutter
engine, `VpnPlugin`), and `:bg` — everything of the service side (`BoxVpnService` with the core,
both core clients, the probe, the tile, auto-start, the watchdog, the receivers, AppFunctions,
the native Taildrop and automation windows, `BgControlProvider`). Every manifest component
carries `android:process` explicitly (an `activity-alias` has no such attribute and lives in the
process of its target); library components are redeclared in the app manifest with
`tools:node="merge"`. There is no unnamed default process: a component without
`android:process` fails the Android build (a check of the merged manifest in
`app/android/app/build.gradle.kts`), and `BoxApplication` started in an unnamed process runs the
steps of neither side and logs an error.

Why two: a loaded library cannot be unloaded from a live process, only the end of the process
returns its memory. With the VPN on and the window closed only `:bg` lives; with the VPN off and
the window closed nothing does.

**The core (`libbox.so`) is loaded in `:bg` only.** The window never loads it: it has no core
client, no probe, no `Libbox.*` call. Everything the screen shows comes from `:bg` as ready data
over the event channel, and every call that touches the core is forwarded to `:bg`.

| Side | Process | Classes |
|---|---|---|
| **Service** | `:bg` | `BoxVpnService`, `BoxService`, `PlatformInterfaceWrapper`, `DefaultNetworkMonitor`, `ServiceNotification`, `BootReceiver`, `VpnWatchdog`, `LxBoxTileService`, `QuickShortcuts`, `LxBoxIntentReceiver`, `automation/` (receivers and edit activities), `appfunctions/`, `Taildrop*` (the inbox, notifications, `TaildropShareActivity`, `TaildropClipActivity`), `ConfigManager`, `NativeCache`, `AutomationCache`, `L10n`, `PProfClient`, `ProbeSession` |
| **Service** — the core clients | `:bg` | `ServiceCommandClient` (holder `CoreSession`), `BoxCommandClient` (holder `ScreenCoreSession`), `CommandClientShared.kt`, `StreamSinks` |
| **Service** — the seam | `:bg` | `BgControlProvider`, `BgMethods`, `BgCcMethods`, `BgEventPipe`, `UiPresence`, `UiHold`, `BgLifecycle`, `AutomationRelay` |
| **UI** | `:ui` | `MainActivity`, `VpnPlugin`, `UiLaunchRequests`, `AutomationBridge`, the Sora editor (`editor/`), `WifiNetworkObserver` / `WifiHistoryBridge`, `LanTransferSender` |
| **UI** — the seam | `:ui` | `BgClient` (calls and the reader of the event channel), `UiKeepAliveService` (the target of the `UiHold` binding) |
| **Both** | | `BoxApplication` (steps split by `ProcessRole`), `ProcessRole`, `TunnelState` (the owner in `:bg`, a copy in `:ui`), `BgCodec` / `EventFrames`, `BgEvents`, `ConfigFile`, `PathMtuProbe` (the channel in `:ui`, the probe in `:bg`), `WifiInfoReader` / `WifiStateCache` |

**`BoxApplication` by process.** `onCreate` runs in every process, so each step runs on its own
side only (`ProcessRole.role`): in `:bg` — `QuickShortcuts.refresh`, `Taildrop.sweepInboxesAsync`,
`TaildropClip.syncOnProcessStart`, `BgLifecycle.install`; in `:ui` — `WifiNetworkObserver` and
one early call that starts `:bg` ahead of the engine. `Libbox.setup` is
`BoxApplication.ensureLibbox()`, `:bg` only (it throws in `:ui`) and **lazy** — called by
`BoxService` before the command server starts and by the handlers that need the core without a
tunnel (the probe, `formatConfig`, `checkConfig`, `pprofProfile`, the first `getCoreVersion` of
an installed build — the version string is then cached in `lxbox_native_cache`). A `:bg` process
raised for a setting, the tile or a receiver does not load the core. One exception: a non-empty
crash file at `:bg` start loads the core at once, so that `Libbox.setup` archives the report for
the Dart banner and `CrashRecovery` cleans the caches. The core's `tempPath` is its own
directory `cacheDir/core-tmp`: that cleanup runs under a live window and must not touch the
temporary files of Flutter and the plugins or `bg-xfer`.

#### `:ui` → `:bg`: a call with a reply

One mechanism — `ContentResolver.call()` on `BgControlProvider` (not exported); it starts `:bg`
when the process is not there. The method name is the `MethodChannel` method name; the
arguments and the result are `MethodChannel` values encoded by `StandardMessageCodec`
(`BgCodec`), so the types of the Dart contract survive the boundary with no hand-written
serialization. A refusal the Dart side saw as a `PlatformException` travels as
`BgError(code, message)`. The handler bodies live in `BgMethods` (settings, tunnel state,
commands, Taildrop, openconnect, Path MTU) and `BgCcMethods` (everything that goes to the core:
the `cc*` calls of the screen client, the probe, `formatConfig`, `checkConfig`,
`getCoreVersion`); `VpnPlugin` forwards by name (`BgClient.forward`), and the names and reply
shapes of the Dart contract are unchanged. **No handler that runs in `:ui` touches the core.**

Two kinds of call, both sent from one ordered lane of `BgClient` (never from the main thread),
which keeps the order of the Dart calls (`setHasTun` → `startVPN`, `saveConfig` → `reloadVPN`):

- **fast** — synchronous, the reply comes back in the same call; in `:bg` it runs on a Binder
  pool thread. Settings, commands to the service, subscriptions, start/stop of streams, pause
  and resume (`ccPauseClients`, `ccResumeClients`, `ccSetStatusFast`).
- **long** — `invokeAsync`: the call only starts the method on a thread of `:bg` and returns at
  once; the reply arrives as a `!reply` frame of the event channel. `stopVPN`, every blocking
  gRPC to the core (`ccUrlTestOutbound`, `ccGetGroups`, …), the probe, `checkConfig`,
  `pprofProfile`, Taildrop, openconnect, Path MTU. A hundred parallel measurements occupy
  neither the lane nor the Binder pool (15 threads). With no event channel the caller falls
  back to a synchronous call on a thread of its own.

**Large data does not go through Binder** (the limit is about 1 MB): arguments and synchronous
replies above 256 KB travel as a file in `cacheDir/bg-xfer` (a config sent for a check; the
sender deletes the file when the call is over, and files older than ten minutes are swept at
process start), replies
of long calls travel through the pipe and have no such limit. The saved config is written and
read by `:ui` itself as a file (`ConfigFile`, atomic: a temporary file plus rename); after a
write it calls `configSaved` and `:bg` drops the cache of `ConfigManager`.

**`:bg` is the single owner of the three `SharedPreferences` files** (`boxvpn_boot`,
`lxbox_native_cache`, `lxbox_automation`); the window reads and writes settings by calls only.
`MainActivity` (quick actions from the tile and shortcuts, the consent flow) asks `:bg` the same
way: `getHasTun`, `tunnelSnapshot`, `startVpnService`, `stopVpnNative`, `l10nString`,
`clearStaleNotification`, `retryShortcutRelabel`.

#### `:bg` → `:ui`: the event channel

One pipe carries everything the window receives besides call replies: the core log, the streams
of the core clients (status, outbounds, groups, connections, DNS queries, Tailscale, Tailscale
ping, the connection test, the Taildrop inbox, openconnect), the replies of long calls and the
automation commands. On engine attach `VpnPlugin` creates the pipe, keeps the read end and
hands the write end to `:bg` together with a Binder token (`uiAttached`): `:bg` links to the
token's death (`UiPresence`) and so learns about a killed `:ui` without polling.

- **A frame** is a stream name and a payload (`EventFrames`). The name of a Dart stream is the
  name of its `EventChannel`. Its payload is the ready success envelope of that channel, built
  in `:bg` (`BgCodec.encodeEventEnvelope`): the window passes the bytes to the engine as they are
  (`BinaryMessenger.send`) — a snapshot of the groups of a thousand nodes is encoded once and
  never decoded in the window. Service frames (`!reply`, `!automation`) are decoded by the
  window.
- **Sinks in `:bg`.** The core clients write into `StreamSinks` fields exactly as they wrote into
  Flutter `EventSink`s; the sink is `BgEventPipe.Sink`. A field is non-null only while Dart
  listens: `onListen` / `onCancel` of every `EventChannel` reach `:bg` as `streamListen` /
  `streamCancel`, so the gate “nobody listens — do not build” of the emitters is unchanged and
  the core does not send streams nobody reads. `BoxService.writeDebugMessage` checks
  `BgEventPipe.logActive` first.
- **One writer thread, four queues** (`PipeQueues`): replies and automation commands are never
  dropped; snapshots are coalesced per stream — the last one wins; event streams (DNS queries,
  connection-test steps) and the log are bounded, the extra is dropped; log lines go in batches
  of up to 200. Values are encoded by the writer thread right before the write, so a superseded
  snapshot is never encoded and neither a core thread nor the main thread of `:bg` waits. A
  window frozen in the background does not read: the writer blocks on `write`, snapshots replace
  each other, the queues stay bounded — `:bg` neither hangs nor grows.
- **The reader** (`BgClient`) reads the next frame only after the previous one is delivered on
  the main thread. When the pipe ends (`:bg` is gone) the pending long calls fail.
- **Automation and the native Stop**: `AutomationRelay` in `:bg` sends an `!automation` frame;
  `VpnPlugin` passes it to `AutomationBridge` (the Dart `MethodChannel`). With no window the
  command is skipped with a log line, as before.

**`BROADCAST_STATUS` stays a broadcast** and carries the whole tunnel snapshot: `status`,
`revoked`, `startedElapsedMs`, `sessionAllowBypass`, plus an order mark (`epoch` — the start of
the owner process, `seq` — the write number in it). `TunnelState` in `:bg` is the single owner
(§742); `:ui` keeps a copy written only by the status receiver and by the snapshot request
(`tunnelSnapshot`, on engine attach and on every `getVpnStatus` — the broadcast is not sticky).
The copy takes a snapshot only when its mark is newer (`TunnelState.acceptMirror`). The
`revoked` mark (§276, “taken by another VPN”) is also kept in `lxbox_native_cache`, so a new
`:bg` process still reports it until the next tunnel start. A changed
`epoch` means `:bg` was restarted: `VpnPlugin` opens the event channel again and repeats its
subscriptions. Nothing in the window depends on the copy except the reply of `getVpnStatus`
when the call fails.

**Still Intents/broadcasts, unchanged:** the commands inside `:bg` (`ACTION_STOP`,
`ACTION_FORCE_STOP`, `ACTION_RELOAD`, `ACTION_RESET_NETWORK`, `ACTION_CLEAR_DNS_CACHE`,
`ACTION_RECONNECT`, `ACTION_UPDATE_NOTIFICATION`, `ACTION_CLEAR_STALE_NOTIFICATION`), the
notification `PendingIntent`s, the `VpnWatchdog` alarm, the outgoing automation broadcasts.

#### Two core clients, two holders (§745) — both in `:bg`

| | Service client | Screen client |
|---|---|---|
| Class | `ServiceCommandClient` | `BoxCommandClient` |
| Holder | `CoreSession` (`client`, `isUp`) | `ScreenCoreSession` (`client`, `ensure()`, `closeForCoreStop()`, `closeOffThread()`) |
| Created | by `BoxService`, after `startCommandServer()` and `Started` | by `ensure()` when the tunnel is `Started` **and** the window is attached (`UiPresence`) |
| Does | the openconnect status subscription, the “Sign-in required” notification, the SSO listener and the challenge answers; the notification node label on a start without the window; Taildrop sending and saving | the status stream, the screen and profiler clients, ping, Tailscale status and ping, the Taildrop inbox stream, the connection test, every unary `cc*` call |
| Callers | `BoxService`, `Taildrop*`, `BgMethods` | `BgCcMethods` |

`ScreenCoreSession.ensure()` is called by `BoxService` after `Started`, by `UiPresence` when the
window attaches, and by every `cc*` handler that starts or reads something (handlers that only
stop, pause or cancel take the existing client). Without a window there is no screen client: the
status stream does not tick on a start from the tile, on auto-start or from AppFunctions, and
when the window detaches or dies the client is closed. **Closing order inside the process**
(`BoxService.closeCommandServerAtomic`): the screen client is closed synchronously and no new one
may be created until the next tunnel start (`closeForCoreStop` — the status can still be
`Started` there) → the service client → the command server. No client reconnects to a closing
server. The `lxbox-cc` lane (`CommandLane`) is one for both clients.

**The probe without a tunnel** (`ProbeSession`) runs in `:bg` next to the service, so its gate is
in-process again (`CoreSession.isUp || TunnelState.status != Stopped`), and `BoxService` stops it
before starting its own command server.

**Assistant (§750).** The AppFunctions run in `:bg` (`LxBoxAppFunctionService`); while a function
executes it holds the process (`BgLifecycle.hold` — the system's binding to the functions
service is not visible to `BgLifecycle`). The native operations (`AssistantCore`) talk to the
core through the service client and never need Flutter. The same operations for the Debug API
of the window are the `assistant*` methods of the plugin channel, forwarded to `BgMethods` as
long calls; the `index` argument (a summary Dart builds per request) is not stored or logged,
and above 256 KB it travels as a file like any other argument.

**A call from `:bg` into Dart with a reply** (`UiCalls`) — the reverse direction, used by the
assistant gateway (`getApiHelp` / `callApi` → `AssistantBridge` → Dart `assistantCall`, where
`assistant_gateway.dart` checks the allowlist and the `appfunctions_allow_changes` var). The
request goes to the window as a `!call` frame `{id, method, args}`; the window acknowledges it
at once (`uiCallAck`), runs `invokeMethod` on the plugin channel and returns the outcome by the
id (`uiCallReply`). The acknowledgement tells “no window, or a window frozen by the system”
(nobody reads the pipe) from “Dart takes long”: the first is waited for 2 s, the second for the
call's own limit. For the duration of the call the window process is held (`UiHold`) even with
the tunnel stopped. When there is no bridge — the window is closed, has not attached, or did
not acknowledge — the behavior promised by §750 is unchanged: one `startActivity(MainActivity)`,
up to 10 s of waiting, then the “Open L×Box…” notification and `app_not_open`. The window runs
only the methods of a fixed list (`assistantCall`).

#### Ending a process that is not needed

- **`:ui`**: when the window is destroyed with `isFinishing` (the task was swiped away, Back
  finished it, a quick action closed it), the process ends itself after the engine is detached
  and after the tail of the `BgClient` lane (`MainActivity.onDestroy`). Going to the background
  (Home) and a recreation by the system leave the process alone.
- **`:bg`**: after an event that removes a reason to live (the service is destroyed, the window
  is closed, a native window is destroyed, a call without a window has finished) `BgLifecycle`
  schedules a check and, if `bgMayExit` holds, flushes the settings files and ends the process.
  Reasons to live: the tunnel is not `Stopped` or the service instance exists; a start command
  was just sent and the service is not created yet (the mark is cleared when the service is
  created or the tunnel reaches `Stopped`; a 20 s timer covers a start that never arrives); the window process is attached; an open
  native window of `:bg`; a bound tile; a call in progress; a Taildrop transfer or inbox sweep;
  “VPN desired” with a stopped tunnel (the watchdog is about to restart it); a running probe.
  The tile, auto-start, the watchdog alarm, automation commands and the window's calls start a
  new `:bg` when needed.
- **A minimized window stays alive while the tunnel is up** (`UiHold`). In one process the
  VPN foreground service kept Dart alive too; as a separate process `:ui` would be frozen by
  the system a couple of minutes after Home, and with it the Dart timers (subscription and
  rule-set updates) and the automation commands and events. So while the tunnel is not
  `Stopped` **and** the window is attached (`uiHoldWanted`), `:bg` is bound to
  `UiKeepAliveService` — an empty, non-exported service of `:ui`: a process bound by the
  process of a foreground service gets its importance and is neither cached nor frozen. The
  binding carries no calls and no data. It is recomputed on every tunnel status change and when
  the window attaches, detaches or dies. It never starts or resurrects `:ui`: it is made only
  with an attached window and removed inside the `uiDetached` call, before the window ends its
  process; `onServiceDisconnected` / `onBindingDied` drop it at once. With the tunnel stopped
  there is no binding, so everything below applies unchanged — and a minimized window may then
  be frozen like any background app (an automation command that needs Dart runs when the
  window wakes up or the tunnel starts; `AutomationRelay` logs that).
- **`:bg` under an open window drops the core.** An attached window is a reason to live but
  not a reason to keep `libbox.so` loaded. When the tunnel is stopped and the core is loaded,
  `:bg` ends the same way (`bgMayRecycle`: every condition of `bgMayExit` except the window
  itself, plus the core unused for `CORE_IDLE_MS` = 30 s by the probe or a config check), and
  the window brings up a new, light `:bg` at once: the end of the event channel makes
  `VpnPlugin.attachToBg` run again — `uiAttached`, a new pipe, the stream subscriptions Dart
  holds, the notification labels (everything `:bg` keeps in memory from the window). Dart sees
  neither events nor errors; the copy of `TunnelState` stays `Stopped`. The new process loads
  the core lazily, on the first need.
- **The exit boundary** (`BgLifecycle.enter` / `dying`). The decision to end and the entry of a
  window call are serialized by one lock: either the call entered first and cancelled the exit,
  or the decision is made and the call is not executed at all — the provider answers
  `BG_EXITING` and `BgClient` repeats the call until it lands in the new process (up to ten
  times, about 3 s). There are no half-executed calls and no error reaches Dart. A start sent
  right after a stop therefore either cancels the exit (the status is no longer `Stopped`, or a
  start is on its way) or is repeated into the new process; a start that comes as an Intent
  (the tile, a receiver) makes the system start the process. `:bg` does not end while replies
  of long calls are still unwritten in the event channel.
- **A dead process.** The window's provider connection is *unstable*
  (`acquireUnstableContentProviderClient`; with a stable one the system kills the client of a
  dead provider). A call sent to a process that is already gone gets a `DeadObjectException`
  and is repeated too. The same exception means a process that crashed in the middle of the
  call, and the two cannot be told apart, so a repeat may execute a method twice: harmless for
  settings, commands guarded by the tunnel status and reads; the methods whose double
  execution the user would see (`taildropSave`, `taildropSendUris`, `ccTaildropSendBytes`) are
  not repeated after it and fail instead.
- **Attaching again.** The end of the event channel, or a newer start mark of `:bg` in a
  snapshot, makes `VpnPlugin` attach again. If the process changes while an attach is running,
  the attach is repeated when it finishes; if `:bg` does not answer, it is retried with a
  growing pause (six times). A late broadcast with an older start mark is ignored.
- **`quitApp`**: the window first asks `:bg` to drop “VPN desired” and the watchdog alarm
  (`quitPrepare`) and closes its activities only after that is confirmed — otherwise the
  watchdog would raise the VPN again; then `:bg` stops the tunnel, stops accepting calls and
  ends, and `:ui` ends without making further calls (a late one would start a new `:bg`). Settings read once per process (`core_logs_enabled`,
  `memory_limit`) therefore apply from the next tunnel start.

**A stop never takes down a later start** (`StartLedger`). The system numbers a start command
(`startId`) when it is *requested* and delivers it later; `stopSelf()` without an id brings the
service down together with a start that is requested but not delivered yet — and with a
foreground start it kills the process (`ForegroundServiceDidNotStartInTimeException`). So the
service stops itself only with an id, `stopSelf(ledger.stopToken())` — the last *delivered*
start, which also covers the starts it received but did not execute (they came during a stop).
The system ignores such a stop when a newer start is requested; that start then runs on the
same instance. In `doStop` and `stopAndAlert` the stop is issued **before** `Stopped` is
announced (the announcement wakes `stopAwait` and the window, which may send a start at once).
A force-stop announces `Stopped` before it finishes closing the core, by design: its
background teardown stops the service only if no newer start has begun (`ledger.owns`), and a
new start waits for that teardown (bounded) before it creates its own command server. An
`onDestroy` of an instance that is no longer `BoxVpnService.live` does not touch the shared
tunnel state.

**A start on its way.** Between `startForegroundService` and `onStartCommand` the tunnel is still
`Stopped` and nothing receives `ACTION_STOP`. A Stop that arrives there marks the start as
cancelled (`BoxVpnService` companion): `onStartCommand` still calls `startForeground` (the
promise to the system) and then stops itself without raising the tunnel. Every
`startForegroundService` is answered by `startForeground`, including the stale-notification
bounce that reaches a service already running.

**Rules for new code (normative):**
1. The core is loaded in `:bg` only. Window-side files do not import `io.nekohasekai.libbox`,
   do not call `Libbox.*` or `ensureLibbox()`.
2. The service side does not reference `VpnPlugin` or `AutomationBridge`; it reaches the window
   through the event channel (`StreamSinks` for data streams, `AutomationRelay` for commands).
3. The UI side does not reference service-side objects (`CoreSession`, `ScreenCoreSession`,
   `BoxCommandClient`, `StreamSinks`, `ProbeSession`, `BootReceiver`, `NativeCache`,
   `AutomationCache`, `Taildrop*`, `ConfigManager`, `BoxService`, `BgMethods`, `L10n`, the
   non-constant members of `BoxVpnService`): in `:ui` they would be an empty copy. It reaches
   the service with `BgClient`, never from the main thread; a handler that can block is
   forwarded as a long call.
4. New data the screen needs from the core is a stream in `StreamSinks` (a snapshot or an event
   stream) or a `BgCcMethods` call — not a static field and not a new broadcast.
5. Prefs go through the file's single access point (`BootReceiver.prefs()`, `NativeCache`,
   `AutomationCache`), and only in `:bg`.
6. A new `BoxApplication.onCreate` step goes into the function of its side.
7. A new manifest component carries `android:process`; a plugin that brings its own component is
   redeclared in the app manifest with `tools:node="merge"`.
8. No secrets in broadcasts or logs: openconnect form values travel only as call arguments.

**The rules are enforced** by `app/tool/arch/boundary_check.dart` (the `checks` CI job, §742):
no `VpnPlugin` references outside `VpnPlugin.kt`/`MainActivity.kt`, `EventSink` types only in the
allowed files, `getSharedPreferences(` only in the three access points; since §747 the UI files
touch no service-side object (`kt-ui-service-side`) and nothing of the core (`kt-ui-no-core`),
`AutomationBridge` is named only by itself and `VpnPlugin.kt`, and every component of the source
manifest carries `:ui` or `:bg` (`manifest-process`). The merged manifest is checked by the
Android build. The same checker guards the Dart layer direction and freezes the list of UI files
that call the bridge directly. An exception is added in the checker itself, with a reason.

**Known limits.** If `:bg` is killed while the tunnel is up, the long calls it had accepted
fail at once and the window re-attaches to a new `:bg` (which reports `Stopped`); Dart learns
the new status from the next `getVpnStatus` (it asks on resume) — no status event is sent for a
tunnel that died with its process. The counters of `taildropServiceStats` (Debug API) live in
the memory of `:bg` and start from zero in a new process.

### Structured Concurrency

```
BoxService (per instance, recreated with every new BoxVpnService)
  └─ serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
       ├─ resetScope() in startSingbox (cancel is terminal)
       ├─ All coroutines tied to service lifecycle
       ├─ DefaultNetworkMonitor receives serviceScope
       │    └─ checkUpdate() uses scope.launch — dies with service
       └─ doStop() calls serviceScope.cancel() as safety net
```

**`AtomicReference` for fileDescriptor and commandServer** (§049 F2/F3): `getAndSet(null)?.close()` guarantees a single close.

**Force-stop has two delivery channels** (§663): while the stop receiver is registered, `BoxVpnService.forceStop` sends the `ACTION_FORCE_STOP` broadcast; once it is gone (`doStop` unregisters it before the core teardown, as do `onRevoke`/`exit`), it calls `startService(ACTION_FORCE_STOP)`, and `onStartCommand` routes it to `doForceStop()` ahead of the foreground notification and the `status != Stopped` guard. Without the second channel a teardown stuck in Go left the service in `Stopping` for good.

**Stop steps are traced and capped** (§668): `doStop` and `doForceStop` run each teardown step (`closeFileDescriptor`, `DefaultNetworkMonitor.stop`, `closeCommandServerAtomic`) through `StopTrace.step` — the call runs on its own daemon thread and the coroutine waits with `withTimeoutOrNull`, because `withTimeout` around a blocking JNI call caps nothing. Ceilings: 3 / 3 / 20 s for `doStop` (the last one at least 15 s, §287), 2 s each for `doForceStop`. Begin/done marks and a context snapshot (WG endpoint count, time since the last pause/wake/resetNetwork/reload, Doze) go to logcat and to the app log over the core-log channel; a step past 5 s logs `stuck at <step>` at WARN, takes `PProfClient.goroutineDump()` once and writes `filesDir/stop_stuck_goroutines.txt`, which the support pack carries as `stop_stuck_goroutines`. The file starts with `[stop] dump written <date with zone> app=… build=… core=…`: it is a single file that survives app updates, so the line tells an old hang from a new one. `doStop` runs on `forceStopScope`; after the steps it sets `Stopped` + `stopSelf()` only if the instance is not destroyed and still `Stopping`. An abandoned Go call keeps its thread and may still hold core locks or ports, the same risk as force-stop.

### Channel Contract

The three Flutter–Android channels below are registered in `VpnPlugin.kt` (the `lxbox/cc/*`
EventChannels too); `lxbox/coreLog` and `lxbox/cc/*` are fed from `:bg` through the event
channel (§747, the sinks are in `StreamSinks.kt`), the `status_events` sink is in `VpnPlugin` itself. The Dart names are in
`vpn/platform_channels.dart`:

| Channel | Type | Direction |
|---|---|---|
| `com.leadaxe.lxbox/methods` | MethodChannel | Bidirectional (Dart → Native; Dart ← Native for `wifi_history`) |
| `com.leadaxe.lxbox/status_events` | EventChannel | Native → Dart (TunnelStatus broadcasts) |
| `lxbox/coreLog` | EventChannel | Native → Dart (sing-box log lines) |

**The MethodChannel methods** (the groups follow the `_Methods` constants in `box_vpn_client.dart`):

| Group | Method | Input | Output |
|---|---|---|---|
| **Config** | saveConfig | `config: String` | bool |
| | getConfig | — | String |
| **VPN lifecycle** | startVPN | — | bool (may trigger system VpnService dialog) |
| | stopVPN | — | bool — it **blocks** natively until `setStatus(Stopped)` so the caller can proceed safely |
| | reloadVPN | — | bool — `box.serviceReload()` with no status flap |
| | resetNetwork | — | bool — light recovery: `closeAllConnections + DNS flush + dialer rebind`. Tunnel must be up. |
| | getVpnStatus | — | "Started" \| "Starting" \| "Stopped" \| "Stopping" \| "Unknown" |
| | getCoreVersion | — | String — sing-box version + tags |
| | quitApp | — | bool (it returns immediately and the process dies in about 250 ms) — `finishAffinity` plus `Process.killProcess` |
| **Settings (boot prefs / native toggles)** | getAutoStart / setAutoStart | bool | bool — auto-start VPN on boot (`BootReceiver`) |
| | getKeepOnExit / setKeepOnExit | bool | bool — keep the VPN running when the Flutter process is killed |
| | getCoreLogsEnabled / setCoreLogsEnabled | bool | bool — §043 forwards the sing-box logs into Dart's `AppLog`; it needs a restart |
| | getAllowBypass / setAllowBypass | bool | bool — §049 F15 `VpnService.Builder.allowBypass()`; applied on the next start |
| | getBackgroundMode / setBackgroundMode | "never" \| "lazy" \| "always" | bool — §052 foreground-service tunnel sleep mode |
| **Notifications** | setNotificationTitle | `title: String` | bool — a custom foreground notification title |
| | setNotificationText | `text: String` | bool — §123 a custom foreground notification text |
| **Per-app routing helpers** | getInstalledApps | — | A List<Map> (`package` / `appName` / `isSystemApp`) — icons excluded |
| | getAppIcon | `packageName: String` | String (base64 PNG) |
| | getAppInfo | `packageName: String` | A Map (name plus isSystem, **no icon** — §109) \| `{notFound: true}` |
| **System helpers** | isIgnoringBatteryOptimizations | — | bool |
| | openBatteryOptimizationSettings | — | bool — the primary `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` prompt, with a fallback |
| | openAppDetailsSettings | — | bool |
| | openAppSettings | — | bool — the App Permissions screen (a three-level OEM fallback) |
| | areNotificationsEnabled | — | bool |
| | openNotificationSettings | — | bool |
| | checkNotificationPermission | — | bool — `POST_NOTIFICATIONS` on API 33+, true before that |
| | requestNotificationPermission | — | null — asynchronous; the UI must re-check through `checkNotificationPermission` |
| | checkNearbyWifiPermission | — | bool — `NEARBY_WIFI_DEVICES` on API 33+, true before that |
| | requestNearbyWifiPermission | — | null — async; re-check |
| | showToast | `msg: String, duration: "short"\|"long"` | bool |
| **Quick Settings tile** | requestAddTile | — | bool — `StatusBarManager.requestAddTileService` (API 33+) |
| **Diagnostics** | getApplicationExitInfo | — | List<Map> (API 30+) |
| | getLogcatTail | `count?, level?` | String |

**EventChannel `status_events`** — `TunnelStatusEvent`:
```json
{ "status": "Started" | "Starting" | "Stopped" | "Stopping", "error": "..." }
```

**The `coreLog` EventChannel** carries the sing-box log lines, one line per event. The filter skips TRACE and DEBUG.

---

### Native code editor (sora-editor, §624)

Every JSON field of the app (`LxCodeEditor`, `LxTextCodeField`, `LxJsonView` in
[`lx_code_editor.dart`](../app/lib/widgets/lx_code_editor.dart)) is a native
`io.github.rosemoe.sora.widget.CodeEditor` (sora-editor 0.23.6, LGPL-2.1, Maven
Central) shown through a platform view in **hybrid composition**
(`initExpensiveAndroidView`; without it the keyboard does not work in the view).
It replaced `re_editor`, which gave the IME only the cursor line: custom
keyboards' arrows closed the keyboard, the keyboard's Copy took one line, the
cursor line stayed under the keyboard. The native view has a full
`InputConnection` like `EditText` and still lays out only the visible lines
(§333: configs of hundreds of KB).

| Side | What |
|---|---|
| Kotlin | [`SoraEditorPlatformView.kt`](../app/android/app/src/main/kotlin/com/leadaxe/lxbox/editor/SoraEditorPlatformView.kt): view type `lxbox/sora_editor`, a `MethodChannel` per view `com.leadaxe.lxbox/sora_editor_<id>` |
| Assets | `app/android/app/src/main/assets/sora/`: TextMate grammars JSON, INI (VS Code, MIT) and URI (own), token themes `lx-light/lx-dark.json`; TextMate registries are process singletons |
| Selection menu | sora's own panel `EditorTextActionWindow` (icons, not the system `ActionMode`), replaced by `LxTextActionWindow`: adds Delete before Cut, which erases the selection without the clipboard; the edit goes to undo |
| R8 | [`proguard-sora.pro`](../app/android/app/proguard-sora.pro): keep for jcodings/joni/tm4e/sora — the TextMate engine loads classes by name |
| Not Android | `flutter test` and desktop draw a `TextField` stub with the same layout (gate `Platform.isAndroid`, not `defaultTargetPlatform`) |

Channel: Dart → native `setText`, `getText`, `setReadOnly`, `setDark` (+ the
`ColorScheme` colors), `setLanguage`, `search*`, `undo` / `redo`,
`goToLine` {line}, `setLineNumbers` {enabled}, `setFontSize` {fontSize};
native → Dart `changed` {text?, lines, rowHeight, textOffsetX}, `cursor` {y,
rowHeight, focused}, `searchResult`, `undoState` {canUndo, canRedo} (only
when it changes), `disposed`. Creation params also carry `wordWrap`, `language`,
`locale` (the app language — the native selection menu takes its strings from
the view context), `autofocus`, `stickyHeaders`. sora-editor draws sticky
headers only without line wrapping, so the fields that have them (Config, the
node JSON, a JSON subscription Source) do not wrap.

The text's source of truth is the Dart `TextEditingController`: a recreated view
(leaving a tab, theme change) gets the current text in the creation params. Text
over 256 KB reaches Dart 300 ms after the last edit; the delayed text is flushed
on focus loss, on `getText` and in the native `dispose` (before the channel is
removed — the channel holder outlives the `State` for that final `changed`). The
Config screen calls `LxCodeEditorState.flush()` before Save / Copy / Share.

Layout: the field color, text, line numbers, selection and caret come from the
app `ColorScheme` (the background — the nearest `Material` surface, so the field
blends with a screen, a sheet or a dialog); the token colors — from the themes.
The highlight language is picked by the screen through `detectCodeLanguage`
(JSON / INI / URI / none). A field that fits its text gives vertical swipes to
the page; otherwise the editor takes them. The caret line is kept above the
keyboard: the native side reports `cursor`, Dart calls `showOnScreen`.

### Permissions (Manifest + runtime)

**Manifest declarations** ([AndroidManifest.xml](../app/android/app/src/main/AndroidManifest.xml)):

| Permission | Why | Granted at runtime? |
|---|---|---|
| `INTERNET` | sing-box egress | install-time |
| `FOREGROUND_SERVICE` + `FOREGROUND_SERVICE_SYSTEM_EXEMPTED` | The VPN service is a visible foreground service | no |
| `RECEIVE_BOOT_COMPLETED` | auto-start on boot | install-time |
| `POST_NOTIFICATIONS` | foreground service notification (API 33+) | runtime, default off |
| `QUERY_ALL_PACKAGES` | per-app split-tunneling list, app-picker | install-time |
| `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` | one-tap battery whitelist prompt (API 23+) | install-time + system one-tap dialog |
| `ACCESS_WIFI_STATE` | sing-box wifi rules / WifiInfo helpers | install-time |
| `ACCESS_COARSE_LOCATION` / `ACCESS_FINE_LOCATION` | A pre-API-29 fallback for the WifiInfo SSID | at runtime, off by default |
| `ACCESS_BACKGROUND_LOCATION` | Required on API 29+ for `WifiManager.connectionInfo` from the background | through Settings |
| `NEARBY_WIFI_DEVICES` (`neverForLocation`) | Required on API 33+ for a real SSID/BSSID; without it the SSID reads as unknown | at runtime |

**The `neverForLocation` flag** on `NEARBY_WIFI_DEVICES` declares to Google Play that the permission is not used to derive a location.

**Permission gating in `BoxService.startSingbox`** ([BoxService.kt](../app/android/app/src/main/kotlin/com/leadaxe/lxbox/vpn/BoxService.kt)):

After `startOrReloadService` (which parses the config) sing-box exposes `commandServer.needWIFIState()`.

Permission matrix:

| API | What `WifiInfo.ssid` requires |
|---|---|
| API 28- | `ACCESS_FINE_LOCATION` |
| API 29-32 | `ACCESS_BACKGROUND_LOCATION` |
| API 33+ | `ACCESS_BACKGROUND_LOCATION` plus `NEARBY_WIFI_DEVICES` (without NEARBY it reads `<unknown ssid>`) |

**A defensive try/catch in `PlatformInterfaceWrapper.readWIFIState`** ([PlatformInterfaceWrapper.kt](../app/android/app/src/main/kotlin/com/leadaxe/lxbox/vpn/PlatformInterfaceWrapper.kt)):

#### The JNI no-throw invariant (§050 · §151)

A cross-cutting rule for **every** Kotlin callback that libbox invokes.

**Runtime grant flow** (Flutter side):

```
[Connect tap]
   ↓
BoxService.startSingbox detects needWIFIState() && missing permissions
   ↓
stopAndAlert("alert:permission_location:<perms>")
   ↓
HomeController.lastError = "Stopped: alert:permission_location:..."
   ↓
home_screen._handleStatusEvent catches the prefix → an AlertDialog
   ↓
[Allow Wi-Fi info]               [Open Settings]
runtime prompt (NEARBY)          MANAGE_APP_PERMISSIONS intent
                                 → three fallback strategies:
                                   1. MANAGE_APP_PERMISSIONS
                                   2. MANAGE_PERMISSION_APPS
                                   3. ACTION_APPLICATION_DETAILS_SETTINGS
   ↓                                    ↓
re-check via checkNearbyWifiPermission → user re-Connect
```

`POST_NOTIFICATIONS` goes through an **explainer flow** in `home_screen._maybeShowNotificationPermissionDialog`.

---

### VPN Lifecycle & Status Sync

The tunnel's model: **`BoxVpnService` is an Android foreground service that lives separately from the Flutter process.**

1. **The Flutter process is alive and so is the service** — normal operation.

2. **The Flutter process died while the service lives on** — this happens with `keep-on-exit = true`.

3. **The system killed the service** — an OOM, a libbox crash, or a revoke by another VPN.

#### The pull-sync mechanics

The source of truth is `TunnelState.status: VpnStatus` (one `@Volatile` snapshot, replaced on every change; §742).

```
HomeController.init()
  ├─ _loadSavedConfig()
  ├─ _statusSub = _vpn.onStatusChanged.listen(_handleStatusEvent)  ← subscribing to the deltas
  └─ raw = await _vpn.getVpnStatus()                               ← pulling the current value
     └─ _handleStatusEvent({status: raw})  ← the same handler; it decides what to emit
```

Without the `getVpnStatus` pull, case 2 broke: the UI stayed “Disconnected” forever until something happened.

#### Broadcast versus pull — which is used when

| Event | Mechanism |
|---------|----------|
| A transition (`Starting` → `Started`) | broadcast → EventChannel |
| An app reattach (a new Flutter process while the service lives) | a `getVpnStatus` pull in `init` |
| A failed heartbeat (the CommandClient status stream stayed silent past the timeout) | `HomeController._onTunnelDead` |
| A safety timeout (stuck in Starting/Stopping for 10 s) | a `Future.delayed` in `_handleStatusEvent` forces the state |

#### Reconnect flow (v1.4.0+)

`HomeController.reconnect()` composes `_stopInternal` and `_startInternal` with blocking semantics.

```
1. If the tunnel is already down, just start() and return.
2. busy=true.
3. _stopInternal: await _vpn.stopVPN() — native blocks until
   setStatus(Stopped) or a 5 s timeout. An intent-based reset of the sticky flag.
4. If the stop timed out, abort with lastError="Stop timed out".
5. _startInternal: setNotificationTitle + startVPN + intent-based reset.
6. busy=false in the finally block.
```

No `firstWhere` or timeout on the Dart side. The blocking `stopVPN` lives natively.

Before v1.4.0 the reconnect was built on Dart-side coordination through `firstWhere(disconnected)`.

#### The keep-on-exit setting

The toggle lives on the **Mode tab** (§188; before §188 it was VPN Settings → System, §052; before that, App Settings).

With `true`, killing the Flutter process does not oblige the system to stop the service.

The pull sync works regardless of keep-on-exit: if the service happens to be alive, the UI picks up its status.

#### Deep links between the tabs and the settings (§052)

Tabs that depend on a global toggle in the settings (core_logs_enabled, the VPN settings vars) link to it.

Two patterns: a **contextual banner** (a state-dependent hint) and an **overflow item** (state-independent).

- *The Statistics `CoreLogsHintBanner` was removed in §605 (the profiler no longer reads the core log).*
- **Routing → Tunnel apps → ⋮ → “VPN settings (Core)”** → `SettingsScreen(initialTab: 1)`. State-independent. |
- **Drawer → Debug → ⋮ → “Diagnostics settings”** → `AppSettingsScreen(initialTab: 3)` — a fast path (tabs: 0 General, 1 Appearance, 2 Subscriptions, 3 Diagnostics, 4 Automation; §541). |

---

## CommandClient (libbox)

§122 — the UI↔core control channel. The Clash HTTP API was removed entirely.

### The model: push streams, not pull snapshots

The core emits changes and the UI subscribes. The old flow of three pollers is gone.

### The native clients (`BoxCommandClient.kt`)

`BoxCommandClient` is the screen client (§745); since §747 it lives in `:bg`, held by
`ScreenCoreSession`, and the window gets its data as frames — see “Process boundary”. The service-role client is `ServiceCommandClient` (openconnect, the
notification node label, Taildrop from notifications), with a unary client of its own.

Seven independent `CommandClient`s decouple the update rates and the lifecycles.

| Client | Commands | Lifecycle |
|---|---|---|
| `statusClient` | `CommandStatus` (plus `setStatusInterval`) | On while the tunnel lives and a Flutter engine is attached (§745); paused in the background |
| `screenClient` | `CommandOutbounds` + `CommandGroup` + `CommandConnections` | Raised by `connectScreen`, paused in the background |
| `profilerClient` | `CommandConnections` + `subscribeDNSQueries` (SPEC 018, §180) | Raised for recording and kept alive in the background |
| `screenDnsClient` | `CommandDNS` | While the DNS chip on the Conns tab is on; sleeps in the background |
| `callClient` | A bare `CcPingHandler` with no subscriptions — every unary RPC except the delay tests of a mass run | §209/§786 — lifecycle-independent; closed only by `resyncForReopen` and `shutdownAll` |
| `pingClient` | The same bare handler — only the delay tests of a mass run (mass ping, the auto-ping retry, `POST /nodes/test`) | §175 — raised for a run, closed by `cancelPing` when the run ends or is cancelled |
| `tailscaleClient` | A bare client plus `subscribeTailscaleStatus` (task 579) | Raised by `ccStartTailscaleStatus` while the VPN is on and the config has a NETWORKS node; closed by `ccStopTailscaleStatus` and `shutdownAll` |

A reload replaces the core instance without a status change, and the connection and DNS streams end with the old instance. `BoxService.serviceReload` then calls `BoxCommandClient.resubscribeAfterReload()`, which reconnects `screenClient` and `profilerClient` if they are up.

A subscription in the gomobile facade is `CommandClientOptions.addCommand(int)` plus the `CommandClientHandler` callbacks.

### The Dart layer (`CcChannel`)

`vpn/cc_channel.dart` is the singleton channel; its DTOs are `part`s in `vpn/cc_channel/models_{tailscale,status,traffic,probe}.dart`
and the native method names are `_CcMethods` in `vpn/cc_channel/method_names.dart` (§740).

Push streams over the `lxbox/cc/*` EventChannel (`status` · `outbounds` · `groups` · `connections` · `dns`):

| Stream / method | Type | Purpose |
|---|---|---|
| `status` | a push `Stream<CcStatus>` | up/down plus a traffic snapshot; it feeds the heartbeat watchdog |
| `outbounds` | a push `Stream<List<CcOutbound>>` | the list of outbounds |
| `groups` | a push `Stream<List<CcGroup>>` | the selector and urltest groups plus selected/active |
| `connections` | a push `Stream<List<CcConnection>>` | the active TCP/UDP connections plus bytes and packageName/processPath |
| `dnsQueries` | a push `Stream<List<CcDnsQuery>>` | §180 (SPEC 018) — the DNS queries from the core (domain, rcode, latency) |
| `tailscaleStatus` | a push `Stream<List<CcTailscaleStatus>>` (`lxbox/cc/tailscale`) | task 579 — per Tailscale endpoint: tag, `BackendState`, `StateText`; a full snapshot per core update. `startTailscaleStatus()` / `stopTailscaleStatus()` hold the core subscription |
| `getGroups()` | a unary pull returning `List<CcGroup>?` | a deterministic snapshot of the groups |
| `getRules()` | a unary pull returning `List<CcRule>` | a snapshot of the route and DNS rules (for diagnostics) |
| `getPool(tag)` | a unary pull returning `List<CcPoolSlot>?` | §208/§209 — a snapshot of a round_robin group's pool |
| `urlTestOutbound(tag)` | a unary RPC returning `CcDelayResult` | the per-node delay. **The invariant:** an `error` is the only signal of failure |
| `selectOutbound(group, tag)` | unary-RPC | selector switch |
| `closeConnection(id)` / `closeConnections()` | a unary RPC | close one connection or all of them |

**§209 — every unary method above goes through `callClient`** (which is lifecycle-independent). The one exception is `urlTestOutbound(massRun: true)`: it goes through `pingClient`, the only client `cancelPing()` closes, so the end of a mass ping never aborts a single ping or any other call.

The lifecycle signals (`connectScreen`/`disconnectScreen`, `connectProfiler`/`disconnectProfiler`, `pauseClients`).

### Wiring

On a `connected` event `HomeController` subscribes to the `status` and `groups` streams.

### The NETWORKS pseudo-direction (task 579)

Home's Direction list ends with `NETWORKS` when the VPN is on and the config the core runs
(`HomeState.activeModel`) has at least one node that meets all of:

1. its record is in `endpoints[]`;
2. its type is `tailscale`;
3. the registry does not count it as an exit (`exitCapableByRegistry` false: no `exit_node`).

Such a node is in no `selector` or `urltest` group. NETWORKS is a view only: it is not written
to the config or to storage, the dropdown value is a sentinel (`kNetworksDirectionValue`),
not a tag, so a user Direction tagged `NETWORKS` does not clash, and `selectedGroup` (the
real exit) does not change when NETWORKS is picked (`HomeState.networksOpen`). Automation
and the Debug API switch Directions by tag and never reach it. The list shows NETWORKS
instead of the Direction's nodes when it is picked, or when there are no real Directions;
once the nodes are gone the selected real Direction shows again. The rows have no delay test
and no selection; a tap opens `outbound_view_screen` (View details); the delay slot shows the
node state from `CcChannel.tailscaleStatus`. `HomeController._syncTailnetStatus` holds the
core subscription while the VPN is on and a NETWORKS node exists, and re-subscribes when the
node set or the core's config snapshot changes. Code: `services/networks_direction.dart`.

### Gotchas

- **An empty groups push over a live one** — the core can send an empty groups list.
- **No external subscribers** — the command server listens on localhost; third-party Clash clients cannot attach.
- **§193 — connections are single-shot with no pull (an asymmetry with groups).** The `connections` subscription is one-way.
- **§194 — the three connection counters count DIFFERENT things.** Do not conflate them:
  - **The home screen** ([`traffic_bar.dart`](../app/lib/screens/home/widgets/traffic_bar.dart)) shows the core's counter.
  - **Stats** shows the active ones from the list (`closedAt==0`) ≈ `connectionsIn`.
  - **Conns** shows the live ones plus the closed history, as “N active / M total”.

---

## Localization (l10n, §279 / §285)

en (the base) plus ru and zh (§452); a new language is one natural-key
dictionary plus one template overlay plus one `values-<lang>/`, with no
structural changes. The checkers find languages by their directories, so a new
one is under the CI gates as soon as its files exist.
Switching at runtime needs no app restart, including the native surfaces on a
live VPN service. Since §285 the UI strings are localized through **natural keys**
(the English call-site text IS the key; ARB and gen_l10n are gone). The full
architecture is in [the §279 spec](spec/tasks/279F-localization/spec.md) plus
[the getLocalText review](spec/tasks/279F-localization/getlocaltext.md);
translator-guide — [`l10n.md`](l10n.md).

| Component | Role |
|---|---|
| `lib/services/l10n/get_local_text.dart` | `GetLocalText` — the natural-key engine: `.s("en text", args)` |
| `lib/services/l10n/plural_resolver.dart` | `PluralResolver` plus `En`/`Ru`/`ZhPluralResolver` (the CLDR forms; zh has the single `other`) |
| `assets/l10n/<tag>/ui.json` | The natural-key dictionary, one per language: `englishKey → { value: String\|pluralObj, special: … }` |
| `lib/services/l10n/locale_controller.dart` | `LocaleController` — the **sole owner** of the locale-switch pipeline |
| `lib/services/l10n/template_overlay.dart` | The pre-parse overlay of `wizard_template.json`'s display text (see [TEMPLATE.md](TEMPLATE.md#localizing-the-display-text--the-l10n-overlay-279)) |
| `lib/widgets/template_aware_state.dart` | A mixin: it refetches template-derived state in `didChangeDependencies` |
| `lib/services/l10n/app_language_reconcile.dart` | The three-way reconciliation with `LocaleManager` (Android 13+) |
| `lib/models/ui_msg.dart` | The sealed `UiMsg` — stored errors and statuses as typed values |
| `app/tool/l10n/` | Four CI checkers (`--strict` on every PR): ui_check, template_check, hardcoded_check, kotlin_check |
| `android … L10n.kt` | The native resolver: it reads `boxvpn_boot.app_language` and calls `createConfigurationContext` |

`MaterialApp.localizationsDelegates` carries only Flutter's built-in delegates
(the global Material/Widgets/Cupertino chrome); the app's own strings go through
`getLocalText` rather than a `Localizations` delegate.

**The language-switch pipeline** (every path that writes `app_language` — the picker, Debug,
a side-effect hook, a restore, or a system language change — converges here):
`LocaleController.set()` / `_applyLocale()`):

```
LocaleController.set(v)
  ├─ SettingsStorage.setAppLanguage(v)      # the JSON var (the truth) plus the MethodChannel mirror
  │     └─ native: the BootReceiver pref → resubmitting the notification channel →
  │        ServiceNotification.relabel → updateShortcuts (+onResume retry) →
  │        tile.requestListeningState → Libbox.setLocale → LocaleManager (33+)
  └─ _applyLocale(effective)
        ├─ _text = GetLocalText(dict<tag>, resolver<tag>)  # the new locale's natural-key dictionary
        ├─ await TemplateLoader.reload(tag)  # WARMED BEFORE notify (the cache is keyed by tag)
        ├─ RuleNameResolver.relocalize(...)  # the builder's display mirrors, with no rebuild
        ├─ LazyPersistFlush.flushAll()
        └─ notifyListeners()                 # a Listenable merged with themeNotifier → MaterialApp rebuilds
```

**The boundaries** (English forever): the logs, the Debug API responses, the
automation/Tasker payloads, `emitWarnings`, the wire values and tags, filenames,
user data, and the OS/core payloads (the `RawMsg.detail` passthrough). The units
(`B/KB/MB`, `Mbps`, `ms`) and the duration suffixes stay Latin in both locales.

---

## State Management

| Controller | Responsibility |
|-----------|---------------|
| `HomeController` | VPN lifecycle, CommandClient (groups/status/connections), nodes, ping (parallel checks from `ping_options.concurrency`, default 10 — §713), heartbeat, traffic, configChangedNeedRestart, autoUpdater wiring, haptic on transitions |
| `SubscriptionController` | CRUD entries (`sources[]` records), `refreshEntry`/persist, node-link registry calls on rename/move/delete (§439), `generateConfig` (no HTTP), `bindAutoUpdater`, init sweep (inProgress→failed). **§524** — `sourceEntries()` returns the WHOLE list (every genus, disk order); `applySourceOrder(keys)` writes the order ONCE, for keys of any genus |
| `ThemeNotifier` | Theme mode, SharedPreferences persistence |
| `HapticService` (singleton) | Event-based haptic with 100 ms throttle, respects system setting (spec 029) |
| `AutoUpdater` | Owned by HomeScreen; wraps SubscriptionController for 4-trigger auto-update with spam gates (spec 027) |

Pattern: `ChangeNotifier` + `AnimatedBuilder`. `HomeState` is immutable with `copyWith` (sentinel `_unset` for nullable fields).

`_needsRestart` in HomeScreen is a derived getter — returns `true` when `_subController.configDirty || (state.tunnelUp && state.configChangedNeedRestart)`. **§076 update**: `configDirty` branch is no longer gated on `tunnelUp` — settings-changed banner shows whenever there are pending changes, independent of tunnel state. Two banners mutually exclusive: blue «Settings changed» for `configDirty`, pink «Restart VPN» for `tunnelUp && configChangedNeedRestart && !configDirty`. Sticky until tunnel up↔down transition (see spec 003 §8a).

**§323/§324 update — the pink banner is no longer purely sticky.** Two things clear it early:

- **§323** — an identical rebuild (`changed == false`) *clears* the flag instead of preserving it. Rationale: if the saved config matches the previous one byte-for-byte, the running instance cannot be stale, regardless of flag history. A successful `reloadVpn()` also clears it (the core re-read the file, so running == saved).
- **§324** — a text diff answers "did the file change", not "is the running instance stale". When the tunnel is up and a running snapshot exists, the core is asked instead: `formatConfig(saved + OverrideOptions)` vs `runningConfigRaw` (§311 snapshot). Both sides pass through the same core parser+encoder (kernel SPEC 037 §3), so field order / `omitempty` / `[] → null` collapse **inside the core** — no client-side list of "differences to ignore". **§667 update:** the verdict decides in both directions (`stale` raises, `fresh` clears) regardless of the text diff with the previous write — a second identical write used to clear the flag while the core still ran the old config. The §323 text diff with its sticky rule remains only when there is no snapshot (tunnel down, `unknown`: core unreachable, old kernel). See `services/config_staleness.dart` — it mirrors `OverrideOptions` because `formatConfig` does not apply them while the snapshot is post-override.

**§338/§667 — auto-apply gate.** The checkbox «Auto-restart VPN on settings change» is decided in one place, `HomeController.applyIfAutoReload()`: checkbox on, tunnel up, `configChangedNeedRestart` (§324 verdict), `canReload` (connected + 3 s cooldown). Every rebuild path only reports "config saved" to it: the home funnel `_rebuildAndClearDirty` (return to home §076, retry-when-idle §107, subscription reaction §323, Start gate, bootstrap), `regenerateSourcesConfig` (§558: chain edit, adding a source on Servers) and the Direction editor opened from home. A miss on cooldown alone schedules one retry at cooldown expiry; a miss on not-connected does not (Start picks the config up). `HomeState.autoApplying` covers the window from the decision to the end of `reloadVpn` and suppresses the pink banner on any path. `SettingsStorage.configDirtyGeneration` grows on every `configDirty = true`; `generateConfig` clears the flag only if the generation is unchanged on exit, so an edit of any source made under a rebuild in flight survives it (replaces the §360 composition signature). The build's own storage writes (preset seeds, DNS lists in `buildConfig`, `generatedVars`) run inside `SettingsStorage.withoutDirtyBump` — a Dart zone whose async chain does not move the generation; user edits arrive from the UI zone and count.

---

## Navigation

```
HomeScreen
  ├─ Drawer:
  │   ├─ Servers → SubscriptionsScreen
  │   │              ├─ onTap UserServer → NodeSettingsScreen (editable Tag, Mark as detour)
  │   │              └─ onTap SubscriptionServers → SubscriptionDetailScreen
  │   │                     (Nodes / Settings / Source tabs)
  │   ├─ Routing → RoutingScreen — Directions · Presets · Rules · DNS · Tunnel apps
  │   │       (§655: DNS is the DnsSettingsTab; no menu item of its own)
  │   ├─ VPN Settings → SettingsScreen — 2 tabs (§052):
  │   │       • System — Tunnel sleep mode (`BackgroundMode`)
  │   │                 (§188 — “Allow VPN bypass” and “Keep VPN on exit” moved to the Mode tab)
  │   │       • Core   — sing-box engine vars (`chapter: core`, mtu / log_level / dns_final / …)
  │   ├─ App Settings → AppSettingsScreen — 2 tabs (§052 Phase 2):
  │   │       • General      — theme, autostart, haptic
  │   │       • Diagnostics  — system permissions block + verbose / share / wipe + Quit&reopen
  │   │       (the Background tab is gone; `keep_on_exit` and `background_mode` moved to VPN Settings)
  │   │        the permissions block moved to Diagnostics)
  │   ├─ Speed Test → SpeedTestScreen
  │   ├─ Statistics → StatsScreen (via traffic bar tap)
  │   ├─ Config: Editor / File / Clipboard
  │   ├─ Debug → DebugScreen (share all dump button)
  │   └─ About → AboutScreen (local build badge + git describe)
  ├─ Start/Stop toggle + sticky restart warning
  ├─ Traffic bar → tap → StatsScreen
  ├─ Group dropdown (selector groups only)
  └─ Node list:
       ├─ NodeRow layout: [ACTIVE pill] [severity badge (§502) → warnings sheet] [PROTOCOL · transport · security (§102)] ... [ping →]
       └─ long-press: Ping · Use · View JSON · Copy URI
          (§099 — the copy-JSON variants live in a dropdown inside View JSON)
           Copy node JSON / Copy server JSON / Copy server + detours(N))
```

---

## Key Decisions

| Decision | Reason |
|----------|--------|
| Native VPN service (no plugin) | flutter_singbox_vpn was unmaintained (0 stars), config in SharedPreferences |
| File-based config storage | Large JSON configs don't belong in SharedPreferences |
| serviceScope vs GlobalScope | Structured concurrency — coroutines die with service |
| libbox CommandClient for management (§122) | A server-stream push instead of Timer polling; the Clash HTTP API is gone |
| Mass ping / Test servers run `ping_options.concurrency` checks at once (default 10, App Settings → Parallel checks, §713) | Sequential was too slow for 50+ nodes; the cap balances speed against load, and the user lowers it when a quieter sweep matters |
| SRS rules off by default | Require download, may fail offline |
| App list caching | getInstalledApps (~5s) called once, reused |
| profile-title from headers + content-disposition fallback | Auto-name subscriptions even without profile-title |
| URLTest hidden from dropdown | Users can't manually select in urltest — confusing UX |
| **Sealed `NodeSpec`** (Parser v2, v1.3.0) | Exhaustive switch at compile time; no runtime `type == 'vmess'` checks |
| **3-layer parser/builder** | Separation of concerns: parse ≠ build ≠ emit |
| **A server record stores only the source text** (`origin.raw`, §439; before — `raw_body`) | `nodes` is derivable via `parseAll(decode(raw))` on read; saves disk space, avoids NodeSpec serialization drift. The record's `tag` is written for the contract and not applied on read |
| **AutoUpdater gates** (spec 027) | `minRetryInterval=15min`, `maxFailsPerSession=5`, `_running`/`_inFlight` dedup — subscriptions never spam providers |
| **configChangedNeedRestart sticky flag** | Restart warning doesn't disappear on Stop-dialog cancel |
| **TLS-insecure → info severity** | Providers set it intentionally (REALITY, self-signed); shouldn't crowd out genuine warnings |
| **A shared `asBroadcastStream` for status events** (v1.4.0) | `BoxVpnClient.onStatusChanged` is cached as a `late final` |
| **A blocking `stopVPN` through a Completer** (v1.4.0) | The method channel waits for `setStatus(Stopped)` natively |
| **An intent-based sticky reset** (v1.4.0) | `configChangedNeedRestart=false` in `_stopInternal` and `_startInternal` |
| **`TunnelStatus.unknown`** (v1.4.0) | The default for an unknown raw value, instead of `disconnected` |
| **`ConfigCache` in HomeState** (v1.4.0; superseded by §091 → `ParsedConfig`) | The outbound JSON used to be parsed on every build |
| **`kDetourTagPrefix` as the single source of truth** (v1.4.0) | The `⚙ ` constant lives in `lib/config/consts.dart` |
| **Two persist patterns: lazy versus eager** (v1.9.0, §076) | Editing screens with a toggle-flood UX (`tun_apps_tab`) persist lazily |
| **A global `HomeReturnObserver`** (v1.9.0, §076) | A universal `NavigatorObserver` in `MaterialApp.navigatorObservers` |
| **An mtime-based bootstrap** (v1.9.0, §076; §113) | `ConfigDirtyCheck.isDirty()` compares the mtimes of `lxbox_settings.json` and the config |
| **Build warnings survive a restart** | A cold start with an up-to-date config does not rebuild; the warnings of the last build come from `last_build_records.json` next to the config (`BuildRecordsStore`, see STORAGE), written where the config is saved and tied to its text by a hash |
| **The external `markConfigChangedNeedRestart` mark** (v1.9.0, §076) | A `HomeController` method for the settings screens |
| **Cohesion over line count, with `part`/`mixin` decomposition** (§089) | The monsters (home_screen and friends) were split by responsibility |
| **`ConfigNode` structural metadata instead of reverse-parsing the tag** (§091, implemented) | It removed a whole class of UI bugs |
| **`VarValuesModel` — a per-key reactive settings model** (§232) | One-way updates with no rebuild of the whole screen |
| **`preset_on_change.dart` — a PRESET's on_change** (§266) | An engine separate from §232, writing into the global userVars |

---

## Dependencies

| Package | Purpose |
|---------|---------|
| `http` | subscription fetch + rule-set/update/WARP HTTP requests |
| `json5` | JSON5/JSONC config parsing |
| `file_picker` | Config import from filesystem |
| `path_provider` | Documents directory for persistent storage |
| `shared_preferences` | Theme mode, haptic toggle |
| `share_plus` | Config/log export via system share sheet |
| **libbox** (native) | The sing-box core — the [`Leadaxe/sing-box-lx`](https://github.com/Leadaxe/sing-box-lx) fork (`with_awg` + `with_xhttp`, §097/§104; §122 — no `with_clash_api`). The pin is `app/android/libbox.version` (the single source of truth; on a version bump check the file and `KERNEL.md`, not this line); the AAR is downloaded by `scripts/fetch-libbox.sh` from the fork's GH Releases (SHA256-verified) into a gitignored `libs/`. |

---

## Known limitations

### Config Editor — one-way pipeline (issue [#3](https://github.com/Leadaxe/LxBox/issues/3))

The source of truth for every settings screen (Subscriptions, Routing, DNS, VPN settings, App settings).

```
state ──buildConfig──▶ configRaw ──save──▶ libbox
```

The Config Editor (`ConfigScreen.saveConfigRaw` → [`HomeController.saveConfigRaw`](../app/lib/controllers/home_controller.dart)) writes the raw JSON.

- Manual edits to the JSON are invisible to the menu screens — the state knows nothing about them.
- Any change in the UI calls `buildConfig` over the state and overwrites the manual edits.
- The connection statistics do see the edits, because sing-box runs with that very config.

A full round trip would require a sing-box JSON → state parser covering everything.

---

## Feature Specs

The black-box feature catalogue lives in [`docs/spec/features/`](./spec/features/README.md):
one `NNN-NAME/FEATURE.md` per feature (purpose, promises, parameters, boundaries) plus
`FUNCTIONS/<function>.md` per user-facing function with its revision table. That folder
carries no code or platform detail and is the source of truth for *what* the app promises.

Implementation history lives in [`docs/spec/tasks/`](./spec/tasks/README.md). The specs
written before the Spec Kit (`NNN name/spec.md`) were moved there as `NNNF-name/` with the
`F` index (legacy index: [`F-INDEX.md`](./spec/tasks/F-INDEX.md)); each new feature lists
the legacy specs it absorbed in its header.

---

## Reusable layers (extraction targets)

LxBox is a monolith, but architecturally it holds several self-contained layers that could be extracted.

### Layer 1 — Sing-box VPN engine (Kotlin + Dart channel)

**What:** a native wrapper over libbox plus a Dart MethodChannel client. No UI and no opinions about the config.

| Files | Lines |
|---|---|
| `app/android/.../vpn/{BoxApplication, BoxVpnService, BoxService, PlatformInterfaceWrapper, VpnPlugin, ConfigManager, ServiceNotification, VpnStatus, DefaultNetworkMonitor, DefaultNetworkListener, LocalResolver, BootReceiver, Extensions, StreamSinks, UiLaunchRequests, AutomationBridge}.kt` | ~6050 |
| `app/lib/vpn/box_vpn_client.dart` (+ `box_vpn_client/` parts) + `vpn/platform_channels.dart` | ~1480 |
| `app/lib/models/{tunnel_status, background_mode, app_info}.dart` | ~230 |

**The public API surface:** `BoxVpnClient.I` (see the [Dart `BoxVpnClient` API surface](#dart-boxvpnclient-api-surface) section).

**The coupling with LxBox (to be broken before extraction):**
- **The channel names are hardcoded** — `com.leadaxe.lxbox/methods`, `com.leadaxe.lxbox/status_events`, `lxbox/coreLog`. On the Dart side they live in one registry next to the bridge (`vpn/platform_channels.dart`, §141/§740, including the Sora editor's viewType and channel prefix), so the Dart part moves with Layer 1; on the Kotlin side they are still literals (`VpnPlugin` constants, `MainActivity`, `PathMtuProbe.CHANNEL`, `SoraEditorPlatformView`) under the `com.leadaxe.lxbox` namespace.
- **The SharedPreferences keys are hardcoded** — `boxvpn_boot.{auto_start_vpn, keep_vpn_on_exit, background_mode, core_logs_enabled, …}`.
- **The notification icon and channel name** — `ServiceNotification.kt` references `R.drawable.ic_notification`.
- **The manifest declarations** — the package must **document** the permissions it requires.
- **`WifiNetworkObserver` depends on the Dart-side `wifi_history` MethodChannel** — that is an LxBox feature (§051).

**The quality gates have been passed:** the §049 audit (atomic CAS, the F1 split, the F2–F26 fixes) and the §050 closeout.

**iOS:** absent. A cross-platform package would be a separate task (a Network Extension).

### Layer 2 — CommandClient channel

**What:** the libbox `CommandClient` control channel (§122) — the native clients by role (§745) plus the Dart `CcChannel`.

| Files | Lines |
|---|---|
| `app/android/.../BoxCommandClient.kt` (the screen client) + `ScreenCoreSession.kt` | ~1560 |
| `app/android/.../ServiceCommandClient.kt` (service role) + `CoreSession.kt` | ~510 |
| `app/android/.../CommandClientShared.kt` | ~400 |
| `app/lib/vpn/cc_channel.dart` (958; + `cc_channel/` parts: method names and DTOs) + `cc_openconnect.dart` | ~2490 |

**The coupling with LxBox:** **medium**. The Dart side is generic (push streams plus unary RPC over an EventChannel).

**The API surface:** see the [CommandClient (libbox)](#commandclient-libbox) section — status/outbounds/groups/connections.

**Readiness for extraction:** **medium**. It travels with Layer 1 (a shared native component).

### Layer 3 — Sing-box subscription parser / builder

**What:** the sealed `NodeSpec` (11 protocol variants, including Masque §130) plus the URI/JSON/INI parsers and the builder.

| Files | Lines |
|---|---|
| `app/lib/models/{node_spec, node_spec_emit, tls_spec, transport_spec, ...}.dart` | ~2000 |
| `app/lib/services/parser/*.dart` | ~1500 |
| `app/lib/services/builder/*.dart` | ~2000 |

**The coupling with LxBox:** **high**. The builder depends on the shape of `wizard_template.json` (our own format).

**Readiness for extraction:** **low**. It would need a serious refactor to separate the parser from the builder.

### Layer 4 — TrafficProfiler

**What:** a per-app and system-wide observer of DNS/TCP/UDP events.

**The coupling:** **high** — see the coupling notes in [section 6.5](#65-traffic-profiler-044--048).

**Readiness:** low. It only makes sense once the LxBox VPN engine has been extracted.

### The extraction roadmap (should we decide to go)

1. **Phase 1** — the sing-box VPN engine plus the CommandClient channel (Layers 1 and 2) into `packages/flutter_singbox/`.
2. **Phase 2** — extract a reusable `NodeSpec` parser/emit from Layer 3 (without the builder pipeline).
3. **Phase 3** — the publication decision: libbox's viral GPLv3 is the main blocker.
4. **Phase 4** — iOS support (if it is wanted).

**The current status:** nothing has been extracted. The VPN engine (Layer 1) and the CommandClient channel (Layer 2) are the closest candidates.
