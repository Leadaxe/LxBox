# L×Box — documentation index

A table of contents for the whole project documentation. This is the entry point
for navigation: start here rather than grepping through files.

## Automation and control

Beyond the UI itself, L×Box can be driven in **two** ways. Which one you want
depends on who is in control and from where:

| Channel | What for | Document |
|---|---|---|
| **Public Intent API** (§047) | Background automation on the device — Tasker / MacroDroid / a Locale plugin. Broadcast commands and events (Wi-Fi triggers, auto on/off, switch-node, reacting to a failed subscription). No root, no USB. | [AUTOMATION.md](AUTOMATION.md) · [RU](AUTOMATION.ru.md) |
| **Debug API** (HTTP) | Programmatic or scripted control and diagnostics — full CRUD over subscriptions and rules, start/stop, config, logs, profiler. Bearer token, port 9269, usually over adb-forward or Wi-Fi. For CI, debugging, and automation from a computer. | [api/debug-api-reference.md](api/debug-api-reference.md) · the live `GET /help` |

> **The Clash API is gone (§122).** The UI and diagnostics go through the libbox
> CommandClient (push streams out of the core); the core is built without
> `with_clash_api`, and `experimental.clash_api` in a config kills the start
> (see [task 122F](spec/tasks/122F-commandclient-migration/spec.md)).

The difference in one line: **Public Intent** is “the phone automates itself” from
events; **Debug API** is “I drive the phone from outside with a script or by
hand”. Both describe the same operations from opposite sides.

## Core documentation

| Document | Description |
|---|---|
| [ARCHITECTURE.md](ARCHITECTURE.md) | Tech stack, supported Android versions, source tree, the Parser v2 pipeline, data flows, the native side (Kotlin) |
| [STORAGE.md](STORAGE.md) | The full `lxbox_settings.json` schema, per-key semantics, migration history |
| [TEMPLATE.md](TEMPLATE.md) | The `wizard_template.json` schema (presets/vars/sections) plus the var substitution syntax |
| [PROTOCOLS.md](PROTOCOLS.md) | VPN protocol details (vless/vmess/trojan/…): URI formats, parameters, sing-box mapping |
| [KERNEL.md](KERNEL.md) | The sing-box-lx fork: build tags, the gotchas of a version bump, rc history |
| [../SECURITY.md](../SECURITY.md) | Security policy — how to report a vulnerability privately, scope, supported versions |
| [SECURITY.md](SECURITY.md) · [RU](SECURITY.ru.md) | Threat model — protection against traffic leaks, the local attack surface, on-device secrets |
| [PRIVACY_POLICY.md](PRIVACY_POLICY.md) · [RU](PRIVACY_POLICY.ru.md) | What the app stores, which requests it makes on its own, and which permissions it needs |
| [AI_POLICY.md](AI_POLICY.md) · [RU](AI_POLICY.ru.md) | AI policy — the AI chat, your own key (BYOK), what is sent, how long it is kept |

## Development and operations

