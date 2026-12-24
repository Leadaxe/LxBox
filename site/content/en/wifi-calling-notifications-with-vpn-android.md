---
title: Wi-Fi calling and late notifications with a VPN on Android
desc: Wi-Fi calling fails or notifications arrive late when the VPN is on. Which two L×Box presets let them out directly, and which sleep mode stops push.
card: Send carrier calls and Google push out directly and keep the rest in the tunnel.
route: carrier calls + push → L×Box → direct | everything else → L×Box → your server
topic: stability
kind: case
order: 900
date: 2026-12-22
related: vpn-battery-drain-android, vpn-keeps-disconnecting-android, split-tunneling-android
---
# Why does Wi-Fi calling not work and why are notifications late when the VPN is on?

Wi-Fi calling is a connection from the phone to your carrier's gateway, and push is one long
connection to Google. With a VPN on, both can end up inside the tunnel. L×Box has a preset for
each: **VoWiFi (carrier calling)** and **Google push (FCM)** send this traffic out directly. The
first is already on after a fresh install, the second you add yourself. If notifications stop
only when the screen goes dark, check the tunnel sleep mode first.

## What happens to calls and push

Wi-Fi calls go to the carrier over IPsec, which uses
[UDP ports 500 and 4500](https://datatracker.ietf.org/doc/html/rfc7296). Through a VPN server the
voice gets extra delay, and the carrier sees the registration come from a foreign address.
Google's own help for Fi suggests
[turning the VPN off](https://support.google.com/fi/answer/6195552) when a call fails. People
describe the same trouble
[on the GrapheneOS forum](https://discuss.grapheneos.org/d/694-wifi-calling-isnt-working-anymore-since-android-13).

Push goes through Firebase Cloud Messaging. The phone keeps one connection to Google on
[TCP ports 5228–5230 or 443](https://firebase.google.com/docs/cloud-messaging/network-configuration).
Google asks networks to keep that idle connection for 30 minutes or longer. If something on the
way drops it sooner, messages wait until the phone reconnects.

## How to fix Wi-Fi calling

1. Open **Routing → Rules** and find **VoWiFi (carrier calling)**. It should be on, with
   `direct` as the exit in its row.
2. If you deleted it, open **Routing → Presets** and tap **Add to Rules**. L×Box does not bring a
   deleted preset back by itself.
3. Tap the preset and open **Params**. Leave **Match IKE ports (500/4500)** on: the modem can get
   the gateway's address without a DNS query, and then only the port gives the call away.
4. Restart the VPN, then switch Wi-Fi calling off and on in the phone's settings.

The preset covers the carrier domains `pub.3gppnetwork.org` and the two UDP ports. The rest of the
traffic stays on its route.

## How to fix late notifications

1. Open **VPN Settings → System → Optimization → Tunnel sleep mode**.
   [The mode decides when the tunnel pauses](guide:tunnel-sleep-mode-pauses-the-whole-tunnel-on-a-screen-event):

   | Mode | When the tunnel stops | Push with the screen off |
   |---|---|---|
   | **Never sleep (recommended)**, default | never | arrives |
   | **Lazy sleep** | in deep Doze | waits while the phone is in Doze |
   | **Aggressive battery saving** | every time the screen turns off | does not arrive |

2. Open **Routing → Presets**, find **Google push (FCM)** and tap **Add to Rules**. The button
   changes to **In Rules**. The exit is `direct`.
3. Restart the VPN.

The preset takes only push: ports 5228–5230 and the FCM hosts. The Google Play region does not
change. [The guide lists every preset](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules)
and [its parameters](guide:a-presets-parameters-change-in-its-copy-on-the-rules-tab).

## If your DNS goes through the tunnel

On a fresh install DNS goes direct, and there is nothing to add. If you moved **DNS Final** into
the tunnel, the push hosts resolve to a foreign region and notifications do not arrive. Give these
hosts a direct DNS server:

1. **Routing → Rules → Add rule**, Action = `direct`.
2. **+ Condition → Destination / Rule sets**, domain suffix `mtalk.google.com`, and the exact
   domain `android.apis.google.com`.
3. On the **DNS** tab set **Answer** to **Dedicated server** and pick `dns_shield`, whose servers go
   direct. [DNS & Resolve](guide:dns--resolve-decides-how-a-rules-domains-resolve) creates the DNS
   rule for you.
4. Repeat for the other hosts in
   [Google's list](https://firebase.google.com/docs/cloud-messaging/network-configuration) if you
   see them in **Statistics → Conns**.

## How to check

1. Open **Statistics → Stats** and find the **All rules** card. After a call or a push, the
   counter next to the preset grows. A preset under **Never matched** has not fired since the VPN
   started.
2. Turn the screen off and ask someone to message you. Compare with the VPN off.
3. Place a call in airplane mode with Wi-Fi on: the call can then only go over Wi-Fi.

## Limits and common mistakes

**Your carrier may not offer Wi-Fi calling where you are.** If it fails with the VPN off too, the
rule will not help.

**Android itself delays apps.** In
[Doze](https://developer.android.com/training/monitoring-device-state/doze-standby) the system
suspends network access for apps. FCM is built to work in Doze, but an app with its own background
connection waits for the maintenance window.

**The app does not use Google push.** Some messengers keep their own connection. The preset does
not catch it; send that app out with a rule, as in
[split tunneling on Android](case:split-tunneling-android).

**You chose battery saving on purpose.** There are other ways to
[reduce battery use with a VPN](case:vpn-battery-drain-android) that leave push alone.

**Notifications stop together with the internet.** Then the tunnel itself is dropping:
[why a VPN keeps disconnecting](case:vpn-keeps-disconnecting-android).
