# 822 — Network and key tools in Diagnostics

| Field | Value |
|-------|-------|
| Status | In progress: written; not checked on the emulator |
| Start date | 2026-12-26 |
| End date | — |
| Related specs | [013-DIAGNOSTICS](../features/013-DIAGNOSTICS/FEATURE.md), [027-DEBUG_API](../features/027-DEBUG_API/FEATURE.md), [url-check](../features/013-DIAGNOSTICS/FUNCTIONS/url-check.md) |

## Problem

The app does not answer everyday questions: is the clock right, which rule set
holds a site, who answered its DNS query and with what, where the site goes,
through which server it opens. A new WireGuard key or UUID has to be made
elsewhere. Owner, 2026-12-26: all six tools are needed, for a person and for the
assistant.

## Solution

Every tool only reads. The field names are shared with the desktop launcher; the
routes are in [`debug-api-reference.md`](../../api/debug-api-reference.md).

| Tool | Route | How it works |
|---|---|---|
| Exact time | `GET /diagnostics/time` | NTP; no answer — the `Date` header over HTTPS, accurate to a second. 30 s and more is out of the limit |
| Keys | `POST /diagnostics/keys` | X25519 pair, UUID v4, a public key from a private one. Nothing is stored |
| Rule sets | `POST /diagnostics/rule-sets` | the core reads the file (`inspectRuleSet`), the app compares the address |
| DNS | `POST /diagnostics/dns` | three answers side by side: the network's DNS past the VPN, the core, a chosen server |
| WHOIS | `POST /diagnostics/whois` | RDAP of the registry named by IANA; no RDAP — WHOIS, port 43 |
| Route | `POST /diagnostics/route` | the core's `MatchRoute`; the site is not opened |
| Exits | `POST /diagnostics/exits` | the core's connection test through the tag of each server |

- **Clock.** With a wrong clock no certificate is valid, and that is when the
  check is needed. A refused certificate is forgiven only if the phone's clock is
  outside its dates and the received date is inside them. The chain itself cannot
  be checked at another moment: Dart has no such call.
- **Rule sets.** A domain is compared by itself and by each of its addresses.
  A rule without a word about the address (only apps, ports or networks, with
  `invert` too) does not answer whether a site is there and is skipped.
  A rule of a set that also asks for a port, an app or a network gives
  `conditional`, not "no". At most 200 000 values of a list are read; past that
  an address that was not found gives `too_large`. FakeIP addresses are left out.
- **DNS.** With the VPN on the core takes over port 53, so the chosen server is
  asked over DoH by default, and a plain one is marked `intercepted`. The core
  answers for A, AAAA and HTTPS only. Before Android 10 the network's DNS gives
  only addresses, without TTL.
- **"Looks like tampering"** needs a clear sign: a private or stub address the
  chosen server does not confirm, or a certificate of another site at the address.
  Different answers alone are not one. A private address of a name the public
  server does not know belongs to a home device and is not a sign.
- **Exits.** By default 20 servers of the selected group, 3 at a time (the core
  takes 4, one place stays for the person), 10 s each, one byte of the body.
  The selected server goes first, then by known latency. Stop and the time limit
  return what is ready. Checks go through server tags, so no group changes its
  choice.
- **VPN off.** Time, keys, rule sets and WHOIS work in full; DNS lacks the core's
  answer; the route is unknown; exits check only the direct way.
- **Route** comes from the core's `MatchRoute` (SPEC 139 §3.7), with the inbound and
  the package of real traffic; DNS is asked as an app behind TUN does, otherwise
  rules by IP cannot be decided. A rule the core could not decide is named with the
  reason; a failed call shows its text. Rule sets are still compared by file: only
  the file tells a name from an address and shows other conditions of a set. The
  core answers for a set that is too large to read in full.

### Screens

The Diagnostics section is a list in three blocks instead of a row of tabs; the
owner approved the drawing on 2026-12-26. "Where it goes" belongs to the
address check, it is not a tool of its own.

