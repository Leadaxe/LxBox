# Privacy Policy

**Application:** L×Box (`com.leadaxe.lxbox`)
**Last updated:** 22 December 2026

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
* The current AI chat conversation, when you use the chat

Without the AI chat none of it is transmitted to the developer. Uninstalling the app removes it. You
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
| `raw.githubusercontent.com` | Fetch the support feed, donation options and the public-server manifest | On launch, cached |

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
them on while the chat is active. Otherwise you can turn them off any time with **Share usage
statistics** in App Settings → General. To remove what was already sent, see
[How to delete your data](#how-to-delete-your-data).

**What is sent.** At most once a day, one summary of the whole days since the
last successful send (up to 30 days): the app version, the install channel
(GitHub, Google Play, F-Droid, other), the Android version, the interface
language, the language and region set in the phone settings, the date the app was first installed (the day during the first month, then only the month), the days of the period on which
the VPN was on, the average share of the day it was on and VPN starts per
day, and the features and settings in use, the failures and how often things
happen — as numbers from a fixed list. Never: server addresses, IPs, domains,
subscription addresses or their hashes, names and tags, rule values, Wi-Fi
names, package names, keys, exact times or your location: the country is not
determined from the SIM, the network or your address, only the region set in
the phone settings is sent. **See what is sent**
in Settings shows the exact summary that would leave now.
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
  and region, the day of install) — no longer than 3 days.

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

The AI chat (menu → **AI chat**) is an optional assistant that helps to set up
the app and find problems. It works only after you enter a promo code or
connect your own model. Until
then no message and none of your data is sent by the chat.

**What the assistant may take.** To solve your request, the AI assistant may
take any information available to the app — with your permission, and nothing
the app itself has no access to. Keys, passwords and the secret
part of subscription links in the settings are replaced with labels, see below. You give the permission when you activate the chat; the gear and the lock in the
chat narrow it at any time: what is not allowed there, the assistant asks for on
a card, and you can refuse.

What the assistant usually takes to answer people's questions:

* app settings: servers with their addresses, rules, subscriptions, DNS;
* logs, as they are — they may contain addresses of sites and servers;
* the state of the app: whether the VPN is on, current connections (address and
  app), results of checks (a site, a server, your Tailscale devices), crash
  reports and performance data, usage counters, the list of files received over
  Taildrop without their contents;
* phone model, Android version, language, app version, battery optimisation
  state;
* the network: its type, names and addresses of Wi-Fi access points, whether there is IPv4 and IPv6, addresses
  in the local network, routes, DNS. Of the phone's public address only the
  beginning is taken;
* the list of installed apps.

Your messages, the promo code, the app version and language, and a random
number the app makes to recognise the device in the chat are sent with every
request — the chat cannot work without them. The app sends no phone identifier,
name or e-mail.

**What is cut out.** In settings and configs the app replaces keys, passwords
and the secret part of subscription links with labels before sending; the
addresses of servers and of subscription sites stay visible. Nothing is cut out of the
logs. A secret typed as plain text in a message may not be recognised — do not
write passwords in the chat.

**Where it goes.** To the L×Box chat server, and from there to an AI service
that prepares the answer on the developer's behalf. When the server does not open
directly or cannot take a request from this connection, the same request goes
through a relay on Google. When you open the
chat, the app also asks GitHub for the current address of the server.

**Your own model.** Instead of a promo code you can connect a Google model with
your own API key. The answer is then prepared not by our AI service: the app
itself sends the request from the phone to Google, under your key and on
Google's terms. The request carries what is described above: your messages and
the app data the assistant took. The conversation still goes through the L×Box
chat server and is kept there for 30 days. The key stays on the phone: it does
not get to the L×Box server, the log or the conversation file. Deleting the key,
turning off the chat or uninstalling the app erases it.

**Who reads it.** The developer can read the conversations to find faults and
improve the assistant. The promo code links your conversations with each other,
and the developer knows whom the code was given to.

**How long it is kept.** On the L×Box server — 30 days after the last message
of the conversation, then deleted. An answer you report and your rating of the
conversation with its note are kept for the same time. The phone keeps the
current conversation so that it is not lost when the app is closed: it is
erased when you start a new one, turn off the chat or uninstall the app, and by
itself after 30 days. The assistant keeps short notes about
your past conversations, to help you better in a new one: as long as the
conversations themselves, 30 days. It remembers only the conversations of this
phone: after a reinstall, on a new phone or after the chat is turned off it does
not remember the past ones. The AI service keeps requests and
answers for up to 30 days, and longer if a request breaks its rules.

**What you control.** The gear in the chat sets what the assistant does without
asking; by default it reads and changes the settings by itself and asks before
deleting data. When you connect your own model, it asks before every change until
you allow otherwise. **Turn off AI chat** in the same place stops the chat and removes
the conversation from the phone; what was already sent stays on the server until
its 30 days are over. To have it deleted earlier, write to the
[contact](#contact) below.

**Usage statistics** are on while the chat is active; turning them off also turns
off the chat. The statistics ID is not sent to the chat server, and
neither the promo code nor the key of your own model is sent to the statistics
server.

What exactly the app and the server send to each other is described in
[AI_CHAT_PROTOCOL.md](https://github.com/Leadaxe/LxBox/blob/develop/docs/AI_CHAT_PROTOCOL.md).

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

**Speed tests.** A test file is downloaded from the endpoint you select to
measure throughput.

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
the developer's behalf and may pass through Google. With your own model it is
processed by Google under your key. Requests you or the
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
