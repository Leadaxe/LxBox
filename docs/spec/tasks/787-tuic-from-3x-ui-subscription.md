# 787 — TUIC node from a 3x-ui subscription is not added

| Field | Value |
|-------|-------|
| Status | Blocked (waiting for the reporter) |
| Start date | 2026-12-02 |
| End date | — |
| Commits | `docs(787)` — this file |
| Related specs | — |

## Problem

GitHub issue #199 (opened 2026-11-06): a 3x-ui subscription with a TUIC
server does not give the TUIC node. The other server types from 3x-ui
subscriptions (vless, hysteria, awg) are parsed. The same TUIC server
added by hand (QR code, paste) works. The reporter gave a test
subscription URL (in the issue) that holds exactly one TUIC server.
The L×Box version and the 3x-ui version were asked for twice and are
still not given.

## Diagnosis

### The response

The URL was fetched on 2026-12-02 with four User-Agents (none,
`v2rayN/7.0`, `LxBox-android/2.26.1`, and several other clients) and once
with the HWID headers L×Box sends (`x-hwid`, `x-device-os`, `x-ver-os`,
`x-device-model`). Every response is the same 199 bytes:

- `HTTP 200`, `Content-Type: text/plain; charset=utf-8`;
- headers `Profile-Title: base64:…`, `Profile-Update-Interval: 6`,
  `Subscription-Userinfo: upload=…; download=…; total=0; expire=0`,
  `Announce: base64:…`, `Hide-Settings: 1`;
- the body is one plain `tuic://` line with a trailing newline, not base64,
  not JSON.

Form of the line (UUID, password, address, SNI and name replaced; the
UUID is a valid 36-character hyphenated UUID, the password is 16
lowercase alphanumerics):

```
tuic://00000000-0000-4000-8000-000000000000:abcdefgh12345678@203.0.113.7:22443?allow_insecure=0&alpn=h3%2Cspdy%2F3.1&congestion_control=bbr&sni=example.org&udp_relay_mode=native#node-name
```

### Each step on 2.26.1 (HEAD `826e09e30`)

Run with the real response (kept outside the repository), contract
registry and mapper drafts loaded as in the app:

| Step | Code | Result |
|------|------|--------|
| Body detection | `decode()`, `app/lib/services/parser/body_decoder.dart` | `UriLines`, one line |
| Scheme lookup | `registrySchemeType()` in `parseUri()`, `app/lib/services/parser/uri_parsers.dart` | `tuic` known to the registry (`assets/contract/registry/protocols/tuic.json`) |
| Line parse | `parseAll()`, `app/lib/services/parser/parse_all.dart` | one `TuicSpec`, no warnings, nothing dropped |
| Network fetch and parse | `parseFromSource(UrlSource(...))`, `app/lib/services/subscription/sources.dart` | the live URL gives one `TuicSpec` |
| Adding the subscription | `SubscriptionController.addFromInput(url)` with the real body and headers | entry with 1 node, status ok, nothing disabled |
| Config build | `SubscriptionController.generateConfig()` | the `tuic` outbound is in the config |

The emitted outbound is the same for a subscription node and for a node
added by hand: `type tuic`, `uuid`, `password`, `congestion_control bbr`,
`udp_relay_mode native`, `tls.server_name`, `tls.alpn [h3, spdy/3.1]`.

### Leads ruled out

- The panel does not route by User-Agent or HWID: the body never changes.
- Without a loaded registry the line gives `scheme_unsupported` and zero
  nodes, which is exactly the reported symptom. In the app this cannot
  hit TUIC alone: every scheme goes through the same registry lookup, the
  fetch-and-parse worker receives the registry snapshot from the main
  isolate (`ParseEnvSnapshot`), and vless from the same panel is parsed
  for the reporter.
- No commit since 2026-10-20 in the parser, the subscription fetch or the
  contract mirror touches TUIC, `alpn` splitting, `allow_insecure` or
  `udp_relay_mode`, so no fix between the reporter's version and 2.26.1 is
  visible either.

## Solution

None. The loss is not reproduced on 2.26.1 with the reporter's actual
response, and there is no code or contract change to make.

## Risks and edge cases

The checks ran in unit tests on the host, not on a device. Device-only
causes stay open: the subscription fetched through a running tunnel or
a different network, an older app version, a custom User-Agent or a
per-subscription identity, the node turned off by the core-rejection
safeguard after a start, or the reporter looking at a different
subscription than the test URL.

## Verification

Probe tests (not committed) on the steps in the table; all gave one TUIC
node and a config with the `tuic` outbound.

## Unresolved / follow-up

Questions for the reporter:

1. The L×Box version.
2. What the subscription entry shows after adding: `0 servers`, an error
   text under the field, or the subscription with the TUIC node hidden or
   turned off.
3. Whether a custom User-Agent or HWID sending is set (App settings or the
   subscription's own settings).
4. Whether the subscription is added while the VPN is on.