### Address check

- Nothing is asked before the check: **Where it goes** appears after "Check the
  site" or Enter, and picking an address from the list only fills the field (owner,
  2026-12-26). It names the Direction and the server, the rule, the rule set by which
  it matched, the other sets that hold the address, the address from DNS. A new
  address, app or depth removes the result.
- The depth decides what is shown. Route: only "Where it goes", the site is not
  opened. DNS: only the address from DNS. Connection only and Full: "Where it goes", then
  DNS, Connection, TLS and Response; each step opens the core's stages.
- After a connection the block shows the way it really took (the `route`, `group`
  and `dial` stages); the arrow of its first row opens those stages. A different rule
  or Direction than `MatchRoute` answered goes into the copied report as one line;
  another server of the same group is balancing, not a difference.
- The core takes the earliest failure for the cause, so a DNS query of one type
  without an answer hides the real one. When another query gave the address, the
  cause is the first failure outside the app's DNS.
- The known reasons and finding details of the core are shown in words, an unknown
  reason as it is; unknown details stay in the copied report.
- The core starts TLS with the site together with the connection to the server, so a
  step is timed after the end of the one before; the arrow keeps the core's own
  times. An answer of DNS taken ready is marked "from cache".
- An address blocked by a rule is not a failure: "Blocked by the rule …", no steps
  after the route. A failure names the step and the cause in words.
- 403, 407, 429 and 451 — the site refused, 5xx — an error of the site; any other answer,
  401 and 404 too, means that the site was reached.
- The depth, headers and "From scratch" rows stay under a result, so a check can be
  repeated another way.

### Who receives the address

| Request | With the VPN on |
|---|---|
| DNS of the phone's network (`SystemDnsProbe`), "Directly" of the exit scan | always past the VPN |
| the core's DNS, checks through the servers, `MatchRoute` | by the core, as its rules say |
| the chosen DNS server, WHOIS and RDAP, the time, the certificate probe | the app's own traffic: through the VPN and the core's rules. L×Box left out of the VPN by the list of apps, or the proxy mode without a tunnel — past it |

- The screens that ask past the VPN say it before the check: the operator will see
  the name of the site. With the VPN off there is no such line.
- Debug API and the assistant: with the VPN on nothing goes past it by default. The
  untouched part has `outcome: not_asked` and empty fields; `system: true` (dns) and
  `direct: true` (exits) ask for it. Without `system` an app outside the VPN does not
  open the certificate probe either, its SNI names the site.
- Rule sets: the addresses of a domain are asked only when a set has IP conditions
  and does not hold the name itself; with the VPN on the core's DNS answers.

### Assistant

`private_key` and `uuid` reach the assistant as labels by the way the chat already
hides config keys. All routes are of the "read" class: no card.

A key made by `/diagnostics/keys` exists nowhere else, so the person sees it in
full, in the assistant's answer and in the opened step, with a "Copy key" button.
The server gets the label, the same one after the key is put into a server. The
copy of the whole conversation holds the label's name, not the key. The mark
"made in this chat" is an extra optional field of the saved label; an older build
does not read it and shows a name.

## Risks and edge cases

- The registered domain is found by asking the registry for three labels, then for
  two: there is no list of public suffixes in the app.
- The certificate probe connects to port 443 of the address that differs.
- A started check cannot be taken back from the core: after Stop up to three
  finish on their own within 10 s, their answers are dropped.

## Verification

Unit tests: false NTP, HTTPS, DNS and registry servers, a clock two years off, the
X25519 vector of RFC 7748, a stopped scan, an untouched choice of server, the VPN
off, the way of the connection against the answer of `MatchRoute`, a new key through the real path of a chat message.

Not checked on the emulator: the network's DNS past the VPN (`SystemDnsProbe.kt`),
rule sets and exits on a running core.

