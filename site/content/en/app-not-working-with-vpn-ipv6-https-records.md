---
title: App not working with VPN on: IPv6 and HTTPS records
desc: An app or site hangs or takes the wrong route with the VPN on. How to check IPv6 and HTTPS/SVCB DNS records on Android and fix them with one setting.
card: Two hidden causes of a hanging app: IPv6 that leads nowhere, and DNS records that hide the site name.
route: app → DNS: IPv4 only → server → site | app → DNS: no HTTPS record → visible name → your rule
topic: stability
kind: case
order: 1070
date: 2026-12-23
related: site-not-opening-through-vpn-android, fakeip-android-vpn-explained, split-tunneling-android
---
# Why is an app not working when the VPN is on?

The internet works and the server answers, but one app hangs or behaves as if your rule did not
exist. Two causes are easy to miss. The app may have received an IPv6 address on a path without
working IPv6. Or a browser hid the site name, and the rule by domain did not fire. L×Box has a
setting for each.

If you do not know yet where the connection stops, first go through the
[steps for a site that does not open](case:site-not-opening-through-vpn-android).

## Which cause is yours

| What you see | Likely cause | Go to |
|---|---|---|
| Sites hang after you turned on **Enable IPv6** | IPv6 does not work on the way | IPv6, step 1 |
| One site or app hangs, the others are fine | its domain resolves to an IPv6 address | IPv6, step 2 |
| A site opens, but by the default route and not by your rule | the browser hid the name | HTTPS records |
| **Conns** shows `cloudflare-ech.com` and not the site | the browser hid the name | HTTPS records |

## IPv6: check and fix

Apps often have both IPv4 and IPv6 addresses to choose from. The method that tries both is called
[Happy Eyeballs](https://www.rfc-editor.org/rfc/rfc8305), and not every app has it. Without it an app
can wait on an address that does not answer.

1. Open **VPN Settings → Core → TUN**. **Enable IPv6** is
   [off by default](guide:ipv6-in-the-tunnel-is-off-turn-it-on-only-if-your-network-supports-it).
   If you turned it on and sites began to hang, turn it off. Then tap **Stop** and **Start**:
   Android drops its saved DNS answers only when the tunnel restarts.
2. To limit one app or site, open **Routing → Rules → Add rule**. Tap
   **+ Condition → Destination / Rule sets** and enter the domains into **Domain suffixes**.
3. On the **DNS** tab of the rule set **IP version** to **IPv4 only**. Queries for IPv6 addresses
   of these domains now
   [get an empty answer](guide:dns--resolve-decides-how-a-rules-domains-resolve).
4. In **Action** choose the exit, save, and drag the rule above the broader ones.

If you do not know the domains of the app, start the **Profiler** in **Statistics** and open the
app. It lists the names the app asks for.

Leave **Fast fail for unsupported traffic** on in the **Params** of **Traffic Processing**. It refuses an IPv6
connection at once when the server has no IPv6, and the app moves to IPv4. The setting appeared in
[version 2.26.6](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.6), so update if yours is older.

## HTTPS records: check and fix

Besides ordinary addresses, DNS can return a record of the
[HTTPS or SVCB type](https://www.rfc-editor.org/rfc/rfc9460). It can carry a key for ECH, the
encryption of the site name at the start of a connection. For sites on Cloudflare everyone on the
way then sees
[one shared name, `cloudflare-ech.com`](https://developers.cloudflare.com/ssl/edge-certificates/ech/).
The VPN client sees it too, so a rule for the real domain does not match.

This concerns apps as well as browsers: in Android 17
[ECH is on by default](https://developer.android.com/privacy-and-security/encrypted-client-hello).

**For the domains of one rule.** Open the rule, go to the **DNS** tab and tick **Block HTTPS/SVCB
records**. It ticks itself when you fill in domains, but an older rule may lack it.

**For all sites.** Open **Routing → Presets**, find **Block HTTPS/SVCB records** and tap **Add to
Rules**. If you use [FakeIP](case:fakeip-android-vpn-explained), its preset already has the same
switch, **Block HTTPS records**.

The app then receives no key and sends the name openly. The page itself stays encrypted, but the
VPN server and the networks after it can see the site name. For a site with a direct route it is your
provider.

## How to check

1. Open **≡ → Diagnostics → URL Check**, enter the address, choose the app in **App**, turn on
   **From scratch** and tap **Run**. The trace shows the DNS answer and the rule that matched.
2. In **Statistics → Conns** tap **DNS** above the list and open the app. You see its queries, the
   answers and the server.
3. Tap a connection to see
   [which exit it used](guide:statistics-shows-which-servers-a-connection-went-through).
4. [test-ipv6.com](https://test-ipv6.com/) shows whether your browser reaches sites over IPv6. Run it
   with the VPN off and then on.

## Limits and common mistakes

**The options on the DNS tab are grey.** **IP version** and **Block HTTPS/SVCB records** need a
domain or a rule set in the rule. A rule with only an app does not have them.

**The browser uses its own DNS.** With a provider chosen in Chrome's Secure DNS, or with DNS over
HTTPS in Firefox, queries do not reach the DNS of L×Box. Turn that off in the browser.

**IPv4 only for everything.** **Strategy** on the **Routing → DNS** tab acts on all domains. One rule
is enough for one app.

**The rule is right, but nothing changed.** The app keeps old connections and addresses. Restart the
VPN, then close the app and open it again.

**The app refuses to work through any VPN.** Then neither IPv6 nor DNS is the cause. Send the app
[directly, past the server](case:banking-app-direct-rest-vpn-android).

The fields behind these settings are described in the sing-box documentation on
[DNS rules](https://sing-box.sagernet.org/configuration/dns/rule/).
