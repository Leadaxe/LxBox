---
title: Double hop (multi-hop) VPN on Android through two servers
desc: Build a two-server route on Android with L×Box so that the last server does not see your address. When it helps, the setup steps and how to check the route.
card: Two servers in a row: the first sees your address, the second sees only the first.
route: phone → server A → server B → site
topic: security
kind: case
order: 120
date: 2026-12-22
related: vless-over-warp-android, vpn-drops-traffic-leak-android, android-one-vpn-three-networks
---
# How do I set up a double hop VPN on Android?

With one server, its operator sees both ends: your address and the sites you connect to. A
double hop splits this knowledge between two servers. In L×Box you do it with one setting on
the last server, and both servers can use different protocols.

## Who sees what

| | Your address | Address of the site |
|---|---|---|
| Your ISP or mobile operator | yes | no, it sees server A |
| Server A | yes | no, it sees server B |
| Server B | no, it sees server A | yes |
| The site | no, it sees server B | — |

No single server holds both your address and the final site.

## When do you need it?

A second hop is useful when:

- you do not fully trust the owner of the exit server, for example a VPN provider, and have a
  server of your own to put in front;
- the exit server should not record your home or mobile address in its logs;
- server B is reachable from A and not from your network.

It is not useful when both servers belong to one operator: that operator can match the two
records. It does not hide you from a site where you log in. If you only want sites to see a
different address, one server is enough.

## Steps

Below, A is the first server and B is the exit.

1. Add both servers on the **Servers** screen. Add them by their own links: servers from a
   subscription are not offered as a detour.
2. Tap B, open the **Node** tab, tap **Detour server** and choose A. Save. The
   [detour](guide:detour-sends-a-server-to-the-internet-through-another-server) says which
   server B connects through.
3. Open **Routing → Directions → VPN ①**. In **Node filter (regex)** enter an expression that
   matches only the name of B, for example `^MyExit$`.
4. In the same window turn **Include auto (urltest)** off, and save.
5. In **Routing → Rules** check that **Default traffic (no rule matched)** says `VPN ①`.
   Presets and rules with the exit `direct` go past both servers, so look through the list.
6. Tap **Start**.

Step 3 matters. Without the filter A is in the direction too, and if it gets selected, traffic
leaves from A with one hop. The guide has the same recipe in
[Double hop](guide:double-hop-the-last-server-does-not-see-your-ip). In the sing-box core the
setting is the [`detour` dial field](https://sing-box.sagernet.org/configuration/shared/dial/).

## Another way: a hop chain

On the **Servers** screen tap **⋮ → Add hop chain…** and list the servers in the order packets
pass them: A, then B. The chain appears as one more row. It is easier to read when there are
three hops. Its **Diagnostics** tab has **Probe by position**, which shows
[the hop where the route breaks](guide:the-diagnostics-tab-shows-which-hop-breaks-the-chain).
Use a detour or a chain, not both for the same pair. The guide
[compares them](guide:a-chain-builds-a-route-a-detour-adds-an-intermediate-server-in-front-of-one-server).

## How to check

1. Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). The `ip`
   line must show the address of B.
2. Open **Statistics** and tap any connection. The **Detour** line lists
   [both servers](guide:statistics-shows-which-servers-a-connection-went-through).
3. If B is your own server, look at its log: the incoming address must be the address of A.

## Limits and common mistakes

**A is turned off, and the route gets shorter.** This is the main thing to watch. If the server
chosen as a detour is off or unavailable in the config, B connects directly and sees your
address. L×Box marks B with ⚠ and `Hop … unavailable: hop removed`, and the settings of B say
`Not applied: the detour is unavailable, traffic goes directly to this server.` If you delete A,
the detour is cleared and the app says so. Repeat the check after every change in the server
list.

**DNS can take another path.** A site name is resolved by a separate request. By default the
encrypted resolvers of L×Box are reached directly, so they see your address. To send the
requests through both hops, set **Outbound** of the DNS server to `vpn-1`. See
[DNS](guide:4-dns-decides-which-server-resolves-each-name).

**Not every pair works.** [WireGuard](https://www.wireguard.com/) runs over UDP, so as server B
it needs a server A that forwards UDP. The guide lists the
[compatible hops](guide:a-chain-needs-a-recent-core-and-compatible-hops).

**"Routing loop — VPN not started".** A goes through B and B goes through A. Clear one of the two
detours: [servers can form a chain but not a loop](guide:detours-form-a-chain-but-not-a-loop).

**The connection is slower.** Traffic passes two servers and is encrypted twice. The ping of B in
the list covers the whole route.

If you have one server and no second one, Cloudflare WARP can take either place:
[VLESS and WARP in both orders](case:vless-over-warp-android). What happens when the whole VPN
stops is a separate question: [traffic when the VPN drops](case:vpn-drops-traffic-leak-android).
