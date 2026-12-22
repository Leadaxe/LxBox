---
title: Auto-switch VPN servers on Android when one stops responding
desc: Set up automatic VPN server switching on Android: a main server with a spare or the fastest of a subscription, what triggers a switch, how to check it.
card: The main server goes silent, and the next one takes over without you opening the app.
route: phone → main server → internet | main server is silent → spare server → internet
topic: stability
kind: case
order: 430
date: 2026-12-22
related: vpn-drops-traffic-leak-android, vless-over-warp-android, android-one-vpn-three-networks
---
# How do I make the VPN switch to another server when one stops working?

Put the servers into an auto group in L×Box and choose how it should pick. The group tests the
servers, and a failed connection makes it test out of turn. When the current one is dead, new
connections go through another. The VPN itself stays connected.

## Pick the mode first

| Your case | Mode |
|---|---|
| One main server and a spare | **priority failover** |
| The address should stay the same while the server works: sites that sign you out on a new IP | **hold until failure** |
| Any server will do, the quickest is best | **fastest node** |
| Many similar servers and many connections | **load balance pool** |

**priority failover** goes down your list and uses the first live server. When a server above
recovers, traffic returns to it. **hold until failure** does not come back: after a switch it holds
the new server.

## Main server and a spare

1. Add both servers in **≡ → Subscriptions & proxy**, for example with **⋮ → Paste from clipboard**.
2. On the same screen tap **⋮ → Add auto group…** and name the group `main-spare`.
3. On the **Members** tab tap **Add member** and add the main server, then the spare. Drag the rows
   if the order is wrong: the top one is preferred.
4. On the **Settings** tab check that **Mode** is **priority failover**. A new group starts with it.
5. On the home screen tap **Start**, choose `VPN ①` and tap `main-spare`.

Members can also be whole subscriptions, folders and
[directions](guide:2-directions-sets-the-exits). A home computer working as a
[Tailscale exit node](case:tailscale-exit-node-android) can stand first with a rented server under it.

## The best server of a subscription

Nothing has to be created for this. `VPN ①` already has an automatic row: the
**Include auto (urltest)** box in **Routing → Directions → VPN ①** is ticked in a fresh install. Pick
that row on the home screen instead of a server, and choose **Mode** in the same editor. The default
is **fastest node**.

If the subscription is one of several exits, fold it into a single entry:
[**Replace with a group**](guide:replace-with-a-group-folds-a-subscription-or-folder-into-one-group)
in the subscription settings.

## What triggers a switch

- **The regular test.** A server has to open a test page. The interval is 15 minutes by default and
  can be changed.
- **A failed connection.** The core tests the server at once, not more often than once in
  15 seconds. A TCP connection that did not open is tried once more through another server.
- **A network change**, for example from Wi-Fi to mobile data.

A server that refuses is dropped at once. A silent one is given up to 15 seconds. The rules of each
mode are in the
[core documentation](https://github.com/Leadaxe/sing-box-lx/blob/lx/docs-lx/lx-urltest.md). The
starting point is the
[URLTest group of sing-box](https://sing-box.sagernet.org/en/docs/configuration/outbound/urltest/),
and the ordered list is an addition of our core.

## How to check

1. Long-press the group on the home screen and open **View details**. **Members** shows the last ping
   of each server, and the one in use is in bold with a dot. **Last check** and **Next check** are
   above.
2. Stop the main server if it is yours, or put a server that no longer works at the top of the list.
3. Open a few sites. The mark should move to the spare.
4. Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace): the address is now
   that of the spare server.
5. Start the main server again. In **priority failover** traffic returns to it after a later test.

## Limits and common mistakes

**A server is chosen by hand.** A tap on a server in `VPN ①` fixes that server, and nothing switches.
Choose the group or the automatic row.

**A download breaks at the switch.** It went through the server that died, so it has to start
again. Connections that are still alive stay on the old server until they close. To move them at
once, turn on
[**Interrupt connections on switch**](guide:interrupt-connections-on-switch--two-checkboxes-for-two-events)
in the group.

**`direct-out` at the end of the list.** You can add it as the last reserve. Traffic then goes to the
internet without a VPN when every server is dead. Do not add it if this is not acceptable; see
[what happens when the VPN drops](case:vpn-drops-traffic-leak-android).

**All servers fail together.** Two servers of one provider often share a fate. A spare is more useful
from another provider or over another protocol, for example
[through WARP](case:vless-over-warp-android).

**The server is alive, and one site does not open.** The group checks servers, not sites. Look into
[Common problems](guide:common-problems-symptom-cause-action).

**`ERR` on a server that works.** It could not open the test page in time. The page and the
time limit can be changed: [how ping works](guide:ping-is-a-request-through-the-node-not-a-tcp-check).
