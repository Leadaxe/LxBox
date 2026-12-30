# Privacy Policy

**Application:** L×Box (`com.leadaxe.lxbox`)
**Last updated:** 30 December 2026

> Русская версия: [PRIVACY_POLICY.ru.md](PRIVACY_POLICY.ru.md)

## Summary

L×Box is a VPN and proxy client. It does not have user accounts, does not
contain third-party analytics or advertising SDKs, and does not send your
browsing activity anywhere. Usage statistics are sent only after you answer a
one-time question or turn on the AI chat (see
[Usage statistics](#usage-statistics)). The optional [AI chat](#ai-chat) sends
your messages, app settings and logs to the developer's chat server.

The developer operates no servers that carry your traffic. Every server L×Box
connects to is one **you** added. Your traffic goes to those servers under
whatever terms their operator sets — the developer has no visibility into it.

## What the app stores on your device

All application data stays on your device, unless you use the
[AI chat](#ai-chat):

* Servers, subscriptions and their cached contents
* Routing rules, DNS settings, per-app selections
* Connection statistics and logs
* WireGuard/WARP keys, when you use that feature
* Your AI chat conversations, up to 50, when you use the chat
* The L×Box chat: the news and your messages with the answers

Without the AI chat and your messages to L×Box none of it is transmitted to the developer. Uninstalling the app removes it. You
can export a backup yourself; that file goes wherever you send it.

The app also keeps usage counters for the last 2 days on the device: on which
days the VPN was on, for how long, and how many times it was started. Older days
are erased. For each subscription it also keeps the format of its last response
(a list of links, sing-box JSON, Xray JSON, a WireGuard file, an OpenVPN
profile or Clash) for as
long as the subscription exists. It also counts failures (a VPN start that did
not succeed, a subscription that did not update), server switches and how often
some actions are used, and whether this was on Wi-Fi or mobile data — only
numbers, with no error texts, addresses or network names. The counters leave the
device only if you turn on [usage statistics](#usage-statistics), and are not
part of the backup.

## Network requests the app makes on its own

Two automatic requests, both plain HTTP GET with no request body (usage
statistics, when you turn them on, are described in the next section):

| Endpoint | Purpose | Frequency |
|---|---|---|
| `api.github.com` | Check whether a newer release exists | At most once per 24 hours |
| `raw.githubusercontent.com` | Fetch the news of the L×Box chat, donation options and the public-server manifest | On launch, cached |

These send the application version in the `User-Agent` header. As with any
network request, the receiving server sees your IP address. Both endpoints
belong to GitHub and are covered by
[GitHub's Privacy Statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).

## Usage statistics

At first run the app shows a one-time question with the box **Share anonymous
usage statistics**. In the versions from Google Play and GitHub the box is
already ticked and **OK** turns statistics on; in the version from F-Droid the
box is unticked and statistics stay off until you turn them on yourself.
Closing the question with Back leaves them off. Nothing below happens until
statistics are on. Activating the [AI chat](#ai-chat) turns them on and keeps
them on while the chat is active; so does your consent to write in the
[L×Box chat](#messages-to-lbox). Otherwise you can turn them off any time with **Share usage
statistics** in App Settings → General. To remove what was already sent, see
[How to delete your data](#how-to-delete-your-data).

**What is sent.** At most once a day, one summary of the whole days since the
last successful send (up to 30 days): the app version, the install channel
(GitHub, Google Play, F-Droid, other), the Android version, the interface
language, the language and region set in the phone settings, the app's region (a two-letter country code), the date the app was first installed (the day during the first month, then only the month), the days of the period on which
the VPN was on, the average share of the day it was on and VPN starts per
day, and the features and settings in use, the failures, how often things
happen, and how much processor time L×Box uses: with the screen off, with the app
open, and per day in total — as numbers from a fixed list. Never: server addresses, IPs, domains,
subscription addresses or their hashes, names and tags, rule values, Wi-Fi
names, package names, keys, exact times, your coordinates or city. The app's
region is the **Usage region** setting; on Auto it is the country of the mobile
network, then of the SIM, then of the phone's language settings. **See what is sent**
in Settings shows the exact summary that would leave now. The same summary, without
the ID and the dates, is sent along with your message in the
[L×Box chat](#messages-to-lbox).
If no full day has been counted yet when you turn statistics on, the first
summary goes at once (with **Send only through the VPN or proxy** on, at the
first VPN connection), but not sooner than the usual time between sends. It
has no days of use: only the app version, install channel, Android version,
languages and region, install date and the features and settings in use. This
lets a new install be counted on its first day. Otherwise the first summary
is a regular one.

**The ID.** The summary carries a random ID created on your device when you
turn statistics on. It is not derived from the device and is not linked to you;
it lets the server count how many people use the app. It is erased when you
turn statistics off or delete your data, and replaced by a new one after 12
months or when the server asks for it.
The server does not store the ID itself, only its irreversible fingerprint:
the ID cannot be restored from what is in the database.

**When and how.** With **Send only through the VPN or proxy** on (the default),
the summary leaves only while the VPN is on — in proxy-only mode, through the
app's local proxy — so the server sees the address of your VPN server, not
yours. The app does not check which way the request actually goes: your own
routing rules can send it past the VPN. With that switch off, it can leave any
time there is a network. With **Don't send while roaming** on (the default),
nothing leaves while the phone is roaming: the summary waits for a network
that is not roaming.

**Where it goes.** To the developer's statistics server
`stats.lxbox-bot.workers.dev`, run on Cloudflare Workers, over HTTPS. The
server does not store the address a summary came from.

**How long it is kept.** The server remembers your days for no longer than 90
days; if you stop using the app, the whole record is erased by itself 90 days
after the last summary. Under the ID the server keeps:

- the product, the install channel, the month of install and the day of the
  first summary;
- which days the app was used and the VPN was on — for the last 90 days only,
  older days are cut off;
- the details of the last summary (features, failures, the phone language
  and region, the app's region, the day of install) — no longer than 3 days.

The app replaces the ID at least once every 12 months, so no record lives
longer than 12 months and 90 days. Totals (how many people use a feature, a
version, a channel, a region) contain no IDs and are kept without a time
limit. Groups of fewer than 5 people are not shown in the summaries, except
the number of installs per day. Deleted data can stay in the database's
backup history at Cloudflare for up to 7 days.

### How to delete your data

1. Open the menu → **App Settings** → **General** → **Usage statistics**.
2. Tap **Delete my data**. The app asks the server to delete everything stored
   under your ID. The server deletes it at once and answers; only then the app
   erases the ID on the device, cuts the counters down to the last 2 days and
   turns statistics off (while the AI chat is active they stay on with a new ID).
   If the server cannot be reached (with **Send only through
   the VPN or proxy** on, the VPN must be on), the app says so and nothing
   changes — try again.

Order matters: delete first, turn off second. **Delete my data** needs the ID,
and turning **Share usage statistics** off erases the ID on the device — after
that the button is not available and the app can no longer tell the server
which records are yours.

When the app is uninstalled or its data is cleared, the ID is erased together
with the app's data; it is not included in Android backups and is not carried
over to a new device or a reinstall. After that — and after statistics are
turned off — nothing links the record left on the server to you or to your
device: neither the developer nor you can find it. Such a record gets no new
summaries and is erased by the server on its own: the details of a summary
within 3 days, the whole record 90 days after its last summary.

What is deleted: the ID and everything stored next to it. Totals with no ID
are not deleted — they hold nothing about a single person. A deleted record
can stay in the database's backup history at Cloudflare for up to 7 days.

To only stop sending, turn **Share usage statistics** off: nothing more is
sent. The server can stop the sending remotely; it can never turn it on.

## AI chat

The AI chat (menu → **Chats** → **Ask AI**) is an optional assistant that helps to set up
the app and find problems. It works only after you enter a promo code or connect
your own key, BYOK (Bring Your Own Key). Until then no message and none of your
data is sent by the chat.

While it is on, your messages, app settings and logs go to the L×Box chat server
and to an AI service; with your own key — to the service you chose, Google or the
address you entered yourself, under that key: from the phone or, if you turned on
**Go through the L×Box server**, from the chat server, and then the key passes through
it. Keys, passwords and the secret part of subscription links in the settings are
replaced with labels before sending; when a subscription link is sent open, the
[AI Policy](AI_POLICY.md) says. Conversations are usually kept on the server
and available to the developer for up to 30 days after the last message, and may be used to
improve the quality of the service.

If you have used the AI chat or written to L×Box, the app asks the L×Box server for new
messages when you start it and once a day while it is open, and more often while a conversation is
not ended or an answer is expected. This request carries only the access key of the device, a random number,
without a list of conversations or messages. Turning **Share usage statistics** off stops it: the AI chat and
writing to L×Box go off with it, and the key is erased.

What the assistant takes, where it is sent, how long it is kept and how to have it
deleted is described in the [AI Policy](AI_POLICY.md).

## Messages to L×Box

Messages to L×Box. If you write to us in the “L×Box” chat, the text of your message,
the app version, the system, the language and a random device number are kept on the
L×Box server for 30 days. Before it is sent, an AI model by Anthropic checks the
message: it rewrites rudeness and swearing, and you see what was sent. The original
text is then not kept. A person replies. No name, email or phone number is needed.

Usage statistics are sent along with the message: [how you use the app](#usage-statistics) and details of the phone (model,
Android version, processor, core, network type, background work). They hold no addresses, names
or keys and are kept with the message.

You can write after you press **Write** in the L×Box chat (menu → **Chats**) and agree;
this turns [usage statistics](#usage-statistics) on. The app asks for the answer as described in
[AI chat](#ai-chat). Turning statistics off closes
writing and unlinks the device. If the server does not open directly, the messages go
through a relay on Google. Until you agree, reading the news in this chat sends nothing to
the L×Box server.

## Network requests you trigger

**Subscription updates.** L×Box fetches the URLs you added. The request carries
a `User-Agent` header. Optionally — **off by default** — it can also carry an
identifier some subscription providers require:

* `x-hwid` — a randomly generated UUID, not a hardware identifier. You can view
  and replace it.
* Device model and OS version. Both can be overridden with any value you like.

You enable this yourself, per subscription or globally, and the values are
yours to edit. Nothing is sent when it is off.

**Cloudflare WARP registration.** If you use *Get WARP*, the app registers a
tunnel with Cloudflare's device API — `api.devices.cloudflare.com`, or
`api.cloudflareclient.com` when the first host is unreachable. The WireGuard private key is generated
on your device and never leaves it — only the **public** key is transmitted. The
request reports a fixed placeholder device model (`PC`), the platform name
(`Android`) and a fixed locale (`en_US`) rather than your real device details,
and the installation and push-token fields are sent empty. Cloudflare's handling of this request is governed by the
[Cloudflare Privacy Policy](https://www.cloudflare.com/privacypolicy/).

WARP servers with an exit country connect through a public NAT64 gateway run by a
third party. The gateway sees the encrypted WARP traffic and the address it came
from, but not its content.

**Rule-set downloads.** Files fetched from URLs you configure. These can also
refresh on a schedule once you enable automatic updates for them.

**Connectivity probes.** When automatic server selection is on, the core
periodically requests a small test page (by default
`cp.cloudflare.com/generate_204`, every 15 minutes) to find out which of your
servers still responds. The probe travels **through the server being tested**,
so the endpoint sees that server's address rather than yours. The URL and the
interval are yours to change.

**Node diagnostics.** The *Diagnostics* screen sends a single GET through a
chosen server to a preset address (for example `ipinfo.io`) so you can see what
that server's exit looks like from outside. It runs only when you press the
button, and the response is shown to you verbatim.

**Address check.** When you press *Check the site*, or when the AI chat runs the check for
you, the name of the site goes to the DNS servers from your VPN settings, and the site gets
a request by your routing rules. At the *Route* and *DNS* depths no request goes to the site.
The history of checks is kept in memory until the app restarts.

**Speed tests.** A test file is downloaded from the endpoint you select to
measure throughput.

**Diagnostics tools.** Each request is sent when you press the button of the tool or
when the AI chat runs the tool for you; *Exact time* asks as soon as you open it.

| Tool | What is sent | Who receives it |
|---|---|---|
| Which server opens it | A request to the site you typed | The site: directly, past the VPN, and, with the VPN on, through each server of the group, up to 20 |
| Which rule set holds it | The name of the site, only when a set does not have the name but has conditions by IP address, or was not read in full. Nothing for an IP address | With the VPN on, the DNS of the VPN; with the VPN off, the DNS of the phone. If the DNS gave only FakeIP addresses, also Cloudflare |
| DNS and WHOIS | The name of the site or the IP address you typed | The DNS server of the phone's network, past the VPN; the DNS of the VPN, when it is on; the DNS server named on the screen (Cloudflare unless you change it); the registry of the domain zone (the last two or three parts of the name) or of the address. If the DNS answers differ, the address from the answer also gets a connection on port 443 with the name of the site, to look at its certificate |
| Exact time | A request for the time, without names of sites | `time.cloudflare.com`, then `time.google.com` and `pool.ntp.org`; if they do not answer, `www.cloudflare.com`, `www.google.com` and `ya.ru` |
| NAT and UDP | A STUN request | The STUN server chosen on the screen, `stun.l.google.com` by default |
| Network quality | Test traffic | The test server chosen on the screen, Apple by default |

The app finds the registry through IANA (`data.iana.org`, `whois.iana.org`), which may
receive the zone, for example `ru`. Each receiving server sees the IP address the
request came from. With the VPN on, the requests go through it by your rules, except
those marked "past the VPN". They also go past it when L×Box is excluded from the VPN
or works as a proxy without a tunnel.

When the AI chat runs a tool, the result goes to the L×Box chat server. With the VPN on,
the AI chat by default does not contact the site directly or ask the DNS of the phone's
network; it turns such a comparison on at your request.

*WireGuard keys* and *UUID* are made on the phone and nothing is sent. The screen does
not save them. When the AI chat makes a private key or a UUID, it is kept on the phone
with that conversation, and the L×Box chat server receives a label instead of it; it
receives the public key as it is.

**AI assistants.** On Android 16 and newer you can let a system assistant call
L×Box functions — **off by default**. With *AI assistant control* on, the
assistant you talk to receives what it asks for: the names of servers,
Directions, connections, rules and matching installed apps, the result of an
address check, and — from the exit check, a request to
`1.1.1.1/cdn-cgi/trace` through the tunnel — the exit's IP address and country
code. It never receives the config, server addresses and keys, subscription
links, backups or logs. L×Box itself sends this data nowhere; what the
assistant does with it is governed by that assistant's privacy policy.

## Permissions

| Permission | Why | Leaves the device? |
|---|---|---|
| Internet, network state | Connect to servers, detect network changes | — |
| Location (incl. background) | Android only reveals the Wi-Fi network name (SSID) to apps holding a location permission. The SSID is used to match routing rules you write, such as "on my home network, bypass the tunnel". The tunnel runs as a foreground service and evaluates rules with the screen off, which is why the background variant is required. | **No** for location: coordinates are never requested, stored or transmitted. The Wi-Fi name is sent in the [AI chat](#ai-chat). |
| Camera | Scanning configuration QR codes | **No.** Decoding happens on device. |
| Installed applications | Per-app routing: choosing which apps use the tunnel | **No.** The list stays on the device. With *AI assistant control* on, the names of apps matching an assistant's search are returned to that assistant. The [AI chat](#ai-chat) receives the list if its assistant asks for it. |
| Notifications | Showing tunnel status | — |
| Run at startup, ignore battery optimisation | Optional auto-start and keeping the tunnel alive | — |

## What the app does not do

* No account, registration or login
* No third-party analytics, advertising or crash reporting SDKs. Usage
  statistics are sent only after you answer the one-time question or activate
  the AI chat
* No advertising SDKs, and no use of the Advertising ID
* No collection of browsing history, visited domains or traffic contents. Logs
  sent in the [AI chat](#ai-chat) may contain addresses of sites
* No sale or sharing of personal data

Crash logs are written to local storage. They are shared only if you explicitly
choose to send them, using the system share dialog, to a destination you pick.

## Children

L×Box is not directed at children. It collects no data from anyone, including
children, unless usage statistics or the AI chat are turned on.

## Third parties

Usage statistics, when turned on, stay with the developer and are not passed to
anyone. What you send in the [AI chat](#ai-chat) is processed by an AI service on
the developer's behalf and may pass through Google. With your own key it is
processed under that key by the service you chose: by Google or by the owner of
the address you entered. Requests you or the
app make reach the operators of those endpoints — GitHub, Cloudflare, and the
subscription and rule-set providers you configured — each under its own terms.

## Source code

L×Box is free software under the GNU General Public License v3. The complete
source is public, so every statement here can be verified:
<https://github.com/Leadaxe/LxBox>

## Changes

Material changes to this policy will be published in this file; its history is
visible in the repository's commit log.

## Contact

Questions about this policy: [leadaxe@gmail.com](mailto:leadaxe@gmail.com)
Issues: <https://github.com/Leadaxe/LxBox/issues>
