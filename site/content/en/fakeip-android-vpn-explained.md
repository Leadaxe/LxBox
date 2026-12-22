---
title: What is FakeIP? 198.18.x.x addresses in an Android VPN
desc: Why apps see 198.18.x.x addresses with FakeIP, what it changes in DNS and routing, when to turn it on in L×Box for Android, and what it can break.
card: What the 198.18.x.x addresses mean, when FakeIP helps, and what stops working with it.
route: app → fake address 198.18.x.x → L×Box finds the name → rule by domain → server
topic: setup
kind: article
order: 1060
date: 2026-12-23
related: dns-leak-android-vpn, split-dns-android-vpn, app-not-working-with-vpn-ipv6-https-records
---
# What is FakeIP and why do I see 198.18.x.x addresses?

FakeIP is a DNS mode of VPN clients built on sing-box. An app asks for the address of a site and gets a
substitute at once, for example `198.18.0.7`. The client remembers which name stands behind it
and connects by that name. In L×Box FakeIP is a ready-made preset and is off after a fresh
install. You need it when rules by domain must know the exact name or when DNS queries should not
go out ahead of the tunnel.

## How it works

1. An app asks: what is the address of `example.com`?
2. L×Box answers with a free address from its pool and writes down the pair "address, name".
   No query goes to the network.
3. The app opens a connection to the fake address.
4. L×Box finds the name by the address, picks a rule by domain and sends the connection to the
   chosen server.
5. The real address is found after that. With VLESS, VMess, Trojan, Shadowsocks and SOCKS the
   server receives the name and resolves it itself.

The IPv4 pool is `198.18.0.0/15`. This range is
[reserved for testing network devices](https://www.rfc-editor.org/rfc/rfc2544) and is listed in the
[IANA registry of special addresses](https://www.iana.org/assignments/iana-ipv4-special-registry/iana-ipv4-special-registry.xhtml).
No public site lives there. The IPv6 pool is `2001:2::/48`, a
[range with the same purpose](https://www.rfc-editor.org/rfc/rfc5180). Both match the examples in the
[sing-box documentation](https://sing-box.sagernet.org/configuration/dns/server/fakeip/).
Xray calls the same method [FakeDNS](https://xtls.github.io/en/config/fakedns.html).

## When to turn it on

| Your task | FakeIP |
|---|---|
| Rules by domain must see the name of every connection | helps: the name is known before the first packet |
| DNS queries should not leave the phone ahead of the tunnel | helps |
| Pages wait for DNS on a slow network | helps: the answer comes from the phone |
| Your provider recognises the site by its name in TLS | does not help: FakeIP changes only DNS |
| An app connects to a bare IP address | does not help: there is no DNS query |

Without FakeIP L×Box also routes by domain. It reads the name from the first packets of a
connection. If your rules already work, you can leave FakeIP off.

## How to turn it on

1. Open **Routing → Presets**, find **FakeIP** and tap **Add to Rules**.
2. The copy appears on the **Rules** tab
   [in its own place in the order](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules).
   Leave it there.
3. Restart the VPN if the banner `Config changed — restart VPN to apply` appears.

Tap the preset on the **Rules** tab and open **Params** to
[change its settings](guide:a-presets-parameters-change-in-its-copy-on-the-rules-tab):

- **DNS** turns fake addresses off without deleting the preset.
- **Block HTTPS records** is on. It gives an empty answer to
  [HTTPS and SVCB queries](https://www.rfc-editor.org/rfc/rfc9460), and apps use ordinary
  addresses.
- **IPv4 pool** and **IPv6 pool** set the ranges.
- **Fake IPv6 addresses** is on. When it is off, only the IPv4 pool is used.

FakeIP turns off **Resolve destination IP** in **Traffic Processing** by itself. When you turn
FakeIP off, that setting comes back.

## How to check

- Open **Statistics → Conns** and tap **DNS** above the list. Then open a site. The answers are
  addresses from `198.18.0.0/15`.
- Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace) in a browser. The
  `ip=` line shows the address of your server. Sites never see fake addresses.
- Tap a connection in **Statistics**. The details show
  [the server it went through](guide:statistics-shows-which-servers-a-connection-went-through).

## Limits and common mistakes

**A lookup or ping tool shows 198.18.x.x.** This is normal with FakeIP. To learn the real address of
one site, make a [rule for its domain](guide:dns--resolve-decides-how-a-rules-domains-resolve),
choose **Dedicated server** in **Answer** and keep the rule above FakeIP.

**A rule by IP range stopped working.** The core sees a fake address, and it is not in the range.
Use a condition by domain. The **Ru internet segment** preset stands above FakeIP, so its domains
still get real addresses.

**The VPN does not start: `Legacy Address Filter Fields in DNS rules is deprecated`.** The cause is a
rule whose rule set has only IP ranges while its DNS options are changed. In that rule set **Answer** to
**Default** and **IP version** to **Not set**. The guide lists this error in
[Common problems](guide:common-problems-symptom-cause-action).

**Your network already uses 198.18.x.x.** Set another **IPv4 pool**. The saved fake addresses start
over after that.

**Pictures do not load in Chrome or Edge.** Older versions of L×Box took IPv6 addresses from
`fc00::/18`, and these browsers treat them as a local network. Version
[2.26.6](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.6) changed the pool. A range typed by
hand stays as it was.

**FakeIP is on, and the answers are real.** Check that **Hijack DNS** is on in **Traffic
Processing**. An app with its own encrypted DNS does not ask L×Box and gets real addresses too.

**An app has no network after the VPN is off.** It may still keep a fake address. Close the app and
open it again. The Xray documentation
[warns about the same effect](https://xtls.github.io/en/config/fakedns.html).

To see who receives your DNS queries, go through the
[DNS leak test](case:dns-leak-android-vpn). If one app fails with the VPN on, start with
[IPv6 and HTTPS records](case:app-not-working-with-vpn-ipv6-https-records).