| Document | Description |
|---|---|
| [DEVELOPMENT_GUIDE.md](DEVELOPMENT_GUIDE.md) | Philosophy, principles, critical gotchas, how specs are organised |
| [GUARDS.md](GUARDS.md) | The sanitiser registry: every place where the app drops, normalises, defaults or rejects a value so that the core does not fail |
| [SUBAGENT_BRIEF.md](SUBAGENT_BRIEF.md) | Brief for a sub-agent executing a task brief: files not to touch, checks, l10n and naming traps |
| [CONTRACT.md](CONTRACT.md) | The launcher contract: what it is, where the copy and mirrors live, sync tests, corpus, overrides, syncing |
| [BUILD.md](BUILD.md) | flutter build commands, CI, signing, the local-build marker |
| [RELEASE_PROCESS.md](RELEASE_PROCESS.md) | Versions, tags, GitHub Releases, post-flight |
| [FDROID.md](FDROID.md) | Publishing in the F-Droid catalogue: metadata, reproducible builds, the versionCode scheme |
| [GOOGLE_PLAY.md](GOOGLE_PLAY.md) | Publishing on Google Play: closed testing, IARC rating, per-release steps — and the testers who made the closed test possible |
| [DIAGNOSTICS.md](DIAGNOSTICS.md) | The on-device diagnostics playbook: Debug API plus CommandClient/profiler endpoints, TCP/DNS analysis, `scripts/lxbox-diag.sh` |
| [l10n.md](l10n.md) | Localization (§279/§285): natural keys, the dictionary format, adding a language, the checkers |
| [USER_GUIDE.md](USER_GUIDE.md) · [RU](USER_GUIDE.ru.md) | User guide — how it all works: the stages traffic goes through, directions, chains of hops, detour, DNS, recipes, regex |
| [MIGRATION.md](MIGRATION.md) · [RU](MIGRATION.ru.md) | Moving to L×Box from WireGuard and AmneziaVPN — exporting tunnels, extracting `.conf` files, adding them and `vpn://` keys, with screenshots |
| [explained/](explained/README.md) · [RU](explained/README.ru.md) | Explanations — one page per intricate feature: why it works, what it costs, how to check it, what the error texts mean. The guide keeps a short section and links here |
| [ADVANCED_USER_GUIDE.md](ADVANCED_USER_GUIDE.md) · [RU](ADVANCED_USER_GUIDE.ru.md) | Advanced user guide — mixins (the Mixins tab and the form, step by step), manual config edits and Lock config, Raw JSON rules, import rules, Debug API, Automation API |
| [AI_ASSISTANT.md](AI_ASSISTANT.md) · [RU](AI_ASSISTANT.ru.md) | AI assistants and your network — what an assistant can do through L×Box (why an address does not open, routing an app through an exit, work connections), the two switches, what the assistant receives, the same functions through the Debug API |
| [AI_CHAT_PROTOCOL.md](AI_CHAT_PROTOCOL.md) | AI chat — what leaves the phone, when and where to, what the assistant may do without asking, the exchange with the chat server, error codes, what the server keeps |
| [MIXINS.md](MIXINS.md) · [RU](MIXINS.ru.md) | Mixins reference — the record format, the path language, the seven actions, examples, error texts, limits and the `/mixins` Debug API routes |
| [PUBLIC_SOURCES.md](PUBLIC_SOURCES.md) · [RU](PUBLIC_SOURCES.ru.md) | Public servers registry for testing the client: third-party subscriptions that parsed on the check date, with node counts and update frequency |
| [DONATE.md](DONATE.md) · [RU](DONATE.ru.md) | Supporting the project (§362): crypto, and how to help without money. The in-app popup is sourced from `app/assets/donate.json` |

> **RU/EN pairing (§360).** Ten documents are kept as pairs: README, USER_GUIDE,
> ADVANCED_USER_GUIDE, AI_ASSISTANT, MIGRATION, MIXINS, DONATE, PRIVACY_POLICY, AI_POLICY, SECURITY and AUTOMATION. The translation is named
> `X.ru.md`. On every push and PR, CI compares the pair's skeleton — the number
> and levels of sections, and the code blocks: a section added in one language
> only fails the “Docs parity” step. Locally: `dart run
> tool/docs/parity_check.dart --strict` from `app/`. Details in
> [app/tool/docs/README.md](../app/tool/docs/README.md).
>
> Everything else is English-only. Development documentation changes together
> with the code in almost every task, and a second language there would mean
> doing the work twice — with the lagging side failing silently.

## Articles

| Article | About |
|---|---|
| [Why Android can't run three VPN apps at once](posts/android-one-vpn-three-networks.md) · [RU](posts/android-one-vpn-three-networks.ru.md) | Where the one-VPN limit comes from, and a step-by-step setup where VLESS, Cloudflare WARP and Tailscale work together |
| [What a subscription with 6,000 servers costs](posts/flutter-6000-servers.md) · [RU](posts/flutter-6000-servers.ru.md) | Measurements before and after the rework for large subscriptions, with the conditions and what is still slow |
| [How FakeIP works](posts/fakeip-explained.md) (in Russian) | Step by step: instant DNS answers, no DNS leak before the tunnel, address translation |

## API references

| Document | Description |
|---|---|
| [api/debug-api-reference.md](api/debug-api-reference.md) | Debug API — the full endpoint list (mirrors the live `GET /help`) |

## Specifications

| Kind | Where |
|---|---|
| **Features** (black-box: purpose, promises, boundaries; no code) | [spec/features/](spec/features/) — folders named `NNN-NAME/FEATURE.md` (+ `FUNCTIONS/`). Legacy feature specs: [spec/tasks/F-INDEX.md](spec/tasks/F-INDEX.md) |
| **Tasks** (small changes, bug fixes, cleanups) | [spec/tasks/](spec/tasks/) — `NNN-name.md` |
| **Processes** (night work and the like) | [spec/processes/](spec/processes/) |
| **Conventions** for writing specs | [spec/README.md](spec/README.md) |

## Everything else

| Directory | Contents |
|---|---|
| [releases/](releases/) | Per-version release notes (EN + RU) |
| [research/](research/) | Research (code audit, audience, 4pda feedback) |
| [DEVELOPMENT_REPORT.md](DEVELOPMENT_REPORT.md) | A historical chronicle of development (up to v1.9.0) — no longer maintained |
