# 770 — WARP quick start: implementation

Status: done (2026-11-29). Accepted on the emulator: CI build-fast 46289399525 for items 1–7,
then 46293927534 for the follow-ups (duplicate lines, a folder per run, test knobs removed). The
network was broken with iptables only. Not verified: the real bypass on T2 LTE with this build.

Goal: the simplest possible mode for new users — one button, and that's it.

Source of truth: [`../features/015-WARP/FUNCTIONS/empty-screen-quick-start.md`](../features/015-WARP/FUNCTIONS/empty-screen-quick-start.md)
(promises P18–P25). This file only records how the work is split and how it is accepted.

## Waves

The waves run one after another or side by side as noted; each one leaves `develop` working.

**A — registration (helpers a and b).** Files: `app/lib/services/warp/warp_client.dart` and new
files next to it.
- Host order: `api.devices.cloudflare.com` plain → `api.cloudflareclient.com` plain → the same hosts
  with the ClientHello split into two TLS records (P24). The split round runs only for hosts whose
  TLS failed after TCP connected. The host that answered serves the rest of the flow (MASQUE PATCH,
  license, account) in the same mode.
- The split is done by a loopback relay in Dart. The HTTP client connects to `127.0.0.1:<port>`,
  the relay connects to the real address and rewrites the first TLS record (handshake, `0x16`)
  into two records. TLS and SNI stay with the real host name.
- Stage diagnostics (P23): `DNS`, `TCP`, `TLS`, `HTTP`, `Response`, per host and per round. The
  result goes to the app log and to the dump as "last WARP registration attempt". It applies to
  every registration path: the wizard, the generator and the Debug API.
- (Removed after acceptance, see "Owner decision 2026-11-29".) Debug fault knob for tests and the emulator. It is only set through the Debug API and never
  persisted. A host marked `tlsSilentPlain` behaves as if TLS got no answer in plain mode, and
  passes when split. A host marked `dead` fails at TCP.

**B — candidates, test, folder, headless run.** New service (for example
`app/lib/services/warp/quick_start.dart`), `folder_ops.dart` and the Debug API.
- Candidate 1 for each transport is the defaults:
  - AWG: `162.159.192.1:2408`, masquerade `www.microsoft.com`, obfuscation QUIC, Chrome,
    Jc/Jmin/Jmax 4/40/70, reserved off, keepalive 25 s;
  - MASQUE: `162.159.198.2:443`, SNI `www.microsoft.com`, Auto h3→h2.
- Candidates 2–10 are drawn from `warp_endpoints.json` for the usage region, with no repeats.
- Candidates of one transport are tested strictly one after another through `ProbeRunner`. It
  works on unsaved nodes with the VPN off. The two transports are tested side by side. A
  transport stops at the first candidate that answers.
