---
title: AdGuard VPN servers in L×Box on Android
desc: How to add an AdGuard VPN server to L×Box: copy the diagnostics report in the AdGuard VPN app and paste it whole. Other countries, WARP, checks.
card: Copy the diagnostics report in AdGuard VPN, paste it into L×Box, and the server is in your list.
route: phone → AdGuard VPN server → internet | phone → WARP, opened through the AdGuard VPN server → internet
topic: protocols
kind: case
order: 245
date: 2026-12-27
related: free-vpn-android-without-server, warp-not-connecting, vless-over-warp-android
---
# How do I add AdGuard VPN servers to L×Box?

Copy the diagnostics report in the AdGuard VPN app and paste it into L×Box as it is. The server
you were connected to appears in the list with the country flag and the city in its name.

It works because AdGuard VPN servers speak
[TrustTunnel](https://github.com/TrustTunnel/TrustTunnel), and the core of L×Box
[runs this protocol](https://github.com/Leadaxe/sing-box-lx/blob/lx/docs-lx/trusttunnel-protocols-explained.md).
The free plan works too. In L×Box the server sits next to your other servers and follows the same
routing rules.

## Steps

1. In AdGuard VPN, pick a location and connect.
2. Open **Settings → General → Advanced → Diagnostic data** and copy the whole report.
3. In L×Box open **≡ → Subscriptions & proxy** and tap **⋮ → Paste from clipboard**.
4. Pick the new server on the home screen and tap **Start**.

The server is added as a
[standalone server](guide:standalone-server--one-entry-added-by-hand). Nothing has to be picked
out of the report by hand. Before L×Box 2.26.5 people copied four lines
of it into a JSON template, and the usual mistake was the e-mail in place of the token.

## Other countries

Pick another location in AdGuard VPN, connect and copy the report again. The login and the
password are the same for every location, because they belong to the account; only the address
and the name of the server change. Several reports pasted in one piece become one entry with a
node for each report.

## WARP opened through the AdGuard VPN server

A WARP server over MASQUE has a **Handshake detour** line on its **Node** tab, in the **Detour**
section. Choose the AdGuard VPN server there, and it becomes the jump server: only the opening of
the WARP tunnel goes through it. After that the traffic goes to Cloudflare directly, and sites see
the country of the AdGuard VPN server. The traffic allowance of the AdGuard VPN plan is spent only
on opening the tunnel.

The conditions are in the guide:
[Handshake detour opens WARP through a jump server](guide:handshake-detour-opens-warp-through-a-jump-server).
In short: WARP must be over MASQUE, your network must pass UDP, and **Detour server** of the same
WARP server stays empty.

## How to check

With the VPN on, long-press the server on the home screen and open **View details**. For WARP
with a jump server the **Tunnel** section shows whether the tunnel is open and through which
server. The **Diagnostics** tab of a server
[sends a test request](guide:the-diagnostics-tab-sends-a-test-request-through-one-node) through it.

## Common mistakes

**L×Box does not accept the report.** Most often it was copied with no active connection, so it
has no server in it. Connect in AdGuard VPN and copy again.

**The server is added but does not answer.** Send it through another server of yours: open it,
and on the **Node** tab choose a
[**Detour server**](guide:detour-sends-a-server-to-the-internet-through-another-server), for example WARP. Do not combine this with the
previous section: WARP cannot open through a server that itself goes through WARP.

**It stopped working after you signed out of AdGuard VPN.** The tokens have changed. Paste a
fresh report.

**The report holds the tokens of your account.** Do not send it to anyone. L×Box does not keep
the e-mail and the application id from it.

If you have no server at all, see [Free VPN without a server](case:free-vpn-android-without-server).
What to do when WARP itself stays silent is in [WARP is not connecting](case:warp-not-connecting). Chaining two servers is shown in
[VLESS and WARP chained](case:vless-over-warp-android).
