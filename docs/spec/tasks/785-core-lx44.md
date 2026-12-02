# 785 — Core sing-box-lx v1.14.7-lx.44, then lx.45

| Field | Value |
|-------|-------|
| Status | Done |
| Start date | 2026-12-02 |
| End date | 2026-12-02 |
| Commits | see `git log --grep "(785)"` |
| Related specs | [KERNEL.md](../../KERNEL.md), tasks [778](778-network-quality-test.md) (Network Quality by the routing rules), [779](779-group-node-diagnostics.md) (Check of a manual group) |

## Problem

L×Box is pinned to `v1.14.6-lx.43`. The owner's plan of 02.12.2026 moves both
clients to the stable `v1.14.7-lx.44`
([release](https://github.com/Leadaxe/sing-box-lx/releases/tag/v1.14.7-lx.44)):
upstream base 1.14.7, a network quality test with an empty tag that follows the
routing rules (core SPEC 139 §3.6), a manual group unfolded to its node in the
connection test (SPEC 139 §4), the TUN accept loop that survives running out of
file descriptors (SPEC 040), and the 15 s limit for a silent SOCKS/HTTP proxy
kept by the fork (SPEC 161).

## Diagnosis

The bump by the `KERNEL.md` procedure:

- AAR `libbox-1.14.7-lx.44.aar`, sha256 `28c17cf7…598597d`, matches the
  release `SHA256SUMS`.
- javap over all classes of both `classes.jar` (lx.43 and lx.44) in one call:
  identical (265 classes of `io.nekohasekai.libbox`, 3866 lines). No bridge
  change.
- `cmd/internal/build_libbox` has no diff, build tags unchanged
  (`kCoreBuildTags` stays, `kCoreBuildTagsPin` moves).
- `option/` differs in one place: `fallback_delay` of route options also
  accepts a number. L×Box writes `fallback_delay` only inside `tls`
  (fragment) — no effect.
- `strings` of arm64 `libbox.so` reports `1.14.7-lx.44`.

Upstream 1.14.7 against the L×Box config:

| Upstream change | L×Box |
|---|---|
| TUN no longer hijacks DNS to port 53 on any address; only the TUN's DNS address is taken at the TUN level, the rest is caught by `hijack-dns` rules | Conditions below. No config change |
| auto-redirect marks back to `0x2023`/`0x2024`/`0x2025` | The marks apply only off Android (`!C.IsAndroid`); L×Box writes no marks of its own. No change |
| REALITY answers with an error at once when the server check fails | Faster failure of a broken REALITY node in Check and URL tests; nothing in L×Box waits on the old timing. No change |
| With `auto_detect_interface` the `route.default_interface` setting no longer overrides the detection | L×Box writes no `default_interface` (Android uses `auto_detect_interface`). No change |
| The Chrome uTLS fingerprint drops ALPS when ALPN has no `h2` | L×Box emits no ALPS; WebSocket nodes with `fp=chrome` just look more like Chrome. No change |

DNS through the tunnel, the conditions:

1. A query to the tunnel's own DNS address (the address the VPN gives Android
   as the DNS server) is taken by the TUN itself — as before, with any rule set.
2. A query to any other resolver on port 53 (an app with its own DNS, `8.8.8.8`)
   reaches the DNS engine only through the routing rules. Since 2.26.2 the
   template's hijack rule matches `protocol: dns` (set by the `sniff` rule) or
   `port: 53`, so it does not depend on sniffing.
3. The port-53 hijack that 1.14.7 removed existed only inside the
   `auto_redirect` branch of the TUN (root mode). Without root nothing changes;
   with `auto_redirect` a query to a foreign resolver now depends on point 2.
4. Exception: with the `hijack-dns` rule removed (Hijack DNS off), a query to a
   foreign resolver goes out as ordinary UDP by the routing rules instead of to
   the DNS engine.

Follow-up (02.12.2026, before the release 2.26.2): the template rule was
`{"protocol":"dns","action":"hijack-dns"}`, and `protocol: dns` comes only from
the sniffer. With Packet sniffing off and Hijack DNS on, a query to a foreign
resolver went past the DNS engine (DNS rules, FakeIP) — so without root already
on lx.43, with `auto_redirect` new on lx.44. The rule is now a logical «or»:
`{"type":"logical","mode":"or","rules":[{"protocol":"dns"},{"port":53}],"action":"hijack-dns"}`.
The core runs `hijack-dns` on any connection that matches the rule, marked as
DNS or not (`route/route.go`). The built config changes only in this rule
(goldens `avd_v0`, `rich_v0`).

## Solution

- `app/android/libbox.version` → `v1.14.7-lx.44`;
  `kCoreBuildTagsPin` (`core_chain_capability.dart`) moves with it.
- `docs/KERNEL.md`: the current pin, the list of pins, a version-history row.
- Network Quality, `Core: routing rules` — in task 778 (follow-up section).
- Check of a manual group — in task 779 (risk closed).

## Risks and edge cases

- RPM by the routing rules is 21–38 % lower than through a node (the core's
  measurement): the node setup lands in the TLS time. Expected, decided by the
  owner; the UI does not explain it.
- File-descriptor exhaustion on a device was not run by the core and is not run
  here.

## Verification

- CI green on `develop`.
- Emulator (qa-emulator), CI build with lx.44: VPN start, DNS (browser, a query
  to a foreign resolver), Network Quality by the rules and through a node, STUN,
  Check of an auto and a manual group, `strings libbox.so` in the APK.

Result (emulator, 02.12.2026, CI build-fast dev.83 of `5f2551a93`): passed, no defects.
`libbox.so` and `/device` report `1.14.7-lx.44`; start, two stop/start cycles and a node
switch clean, crash buffer empty; DNS — URL Check 200, queries to `8.8.8.8:53` and
`1.2.3.4:53` answered by the core's DNS engine (`dns: exchanged/cached`, no direct `:53`
connection); Network Quality by the rules and through a node, STUN, Check of an auto and a
manual group — see tasks 778 and 779.

## Follow-up: lx.45 (02.12.2026)

The release 2.26.2 ships on lx.45 instead of lx.44. Over lx.44 the core adds
one method, `CommandClient.clearDNSCache()` (core SPEC 172): it clears the DNS
cache of the running core without a restart. The launcher uses it. At first LxBox
kept its own path (delete `cache.db`, reload the core); the emulator showed
that this also resets a node chosen by hand in a Direction, so the button now
calls the core method — task 263, section 5. The other change, the macOS
13.0 target of the darwin binaries, does not touch Android. javap: only
`clearDNSCache` added; `build_libbox` and `option/` have no diff; `libbox.so`
reports `1.14.7-lx.45`. Details in [KERNEL.md](../../KERNEL.md).

Emulator check (qa-emulator): VPN start, DNS, Network Quality by the rules,
Check of a group, reopening the window right after Back (task 786), Masquerade
with an unsaved Tag (task 788), the core version in the APK.

Result (emulator, 02.12.2026, CI build-fast dev.100 of `65bb01a0c`): passed, no
regressions. `libbox.so` and `/device` report `1.14.7-lx.45`; start, stop/start,
node switch clean; DNS queries to `8.8.8.8:53` answered by the core's DNS
engine; Clear DNS cache reloads the core and the VPN comes back; Network Quality
by the rules and its first run in a fresh window during the auto ping; Check of
a manual group names the node; reopening after Back 3 of 3 clean; Masquerade
closed while the Tag is unsaved. Found, not new: Clear DNS cache also reset a
manual node choice in a Direction to its first item, because `cache.db` holds
the selector choices too — fixed in task 263, section 5.

## Unresolved / follow-up

None.
