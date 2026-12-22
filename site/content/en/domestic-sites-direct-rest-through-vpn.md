---
title: Local sites direct, everything else through the VPN (Android)
desc: How to open sites of your own country directly and send the rest through your server on Android: a domain suffix, an IP list, a preset, the default route.
card: Banks, shops and state services see your usual address. Everything else goes through your server.
route: sites of your country → direct → internet | everything else → your server → internet
topic: flexibility
kind: case
order: 1030
date: 2026-12-23
related: split-tunneling-android, banking-app-direct-rest-vpn-android, custom-rule-sets-srs-android
---
# How do I open local sites directly and send everything else through the VPN?

You need two settings in L×Box: a rule that sends the sites of your country `direct`, and the
default traffic set to your server. For most countries the rule is a domain suffix plus a list of IP
ranges. For Russian sites there is a ready-made preset.

People do this so that a bank or a shop sees the usual address, and so that nearby sites do not take
a detour through a distant server.

## Set the default route

1. Open **Routing → Rules** and find the last row, **Default traffic (no rule matched)**.
2. Choose `VPN ①`. A fresh install already has it.

Traffic that matched no rule goes there. Everything below adds
[exceptions above that row](guide:3-rules-sets-exceptions-and-the-default-exit).

## Any country: your own rule

The example is Germany. Replace the suffix and the list with yours.

1. Tap **Add rule** and choose `direct` in **Action**.
2. Tap **+ Condition → Destination / Rule sets**.
3. In **Domain suffixes** enter `de`. Add local services on other domains, one per line, for example
   a shop on `.com`.
4. In **Rule sets — URL (one per line)** paste a link to the country's IP ranges:
   `https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-de.srs`
5. Tap ☁ to download the list, turn the rule on and save.
6. Restart the VPN.

One match is enough: the domain or the address. The suffix catches `.de` sites wherever they are
hosted. The IP list catches sites with other endings hosted in the country. The files come from
[sing-geoip](https://github.com/SagerNet/sing-geoip), a project by the sing-box author. Lists by
service or category are in [sing-geosite](https://github.com/SagerNet/sing-geosite), built from
[a community domain list](https://github.com/v2fly/domain-list-community). How L×Box stores and
updates them is in [custom rule sets](case:custom-rule-sets-srs-android).

## Russian sites: the preset

L×Box ships two regional [presets](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules),
both for Russian services:

- **Ru internet segment** sends `.ru`, `.su`, `.рф`, domains of Russian services, Russian IP ranges
  and Russian apps direct. It is on in a fresh install.
- **Russia-only services** covers services that answer only inside the country. It is off the list
  until you tap **Routing → Presets → Add to Rules**. Its exit is direct; from abroad, choose a
  direction with a Russian server.

There are no presets for other countries, so use the rule above. If you do not need the Russian one,
turn it off in **Rules**.

## When one local site should use the server

Make a rule with that domain and the action `VPN ①`, then drag it above the country rule. L×Box
reads the list from top to bottom and stops at the first match.

An app is simpler to send by name than by its domains. Use the **Apps** condition, as in
[a banking app outside the VPN](case:banking-app-direct-rest-vpn-android).

## How to check

1. Open a local site that shows your IP address. It should be your ordinary one.
2. Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). The `ip` line should
   show the server's address.
3. Run **≡ → Diagnostics → URL Check** for one site of each kind. The route step shows the matched rule
   and the exit.
4. In **Statistics → Conns** each open connection shows
   [its rule and servers](guide:statistics-shows-which-servers-a-connection-went-through).

## Limits and common mistakes

**A local site still goes through the server.** It may use a foreign domain and foreign hosting. Find
its name in Conns and add it to **Domain suffixes**.

**A foreign site goes direct.** IP lists describe where an address is registered, and a global service
may have servers in your country. Give that site its own rule above.

**The rule does not see the domain.** Some sites hide their name with ECH. Add the
**Block HTTPS/SVCB records** preset; the steps are in
[a site that does not open through a VPN](case:site-not-opening-through-vpn-android).

**The site opens, but in the wrong region.** The DNS answer may come from a server far away. A rule can
[resolve its domains through its own DNS server](guide:dns--resolve-decides-how-a-rules-domains-resolve).

**An app complains about the VPN.** An app can notice that a VPN is on even when its traffic goes
direct. A rule does not hide that.

**Direct means direct.** The site sees your real address, and your provider sees which site you
connect to.
