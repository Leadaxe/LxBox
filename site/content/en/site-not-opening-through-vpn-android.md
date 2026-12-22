---
title: Site not opening through VPN on Android: find out why
desc: A website does not load with the VPN on. Check it step by step in L×Box: DNS, rule, server, answer. Then fix the route with one rule and test it again.
card: The app shows which step fails, and one rule changes the route of the site.
route: site → URL Check → failed step → rule → repeat the check
topic: stability
kind: case
order: 140
date: 2026-12-22
related: banking-app-direct-rest-vpn-android, android-one-vpn-three-networks, vpn-drops-traffic-leak-android
---
# Why does a website not open through my VPN on Android?

Other sites work, and one does not. The cause can be in DNS, in a routing rule, in the server
or in the site itself, which may refuse addresses of data centres. Changing settings at random
takes long. L×Box has a check that makes one request and shows the step where it stopped.

## Step 1: run URL Check

1. With the VPN on open **≡ → Diagnostics → URL Check**.
2. Type the address of the site into **URL**.
3. If the problem is in one app, choose it in the **App** field. The check then follows the
   rules for that app.
4. Turn on **From scratch**: the check skips the DNS cache and connections that are already open.
5. Leave the depth on **Full** and tap **Run**.

The result is a list of steps in the order they happen: DNS, the rule, the connection to the
server, the answer of the site. The step that failed is marked, and a tap opens its details.
**Copy** puts the whole trace on the clipboard, which helps when you
[ask for support](guide:if-something-goes-wrong--where-to-look).

## Step 2: read the result

| Where it stopped | What it means | What to do |
|---|---|---|
| DNS | the name did not turn into an address | try another [DNS server](guide:4-dns-decides-which-server-resolves-each-name) for this site |
| The rule is not the one you expected | the site goes the wrong way | step 3 |
| Connection to the server | the server does not answer | choose another server and repeat |
| The site answers `HTTP 403` or a similar code | the route works; the site refuses this address | another exit for the site, step 3 |
| All steps passed, the browser still fails | the browser uses its cache or its own DNS | a new tab; check the browser's secure DNS setting |

To test one server apart from the rules, tap it on the **Servers** screen and open its
[**Diagnostics** tab](guide:the-diagnostics-tab-sends-a-test-request-through-one-node). It sends
a request through this server even if another one is selected.

## Step 3: give the site its own route

1. Open **Routing → Rules → Add rule**.
2. Set **Action**: `direct` if the site should see your ordinary address, or another
   [direction](guide:2-directions-sets-the-exits) if it needs a different server.
3. Tap **+ Condition → Destination / Rule sets** and enter the domain into **Domain suffixes**,
   for example `example.com`. The suffix covers all subdomains; do not write `*.` before it.
4. Save. The new rule is at the end of the list, so drag it above the broader rules:
   [the first match wins](guide:3-rules-sets-exceptions-and-the-default-exit).
5. Restart the VPN if the banner `Config changed — restart VPN to apply` appears.
6. Run **URL Check** again with **From scratch**.

A site often loads pictures and scripts from other domains. If the page opens without them, start
the **Profiler** in **Statistics** and reload the page: it lists the domains the app asks
for. Add the missing ones to the same rule. In sing-box this is the `domain_suffix` field of a
[route rule](https://sing-box.sagernet.org/configuration/route/rule/).

## How to check

- **Statistics → Conns** shows the host, the rule and the
  [exit of each connection](guide:statistics-shows-which-servers-a-connection-went-through).
- **Statistics → Stats → All rules** counts how many times each rule matched. A rule under
  **Never matched** is not needed or stands below a broader one.
- [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace) shows the address that
  sites see on the default route.

## Limits and common mistakes

**The rule by domain does not fire.** L×Box may not see the name. An app that connects to a bare
IP address matches only rules by IP. A browser can also hide the site name with ECH, whose keys
arrive in [HTTPS records of DNS](https://www.rfc-editor.org/rfc/rfc9460). For that case the DNS
part of the rule has
[**Block HTTPS/SVCB records**](guide:dns--resolve-decides-how-a-rules-domains-resolve). It has no
effect on an app that uses its own encrypted DNS.

**A ready-made rule set takes the site.** A regional preset can match by the address of the
hosting and not only by the domain. Put your rule with the site's domain above the preset.

**The old page keeps coming.** Connections opened before the change stay on the old server until
they close. Open the site in a new tab.

**The server connects, but pages hang.** With WireGuard, AmneziaWG and MASQUE the cause can be the
packet size: the network drops large packets. The guide shows how to pick the value with
[Path MTU](guide:path-mtu-on-the-direct-node-tells-which-mtu-to-set-on-a-tunnel).

**Trouble began after turning IPv6 on.** **Enable IPv6** is off by default. Leave it off if your
network or server [does not support it](guide:ipv6-in-the-tunnel-is-off-turn-it-on-only-if-your-network-supports-it).

**Nothing opens at all.** Then the cause is not in one site. Start with
[Common problems](guide:common-problems-symptom-cause-action).

If a whole app refuses to work through the server, exclude it by app and not by domain:
[banking app direct](case:banking-app-direct-rest-vpn-android). For private networks next to
the VPN see [one VPN for three networks](case:android-one-vpn-three-networks).
