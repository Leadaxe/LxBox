---
title: DNS leak on Android with a VPN: how to test and fix it
desc: What a DNS leak test shows on Android, who sees your queries with the default L×Box settings, and how to send DNS through the VPN server.
card: Who sees the names of the sites you open, and how to send DNS through the tunnel.
route: app → L×Box DNS → your server → resolver | app → L×Box DNS → encrypted, direct → resolver
topic: security
kind: case
order: 620
date: 2026-12-22
related: vpn-drops-traffic-leak-android, site-not-opening-through-vpn-android, double-hop-vpn-android
---
# How do I check for a DNS leak on Android and fix it?

A DNS leak means that the names of the sites you open go to a DNS server outside the VPN, most
often to your provider's. By default L×Box catches DNS queries from apps and sends them
encrypted to public resolvers. Your provider does not see the names. The queries go direct, so
the resolvers see your ordinary address. You can send DNS through your server too.

## Who sees what

| DNS setting | Your provider | The resolver |
|---|---|---|
| `dns_shield`, the default on a fresh install | an encrypted connection to the resolver | names and your ordinary address |
| an encrypted server with Outbound = `VPN ①` | the connection to your VPN server | names and the VPN server's address |
| `local_dns_resolver` | names, if the network uses the provider's DNS | names and your ordinary address |

`dns_shield` is
[a group of six encrypted servers](guide:group-and-shield-dns-combine-several-servers-under-one-tag)
from Google, Cloudflare, OpenDNS, Quad9 and Yandex. L×Box asks them itself, so DNS keeps
working when one of them does not answer.

## How to test

1. Connect the VPN and open [dnsleaktest.com](https://www.dnsleaktest.com/) in a browser.
2. Run the test and read the owners of the servers it found.
3. Compare them with the table:
   - your provider's name means a leak;
   - Google, Cloudflare, OpenDNS, Quad9 or Yandex means that `dns_shield` is at work;
   - the test shows the owner of the resolver, not the path. To see the path, open the DNS
     server in L×Box and look at its **Outbound (detour)**.
4. In L×Box open **Statistics → Conns** and tap **DNS** above the list. Recording
   starts when you tap it, so open a site afterwards. Every query has its app, name, answer and
   server.

## How to send DNS through the VPN server

1. Open **Routing → DNS**.
2. Long-press `google_doh` or another encrypted server and choose **Duplicate**. You get a copy
   with `_copy` in its tag.
3. In the copy, set **Outbound (detour)** to `VPN ①` and save.
4. Set **DNS Final** to this copy.
5. Leave **Default Domain Resolver** on `dns_shield`. It finds the address of the VPN server
   itself, and that has to work before the tunnel is up.
6. Restart the VPN and repeat the test.

DNS now depends on the tunnel. If the server does not answer, names do not resolve either. The
guide explains [both settings and the server list](guide:4-dns-decides-which-server-resolves-each-name),
and the fields come from
[the DNS section of sing-box](https://sing-box.sagernet.org/configuration/dns/).

To send only certain sites this way, open the routing rule and choose a server for it in
[DNS & Resolve](guide:dns--resolve-decides-how-a-rules-domains-resolve).

## Private DNS in Android

Android has its own **Private DNS** setting. If you enter a provider's hostname there,
[Android sends queries to that provider](https://android-developers.googleblog.com/2018/04/dns-over-tls-support-in-android-p.html)
encrypted: over DNS over TLS on
[port 853](https://www.rfc-editor.org/rfc/rfc7858) or, for some providers, over HTTPS on port 443.
L×Box catches only ordinary DNS on port 53.
Such queries travel as regular traffic under your routing rules, and DNS servers and DNS
rules in L×Box do not apply to them. If you want L×Box to handle DNS, remove the hostname from
Private DNS.

## If the test still shows your provider

1. Open the **Traffic Processing** rule in **Routing → Rules**. **Hijack DNS** should be on. When
   it is off, apps ask whichever DNS server they choose.
2. Check **DNS Final** and **Default Domain Resolver**. Neither should be `local_dns_resolver`.
   That server is the phone's own DNS.
3. Look at **Tunnel apps**. An app outside the VPN uses the network's DNS, so test in a browser
   that is inside.
4. Check your [DNS rules](guide:dns-rules-assign-a-dns-server-to-a-domain). A rule can send
   certain domains to another server. The **Ru internet segment** preset, for example, resolves
   its domains through Yandex DNS.
5. Tap **Clear DNS cache** on the DNS tab and repeat the test.

## Limits and common mistakes

**The browser uses its own secure DNS.** With a provider chosen in the browser, queries go
there over HTTPS and skip the L×Box DNS settings. The traffic still follows routing rules.

**The test is clean, but the VPN was off for a minute.** While the tunnel is down, L×Box
protects nothing. Android has
[a switch that holds the traffic](case:vpn-drops-traffic-leak-android).

**Everything stopped resolving.** Most often **Default Domain Resolver** was also moved into the
tunnel. L×Box warns about it: `Resolver goes through a tunnel`. Set `dns_shield` back.

**One site does not open after the change.** Follow
[the steps for a single site](case:site-not-opening-through-vpn-android).
