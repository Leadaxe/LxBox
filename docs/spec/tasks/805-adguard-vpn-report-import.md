# 805 — Server from an AdGuard VPN diagnostics report

| Field | Value |
|---|---|
| Status | Done — emulator-verified on #3325 / #3329 (2.26.4-dev.100) |
| Date | 2026-12-11 |
| Related tasks | 717 (`tt://` links), contract 1.1.176 (TrustTunnel subscription, `container_link`) |
| Source | Owner, 2026-12-11: a community guide on moving AdGuard VPN (free plan included) to L×Box by copying four lines of the app's diagnostics report into a hand-made JSON |
| Owner decision | 2026-12-11: "да, передавай" |

## Problem

AdGuard VPN servers speak TrustTunnel, and the core runs it. To use them a
person opens AdGuard VPN → Settings → General → Advanced → Diagnostic data,
finds four values in a long report and types them into a JSON template.
Typical mistakes from the guide: the e-mail put as the login (error 407),
`insecure` left out (certificate check fails). L×Box already reads `tt://`
links and TrustTunnel subscriptions, but not this report: pasted as is, it
finds nothing.

## Solution

Contract 1.1.214: source kind `adguard_vpn_report`, unwrapper `label_records` (MAPPER_ENGINE §2.2); the report is recognised by its `Token:` and `Auth token:` lines, block headers optional.

The report pasted as a whole — into Add server, a folder, anywhere a pasted
source is accepted — becomes one TrustTunnel server. No line has to be
picked out by hand.

### Input (real report, values masked)

```
Tokens
VPN Token
Token: 00000000-0000-4000-8000-000000000000
Expiration time: 17.11.2126 14:29:02
...
Credentials
Auth token: xxxxxxxxxxxxxxxx
...
License status: VALID

Current connection
Location
Location ID: Z2JfbG9uZG9u
Country: Великобритания
City: Лондон
Premium only: false
Domain name: asset-7.example.com
Connected IPv4: 203.0.113.10
Connected IPv6: —
Active relay address: null
Remote identifier: dtpt-gb-lhr-04-xxxxxxxx.adguard.io

Protocol: HTTP/2
...
General info
Username: someone@example.com
Application id: 0000000000000000
Operating mode: VPN
```

Two real reports (London, Milan, same account, 2026-12-11): `Token` and
`Auth token` are the same, `Domain name`, `Connected IPv4` and
`Remote identifier` change, `Location ID` decodes to `gb_london` /
`it_milan` (base64 with padding `=` in the second one).

The app's "copy" puts the report between two lines of three backticks
(a Markdown code block), and that is how it comes pasted: the fence lines are
part of the input and must not break detection. A paste with or without them,
or with the fences kept around several reports, reads the same.

Labels are English even when the app runs in Russian; only values (city,
country, units) follow the app language. Detection goes by labels.

### Output

```json
{
  "type": "trusttunnel",
  "tag": "🇬🇧 Лондон",
  "server": "203.0.113.10",
  "server_port": 443,
  "username": "00000000-0000-4000-8000-000000000000",
  "password": "xxxxxxxxxxxxxxxx",
  "tls": {
    "enabled": true,
    "server_name": "asset-7.example.com",
    "insecure": true
  }
}
```

| Server field | Taken from |
|---|---|
| `server` | `Connected IPv4` |
| `server_port` | always 443 |
| `username` | `Token` in the `Tokens` block |
| `password` | `Auth token` in the `Credentials` block |
| `tls.server_name` | `Domain name` |
| `tls.insecure` | always `true`: the certificate is issued to the service name (`Remote identifier`), not to `Domain name` |
| `quic` | `true` only when `Protocol` is `HTTP/3` |
| name | flag from `Location ID` (base64 of `gb_london` → GB) + `City`; no `Location ID` → `City` alone |

Never used: `Username` (the e-mail is not the login), `Application id`,
`Connected IPv6`, expiry times, traffic counters. They are not stored either:
the report is turned into a `tt://` link with the fields above, and that link
is the server's origin — the way a TrustTunnel subscription object is handled
(`container_link`, contract 1.1.176). The e-mail never reaches L×Box storage,
a share link or a debug dump.

`detour` is not set. Whether the server needs to go out via WARP, and what
the user's WARP server is called, is the user's choice, as today.

### Several reports in one paste

Each report starts with the `Tokens` line. Several reports pasted together
(one per location) give one server each — a folder of countries in one paste.

### Refusals

| Case | Result |
|---|---|
| No `Connected IPv4` or it is `—` (not connected when the report was taken) | server not made, `field_missing`: connect in AdGuard VPN first |
| No `Token` or no `Auth token` | server not made, `field_missing` |
| `Active relay address` is not `null` | server made from `Connected IPv4`, warning that AdGuard was connected through a relay |
| `License status` other than `VALID` | server made, warning that the account may be cut off |

## Where the work goes

The rule is part of the shared contract (a new source kind, like the Amnezia
`vpn://` link and the TrustTunnel subscription object), so the request goes
to the launcher's contract first, then L×Box takes the contract sync. Both
apps learn the report. Corpus cases use masked values only — the real report
the owner sent holds live account tokens and an e-mail.

## Risks and edge cases

- The report format is AdGuard's, undocumented, and may change in any update
  of their app. Then the paste is refused with "not recognized"; nothing
  breaks, the rule needs a fix.
- The tokens give access to the AdGuard account. L×Box only reads them into
  the server, as with any pasted server.
- After the user signs out of AdGuard the tokens change; the server stops
  with 407 and the report has to be pasted again.

## Verification

Contract corpus: the real report (masked), HTTP/3 variant, two reports in one
paste, no `Connected IPv4`, relay set. Emulator: paste the report into Add
server, the server appears with the expected fields and connects (via WARP if
the bench network blocks AdGuard addresses).

## Defaults taken during implementation

- The relay and license warnings are set when the report is pasted. The
  server is stored as its `tt://` link, so after a restart the server is
  read from the link and these two warnings are gone.
- The pasted report is not stored: Add server keeps the `tt://` link(s)
  (several reports — one server record with a link per report, named by
  its first node, as a paste of several links; not a file subscription,
  whose name would be the internal `file:<uuid>`), a folder keeps one
  link per member, a source edited by hand keeps the links too.
- The "paste from clipboard" button previews the report (and a TrustTunnel
  subscription object) as a TT link: name, server:port, `× N` for several,
  refused records in the dropped list (PM, 2026-12-11).
- A pasted text that gives no server is refused with "No servers found in
  input"; "No valid outbounds in JSON" stays for JSON pastes (PM,
  2026-12-11). A pasted report that gives no server shows the refusal
  code's own text in the app language instead (contract 1.1.214): no
  Connected IPv4 or Domain name — `adguard_not_connected`, "AdGuard VPN was
  not connected when the report was taken…".

## Unresolved / follow-up

- Checking the certificate against `Remote identifier` instead of
  `insecure: true` needs the core to take a separate verification name from
  SNI; out of scope.
