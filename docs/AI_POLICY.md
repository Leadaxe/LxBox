# AI Policy

**Application:** L×Box (`com.leadaxe.lxbox`)
**Last updated:** 27 December 2026

> Русская версия: [AI_POLICY.ru.md](AI_POLICY.ru.md)

## Summary

* AI works in L×Box in the AI chat. Until you connect it, the chat sends no
  messages and none of your data. AI also checks messages in the
  [L×Box chat](#the-lbox-chat).
* There are two ways to connect it: a promo code or your own key, **BYOK**
  (Bring Your Own Key).
* Either way the conversation goes through the L×Box chat server. Your own key
  stays on the phone and is sent only to the service you chose: to Google or to
  the address you entered yourself. If you turn on **Go through the L×Box
  server**, the key passes through the L×Box server too.
* The assistant changes settings within what you allowed. The changes can be
  brought back with **Undo all**.
* AI makes mistakes. Check what matters and report wrong answers with the flag
  under the answer.

What the app does with data outside the AI chat is described in the
[Privacy Policy](PRIVACY_POLICY.md).

## Where AI is used

The AI chat (menu → **Chats** → **Ask AI**) is an optional assistant that helps to set up
the app and find problems.

Apart from it, on Android 16 and newer you can let a system AI assistant control
L×Box — **off by default**. What it receives is described in the
[Privacy Policy](PRIVACY_POLICY.md) and in the [guide](AI_ASSISTANT.md). The
rest of this page is about the AI chat only.

## Two ways to connect

| | Promo code | Your own key, BYOK (Bring Your Own Key) |
|---|---|---|
| Who prepares the answer | An AI service on the developer's behalf | A model of the service you chose, under your key |
| Whose terms | L×Box | The rules of the service you chose and this policy |
| Limits and payment | The limit of the promo code | Your limit or bill at the service you chose |
| Where the key is | There is no key | On the phone; with **Go through the L×Box server** it passes through the L×Box server |
| Through the L×Box chat server | Yes | Yes |

### Your own key (BYOK)

Who contacts the service you chose, the phone or the L×Box server, is decided by
the **Go through the L×Box server** checkbox in the settings of your own model. It
is off by default.

**The checkbox is off.** The L×Box chat server prepares the request, and the app
itself sends it to the service, from the phone and under your key. The key does
not get to the L×Box server.

```
Phone ── message ────────────► L×Box server
Phone ◄─ prepared request ──── L×Box server
Phone ── request and key ────► Service
Phone ◄─ model's reply ─────── Service
Phone ── model's reply ──────► L×Box server
Phone ◄─ assistant's answer ── L×Box server
```

**The checkbox is on.** The app passes the key to the L×Box server together with
the message, and the server itself contacts the service. The checkbox is for when
the service does not answer from your country.

```
Phone ── message and key ────► L×Box server
           L×Box server ── request and key ─► Service
           L×Box server ◄─ model's reply ──── Service
Phone ◄─ assistant's answer ── L×Box server
```

The server contacts only the services on its fixed list. There is no such checkbox
for an address you entered yourself, unless it is the address of a known service:
OpenAI, OpenRouter or DeepSeek. Requests to other addresses always go from the
phone.

If the service refuses because of the country and the checkbox is off, the chat
offers to turn it on. It is never turned on without your consent.

The key does not get to the log or the conversation file. Deleting the key,
turning off the chat or uninstalling the app erases it from the phone.

The key of one service is not sent to the address of another. To show the list of
models, the app asks the service for it with your key as soon as the address and
the key are entered.

If you entered your own address, its owner receives your key, your messages and
the data the assistant has read. How they are kept and used is up to that owner.
On the free quota Google uses requests and answers to improve its products, and
people at Google may read them; on the paid quota it does not.

Use the app according to the laws that apply to you, and the key by the rules of
the service you chose. For Google these are the
[terms of the Gemini API](https://ai.google.dev/gemini-api/terms).

## What the assistant may take

To solve your request, the assistant may take any information available to the
app — with your permission, and nothing the app itself has no access to. You
give the permission when you activate the chat; the gear and the lock in the chat
narrow it at any time: what is not allowed there, the assistant asks for on a
card, and you can refuse.

Usually it takes:

* app settings: servers with their addresses, rules, subscriptions, DNS;
* logs, as they are except Wi-Fi names — they may contain addresses of sites and servers;
* the state of the app: whether the VPN is on, current connections (address and
  app), results of checks (a site, a server, your Tailscale devices), crash
  reports and performance data, usage counters, the list of files received over
  Taildrop without their contents;
* phone model, Android version, language, app version, battery optimisation
  state;
* the network: its type, whether there is IPv4 and IPv6, addresses in the local network, routes, DNS. Of the
  phone's public address only the beginning is taken;
* the list of installed apps.

Your messages, the promo code, the app version and language, and a random number
by which the chat server recognises the device are sent with every request: the
chat cannot work without them. The app sends no phone identifier, name or e-mail.

### What is cut out

In settings and configs the app replaces keys, passwords and the secret part of
subscription links with labels before sending; the addresses of servers and of
subscription sites stay visible. Links to public sites — GitHub, Wikipedia, Telegram
and the like — are sent whole, only a password or a key in their parameters is cut
out.

A subscription link is hidden. It is sent open in two cases: the subscription is on a
public site such as GitHub, or it has more than 500 servers: we take such a list for a
public one. A name and a password in the address itself are cut out even then.

Names and addresses of Wi-Fi networks are replaced with labels too, in
the logs as well; nothing else is cut out of the logs. A password typed
as plain text in a message may not be recognised — do not write passwords in the
chat.

If your message has a new link to a subscription, a server or a page, the app asks
before sending: send with it or cut it out. The assistant does not see a link that
was cut out, but can add it to the app. A link goes without asking if you ticked
**Always trust** or if **Bypass permissions** is on; with a promo code it is on from
the start. The keys and subscriptions the app
already has are replaced with labels in any case.

## Where the data goes

* **The L×Box chat server** — always.
* **An AI service** — with a promo code: it prepares the answer on the
  developer's behalf.
* **Google or the owner of the address you entered** — with your own key: a request with your messages and the app data
  the assistant took. It is sent by the phone, or by the L×Box chat server when
  **Go through the L×Box server** is on.
* **A relay on Google** — when the chat server does not open directly or cannot
  take a request from this connection.
* **GitHub** — when you open the chat, the app asks for the current address of
  the server.

If you have used the AI chat or written to L×Box, the app asks the L×Box server whether there
are new messages for you: when you start it and once a day while it is open; if this did not work,
once more after the VPN connects. While a conversation is not ended or an answer from L×Box is
expected, it asks more often: after 10 minutes, then after 30, then about every two hours. It sends only the
access key of the device, a random number: no list of conversations, no messages and no settings.
**End conversation** and deleting a conversation also send the numbers of that conversation and of its
last step. When the app is closed or in the background, it does not ask.

To stop this, turn off **Share usage statistics**: the AI chat and writing to L×Box go off with it,
and the key is erased from the phone. If you never wrote to L×Box, **Turn off AI chat** is enough.

What exactly the app and the server send to each other is described in
[AI_CHAT_PROTOCOL.md](https://github.com/Leadaxe/LxBox/blob/develop/docs/AI_CHAT_PROTOCOL.md).

## The L×Box chat

Messages to L×Box. If you write to us in the “L×Box” chat, the text of your message,
the app version, the system, the language and a random device number are kept on the
L×Box server for 30 days. Before it is sent, an AI model by Anthropic checks the
message: it rewrites rudeness and swearing, and you see what was sent. The original
text is then not kept. A person replies. No name, email or phone number is needed.

Along with the message the app sends data about the phone: maker and model, Android
version, processor type, core version, network type, and whether background work is
allowed. It also sends a summary of how the app is used: which features and settings are
on, what failed and how often things happen, with no addresses, names or keys, as
described in the [Privacy Policy](PRIVACY_POLICY.md#usage-statistics). This data is kept with the message for the same 30
days under the same device number and helps us understand the problem. The statistics ID
is not sent with the message, and messages are not matched with the records of the
statistics server.

To write you press **Write** and agree; this turns usage statistics on. Keys and links in
these messages are not cut out: a person reads them. A message to a conversation with the
assistant that you have deleted comes here too, with a line about which one it was. Turning statistics off closes
writing and unlinks the device. Until you agree, reading the news in this chat sends
nothing to the L×Box server.

## What the assistant does on the phone

* By default it reads and changes the settings by itself and asks before deleting
  data. After you connect your own key it asks before every change until you allow
  otherwise. The gear in the chat changes this.
* Every action is visible in the chat: what was called and what came of it.
* **Undo these** takes back the last card of changes, **Undo all** returns the
  settings to how they were before the first change. A few things cannot be
  brought back, and the card says so in advance. After either button the
  assistant is told what was undone. The buttons
  are there while you are in the chat and for 10 minutes after you leave it.
* If the connection to the assistant is lost after changes, the app may return the
  settings by itself.
* **Stop** — the square in place of the send button — stops the assistant: the
  action in progress is finished, the next ones do not start.

## AI makes mistakes

The answer is prepared by a model and may be wrong, incomplete or outdated. Check
whatever important things depend on, and do not make decisions on its word alone.

Mark a wrong or unacceptable answer with the flag under it: the report goes to the
developer together with that answer.

## Who reads it and how long it is kept

The developer can read the conversations to find faults and improve the assistant, and can
write to you in a conversation: such a message is signed **L×Box team**.
The promo code links your conversations with each other, and the developer knows
whom the code was given to.

| Where | What | How long |
|---|---|---|
| L×Box chat server | The conversation, answers you reported, your rating with its note | 30 days after the last message |
| L×Box chat server | Short notes about past conversations of this phone | 30 days, as the conversations themselves |
| Phone | The last 50 conversations | Until you delete them, turn off the chat or uninstall the app; a new one pushes out the oldest. They do not go into backups |
| AI service (promo code) | Requests and answers | Up to 30 days, longer if a request breaks its rules |
| The service you chose (your own key) | Requests and answers | Google — under its terms; your own address — by the rules of its owner |

After a reinstall, on a new phone or after the chat is turned off the assistant
does not remember past conversations.

## What you control

* **The gear in the chat** — what the assistant takes and changes without asking.
* **Delete the key** — erases your own key from the phone.
* **Delete conversation** — removes a conversation from the phone.
* **Turn off AI chat** — turns off the chat and removes all conversations from the
  phone. What was already sent stays on the server until its 30 days are over.
* **Have it deleted earlier** — write to the [contact](#contact) and give your ID
  in the chat, it is in the chat settings.

Usage statistics are on while the chat is active; turning them off also turns off
the chat. The statistics ID is not sent to the chat server, and neither the promo
code nor your own key is sent to the statistics server.

## Changes

Material changes to this policy will be published in this file; its history is
visible in the repository's commit log.

## Contact

Questions about this policy: [leadaxe@gmail.com](mailto:leadaxe@gmail.com)
Issues: <https://github.com/Leadaxe/LxBox/issues>
