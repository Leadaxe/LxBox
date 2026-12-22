---
title: Control a VPN from a script or an AI agent: local HTTP API
desc: Start and stop the VPN, read its state and find out why a site does not open from a script or an AI agent: local HTTP API with a token, phone and computer.
card: A local HTTP API with a token on the phone and on the computer. Ready requests for curl and what to hand to an AI agent.
route: Script or AI agent → 127.0.0.1 with a token → VPN client
topic: flexibility
kind: article
order: 980
date: 2026-12-22
related: automate-vpn-tasker-wifi, vpn-quick-toggle-tile-autostart-android, custom-sing-box-options-android-mixins
---
# Can I control my VPN from a script or let an AI agent do it?

Yes. [L×Box](https://github.com/Leadaxe/LxBox) on Android and
[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) on a computer both have a local HTTP
API. It is off by default, listens only on `127.0.0.1` and wants a token with each request. A script
calls it with `curl`, and an AI agent that can run commands uses the same requests.

| | L×Box on the phone | Sing-Box Launcher on the computer |
|---|---|---|
| Where to turn it on | **App Settings → Diagnostics → Developer → Debug API** | **Settings → Debug API (localhost)** |
| Default port | 9269 | 9263 |
| How a computer reaches it | through `adb forward` | directly on the same computer |
| Full list of requests | [L×Box reference](https://github.com/Leadaxe/LxBox/blob/main/docs/api/debug-api-reference.md) | [launcher reference](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/API.md) |

## On a computer

1. Open **Settings**, turn on **Debug API (localhost)** and press **Copy token**.
2. Put the token into the environment and check the connection:

```bash
export TOKEN="<paste-here>"
export API="http://127.0.0.1:9263"
curl -s "$API/ping"
curl -s -H "Authorization: Bearer $TOKEN" "$API/state" | jq
```

3. Call what you need. These requests refresh the subscriptions, stop and start the VPN, and count
   the connections of the last 30 seconds:

```bash
curl -s -X POST -H "Authorization: Bearer $TOKEN" "$API/action/update-subs"
curl -s -X POST -H "Authorization: Bearer $TOKEN" "$API/action/stop"
curl -s -X POST -H "Authorization: Bearer $TOKEN" "$API/action/start"
curl -s -H "Authorization: Bearer $TOKEN" "$API/traffic/live?last=30s" | jq '.events | length'
```

`jq` formats the reply; it is [a separate program](https://jqlang.org/).

For an AI agent press **Copy API info**. The launcher copies the address, the token and a link to the
documentation as one block. The API describes itself: `GET /help` returns every request with a short
explanation, so the agent does not have to guess.

## On the phone

1. In L×Box open **App Settings → Diagnostics → Developer**, turn on **Debug API** and copy the
   token.
2. Turn on USB debugging on the phone and connect it to the computer.
   [Android's adb page](https://developer.android.com/tools/adb) explains both.
3. Forward the port and send requests from the computer:

```bash
adb forward tcp:9269 tcp:9269
TOK="<token>"
BASE="http://127.0.0.1:9269"
HDR="Authorization: Bearer $TOK"

# why doesn't the site open through this app
curl -s -X POST -H "$HDR" -H "Content-Type: application/json" \
  -d '{"url":"https://example.com","app":"org.example.chat"}' "$BASE/assistant/check-url"

# state of the phone in one answer
curl -s -H "$HDR" "$BASE/assistant/overview"

# rebuild the config and restart the VPN
curl -s -X POST -H "$HDR" "$BASE/action/reload-vpn"
```

The first request goes through the stages of a connection: DNS, route, tunnel, TLS and HTTP. The
answer names the stage where it stopped. That is useful for an agent looking into
[a site that does not open](case:site-not-opening-through-vpn-android).

## An assistant on the phone itself

L×Box also offers functions to assistants through Android
[AppFunctions](https://developer.android.com/ai/appfunctions). They need Android 16 or newer, and the
part is experimental: on most devices a voice request does not reach L×Box yet. Two switches in **App
Settings → Automation → AI assistants** control it, **AI assistant control** and **Let assistants
change settings**. Both are off by default.

The assistant does not receive the config, keys, subscription links or logs, and it cannot add or
delete servers. [The assistant document](https://github.com/Leadaxe/LxBox/blob/main/docs/AI_ASSISTANT.md)
lists every function.

For switching the VPN by Wi-Fi or by time you need neither the API nor a computer: see
[automation with Tasker](case:automate-vpn-tasker-wifi).

## How to check

- `curl -s "$API/ping"` on the computer answers `{"ok":true}`.
- `GET /state` changes after you start or stop the VPN.
- A request with a wrong token gets `401`. If it does, copy the token again.

## Limits and common mistakes

- **The token opens the whole client.** Anyone who has it can change the settings. In the launcher
  `/state/full` returns the whole configuration, server keys included. Give an agent the token only if
  you are ready to show it that data.
- **The token leaked.** Press **Regenerate**. The old one stops working.
- **Connection refused on the phone.** Repeat `adb forward` after reconnecting the cable, and check
  that Debug API is on.
- **You want to call the launcher from another computer.** It does not listen on the network. Use an
  [SSH tunnel](https://man.openbsd.org/ssh): `ssh -L 9263:127.0.0.1:9263 user@host`.
- **The launcher API has no request to change the server on this computer.** Choose the server in the window or in the
  tray.
- **An MCP server is not included.** The API is plain HTTP; you can wrap it into an
  [MCP](https://modelcontextprotocol.io/) tool yourself.
- **Finished?** Turn Debug API off. The assistant switches on the phone are separate from it.
