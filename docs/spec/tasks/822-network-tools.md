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
| Route | `POST /diagnostics/route` | the core's connection test, depth "route"; the site is not opened |
| Exits | `POST /diagnostics/exits` | the core's connection test through the tag of each server |

- **Clock.** With a wrong clock no certificate is valid, and that is when the
  check is needed. A refused certificate is forgiven only if the phone's clock is
  outside its dates and the received date is inside them. The chain itself cannot
  be checked at another moment: Dart has no such call.
- **Rule sets.** A domain is compared by itself and by each of its addresses.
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
  answer; the route shows only DNS; exits check only the direct way.
- **`MatchRoute`** (core SPEC 139 §3.7) names the rule and the chain at once, for
  the address DNS gave, as for an app behind TUN. The route comes from it when the
  core knows the call; otherwise from the connection test. Rules it could not
  decide are shown with the reason. Rule sets are still compared by file: only the
  file tells a name from an address and shows other conditions of a set. The core
  answers for a set that is too large to read in full. The Kotlin side waits for a
  core AAR that has the call.

### Screens

The Diagnostics section is a list in three blocks instead of a row of tabs; the
owner approved the drawing on 2026-12-26. "Where it goes" is the start of the
address check, not a tool of its own. The way is counted on Enter or after 0.8 s
of silence; a new count cancels the old one. The depth, headers and "From
scratch" rows stay under a result, so a check can be repeated another way.

### Who receives the address

The Debug API help names the receiver: NTP servers of Cloudflare, Google and
pool.ntp.org and the sites of Cloudflare, Google and Yandex (time); the network's
DNS, the core's DNS and the chosen server, Cloudflare by default (DNS); the
registry of the zone or network (WHOIS).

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
off, a new key through the real path of a chat message.

Not checked on the emulator: the network's DNS past the VPN (`SystemDnsProbe.kt`),
rule sets and exits on a running core.

## Unresolved / follow-up

- `ccMatchRoute` in Kotlin: the pinned AAR (3b497e6ce) is built before the call was
  added (b6297c69c).
