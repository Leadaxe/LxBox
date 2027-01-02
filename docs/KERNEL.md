# The core — sing-box-lx (fork)

Everything about the L×Box VPN core: where we get it, how it is pinned, which
build tags it carries, and the gotchas of a version bump. ARCHITECTURE.md links
here.

## What it is

The core is our fork [`Leadaxe/sing-box-lx`](https://github.com/Leadaxe/sing-box-lx)
(the working and release branch is `lx`; `lx-1.14` is an archived anchor for the
finished migration to 1.14; for the upstream base see the pins below; the 1.15 betas are cut from `lx-1.15`):
upstream sing-box plus AmneziaWG 2.0, native XHTTP, VLESS encryption (the PQ
layer) and LxBox-specific features (idle-suspend, the round-robin balancer, DNS
groups, the DNS stream and more).

Control goes through the **libbox CommandClient** (§122; the Clash HTTP server
was removed).

Tailscale calls in use (tasks 579 and 581; upstream API, no fork delta; names from
`javap` over `classes.jar` of `v1.14.2-lx.8`): `subscribeTailscaleStatus(TailscaleStatusHandler)`
→ `TailscaleStatusSubscription` (own client, one sink `lxbox/cc/tailscale`),
`setTailscaleExitNode(tag, stableID)`, `tailscaleLogout(tag)`,
`startTailscalePing(tag, peerIP, TailscalePingHandler)` → `TailscalePingSession`
(own client, sink `lxbox/cc/tailscale_ping`). `TailscalePeer.getKeyExpiry()` and
`getLastSeen()` are Unix seconds; `TailscalePingResult.getLatencyMs()` is a double in
milliseconds. `startTailscaleSSHSession` is not used.

## Where the AAR comes from

| | |
|---|---|
| Version pin | `app/android/libbox.version` — the single source of truth (local and CI) |
| Download | `scripts/fetch-libbox.sh` → `libbox.aar` from the fork's GitHub Releases plus a SHA256 check; idempotent (the `.libbox.version` marker) |
| Called from | `scripts/build-local-apk.sh` and CI (`ci.yml` → the android job → “Fetch sing-box-lx core”) |
| The AAR in git | NO (~110 MB as of lx.25; `app/android/app/libs/` is in `.gitignore`); `build.gradle.kts` → `implementation(files("libs/libbox.aar"))` |

**The pin (`develop`): `v1.15.0-lx.1-rc.19`** (stable `v2.27.6`
ships `rc.18`; see `app/android/libbox.version`) — the 1.15 line of the fork, branch `lx-1.15`,
base upstream sing-box `v1.15.0-beta.8`; it carries every core change of the
stable line up to `v1.14.10-lx.58`. Its rows are at the top of “Version
history” below.

**TUN stack on the 1.15 line.** The core is built without gVisor: `gvisor` and
`mixed` silently run its own stack, named `go`. L×Box offers `go` (default) and
`system` and writes `"stack": "go"`. The 1.14 line does not know `go` and does
not start with it, so an older core never gets it
([task 815](spec/tasks/815-tun-stack-go.md)). Any non-empty `stack` is
deprecated in 1.15 and goes away in 1.17: drop the key before that bump.

**The pin of the stable line (`main`, v2.26.x): `v1.14.9-lx.54`** — lx.1
plus XHTTP HTTP-version parity (**SPEC 104**, lx.2), Vision on top of VLESS
Encryption (**SPEC 105**, lx.3), the runtime WG/AWG endpoint toggle
(**SPEC 106**, lx.4: `CommandClient.setEndpointEnabled`, `endpointState =
"disabled"`, bound since §557), a working `sing-box schema` (lx.5) and the XHTTP
default without `xmux` moved to `max_connections 3` (lx.6), three MASQUE hangs fixed
(**SPEC 108**, lx.7), the sync with sing-box `stable` (lx.8), the Tailscale
control channel on port 443 from the first connection (**SPEC 111**, lx.9),
the headroom Tailscale needs on a direct UDP path restored in the AWG
wireguard-go (**SPEC 112**, lx.10), one more `stable` sync (lx.11), lx.12 and
lx.13-rc.1, lx.13, lx.14, lx.15, lx.16–lx.18, lx.19–lx.21, lx.22–lx.23, lx.24-rc.1/rc.2, lx.24, lx.25, lx.26, lx.27, lx.28, lx.29, lx.30-rc.1, lx.30-rc.2, lx.30-rc.3, lx.30, lx.31, lx.32, lx.33, lx.34–lx.35, lx.36, lx.37-rc.1, lx.37-rc.2, lx.37-rc.3, lx.37, lx.38, lx.39, lx.40, lx.41, lx.42-rc.1, lx.42, lx.43, lx.44, lx.45, lx.46–lx.47, lx.48, lx.49, lx.51, lx.52, lx.53 and lx.54 (below; lx.50 was never pinned). The Java surface of lx.11 is identical to lx.8 (`javap` over both
`classes.jar`). The `lx.1` layers: **SPEC 097**, **SPEC 098**, **SPEC 101** and
the upstream sync to sing-box **1.14.2** (**SPEC 102**).

**`v1.14.2-lx.12`** (§611) — four layers. **SPEC 116** removes
`urltest.passive_check` with no compatibility period: the key is unknown and a
config carrying it **does not load**. LxBox wrote `passive_check: true` into every
auto group by default (§272), so the bump and the removal of the key from the
emitter ship together (§611); the replacement is the new `urltest` mode
`failover` (the group holds the working node until it fails and probes only that
node each `interval`), adopted in §612. **SPEC 114** —
`CommandClient.getWireGuardStatus(tag)` → `WireGuardEndpointStatus`
(`endpointState`, `idleSinceSeconds`, `peers()` → `PeerStatusIterator` of
`PeerStatus`: public key, endpoint, last handshake in Unix seconds, rx/tx); a
sleeping endpoint is not woken. **SPEC 115** — `CommandClient.getTailscaleStatus(tag)`
returns a one-shot snapshot of the `subscribeTailscaleStatus` shape;
`TailscalePeer` gains `path` / `endpoint` / `peerRelay` / `DERPRegionCode` /
`lastHandshake`, `TailscaleEndpointStatus` gains `health()` (a `StringIterator`
of backend warnings). Both are used by §613. **SPEC 117** — sync with upstream
`stable` (26 commits past v1.14.2), which rebuilt the component lifecycle on
scopes: WG endpoint sleep, lazy build and manual off now register in the scope.
Go 1.26.8.

Java surface lx.11 → lx.12 (javap over all classes of both `classes.jar` in one
call per jar: 254 → 258 classes, 3519 → 3584 signature lines): **additive only,
nothing removed or changed**. New classes: `WireGuardEndpointStatus`,
`PeerStatus`, `PeerStatusIterator` (+ the gomobile proxy
`Libbox$proxyPeerStatusIterator`). New methods: `CommandClient.getWireGuardStatus(String)`,
`CommandClient.getTailscaleStatus(String)`, `TailscaleEndpointStatus.health()`,
`TailscalePeer.get/setPath`, `get/setEndpoint`, `get/setPeerRelay`,
`get/setDERPRegionCode`, `get/setLastHandshake` (long). Since §613 LxBox calls
`getWireGuardStatus` (method channel `ccGetWireGuardStatus`, the peers section
of a WG/AWG node; the gRPC `Unimplemented` maps to the code `unimplemented`
and hides the section), reads the new `TailscalePeer` fields and
`TailscaleEndpointStatus.health()` from the `subscribeTailscaleStatus` stream;
`getTailscaleStatus` stays unbound — the stream is enough. **LxBox depends on this pin for §611**: rolling the core
back below lx.12 is harmless for the config (no `passive_check` is written any
more), but loses `failover` and the status calls once §612/§613 land.

**`v1.14.2-lx.13-rc.1`** — a release candidate about the AWG decoy `ip=quic`;
the base stays sing-box v1.14.2 as in lx.12, no upstream drift taken. The
`ip=quic` decoy is generated before every handshake (the lx hook
`SetDecoyPacketsFunc` in the fork of wireguard-go) instead of one static `i1`
for the endpoint's lifetime; `ib=chrome` / `ib=firefox` are real QUIC
ClientHellos now (before: a TCP ClientHello inside the Initial), `ip=sip` sends
only INVITE, `ip=dns` sends EDNS without options. The new `ib=chrome-full` is
**not supported in LxBox yet**: the contract registry enumerates
`chrome|firefox|curl`, and an unknown value is dropped with
`awg3_field_invalid`. The field run of `chrome-full` did not happen before the
tag. Java surface lx.12 → lx.13-rc.1 (javap over all classes of both
`classes.jar` in one call per jar): **identical**, 258 classes and 3584
signature lines on both sides, the `classes.jar` files are byte-identical; no
binding change.

**`v1.14.2-lx.13`** — the release of lx.13-rc.1, rebased onto sing-box
**v1.14.3** (upstream: a network reset when the DNS servers of the default
interface change, a sing-tun bump). On Android the DNS servers come from the
interfaces LxBox reports (`PlatformInterfaceWrapper`, `lp.dnsServers`), so a
change of the system resolvers on the same network now resets the network
state the way an interface change does. `ib=chrome-full` is declared
experimental, for test benches only (it does not pass over LTE) — client UIs do
not expose it, so LxBox keeps dropping it with `awg3_field_invalid`. Field
note of SPEC 009: over LTE neither `ip=dns` nor `ip=sip` brings a WARP tunnel
up, only the QUIC decoy does.

**`v1.14.3-lx.14`** — three fork layers on the same base. **SPEC 119** — the
XHTTP `path` after the first `?` goes out verbatim as the request query, as in
Xray (`/?proxyip=…` for Cloudflare Worker relays, sing-box-lx#36); before, the
tail was percent-encoded into the path (`/%3Fproxyip=…/`), and a Xray server
answered 404 to `/x%3Fed=2048`. LxBox keeps the tail since §620 (contract
1.1.115) and **depends on this pin for it**: rolling the core back below lx.14
turns every xhttp node with a `?…` tail into a 404. **SPEC 120** — the root
key `lx.mtu_align` (`off` / `fill` / `clamp`, default `clamp`, plus `except`):
a node on top of an IP tunnel (`detour`, a group under `detour`, `chain`)
gets `mtu` (wireguard, masque) or `initial_packet_size` +
`disable_path_mtu_discovery` (hysteria2, tuic, hysteria) sized to what the
tunnel below carries; hysteria2 over WARP gets 1232 (IPv6 server) / 1252
(IPv4). LxBox does not write the key, the default applies; changed fields are
logged as Info `mtu_align: …`. MASQUE outer QUIC starts with
`InitialPacketSize = mtu + 51` instead of 1242. **SPEC 121** — `vhttp: auto`
remembers an h2 win for a growing window (1 s … 10 min) instead of for good.
Build tags unchanged (`build_libbox/main.go` identical to lx.13-rc.1).
Java surface lx.13-rc.1 → lx.14 (javap over all classes of both `classes.jar`
in one call per jar; the lx.13-rc.1 jar is byte-identical to lx.12): 258
classes on both sides, 3584 → 3583 signature lines, the whole diff being the
removed `CommandServer.recordLockState(boolean)`, which LxBox never called.
AAR sha256 `a06dbdc86aed9bc5ed018af208a04a01db216db770821eac4c4da4fb9bbd2975`
(checked against the release `SHA256SUMS`).

**`v1.14.3-lx.15`** — four fork layers on the same base. **SPEC 125** —
`urltest` probes on every `interval` tick; before, a probe stamped its time at
the answer and the next tick skipped the node, so nodes were probed once per
2×`interval` (with LxBox's default `urltest_interval: 15m` that was every 30
min; now every 15 min — twice the background probes of lx.14). A tick less
than `interval/2` after the previous run ends is skipped. **SPEC 126** —
`failover` (§612, "Hold until failure") also leaves a node that answers but is
more than 2× slower than the fastest other node: one more probe, then a full
run, and the group moves only to a node more than 1.5× faster; no config key.
**SPEC 123** — `fingerprint: "randomized"` always carries ALPN and
X25519MLKEM768 (REALITY to Xray ≥ v26.9.8 no longer dies for the process
lifetime), `"random"` picks only among `chrome`, `firefox`, `safari`.
**SPEC 122** — uTLS/REALITY drop the handshake state after a TLS 1.3
handshake (−18…−25 KB per connection). gRPC v1.79.1 → v1.83.1 (critical
advisory), go-jose v4.1.4. Build tags unchanged (`build_libbox/main.go`
identical to lx.14). Java surface lx.14 → lx.15: identical (javap over all
258 classes of both `classes.jar` in one call per jar, 3583 lines each, empty
diff). AAR sha256
`9146eeaa79b9c750e7c5747c74c4281fc07411627c6ac0dc2737f706f6224ecb` (checked
against the release `SHA256SUMS`).

**`v1.14.3-lx.18`** — three releases in two days, none touching the Android
data path. lx.16 (**SPEC 127/128/129/130**) and lx.17 (**SPEC 129** hotfix)
are about the Linux router daemon (`sing-box lxd update` self-update, named
root commands in `daemon.json`, `/admin/info` platform fields, a Windows 7
start fix, the procd TUN `EBUSY` retry at boot) — nothing of it is compiled
into `libbox`. lx.18 (**SPEC 131**) removes the legacy `network` key of the
`masque` outbound: since the schema migration it only duplicated `vhttp`
(h3/h2) under a name that means the tcp/udp list everywhere else. A masque
outbound that still carries `network` no longer loads (`outbounds[N].network:
json: unknown field "network"`). LxBox emits `vhttp` and never writes
`network` (§393, §556); since §642 (D-129) the parser does not read it either,
so a `network` key left in an authored sing-box body now reaches the core
verbatim (the build guard reports it as an unknown key but does not edit an
authored body, §577) and the core refuses the config while **decoding** it,
before any outbound exists — the error carries only the array index, no tag.
Since §653 the app resolves that index to a tag through the config it just
sent, disables the node and starts again (the feature 478 loop); before §653
the start simply failed with the core's text. To keep the node, rename the key
to `vhttp`. The flat TLS aliases (`sni`,
`skip_cert_verify`, `fragment*`) are still accepted with a deprecation line.
Base sing-box v1.14.3, zero drift from `upstream/stable`, Go 1.26.8. Build
tags unchanged. Java surface lx.15 → lx.18: identical (javap over all 258
classes of both `classes.jar` in one call per jar, 3583 lines each, empty
diff). `strings -a` of `libbox.so` inside the AAR reports `1.14.3-lx.18`. AAR
sha256 `ebd362a960a31cc876f0b3fa51790d33a42217eee4edeba94ae7cabf23e09fae`
(checked against the release `SHA256SUMS`).

**`v1.14.3-lx.21`** — three releases, none touching the Android data path.
lx.19 (**SPEC 128**) stops children of the router daemon from inheriting its
descriptors (the TUN fd kept `lxd-tun0` busy through a self-update); lx.20
(**SPEC 129**) prints `lxd update` download progress. lx.21 (**SPEC 133**)
adds the experimental `trusttunnel` outbound and inbound (AdGuard TrustTunnel,
HTTP/2 and HTTP/3), plus `linux-386`/`linux-riscv64` router builds and
UPX-packed copies. `trusttunnel` is compiled under `with_trusttunnel`, which
the AAR does not set: in `libbox` the type is registered as a stub and a
config with it fails to start. The parsing side of the shared code does reach
the AAR: `lx.trusttunnel.idle_timeout` is a known key now, and
`ProxyDisplayName` returns `Chain` for the `chain` group (was `Unknown`).
Base sing-box v1.14.3, zero drift from `upstream/stable`, Go 1.26.8. Build
tags unchanged. Java surface lx.18 → lx.21: identical (javap over all 258
classes of both `classes.jar` in one call per jar, 3583 lines each, empty
diff). `strings -a` of `libbox.so` inside the AAR reports `1.14.3-lx.21`. AAR
sha256 `5a6c782b834d53aa8031e32a953eb9517e78b742bbc10d3474154fc05aa00e0e`
(checked against the release `SHA256SUMS`).

**`v1.14.3-lx.24-rc.2`** — SPEC 139 release 2, attributes only
(Leadaxe/sing-box-lx#59 field run of rc.1): the app's DNS stage `app_dns`
carries one `answer` per answer record (presentation format with TTL, the
owner first when it differs from the queried name, SvcParam values quoted as
`dig` prints them), one `authority` per record on NXDOMAIN / NODATA, and
`source` = `network` / `cache` (with `cache_age`, `stale`) / `local`; the
joined `answers` attr of `app_dns` is gone (on the `dns` stage `answers`
stays a record count); a cached `dns` stage carries `cache_age`. Rendered by
URL Check, task 688. No `.proto` or libbox change: `javap` over the full
`classes.jar` is identical to rc.1 (270 classes, 3753 lines). Toolchain and
build tags unchanged, `kCoreBuildTagsPin` moved with the pin. AAR sha256
`bc4a2c6db3db1040c1283bb82c017259e947fb9d0c788ab082bfd568d9f4ef73`
(checked against the release `SHA256SUMS`).

**`v1.14.4-lx.24`** — stable, straight after rc.3 (rc.4 was not cut). Base
moves to upstream sing-box v1.14.4, Go 1.26.10 (SPEC 140): group resolution
moved into the router upstream, but the router stops at our `urltest`, so
group behavior is as in lx.23. SPEC 139 after rc.2: findings filled (15
codes), stages `connection` (pooled DNS server connection, child of `dns`),
`reality`, `wake`, `wg_handshake` (with the endpoint's `detour`), `quic` and
`auth` of MASQUE/TrustTunnel; `reuse=uncontrolled` on `dial` where an
external module keeps its own pool; a recovered failure is never the root; a
3xx is the answer (`status` + `location`, not followed — before it an
`https://ya.ru` check through the router ended as `http_status = 0` with no
failed stage, task 689); DoH/DoH3 under `fresh` on a one-off client
(`pool=detached`). Java surface: upstream `40bc411e8` removed
`PlatformInterface.useProcFS()` and added the static
`Libbox.findConnectionOwner(...)` (procfs search); the core now always calls
`findConnectionOwner`, so `PlatformInterfaceWrapper` calls the static one
below Android 10 (minSdk 24) instead of returning `useProcFS = true`.
Otherwise `javap` over the full `classes.jar` is identical to rc.2 (270
classes). Build tags unchanged (`build_libbox/main.go` identical to rc.2),
`kCoreBuildTagsPin` moved with the pin. `strings -a` of `libbox.so` reports
`1.14.4-lx.24`. AAR sha256
`ad32839dd5ffd52ccb2cfa7ce76fe20a29995ecac1bb7ba0f23845968109634c`
(checked against the release `SHA256SUMS`).

**`v1.14.4-lx.25`** — the same base, three changes. **SPEC 141**
(issue #58): XHTTP `packet-up` (and `auto` without REALITY, which resolves to
it) no longer waits for each POST's reply before the next write; writes are
batched up to `sc_max_each_post_bytes`, at most 16 POSTs outstanding per
stream, a failed POST fails the stream at once, the per-POST timeout grows
with its size. **SPEC 142**: six XHTTP gaps against Xray — a `stream-up`
write no longer hangs after the server refused the upload, the trailing
slash on `path` follows Xray's rule when the session or packet number lives
in the path, idle HTTP/2 connections close after 300 s, `h_keep_alive_period`
unset means 45 s pings (negative still turns them off), Chrome fetch()
default headers when `headers` has no `User-Agent` (no `Content-Type` on
`packet-up` uploads), `%` in `path` is literal. **SPEC 139**: every member a
DNS group asks gets a `dns_member` stage (subject = tag, `type`,
`outbound`; its detour/TCP/TLS stages sit under it); a member that ended
after the winner answered, and its cut-short `tls`/`dns` stages, are
`SKIPPED` with `lost_race` → the winner's `dns_member` (URL Check already
renders both since task 687's follow-up `0f130376`). `javap` over the full
`classes.jar` identical to lx.24, build tags identical (the `-tags=` line of
`libbox.so` is the same), `kCoreBuildTagsPin` moved with the pin. `strings`
of `libbox.so` reports `1.14.4-lx.25`. AAR sha256
`442b4830ea01966dc47a35735633fd7925eb46866eaa94a82788a130ef1719d4`
(checked against the release `SHA256SUMS`).

**`v1.14.4-lx.30-rc.1`** — the same base (upstream `v1.14.4`), prerelease.
**SPEC 149** (LxBox task 706, iteration 2): `CommandClient.tailscaleLogin(tag,
authKey)` signs a Tailscale node in with a new auth key (an empty key starts
the interactive sign-in) without restarting the core; errors:
FailedPrecondition (service or endpoint not running, endpoint disabled,
already logged in — "log out first"), NotFound, InvalidArgument, Unavailable;
a rejected key shows asynchronously in `backendState`/health. The existing
`setEndpointEnabled(tag, enabled)` now also covers Tailscale (maps to
WantRunning; while disabled a dial through the node fails at once with
"Tailscale endpoint is disabled"; `endpointState` up/disabled/down; not
persisted across a service restart). Also in the rc: x/net v0.62.0,
x/crypto v0.58.0, grpc v1.83.2 (`go 1.26.0` in go.mod) and an Info line with
the oom-killer mode at start (SPEC 148 §5). Java surface lx.29 → lx.30-rc.1
(`javap` over the full `classes.jar`): one addition —
`CommandClient.tailscaleLogin(String, String)`. Build tags identical (the
`-tags=` line of `libbox.so`), `kCoreBuildTagsPin` moved with the pin,
`strings` of `libbox.so` reports `1.14.4-lx.30-rc.1`. AAR sha256
`8c5d99cbb9c2fc469db6b123a8c20d1312ae628eec8d92ce45a2c403522fb8ed` (the
release `SHA256SUMS`). Live sign-in by key and the off/on cycle against
control are not verified on a device.

**`v1.14.4-lx.33`** — the same base (upstream `stable` v1.14.4 plus 9
commits). Breaking config change. **`lx.quic_sniff_decoy` is an object**
`{mode, outbound_type, detour_type, send}` (SPEC 151 of the fork); the string and
bool forms of lx.30–lx.32 fail to load. `mode` — `off` (default) / `direct` /
`detour` / `all`; `outbound_type` — default `["masque"]`, allowed `masque`,
`hysteria2`, `tuic`, `trusttunnel`, `vless`, `vmess`, `trojan`, `wireguard`;
`detour_type` — default `["vless"]`, any outbound type except groups (a type the
build does not know fails the start); `send` — `retry` (default: the byte only on
the retry after a failed first attempt) / `always` (the lx.30–lx.32 behaviour),
not applied to `wireguard`. An empty list means the default list. **`lx.awg_masquerade`
is removed** (SPEC 153): the AWG masquerade burst goes on every path, any value
of the key fails to load. LxBox task 709 iteration 5: the template writes the
object (all four fields when the mode is not `off`, a list field only when the list
is not empty); task 720 cancelled, the variable `awg_masquerade` is gone. Java
surface and build tags: the lx.32..lx.33 diff touches neither
`experimental/libbox`, `cmd/internal/build_libbox`, `Makefile.lx` nor `go.mod`
(`javap` not re-run). AAR sha256
`b1f569b7cf1744b810b2d0c7a05bbe63aa156092cf84811e21dc4e4bb90e0cc8` (legacy
`34b3881e402604da340de6a9c4b3056ddbd7f778ff700022d6c45f249f552dbc`), matches the
release `SHA256SUMS`. Not verified on a device or emulator.

**`v1.14.4-lx.32`** — the same base (upstream `stable` v1.14.4 plus 9
commits, Go 1.26.10). **The default of `lx.awg_masquerade` is flipped** (owner's
decision, 2026-11-05): an absent key now means `"all"` (lx.31: `"direct"`); the
values are the same, `"all"` | `"direct"` (bool accepted: true = all). LxBox
task 720: template variable `awg_masquerade` (VPN Settings → Core → WireGuard,
enum `all` / `direct`, default `all`), only `direct` is emitted — on lx.31 the
same template would behave the opposite way, so the variable and the pin move
together. `"direct"` of `lx.awg_masquerade` and of `lx.quic_sniff_decoy` now
also covers a detour to a group (selector / urltest of any depth) whose current
choice is direct; a group switched to a proxy counts as a detour from the next
dial. No new `lx` keys; `lx.quic_sniff_decoy` unchanged. Java surface and build
tags: the lx.31..lx.32 diff touches neither `experimental/libbox`,
`cmd/internal/build_libbox`, `Makefile.lx`, `go.mod` nor submodules (reported by
the core session; `javap` not re-run). AAR sha256
`3560531d17d0a0334120d2be739aea3e874457bfce8f82f79ffbaf3776e3adf9` (legacy
`138a6fa135730fcf07509e9123ce88c71af83ba7614869ffc971aa6f07f308a0`), matches the
release `SHA256SUMS`. Not verified on a device or emulator.

**`v1.14.4-lx.31`** — the same base, upstream `stable` v1.14.4 plus 9 commits
(SPEC 154: DNS transport setup no longer blocks the TUN packet loop,
OpenVPN / OpenConnect reopen UDP sockets when the tunnel addresses change,
OpenConnect GPST / AnyConnect CSD / F5 fixes, naiveproxy v154.0.8037.49-2).
**TrustTunnel in the AAR**: `cmd/internal/build_libbox/main.go` adds
`with_trusttunnel` to `sharedTags` (main and legacy AAR), so `type: trusttunnel`
is no longer rejected with “not included in this build” on Android;
`kCoreBuildTags` gained `with_trusttunnel` (LxBox task 717 — nodes from `tt://`
links now reach a core that runs them). **SPEC 152**: `masque`, `trusttunnel`,
`hysteria2` and `tuic` dial their session underlay as an internal connection,
so a `detour` on a selector follows a new selection instead of staying on the
old node until the session dies (unit-tested only in the core). **SPEC 153**
(issue #64): new root key `lx.awg_masquerade` — `"direct"` (default, absent =
direct) sends the AWG masquerade burst (`ip=quic`, `i1`…) only when the
endpoint dials on the device's own socket, through a `detour` a single
handshake initiation goes out without the burst; `"all"` — the burst on every
path, as before. `lx.quic_sniff_decoy` now also covers the AWG burst. LxBox
wrote no `lx.awg_masquerade` on lx.31; the setting came with lx.32 (below). Java surface lx.30 →
lx.31 (`javap -p` over all 270 classes of both `classes.jar`, 3903 lines each):
identical. `strings` of `libbox.so` reports `1.14.4-lx.31`. AAR sha256
`d862d20c0bbbf6e9e26c3cdfffd3c2d972501a5b05240b1dbd6998dc38daae85` (the
release `SHA256SUMS`). Not verified on a device.

**`v1.14.4-lx.30`** — the stable release of the lx.30 line. **SPEC 151**
turns `lx.quic_sniff_decoy` into a mode: `off` / `detour` / `direct` / `all`
(`true` / `false` from rc.3 stay as aliases of `all` / `off`; absent = off).
`detour` decoys only dials carried by another outbound, `direct` only the
device's own socket, `all` both; the owner of the core warns that a DPI on the
user's own uplink may react to the extra byte. LxBox writes the string mode
from the template variable `quic_sniff_decoy` (enum, default `detour`, emitted
only for detour / direct / all, contract 1.1.152, task 709). The deprecated
aliases `route.lx_idle_*` are removed: a config with them does not start;
LxBox writes none (the sleep settings live in `lx.wg`). The release has no
`.upx.tar.gz` assets (rc.3 had them; LxBox uses only the AAR). Java surface
lx.30-rc.3 → lx.30 (`javap` over the full `classes.jar`): identical. Build tags
identical, `kCoreBuildTagsPin` moved with the pin, `strings` of `libbox.so`
reports `1.14.4-lx.30`. AAR sha256
`d2abd4f911c72e817b70bed4b7c08f760e83c7bf573ae9dc7261bd5282fd2532` (the
release `SHA256SUMS`). Not verified on a device.

**`v1.14.4-lx.30-rc.3`** — the same base, prerelease. **SPEC 151**
(QUIC sniff decoy): root-block key `lx.quic_sniff_decoy` (bool; absent = off).
When true the core sends one `0x00` byte on every fresh QUIC dial of `masque`
(HTTP/3), `hysteria2` and `tuic` ahead of the first Initial, so a relay that
sniffs UDP (Xray `sniffing` + `destOverride: quic` without `routeOnly`) drops
QUIC sniffing for the flow and does not rewrite the destination by SNI;
servers discard the byte. LxBox writes it from the template variable
`quic_sniff_decoy` (default on, contract 1.1.151, task 709). Java surface
lx.30-rc.2 → lx.30-rc.3 (`javap` over the full `classes.jar`): identical. Build
tags identical, `kCoreBuildTagsPin` moved with the pin, `strings` of
`libbox.so` reports `1.14.4-lx.30-rc.3`. AAR sha256
`5ed86589a343a98e38c3893d2af938d54fb894395538506c0714dc50148d7097` (the
release `SHA256SUMS`). Not verified on a device.

**`v1.14.4-lx.30-rc.2`** — the same base, prerelease. **SPEC 149 §4**
(LxBox task 707, iteration 4): endpoint option `disable_taildrop` (bool;
absent or false — as upstream). When true the peer API `/v0/put/` (PUT and
the resume GET) answers 403 "Taildrop is disabled on this node",
`SendTaildropFiles` fails with FailedPrecondition, the status reports
`canShareFiles = false` and every peer `canReceiveFiles = false`; files
already in `taildrop_directory` stay in the inbox. It does not toggle live —
reload only. `TaildropFile.senderID` (stable node ID; kept in memory like
`senderName`, both empty for files found on disk after a core restart).
Java surface lx.30-rc.1 → lx.30-rc.2 (`javap` over the full `classes.jar`):
two additions — `TaildropFile.getSenderID()`/`setSenderID(String)`. Build
tags identical, `kCoreBuildTagsPin` moved with the pin, `strings` of
`libbox.so` reports `1.14.4-lx.30-rc.2`. AAR sha256
`e393a5e9f9e031c74732dbd060a6415f09c2804d566cd37bce66067585bdef8b` (the
release `SHA256SUMS`). Not verified on a device.

**`v1.14.4-lx.29`** — the same base (upstream `v1.14.4`, drift 0, Go
1.26.10), stable without an rc line, one change. **SPEC 148** (issue
sing-box-lx#62, LxBox task 705): with `SetupOptions.OomMemoryLimitHeap` set
the memory limit is compared with the memory of the Go runtime
(`runtime/metrics` total − released) instead of the process RSS, and the
free-memory watch stays on in that mode. LxBox sets the flag: the core shares
its process with Flutter, and RSS there is dominated by code pages and the UI
(a field device: RSS 461 MB, Go runtime 42 MB). `StatusMessage.MemoryRuntime`
carries the same figure next to `Memory` (still RSS); the app shows it as
"Core memory" in Statistics → Memory. Java surface lx.28 → lx.29 (`javap`
over the full `classes.jar`, 270 classes): additions only —
`SetupOptions.get/setOomMemoryLimitHeap` and
`StatusMessage.get/setMemoryRuntime`. Build tags identical (the `-tags=` line
of `libbox.so`), `kCoreBuildTagsPin` moved with the pin, `strings` of
`libbox.so` reports `1.14.4-lx.29`. AAR sha256
`46559e7589f452640519468265002a019aaf3f3e26d3db4acf9daea29529e45b` (the
release `SHA256SUMS`).

**`v1.14.4-lx.28`** — the same base (upstream `v1.14.4`, drift 0, Go
1.26.10), stable without an rc line, two changes, both covered by unit tests
only. **SPEC 146**: stopping the core no longer hangs when a MASQUE node with
`detour` (WARP over vless+ws, for example) is being pinged or dialled at that
moment — the pending dial is cancelled. **SPEC 147** (issue sing-box-lx#61,
LxBox task 703): after a stop that did hang, the next start takes `cache.db`
over from the previous instance instead of failing with `initialize
cache-file: timeout`, keeping group selection, FakeIP assignments and the
rule-set cache; the LxBox retry of task 703 stays as a fallback. Only
`protocol/masque` and `experimental/cachefile` changed; `experimental/libbox`,
`build_libbox` and the proto are identical to lx.27, so the Java surface and
build tags are unchanged; `kCoreBuildTagsPin` moved with the pin. AAR sha256
`64cc7601945ff6323cd501c721bebc32b90852beb58ae8794abe87c97d988a32` (the release `SHA256SUMS`).

**`v1.14.4-lx.27`** — the same base (upstream `v1.14.4`, drift 0, Go
1.26.10), stable without an rc line, one change. **SPEC 145** (LxBox task
613): `device.Down()` (the SPEC 106 toggle, idle sleep, network pause)
destroys the WG session keys but kept the last handshake time and rx/tx, so
after the next `Up` a peer showed the destroyed session as live. A session now
starts at every `Up` after a `Down`: `lastHandshakeUnix` reports the current
session only (`0` until its first handshake), `rxBytes`/`txBytes` stay device
totals, and the new `sessionRxBytes`/`sessionTxBytes` count from the session
start. The node card shows the session bytes, and the “no response” rule
counts them. Java surface lx.26 → lx.27 (`javap` over the full
`classes.jar`): additions only — `PeerStatus.get/setSessionRxBytes` and
`get/setSessionTxBytes`. Build tags identical (the `-tags=` line of
`libbox.so`), `kCoreBuildTagsPin` moved with the pin, `strings` of `libbox.so`
reports `1.14.4-lx.27`. AAR sha256
`1156fe407619f7f154121196bbc9a21384899990f6a7d0f70c9ef937db1b86e3` (the
release `SHA256SUMS`).

**`v1.14.4-lx.26`** — the same base (upstream `v1.14.4`, drift 0, Go
1.26.10), stable without an rc line, two changes. **SPEC 143** (issue
sing-box-lx#60, LxBox task 699): a DNS `group` takes an optional `hosts` key —
tags of `hosts`-type servers asked before the members, in key order; a name
they know is answered at once (an IPv4-only entry gives an empty answer to
AAAA, the query does not reach the network), any other name or query type goes
to `servers` by the group's mode. `hosts`/`fakeip` inside `servers` stay a start
error; in `hosts` only `hosts`-type tags, no duplicates, not the group itself,
not one of its `servers`. lx.25 and older reject the key as an unknown field —
the build drops it below this version (`coreSupportsDnsGroupHosts`). **SPEC
144**: MTU alignment (`mtu_align`) — only IP tunnels and groups carry a
capacity upwards, any other node is a boundary (a vless member on a WG no
longer clamps a tunnel above the group); tunnels carrying IPv6 are never
aligned below 1280; AWG `s4` padding counts in the WG overhead.
`experimental/libbox` and `cmd/internal/build_libbox` are unchanged since lx.25
(`git diff` empty), so the Java surface and the build tags are those of lx.25;
`javap` was not rerun. `kCoreBuildTagsPin` moved with the pin. AAR
sha256 `bcd0e8a935a11b39239f4945ae254ba6b7571919583615954d02691ba34366cc`
(the release `SHA256SUMS`).

**`v1.14.3-lx.24-rc.1`** — one change that reaches the app: **SPEC 139**
release 1, `CommandClient.startConnectionTest` — an active connection test
through the whole core pipeline on behalf of a source, streamed as a stage
tree (Leadaxe/sing-box-lx#59; the app's Diagnostics → URL Check, task 687).
Plus a `urltest` `selectedOutbound` data-race hotfix. The base stays sing-box
v1.14.3 (`upstream/stable` drift of 66 commits to v1.14.4 deferred by the core
to the sync before stable `lx.24`); toolchain, dependencies and build tags
(`build_libbox/main.go`) unchanged from lx.23, `kCoreBuildTagsPin` moved with
the pin. No new config keys, no contract changes. Java surface lx.23 → lx.24-rc.1:
additive only — 258 → 270 classes, 3583 → 3753 javap lines; added the
`ConnectionTest*` classes (request builder, stage, finding, result, session,
handler, iterators), `CommandClient.startConnectionTest`,
`Libbox.newConnectionTestRequest` and the `ConnectionTestDepth*` /
`ConnectionTestStage*` / `ConnectionTestFinding*` constants; nothing removed.
AAR sha256 `6d422f54170ec7635096262e8ac73652fcf48521ec83c55bf79caaa418a48bc2`
(checked against the release `SHA256SUMS`). ⚠️ rc: the core's notes ask for a
field run of SPEC 139 on devices before stable `lx.24`.

**`v1.14.3-lx.23`** — two releases, four changes that reach the app. lx.22:
**SPEC 136** runs the first `ReferenceManager.update()` off the start path —
start no longer waits 10–16 s for a mux handshake held by the `PostStart` URL
test (seen on Android, two `vless` + ws + `multiplex` nodes); **SPEC 137** —
masque `vhttp: auto` no longer leaves a drain goroutine that pins the previous
core instance after every in-process reload (Stop/Start, profile switch),
affected since `v1.14.0-lx.27`; **SPEC 135** (`lxd` hooks) is daemon-only.
lx.23: **SPEC 030** restores the shutdown pre-pass as an explicit
`QuiesceForShutdown` walk over WG/AWG endpoints — since `v1.14.0-lx.37` it
closed no socket and every `Endpoint.Close` waited out its receive worker one
by one. This is the main hypothesis of task 668 (a stop hanging in
`closeService` → `instance.Close()` with WG/AWG/WARP in the config,
Leadaxe/sing-box-lx#50); not confirmed on a device. The same release adds a
close watchdog: a close not returned after 20 s writes the goroutine dump to
the core log at `Warn` (`goroutine dump [i/M]`, `not returned yet: [...]`).
On Android it reaches the app only through `writeDebugMessage` (core logs
enabled and a subscribed sink); task 668's own watchdog (pprof dump after 5 s
into the support pack) stays the primary source. **SPEC 138** — the
`round_robin` pick skips a slot whose node failed its last probe; liveness is
the node's shared URL test history, so a manual ping through the running core
(`CommandClient.urlTest`) that fails also takes the node out of the rotation
until the next pool check. No new config keys, no contract changes. Base
sing-box v1.14.3, `go.mod` and `build_libbox` unchanged from lx.21, build tags
unchanged. Java surface lx.21 → lx.23: identical (javap over all 258 classes
of both `classes.jar`, 3583 lines each, empty diff; the `classes.jar` files
are byte-identical, sha256 `931ef311…`). AAR sha256
`d7be8b1297f68ad8bad47e5eb766f59501100b1e9377de403d9c53cd364ecef1` (checked
against the release `SHA256SUMS`).

**SPEC 098** moves every global knob of the fork into a root **`lx`** block,
grouped by subsystem. The three idle keys keep their SPEC 020 semantics and
their values; only their place in the config changed:

| Old key | New key |
|---|---|
| `route.lx_idle_suspend` | `lx.wg.idle_suspend` |
| `route.lx_idle_suspend_reachable` | `lx.wg.idle_suspend_reachable` |
| `route.lx_idle_teardown` | `lx.wg.idle_teardown` |

The old names are accepted for **one release** with a WARN per key
(`route.lx_idle_suspend is deprecated, use lx.wg.idle_suspend`). The same key in
both places with the **same** value warns too; with **different** values the core
does not start (`route.lx_idle_suspend conflicts with lx.wg.idle_suspend`).
LxBox emits only the new names since §535 — writing both would mean a WARN on
every start. `GetRunningConfig` (SPEC 037) returns the canonical form, so a
config that arrived with the old keys shows up as `lx.wg.*`.
`lx.naive` is reserved for SPEC 096 and is rejected like any unknown key until
then.

**SPEC 097** adds lazy build and a build budget for WG/AWG endpoints:
`lx.wg.lazy_build` (bool — endpoints start torn down, the device is built on the
first dial; requires `idle_suspend`), `lx.wg.build_max` (int, `0` = no cap) and
`lx.wg.build_overflow` (`wait` \| `build`). **LxBox writes `lazy_build: true`
and `build_max` together with `idle_suspend`** (§536, settings since §542; template variables since §709:
`wg_lazy_build`, default `true`, and `wg_build_max`, default `5`, VPN Settings →
Core → WireGuard; `0` is written as `0`, which the core reads as
no cap). With lazy build switched off neither key is written: the core would
accept `build_max` alone, but the UI greys the limit out with the toggle, so a
greyed-out value must not act. An empty idle threshold means no `lx` block at
all, so none of them are written either. `build_overflow` stays unwritten — the core default `wait`
is what we want. The same layer exposes the state
of each endpoint through `GetOutbounds`: `endpointState`
(`never_built` / `building` / `up` / `asleep` / `torn_down` / `down`) and
`idleSinceSeconds`. "Not built" is a state, not an error — §535 shows it as
*Node not built yet* / *Node asleep* rather than a timeout.

**SPEC 101** stops the AWG log being drowned in
`failed to send handshake initiation: disabled UDP GSO` (LxBox #95): the message
belongs to a normal path and no longer reports as an error. Connectivity was
never affected, only log readability.

**SPEC 102** is the upstream sync to sing-box `v1.14.2`. The part that shows on
the device: the network state is reset only on a **real** interface change, not
on every system notification (`route/network.go` rewritten), so a Wi-Fi ↔ mobile
switch costs the tunnel far less. Also hysteria2 realm and a `resolved` D-Bus
service.

`lx.masque.idle_timeout` is a new global default for masque outbounds without
their own `idle_timeout`; a node's own key wins, including an explicit `"0"`.
MASQUE idle stays **off** by default, and LxBox does not write the global key;
a WARP MASQUE node carries `idle_timeout` only when the wizard's field is filled
(empty = the key is omitted = never suspended).

Every `lx.wg` key acts **only** in builds with `with_lx_idle_suspend` (the mobile
AAR) — see gotcha 1.

The Java surface is **additive**: 253 classes in both versions with identical
name lists, 3494 → 3498 signature lines, and the whole diff is four accessors on
`io.nekohasekai.libbox.OutboundGroupItem` (`getEndpointState`/`setEndpointState`,
`getIdleSinceSeconds`/`setIdleSinceSeconds`). Nothing removed, nothing changed.
**LxBox depends on this pin for §535**: the config emits `lx.wg.*`, which an
older core rejects as an unknown key — and an unknown key takes the *whole*
config down, so rolling the core back below `v1.14.2-lx.1` means reverting the
emit to `route.lx_idle_*` first.

Below, the layers this pin contains:

**SPEC 095** is an upstream sync: sing-box `v1.14.1` plus 34 commits of `stable`,
zero drift at the cut. The part that shows on the device is the initial handshake
of a WireGuard/AWG peer given by a domain name — it now completes on the first
attempt. Before, the first attempt was lost, the core logged `handshake did not
complete after 5 seconds, retrying`, and switching to such a node cost 5.4–5.7 s.
The fix needs the wireguard-go fork re-based onto v0.0.7, and the sing-tun fork
moves to the upstream pin with it; all fork patches (AWG, batch paths, the
`acceptLoop` self-heal) are carried over. Also in this layer: HTTP/2 error types
from `sing` now go through the upstream `baderror.WrapH2` mapping in the v2ray
HTTP and gRPC-lite transports, so our own wrappers for those two are gone (XHTTP
keeps its own handling), plus upstream fixes for DNS timeouts under query
deduplication, temporary IPv6 address rotation, half-close through connection
wrappers, a read-loop spin on persistent errors, a crash on a corrupted cache
file and the OOM report on clean shutdown; `sing-mux` goes to v0.3.8.

**SPEC 099** stops Node diagnostics from killing the app on a `naive` node. With
the tunnel up, the diagnostics probe read the remote address of the connection
inside the tunnel; a Cronet connection has no address, so dereferencing that nil
took the whole core down — the process died at once, regardless of the memory
limit. Traffic through the node and `urltest` were never affected. Now the probe
returns status, body and elapsed time as for any other node, and `remoteAddr`
stays empty for `naive` — that is the expected value, not an error.

`option/` is untouched in both layers (`git diff v1.14.1-lx.9 v1.14.1-lx.10 --
option/` is empty), so the config schema, the wire formats, Clash API, gRPC/lxd
and the AAR tag sets are unchanged; Go 1.26.8. The Java surface gains exactly one
additive method from upstream — `Libbox.hasTunInbound(String)` (javap over all
253 classes of `classes.jar`: same class list, 3493 → 3494 signature lines, that
one line the whole diff). Nothing is removed or changed, so no app-side change is
needed to consume this core, and LxBox does not call the new method.
**LxBox depends on this pin for §526**: Diagnostics on a `naive` node is safe to
run. Rolling the core back below lx.10 brings back the crash and the lost five
seconds on domain-addressed WG/AWG peers.

**`v1.14.1-lx.9`** — lx.8 plus
one layer. **SPEC 094** (lx.9) stops the XMUX breaker from counting our own
teardown as a server failure. When LxBox switches a node, or the core retires an
xhttp session, it closes the http2/h1 response body itself; the read side of the
xhttp connection then surfaces that as `context.Canceled` or `net.ErrClosed`.
Until lx.9 the breaker treated those two as evidence the server had broken the
stream: it logged `ERROR connection download closed: http2: response body closed`
once per request and marked the XMUX session failing, so a perfectly healthy
node was evicted and rebuilt. lx.9 recognises a local cancellation at the
xhttp-conn boundary and neither logs nor counts it; a real remote break is still
reported exactly as before. Wire format, config schema, AAR tag sets and
submodules unchanged, Go 1.26.8, and the Java surface is identical to lx.8
(javap over all 253 classes of `classes.jar`, 3493 signature lines — diff empty).
**LxBox depends on this pin for §522**: the log of a working xhttp/REALITY node is
clean, and switching servers no longer costs an XMUX rebuild. Rolling the core
back below lx.9 brings the false `response body closed` errors back — they are
cosmetic plus one wasted session teardown, not a loss of connectivity. Upstream
issue: LxBox #148.

**`v1.14.1-lx.8`** — lx.7 plus
one layer. **SPEC 093** (lx.8) teaches the gRPC transport the Xray notation where
`service_name` starts with a `/` and is therefore a ready-made request path, not a
name: the core escapes such a value segment by segment, treats the last segment as
the stream name and drops a `|…` tail, so `/a/b/Tun` goes on the wire as
`/a/b/Tun`. Without a leading `/` nothing changes — the value is one escaped
segment and the core appends `/Tun` itself (`a/b` → `/a%2Fb/Tun`). Wire format
otherwise, config schema, AAR tag sets, Go toolchain and submodules unchanged; the
Java surface is identical to lx.7 (javap over all 253 classes of `classes.jar`,
3493 signature lines — diff empty).
**LxBox depends on this pin for §468**: the value of `transport.grpc.service_name`
reaches the core verbatim on both the URI and the JSON path, with no normalisation
of our own. This holds **only for lx.8 and newer** — rolling the core back below
lx.8 means restoring the §464 translation of the single-segment form
`/<service>/Tun` → `<service>`, because an older core escapes the whole value as
one segment and such a node answers 404.

**`v1.14.1-lx.7`** — lx.5 plus
two more layers; lx.6 was never pinned on its own, it is contained in lx.7.
**SPEC 091** (lx.6) tightens two validators. `tuic.udp_relay_mode` used to accept
any string at all: a typo such as `"fast"` went through silently and the node then
behaved as if the field had not been set. The core now answers
`unknown udp_relay_mode: fast (expected native or quic)` and fails the config.
The same commit validates the masque `uri` field, whose only allowed value is
`standard`. **SPEC 092** (lx.7) names the entry in initialization errors: where
the core used to say `initialize outbound[0]: invalid short_id` it now says
`initialize outbound[0] vless[proxy-de-1]: invalid short_id`, i.e. the type and
the tag next to the index. Six places carry it — DNS server, endpoint, inbound,
service, outbound and certificate provider. The errors raised *inside* the
constructors were left alone, and the libbox API surface did not move either.
This one came from a user request filed against LxBox on 18.09: the app shows the
core's error text verbatim, and a bare index into an internal config array tells
nobody with a fifty-node subscription which node broke. The wire format, the
config schema, the AAR tag sets, the Go toolchain and the submodules are all
unchanged; the Java surface is identical to lx.5 (javap over all 253 classes of
`classes.jar` — diff empty).
LxBox's own guard for `tuic.udp_relay_mode` (§459, contract §24.2 item 7.8) stays
in place: it rejects the garbage in the node form, before the core is ever
started, and reports it where the user can fix it.

**`v1.14.1-lx.5`** — a single
hotfix on top of lx.4. **SPEC 090**: a REALITY `short_id` longer than 16 hex
characters is now rejected with `invalid short_id` before decoding, on the client
(`common/tls/reality_client.go`) and on the server (`reality_server.go`) alike.
Until lx.5 the same input panicked with `index out of range`: `hex.Decode` wrote
into an `[8]byte` array without checking the input length first, so a node from a
subscription with an over-long `short_id` took the process down instead of
failing the config. Found by the contract's DRIFT inventory (TASKS_LXBOX §24.4 г)
and handed to the core agent on 18.09. The wire format, the config schema, the
AAR tag sets, the Go toolchain and the submodules are all unchanged, and the
libbox API did not move: the Java surface is identical to lx.4 (javap over all
253 classes of `classes.jar` — diff empty).
LxBox's own guard from §343 (drop a `short_id` over 16 hex characters instead of
trimming it) stays where it is — it is UX protection at the edge, and with lx.5
the core behind it answers with an error rather than a panic.

**`v1.14.1-lx.4`** — two
REALITY changes on top of lx.3. **SPEC 088**: `tls.fragment` and
`tls.record_fragment` now apply to REALITY too. Until lx.4 the REALITY client
built its handshake on the bare socket and silently skipped both, including the
automatic `record_fragment` the core turns on under a `detour` — so the global
fragmentation toggle looked enabled and did nothing on exactly the nodes that
need it most. Nothing changed on the app side: the `applyTlsFragment` post-step
(`post_steps/tls_transforms.dart`) never excluded REALITY nodes, so the toggle
simply started taking effect on them. That broke REALITY servers that refuse a
ClientHello split across records, so since task 627 the post-step skips nodes
with `tls.reality.enabled` ([627](spec/tasks/627-reality-no-global-fragment.md)); task 665 reverted that: REALITY inherits fragmentation like any node, and a server that refuses a split ClientHello is set to Off on the node or its source ([665](spec/tasks/665-tls-fragment-inherits-everywhere-reality-too.md)). **SPEC 089**: a per-node
`tls.reality.key_share` — `hybrid` demands the `X25519MLKEM768` key share,
`classical` strips it out of `key_share` and `supported_groups`, absent means
whatever the fingerprint carries. The wire format, the AAR tag sets and the Go
toolchain are unchanged; the Java surface is identical to lx.3 (javap over all
253 classes of `classes.jar` — diff empty).
**LxBox depends on this pin for §457**: the app emits `tls.reality.key_share`
without a core-version gate (LxBox has one core, pinned here). Rolling the core
back below lx.4 means the core rejects `key_share` as an unknown field and takes
the whole config down — the emit would have to be closed again, exactly like
§451's fingerprint set below.

**`v1.14.1-lx.3`** — the
base moves to sing-box `v1.14.1`, and a **fourth fork submodule** appears:
`submodules/utls` = `Leadaxe/utls-lx` (`metacubex/utls` v1.8.7 plus three
cherry-picks from `refraction-networking/utls`). It carries the `HelloFirefox_148`
and `HelloSafari_26_3` presets, which send the hybrid `X25519MLKEM768` key share
before X25519 — the thing an XTLS/REALITY server on Xray ≥ v26.9.8 demands.
Until now only the Chrome presets carried it, so nodes with `fp=firefox` (and
`fp=safari`) were silently forwarded to the camouflage site. On the fork's stand
against Xray v26.9.9 both now pass with 204; Xray v26.7.x and `fp=chrome` show no
regression (core SPEC 086 for firefox, lx.2; SPEC 087 for safari, lx.3). lx.3 also
stops a VLESS `encryption` handshake from hanging forever against a node that
accepts the connection and then goes silent (core SPEC 050 §2). Configuration,
the wire format and the tag sets are unchanged; the Java surface is identical to
lx.39 (javap diff of `PlatformInterface`, `CommandClient`, `Libbox` — empty).
**LxBox depends on this pin for §451**: `firefox` and `safari` no longer raise
`reality_fp_not_chrome` (`kRealityHybridFingerprints`), which holds only on lx.3
and newer — rolling the core back means narrowing that set again.

**`v1.14.0-lx.39`** —
lx.38 plus the SPEC 085 hotfix: UDP through a SOCKS5 proxy whose UDP ASSOCIATE
reply carries `BND.ADDR` `0.0.0.0`/`::` was dialed at the local system, so UDP
died silently while TCP worked; the relay address is now replaced by the proxy
server address, as Xray does (report of 2026-09-14). The Java surface is
identical to lx.38 (full `javap` diff of `io.nekohasekai.libbox.*` — empty).
Since lx.38 the AAR carries **`with_tailscale`** plus the eleven `ts_omit_*` trims
(§435, contract ## 13, owner decision 2026-09-14): the `tailscale` endpoint
and the `tailscale` DNS server type are compiled in. `ts_omit_taildrop` is a
no-op: sing-box has its own Taildrop (`protocol/tailscale/taildrop.go`, the
peerapi `/v0/put/` handler) that the tag does not cut, so Taildrop is in the
AAR (measured 2026-11-02: `.so` size and `classes.jar` identical with and
without the tag; feature 032). `ts_omit_ssh` does not cut sing-box's own SSH
server (`protocol/tailscale/tailssh`) either. Measured on the fork side
(M1 Pro, go1.26.6, NDK r28c): the AAR build time did not grow (the Tailscale
code was already compiled through `tailssh` under `with_gvisor`; the tag adds
only `tsnet` and the sing-box glue) and the AAR grew by 2.58 MB (116.8 →
119.4 MB; arm64 `libbox.so` +1.96 MB). lx.38 also merges the SPEC 084 hotfix
(an ABBA deadlock of nested selectors, fork issue #20). The Java surface is
unchanged from lx.36 (javap-diff of `PlatformInterface`, `CommandClient`,
`CommandClientHandler`, `BoxService`, `Libbox` — identical). The upstream
base is lx.37's: `upstream/stable` b7eb49bb8 (v1.14.0 + 33), submodules
wireguard-go v0.0.6 / sing-tun v0.9.3. LxBox gates a Tailscale node on this
version through the build-tag mirror (`with_tailscale` in `kCoreBuildTags`,
`core_chain_capability.dart`; the registry node gate, contract §56): on an older core the node is skipped at
build with `tailscale_core_unsupported`.

**`v1.14.0-lx.36`** — two hotfixes on the same upstream base as lx.34 (sing-box
1.14.0 + 16 post-release commits); nothing in the configuration or on the wire
changes.

- **lx.36 — REALITY against Xray-core ≥ v26.9.8 (core SPEC 083).** The REALITY
  server now requires the post-quantum `X25519MLKEM768` key share in the
  ClientHello, placed before the optional `X25519`, and silently forwards
  anything else to the camouflage site — the core logged
  `reality verification failed` on every such node. The core used to strip
  that key share itself (a leftover from uTLS 1.7.2); it no longer does, and
  the authentication key follows the server's choice (`Ecdhe`, else
  `MlkemEcdhe`). Servers before v26.9.8 are unaffected (verified against
  v26.7.11 and v26.7.28). Only the `chrome` fingerprint family carries the
  key share; LxBox warns on a REALITY node with any other explicit fingerprint
  and suggests `chrome`, but the node's fingerprint goes into the config as is
  (§444; 2.23.2 substituted `chrome` at build time).
- **lx.35 — 100 % CPU until restart with XHTTP behind a CDN that resets
  streams (core SPEC 082, fork issue #14).** The stream-reset error left the
  transport conn with the HTTP/2 library's own error type; any HTTP/2 client
  running *through* that outbound (DoH with `detour`, rule-set
  `download_detour`, a chained outbound) mistook it for its own stream error
  and spun in its read loop. The type no longer leaves XHTTP, HTTP and
  gRPC-lite conns; log text and configs are unchanged.

Java surface: unchanged from lx.34 (both are Go-only fixes under
`common/tls` and the transports).

Device-verified on the `LxBox_test` AVD against a local Xray v26.9.9
(`dest = www.apple.com`): with lx.34 both test nodes failed with
`reality verification failed`; with lx.36 both carry Vision traffic, and a
node imported with `fp=firefox` reaches the core as `chrome`.

**`v1.14.0-lx.34` — the upstream 1.14.0 stable base**: the fork rebases from the mid-August 1.14
beta line onto released sing-box 1.14.0 plus 16 post-release commits. Nothing
in the configuration or on the wire changes; the fork's own layer (AmneziaWG,
XHTTP, MASQUE, DNS groups, chains, sniffers, lxd, the command protocol) is
untouched. What LxBox sees:

- A **URL test can no longer hang** on a node that accepts the connection and
  never answers — every probe runs under its own 15 s deadline in a separate
  goroutine, so one stuck node no longer blocks the whole run.
- A **manual URL test now always tests every node** of a group (upstream moved
  `URLTest` to `force` semantics), regardless of how fresh the history is; the
  periodic ticker keeps the lazy, pool-bounded check. Nested urltest/selector
  groups are probed recursively instead of contributing only their current node.
- **DNS**: resolver-discovery queries (`_dns.resolver.arpa` and any `_dns.*`
  SVCB) are answered with an empty NOERROR instead of being forwarded, so a
  browser cannot learn an upstream DoH endpoint and go around the tunnel;
  inverted DNS rules whose address filters come from a rule set match again
  (broken since 1.12.22); fakeip UDP replies map back to the right address.
- **Network**: interface-change callbacks run in the background with the
  previous update cancelled, so a Wi-Fi ↔ cellular switch no longer blocks the
  monitor; the double interface bind of UDP sockets under auto-detect is gone.
- **System stack** (sing-tun on the upstream tip): TCP NAT keeps a separate
  port table per address family, no panic on a TCP packet of an unconfigured
  family, and the gVisor stack drops its excessive TCP keepalive traffic.
- **QUIC**: congestion control no longer reports "application limited" after an
  idle period, so long-lived TUIC and naive connections keep their throughput.

Java surface: **additive only** (javap over 253 classes, `lx.33` → `lx.34`) —
`InterfaceUpdateListener.updateNetworkPath(String)`,
`Libbox.promotePowerReportDraft()`, and on `SetupOptions` the pairs
`appVersion` / `appMarketingVersion` / `powerReportEnabled`. LxBox binds none of
it: `InterfaceUpdateListener` is only *consumed* here (`DefaultNetworkMonitor`
holds one the core hands over), never implemented, so the new abstract method
does not touch the build.

**`v1.14.0-lx.33` — AmneziaWG 3.0/3.1 (§421)**: the `wireguard` endpoint accepts
the AWG 3.x root keys — `header_protection_key`, `content_padding_addition`, the
ranged timings `rekey_after_time` / `rekey_timeout` / `reject_after_time` /
`keepalive_timeout` / `max_handshake_attempts` (a number or an `"N-M"` string),
`random_trailers`, `disable_cookies`, plus a ranged
`persistent_keepalive_interval` on a peer. `lx.32` was the first core with the
fields; `lx.33` fixes receiving data packets under `random_trailers`. A core up
to `lx.31` rejects a config with any of these keys as a whole, which is why the
pin and the parser moved in one commit. Field reference:
`sing-box-lx/docs-lx/protocols-transports.ru.md` §2.1, §2.7, §2.9, §2.10.

**`v1.14.0-lx.30` — SPEC 076/059 plus the XHTTP detour DNS fix**: DNS servers of type `udp`,
`tcp` and `tls` now work behind a `detour` through an XHTTP node. Every such
query used to die with `write request: context canceled`, which read as red
URL tests for `masque` and `wireguard` nodes probed by a *domain* URL (the same
node by IP URL was green) and as a dead system DNS over TUN while the tunnel
itself was alive. DoH through the same node kept working, because it has its
own HTTP client and no pool. Cause: the DNS transport pool cancels its dial
context right after `dial` returns — the standard `net.Dialer` contract — while
the XHTTP dial handed the connection up *before* the stream was raised and kept
watching that context. `auto` with REALITY resolves to `stream-one`, so a
default configuration was affected. `DialContext` for `stream-one`/`stream-up`
now returns only once the HTTP layer has accepted the request body.

Also in this window: the XHTTP xmux circuit breaker (a CDN resetting upload
streams used to pin the CPU at 100% until a core restart — 3 consecutive stream
failures now retire the connection, with a 100 ms→3 s backoff before a new
transport), `packet-up` uploads surviving a graceful `GOAWAY`, and a `stream-up`
pool leak. Before that, lx.28 brought MASQUE `vhttp: auto` **as the default**
(behind a TCP-only hop the tunnel self-rescues into h2 instead of hanging to the
dial deadline), per-position runtime chain toggles, and the XHTTP
`session_table` / `session_length` session-id form.

**This bump IS API-neutral for everything LxBox calls.** A `javap` sweep over
both release AARs (252 → 253 classes) shows **zero removals and zero signature
changes** — the diff is purely additive and confined to the kernel's own chain
RPC, which the client does not bind: `ChainPosition.getDisabled/setDisabled`,
a new `ChainToggleResult` class (`getWarmupError`), and two `CommandClient`
methods, `setChainPositionEnabled(String, int, boolean)` and
`getChainCloneConfig(String, int)`. `PlatformInterface` is untouched, so no new
no-throw stubs are needed. `kUtlsFingerprints`
(`app/lib/services/parser/utls_fingerprint.dart`) still mirrors the core's
`uTLSClientHelloID` switch one-for-one — re-checked against the tag, no change.

⚠️ The MASQUE legacy names (`network`, flat `sni` / `skip_cert_verify` /
`fragment*`) were announced for removal *in* `v1.14.0-lx.30` but are still
accepted there, with a deprecation warning. Irrelevant to us either way: per
§393 the client emits only the new set.

Client-side follow-ups this bump makes possible but does not deliver: the chain
toggle RPC has no binding (the app's chain/detour UI is config-level), and
`vhttp: auto` becoming the core default means an empty `vhttp` now means `auto`
rather than `h3`.

The previous pin was `v1.14.0-lx.28-rc.1`; `v1.14.0-lx.27-rc.4` before it —
**SPEC 072**, the detour freeze finished off: a failed XHTTP stream raise now
tears the upload pipe from the reading half (`fail()`), and requests of all
three modes ride a conn-scoped context instead of the dial context, so the
15-second dial deadline no longer kills a *live* stream. The field dump this
fixes was taken on lx.27-rc.2 — 38 minutes of freeze, all traffic dead
including direct, cured only by force-stop. SPEC 070/071 are absorbed into 072
as one owner; their mechanisms are unchanged under the old markers.

`rc.3` was skipped on purpose: `1.14.0-lx.27-rc.3-dev` had already shipped in
field test builds of the mac launcher, so the release took the next number to
keep field binaries from colliding with the tag.

**The lx.27-rc.4 bump was API-neutral.** A `javap` sweep over all **245** classes of both
AARs was byte-identical — 3363 lines, zero differences — so no wrapper or
call-site changes. (Beware the stale `classes.jar` that `libs/` keeps next to
the AAR: it can lag several cores behind and diffing against it invents
removals that are not there. Extract `classes.jar` from the actual release AAR
for both sides.)

⚠️ **The previous pin `v1.14.0-lx.27-rc.2` was NOT API-neutral**, unlike every
lx.2x bump before it.
`PlatformInterface` gained a new abstract method:

```java
public abstract void cancelNotification(java.lang.String, int) throws java.lang.Exception;
```

An unimplemented abstract method is a **compile error**, not a silent
degradation — so the wrapper must grow a default. Ours did:
`PlatformInterfaceWrapper.cancelNotification` is a no-op default (a probe
session posts no notifications), `BoxVpnService` forwards to
`BoxService.cancelNotification`, and that one calls `nm.cancel(typeID)` — the
same id `sendNotification` passes to `nm.notify`. The `identifier` argument is
the channel id; on Android it takes no part in addressing.

Everything else in the diff is **purely additive** — 17 new Taildrop classes
from upstream beta.15, `Libbox.TaildropChunkSize`, `NetworkInterface.gateway`,
and new fields on the status structs. A `javap` sweep over the 228 pre-existing
classes shows **zero removals**, so no existing call-site changes.

Earlier in this line: a Windows-only WireGuard bind fix (SPEC 069, lx.27-rc.1;
a v6 bind failure no longer kills the live v4 socket), and before it the final
name of the `masque` key (`vhttp`) plus the urltest group's mode in the API
(lx.25-rc.5). The client side of that is §393.

**`transport` → `vhttp` (SPEC 062).** The name from rc.4 was removed **with no
alias**: for vless/trojan/vmess `transport` is the V2Ray transport key, and it is
an object (`{"type":"ws"}`), not a string. One name with two meanings and two
types is exactly the confusion SPEC 062 removes. The interim name lived through a
single prerelease; the client does not support it at all (it never went out — see
§393).

`network` remains deprecated until `v1.14.0-lx.30`, as announced in rc.4.

**`Group.mode` (SPEC 019)** — the mode of a urltest group: `least_test` (an
ordinary urltest, with the node in `selected`) | `round_robin` (balancing, with
the state in `GetPool`) | empty (not a urltest). Promised “in any build”, unlike
`GetPool`, which sits behind the `with_lx_command` tag.

⚠️ **The Android AAR still does NOT have this field, re-checked on
`v1.14.0-lx.30`** (`javap io.nekohasekai.libbox.OutboundGroup` — no `getMode()`;
originally observed up to and including lx.27-rc.2). `javap io.nekohasekai.libbox.OutboundGroup` shows no `getMode()`
in either build. Through lx.27-rc.1 the whole Java surface diffed clean against
lx.25-rc.5 (`javap` over all 228 classes — identical; `classes.jar` itself
hashes differently, `23b2eb27…` → `c9cc31f7…`, so compare the API, not the
jar); rc.2 adds the surface listed above but still not `getMode()`. The native
part *is* built from the pinned tag (`strings libbox.so` → the pinned version, and the
`least_test` / `round_robin` strings are present) — so the Go code is there, but
the gomobile binding for `OutboundGroup` has not been regenerated. This does not
affect §393 (`vhttp` is config parsing, not a Java surface), but anyone who wants
`mode` has to wait for a core build that regenerates the binding.

**First run of a `round_robin` pool.** At start the core seeds the pool
without tests and then tests only pool members (`pool_tolerance: 0`); a manual
URLTest of the group tests every member and rebuilds the pool
(`sing-box-lx/docs/configuration/outbound/urltest.md`, section `balancer`).
So LxBox does not force a group URLTest of such a group after a mass ping
(§677).

**The `masque` schema (introduced in rc.4).** The HTTP version moved from
`network` to `vhttp`, and the TLS options moved from the flat root into a nested
`tls{}` (`sni` → `tls.server_name`, `skip_cert_verify` → `tls.insecure`, and
`fragment` / `record_fragment` / `fragment_fallback_delay` under `tls`). The
remaining fields (`server`, `server_port`, `profile`, `private_key`,
`public_key`, `ip`, `ipv6`, `uri`, `mtu`, `idle_timeout`, `keep_alive_period`,
`network_list`) are unchanged. The old names are accepted until
**`v1.14.0-lx.30`**, and every such outbound prints one warning to the log.

⚠️ The same field given under both the old and the new name **with different
values** is fatal at startup (the error names both fields). Identical values are
not treated as a conflict. Hence the client rule in §393: emit only the new set of
names, never both at once; legacy lives strictly on the input side (the URI parser
and the JSON import).

The new field `tls.disable_sni` produces a ClientHello with no SNI. An empty `sni`
did NOT do that — it was replaced by the profile's default.

The core now **warns** (it used to stay silent) about fields unsupported for
masque: `tls.alpn`, `tls.ech`, `tls.reality`, `tls.kernel_*`, and about
fragmentation when `vhttp: h3`.

**The default SNI changed:** `consumer-masque.cloudflareclient.com` →
`www.cloudflare.com`. This affects configs with NO explicit SNI; an explicit value
still wins. The reason (core measurements on two independent Russian networks):
with the previous name the h3 tunnel to the endpoint does not come up. The name is
not critical for authentication — the endpoint is verified by pinning its ECDSA
key.

⚠️ This diverges from `assets/warp_endpoints.json`, where `recommended_sni` is
`consumer-masque.cloudflareclient.com` (commit 9d5629ba) — exactly the name the
core found non-working on h3. Revisiting that recommendation was split out of
§393.

Diagnostics: `masque: CONNECT-IP timed out` instead of a wall of
`http3: parsing frame failed` when the endpoint accepted QUIC but never answered
CONNECT-IP. The original cause is preserved in the error chain.

The previous pin — **`v1.14.0-lx.25-rc.4`** — carried the same config schema under
the name `transport` (removed in rc.5) plus the default SNI change. Its Java
surface equals rc.3.

Before that — **`v1.14.0-lx.25-rc.3`** — two changes on top of rc.1, both about
the TLS leg under `detour`.

**SPEC 060: `record_fragment` turns itself on when an outbound dials through a
`detour`.** The symptom: a chain like `MASQUE detour VLESS` hung for about 15
seconds and died with `tls handshake: EOF`, from which the cause cannot be
reconstructed. The cause is neither the core nor the SNI: the lower leg forwards
our ClientHello under its own name, and if the PMTU beyond that leg is smaller
than the ClientHello, the packet is lost silently — the ICMP “fragmentation
needed” never reaches the client. The threshold is purely about size (1488 B gets
through, 1502 B vanishes) and belongs to the path beyond the leg rather than to
the protocol: on other nodes the same bytes pass straight through. It reproduces
with bare `curl`, without sing-box. The mechanism already existed in the core
(`fragment` / `record_fragment`) — what was missing was the default. There is a
single injection point, `NewClientWithOptions`, before the engine is chosen, so
STD, uTLS and REALITY all get the same default.

⚠️ The default changes the behaviour of **any** outbound with a `detour`, not just
MASQUE chains. An explicit user choice always wins; `fragment: true` is not
upgraded by adding a record split. The cost is bounded by the handshake — only the
first TLS record is rewritten, and an established stream is untouched. The direct
path (with no `detour`) is unaffected.

**SPEC 021: MASQUE h2 moved onto the shared `common/tls`.** It used to be the only
outbound bypassing the shared layer: on h2 it drove TLS through a bare
`crypto/tls.Client` for the sake of pinning the endpoint's ECDSA key — and in
exchange it received nothing from the shared layer (including the new SPEC 060
default). Now h2 goes through the shared client and the pinning sits on top of it.
h3 is untouched: QUIC does not carry TLS over TCP.

The Java surface **did not change** — `classes.jar` is byte-identical to rc.1 (the
same SHA256), no `javap` diff is required and no client changes are needed.

⚠️ This is an **rc**: build the device run around detour configs in general rather
than around a single chain, and separately verify that an explicit
`fragment: true` is not upgraded. The tail of rc.1 (below) is also still open.

Before that — **`v1.14.0-lx.25-rc.1`** — **SPEC 058: `GetURLViaOutbound`**, a
diagnostic HTTP GET through a node addressed by tag, returning the response BODY.
It closes the class of questions `URLTestOutbound` cannot answer: not “is the node
alive” but “what can be seen through it” (the exit IP, geo, `warp=`). The active
selector does not switch, so live connections stay intact. The consumer is §392
(the Diagnostics tab on the node screen).

The Java surface **did change**: `+GetURLResult`, `+HTTPHeaders`,
`CommandClient.getURLViaOutbound(String,String,int,int,HTTPHeaders)`.
⚠️ GOTCHA: the getters on `GetURLResult` carry **no `get` prefix** — `content()`,
`status()`, `truncated()`, `contentType()`, `remoteAddr()`, `elapsedMs()` (unlike
`URLTestOutboundResult.getDelay()`): gomobile strips the prefix when the Go field
name does not start with `Get`. The binding calls exactly those short forms.

The call contract (details in kernel SPEC 058): GET only; `maxBytes` 0 → 256 KiB
with a 1 MiB ceiling, and truncation is flagged as `Truncated`; **a non-2xx is a
result, not an error** (403 and 429 arrive with a body); `RemoteAddr` is the
address from inside the tunnel, NOT the node's exit IP (the body carries that);
`ElapsedMs` is not written into the urltest history. A probe is real traffic and
wakes sleeping WG, so it happens only on an explicit user action — background
sweeps over the list are forbidden on the client side.

⚠️ This is an **rc**: the field check from a device (`cdn-cgi/trace` through a WG
endpoint and through a vless outbound; HTTPS without custom roots) is not closed
in the core's criteria.

Before that — **`v1.14.0-lx.24-rc.2`** (v2.20.7) — catching up with upstream and a
toolchain change, with no changes to the lx-layer code. The branch sits on top of
`upstream/testing` again (base `v1.14.0-beta.9`): out of 19 new upstream commits
the notable ones are that the local transport's DNS caches are partitioned by
interface signature (a network change no longer serves someone else's cache); the
WireGuard handshake resolves **every** address of a domain peer and races them
(`SetEndpointResolver`); hijacked DNS gained process info; plus fixes to reset
network, FakeIP async-save, the Android process finder, unbounded allocations on a
malicious SRS and the OOM stub. The build toolchain is go1.26.5, following
upstream (the SPEC 044 principle). The fork's submodules were rebased before the
core: sing-tun (with SPEC 040 on top) and wireguard-go (AWG2 plus SPEC 041 on top;
`SendHandshakeInitiation` = AWG padding/junk plus the upstream fan-out). The Java
surface did not change — `classes.jar` is byte-identical to lx.22 (the same
SHA256), so no `javap` diff is needed.

The intermediate `lx.23` and `lx.24-rc.1` are about the `lxd` daemon (desktop,
SPEC 056/057): they do not affect the Android build, which is why the pin jumps
from lx.22 straight to lx.24-rc.2.

⚠️ This is an **rc, not a stable**: the core's release notes require a device run
(tunnel, DNS, URL test, WG/AWG — several times) before lx.24 is promoted to
stable, because of the submodule rebase (runbook §1.4) and the toolchain change
(SPEC 044, the hy2/quic profile).

Before that — **`v1.14.0-lx.22`** (v2.20.6) — two changes. **SPEC 054**:
`least_test` reacts to failures of real dials — a penalty for a “the path is
dead” class of failure (a dial timeout, `EHOSTUNREACH` / `ENETUNREACH` /
`ETIMEDOUT`), one fallback dial through the best candidate (capped at two
attempts), and moving the group's selection on a successful fallback without
tearing down live connections. `ECONNREFUSED` / `ECONNRESET` and
`context.Canceled` carry no penalty. At three penalties on the leader an emergency
mode kicks in: ranking first by penalties, then by latency; a penalty is only
lifted by proof of life, and nothing resets on a timer; if everything is
penalised, probes are forced no more than once every two minutes and probe
skipping via `passive_check` is disabled for that period. There are no new timers
— deltas come from a timestamp, so it survives sleep and freezing. This is a
direct continuation of SPEC 052: that one produced a fast failure signal, but
nothing consumed it. **SPEC 053**: REALITY declares `minClientVer` 26.3.27 — Xray
since v26.7.11 requires a minimum client version by default and silently serves
the camouflage site instead of refusing when it does not match. The Java surface
did not change — 226 classes, a 0-line `javap` diff.

Before that — **`v1.14.0-lx.21`** (v2.20.5) — SPEC 052: a 15-second connect
deadline on netstack dials (the WG/AWG endpoint and the per-connection dials of
MASQUE, openvpn, openconnect and tailscale that share it). Until then this was the
only class of dial paths with no timeout: `C.TCPConnectTimeout` lives only in the
system `net.Dialer`, netstack paths bypass it structurally, and the only boundary
was gVisor's SYN backoff — 6 retransmits, about 127 s to an error, times N
addresses for a domain. The Java surface did not change. The pins before that were
`v1.14.0-lx.20` (promoting the branch to stable, with no code changes relative to
rc.8) and `v1.14.0-lx.20-rc.8` (v2.20.4).

On rc.8 — a technical release on top of rc.7 that changes no behaviour. It removed
two merge traps: twice in a row (235 commits, and 217 in rc.7) the same two files
broke in the same way, and the breakage is invisible when reviewing the merge. The
cause was not that upstream deleted something — it simply does not have that code;
what broke was the **shape** of our additions: both sat where both sides append,
and the merge glued them into something nobody wrote, without a conflict. The cure
is structural rather than a patch: the idle-suspend interfaces were moved into
their own file together with their import (the source file became byte-identical
to upstream, so there is nothing left to glue there), and the check when releasing
a sleeping endpoint was collapsed into a single call instead of a block next to
upstream's closing line (our difference inside the function is now one line, so a
future upstream change will collide with it loudly rather than swallow it
silently). The tree was checked for additions of the same shape — there are no
others.

The substance arrived in **`v1.14.0-lx.20-rc.7`** — the fork's base was moved onto
upstream `v1.14.0-beta.8`, 217 commits were carried over, and every dependency was
set to exactly the revision upstream expects. Of note for the client: a TUN
dispatcher deadlock, more stable URLTest results, a Tailscale state observer (the
upstream variant was taken — it does not block and survives a broken notification
bus, which ours did not), and updated gvisor/QUIC. The fork's features are all
present: the detour chain, the DNS query stream, the URLTest pool, idle-suspend,
AWG obfuscation and all eight extended client commands. The merge itself
introduced two defects, both caught before release: an upstream line under our
check in the path that releases a sleeping endpoint (a use-after-free — caught by
the idle-suspend regression test, not by the build) and a lost import of the sleep
interface (caught by the build).

⚠️ The order when bumping dependencies: **dependencies first, then the merge.** The
reverse order is what broke the rc.5 build (see below).

The Java surface did not change between rc.6 and rc.7: 226 classes in both, a
`javap` diff of **0 lines of difference**, and no client changes required.

Along the way the pin passed through **`rc.6`** (a fix for the startup crash
introduced by rc.5: the WireGuard component there had fallen 14 commits behind and
only 3 were taken — the ones the compiler complained about; among the remaining 11
were race fixes and a lock rework, i.e. a combination upstream never had. In rc.6
the component was taken whole and our changes laid on top), **`rc.5`** (two months
of upstream, 235 commits; OpenVPN/OpenConnect as connection types — no field
experience, SPEC 051), **`rc.4`** (SPEC 050: node checks got stuck forever against
a silent server and survived stopping the VPN, holding the entire node list — 2806
nodes from an already-unloaded subscription; the group waits for every check before
publishing, hence the empty ping column and the memory growth until the app was
shot) and **`rc.3`** (SPEC 047 — a crash on a network change while the tunnel was
starting: “reset network” was let through as soon as the core object existed, while
the tunnel was not yet assembled; SPEC 048 — a whole-process crash on a connection
to a dead node, where state was freed before the formal close and a late packet
landed in freed memory; SPEC 049 — the Go toolchain version is recorded in
`go.version`, and `go.mod` is no good for that: it holds the language floor 1.24,
on which every QUIC protocol fails).

The pin before those — **`v1.14.0-lx.20-rc.2`** (v2.19.3) — **SPEC 046**: hijacked
DNS queries moved off the tun stack's packet loop. Resolution used to happen right
in the loop, and calling the resolver blocks the caller for the duration of the
lookup — so a DNS server with a `detour` onto a black-hole node held the loop for
the entire DNS timeout, and NOTHING went through the tunnel (other DNS, ICMP, new
connections of any protocol). A background trickle of queries was enough to keep
the tunnel frozen almost continuously. Exchanges now happen outside the loop, with
a ceiling of 256 concurrent ones (beyond that they are dropped and the client
retries — normal for UDP). The bug is older than this release and lived in both tun
stacks. The Java surface did not change (a `javap` diff rc.1↔rc.2 of 0 lines) and
no client changes were needed.

On top of that came what had already arrived in **`v1.14.0-lx.20-rc.1`**: there
were no Go code changes on top of lx.19 there, only the build toolchain — all
twelve of the fork's build jobs are pinned to Go 1.25.x (upstream parity, SPEC
044), while the Android AAR moves **down** from 1.26.x to that same 1.25.x. The
defect threshold for vendor kernels is “>= 1.25”, and both versions (1.25.5 and
1.26.5) are device-verified, so this is a change within a verified range. `go.mod`
is untouched (it says `go 1.24.7`, which is a language floor rather than a
toolchain choice).

The pin before those — **`v1.14.0-lx.19-rc.3`** (v2.19.2) — three fixes on top of
lx.18: SPEC 041 v2 (the event-driven nudge `RebindStaleEndpoints`, consumed by
§340), SPEC 044 (an AAR built with Go 1.24 killed ALL quic-go outbounds on vendor
kernels — hysteria2/tuic/masque-h3; the fix is the Go 1.25 toolchain, §341) and
SPEC 045 (a nil panic on trojan/vless with `tls.enabled:false` during a URL test).

The pin before that — **`v1.14.0-lx.18`** (v2.19.1, §335) — VLESS `encryption`
(SPEC 032, feature VLESS_ENCRYPTION): the post-quantum layer
`mlkem768x25519plus` **inside** VLESS (it works instead of TLS — such nodes arrive
with `security=none`; not to be confused with REALITY). The field did not exist in
the core's schema before, so nodes carrying it were silently dead: the transport
came up (WS `101`, gRPC SETTINGS) and then the server tore the connection down
without a single line in the log. The client half is §335: the builder moves the
field from `vless://` links (the query) and Xray JSON (`users[0].encryption`) into
a flat field of the outbound next to `uuid`, emits it only when it is non-empty and
not `none`, and writes it back in `toUriVless` (otherwise it would be lost on a
round trip through §302 rules). Measured on a device: 12 genuine nodes came back to
life (ws 7/8, grpc 5/5), taking the subscription from 42 to 53 out of 76. The
libbox Java surface is unchanged — this is a config field, not an API. ⚠️ The flip
side is gotcha 2: a core older than lx.18 rejects a config with `encryption`
**entirely**, so bumping the pin and enabling the emit are one atomic step.

Along the way the pin passed through the stable **`v1.14.0-lx.17`** — the promotion
of the rc.1–rc.5 line plus XHTTP fixes that never shipped in an rc: SPEC 042 (the
`application/grpc` Content-Type on streaming requests — parity with Xray) and SPEC
043 (the root of the complaint “the subscription's XHTTP nodes are dead” —
`stream-one` sent a path without a trailing slash, the server returned 404 and the
connection hung until the timeout; `auto`+REALITY goes into `stream-one`, hence the
false trail “auto is broken”). Device-verified: the subscription's XHTTP nodes came
back. Both fixes are inside the core, with no client changes.

**The previous pin: `v1.14.0-lx.17-rc.5`** (v2.19.0) — two self-healing fixes on
top of rc.3 (rc.4, below) plus the 01.08 upstream sync in rc.5: naiveproxy v150, a
DNS rule race (a completed rule was blocked by one armed earlier), the WireGuard
system device not configuring the interface's DNS, a TLS fragment on Windows
without TCP estats, and a routing loop on darwin. None of them required client
changes.

**rc.4 / SPEC 041** (feature HOTFIXES) — WG/AWG endpoints heal themselves after
the device sleeps, instead of an eternal ERR until a manual reconnect. While the
phone sleeps the tunnel's UDP 5-tuple dies along the path (the NAT mapping expires
and/or the DPI flow record goes stale), and upstream wireguard-go retries the
handshake into that same dead socket forever — the same source port, the same dead
5-tuple. A reconnect “fixed” it purely by opening a new socket with a fresh
ephemeral port. Now the core does that: when a peer's handshake retry cycle is
exhausted (about 90 s of unanswered initiations — an existing give-up event that
only fires under demand for traffic), the bind is reopened once with a fresh port
and a new handshake starts immediately. For masquerade profiles the `i1` decoy
leaves with the first initiation of the new 5-tuple, reopening the flow on the DPI.
The debounce is one rebind per give-up cycle; an explicitly pinned `listen_port` is
preserved (self-healing by changing the port is then unavailable, by design); and
both bind schemes (direct and through a `detour`) are healed by the same mechanism.
In a healthy state, while asleep and after closing it costs nothing — no timers, no
goroutines, no traffic: on a sleeping device the rebind degenerates into a no-op and
does not conflict with idle-suspend (SPEC 020).

**rc.4 / SPEC 040** (feature HOTFIXES) — the system TCP stack no longer dies
permanently when its listener is killed out from under the core. With
`stack: "system"` every new TCP connection from the TUN is NAT-rewritten onto a
local forwarder listener. Its accept loop treated **any** `Accept` error as
terminal and exited silently — so when something else in the shared Android process
closed that listener's fd (a stray close on a reused descriptor number — the very
§047 failure of “the browser is dead, QUIC is alive”), the stack kept running and
kept rewriting every new SYN onto a dead port. The OS answered with an instant RST:
any application got `ECONNREFUSED` in about 16 ms until the VPN was restarted, while
UDP/QUIC/DNS stayed alive. Reproduction on a device: roughly once per 8–36 fast VPN
restarts, worse on a “dirty” process — which is why it went uncaught for months.
sing-tun is now a fork submodule (`submodules/sing-tun`, pinned to the exact
upstream revision from go.mod) with a single-file patch: an unexpected `Accept`
error is logged with its errno (which names the culprit), the listener is recreated
on the same address, the forwarder port is republished atomically, and the loop
keeps serving. A deliberate `System.Close()` still stays silent. The recovery
counter doubles as telemetry: if it ticks, the client-side trigger closing the fd is
still alive. Device-verified on 01.08.2026 (§329): two live occurrences, **errno =
`EINVAL`**.

**rc.2:** rotation of the report archive (SPEC 039 / feature HOTFIXES) — the
`files/oom_reports` and `files/crash_reports` directories were never cleaned, and
**575 directories / 427 MB accumulated over 19 days** on the device; now, before
writing a new report, the archive is trimmed to **32 directories and 64 MB**
(whichever hits first), deleting by mtime rather than by name (the collision
suffixes `-1`…`-1000` break lexicographic order). Plus **240 upstream commits**:
notable for the fork is that URLTest now *requires* history storage in the context
instead of silently creating it. **rc.3:** `Endpoint.Close()` returns the tun
device's close error again (the nil guard from SPEC 020 swallowed it and reported a
clean shutdown); the nil check stayed, only the error propagation changed. **The
javap diff rc.1 → rc.3: NO changes** — `PlatformInterface`, `CommandClient`,
`BoxService` and `Libbox` are identical, and the class set matches (226 in both
AARs). Device-verified on 30.07.2026 (CPH2411): a clean start, an empty
`last_start_error`, 0 errors or fatals in the logs, 54 live measurements.

Take care when bumping through rc.2: it carries 240 upstream commits, so a javap
diff is mandatory even when the release notes promise a “one-line fix” — and it has
to be checked against **your** pin, not against the previous rc. Both rc.4 fixes
live entirely inside the core (the wireguard-go bind and the sing-tun accept loop)
and do not touch the Java surface, so no client changes were needed.

**The previous pin: `v1.14.0-lx.17-rc.1`** — SPEC 038: `GetRunningConfig` returns a
`RunningConfig` object with a `content()` getter instead of a bare `String`. The
bare string **killed the core process on android/arm64 on every call**: gomobile
encodes a Go string as `nstring{void*, len}`, cgo puts it into a `__packed__`
frame, that loses 8-byte alignment, and assigning a slot holding a pointer goes
through `runtime.wbMove` → `bulkBarrierPreWrite` → `throw: unaligned arguments`.
That is not a panic but a fatal throw — the tunnel died with no chance. The defect
was introduced by SPEC 037 (GetRunningConfig; earlier notes called it “SPEC 036”,
a number later freed in the core and now meaning something else), so §311 was
inoperable both in rc.3 and in the stable `lx.16`; that is exactly how the core died
on 26.07 (found through the §316 channel). **The javap diff lx.16 → lx.17-rc.1:**
the only change is that `getRunningConfig()` returns `RunningConfig` instead of
`String`; `PlatformInterface`, `CommandClientHandler` and `Libbox` are unchanged.
The client change is that `BoxCommandClient.getRunningConfig()` calls `.content()`.
Device-verified on 27.07.2026 (CPH2411): 6 consecutive calls with a live tunnel →
200, the core alive, no new crashes.

**The previous pin: `v1.14.0-lx.16`** (stable) — SPEC 037:
`CommandClient.GetRunningConfig`, a canonical snapshot of the RUNNING core's config
(captured once at start in `newInstance`, post-override, re-marshalled; a copy of
the string is returned). The client half is §311 in LxBox (`activeModel`,
`GET /config/running`): it closes the “a rebuild while the tunnel is live” window
and the false “Not found” on a visible node. The javap diff against lx.15:
`+ String getRunningConfig() throws` on `CommandClient`; `PlatformInterface` and
`CommandClientHandler` UNCHANGED. RPC errors: not-STARTED → `FailedPrecondition`,
an attached path or a capture failure → `Unavailable`, and without
`with_lx_command` → `Unimplemented` — the binding swallows all of them into null.

`lx.15` (the one before) — SPEC 002: XHTTP no longer breaks behind a reverse proxy.
VLESS+XHTTP through nginx or a CDN with `mode: packet-up`, a trailing-slash `path`
(`/upload/`) and `session_placement: header` used to fail with
`unexpected download status: 301 Moved Permanently` (the client unconditionally
stripped the trailing slash for ALL modes; nginx `location /upload/ {}` answered
with a 301 redirect to the bare path, and the download request — raw HTTP/2 with no
redirect following — surfaced that as a dial error). The fix: `path` is preserved
as-is, and the trailing slash is stripped only on the bare-path stream-one request.
Default configs (a session id in the path) were never affected. Covered by a
url_test case. Plus a merge of upstream `testing` (13 commits: the async DNS
refactor, a WG detour fix that converges with SPEC 029, OpenConnect
auth-challenge and other fixes). Upstream base `v1.14.0-alpha.48`. AAR build tags
unchanged. **Device-verified** on CPH2411 (2026-07-21): a crash-free start, the
Debug API answering, the VPN coming up. The version history is at the end of this
file.

`lx.14` — SPEC 030: stopping the tunnel no longer hangs for 10+ seconds with many
WG/AWG endpoints (the teardown in `box.Close()` waited for an in-flight ping wake;
the fix is closing the endpoints concurrently while interrupting the wake, with no
teardown step skipped). The core half of §287.

### The AAR before a core release

While the fork has not yet cut an official release (work on an rc chain), the AAR
comes from the artifact of the fork's CI run, NOT from Releases:

```bash
gh run download <run-id> --repo Leadaxe/sing-box-lx --name dist-android
```

The downloaded `libbox.aar` is placed into `app/android/app/libs/` by hand (with
the `.libbox.version` marker set to the right rc, otherwise `fetch-libbox.sh` will
re-download it). This is how §215 (rc.18) and the pre-release rc.21/rc.22 for
v2.9.0 were prepared (MASQUE symbols were verified with `strings libbox.so`).

- ⚠ Do **NOT** commit `app/android/libbox.version` before the core is released — a
  pin on a tag that does not exist in Releases breaks the fetch for everyone else
  and in CI.
- ⚠ In production, use **only the official release AAR** (see gotcha 3).

## The chain as a `detour` rewrite (`v1.14.4-lx.37-rc.2`, not pinned yet)

Core SPEC 165. LxBox is ready in the branch of
[task 761](spec/tasks/761-core-rc2-chain-detour.md); the pin stays
`v1.14.4-lx.37-rc.1` until the rc2 AAR is out.

- **No link copies.** At load time a chain sets `detour` of every node it reaches on
  position ≥ 1 (the node itself or every leaf of a group there, picked or not,
  except `direct`/`block`) to the hop below. The node has one instance and one path:
  a direct route to it and a manual check go the chain's path too (LxBox#233).
- **Load errors.** In the `chain` body: `idle_timeout`, `strip_evasion`, `strip`. The
  root `lx.mtu_align` moved to `lx.detour.mtu_align`, `lx.mtu_align.except` to
  `lx.detour.except_outbounds`. A node on position ≥ 1 with WireGuard `listen_port`,
  Tailscale `listen_port`/`relay_server_port` or OpenConnect `dtls_local_port`
  (socket binding fields are accepted and shown as inactive). One path per node or
  group: a ring (reached at position 0 and higher in the same chain, or a position-0
  node's own `detour` into a higher position) is upstream's `circular outbound
  dependency` with hop tags; a node or group in two chains (any positions) or on two
  positions ≥ 1 is "`<tag>` is needed on chain X position i and on chain Y position
  j: one node or group has one path"; a repeated tag is "duplicate outbound …". LxBox
  makes no copies: the editor refuses such a chain with a hint, the build drops it
  before the core sees it.
- **Default.** Without `lx.detour` the core filters `tls.fragment`, `tls.spoof`, kTLS
  and the `apple` engine off any node whose connection has no kernel socket under
  it, not only off chain links. `"detour": false` gives the upstream behaviour.
- **Hops.** Outbounds of the internal type `chain-hop`, tags `<chain>#<i>`, appear
  in `GetOutbounds`, the group tree and connections. LxBox hides them by type.
- **libbox.** Removed: `GetChains`, `GetChainCloneConfig`. New:
  `GetEffectiveConfig()` and `GetOutboundConfig(tag)` (both `RunningConfig` with
  `content()`; the second is `{tag, original, effective, changes}`),
  `GetChainStatus(tag)`. `SetChainPositionEnabled` returns only an error. LxBox
  binds none of the removed calls.

On the bump: the pin and `kCoreBuildTagsPin`, javap over `classes.jar`
(`getOutboundConfig`, `getEffectiveConfig`, no `getChains`/`getChainCloneConfig`,
the `type` string of a hop), the version history row below.

## AAR build tags

They are baked in the core (on the 1.15 line in `ffi.json`, on the 1.14 line in
`cmd/internal/build_libbox/main.go`, `sharedTags`), NOT in the client:

```
with_quic, with_wireguard, with_utls, with_naive_outbound,
badlinkname, tfogo_checklinkname0, grpcnotrace,
with_xhttp, with_awg, with_lx_command, with_lx_idle_suspend, with_lx_chain,
with_openvpn, with_openconnect, with_ikev2, with_sstp, with_trusttunnel,
with_lx_impair,
with_tailscale, with_netbird, ts_omit_logtail, ts_omit_ssh, ts_omit_drive, ts_omit_taildrop,
ts_omit_webclient, ts_omit_doctor, ts_omit_capture, ts_omit_kube, ts_omit_aws,
ts_omit_synology, ts_omit_bird
```

`with_tailscale` joined the AAR in **lx.38** (§435, contract ## 13; the
`ts_omit_*` tags only trim what `with_tailscale` pulls in — the upstream
mobile set; `ts_omit_taildrop` is a no-op, sing-box's own Taildrop stays in
the AAR, measured 2026-11-02). Before lx.38 the AAR was built without it on purpose (APK size);
LxBox's build gate keeps a Tailscale node out of the config on such a core.

libbox does not export its build tags (`Libbox.version()` is the version
string only), so LxBox mirrors this list in `kCoreBuildTags`
(`app/lib/services/builder/core_chain_capability.dart`) for the registry's node
gate (`build_tag` + `on_core_unsupported`, contract 1.1.60). A core bump must
re-check the list and move `kCoreBuildTagsPin`; `node_core_gate_test` fails
until the pin matches `app/android/libbox.version`.

A core bump also re-checks the list of rule conditions in
`app/lib/services/builder/post_steps/heal_core_strict_options.dart`: in a
`reject` or `route-options` rule a key missing from that list is removed, so a
new condition of the core has to be added there.

### The Kotlin binding of the 1.15 line (sing-ffi, since rc.6)

Since `v1.15.0-lx.1-rc.6` the AAR is built by sing-ffi, not gomobile. The 1.14
line still uses gomobile, so the two lines need different Kotlin code.

- There is no `Libbox` class: its functions and constants are top-level in
  `io.nekohasekai.libbox` and are imported by name.
- Iterators are gone: lists are `List`, structures are data classes without
  default values.
- **`close()` only drops the reference to the Go object. What stops a
  subscription, a client or a server is `goClose()`**; call it first
  (`stopAndClose { goClose() }` in `Extensions.kt`).
- Factories and returned objects are declared nullable.
- An optional nested object comes with a `has…` flag; without the flag its
  fields are empty, not absent.
- **`Connections` has no lock of its own any more:** `applyEvents` and `query`
  come from different threads and go under one `synchronized`
  (`BoxCommandClient.kt`). Without it the core panics on a concurrent map access.
- `LocalDNSTransport` is made of `suspend` functions.

`with_ikev2` is **in** since `v1.15.0-lx.1-rc.4` (the upstream `ikev2-client` /
`ikev2-server` endpoint of 1.15); the 1.14 line does not have it. LxBox has no
IKEv2 node type yet, so the tag gates nothing in the registry.

`with_clash_api` is deliberately absent (§122 — CommandClient instead of Clash
HTTP), and so is `with_usbip` (server-side). `with_trusttunnel` is **in** since
**lx.31** (`lx:begin trusttunnel` in `build_libbox`): before it the type loaded
as a stub and a config with a `trusttunnel` node failed to start (task 717). `with_openvpn` / `with_openconnect`
are **in** since the SPEC 051 upstream merge (owner's decision 2026-08-05): each
tag gates one package holding client and server behind the same tag, and the
server half is accepted as the price of the client — see the `lx:begin openvpn`
comment in `build_libbox`.

## ⚠️ Gotchas when bumping the version

### 1. `with_lx_idle_suspend` (rc.19+) — idle-suspend behind a build tag

The idle-suspend tick machinery (`lx.wg.idle_suspend`, SPEC 020 / §128; the key
lived at `route.lx_idle_suspend` until the `v1.14.2-lx.1` pin — SPEC 098, §535)
is compiled **only** with the `with_lx_idle_suspend` tag. **Without it, any
`lx.wg.*` key in a config KILLS the core's startup**
(`lx.wg.* is set but this build lacks idle-suspend support; rebuild with -tags
with_lx_idle_suspend (mobile-only feature)`). That covers every key of the block,
including an explicit `idle_teardown: "0"`, `lazy_build`, a non-zero `build_max`
and `build_overflow: "build"`.

- The mobile **AAR** carries the tag (`build_libbox` sharedTags), so the official
  release AAR is fine.
- The desktop/CLI `sing-box` (for `sing-box check`) does NOT have the tag by
  default. Validating a config containing `lx.wg.idle_suspend` through the
  desktop binary will fail without an explicit `-tags with_lx_idle_suspend`
  (`sing-box check` validates the keys, but the router does not start, so the
  desktop binary accepts them at check time).

### 2. A new transport or route field → “unknown field” kills the WHOLE config

The core decodes configs strictly: if the client emits a field an older core does
not know, the **entire** config fails to load, not just the one node. The classic
“the parser outran the core” desync:
- §214: rc.15 did not know `sc_max_each_post_bytes` (XHTTP SPEC 002 v2) → bumped to rc.16.
- Diagnosis: `/device` core_version (§213) — the real core version inside the APK.

**§460 — sync the contract along with the pin.** The set of allowed body fields now lives in the
contract registry (`registry/protocols/*.json` → `body`, plus `tls`/`transports`/`multiplex`/
`dialer`), and the registry is refilled from the new core's `option/*.go` **at pin time**, not
when some garbage shows up (contract §24.1.3). So a bump is two steps: the launcher side adds the
new fields to the registry, then `bash app/tool/sync_contract.sh` pulls the copy and the bundled
mirror `app/assets/contract/` across. Skip it and the build-time sanitiser strips the new core's
fields as `unknown_key` — the node still works, but quietly without them. `min_core` in the
registry is what keeps a field off an older core, so it is worth checking that a newly described
field carries it.

### 3. A gomobile AAR is not byte-reproducible

The sha of a local build ≠ the sha of the release AAR (paths and timestamps inside
the archive). They are functionally identical. `fetch-libbox.sh` verifies the sha
of what it downloaded against the release `SHA256SUMS` — which is why production
**always** uses the official release AAR rather than a local one.

### 4. `Libbox.version()` is not visible through `strings`

A gomobile binary does not expose the version string. Verify the core version only
through `/device` core_version on the device, not by pulling strings out of the
AAR.

### 5. The order inside `redirectStderr` — §334 depends on it

`experimental/libbox/log.go:69-77`: `Setup` first archives
`CrashReport-<source>.log` into `crash_reports/`, and only then does `os.Create`
truncate the file for the new session.

§334 (`CrashRecovery`) stands on that order: the “the previous run crashed”
detection reads a non-empty report BEFORE `Libbox.setup()`, and the truncation
inside `setup` serves as the “one crash, one cleanup” dedup. If a bump moves the
archiving after `os.Create`, the §316 banner will start losing crashes; if the
truncation disappears, the cache will be reset on every launch after a single
crash.

To check on a bump: `archiveCrashReport` is called before `os.Create`, and the
early return on `len(content) == 0` (`log.go:29`) is still inside it — that is the
same “non-empty means there was a crash” criterion our detection uses.

### 6. The VLESS `encryption` method name is baked into a registry rule

§477 (contract 1.1.9) checks the **shape** of `vless.encryption` against
`^mlkem768x25519plus(\.[^.]+){3,}$`, and the method name is the only thing in it
judged by content. A node whose value does not match is dropped, so a core that
learns a **new** method without the registry learning it too would have its good
nodes rejected.

To check on a bump: compare the method name with
`protocol/vless/lx_encryption.go` (`parseClientEncryption`). A new method or a
new appearance in the core means the rule has to move first — it lives on the
launcher side (`registry/protocols/vless.json`), so the bump needs a contract
sync, not a local edit.

The rest of the grammar (appearance, RTT, padding blocks, key lengths and
coefficients) is deliberately **not** mirrored here: a copy would drift at the
first bump and start rejecting working nodes. Anything finer than the shape is
caught by the core itself.

## Client versus core: which side to fix a config bug on

Sometimes a “this node kills the config” bug is fixed from both sides
(defence in depth):
- **the client** — do not emit anything invalid, and show the user a ⚠️
  (visibility). Example: §217 (XHTTP `uplink_http_method=GET` outside packet-up →
  reset plus `XhttpParamResetWarning`).
- **the core** — a soft fallback instead of a fatal. Example: rc.20 `c0bbb1c5` —
  the same GET→POST fallback plus a WARN, so that one malformed node does not take
  the whole config down.

Both layers earn their keep: the client provides visibility (a ⚠️ in the
subscription), the core provides insurance in case the client misses something.

## Version history (the LxBox-relevant parts)

| rc | What was added |
|---|---|
| **v1.15.0-lx.1-rc.7** | Base unchanged (upstream sing-box `v1.15.0-beta.4`), plus the 1.14 line up to `v1.14.10-lx.58`. **The `urltest` balancer keeps a whole site on one node:** a new `sticky_hash` component `base_domain` (the registrable domain), components chain through `|` (the first non-empty wins), and the default of `sticky_hash` is now `["process|source_ip", "base_domain|process|dest_ip"]` (was `["process", "domain"]`). LxBox writes `sticky_hash` into every balancer group itself (chips, `["none"]` for off), so its groups keep their behaviour; an element LxBox has no chip for (`base_domain`, a chain) is kept and passed to the core as written. **The log goes to the daemon's subscribers as separate values only** (core SPEC 192); LxBox reads the log through `writeDebugMessage`, which still gets the glued line, so the log screen is unchanged. Java surface: 166 classes in both; the only change is the `LogEntry` data class (five new fields, so its constructor and `copy` take seven arguments — LxBox does not construct it). Build tags unchanged. AAR sha256 `dfb823a5e4f4f37fada274702bf759332d855c01db6871b514b2b3fb6f143bd5` (checked against the release `SHA256SUMS`). |
| **v1.15.0-lx.1-rc.19** (core commit `189f352a4b`) | Upstream `v1.15.0-beta.8`; one new build tag, `grpcnotrace`. **Kotlin surface:** `MasqueEndpointStatus` has five new fields, `handshakeDetourUDP`, `handshakeDetourTunnel`, `handshakeDetourMoved`, `handshakeDetourFailure`, `handshakeDetourStage`. **The block `handshake`** of `masque-client` (`detour`, `warmup`, `mode`) replaces `handshake_detour` and `handshake_detour_warmup`; the old keys load with a WARN for two more pre-releases, an old key next to the block fails the load, and cores before rc.19 do not load the block. **WARP through a jump server** opens over the UDP of that server first, through a temporary HTTP/2 tunnel if that fails. **`naive` with `tls.certificate_sha256` or `tls.certificate_public_key_sha256`** fails the load of the whole config. **XHTTP `session_length`** is checked by the formula of Xray. **MASQUE errors** name the server address and the step. **`bittorrent`** catches DHT. AAR sha256 `af84e572f2c8b74a045cce23dca1d4c7ec743ff8b1235ca6e61326d4ef364d77` |
| **v1.15.0-lx.1-rc.18** (core commit `dae81feb16`) | The same upstream `v1.15.0-beta.7`; the build tags do not change. **Kotlin surface:** one new top-level function, `setAllowedSecurityFeatures(names)` (in `LibboxKt`): the settings of a config that open the device are off until the app names them; LxBox calls it from `SecurityFeatures.kt`. **`handshake_detour_warmup`** has three values: `"auto"` or no key = with and without the warm-up in turn (what `true` meant in rc.15–rc.17), `true` = on every open, `false` = never; before rc.18 the word `"auto"` fails the load of the config, so LxBox never writes it. **`handshake_detour`** works with Cloudflare Zero Trust; the usual WARP opens in the same order as before. **`masque-client`:** after failed attempts the first connection starts a new one, at least 5 s after the last failure, instead of waiting up to a minute; a delay check does not do that. **XHTTP and `lx_chain`:** limits for the numeric fields. AAR sha256 `b8dd376d9d98a47d626974759a1e12f67156485faaccd7ce0cc97da9b5bb06ee` |
| **v1.15.0-lx.1-rc.17** (core commit `0e03e95833`) | The same upstream `v1.15.0-beta.7`. The Kotlin surface, the build tags and the config keys do not change. **XHTTP:** the padding is made of `X`, as in Xray (it was zeros, and a server that checks the characters answered `400`); `Referer` holds the base path without the session id; the answer of a site in the middle of a large upload comes whole. **VMess with TLS or REALITY and `security: auto`:** a real cipher instead of `zero`, which Xray v26.7.11 and newer rejects. `tls.certificate_sha256` (the fingerprint of the server certificate) is in the core from rc.1; LxBox writes it from this version of the app |
| **v1.15.0-lx.1-rc.16** (core commit `2a378e74f6`) | The upstream `v1.15.0-beta.7`. Build tags unchanged (`go version -m libbox.so`). **Kotlin surface:** `PlatformInterface.tailscaleHostname` is `deviceHostname`; in `VPNAuthChallenge` the links are in `links` (`VPNAuthLinks`, `VPNAuthURL`), `openURL`, `localURL`, `supportsDeviceCode`, `deviceCode` and the class `VPNDeviceCode` are gone, LxBox did not read them; `NetBirdEndpointStatus` gained `registered`. **A check of one node waits for its tunnel:** `urlTestOutbound` and `getURLViaOutbound` wake the endpoint and the ones under it (`detour`, `handshake_detour`) and wait within the timeout of the call; the delay is the measurement alone; a silent server is named (`endpoint is not ready yet: no answer from …`). Before, a node whose tunnel was coming up answered `endpoint is not ready yet`, so Test servers gave MASQUE nodes `on_demand`; they do not get it any more. **`on_demand`:** a sleeping node is no longer woken by a connection (WireGuard still is). **WireGuard over another WireGuard node:** when the name of the server has IPv4 addresses, the first four handshake initiations go only to them, IPv6 joins from the fifth (at once when there is no IPv4). Before, all the addresses got the first one and the first answer won: over IPv6 WARP through WARP was connected, but HTTPS sites did not open. **Tailscale:** the notification with the sign-in link has its own `identifier` for every node (`tailscale-authentication/<tag>`, before one for all) and is cancelled after the sign-in, when the node sleeps or is turned off, and when the core closes. The receive queue of `masque-client` over HTTP/3 is 1024 packets by default (was 32). Two Tailscale nodes with one `state_directory` fail the load of the config. AAR sha256 `f9d47fe3f97b3696b88608d07ce5dcb039cef1b3ee6829f5896471e2237c181e`. |
| **v1.15.0-lx.1-rc.15** (v2.27.4) | Over rc.14 on the same upstream. Kotlin surface unchanged: `javap` over all 187 classes gives no difference from rc.14; build tags unchanged (`go version -m libbox.so`), no config key is removed. **WARP over WireGuard:** the new key `profile` at the top level of a `wireguard` endpoint; `"cloudflare"` is the packet format of the official WARP client, an empty string or no key is plain WireGuard, any other value (another letter case too) fails the load of the config. The format goes to every peer of the node; `listen_port`, `detour` and AmneziaWG `jc`/`jmin`/`jmax`, `i1`–`i5`, `ip`/`id`/`ib` work with it; `s1`–`s4` and `h1`–`h4` have to be plain, the core does not check them; `reserved` stays, it is needed when the server answers in the old format. The node stays on its Cloudflare machine when the network changes, only a restart of the node moves it to another one. LxBox writes the key only for this core and later, and only for a node whose single peer is WARP. After the format is turned off on a registration that used it, connecting may take 5–10 s longer. **WireGuard chains:** a lower node does not fall asleep under the socket of an upper one, and the build budget (`build_max`) does not tear down a node that is dialing its own socket; before, a chain over the limit hung. **A WireGuard server that does not answer:** every repetition of the handshake leaves from a new port, the first after about 5 s (before, ahead of the fourth one, about 15 s). A node with `listen_port` or `detour`, or with a live session of another peer, keeps the old timing. **`handshake_detour` of `masque-client`:** when the handshake on the direct line did not help, the next attempt goes without it, and so on in turn; `handshake_detour_warmup: false` still turns it off, but is no longer needed as a workaround. The log warns when the platform call that finds the app of a connection breaks. AAR sha256 `186cdaae165f6beb235d36f3c6ed996cb015867a3396c309eaed215a161698c1` (checked against the `SHA256SUMS` of the release). |
| **v1.15.0-lx.1-rc.14** (stable v2.27.3) | Fixes over rc.13 on the same upstream. Kotlin surface unchanged: `javap` over all 187 classes gives no difference from rc.13; build tags unchanged (`go version -m libbox.so`), no config key is removed. **`handshake_detour` of `masque-client`:** before the move the node makes a whole QUIC handshake with WARP on the direct line, with the name from `tls.server_name`; the log line is `handshake on the direct line before the move`. In rc.13 the connection came to the direct line already open, a network that had not seen its beginning cut it, and the tunnel was up but silent. The exit country stays the same; connecting takes one more round trip to WARP (0.13 s on the core's bench, at most 0.4 s). The new node key `handshake_detour_warmup: false` turns this handshake off; LxBox writes it only for this core and later. **Connection test:** when the address of the site was found, a rejected HTTPS or AAAA query is no longer named as the root cause, the cause is where the connection itself broke. AAR sha256 `dbd17394ee335f012970f6e9ac4c0b4e467a3c72fa7376fa521f149cd8bd79d2` (checked against the `SHA256SUMS` of the release). |
| **v1.15.0-lx.1-rc.13** (stable v2.27.1, v2.27.2) | Fixes over rc.12 on the same upstream; `classes.jar` only gains `CommandClient.matchRoute` with `MatchRouteRequest`, `MatchRouteResult` and `MatchRouteNotEvaluated` (187 classes, rc.12 has 184), `apiVersion` stays `7`, build tags unchanged (`go version -m libbox.so`), no config key is removed. **`MatchRoute`** tells which route rule and rule set the running core would apply to a described connection, without opening it; LxBox calls it for *Address check* and *Which rule set holds it* in Diagnostics and for `POST /diagnostics/route` and `/diagnostics/rule-sets`. Real connections are routed as before. **WireGuard and AmneziaWG** handshake again at once after the network returns; in rc.12 traffic waited 15–20 s. After a change of the interface (mobile data to Wi-Fi) the handshake goes along with the first packet, so WARP does not go silent for 15–18 s a second time, and a request sent at the moment of the change is not lost. **AmneziaWG:** the tag `<c>` in `i1`–`i5` is a packet counter of 4 bytes, before it was an unknown tag and the config did not load; it takes no argument. **`handshake_detour`** takes an IPv6 `server`: the node then needs an IPv6 address in `address`, otherwise the config does not load (`handshake_detour with an IPv6 server requires an IPv6 address in address: …`); LxBox writes such a node only for this core and later. The core checks that WARP confirmed the new address of the direct line and otherwise reopens the tunnel, at most twice, so `connecting` may last 10–15 s on a lossy line. New texts in `lastError`: `move to the direct line: the server went silent after the first answer`, `the server has no IPv4 or IPv6 address: …`, `…; the server address is IPv6, the jump server has to support IPv6`. AAR sha256 `dffc87957723a920f052c4158cdbe9daed7f80713e4cb2d2b780cc473ed6cbea` (checked against the `SHA256SUMS` of the release). |
| **v1.15.0-lx.1-rc.12** (never pinned in a release) | WireGuard, AmneziaWG and Tailscale moved to the upstream libraries `sing-wireguard` and `sing-tailscale`; wire format, node keys and Tailscale state unchanged. **Build tags:** `with_netbird` joined the AAR (`go version -m libbox.so`); LxBox has no NetBird node. **Kotlin surface:** `sendTaildropFiles` is `suspend`, works until the files are sent and throws on failure; the core pulls the data through `TaildropSendHandler.readChunk(fileIndex, maxBytes)` (an empty array is the end of a file), cancelling the coroutine stops the transfer; `TaildropSendSession`, `TaildropChunkSize` and `onFinish` are gone. `subscribeTaildropInbox` of a node with `disable_taildrop` ends with `FailedPrecondition` instead of an empty list; LxBox shows an empty inbox as before and subscribes again only after a core reload. `AutoRedirectHandler` gained `redirectPacketFileDescriptor()` (implemented by the core, unused here). **Config:** `allowed_ips` of a WireGuard peer still works but is deprecated (removal in 1.17.0), `lx.wg.buffers` does nothing; both only write a warning to the log. `capsule_include_context_id` of `masque-client` is an unknown field now (renamed to `disable_capsule_context_id`, the meaning is inverted); LxBox does not write it. A wrong AmneziaWG field now fails the load of the whole config, not the start of the node. |
| **v1.15.0-lx.1-rc.11** (stable v2.27.0) | Base unchanged (upstream sing-box `v1.15.0-beta.4`), config keys and API unchanged. **`handshake_detour`:** the temporary tunnel goes under `lx.sniff_guard` of the node, so a jump server that follows the server name does not lead it past WARP; two of the three tries cut the ClientHello. **A refused WARP registration** has one text in `lastError`: `WARP refused the registration: …`; any other error over HTTP/3 leads to HTTP/2 at once. |
| **v1.15.0-lx.1-rc.10** (beta v2.27.0-rc.6) | Base unchanged (upstream sing-box `v1.15.0-beta.4`), build tags unchanged. Kotlin surface additive only (`javap`, 166 → 167 classes): `CommandClient.getMasqueStatus(tag)` and the data class `MasqueEndpointStatus`; besides them only the numbers of internal generated methods moved. **WARP over MASQUE, OpenVPN, OpenConnect, IKEv2 and SSTP** no longer refuse requests while the tunnel comes up: a connection waits up to 15 s. A delay check still does not wait and fails at once, so LxBox repeats the auto-ping once for such nodes. **WARP over MASQUE** without `version` starts HTTP/2 next to HTTP/3 after 3 s, and the first answer opens the tunnel; a network change cuts an opening begun on the old network. **`GetMasqueStatus(tag)`** (core SPEC 203): the tunnel state, the HTTP version, the open time, the last errors; LxBox shows it in the Tunnel section of the node, in the debug report and in `GET /nodes/status`. **`handshake_detour`** of `masque-client` (core SPEC 204): the tunnel opens through another node, the traffic then goes directly; without the key nothing changes, with `detour`, `version` 1 or 2, an IPv6 server or no `profile` the config does not load. **`urltest`** checks a node that was not ready again after 5, 15 and 30 s, so the choice may move in the first half-minute. **Hysteria2** over a narrow tunnel turns the Chrome parrot off when its packet does not fit, and `obfs` bytes count in the packet size. AAR sha256 `264835016bda6773a5aa0f3c510fa619b3ac8d5429edea3b7cf47f5ae2d52f5e` (checked against the `SHA256SUMS` of the release build). |
| **v1.15.0-lx.1-rc.9** | Base unchanged (upstream sing-box `v1.15.0-beta.4`), build tags unchanged. Kotlin surface unchanged: `javap` over all 166 classes gives no difference from rc.8. **WARP over WireGuard** no longer hangs for good after a network change, and the core stops normally: a bug of rc.8 and `v1.14.10-lx.59`. **The `masque` outbound is gone**, WARP over MASQUE is only the `masque-client` endpoint; the build writes it, stored nodes stay as they are. Without `on_demand` that endpoint refuses requests until the tunnel is ready, where the old outbound waited: right after the start a WARP MASQUE node may show an error page for the first seconds. **`lx.fast_fail`**: the flat object form of the 1.14 line stops the start, `true` (what LxBox writes) loads and also turns on the IPv6 probe. **WireGuard and AmneziaWG** with a dead server go silent after about 100 s without traffic. **MASQUE:** IPv6 through WARP over HTTP/3 no longer hangs on a narrow path. **XHTTP:** data written right before the close is not lost. **TrustTunnel:** one slow connection no longer closes the others. **New start errors:** `network: "udp"` on SOCKS 4/4a without `udp_over_tcp`; AmneziaWG sizes that crashed the core (`jc`, `jmax`, `s1`–`s4`, `persistent_keepalive_interval`); such a node is switched off by the core-reject guard. |
| **v1.15.0-lx.1-rc.8** (beta v2.27.0-rc.5) | Base unchanged (upstream sing-box `v1.15.0-beta.4`), the same three fixes as the 1.14 line got in `v1.14.10-lx.59`. Kotlin surface unchanged: `javap` over all 166 classes gives no difference from rc.7. **WARP over WireGuard** starts a new handshake as soon as WARP refuses the old session after an address or port change (a 16-byte refusal packet), instead of waiting 15–20 s after a return to Wi-Fi; two new WireGuard debug lines, `WARP refused session … handshake started` and `Ignoring 16-byte datagram …`. **Hysteria 2, TUIC, Hysteria:** incoming UDP datagrams of the client keep their order (new sing-quic fork submodule). **Delay checks** through the Clash API, the command protocol `URLTestOutbound` and the node probe `GetURLViaOutbound` trust a root certificate from the `certificate` section and use the core clock. AAR sha256 `52702ae940148b03d9dcd96a5f65d9a0b0d04c9cd52472bf53f7da88a3fb50ba`. |
| **v1.15.0-lx.1-rc.6** | Base upstream sing-box `v1.15.0-beta.4`, plus everything the 1.14 line got up to `v1.14.10-lx.57`. **The binding is new** (see “The Kotlin binding of the 1.15 line” above); the whole Kotlin layer was moved to it. **Config changes that stop the start, each handled by the build** ([task 817](spec/tasks/817-strict-core-options.md)): an unknown key in the `reject` and `route-options` actions (in rc.5 and lx.57 too); `fragment` and `record_fragment` together, in a node and in a rule; the sniffer name `tailscale`, now `tailscale-disco`. `fragment: true` alone still works with a deprecation line in the log. **`lx.fast_fail` and `tcp_lookahead`** are written from this pin on ([task 814](spec/tasks/814-fast-fail-ipv6-refusal.md)). A QUIC connection refused by a `reject` rule on a domain stays refused on the browser's repeats. The core can report refused connections (`includeRefused`); LxBox does not ask for them yet. OpenConnect statuses moved to the shared `VPN*` types. Build tags: `with_sstp` added. AAR sha256 `0a13af9a75eac6d38cccef54e7f61522488ff3fbd3a48beaf79fe7d11c23a132` (checked against the release `SHA256SUMS`). |
| **v1.15.0-lx.1-rc.5** (betas v2.27.0-rc.4+) | The 1.15 line, base upstream sing-box `v1.15.0-beta.1`. LxBox moves from rc.3 straight to rc.5 and so takes rc.4 too. **rc.4** — the sync with upstream `v1.15.0-beta.1`: HTTP/2 of clients and servers on `net/http` (HTTP proxy, MASQUE, v2ray HTTP, gRPC lite), HTTP/3 falls back to HTTP/2 on a QUIC handshake timeout, Tailscale 1.106.3, OpenVPN and OpenConnect on reworked sessions, the new IKEv2 endpoint behind `with_ikev2` (now in the AAR), the `tun` key `file_descriptor` removed (LxBox never wrote it). **rc.5** — Tailscale between two nodes on core 1.15, and with the official client 1.106+, brings the tunnel up again (the hybrid WireGuard handshake was dropped as an unknown type; `wireguard-go` `cadd7a2`); a half-closed TCP connection is closed after 2 minutes with no bytes either way instead of living until the core stops (core SPEC 186); inline OpenVPN certificates with CRLF no longer fail the start (core SPEC 185); the upstream `masque-client` endpoint lost the keys `profile`, `private_key`, `public_key` — LxBox writes the `masque` outbound (`node_spec_emit.dart`), whose options did not change, and has no `masque-client` anywhere. Known behaviour, kept by the owner's decision of 2026-12-14: a receiver behind `tun` that does not acknowledge data for about 77 s loses part of its TCP connections (the retry limit of the upstream stack, present in rc.4 too). Java surface rc.3 → rc.5 (`javap -p` over the full `classes.jar` of both AARs): additive only, 281 → 289 classes, 4074 → 4178 lines, no line removed — `IKEv2EndpointStatus`, `IKEv2EndpointStatusIterator`, `IKEv2StatusHandler`, `IKEv2StatusSubscription`, `IKEv2StatusUpdate`, `IKEv2TunnelInfo`, their two proxies and `CommandClient.subscribeIKEv2Status(IKEv2StatusHandler)`; LxBox binds none of them. `option/` rc.3 → rc.5: `ikev2.go` added, `masque.go` (the `masque-client` keys above), `tun.go` (`file_descriptor`), a comment in `lx.go`; nothing LxBox emits was removed or renamed. Build tags: `with_ikev2` added (the `-tags=` line of `libbox.so`), `kCoreBuildTags` and `kCoreBuildTagsPin` moved with the pin; `strings -a` of `libbox.so` reports `1.15.0-lx.1-rc.5`. AAR sha256 `d28b4d1bb5f0f73a95df6192a441ac178a84494aa0bb8169fa80e6e218c6e566` (checked against the release `SHA256SUMS`). Not run on a device or emulator before the beta (owner's decision 2026-12-14); Tailscale on devices is left to the beta testers. |
| **v1.14.9-lx.54** (pin of the stable line) | Base moves to upstream sing-box 1.14.9 (v2ray HTTP/2 and gRPC lite transports no longer leak a goroutine on a failed dial; the macOS route fix and the App Store `tun.loopback_address` check do not touch Android). Java surface: the same 277 classes; `javap` over all of them differs from lx.53 by two lines only — `PlatformInterface.underAppStore()` and the static `Libbox.underAppStore()`. LxBox implements `underAppStore()` in `PlatformInterfaceWrapper` as `false` (an iOS/tvOS App Store notion). `cmd/internal/build_libbox` has no diff, build tags unchanged; `option/` adds only `tls.reality.client_version`. What reaches Android: REALITY `client_version` (core SPEC 053; the contract gate `min_core 1.14.9-lx.54` lets the field into the config from this pin); a MASQUE dial that gets no answer to CONNECT-IP fails after 15 s instead of hanging (core SPEC 108); a DNS query over UDP is sent again (up to 3 times) when the shared connection is reset under it, instead of failing with `use of closed network connection` (core SPEC 177). The lxd items (Taildrop `path_problems`, the OpenWrt installer) do not reach the mobile build. AAR sha256 `64858f517100a1a74686e46a3da367f8cda34f89299bf7e7e4254d95e17cc642` (checked against the release `SHA256SUMS`). |
| **v1.14.8-lx.53** | Base upstream sing-box 1.14.8, same as lx.52. gRPC API and libbox binding unchanged: `classes.jar` of the two AARs is byte-identical (277 classes, `javap` over all of them gives the same 3269 lines); `cmd/internal/build_libbox`, `experimental/libbox`, `option/` and `go.mod` have no diff, build tags unchanged; two submodules moved: `wireguard-go` (the rebind fix below) and `sing-tun` (only a log of `rp_filter` changes of `auto_redirect`, which LxBox does not use). The new `Box.Close` observer and the close-watchdog bookkeeping are no-ops unless `lxd` installs an observer. Most of the release is the `lxd` router daemon (working folder, `daemon.json` sections, Taildrop file owner, foreign-folder checks) and does not reach the mobile build: on Android the core keeps `basePath`/`workingPath` from `SetupOptions`, and the Taildrop file-owner hook is set only by `lxd`. What does reach Android: a `tailscale` endpoint closes its netstack queue before the tsnet server, so a stop or reload no longer hangs on the close (core SPEC 178); UDP sessions from the tailnet close after `udp_timeout` of silence both ways (default 5 min; core SPEC 179); WireGuard/AWG recreate the socket at about the 15th second of a dead path under constant traffic (core SPEC 041, in the `wireguard-go` submodule; enabled for every WG/AWG endpoint, with a fresh port unless `listen_port` is set); a network wake during the close no longer brings a WireGuard device back up (core SPEC 030); with `disable_taildrop: true` (the LxBox default) the core no longer creates, walks or reads the node's Taildrop folder, and inbox calls on such a node return `Taildrop is disabled on this node`; nothing changes in the app, which already shows `Taildrop is off for this node.` instead of the inbox of such a node. No config keys added. AAR sha256 `63be39aec765da827ded97fdb8cb44b56e42a67e2c585509593064a57dcc38eb` (checked against the release `SHA256SUMS`). |
| **v1.14.8-lx.52** | Base upstream sing-box 1.14.8. gRPC API and libbox binding unchanged (Java surface identical to lx.51: `getGroup`, `getItemsTotal`, `getPoolSize` present; `cmd/internal/build_libbox` has no diff, build tags unchanged). For clients: `last_check_time` of a `fastest` group that holds its node moves on every scheduled check of the held node (SPEC 019), so the Last check row of a hold group no longer depends on the client fallback (the fallback stays and is a no-op); a tick skipped as too soon still does not count. A balancer keeps the pool slot of a node that answered in the batch in flight instead of losing it for up to a whole check (SPEC 019). `sing-box lxd update` on macOS (SPEC 129) does not touch the mobile build. No config keys added. AAR sha256 `a0a8fb74c688cfa34629ae90a3f261d933cef47b9709c549bb69afaccaf2a6f4` (checked against the release `SHA256SUMS`). |
| **v1.14.8-lx.51** | Base upstream sing-box 1.14.8. Breaking for clients: `GetGroups` / `SubscribeGroups` carry at most 10 items per group (selected first) plus `items_total` and `pool_size`, and no longer fill the check state, settings and penalties; the new `CommandClient.getGroup(tag)` returns one group in full (errors InvalidArgument, NotFound, FailedPrecondition). LxBox reads the full membership of a group and the check status through `getGroup` (core SPEC 168 §6.1); the balancer pool stays on `GetPool`. `last_check_time` of failover and balancer now counts scheduled checks. From lx.50: a corrupt `tailscaled.state` is set aside instead of stopping the core, and a Tailscale endpoint that fails to start fails alone (state `failed`). An unanswered UDP DNS query is resent after 1, 2 and 4 s (SPEC 177); uTLS gets upstream's ALPS and ECH-retry fixes (SPEC 086); masque drops `tls` keys it does not apply instead of failing the config (SPEC 062). The lxd Tailscale state changes (SPEC 176) do not touch the mobile build. No config keys added. Java surface over lx.49: `CommandClient.getGroup(String)`, `OutboundGroup.getItemsTotal/getPoolSize` (and setters); `cmd/internal/build_libbox` has no diff, build tags unchanged. AAR sha256 `df420a3134514b7579a7b5c2751e73a4e95d15b27e94ec02fd80a73379ab721f` (checked against the release `SHA256SUMS`). |
| **v1.14.7-lx.49** | A `fastest` group leaves a dead selected node within the time of one probe instead of waiting for the end of the whole check: on a group of 983 nodes it used to stay on a dead node for 7–12 minutes (core SPEC 168). A failed connection no longer marks a node dead: it gets a second attempt through another node, and a node through which connections keep failing gets penalties and drops below the others for one to three `interval`s (core SPEC 054). No config keys added. The group status (`GetGroups`) gains `tolerance`, `hold`, `interval_seconds`, `check_running`, `check_forced`, `check_urgent`, `last_check_time` per group and `penalties` per node; LxBox does not show them yet and does not vendor `started_service.proto`. javap of `io.nekohasekai.libbox` over lx.48: only getters/setters for those fields added on `OutboundGroup` and `OutboundGroupItem` (265 classes); `cmd/internal/build_libbox` and `option/` have no diff, build tags unchanged. AAR sha256 `2b395d55b322e8d790aae9a68a771341c04b9c6f722656c5b874d18c9303fb6d` (checked against the release `SHA256SUMS`). |
| **v1.14.7-lx.48** | AmneziaWG decoys (`i1`…`i5`, the generated decoys of `ip=quic`) and junk of a WireGuard endpoint that also has `reserved` (Cloudflare WARP) leave exactly as configured; before, the core wrote `reserved` into bytes 1–3 of every packet to the peer, so a QUIC-like decoy lost its version bytes (core SPEC 026). `reserved` together with AmneziaWG padding `s1`…`s4` or headers `h1`…`h4` is still not handled (WARP uses neither). The core saw no difference on one filtering network; checked by its tests on a real socket, not against a WARP endpoint. javap of `io.nekohasekai.libbox` identical to lx.47; `strings` of arm64 `libbox.so` reports `1.14.7-lx.48`. AAR sha256 `ed50c10979c6a701a030b40446e582e271e30e24797ac233b72755729605846e` (checked against the release `SHA256SUMS`). LxBox task 792. |
| **v1.14.7-lx.47** | `Libbox.inspectRuleSet(path, listLimit)` (core SPEC 174): a summary of a rule-set file (`.srs` or source `.json`, detected by content) — exact counters by kind, the rules with every list cut to `listLimit` and `<key>_total` beside a cut list, and a `flat` / `compound` verdict. Memory at the level of a plain load of the set (47 MB for 1.67 million suffixes, macOS); a large source `.json` is read whole. LxBox task 792: the rule-set viewer. javap over lx.45: the only addition is `public static native StringBox inspectRuleSet(String, int)` (265 classes); `cmd/internal/build_libbox` and `option/` have no diff from lx.45 to lx.48, build tags unchanged. |
| **v1.14.7-lx.46** | A legacy macOS 10.13–12 build for Intel without NaïveProxy, and `rp_filter` restored on Linux when a TUN with `auto_redirect` stops. Nothing for Android; not pinned by LxBox on its own. |
| **v1.14.7-lx.45** | One addition over lx.44: `CommandClient.clearDNSCache()` (core SPEC 172) — clears the DNS cache of the running core over the command API, without a restart; the launcher uses it. From 2.26.2 the Clear DNS cache button of LxBox (DNS settings) calls it with the VPN running, instead of deleting `cache.db` and reloading the core, so the node chosen in a group stays (task 263, section 5). Darwin binaries now target macOS 13.0 (the floor of libcronet); Android is not affected. javap of `io.nekohasekai.libbox` over lx.44: only `clearDNSCache` added (265 classes, 3867 lines); `build_libbox` and `option/` have no diff, build tags unchanged; `strings` of arm64 `libbox.so` reports `1.14.7-lx.45`. AAR sha256 `1566fc031cc4346f60ad68d37b45b232201102acb90a20d0cdd7f77a63b530cc` (checked against the release `SHA256SUMS`). |
| **v1.14.7-lx.44** | Base moves to upstream sing-box 1.14.7 (core SPEC 171). A network quality test with an empty tag follows the routing rules (core SPEC 139 §3.6): every connection of the test enters the router (inbound type `lx-nq-test`), one such test at a time (a second gets `busy`), `http3` needs a tag; speed and idle latency match a test with a tag, RPM by rules is 21–38 % lower and not comparable with RPM through a node. LxBox task 778 adds `Core: routing rules` to the Through list of Network Quality. A connection test with the tag of a manual group (selector) writes a `group` stage per selector with `selected` and a `dial` of the final node with `via_group` (SPEC 139 §4) — Check of a manual group now names the node (task 779). TCP through TUN recovers after file descriptors run out (SPEC 040); SOCKS/HTTP nodes again fail after 15 s when the proxy does not answer the connection request (SPEC 161). From upstream, checked against the LxBox config: TUN no longer hijacks DNS to port 53 on any address (before, only inside the `auto_redirect` branch): the TUN's own DNS address is still taken at the TUN level, DNS to any other resolver is caught by the template's `hijack-dns` rule (`protocol: dns` or, since 2.26.2, `port: 53`, so it also works with sniffing off); auto-redirect marks `0x2023`–`0x2025` apply only off Android (LxBox writes none); REALITY fails at once when the server check fails (the camouflage request runs in the background); the Chrome uTLS fingerprint drops ALPS when ALPN has no `h2` (LxBox emits no ALPS of its own); `fallback_delay` in route options also accepts a number (`option/rule_action.go` — the only `option/` diff; LxBox writes it only in `tls`). javap of `io.nekohasekai.libbox` identical to lx.43 (265 classes, 3866 lines); `build_libbox` has no diff, build tags unchanged; `strings` of arm64 `libbox.so` reports `1.14.7-lx.44`. AAR sha256 `28c17cf73af19c807eb70cd9db5d4aa30ca6e3cf896337e7547d2d304a98597d` (checked against the release `SHA256SUMS`). |
| **v1.14.6-lx.43** | NAT type detection of the STUN test through a node whose connection is not up yet no longer runs past the client's 30 s timeout: about 10 s, 16 s at worst (core SPEC 170: capped RTO, wait by the warm latency). Nothing else changes. javap of `io.nekohasekai.libbox` identical to lx.42 (265 classes); `build_libbox` and `option/` have no diff, build tags unchanged; `strings` of arm64 `libbox.so` reports `1.14.6-lx.43`. AAR sha256 `8324b8c8f78c343bf26a6a704ebe2ffcdad67b0b6b6484b8bcd58337f62bcdd3` (checked against the release `SHA256SUMS`). |
| **v1.14.6-lx.42** | Stable of lx.42-rc.1 (routed STUN test, below) plus `pion/dtls` v3.1.13 (GHSA-7c2r-jhm9-43vf: peer impersonation in the OpenConnect DTLS handshake). javap of `io.nekohasekai.libbox` identical to lx.42-rc.1 (265 classes); `build_libbox` and `option/` have no diff, build tags unchanged; `strings` of arm64 `libbox.so` reports `1.14.6-lx.42`. AAR sha256 `dc388f98109c4b0476a49dc79f48b073519f008a72217e571184d7dc5c34141d` (checked against the release `SHA256SUMS`). Emulator run (01.12.2026): rc.1 on LxBox dev.171 — STUN by the routing rules with stages, NAT servers, Headers, URL Check; stable on dev.173 — start, STUN, URL Check, no defects. OpenConnect DTLS not run (no test server). |
| **v1.14.6-lx.42-rc.1** | Routed STUN test (core SPEC 139 §3.5): `StartSTUNTest` with an empty tag goes through the router by the routing rules instead of the default outbound; an explicit tag runs on that outbound as before. libbox: `CommandClient.startSTUNTestWithStages(server, tag, STUNTestStagesHandler)` — the same test plus connection-test stages (`onStage(ConnectionTestStage)`) and `STUNTestStagesResult` (`error`, `routed`, `rootCause`, `stagesTruncated`); the only javap difference over lx.41 (262 → 265 classes, additions only). LxBox keeps `startSTUNTest`; the STUN tab's empty choice is now labelled `Core: routing rules`. Config schema (`option/`) and `build_libbox` have no diff, build tags unchanged; `strings` of arm64 `libbox.so` reports `1.14.6-lx.42-rc.1`. AAR sha256 `20a95499e4f001557090d0f6455cda6082bde8100531049e4e04a26981a5c398` (checked against the release `SHA256SUMS`). |
| **v1.14.6-lx.41** | Sync with upstream sing-box 1.14.6, toolchain Go 1.26.11; the fork adds no features of its own (fork task 169). From upstream: `tcp` and `tls` DNS servers no longer wait on a dead reused connection (a reused connection silent for 2 s after a query is checked and replaced, an idle one closes after 15 s); a network reset follows only the interface the config names when `route.default_interface` is set (LxBox uses `auto_detect_interface` — no change); naive no longer stalls or runs out of memory on a network reset; HTTP and mixed inbounds reject a request header larger than 1 MiB; `auto_redirect` changes do not apply to Android. Config schema and the `urltest` modes are as in lx.40. javap of `io.nekohasekai.libbox` in both release AARs is identical (262 classes); `build_libbox` has no diff, build tags unchanged; `strings` of arm64 `libbox.so` reports `1.14.6-lx.41`. AAR sha256 `b7fb62c65bd3e6138288bbf98c4c82f898f4924c33bce689e56b17fc0cab5dca` (checked against the release `SHA256SUMS`). Emulator run on LxBox 2.26.0-dev.141 (01.12.2026): start, http/https, node switch, stop/start, network change, DNS over `tls`, all four auto-group modes — no defects; priority failover A→B 4 s, B→C 14–35 s, back to A 15–23 s (within the 30 s interval). After a network change one or two `use of closed network connection` errors on the `tls` DNS server, then queries pass. |
| **v1.14.4-lx.40** | ⚠ Auto-group modes renamed and one meaning changed (core SPEC 168). `mode`: `fastest` (default) / `balancer` / `failover`; `least_test` and `round_robin` still load with a startup WARN. **`failover` now means the first live node in `outbounds` order** (checks the current node and everything above it, steps down one by one when the current one dies, returns up after a second answer 2 s later, one node for TCP and UDP). The former “hold the node until it fails” is `"mode": "fastest", "tolerance": false`; `tolerance` is a number of ms or `false` (only in `fastest`; `true` is a load error) and `false` survives the core's re-marshal. LxBox task 773: Hold until failure emits `fastest` + `tolerance: false`, Load balance emits `balancer`, Fastest stays without `mode`; the pin and the emitter move in one commit — on lx.40 the old `failover` emit would silently become the ordered policy. Also: `URLTestOutbound` no longer writes the core's delay history (the delay is only in the call reply, not in `SubscribeGroups` / `GetOutbounds`); a forced group test joins a running one and reuses a result for 5 s; a UDP error no longer switches the group at once. libbox: `OutboundGroup.getSelectedUDP()` / `setSelectedUDP()` (UDP node in `fastest` when it differs from `selected`) — the only javap difference over lx.39 (3817 → 3819 lines). Build tags unchanged (`build_libbox` no diff); `strings` of arm64 `libbox.so` reports `1.14.4-lx.40`. AAR sha256 `5043490200c1f33607b61a0640db24f6409fd20a69431a4e073cc967e1a562d0` (checked against the release `SHA256SUMS`). Not run on a device by the core. |
| **v1.14.4-lx.39** | Rule hit counters and response headers. **SPEC 167**: the core counts matches of every `route.rules` / `dns.rules` entry and of the final of each list since the core start (reset on reload) and sums the traffic of the connections each route entry chose; `GetRules` gives `Rule.getIndex()` (position in its list; the final — the list length), `getMatchCount()`, `getUpload()`, `getDownload()` (all `long` but the index) and a closing `Type = "final"` entry per list. LxBox lays them onto its rules through the map the config build writes next to the config (task 771, Stats → By routing rule). **SPEC 058 / 139**: `GetURLResult.headers()` / `headersTruncated()` / `redirects()` (`GetURLRedirect`: `link()`, `status()`, `location()`, `remoteAddr()`, `headers()`), `ConnectionTestResult.headers()` / `headersTruncated()`; headers are `HTTPHeaderIterator` of `HTTPHeader` (`key()`, `value()`), sorted by name, a shared 16 KiB budget (task 769: node diagnostics shows them, URL Check shows the test's own reply instead of a second request). Config schema and build tags unchanged (no `option/` diff lx.38 → lx.39). javap of `io.nekohasekai.libbox` in both release AARs: 256 → 262 classes, 3662 → 3734 lines, additions only (the members above plus the two iterator proxies); `strings` of arm64 `libbox.so` reports `1.14.4-lx.39`. AAR sha256 `8c72f2ded45f0fc4769e6364788e471ca897b437ece61febb3cef472f8276efc` (checked against the release `SHA256SUMS`). |
| **v1.14.4-lx.38** | `FormatConfig` now resolves the root `lx` block the same way the `GetRunningConfig` snapshot does (core SPEC 037, `fcbaded12`): defaults, empty sub-blocks and old keys are dropped on both sides, an invalid `lx` block is a `FormatConfig` error. Before, the template's `lx.sniff_guard.nodes.sni_mismatch: true` (the default) stayed only in the `FormatConfig` form, so the staleness check (task 324) said “changed” after every rebuild: the false “Config changed — restart VPN to apply” banner and, with Auto-restart, a tunnel restart. Still outside the canonical form: the `oom-killer` service and the native start overrides (LxBox mirrors the overrides itself). Plus `round_robin` and connection-test event marks on a coarse clock (SPEC 138/139, Windows; no effect on Android). Config and build tags unchanged from lx.37; `experimental/libbox` diff lx.37 → lx.38 is the five lines in `config.go`; javap of both release AARs (268 classes) is identical. |
| **v1.14.4-lx.37** | Stable release of the lx.37 line (rc.1–rc.3 below). Over rc.3: upstream `stable` synced to `a459df92d` — OpenConnect over `detour`, salamander XOR, DoT on TUN through the sing-tun fork; libbox gains `ParseConfig(content)` (parse only, no `box.New`) and `CommandServer.NewHTTPClient()` (HTTP through the core router) — LxBox does not use either yet. Config unchanged from rc.3, build tags identical; javap of the release AAR: the calls LxBox makes (`getPoolState`, `getOutboundConfig`, `getEffectiveConfig`, `setImpair`, `scheduleImpair`, `getImpairStatus`) are in place. |
| **v1.14.4-lx.37-rc.3** | libbox gains the runtime control of an `impair` outbound (SPEC 164): `CommandClient.setImpair(tag, entry)`, `scheduleImpair(tag, entries, start, repeat)`, `getImpairStatus(tag)` → `ImpairStatus.getContent()` (the status JSON). Config unchanged from rc.2, build tags identical. LxBox task 762: Debug API `/impair/{tag}` (status, set, schedule), `PATCH /nodes/{tag}` for `detour`, `tags` in `POST /subs`. javap of the release AAR matches the calls. |
| **v1.14.4-lx.37-rc.2** | ⚠ Chain as a `detour` rewrite (core SPEC 165): no clones, a node on position ≥ 1 gets `detour` to the hop of the position below and goes that way everywhere. Load errors: chain `idle_timeout` / `strip` / `strip_evasion`, root `lx.mtu_align` (now `lx.detour.mtu_align`, `except` → `lx.detour.except_outbounds`), a fixed local port on position ≥ 1, rings (`circular outbound dependency` with hop tags `<chain>#<i>`) and conflicts (one node or group on two paths; a shared entry is not a conflict). libbox: `GetChains`, `GetChainCloneConfig` removed; `GetChainStatus(tag)`, `GetEffectiveConfig()`, `GetOutboundConfig(tag)` added (`RunningConfig.content()`, JSON `{tag, original, effective, changes}`); `SetChainPositionEnabled` returns only an error. Hops of type `chain-hop` appear in outbound lists. Upstream `stable` synced to `060f54a9a` (SPEC 166). Build tags identical to rc.1. LxBox task 761: the generator, the chain editor (rings and conflicts are an error with a hint, the build drops such a chain), `chain-hop` hidden, node JSON from the core. javap of the release AAR matches the calls. |
| **v1.14.4-lx.37-rc.1** | `round_robin` repairs itself on a failed connection (core SPEC 138): a retry through another slot, a dead node struck out and replaced from a reserve of `pool + max(ceil(pool/2), 1)` live nodes, a site closed to one node moved to another, a node that fails more than the rest quarantined, 15 s freeze after wake, network change or a clock jump. libbox: `CommandClient.GetPoolState(tag)` → `PoolState` (`ShiftedKeys`, `MarkedKeys`, `Frozen`, `FrozenSeconds`, `Slots()`), `PoolSlot` gains `Quarantined`, `Connections`, `ConfirmedFailures`; `GetPool` kept. The connection list shows the node a `round_robin` connection actually went through: the daemon repeats NEW with the same id. A manual group test wipes the history of non-answering nodes, as upstream. New outbound `impair` (SPEC 164) — `with_lx_impair` joins the AAR tags. Plus: `tls.fragment` hang (SPEC 163), `least_test`/`failover` connection refused = path dead (SPEC 054), SOCKS / httpupgrade / ShadowTLS v3 handshake 15 s (SPEC 161), MASQUE batching. LxBox task 759: View pool shows the self-heal state, the profiler keeps the actual node. `experimental/libbox` diff lx.36 → rc.1: only the pool additions. No config key changed. Not run on a phone. |
| **v1.14.4-lx.36** | ⚠ The WireGuard sleep keys moved into `lx.wg.idle` (core SPEC 098 §2.1): `idle_suspend` → `idle.suspend`, `idle_suspend_reachable` → `idle.suspend_reachable`, `idle_teardown` → `idle.teardown`, `lazy_build` / `build_max` / `build_overflow` → `idle.*`; an old name is a load error, no period with both. New keys in any build: `lx.wg.buffers.read_datagram_count` (1–128, default 128, Linux/Android), `lx.wg.buffers.send_by_mtu` (default `true`, diagnostic), `lx.wg.connected_socket` (default `false`); only `lx.wg.idle` needs `with_lx_idle_suspend`. Plus: WG/AWG without detour faster, a queued packet ~2 KiB instead of 64 KiB (SPEC 158/160), DNS over a proxied stream (SPEC 157), HTTP CONNECT timeout (SPEC 161), upstream `stable` to 2026-11-23. LxBox task 758: the template writes the new layout and three new variables, mixins with old paths are rewritten on read. **On the pin bump:** the template and the pin move in one commit — the new layout does not load on lx.35, the old one does not load on lx.36. Build tags identical to lx.35 (`build_libbox/main.go`: comment only); `experimental/libbox` sources identical lx.35 → lx.36. Not run on a device. |
| **v1.14.4-lx.35** | lx.34 (`lx.sniff_guard`, below) plus the upstream `stable` sync to 2026-11-14 (uTLS v1.9.0-alpha.1, REALITY client fixes, sing-tun). LxBox task 729. Java surface lx.33 → lx.35 identical (270 classes, 3903 `javap -p` lines, empty diff); build tags identical (27, `strings` of `libbox.so`), equal to `kCoreBuildTags`. AAR sha256 `e5cfd79364316150acd5c9ddbb5d6d8c749f1ce4a590f9a3eaa408f949b8fd7b`. Not run on a device. |
| **v1.14.4-lx.34** (never pinned: LxBox goes straight to lx.35 = lx.34 plus fresh `upstream/stable` commits, owner's decision 2026-11-14) | `lx.sniff_guard` (FEATURE 019 of the fork) replaces two mechanisms: `lx.quic_sniff_decoy` is removed (any value fails to load) and the automatic `record_fragment` for a node with `detour` is gone without a load error. LxBox task 729 writes the block from the template (`sniff_guard_tls`, `sniff_guard_quic`, `sniff_guard_sni_mismatch`, `sniff_guard_persist`) and strips it below lx.34 (`kSniffGuardMinCore` in `sniff_guard.dart`); probe configs get it without `persist`. `nodes.sni_mismatch` is always written explicitly: the core treats a missing key as `true`. **On the pin bump:** move `kCoreBuildTagsPin`; if the pin is an `lx.34-rc.N`, move `kSniffGuardMinCore` to `rc.1` first, otherwise the block is stripped and TLS nodes behind sniffing relays stop connecting. |
| **v1.14.4-lx.33** | `lx.quic_sniff_decoy` is an object `{mode, outbound_type, detour_type, send}` (defaults off / `[masque]` / `[vless]` / `retry`), the string/bool forms fail to load (SPEC 151); `lx.awg_masquerade` removed, the AWG burst goes on every path (SPEC 153). LxBox task 709 iteration 5, task 720 cancelled. Java surface and build tags unchanged by the diff. AAR sha256 `b1f569b7cf1744b810b2d0c7a05bbe63aa156092cf84811e21dc4e4bb90e0cc8`. |
| **v1.14.4-lx.31** | TrustTunnel built into the AAR (`with_trusttunnel` in `sharedTags`, LxBox task 717); a `masque`/`trusttunnel`/`hysteria2`/`tuic` tunnel with `detour` on a selector follows the new selection (SPEC 152); root key `lx.awg_masquerade` `direct` (default) / `all` — the AWG masquerade burst only on the device's own socket by default (SPEC 153, issue #64); upstream `stable` v1.14.4 + 9 (SPEC 154). Java surface lx.30 → lx.31 identical (270 classes, 3903 `javap -p` lines). AAR sha256 `d862d20c0bbbf6e9e26c3cdfffd3c2d972501a5b05240b1dbd6998dc38daae85`. |
| **v1.14.4-lx.28** | Stop no longer hangs on a MASQUE dial with `detour` (SPEC 146); `cache.db` is taken over from a previous instance that hung while stopping, no `initialize cache-file: timeout` (SPEC 147, sing-box-lx#61, LxBox task 703). Java surface unchanged. AAR sha256 `64cc7601945ff6323cd501c721bebc32b90852beb58ae8794abe87c97d988a32`. |
| **v1.14.4-lx.27** | WG/AWG peer status per session: after enable, idle wake or network wake `lastHandshakeUnix` is `0` until a new handshake, new `sessionRxBytes`/`sessionTxBytes` count from the session start (SPEC 145, LxBox task 613). Java surface: additions only. AAR sha256 `1156fe407619f7f154121196bbc9a21384899990f6a7d0f70c9ef937db1b86e3`. |
| **v1.14.4-lx.26** | DNS group key `hosts`: `hosts`-type servers answer the names they know before the members (SPEC 143, LxBox task 699; the build drops the key below lx.26); MTU alignment: only IP tunnels and groups carry a capacity upwards, IPv6 tunnels never below 1280, AWG `s4` in the WG overhead (SPEC 144). Java surface unchanged (`experimental/libbox` identical to lx.25). AAR sha256 `bcd0e8a935a11b39239f4945ae254ba6b7571919583615954d02691ba34366cc`. |
| **v1.14.4-lx.25** | XHTTP `packet-up` uploads batched and pipelined, no longer one write per round trip (SPEC 141, issue #58); six XHTTP gaps against Xray closed (SPEC 142: `stream-up` hang on a refused upload, trailing slash, HTTP/2 idle close and 45 s pings, Chrome default headers, literal `%`); connection test: `dns_member` stage per DNS group member, losers `SKIPPED` with `lost_race` (SPEC 139). `javap` identical to lx.24. AAR sha256 `442b4830ea01966dc47a35735633fd7925eb46866eaa94a82788a130ef1719d4`. |
| **v1.14.4-lx.24** | Stable SPEC 139 (connection test) on the upstream v1.14.4 base (SPEC 140, Go 1.26.10). After rc.2: findings, stages `connection`/`reality`/`wake`/`wg_handshake`/`quic`/`auth`, a 3xx is the answer with `location`, DoH/DoH3 one-off under `fresh`. Java surface: `PlatformInterface.useProcFS()` removed, static `Libbox.findConnectionOwner` added (procfs; called below Android 10). AAR sha256 `ad32839dd5ffd52ccb2cfa7ce76fe20a29995ecac1bb7ba0f23845968109634c`. |
| **v1.14.3-lx.24-rc.2** | SPEC 139 release 2 — `app_dns` answer records (`answer` per record with TTL, `authority` on NXDOMAIN/NODATA, `source` network/cache/local with `cache_age`/`stale`), `cache_age` on cached `dns` stages; URL Check renders them (task 688). Attributes only: `javap` identical to rc.1. AAR sha256 `bc4a2c6db3db1040c1283bb82c017259e947fb9d0c788ab082bfd568d9f4ef73`. |
| **v1.14.3-lx.24-rc.1** | SPEC 139 release 1 — `CommandClient.startConnectionTest`: active connection test with a streamed stage tree (Diagnostics → URL Check, task 687); `urltest` `selectedOutbound` race hotfix. Base v1.14.3, upstream drift deferred. No new config keys. Java surface additive: 258 → 270 classes. AAR sha256 `6d422f54170ec7635096262e8ac73652fcf48521ec83c55bf79caaa418a48bc2`. |
| **v1.14.3-lx.23** | lx.22: SPEC 136 — start no longer waits 10–16 s for an unrelated mux handshake; SPEC 137 — masque `vhttp: auto` no longer pins the previous core instance after each reload. lx.23: SPEC 030 — fast stop with many WG/AWG endpoints again (the shutdown pre-pass was dead since `v1.14.0-lx.37`; main hypothesis of task 668), plus a 20 s close watchdog that dumps goroutines to the core log; SPEC 138 — `round_robin` skips a slot whose node failed its last probe. No new config keys. Java surface identical to lx.21. AAR sha256 `d7be8b1297f68ad8bad47e5eb766f59501100b1e9377de403d9c53cd364ecef1`. |
| **v1.14.3-lx.21** | **Nothing new on the Android data path.** lx.19/lx.20 (SPEC 128/129) are `lxd` daemon fixes; lx.21 adds the experimental `trusttunnel` outbound/inbound (SPEC 133) to the desktop and router binaries only — the AAR is built without `with_trusttunnel`, so the type loads as a stub. Base sing-box v1.14.3. Java surface identical to lx.18 (258 classes, 3583 javap lines). AAR sha256 `5a6c782b834d53aa8031e32a953eb9517e78b742bbc10d3474154fc05aa00e0e`. |
| **v1.14.3-lx.18** | **The legacy `network` key of the `masque` outbound is gone (SPEC 131): a masque body with `network` fails to load, rename it to `vhttp`.** lx.16/lx.17 (SPEC 127–130) are Linux-daemon and Windows 7 changes outside `libbox`. Base sing-box v1.14.3. Java surface identical to lx.15 (258 classes, 3583 javap lines). AAR sha256 `ebd362a960a31cc876f0b3fa51790d33a42217eee4edeba94ae7cabf23e09fae`. |
| **v1.14.3-lx.15** | **`urltest` probes every `interval` (SPEC 125), `failover` leaves a degraded node (SPEC 126), `fingerprint: random`/`randomized` safe for REALITY (SPEC 123), uTLS handshake state released (SPEC 122), gRPC security bump.** Base sing-box v1.14.3. Java surface identical to lx.14 (258 classes, 3583 javap lines). AAR sha256 `9146eeaa79b9c750e7c5747c74c4281fc07411627c6ac0dc2737f706f6224ecb`. |
| **v1.14.3-lx.14** | **XHTTP `path` query verbatim (SPEC 119), `lx.mtu_align` (SPEC 120), `vhttp: auto` h2 memory with a window (SPEC 121).** Base sing-box v1.14.3. LxBox §620 depends on SPEC 119. Java surface: 258 classes in both, 3584 → 3583 javap lines — `CommandServer.recordLockState` removed (unused by LxBox). AAR sha256 `a06dbdc86aed9bc5ed018af208a04a01db216db770821eac4c4da4fb9bbd2975`. |
| **v1.14.2-lx.13** | The release of lx.13-rc.1 on sing-box v1.14.3 (DNS-server change resets the network); `ib=chrome-full` experimental, not exposed by client UIs. |
| **v1.14.2-lx.13-rc.1** (core rc, shipped in v2.25.12-rc.1) | **Fresh `ip=quic` decoy per handshake, `ib` profiles as real QUIC ClientHellos.** Base sing-box v1.14.2 as in lx.12, no upstream drift taken. The `ip=quic` decoy is no longer a static `i1` baked into the endpoint for its lifetime (the same datagram with the same DCID before every handshake initiation): the engine calls a generator before each handshake through the lx hook `SetDecoyPacketsFunc` in the fork of wireguard-go and sends a fresh Initial (new DCID/SCID, random, key_share, layout). `ib=chrome` / `ib=firefox` were TCP ClientHellos inside the QUIC Initial since 18.06.2026 (no `quic_transport_parameters`, TLS 1.2 ciphers, TCP extensions); now they are real QUIC ClientHellos, calibrated against Chrome 147/155 and Firefox 149 captures. `ip=sip` sends only INVITE (`i2` empty); `ip=dns` sends EDNS without options. New value `ib=chrome-full` (Chrome 155 with ML-KEM in one oversize Initial) — **not supported in LxBox yet**: the contract registry (`app/contract/registry/protocols/wireguard.json`, `body.fields.ib`) lists `chrome|firefox|curl`, an unknown value is dropped with `awg3_field_invalid`; support is a separate task with a contract version. Core release candidate: the field run of `chrome-full` did not happen before the tag. Java surface identical to lx.12: 258 classes, 3584 javap lines on both sides, `classes.jar` byte-identical. |
| **v1.14.2-lx.12** | **`passive_check` removed, `urltest` mode `failover`, per-endpoint WG and Tailscale status** (§611). Fork SPEC 116 — `urltest.passive_check` is gone with no compatibility period: a config carrying it does not load, so LxBox stops writing it in the same release (§611; replacement — `failover`, §612). Fork SPEC 114 — `CommandClient.getWireGuardStatus(tag)` → `WireGuardEndpointStatus` with `peers()` (`PeerStatus`: key, endpoint, last handshake, rx/tx). Fork SPEC 115 — `CommandClient.getTailscaleStatus(tag)`, `TailscalePeer` path/endpoint/peerRelay/DERPRegionCode/lastHandshake, `TailscaleEndpointStatus.health()` (§613). Fork SPEC 117 — upstream `stable` sync (scope-based component lifecycle; WG sleep, lazy build and manual off register in the scope). Java surface additive only: 254 → 258 classes, 3519 → 3584 javap lines, nothing removed. Go 1.26.8. |
| **v1.14.2-lx.8** | **Sync with sing-box `stable` (15 commits past v1.14.2) and three MASQUE hangs fixed.** lx.8: idle connections of outbounds and DNS servers that no rule, endpoint, group selection or detour refers to any more are closed (a `round_robin` `urltest` counts its whole pool as in use; XHTTP `xmux` pools and WG/AWG idle-suspend unchanged), and on Android pausing the device closes idle connections too; WireGuard, AmneziaWG and `masque` now really set the outer UDP socket free to fragment on Linux and Android (the kernel kept DF, so an oversized outer datagram of a tunnel inside a tunnel was dropped), while Hysteria, Hysteria2 and TUIC no longer allow fragmentation by default (upstream); upstream TUN/DNS fixes, and the nested-`selector` lock fix the fork carried since `v1.14.0-lx.38` is now upstream's. lx.7 (fork SPEC 108): `vhttp: auto` drops a remembered h2 that stopped coming up and tries h3 within the same dial; closing an h2 tunnel no longer waits behind a stalled write; an h3 endpoint that never answers CONNECT-IP no longer holds the dial. Config schema unchanged, build tags unchanged (`build_libbox/main.go` identical to lx.6). Java surface: 254 classes in both, 3512 → 3519 javap lines — added `CommandServer.recordLockState/recordScreenState/wakeNow`, `Libbox.discardPowerReportDraft/goroutineDump/triggerGoHang`, `SetupOptions.get/setPlatformMetadata`; removed `Libbox.promotePowerReportDraft`, which LxBox never called. AAR sha256 `91364b7b4f57468937096c20cf4c0217d331cada66a1e05fdbf4a16acf3fdacd` (checked against the release `SHA256SUMS`). |
| **v1.14.2-lx.6** | **XHTTP no longer opens a connection per stream by default** (fork #32). With no `xmux` section, or an empty one, the core now selects `max_connections 3` (all streams share at most three connections) instead of `max_concurrency 1` (a fresh TLS connection per stream, dozens to hundreds of parallel connections to one IP on a phone, the pattern reported to be cut on Russian mobile networks). `h_max_request_times 600-900` and `h_max_reusable_secs 1800-3000` unchanged; the values follow Xray-core `18e2839` (XTLS/Xray-core#6376). An `xmux` section with at least one field set is still taken as written. Contains lx.5 (fork #30): `sing-box schema` no longer aborts on `option.AWGRange` and emits the full schema with the fork's keys; the command is unused by the AAR, config parsing and runtime untouched. Config schema unchanged; Java surface identical to lx.4 (javap diff over all 254 classes, 3512 lines — empty). AAR sha256 `7cd4c20c34b46b8a4515816e85037a11df8704faa2a2e3681792d874d2255ae9` (checked against the release `SHA256SUMS`). |
| **v1.14.2-lx.4** | **WG/AWG endpoint on/off at runtime** (§557). Fork SPEC 106 — `CommandClient.setEndpointEnabled(tag, enabled)` → `EndpointToggleResult.getState()`: a disabled endpoint puts its device down the way idle sleep does, drops its connections and rejects every dial with `WireGuard endpoint is disabled`; nothing wakes it until it is enabled again. `GetOutbounds` reports the new `endpointState = "disabled"`. gRPC errors: `NotFound`, `InvalidArgument` (not WG/AWG), `FailedPrecondition` (not started, closing), `Unavailable` (wake-up failed). Not persisted: a reload or apply starts every endpoint enabled, so LxBox re-applies its set of disabled tags after each core start within a VPN session and drops it when the VPN stops. The release also carries an OpenWrt installer the AAR does not use. Config schema unchanged, the contract does not move; Java surface additive — 253 → 254 classes, 3498 → 3512 javap lines, the whole diff being the `EndpointToggleResult` class (`getState`/`setState`) and `CommandClient.setEndpointEnabled(String, boolean)`. AAR sha256 `ddd266242ed236f028faa17942937475221931dda50a06fce031c6136e67fb10` (checked against the release `SHA256SUMS`). |
| **v1.14.2-lx.3** | **Vision on top of VLESS Encryption, XHTTP picks the HTTP version from `tls.alpn`** (§544). Fork SPEC 105 (fork #29) — a VLESS node with both `flow: xtls-rprx-vision` and `encryption` (`mlkem768x25519plus…`) failed on every dial with `vision: not a valid supported TLS connection: *encryption.CommonConn`; Vision now runs on the encryption layer the way Xray does, on any transport, XHTTP included. LxBox keeps `flow` on such nodes since §544 (contract 1.1.55, `relation.unless_set`). Contains lx.2, fork SPEC 104 — XHTTP chooses HTTP/1.1, HTTP/2 or HTTP/3 from `tls.alpn` like Xray: `["h3"]` → HTTP/3 over QUIC through the same `detour`, `["http/1.1"]` and cleartext → HTTP/1.1 (cleartext was h2c), REALITY → always HTTP/2 (an `alpn` without `h2` is replaced with a warning), otherwise HTTP/2 as before; no new keys, so an `alpn` that was silently ignored on an XHTTP node now changes its HTTP version. lx.2 also carries the Windows `lxd` service (SPEC 103), which the AAR does not use. Config schema unchanged; Java surface identical to lx.1 (javap over all 253 classes: 2932 signature lines in both, empty diff). AAR sha256 `42474da0956c429b020e12d439b4ae60670b59a6e21d474a87afe633d7ac979c` (checked against the release `SHA256SUMS`). |
| **v1.14.2-lx.1** | **The root `lx` block, lazy WG build, a quieter AWG log and the upstream 1.14.2 sync** (§535). Fork SPEC 098 — every global knob of the fork moves into a root `lx` block: the three SPEC 020 idle keys become `lx.wg.idle_suspend` / `_reachable` / `_teardown`, keeping their semantics; `route.lx_idle_*` is accepted for one release with a WARN per key, and the same key in both places with different values is a start error. `lx.naive` is reserved for SPEC 096. Fork SPEC 097 — `lx.wg.lazy_build`, `lx.wg.build_max` and `lx.wg.build_overflow` (LxBox writes none by default), plus `endpointState` / `idleSinceSeconds` per WG/AWG endpoint in `GetOutbounds`. Fork SPEC 101 — `disabled UDP GSO` is no longer logged as an error on AWG nodes (LxBox #95). Fork SPEC 102 — upstream sing-box `v1.14.2`: the network state is reset only on a real interface change (`route/network.go` rewritten), so a Wi-Fi ↔ mobile switch no longer churns the tunnel; hysteria2 realm; `resolved` D-Bus. New config keys, so the contract moves with the pin; Java surface additive — 253 classes in both, 3494 → 3498 signature lines, the whole diff being four accessors on `OutboundGroupItem` (`EndpointState`, `IdleSinceSeconds`). |
| **v1.14.1-lx.10** | **Upstream sync to v1.14.1 + 34 commits, and Node diagnostics no longer crashes the app on a NaiveProxy node** (§526). Fork SPEC 095 — the initial handshake of a WireGuard/AWG peer given by a domain name completes on the first attempt (before: the attempt was lost, `handshake did not complete after 5 seconds, retrying` in the log, 5.4–5.7 s to switch to such a node); the wireguard-go fork is re-based onto v0.0.7 and the sing-tun fork onto the upstream pin, all fork patches carried over. HTTP/2 error types now go through the upstream `baderror.WrapH2` mapping in the v2ray HTTP and gRPC-lite transports (our wrappers for those two removed, XHTTP keeps its own), plus upstream fixes for DNS timeouts under query deduplication, temporary IPv6 rotation, half-close through connection wrappers, a read-loop spin, a corrupted cache file and the OOM report on clean shutdown; `sing-mux` v0.3.8. Fork SPEC 099 — with the tunnel up, diagnostics on a `naive` node read the remote address of a Cronet connection, which has none, and the nil dereference killed the process; the probe now returns status, body and time as for any other node and leaves `remoteAddr` empty. `option/` untouched, so config schema, wire format and tag sets are unchanged; Go 1.26.8; Java surface gains exactly one additive method, `Libbox.hasTunInbound(String)` (javap over all 253 classes: 3493 → 3494 signature lines, that one line the whole diff), which LxBox does not call. |
| **v1.14.1-lx.9** | **The XMUX breaker no longer counts a local cancellation as a failure** (§522). Fork SPEC 094 (LxBox issue #148) — closing the http2/h1 response body ourselves, which is what a node switch or an xhttp session retirement does, reached the read side of the xhttp connection as `context.Canceled` / `net.ErrClosed`. The breaker read that as a broken stream: one `ERROR connection download closed: http2: response body closed` per request plus an XMUX session marked failing and evicted, on a node that was fine. lx.9 recognises the local cancellation at the xhttp-conn boundary and neither logs nor counts it; a genuine remote break is reported as before. `option/` untouched, so config schema, wire format, tag sets and submodules are unchanged; Go 1.26.8; Java surface identical to lx.8 (javap diff over all 253 classes — empty). |
| **v1.14.1-lx.8** | **gRPC `service_name` as a request path** (§468). Fork SPEC 093 — a `service_name` with a leading `/` is Xray's absolute-path notation: the core escapes it segment by segment, reads the last segment as the stream name and drops a `|…` tail, so `/a/b/Tun` reaches the wire as `/a/b/Tun` and `/a/Stream` as `/a/Stream`. Without a leading `/` the old behaviour stands — one escaped segment plus the core's own `/Tun`. This removes the reason for the §464 normalisation, which only ever fixed the single-segment form and would now strip a `/` the core expects: contract 1.1.3 drops the rule, and the value goes to the core verbatim on every input. Wire format, config schema, tag sets, toolchain and submodules unchanged; Java surface identical to lx.7 (javap diff over all 253 classes — empty). |
| **v1.14.1-lx.7** | **Validation and named entries in errors** (§462). Fork SPEC 092 — an initialization error now carries the type and the tag of the entry next to its index: `initialize outbound[0] vless[proxy-de-1]: invalid short_id`; six places (DNS server, endpoint, inbound, service, outbound, certificate provider), errors inside the constructors and the libbox API untouched. Came from a user request of 18.09 — LxBox shows the core's text as is, and a bare index names nothing. Contains lx.6, fork SPEC 091 — `tuic.udp_relay_mode` no longer accepts any string it is given (`unknown udp_relay_mode: X (expected native or quic)`), and the masque `uri` is validated against `standard`. Wire format, config schema, tag sets, toolchain and submodules unchanged; Java surface identical to lx.5 (javap diff over all 253 classes — empty). |
| **v1.14.1-lx.5** | **REALITY `short_id` hotfix** (fork SPEC 090): a `short_id` longer than 16 hex characters is rejected with `invalid short_id` before decoding, on the client and on the server; until lx.5 it panicked with `index out of range` inside `hex.Decode` writing into an `[8]byte`. Found by the contract's DRIFT inventory (§461). Wire format, config schema, tag sets, toolchain and submodules unchanged; Java surface identical to lx.4 (javap diff over all 253 classes — empty). |
| **v1.14.1-lx.4** | **REALITY: fragmentation and `key_share`.** Fork SPEC 088 — `tls.fragment` / `tls.record_fragment` now apply to REALITY as well: until lx.4 the REALITY client built its handshake on the bare socket and skipped them silently, including the automatic `record_fragment` under a `detour`. Fork SPEC 089 — a per-node `tls.reality.key_share` (`hybrid` \| `classical`), an unknown value rejects the whole config; LxBox emits it from §457. Wire format, tag sets and toolchain unchanged; Java surface identical to lx.3 (javap diff over all 253 classes — empty). |
| **v1.14.0-lx.39** | **SOCKS5 UDP hotfix** (fork SPEC 085): a UDP ASSOCIATE reply with `BND.ADDR` `0.0.0.0`/`::` no longer makes the client dial the relay at the local system — the proxy server address is used instead. Java surface identical to lx.38. |
| **v1.14.0-lx.38** | **Tailscale in the AAR** — `with_tailscale` plus the `ts_omit_*` trims (§435, contract ## 13, D-103): the `tailscale` endpoint and the `tailscale` DNS server type; AAR +2.58 MB, build time unchanged. Plus the SPEC 084 hotfix (ABBA deadlock of nested selectors, fork issue #20). Upstream base of lx.37 (`upstream/stable` v1.14.0 + 33). Java surface unchanged from lx.36. |
| **v1.14.0-lx.37** | Upstream sync: `upstream/stable` b7eb49bb8 (v1.14.0 + 33), submodules wireguard-go v0.0.6 / sing-tun v0.9.3. No config changes. AAR still without Tailscale. |
| **v1.14.0-lx.36** | Hotfix: REALITY nodes on Xray-core ≥ v26.9.8 work again — the core no longer strips the `X25519MLKEM768` key share the server now requires, and derives the auth key the way the server does (core SPEC 083); servers before v26.9.8 unaffected. Only `chrome` fingerprints carry the key share — LxBox 2.23.2 emitted `chrome` for any REALITY node (§281); since 2.24.0 an explicit fingerprint goes into the config as is, with a warning on the node (§444). Same upstream base as lx.34. |
| **v1.14.0-lx.35** | Hotfix for fork issue #14: XHTTP behind a CDN that resets HTTP/2 streams could pin the CPU at 100 % until restart — the `http2.StreamError` type no longer leaks out of XHTTP / HTTP / gRPC-lite conns into an HTTP/2 client running through the outbound (core SPEC 082). Same upstream base as lx.34. |
| **v1.14.0-lx.34** | The upstream **1.14.0 stable** base (plus 16 post-release commits): a URL test can no longer hang on an unresponsive node (a 15 s deadline per probe), a manual test now probes every node of a group and recurses into nested groups, `_dns.*` SVCB discovery queries get an empty NOERROR so browsers cannot bypass the tunnel over DoH, inverted DNS rules with rule-set address filters match again, QUIC throughput on TUIC/naive survives an idle period, and sing-tun keeps a separate TCP NAT table per address family. Configs unchanged. Java surface: additive only (see the pin section) |
| **v1.14.0-lx.33** | AmneziaWG 3.0/3.1 (§421): AWG 3.x root keys on the `wireguard` endpoint (`header_protection_key`, `content_padding_addition`, ranged timings, `random_trailers`, `disable_cookies`) and a ranged `persistent_keepalive_interval`; `lx.32` introduced the fields, `lx.33` fixes data-packet reception under `random_trailers`. Cores ≤ `lx.31` reject such a config as a whole. Java surface: unchanged |
| **v1.14.0-lx.30** | DNS over an XHTTP `detour` fixed: `udp`/`tcp`/`tls` DNS servers behind a `detour` to a VLESS+XHTTP node died on the first query with `write request: context canceled` — red URL tests for `masque`/`wireguard` nodes probed by domain (green by IP), and a dead system DNS over TUN with the tunnel alive. `DialContext` for `stream-one`/`stream-up` now returns only after the HTTP layer accepts the request body, so the pool cancelling its dial context no longer tears the connection down. Java surface: additive only (see the pin section) |
| **v1.14.0-lx.29** | SPEC 076/059 — XHTTP no longer pins the CPU at 100% when the path resets streams: an xmux circuit breaker (3 consecutive stream failures retire a connection, 100 ms→3 s backoff before a new transport, success counted as *data* not headers). `packet-up` uploads survive a graceful `GOAWAY` (`GetBody` set, so HTTP/2 can retry transparently). A `stream-up` pool leak fixed — the release handle was accepted but never stored, so `openUsage` grew monotonically |
| **v1.14.0-lx.28** | MASQUE `vhttp: auto` becomes the **default** (SPEC 074) — an empty `vhttp` self-rescues into h2 behind a TCP-only hop instead of hanging to the dial deadline; explicit `h3`/`h2` still pin the mode. XHTTP `session_table` / `session_length` (ported from Xray) replace the dashed-UUID session id with a random string of a chosen alphabet/length — purely client-side, and configuring one without the other is an error. Chain per-position runtime toggles (SPEC 075) with cache-file persistence by position tag: this is where the additive Java surface comes from (`ChainPosition.disabled`, `ChainToggleResult`, `CommandClient.setChainPositionEnabled` / `getChainCloneConfig`); LxBox binds none of it |
| rc.15 → rc.16 (§214) | XHTTP SPEC 002 v2 fields (otherwise an unknown field kills the config) |
| rc.18 (§215) | SPEC 020 idle-suspend (`route.lx_idle_suspend`) |
| rc.19 | idle-suspend behind `with_lx_idle_suspend` (mobile-only, see gotcha 1) |
| rc.20 | The XHTTP GET→POST soft fallback (duplicating §217); a udpnat2 buffer fix; an upstream sync |
| **v1.14.0-lx.1** (stable) | The first stable release of the `lx-1.14` branch (rc.16→rc.22): the MASQUE outbound (§130) and stabilisation; shipped with LxBox v2.9.0 |
| **v1.14.0-lx.11** (stable) | The AWG-over-WireGuard guard was removed (SPEC 007) — AWG-over-AWG/WG now comes up. Device-verified on CPH2411. (The intermediate lx.2…lx.10: idle-suspend L3, the balancer, Force IPv4, the memory limit, AWG padding and reserved-clear fixes — see `docs-lx/lx-changelog.md` in the core) |
| **v1.14.0-lx.14** (stable) | SPEC 030 — Stop no longer hangs for 10+ seconds with many WG/AWG endpoints (silencing the tick, closing UDP sockets upfront, aborting the in-flight wake, and a concurrent close). The core half of §287. Upstream base `alpha.47`. AAR build tags unchanged. (The intermediate lx.12/lx.13 — see `docs-lx/lx-changelog.md` in the core) |
| **v1.14.0-lx.15** (stable) | SPEC 002 — XHTTP behind a reverse proxy: `path` is preserved as-is, and the trailing slash is stripped only on the bare-path stream-one request. Plus a merge of upstream `testing` (the async DNS refactor, a WG detour fix, OpenConnect auth-challenge). Upstream base `alpha.48`. AAR build tags unchanged. Device-verified on CPH2411 (2026-07-21) |
| **v1.14.0-lx.25-rc.3** | SPEC 060 — `record_fragment` turns itself on when an outbound dials through a `detour`. The symptom: `MASQUE detour VLESS` hung for about 15 s and died with `tls handshake: EOF`. The cause is that the lower leg sends our ClientHello under its own name, and when the PMTU beyond that leg is smaller than the ClientHello the packet is lost silently (the ICMP “fragmentation needed” never reaches the client). The threshold is purely about size (1488 B gets through, 1502 B does not) and belongs to the path rather than the protocol; it reproduces with bare `curl`. There is a single injection point, `NewClientWithOptions`, before the engine is chosen, so STD/uTLS/REALITY get the same default. ⚠️ It changes the behaviour of ANY outbound with a `detour`, not just MASQUE. An explicit user choice wins and `fragment: true` is not upgraded; only the first TLS record is rewritten; the direct path is unaffected. SPEC 021 — MASQUE h2 moved onto the shared `common/tls` (it was the only outbound bypassing the shared layer: a bare `crypto/tls.Client` for the sake of pinning the endpoint's ECDSA key), with the pinning moved on top of the shared client; h3 untouched. The Java surface did not change — `classes.jar` is byte-identical to rc.1, no `javap` diff needed. ⚠️ rc: a device run over detour configs in general, plus a check that an explicit `fragment: true` is not upgraded |
| **v1.14.0-lx.25-rc.1** | SPEC 058 — `GetURLViaOutbound`: a diagnostic HTTP GET through a node by tag, returning the response BODY (exit IP, geo, `warp=`), without switching the active selector. The consumer is §392 (the Diagnostics tab). The Java surface **did change**: `+GetURLResult`, `+HTTPHeaders`, `CommandClient.getURLViaOutbound`. ⚠️ GOTCHA: the getters on `GetURLResult` carry **no `get` prefix** (`content()`, `status()`, `elapsedMs()`) — gomobile strips it when the Go field does not start with `Get`. GET only; `maxBytes` 0 → 256 KiB (1 MiB ceiling, truncation = `Truncated`); a non-2xx is a result, not an error; `RemoteAddr` is the address from inside the tunnel, not the exit IP; `ElapsedMs` is not written into the urltest history. ⚠️ rc: the field check from a device is not closed in the core's criteria |
| **v1.14.0-lx.24-rc.2** (v2.20.7) | Catching up with upstream (19 commits on the `v1.14.0-beta.9` base) plus the go1.26.5 toolchain, following upstream (SPEC 044). No changes to the lx-layer code. From the upstream tail: the local transport's DNS caches are partitioned by interface signature; the WG handshake resolves every address of a domain peer and races them (`SetEndpointResolver`); hijacked DNS carries process info; plus fixes to reset network, FakeIP async-save, the Android process finder and unbounded allocations on a malicious SRS. The submodules were rebased before the core (sing-tun plus SPEC 040, wireguard-go plus AWG2/SPEC 041). The Java surface did not change — `classes.jar` is byte-identical to lx.22. ⚠️ rc: the core's release notes require a device run (tunnel/DNS/URL test/WG/AWG) before lx.24 is promoted to stable. lx.23 and lx.24-rc.1 concern the desktop `lxd` daemon and do not affect Android |
| **v1.14.0-lx.22** (v2.20.6) | SPEC 054 — `least_test` reacts to failures of real dials (a “the path is dead” penalty, a fallback dial through the best candidate, emergency ranking at three penalties on the leader). SPEC 053 — REALITY declares `minClientVer` 26.3.27: Xray since v26.7.11 silently serves the camouflage site on a mismatch. The Java surface is unchanged (226 classes, a 0-line javap diff) |
| **v1.14.0-lx.21** (v2.20.5) | SPEC 052 — a `C.TCPTimeout` connect deadline (15 s) on netstack dials: the WG/AWG endpoint (`DialTCPWithBind`, whose stackDevice is shared by the per-connection dials of MASQUE) plus openvpn/openconnect/tailscale through the submodule's `gonet.DialTCPWithBind`. Previously the only boundary was gVisor's SYN backoff (1+2+4+8+16+32+64 = about 127 s; the `TCPSynRetriesOption` knob is dead in our gVisor pin), times N addresses for a domain via `DialSerial`. The symptom: a silent black hole (Wi-Fi cutting UDP to the node, a radio that has gone to sleep) reads as “everything hangs with no error”, leaving the group nothing to react to. 15 s rather than 5 because the budget is shared with the group's health check: a deadline below the probe's would give “the node passes probes but every user dial through it fails”. Measured: 2m07s → 15.05s. The Java surface is unchanged and no client changes are needed |
| **v1.14.0-lx.20** (stable, v2.20.5) | Promoting the `lx.20` branch to stable: substantively equal to rc.8, no code changes. For the branch's contents (SPEC 047 a crash on a network change at startup, SPEC 048 a crash on a connection to a dead node, SPEC 050 stuck node checks, SPEC 051 closing the gap to upstream — 217 commits on the `v1.14.0-beta.8` base) see the v2.20.4 entry in CHANGELOG |
| **v1.14.0-lx.19-rc.3** (v2.19.2) | SPEC 045 — a nil panic during a URL test of trojan/vless nodes with `tls.enabled:false` (the ping test killed the core). No client changes |
| **v1.14.0-lx.19-rc.2** (part of v2.19.2) | **SPEC 044** — an AAR built with Go 1.24 (as the CI did) killed ALL quic-go outbounds (hysteria2/tuic/masque-h3) on devices with a vendor kernel: every dial hung until `context deadline exceeded` and the ping test was permanently `-1`. The same source on Go 1.25 works. The fix is a toolchain change in the core's CI. The client half of the investigation is §341 (the Debug API `/action/quic-knobs`). ⚠️ an emulator with a generic kernel does NOT reproduce the defect |
| **v1.14.0-lx.19-rc.1** (part of v2.19.2) | SPEC 041 v2 — an early rebind (about 15 s instead of about 90) plus the event-driven nudge `CommandServer.RebindStaleEndpoints()`: it rebinds only provably dead sessions (no keypair, or a handshake older than 180 s) and is a no-op for the rest. The consumer is §340 (a wake nudge on `USER_PRESENT`). A new export on the Java surface |
| **v1.14.0-lx.18** (v2.19.1) | SPEC 032 — VLESS `encryption` (`mlkem768x25519plus`, a PQ layer inside VLESS): the field appeared in the core's schema and `security=none` nodes with the crypto layer came back to life. The client side is §335 (moving the field from the subscription into the config, plus the URI round trip). Measured on a device: +12 genuine nodes (ws 7/8, grpc 5/5), the subscription going from 42 to 53 out of 76. A config feature, so the Java surface is unchanged. ⚠️ a core older than lx.18 rejects a config with the field entirely |
| **v1.14.0-lx.17** (stable) | Promoting rc.1–rc.5 plus XHTTP fixes that never shipped in an rc: SPEC 042 (the gRPC Content-Type on streaming requests, parity with Xray) and SPEC 043 (the trailing slash of the `stream-one` path — the root of “the subscription's XHTTP nodes are dead”, a 404 turning into a hang). Device-verified, no client changes |
| **v1.14.0-lx.17-rc.5** (v2.19.0) | The 01.08 upstream sync on top of rc.4: naiveproxy v150, a DNS rule race (a completed rule blocked by one armed earlier), the WireGuard system device not configuring the interface's DNS, a TLS fragment on Windows without TCP estats, a routing loop on darwin. Plus device verification of SPEC 040. Does not touch the Java surface |
| **v1.14.0-lx.17-rc.4** (part of v2.19.0) | SPEC 041 — WG/AWG endpoints heal themselves after the device sleeps (a rebind with a fresh port once the handshake retries are exhausted, about 90 s; a manual `listen_port` disables the self-healing). SPEC 040 — the system TCP stack: the accept loop recreates a killed listener instead of exiting silently (sing-tun as a fork submodule); this closes the §047 failure of “the browser is dead, QUIC is alive”, with the errno on the device being `EINVAL` (§329). Both fixes are inside the core and do not touch the Java surface — no client changes |
| **v1.14.0-lx.17-rc.3** (v2.18.2) | SPEC 039 (rc.2) — rotation of the OOM/crash report archive: 32 directories / 64 MB, deleting by mtime (the device had accumulated 575 directories / 427 MB over 19 days). Plus **240 upstream commits** (URLTest requires history storage in the context). rc.3 — `Endpoint.Close()` returns the tun device's close error again. **The javap diff rc.1 → rc.3: no changes**, and no client changes were needed |
| **v1.14.0-lx.17-rc.1** | SPEC 038 — the fix for the fatal throw in `GetRunningConfig` (returning `RunningConfig` instead of a bare string; see the pin block above). **An API break:** the method's signature changed and the client must call `.content()` |
