---
title: Split DNS on Android: a separate DNS server for a domain
desc: Send company domains to the corporate DNS, point nas.home at a fixed address and leave other names as they are, with a VPN on Android in L×Box.
card: Company names go to the company DNS, home names to a fixed address, the rest stays.
route: corp.example.com → company DNS | nas.home → 192.168.1.10 | other names → dns_shield
topic: setup
kind: case
order: 930
date: 2026-12-22
related: dns-leak-android-vpn, work-vpn-anyconnect-and-personal-vpn-android, home-nas-tailscale-and-vpn-android
---
# How do I use a different DNS server for one domain with a VPN on Android?

In L×Box you add the DNS server, then create a routing rule for the domain and pick that server on
the rule's **DNS** tab. The rest of the names go to the default DNS. A home name such as `nas.home`
needs no DNS server at all: the same tab can answer with a fixed address. This is what people call
split DNS. Users run into its absence in other setups, for example
[when a search domain is ignored on Android](https://discuss.zerotier.com/t/dns-search-domain-ignored-on-android/23696).

## Company domains go to the company DNS

You need the address of the company's DNS server, for example `10.0.0.53`, and a tunnel to the
company network in L×Box.

1. Open **Routing → DNS**, tap **+** next to DNS Servers and choose **Custom server**.
2. Set the type to UDP and enter the address. The other types are DoT, DoH, DoQ, DoH3, Tailscale,
   Group and Hosts.
3. Set **Outbound (detour)** to the tunnel that leads to the company. The server `10.0.0.53` answers
   only inside that network.
4. Open **Routing → Rules → Add rule** and set **Action** to the same tunnel.
5. Tap **+ Condition → Destination / Rule sets** and add the domain suffix `corp.example.com`. It
   covers the subdomains too.
6. Open the **DNS** tab, set **Answer** to **Dedicated server** and choose the server from step 1.
7. Drag the rule above the broad ones and restart the VPN.

L×Box [builds the paired DNS rule itself](guide:dns--resolve-decides-how-a-rules-domains-resolve).
You will see it on **Routing → DNS** in the **From routing rules** group.

If the tunnel gives its own DNS, this may already work. The **Tailscale networks** and **Tunnel
routes** [presets](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules) resolve the
names a tunnel announces through that tunnel's DNS. Tunnel routes needs **Only its own networks**
turned on in the settings of the server. Setting up the tunnel itself is in
[work and personal VPN together](case:work-vpn-anyconnect-and-personal-vpn-android).

## A home name points at a fixed address

1. **Routing → Rules → Add rule**, **Action** = `direct`.
2. **+ Condition → Destination / Rule sets**, domain `nas.home`.
3. **DNS** tab → **Answer** → **Fixed IP** → `192.168.1.10`. The **+** button turns the field into a
   list.

This works like a line in a hosts file. With only an IPv4 address given, an IPv6 query gets an empty
answer. For many names, add a DNS server of the **Hosts** type instead and tap **Add host** for each;
the core documentation describes
[the hosts server](https://sing-box.sagernet.org/configuration/dns/server/hosts/).

For names of your own, `home.arpa` is
[reserved for home networks](https://datatracker.ietf.org/doc/html/rfc8375). Avoid `.local`: it
belongs to [multicast DNS](https://datatracker.ietf.org/doc/html/rfc6762). To reach the NAS from
outside, you also need a way into the home network, as in
[NAS, Tailscale and VPN](case:home-nas-tailscale-and-vpn-android).

## Several servers under one name

If one DNS server fails from time to time, choose the **Group** type and tick several servers.
**Selection mode** sets who answers:

- **Stable** stays with a working server until it fails;
- **Fastest** races the servers and stays with the winner;
- **Parallel** asks all of them on every query.

The default `dns_shield` is
[a ready-made group](guide:group-and-shield-dns-combine-several-servers-under-one-tag) of six
encrypted servers. Do not mix company and public servers in one group: a public server answers that
the company name does not exist.

## Only IPv4 for one domain

If a site hangs on a network with broken IPv6, open its rule, go to the **DNS** tab and set **IP
version** to **IPv4 only**. A separate DNS server is not needed. The other domains keep both
versions.

## How to check

1. Tap **Clear DNS cache** on **Routing → DNS**.
2. Open **Statistics → Conns** and tap **DNS** above the list.
3. Open the company site. The row shows the name, the answer and the server that was asked.
4. In **Statistics → Stats → All rules**, `DNS N` next to the rule counts its queries.

## Limits and common mistakes

**The rule is by IP only.** A DNS query has no destination address yet, so such a rule has no DNS
section. Add a domain.

**The rule has a port or a network condition.** The DNS part ignores them and works for the domain
on every port.

**The app has its own DNS.** A browser with its own secure DNS or
[Private DNS in Android](https://support.google.com/android/answer/9654714) skips the L×Box DNS.
Turn it off for company names to work.

**Hijack DNS is off.** Without it in **Traffic Processing**, apps ask their own DNS, and DNS rules
do not apply.

**The name resolves, but the site does not open.** The address belongs to the company network, and
the traffic must go there too. Check the **Action** of the rule.

**You want to write the rule by hand.** Use **Add user rule** in
[DNS Rules](guide:dns-rules-assign-a-dns-server-to-a-domain); the fields are in
[the sing-box documentation](https://sing-box.sagernet.org/configuration/dns/rule/).

Who sees your DNS queries is a separate question:
[how to check for a DNS leak](case:dns-leak-android-vpn).