- The kept nodes go into a new folder `WARP` (` 2`, ` 3`… if the name is taken), whose view is
  auto-select. `Try again` adds to the folder of the same run. (Was: "If the folder exists, the
  new nodes are added to it" — superseded 2026-11-29, see Decisions.)
- Registration cache: reuse it (P20).
- Debug API `POST /warp/quick` runs the whole flow headless and returns steps, per-transport
  lines and the outcome as JSON. It accepts:
  - the fault knobs of wave A (removed after acceptance);
  - (removed after acceptance) `silentCandidates: {"awg":[1,2],"masque":[...]}`, which makes those candidates count as
    silent without being tested.

**C — UI.** `warp_wizard_screen.dart`, the Servers empty state, the home empty state.
- The `Auto` and `Manual` tabs; `Auto` is the default. Steps, transport lines, outcomes and
  buttons follow the spec.
- The terms line is on both tabs.
- `Get free WARP servers` on both empty screens opens `Auto` and starts the flow at once.
- The menu item opens `Auto` and waits for the user.
- `Bypassed a network restriction.` appears with no method.

## Acceptance (emulator, CI build-fast APK)

1. With no servers, the home screen and the Servers screen each show `Get free WARP servers`.
   With a server present, neither shows it.
2. Pressing the button runs the flow and ends in `Ready`. The `WARP` folder has 2 nodes, and its
   view is auto-select. The VPN is not started.
3. A second run uses the saved accounts and shows `(saved account)`. Its nodes go into a new
   folder `WARP 2`.
4. (Items 4–6 used the knobs, removed 2026-11-29; to repeat them, use the iptables rules of
   "Owner decision 2026-11-29".) With `silentCandidates awg [1,2]`, the AWG line reads `#3 answered …, #1–#2 silent`. Exactly
   one AWG node is added.
5. With `api.cloudflareclient.com` marked `dead` and `api.devices.cloudflare.com` marked
   `tlsSilentPlain`, the run still registers and shows `Bypassed a network restriction.`. The
   log and the dump name the method.
6. With both hosts `dead`, the run ends in `Not ready: couldn't register with Cloudflare`, with
   stage lines under the failed step.
7. The menu opens on `Auto` and does not start. `Manual` still registers as before. The terms
   line appears on both tabs.

Not covered: the real bypass on T2 LTE with the new build. The owner's phone runs the Play
build, and a CI APK does not install there.

## Decisions

Wave A (registration):
- The split point is the middle of the host name in SNI. Without SNI, the split falls after the
  first byte of the handshake body. Both records go out in one socket write.
- The timeout counts per stage: DNS, TCP, TLS and HTTP get 5 s each, not 5 s per request.
- The TLS error text on screen is `no answer to the handshake`. The spec example says "after
  ClientHello", but the tab must not name the method, so that word stays out of visible lines.
  The log and the dump name the method (`ClientHello split into two TLS records`).
- A non-200 code reads `HTTP: code 429`. A 200 without `id`/`token`, or one that is not JSON,
  reads `Response: …`. The check runs right after POST /reg, so a later parse error in the
  config body is not reflected in the stages.
- With an injected `http.Client` (tests) the stages are not told apart: any failure counts as
  `TCP`, and no split round runs. The real path is `IoWarpRegTransport`.
- The `tlsSilentPlain` fault really connects TCP, then waits out the TLS timeout. `dead` fails TCP
  at once, after the real DNS lookup. (Removed 2026-11-29 together with the knob.)
- UI surface: `WarpRegDiagnostics.last` (a `ValueNotifier<WarpRegAttempt?>`),
  `WarpRegAttempt.userLines()` (one line per host, no method) and `.bypassed`,
  `WarpException.attempt`, `WarpClient.lastAttempt`. A registration that took the cached account
  makes no attempt, so the UI compares `startedAt` with the press time.

Wave B (candidates, test, folder, headless run):
- The two transports share one probe session: the app can only run one at a time, and a second
  start evicts the first. So the test runs in rounds. Each round is one probe call with at most
  one candidate per transport: the next AWG candidate and the next MASQUE one. A transport that
  has answered drops out of later rounds.
- A candidate counts as `silent` when the probe ran and the node did not answer. It counts as
  `error` when the core rejected the node or it could not be built. Some failures are not about
  the candidate: the VPN came up, the probe session did not start, or a result went missing. These
  fail the `Testing candidates` step with the reason, never `no working WARP server`.
- With the VPN on, the flow stops before registering, with the outcome `Not ready: turn the VPN
  off to test servers`. Nothing is added. The Debug API answers 409.
- Test target and time: `https://1.1.1.1/cdn-cgi/trace` (no DNS), 8 s per candidate. MASQUE Auto
  needs the h3 attempt (about 3 s) plus the h2 fallback. Both can be overridden in the Debug API
  body.
- Candidate 1 lives in the pool: `wireguard.quick_start {endpoint, domain}` and
  `masque.quick_start {host, port, sni}`. A `loc.<cc>` section can override it. Without these
  keys the code falls back to the spec defaults.
- MASQUE candidates 2–10 pick h3 or h2 at random. h3 uses the h3 hosts and h3 ports; h2 uses the
  h2 block minus exclusions and the h2 ports. The node itself is always Auto. AWG uses the WG
  blocks (v6 only with IPv6 on), and in 30 % of cases one of the extra ports.
- ~~Folder: if a folder named `WARP` already exists, the kept nodes are added to it and its view
  is left alone (as this task says; the spec's suffix ` 2` for a taken name is not used).~~
  Superseded 2026-11-29 (three runs put six nodes into one folder): the spec rule applies. Each
  full run creates a new folder `WARP`, ` 2`, ` 3`… when the name is taken by a folder, a group
  name (any source's Auto/Selector tag) or a node tag. Its view is Auto with the group tag equal
  to the folder name, and it holds exactly the run's kept nodes. Existing folders, a user's `WARP`
  included, are never touched. `Try again` adds to the folder of the same run; if that run added
  nothing, or its folder was deleted meanwhile, it creates a new one. The Debug API keeps the last
  run's folder in memory, so `{"retry":…}` adds there. Node tags get the suffix ` 2`, ` 3`… when
  the tag is taken anywhere in the server list, folder members included.
- A failure to add the nodes (a storage write) ends the flow with `Not ready`. The `Adding
  servers` step carries the reason.
- Registration diagnostics are read from each registration's own client (`lastAttempt`, or
  `WarpException.attempt`), not from the global `WarpRegDiagnostics.last`. A cached account makes
  no attempt: the step is marked `fromCache` and gets no diagnostics.
- Debug API `POST /warp/quick` is mounted as its own prefix (`handlers/warp_quick.dart`, request
  limit 180 s). Body: `retry` (Try again for one transport), `url`, `timeout_ms`
  (`silentCandidates` removed 2026-11-29).

Wave C (UI):
- The terms link opens `https://www.cloudflare.com/application/terms/`; the spec names no URL.
- The wizard switches the body by the tab index (no `TabBarView`), so the `Manual` fields keep
  their state across tab switches. While the flow runs or the config is being saved after it,
  the tab bar, `Cancel` and Back are locked. `Manual` locks only the tab bar while `Register` runs.
- After a run that added nodes, the wizard awaits the same `onAdded` as the manual path (config
  rebuild and save). `Connect` stays disabled until that is done. The `Auto` tab does not close
  by itself.
- `Connect` (shown for `Ready` only, as in the outcomes table) closes the wizard and calls
  `HomeController.start()`, the regular start. The home button and the Servers screen both pass
  it in.
- `Try again`: if every transport is retryable, one `Try again` runs the whole flow again (the
  saved registrations are reused). Otherwise there is one `Try again (AWG)` / `Try again (MASQUE)`
  per transport, which calls `retry(t)`.
- `Ready` also lists each kept node as `<tag>: <N> ms`. `Not ready: no working WARP server` adds
  `Try another network, or add your own servers.` The "registration is blocked" sentence appears
  under a failed registration step when every host attempt failed at `TLS`.
- Step labels and outcome titles are translated in the UI. Transport summary lines, step error
  text and diagnosis lines come from the service and are shown as they are.
- (2026-11-29) A failed registration step shows one line per host (P23). The client's error text
  `network error: <host> — …; <host> — …` only repeats those lines, so the flow drops it from the
  step (`error` empty in the state and in `POST /warp/quick`); the log keeps the full text. An
  error that adds something beyond the host lines is still shown above them.
- Servers card: `Get free WARP servers` is not shown with the VPN on. It also shows when the
  public test servers block is hidden (community servers disabled). Home: the button sits under
  the `+` button and is not shown in the residual "VPN up, empty config" branch.

## Owner decision 2026-11-29: test knobs are temporary

The registration fault knob (`/warp/faults`, `WarpHostFault`) and `silentCandidates` in
`POST /warp/quick` are temporary and do not belong in the app. Acceptance on the emulator uses
iptables on the rooted AVD instead. That tests the real split, not a stub:

- DPI on SNI: `iptables -I OUTPUT -p tcp --dport 443 -m string --string "<host>" --algo bm -j DROP`.
  A plain ClientHello carries the whole host name and is dropped. The split cuts the name, so it
  passes.
- A dead host: `-d <ip> --dport 443 -j REJECT`.
- A silent candidate: `-p udp -d <ip> --dport <port> -j DROP`.

After acceptance, remove the knob and `silentCandidates` from the code, the Debug API help, the
`debug-api-reference.md` and the tests. Keep the stage diagnostics and `GET /warp/last-attempt`:
they are product, not test hooks.

Done 2026-11-29: `WarpHostFault`/`WarpFaults`, the fault lookup in the registration transport,
`/warp/faults` (handler, help, reference) and `silentCandidates` (with `forcedSilent` and the
`forced` result field) are gone. `GET /warp/last-attempt` moved to
`handlers/warp_last_attempt.dart`. The unit test of forced-silent candidates was dropped: the
fake-probe tests of `runQuickRounds` already cover a silent candidate moving on to the next.
