---
title: Multiple VPN profiles on Android: switch home and work setups
desc: Keep separate VPN profiles on one Android phone: home and work sets with their own servers, rules and DNS, switched from the home screen in two taps.
card: A home set and a work set with their own servers, rules and DNS, switched from the home screen.
route: Home workspace → home servers and rules → internet | Work workspace → work servers and rules → internet
topic: flexibility
kind: case
order: 880
date: 2026-12-22
related: vpn-off-home-wifi-on-public-wifi-android, android-one-vpn-three-networks, work-vpn-anyconnect-and-personal-vpn-android
---
# How do I keep multiple VPN profiles on Android and switch between them?

In L×Box a profile is called a workspace. It holds a whole setup: subscriptions, servers, routing
rules, DNS and the list of apps. The button to the right of “L×Box” on the home screen shows the
current workspace and switches to another.

## Do you need profiles at all?

Android runs [one VPN per user or profile](https://developer.android.com/develop/connectivity/vpn):
starting a second one stops the first. Often one setup is enough, because rules decide where each app
and site goes.

| Situation | What fits |
|---|---|
| Work and home servers are needed at the same time | One setup with [several exits](case:android-one-vpn-three-networks) |
| The route depends on the Wi-Fi network | One setup with a [Wi-Fi rule](case:vpn-off-home-wifi-on-public-wifi-android) |
| The sets have different servers, rules and DNS and are never mixed | Workspaces |
| You want to try new settings and return | Workspaces |
| Work apps live in a separate Android work profile | Each profile has [its own VPN](https://bayton.org/android/android-enterprise-faq/multiple-vpn-connections/) |

## Make two sets

1. Set up everything you need at home and check that it works.
2. Tap the button to the right of “L×Box”. Until you save something, it says `Default`.
3. Tap **Save as…** and enter `Home`.
4. Tap **Save as…** again and enter `Work`. Now you have two equal copies, and `Work` is the current
   one.
5. Change the subscriptions, rules and DNS for work. The changes belong to `Work` only.

From now on tap a name in the **Workspaces** menu to load it. L×Box saves the current set first, so
there is no separate save button to forget.

## What is inside a workspace

- subscriptions with their downloaded servers, folders and single servers;
- [directions](guide:2-directions-sets-the-exits), hop chains and
  [rules](guide:3-rules-sets-exceptions-and-the-default-exit) with their downloaded lists;
- DNS and the list of apps that use the VPN;
- app settings, including the language.

The theme and the logs are shared by all workspaces. If you use Tailscale, each workspace has its own
device in the tailnet.

## What happens on a switch

If the VPN is on, it stops, the config is rebuilt, and the VPN starts again. This takes a few
seconds, and during them traffic goes without the tunnel. If the VPN was off, it stays off.

If those seconds matter, turn on Android's **Block connections without VPN**. The steps are in
[what happens when the VPN drops](case:vpn-drops-traffic-leak-android).

## How to check

1. Load `Work`. The button on the home screen shows this name.
2. Open **Routing → Rules** and compare the rules with what you set for work.
3. Turn on the VPN and open
   [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). Note the `ip=` line.
4. Load `Home` and reload the page. If the sets use different servers, the address changes.

## Limits and common mistakes

**Workspaces switch by hand.** L×Box does not load another workspace by time, place or network. For a
route that follows the network use a
[Wi-Fi rule](case:vpn-off-home-wifi-on-public-wifi-android): it works inside one workspace and needs
no restart.

**You edited the wrong set.** All changes go to the current workspace. Look at the name on the button
before you change rules.

**The current workspace cannot be deleted.** Load another one, then tap **⋮ → Delete** on the row.
**Rename** is in the same menu.

**A name that is already taken overwrites.** **Save as…** asks first. Read the question before you
confirm.

**Workspaces stay on this phone.** A backup contains the current one only. To move two, load each and
[export it](guide:backup-moves-settings-to-another-device); the whole move is described in
[transferring settings](case:transfer-vpn-settings-new-phone-desktop).

**Two sets do not work at once.** If you need the office network and your own server at the same
moment, see
[work VPN and personal VPN together](case:work-vpn-anyconnect-and-personal-vpn-android).

The full description is in the guide:
[Workspaces](guide:workspaces--named-sets-of-settings).
