# 802 — In-app AI help chat

| Field | Value |
|---|---|
| Status | In progress — the app side is in `develop` (core 1.15) and passed on an emulator with the live server and the real model on 2026-12-22; mockups and texts approved by the owner 2026-12-22 |
| Date | 2026-12-10 |
| Related specs | [750 AI assistant network control](750-ai-assistant-network-control.md), [592 Debug API help parity](592-debug-api-help-parity.md), [356 support message feed](356-support-message-feed.md), [422 feed gated by update consent](422-support-feed-gated-by-update-consent.md) |
| Server side | lxbox-support-bot, task `002-app-chat-worker` (private repo) |

## Problem

L×Box already exposes everything an AI needs to diagnose and change the
network setup: the Debug API and the §750 assistant gateway. Two entrances
reach it today — the Android system assistant (AppFunctions: Android 16,
early-access assistants only) and an agent on a computer over USB. Almost
nobody can use either. A person who needs help ends up in the Telegram chat,
describes the setup in words, and changes it by hand.

## Permissions and prototype (owner, 2026-12-22, evening — overrides what differs below)

The owner's words: «должна быть шестеренка еще — там настройки что отправлять и
делать боту можно что нет какие права есть; по умолчанию: 0 — bypass
permisions; 1. забирать логи 2. забирать конфиги (анонимизированые) 3. менять
конфигурацию 4. пользоваться api для диагностики и изменений»; «там, где
галочки не стоит, он задает вопросы, и я ему отказываю»; «ключики должны быть
вырезаны. Из логов можно ничего не вырезать»; «где-то в строке … израсходовано
25%».

- A gear in the chat opens **AI chat settings**: *Bypass permissions* (on by
  default) and four switches — *Read logs*, *Read configs*, *Change
  configuration*, *Use the app API*. A switch that is on: the assistant does it
  by itself. Off: it asks in the chat with a card, and the person may refuse.
  With *Bypass permissions* on the four are on and locked.
- Even then the assistant asks before a *Dangerous change* and before a call
  that puts a key next to an address its own server record does not have
  (editing the server itself — MTU, port — is not asked about): a line
  planted in a server name or a log could otherwise make it delete data or give
  a key away.
- Permissions live next to the device token, outside of every backup.
- What the assistant did by itself is seen in the chat: reads and sent data as
  one-line service messages with the status code, changes as a card with a
  status on every line.
- The consent to send data is given once, on the code screen, above Activate.
- Logs (`/logs`, app log, logcat, core stderr) leave as they are, without
  labels, except names and addresses of Wi-Fi networks. Settings and configs keep the labels.
- The server returns `limit.used_percent`; under the consent line above the input
  the chat shows «Limit used: 25%».
- The level and the lock (*Bypass permissions*) are also buttons at the top of
  the chat: a tap switches at once, without a warning about the cost (owner,
  2026-12-22). The settings screen shows the same icons with captions. The level
  is a chess piece: a pawn, a knight, a queen (owner, 2026-12-22).
- *Intelligence* — Low, Medium, High (default) — is in the same screen; the level
  and the permissions go in the envelope of every step (`level`, `permissions`)
  and work from the next step. They only tell the model what to expect, the app
  decides by itself.
- After a code is entered the assistant writes first (event `start`).
- *Turn off AI chat* is in the chat settings, not in a ⋮ menu.
- The conversation lives in the app process, not on the screen: the person may
  leave the chat, the assistant goes on. When it has answered or waits for a
  decision and the chat is not on the screen, the menu item «AI chat» and
  the ≡ button of the home screen get an orange dot until the chat is opened (owner, 2026-12-22). A message that was
  not sent stays in the input when the chat is closed.
- A read answer is at most 1 MiB, the answers of one step 1.5 MiB (the
  server takes a request of 2 MiB; owner, 2026-12-22); a larger
  one is replaced by its size, the model narrows the request.
- After a change batch the app adds `rebuild {status, body}` to the result next
  to which it rebuilt the config. A failed rebuild cancels the VPN restart.

## Goal

An item in the left menu (owner, 2026-12-22) opens a chat. The chat is unlocked
with an access code that the owner issues. The person writes what they want; a
model (Claude) on our server reads the app's state and changes it
through Debug API calls that the app runs on the phone. Every change is
confirmed by the person.

## Entrance and access code (owner, 2026-12-22)

**Menu item.** `HomeDrawer`, second group, right under Diagnostics: icon
`forum_outlined`, title «AI chat», subtitle «Ask for help with the setup». It
is visible to everybody, with or without a code. It is a different thing from
«AI assistants» in App Settings → Automation (§750), hence the other name.

**Code.** The owner's words: «чтобы его активировать, надо получить специальный
промокод, код делается на сервере, он для одного устройства только, мне нужен
функционал выписывать и отзывать эти ключи».

- Without a code the chat screen shows one field, **Access code**, and
  **Activate**. Case, spaces and dashes do not matter. Nothing is sent before
  Activate.
- The first activation binds the code to this device: the server answers with
  a random token, the app keeps it and sends it with every chat request. The
  code itself is not needed again. No device identifier is read or sent.
- The same code on another device is refused.
- The token lives in `noBackupFilesDir`: Android backup or a phone transfer
  must not produce a second device with the same token. It is not part of the
  app's own backup, the Debug API does not return it, and it is one of the
  secrets that are labelled.
- Reinstalling the app, clearing its data or a new phone loses the token. The
  owner unbinds the code, and the person enters it again.
- A revoked code stops working from the next request. Text already on the
  screen stays, the input is replaced by «Enter another code».
- An activation whose answer was lost (connection cut) may be repeated: the
  app makes the token itself before the request and repeats the same one; the
  server treats the same code with the same token as success.

| State | Text |
|---|---|
| intro | Describe a problem or what you want to set up. The assistant looks at the app settings and prepares the changes. Nothing changes until you confirm. |
| under the field | One code works on one device. |
| no such code | This code does not exist. Check the letters and numbers. |
| used elsewhere | This code is already taken by another device. Look for another one. |
| revoked, on entry | This code was revoked. |
| revoked, in the chat | Your access code was revoked. The chat is closed on this device. — Enter another code |
| too many attempts | Too many attempts. Try again in an hour. |
| hourly limit | You have sent 100 messages in an hour. You can write again at 17:40. |
| daily budget spent | The assistant has reached its limit for today. It will be back tomorrow at 03:00. |
| no network, server down | No connection to the chat server. Your message is not lost. — Try again |

Times are shown in the phone's time zone; the budget day is a UTC day.

## Usage statistics (owner, 2026-12-22)

The owner's words: «ai чат автоматом включит статистику, галка включена и
нельзя убрать».

- The code screen shows a ticked box that cannot be unticked, «Share anonymous
  usage statistics», with «Always on while the AI chat is active. See what is
  sent». The person sees it before Activate.
- A successful activation turns usage statistics (§809) on, whatever was chosen
  before, on every install channel including F-Droid. A failed activation
  changes nothing.
- While the chat is active, **Share usage statistics** in App Settings →
  General is on: «On while the AI chat is active. Turning it off also turns off
  the AI chat.» Switching it off asks first (owner, 2026-12-22): the
  conversation is lost and the assistant is not available until a code is
  entered again. Without a connection to the chat server both stay on. The other two switches (only through the
  VPN, not in roaming) stay the person's choice.
- **Turn off AI chat** in the ⋮ menu of the chat asks: «Turn off the AI chat?
  The conversation is removed from this device. On the server it is kept for
  up to 30 days. Your access code can be entered again on any
  device. You will be able to turn usage statistics off in App Settings.» It
  unbinds the code on the server. Without a connection it is not done, the app
  says so.
- It also returns the permissions to the defaults: connecting an own model may have
  turned them off. The level of the assistant stays as chosen.
- After that, and after the code is revoked, statistics stay on and the switch
  is unlocked.
- **Delete my data** keeps working while the chat is active: the server record
  is deleted and the ID replaced, statistics stay on with a new ID. Today the
  same button turns statistics off.
- An unreachable statistics server or a remote stop of sending does not block
  the chat.
- The statistics ID is never sent to the chat server, and the access code is
  never sent to the statistics server: the summary stays anonymous although
  the owner knows whom the code was issued to.
- An uninstalled or cleared app loses both the token and the ID, as now.

## Flow

1. The person opens the chat and writes a request. Only the text leaves the
   phone. A permanent line above the input: «Messages are sent to L×Box servers
   and AI services.»
2. The model answers or says what data it needs (owner, 2026-12-10):
   `request` with `what[]` — `config`, `logs`, `apps`, `device`, `network` —
   and one sentence why. The app shows a **data card** that lists exactly
   those kinds, with two buttons, **Send** and **Decline**.
   - **Send** — the listed kinds leave. Consent is per kind and holds for
     this conversation only; a new conversation asks again.
   - **Decline** — nothing leaves; the model goes on with advice in words.
   - API reads follow the same consent: the app maps each read route to a
     kind and answers `consent_required` for a kind not yet approved. Until
     the first consent no `run` is executed.

   | Kind | What leaves |
   |---|---|
   | `config` | app config (see *App snapshot*), secrets labelled |
   | `logs` | error log; it may hold addresses of sites that did not open |
   | `apps` | installed apps: package and name |
   | `device` | Android version, device model, app and core version, battery optimisation state |
   | `network` | network type, VPN on or off; the Wi-Fi name is a label |
3. The model replies with **batches of Debug API calls**. Independent calls
   come in one batch; a later batch depends on the results of the earlier one.
4. The app runs every batch locally and returns the results:
   - a batch of reads runs at once, no button;
   - a batch with any change is shown as a **change card** first (below), and
     runs only after **Apply all**. What counts as a read — see *Reads and
     changes*.
5. The model writes the result for the person.

## Navigation buttons (owner, 2026-12-10)

An answer may carry buttons that open a screen of the app: item `open` with
`label` and `link`. The link is the app's existing pseudo-protocol
`lxbox://route:<screen>[/<tab>]` (§357, `kNudgeRouteScreens`: servers,
routing, dns, vpn-settings, app-settings, speedtest, diagnostics, stats,
config, debug, about, profiler). Only `route:` is accepted from the chat;
`add:` and `share:` are not — adding goes through the change card. A link
this version cannot resolve is not shown (`isResolvableNudgeAction`). The
chat stays in the back stack: Back returns to the conversation.

## What the model can call

- **Every Debug API route.** The §750 allow-list (`assistantPolicy`) is the
  Android assistant's filter and stays as it is for AppFunctions; the chat
  does not use it.
- Two rules replace it:
  1. **No secret leaves the phone** — see *Secrets*. A route that returns
     secrets (`reveal=true`, node link export, backup) runs, and its answer
     is masked like everything else.
  2. **Every change goes through the change card.**
- The server knows the API of every released version (owner, 2026-12-10): the
  app sends only its version. The help of each release
  (`GET /help?format=json`, 181 entries on 2026-12-22, each with its class) is uploaded
  to the server's database as a release step. A version the server does not
  know (a dev build) gets `need_help`, and the app sends its help itself, for
  that conversation only.

## Reads and changes

The method alone does not tell a read from a change: checks are `POST`
(`/assistant/check-url`, `/action/check-config`, `/folders/{id}/probe`), and
the model is not trusted to say which is which. The app classifies every call
itself, from a table kept next to the router:

| Class | Routes | Runs |
|---|---|---|
| Read | every `GET`; `POST` checks and probes that store nothing: `/assistant/check-url`, `/assistant/check-exit`, `/action/check-config`, `/action/urltest`, `/action/urltest-all`, `/action/pathmtu`, `/folders/{id}/probe` | at once |
| Change | every other `POST`, `PATCH`, `PUT`, `DELETE` | after the change card |
| Dangerous change | `DELETE` anything; whole-state writes (`PUT /config`, `POST /backup/import`, `PUT /settings/config_locked`); the Debug API's own settings; routes that send data off the phone (`POST /taildrop/send`, `POST /usage/send`); deletion by `POST` (`/taildrop/inbox/delete`, `/logs/clear`, `/action/clear-srs`); `/impair/*` | after a **red** card |

Six help entries carry several methods (`GET|PUT /settings/node_sort`,
`GET|PUT|DELETE /settings/ping_options/groups/{tag}` and others): the class is
taken by the method of the call, not by the entry. Routes that only look like
checks are changes: `/action/check-updates` goes to the network,
`/action/refresh-subs` and `/action/download-srs` rewrite stored data,
`/profiler/live/start`, `/nudges/preview` and `/action/toast` show or start
something on the phone.

A route missing from the table is a change. A unit test fails when the router
has a non-`GET` route the table does not name.

Reads never get secrets put back (see *Secrets*, step 5): a read runs without
the person seeing it, and `check-url` requests an address the model chose.

## Batches

- Batch format, model → app:

  ```json
  [
    {"method":"POST","api":"/assistant/check-url","body":{"url":"https://youtube.com"}},
    {"method":"GET","api":"/assistant/app-route?app=com.google.android.youtube"},
    {"method":"POST","api":"/assistant/check-exit","body":{"direction":"vpn-1"}}
  ]
  ```

- Results, app → model: an array in the same order,
  `[{"status":200,"body":…}, …]`.
- Every answer goes back to the model as it is — status code and body, errors
  included (secrets labelled); the model decides what to do next.
- The app runs the calls of a batch **in order**. A change batch stops at the
  first call that returns ≥ 400; the result array marks the calls after it as
  `{"status":0,"skipped":true}`.
- A batch goes through the same handlers as the Debug API server
  (`buildDebugRouter`, `DebugContext`, `errorMapper`), without the HTTP server,
  token and Host check — the way `assistantGatewayCall` does it today.

## Workspace copies (owner, 2026-12-22)

The owner's words: «еще боту надо давать возможность не бекапы делать а
создавать копии рабочих пространств — для этого сделай отдельный api доступный
и в debug api создать удалить переименовать».

Debug API `/workspaces`: list, `POST` — copy the current settings under a new
name, `PATCH /workspaces/{name}` — rename, `DELETE /workspaces/{name}`. The copy
is made aside: the current workspace stays the same, the VPN is not touched
(«Save as» on the home screen makes the copy the current one). A taken name is
refused, never overwritten. The current workspace cannot be deleted. Creating
and renaming are changes, deleting is a dangerous change. Switching between
workspaces stays with the person, on the home screen. The model makes a copy
before large changes instead of a backup.

## Change card

```
┌──────────────────────────────────────────────┐
│ Changes                                      │
│ 1  Create Direction "Germany"                │
│    POST /directions                       ▸  │
│ 2  Create rule YouTube → vpn-2               │
│    POST /rules?rebuild=true               ▸  │
│ 3  Restart VPN                               │
│    POST /action/reload-vpn                ▸  │
│                                              │
│          [ Cancel ]   [ Apply all ]          │
└──────────────────────────────────────────────┘
```

- Each line: a plain-language label (written by the model in the batch,
  field `label`), and under it the call itself in small type — method and
  path, written by the app from the call it will run, never by the model. ▸
  unfolds the request body (JSON). A call that carries a secret label shows
  «uses key: <where the key comes from>» (the server or subscription name),
  and for a URL — the host the key will be sent to.
- After the run each line gets its status code: ✓ 201, or ✗ 409 with the
  error text.
- **Red card** with an extra line «What will be lost» for the *Dangerous
  change* class. The class is decided by the app's table, not by the model.
  Before the model's words the app writes its own line for a folder or a subscription,
  because the model may not mention the servers: «Folder “Work” and 12 servers in it»;
  with `keep_servers` — «12 servers from it become standalone»; «Subscription “X” and
  its 40 servers» (owner, 25.12.2026).
- A change batch is written without `?rebuild=true`; the app does one rebuild
  after the last call (Debug API tip «Batch mutation → single rebuild»).
- A change may cut the phone off from the chat server (a rule, a Direction,
  Stop VPN). The app keeps the results of the batch and sends them when the
  server answers again; the card stays with its statuses meanwhile.
- Mixins are changes like any other: the model is told to call
  `GET /mixins/{id}/preview` first and to put what the mixin changes in the
  label.

## Report an answer

Every answer of the model has a flag icon. It asks «Report this answer? The
answer and your question will be sent to the L×Box developer.» — Cancel /
Report. Google Play requires it: an app with a generative AI chat must let the
person report offensive content without leaving the app (AI-Generated Content
policy, checked 2026-12-22).

## App snapshot

What **Send** on the data card sends — the **app config**, not the sing-box
config: subscriptions and folders, servers, Directions, rules, mixins, DNS,
variables and settings (the storage as `GET /backup/export?include=storage`
gives it), plus the error log (`GET /logs?level=error,warning`). The sing-box
config is read on request through the API.

Core log lines are in the log only while «Forward sing-box logs» is on
(`core_logs_enabled`); with it off the log holds the app's lines alone. The
model may turn it on — a change, through the card.

Binary answers (`.srs`, `cache.db`, `heap.pb` and other profiles) are never
sent: the model gets `{binary: true, size}`. Secrets cannot be found in them
by text replacement.

Size rule:

- **≤ 50 servers** across all subscriptions — every server in full.
- **> 50 servers** — servers as a short list: name, type, address,
  subscription; at most **200** in the list, the rest found by the model with
  a name search; the full record of a server on request.

Group member lists (urltest, selector) are not part of the app config:
Directions are a filter, not a list.

## Secrets

The app replaces every secret with a label before anything leaves the phone,
and puts the secret back in the model's calls before running them.

1. **Collect.** Before each send the app collects all secrets: credential and
   private-key fields of every server (by the contract registry: `secret:
   true`, roles `credential` / `private_key`), subscription URLs, `x-hwid`,
   WARP and MASQUE accounts, the Debug API token, the local proxy password.
   Names and addresses (SSID, BSSID) of Wi-Fi networks too (owner, 2026-12-25:
   «с устройства уходить не должно»): in rules, the core config, the history,
   the network snapshot, the state of connections and the logs. On the screen
   the person sees the name itself. A name shorter than 8 characters is found
   only by its place (a field, `ssid=…`), not in free text; what the person
   types in a message as a short name leaves as typed.
2. **Label.** Each distinct value gets a number for the whole conversation:
   `<D>KEY1<D>`, `<D>KEY2<D>`. `<D>` is a random string chosen once per
   conversation so that it does not occur in the data being sent. Before each
   later send the app checks the new data (the person's message, a new log, a
   new subscription) for `<D>`; a match is itself replaced by a label.
3. **Replace outgoing.** Plain string replacement in everything that leaves:
   snapshot, API answers, error log, the person's messages. A link pasted in
   the chat is labelled before sending, and the model adds it with
   `POST /subs` and the label — no separate input field.
   Plain replacement misses a secret that is **encoded**. So:
   - fields that hold a source as text — `origin.raw`, `raw`, `uri` — and
     links in any text are taken apart, and only the keys get labels (owner,
     2026-12-23: «Мы положили ключ в справочник — теперь справочник
     применяется ко всем данным которые ходят туда сюда»). The model sees host, port,
     SNI and name and can change them. The key is found by its place in the
     link, not by searching for its value: a short password cannot be
     searched for, and one equal to the host would spoil the link. Every key
     of the parsed node must be found and the link put back together must
     give the same node; otherwise — `vmess` and other forms with the host inside
     base64, an unreadable link — one label for the whole value. In `ss` and
     `socks` links with a base64 pair before `@` that part is one label;
   - of a subscription link the host is visible, the path and the parameters
     are one label. In a message any web link with a path or parameters is
     treated so;
   - an error while hiding never stops the conversation (AI PM, 2026-12-24, after a
     defect of the launcher): every link becomes one label, known keys too, the log gets
     a line without the text;
   - a new link in a message is asked about before sending (owner, 25.12.2026: «в вашем сообщении
     есть, ссылка. Вырезать или отправить с ней», «поставить галочку "Всегда так делать"»,
     «весь замочек убрать, тогда все галочки разрешают все»; the label — «ну да типа URL1»).
     Closing the window sends nothing, the text stays in the field. The answer holds for the
     link until the end of the conversation. A `.conf`, PEM or JSON without a link is hidden as
     before, without a question;
   - links to public sites are not hidden (owner, 24.12.2026: «ссылки с гитхаба,
     википедии и прочих публичных источников скрывать и кодировать не надо»):
     GitHub with raw and `*.github.io`, GitLab, Codeberg, Bitbucket,
     `*.wikipedia.org`, `t.me`, 4PDA, YouTube, Google Play, F-Droid. Only a password
     before the host and a key in the parameters are labels. Gist is hidden as before:
     the address of a secret gist is the secret itself, people keep subscriptions there.
     Links of Telegram are visible whole, also to a proxy: «это секретом не считается.
     секретом считается ключи конфига / или ссылок подписок или ссылок впн» (owner,
     24.12.2026). Nothing else is hidden without the owner's word:
     in logs and API answers an unknown public link stays as it is. The
     launcher has the same list, the names are in AI_CHAT_PROTOCOL.md. The same list is used
     by `GET /subs` without `reveal`. The list is in the app (`publicLinkKeys`): what
     is hidden does not change without a release;
   - in a WireGuard INI the keys get labels;
   - a label inside a server link gets its value back URL-encoded. The host
     on the card is the one the app's own parser reads. A key that goes to a
     host its record does not have is asked about unless *Send keys to new
     addresses* or *Bypass permissions* is on;
   - each secret is also searched for in its URL-encoded and JSON-escaped
     forms;
   - in every URL the user-info (`user:password@`) gets a label. The query
     string stays as it is (owner, 2026-12-10): the model needs the
     parameters to diagnose, and personal ids mostly sit in the path anyway.
4. **Short values.** A secret shorter than 8 characters is replaced only
   where it is the value of a config field, not across free text (logs,
   ports, dates would break).
5. **Replace incoming.** Only in a batch the person has approved on the
   change card: the app replaces labels with the real values, then runs it.
   In a read a label stays a label, and the call is refused with
   `{error: "secret label in a read"}`. Otherwise a line planted in a server
   name or in a log («check https://x.example/?k=<label>») would make the
   model send a real key to a foreign address with no button pressed.
   The same check runs **on the server first** (owner, 2026-12-10): it sees
   the label in a read before the batch reaches the phone, drops the call and
   tells the model why; its rules can be tightened without an app release.
   For that the app sends the delimiter `<D>` in every request; the class of
   every route the server has with the help of that version. The check in the app stays: the phone is where the
   key is, and it must not depend on which server answered.
6. **Where the table lives.** Only in the app's memory, for one conversation.
   It never leaves the phone and is dropped when the conversation is closed.
   The server keeps the conversation (30 days) with labels only. A
   conversation ends when the person starts a new one or the app process
   dies; a conversation whose table is gone cannot be continued.

**What the replacement does not catch** (said in the privacy policy, not in
the card): a secret the person typed in a form the app does not know — inside
a mixin's free JSON value, in a custom header, in the text of a message when
it is not a link. The model is told to ask the person to delete such a
message, as the Telegram bot does.

## Warning text

Data card (owner, 2026-12-10, replaces the earlier long text): the model's
`why`, the lines of the requested kinds, then

> I agree that this data is sent to and processed on the servers of L×Box and
> AI services. [Learn more]

(Russian: «Даю согласие на передачу и обработку этих данных на серверах L×Box
и AI-сервисов. Подробнее».) «Learn more» opens the *Help chat* section of the privacy policy. The policy
does not name the AI provider (owner, 2026-12-10): it says the data is
processed by an AI service provider on the developer's behalf. Google Play
(User Data policy, checked 2026-12-10) asks for «any parties with which …
data is shared» without requiring names, and does not count a service
provider acting on the developer's instructions as sharing. It does require
«the developer's data retention and deletion policy», so the policy states
the retention: 30 days on our server, up to 30 days at the AI service (longer
if a request is flagged as a violation of its rules) — see *Retention at the AI
service*.

Lines of the kinds:

- `config` — «App settings. Servers with addresses, rules, subscriptions. Keys,
  passwords and subscription links are cut out.»
- `logs` — «Error log. May contain addresses of sites that did not open.»
- `apps` — «Installed apps. Names and package names.»
- `device` — «Device. Model, Android version, L×Box version, battery
  optimization.»
- `network` — «Network. Network type, VPN on or off, IPv4 and IPv6, addresses
  in the local network, DNS. Wi-Fi names are hidden.»

Translations go through the usual l10n.

## Retention at the AI service (checked 2026-12-22, official documentation)

Requests and answers are deleted within 30 days; content flagged as a violation
of the usage policy is kept up to 2 years, its safety scores up to 7 years. It
is not used for training without permission. The chosen model requires the
30-day retention.

## Protocol with the server

JSON, `POST /v1/activate` once and `POST /v1/chat` per step, the device token
in the `Authorization` header, no streaming.
The full protocol (envelope, event and item types, error codes, retry) is in
the server spec, `002-app-chat-worker` § «Протокол приложение ↔ воркер». In
short:

- request: `{v, conversation, seq, app:{version, platform, locale}, delimiter,
  events[]}`, events `help` (only after `need_help`), `message`, `data`, `data_declined`, `results`,
  `run_cancelled`;
- response: `{v, conversation, items[], done}`, items `text`, `open`
  (`label`, `link`), `request`
  (`what[]`, `why`),
  `run` (`id`, `calls[]` with `label`, `method`, `api`, `body?`);
- error: `{v, conversation, error:{code, message}}`; `message` is ready to
  show.

`conversation` is a random string made by the app per conversation. The hourly
limit (100 messages, owner 2026-12-22) counts by the access code, not by the conversation.

## Copy and share (owner, 2026-12-22)

The owner's words: «хочу чтобы ты код здесь писал и давал кнопку его
скопировать и чат я хочу иметь возможность отправить, а любое сообщение
скопировать».

- The chat settings show the access code with a **Copy** button. It is kept next
  to the device token and is masked in what goes to the server. A chat activated
  by an earlier version has no code saved and no such row.
- **Share conversation** in the chat settings gives the conversation as a text
  file to the system share sheet: the messages and a line for every action.
- A **Copy** button stands under every message, of the person and of the
  assistant.
- The chat settings show the person's ID, `LX-7F3A-92C1`, with **Copy**, and the
  shared file has it at the top. The owner's words: «я хочу чтобы человек мог
  мне прислать код и сказать у меня проблема почитай». It is the first 8 hex
  digits of the SHA-256 of the device token: the same for all conversations of
  this phone until the chat is turned off, and the token cannot be got from it.
  The token itself is never shown.

## Long steps (owner, 2026-12-22)

The owner's words: «и давай в приложении будут точечки гореть как типа моделька
думает». While the app waits for the server, three dots light up in turn. A
long step comes in parts: the server says what it is doing, the line stands next
to the dots and is not kept in the conversation, the app asks to continue by
itself. The person may write at that time: the message stops the work.

## The conversation on the phone, a later question, the rating (owner, 2026-12-23)

- A conversation is kept on the phone (since 25.12 there are several, see
  [Chats](#chats-several-conversations-owner-2026-12-25)) and survives closing
  the app: the messages, the cards, the step without an answer, the table of
  labels. A batch of changes cut by
  closing the app is not repeated: the assistant is told to look at the state.
- The assistant may ask later: «надо сделать отложенный вопрос после
  рекомендаций». The question appears in the chat at its time, with a clock. No
  notification («отложенный вопрос оставить все таки до открытия экрана а не в
  уведомление»); an orange dot calls to the chat.
- «How was the conversation?» — Good or Bad, one tap sends it. Until 25.12 each
  had a field for words; the owner took it out: «оценку разговора просто без поля
  ввода, а то лень два действия сделать». It appears once
  per conversation after 30 minutes of silence, with the same orange dot. A later
  question goes first.
- In the Russian interface the assistant is called «AI-помощь».

## Chats: several conversations (owner, 2026-12-25)

The owner: «Так, а чё там нового? Я вот не вижу, чтобы там несколько чатов было
до сих пор.» Menu → *Chats* always opens the list («да, «Чаты»»). No windows and no
notifications: «попапов на сообщение больше не будет, будет точка оранжевая».

**Files**, all in `no_backup/ai_chat`; «они в бекап не должны попадать!» is held by
a test:

- `chats/<key>.json` — one per conversation. The first key is `head` (`kind`,
  `conversation`, `title`, `last`, `unseen`, `account`, `bound`, `gone`, `pending`,
  `deleted`, `state`, `by`, `finish`); the list reads only it. Unknown fields and
  entries survive a rewrite, a conversation of an unknown `kind` is neither shown
  nor touched. The names are common with the launcher.
- `account` — a random mark of one activation, also in `state.json`. Another one
  means that the conversation is only read. A build with one conversation drops the
  field; it is found again by `bound`, the prints of the token and the code.
- `state.json.bak` — a second copy: a damaged file must not cost the access.
- `answers/<conversation>/` — only of the open conversation.
- The `conversation.json` of earlier builds is moved into the list. The old file
  stays as `conversation.json.old` until the next start, and the conversation is
  taken from it if the new file is not read.
- A conversation without a message of the person is not kept, except when it has
  taken over the guard of a deleted one.

**Limits.** The last 50. A new one pushes out the oldest, but not the one on the
screen, not one that waits for the server or the person, and not one with a way back.
Only read: older than 30 days, another activation, forgotten by the server, a
damaged file. Messages a forgotten conversation did not take go into a new one.

**The settings are common.** One conversation changes them at a time: a line, held
until the link is checked and, if needed, everything is put back. The snapshots stay
one for the app and belong to the one that changed last:

- Before the next one changes anything, the changes of the previous one are checked.
  Not yet at work — their snapshot passes on and guards both. The link cannot be
  checked — nothing is changed, the card stays.
- An automatic undo tells every conversation whose batches it has undone.
- *Undo all* is only in the one that changed last; the other has the line «Позже
  настройки менял другой разговор. «Откатить всё» теперь там.»
- Deleted in the middle of a change: the call that runs is finished and checked,
  the next ones do not start, then the file goes. If the link is lost, everything is
  put back; the app log and the open conversation say so.
- Ten minutes for *Undo all* are counted from leaving the chats altogether.

**News.** The device asks, not a conversation (owner, 26.12): «не для разговоров тогда
спрашиваем, а для устройства. … Это сервер нам говорит, что вот в таких-то разговорах
появилась такая-то информация. А клиент может не отправлять ID разговоров.» It asks
while it has the key and has used the AI chat or written to L×Box; no key — no
requests. The terms are kept by the clock in `state.json`, errors are silent.

- Something is awaited (a conversation not ended, a letter): «раз в 10 минут первый раз, потом
  попытка через 30 мин если пусто и далее раз в 2 часа» (`next_s`).
- Nothing is awaited: at the start of the app, at most every two hours, then once a day
  (`rest_s`).
- It did not get through: one more try after the VPN connects, with the delay of the
  subscriptions (`AutoUpdater.postVpnConnectedDelay`); the VPN is already connected — the
  same delay after the failure. In the background it waits for the screen.
- A message to an ended conversation leaves it ended, to a read-only one leaves it read only.
- A message to a conversation deleted here is shown in the L×Box chat with the line «О
  вашем разговоре от 21 декабря: «…»» (owner: «Да, Да, мне нравится»).
- The ids already shown are one list for the device (`shown` in `state.json`, 60 days): a
  deleted conversation does not bring back what has been read.
- A deleted conversation that was not ended is ended on the server with the next question
  (`closing`).
- A revoked code does not erase the key. Turning the AI chat off erases it unless there are
  letters; turning statistics off erases it always.

**End conversation** — without a question; a new message opens it again. *Good* ends it
too. Not available while the assistant works or a card waits.

**Compress conversation** — a card first, then the step `compress`. Not available while
anything waits to be sent. *Stop* leaves the step unfinished, it is repeated before the
next message; after a restart it goes on when the conversation is opened.

**The header:** back with a dot, the name, level, lock, delete, settings. The level and the
lock stood over the message field for a day; the owner, 2026-12-26: «А чё перенесли кнопки
выбора интеллекта и замок вниз? Как будто бы это не очень удобно.»

**Commands** (owner, 2026-12-26: «давай через слэш компакт, слэш end сделаем. Может быть,
даже с подсказками»). `/` as the first character opens a list above the message field:
`/compact`, `/end`; it narrows while typing. No other names (owner, 2026-12-26: «если есть
автокомплит, то алиасы не нужны»). A tap, *Send* or
Enter runs the chosen one, the arrows choose; on `/` alone *Send* does nothing. What is not
available is pale with the reason. A command goes neither to the conversation nor to the
server. An unknown word, a path, words after a command are an ordinary message. Both
actions are also in *Chats* by a long press; *Compress* opens the conversation and asks.

## The L×Box chat: news and letters (owner, 2026-12-25, 2026-12-26)

The owner: «да чат с владельцем закреплен сверху и удалить нельзя.»; the name: «не..
просто L×Box и все / и писать и читать». First in *Chats*, pinned, also without the AI
chat, not counted in the 50.

**News.** The messages of the feed
([nudges](../features/020-APP_SHELL/FUNCTIONS/nudges.md)) come here instead of a full
screen: «да, попапов на сообщение больше не будет, будет точка оранжевая непрочитаного
сообщения». The queue, the hours and `nudges.json` are the same; «Later» and the delay of
«Got it» are gone. Read before the update — here without a dot. Read means it has been on
the screen.

**Letters.** A person answers. The field is closed by the button *Write*: «чтобы поле
ввода разблокировать, включается статистика. Обязательно.» *Write* asks the server whether
it accepts (up to 5 s), then comes the consent window; the consent turns statistics on and
opens the field. Turning statistics off closes the field, unlinks the device and needs a new
consent later; the draft and the letters stay.

- `no_backup/ai_chat/author.json`: `head` (`kind: author`, `last`, `unseen`, `state`),
  `agreed`, `wrote`, `open`, `closed`, `checked`, `draft`, `entries`. No backup, snapshot
  or workspace takes it.
- A letter is on the disk before it is on the net; letters go one by one in the order of
  writing. After a restart the app does not send by itself, *Try again* does, with the
  same `id`.
- A rude letter comes back rewritten: its `text` and `note` are shown, the typed text is
  erased. «если там грубости написаны … она переписывает сообщение нежно и показывает что
  отправила»
- Closed for everyone or muted: a line instead of the field, new answers still come: «Я им
  писать могу, они мне писать не могут.»
- The device token is one with the AI chat and outlives it while the server knows the
  letters (`wrote`).
- The answers are asked for with the common question of the device. No consent or never
  written — the letters give no reason to ask.
- Keys and links in a letter are not cut out; the app log has no text of letters.

## Writing while the assistant works (owner, 2026-12-23)

«Не получается сенд нажать после карточки»: the Send button was closed while a
batch ran and while the server was thinking. Now it is closed only with an empty
field, a limit or an inactive code.

- The message is in the conversation at once and waits in the queue. A batch that
  has started is finished; its results and the message go in one step, the
  results first. Requests not started yet are dropped, the server closes them.
- While the server is answering, the message goes in the next step. A card or a
  batch from that answer is neither shown nor run.
- Several messages go in the order they were written. A step carries at most 19
  events (the server takes 20, one place is for the API description).
- Broken connection, closed app, a limit: the queue is kept on the phone and goes
  once, with Try again.

## Own model screen: saved without Connect (owner, 2026-12-23)

«выбор модели в настройках не сохранился», «изменения без конект должны
сохранстья».

- A connected model: the picked model is saved at once; the key when the input is
  finished — the field lost focus, Done on the keyboard, Check, leaving the screen, the
  app went to the background. An answer in progress is finished with the old ones. An
  empty field does not erase the key. The old key is not kept: with a wrong one the
  chat shows its usual card.
- Not connected yet: what is typed is a draft, in the same file as the key. It is
  there on return, but the chat uses it only after Connect. Turning the chat off erases
  it; an empty field does too.
- A long press on G opens this screen, a short one the list of models; TalkBack
  names both.

## A step of the assistant can be opened (owner, 2026-12-23)

«а эти штуки можно инспектировать?» A tap on a read line or on a call of a change card
shows the method and the path, the request body, the code and the answer; one more tap
closes it. One widget for both (`AiStepDetails`).

- The arrow stands right after the path and the code («справа от пост»), before and after
  the run; the tick, the cross and «undone» keep their place on the right. The whole line
  is pressed. A read line is 36 dp high: there may be many in a row.

- The answer is what the assistant got: with labels, shown as the name of the owner of
  the key, on the screen and in the copied text. The logs are as they are.
- A long answer: the first 20 lines, 2,000 characters at most, the number of lines and
  **Copy all**. JSON is indented; an answer over 64 KB is parsed off the window thread.
- Not answered yet, not run after an error, declined, no saved answer — a short note.
- Answers are kept on the phone for the time of the conversation: one compressed file per
  batch in `ai_chat/answers/<conversation>/`, apart from the conversation file, which is
  written anew at every change. A new conversation and turning the chat off erase them.
  A config of 22 KB takes 3 KB. At the start of the app the files without a step of
  their own are removed. An answer that could not be written does not stop the chat.

## Ordinary actions and deletions: one card, deletions in a red block (owner, 2026-12-23, 2026-12-24)

First «разделить бы»: a red card «Changes that delete data» also held «Turn the VPN back on». Two
cards were not clear either: «откат отменит удаление? не очевидно!», «я бы удаления рисовал бы
внутри изменений вложенным бы блоком». The look was shown to the owner on 2026-12-24: «принимаю».

- A batch is one card *Changes*. Deletions stand in it as a red block *Deletion* in their place
  by order, other dangerous calls — as *Needs attention*; *Cancel*, *Disable* and *Delete* are in
  the block. Numbers run through the whole batch.
- It is carried out in parts, in the order of its calls: ordinary actions in a row, dangerous
  calls in a row. A read goes with its neighbours. The next part is added to the same card when
  the one before it is done; until then the card says what comes next. After a refusal or an
  error the calls not run stay on the card with a dash.
- *Undo all* is one, at the bottom. Under it: «It brings back what was deleted too.», or
  «…everything except what cannot be brought back.»; nothing if none of it can be.
- From a call that turns the VPN off to the one that turns it on is one piece with one question
  about all of it, the buttons at the bottom of the card: the phone must not wait for an answer
  without a connection.
- Each part follows the permissions by itself: with *Bypass permissions* only the dangerous
  one asks.
- An error, a restore or *Cancel* on a part — the rest does not run. The assistant gets one
  `results` for the whole batch: the calls not run are `skipped`, `declined: true` when the
  person refused a later part; the first part cancelled — `run_cancelled`, as before.
- One snapshot, before the first action. The link is checked before a card is shown and
  after the last part; parts that follow each other without a question are checked once.
- *Undo all* undoes the whole batch; it is not there while a part waits for an answer.
- The app is closed while a part waits — the card and the answers of the parts done are
  there after the start. The person writes a message instead — it counts as a refusal.

## Can it be brought back (2026-12-23)

The red card said «This cannot be undone.» next to *Undo all* when the model had not said
what would be lost. Now the app says it itself, by the call: «You can bring it back with
“Undo all”.» while the button is there or will be; «This cannot be undone.» only for what a
snapshot does not hold: a deleted Workspace copy or snapshot, cleared logs, files sent or
deleted by Taildrop, sent statistics. Without `lost` there is no «What will be lost».

## The name of a key (owner, 2026-12-23)

«каждый ключ называть именем подписки 1, именем подписки 2 и так далее»: one UUID stood
on 29 servers, and the card named it after the first of them.

- A key of the servers of a subscription: «Liberty VPN, key 1», «Liberty VPN, key 2», in
  the order they are met. The number stays until the end of the conversation: over a
  restart, an update of the subscription, another order of servers. The same key in
  another form (a base64 pair of `ss`, a whole `vmess` link) has the same number.
- The key in the link of the subscription itself: the name without a number. A server on
  its own or in a folder: the name of the server.
- A key both in a subscription and apart belongs to the subscription; in two of them — to
  the first in the list. Names given in older conversations stay.

## Two checks, no connection to the provider, the key removed (owner, 2026-12-23)

«в настройках надо 2 проверки: связь с сервером и связь с моделью»; «Сервер L×Box: есть
связь · 0,4 с · через Direct / Модель Google: отвечает · 1,2 с · через Direct / оба должны
писать как идут». The look is by the mockups, approved by AI PM.

- **Go through the L×Box server** (owner, 25.12.2026: «галка задает маршурт»). A permanent setting of *Own model*, off by default, only for services from
  the server's list: Google, and OpenAI, OpenRouter, DeepSeek when the address typed by hand is
  exactly theirs; never for another own address (owner: «любой урл не работает»). On: every request of a step carries
  `own_model.via` with the key and the queue, the phone does not ask the service itself; a refusal
  by country (`region_unsupported`, `region: true`) sends the same step by the relay, a
  refusal there too is an error with *Try again*. Off: the key goes only to the service; a refusal
  by country, in the chat or in *Check connection*, shows a question, its first button turns the
  setting on and repeats the step. The key is added when a request is sent and is not in the
  conversation file or the log. *Today: N requests* counts the
  requests of the server too: `own_used` is the total of the step, the difference is added.
- **Connect** asks every model that has not been checked yet (one request each). All fit: it
  connects at once. Otherwise «Did not pass the check:» lists them with reasons, with *Restore
  defaults*, and the button becomes *Connect anyway*: no ban. For Google without a list the text is
  «The ones below are already chosen» instead of «Type the names by hand»: people typed the name
  of their key there. A refusal in the chat starts with the name of the model; a refusal by country
  has a line «Request path: via <server> · <Direction> · pool of N servers», a fact without advice.
- **Check connection** on *Own model*: a line for the chat server and one for the model, each
  with its time and its own path. The path is added when it is known, the result does not wait
  for it. The server is not reached — the model is not asked. With a promo code the same button
  stands in the chat settings, with the line of the server only.
  The server in a path (here and in “No connection…”) is the one the request itself went
  through: the core's connection of the app to that host during the request, closed ones too.
  A pool gives each connection its own server, so a separate check would name another one.
  Not found: only the Direction is named. Of several connections (a site has several
  addresses) it is the one that brought data. A lost request through a group names no server:
  the core tries the next one in the same connection and keeps only the last.
- The server answered only by the backup address — it is said. Paths: the exit, *Direct*,
  «without VPN», «past the VPN» (Proxy mode, L×Box excluded), «path unknown».
- Proxy mode (no TUN): requests to the own model go through the app's own local proxy, like the
  download of subscriptions, with its login and password; no way through it — no connection, not
  a request past the VPN. Directly as before: a SOCKS-only proxy, a model on the phone itself
  or in the home network (loopback, private and link-local addresses, a name without a dot or
  `.local`), VPN off. Requests to the chat server stay direct, as before: they have a backup
  address of their own.
- No connection to the provider: on the card in the chat a full sentence with the path and a
  button (the Direction, the rules, the VPN settings); on the check a short advice with the
  same button. A Direction opens on the main screen: its server is chosen there.
- The key of the own model is on disk only in the settings of that model (`state.json`). The file
  of the conversation has its place in the table of labels without the value, which is put
  there when the conversation is read; a key typed into a message is saved as `***`; the
  answers of the steps have a label. The key deleted — it is nowhere. Its label in an old
  conversation is then an unknown one, and if the person types the same key again it gets a
  new label. Files of earlier builds are cleaned when they are first read.
- A refusal of the own model is kept with the conversation: after the app is started again the
  card has the same reason, path and button. A conversation of an earlier build has none and
  shows «The assistant did not answer».
- A connected model has no **Connect**: everything is saved by itself. **Delete the key** asks
  first. With a promo code the chat goes on with it, the conversation stays; without one it is
  the same as turning the AI chat off, and the question says so.

## Usage of the own model (owner, 2026-12-23)

The look is by the mockups, approved by AI PM: «смотреть не хочу — доверяю его вкусу».

- With an own model the chat has the line «Today: 33 requests · 1M tokens» where the promo
  code has its percent. A tap opens the details: this conversation, today, today by model and
  the button to the limits page of the provider. The app does not write the provider's limits.
- Counted: every request that reached the provider, with retries and *Check connection*.
  Tokens are `usage.prompt_tokens` + `usage.completion_tokens` of its answer, the model is the
  one of the request. An answer without `usage`, or none at all, counts as a request only; a
  request that never connected does not count.
- «Today» goes by the clock of the phone; past days are not kept. A check counts in «Today»
  and not in «This conversation».
- Kept next to the key, outside backups. Turning the AI chat off erases it.

## Own model: the person chooses the intelligence, the app finds the model (owner, 2026-12-24)

«сделай такую логику автоматическую: а приложение имеет внутри список моделей и по очереди
пробует. отказ принимается если все отказали»; then «разбей список на 3 группы по силе» and
«ну да по клику выбор low mid hi». The rest is decided by AI PM.

| Group | Models, in the order they are asked |
|---|---|
| High | gemini-helium, gemini-4-hydrogen |
| Medium | gemini-3.8-flash, gemini-3.6-flash, gemini-3-flash-preview |
| Low | gemini-3.5-flash-lite, gemini-3.1-flash-lite |

Tried on 2026-12-24, 01:50–02:10 Moscow time, one read and one change each: gemini-3-flash-preview
passed; gemini-4-hydrogen read the settings and was silent for 120 s on the change;
gemini-3.8-flash answered 503 and then was silent; gemini-3.6-flash was silent on the read. Only
the first is in the list.

- The list, the groups and the order are `kAiProviders[].groups`. A model gets there after
  one change with a card has been tried on it; until then it is in this table only.
- At the top of the chat stands the figure of the level, as with a promo code, with a small G
  in the corner: «или тот же набор с фигурами показывать», «но с подписями». A tap opens the
  choice, a long press — the *Own model* screen; both have the same rows: the name of the
  level, its figure and its models in small print, Low, Medium, High from the top. *Low* at
  first: «в верху и по умолчанию Low». A group with no model has no row; if it was the chosen
  one, the nearest below works. The level of the promo code is a setting of its own.
- The chosen group is where the queue starts, it goes down to the end of the list and never
  up. A name saved by an earlier build becomes its group, an unknown one — *Low*.
- The next model gets the same request with another `model` when the one before it answers
  429, 5xx, 404, 400 that is not about the key, or is silent for 45 seconds (the last one
  has the time of the server). The key is not accepted (401, 403, 400 about the key) or there
  is no connection to the provider — the others are not asked.
- Within the answer to one message the model that answered goes on; it refuses — further down
  the list. A new message starts from the first one again, and that is also when another
  level begins to work. Refusals are not remembered.
- A new conversation, another mode, the chat turned off stop the queue at once.
- All refused: one card with the reason of the last; the log has the refusal of each. Usage
  counts every request for the model it went to.
- The server is told `own_model: {model: <first of the queue>, auto: true}`, the same for the
  whole step; the name under an answer is the model that gave it, *Check connection* shows it.

## One DNS server, one DNS rule (owner, 2026-12-23)

The owner: «Надо бы точечно действовать, а не переписывать весь список». The
assistant had sent a `PUT` with three DNS servers to change one; eight servers of
the app's catalog were gone from the list, and the default resolver with them.

- Calls for one record: add, change, turn on and off, delete, move, for DNS servers
  and for DNS rules. The other records stay in the file as the same bytes, in the
  same order, with keys of earlier versions. The storage format is the same.
- A DNS rule has no id in the storage. Its address is computed from its content
  without `enabled`, so a call of a batch cannot hit another rule when an earlier
  call has moved the list. A name works while only one rule has it; else 409.
- A server in use is not deleted and not turned off without a replacement: 409
  names every place; `?target=` moves them all in the same call. A member of a
  group can be turned off while the group has another enabled member. A group of
  the app's template keeps its members: such a server can only be turned off.
- Records of presets are kept by the preset: 400 with the exact call that turns
  the DNS of the preset off.
- `PUT` of the whole list stays; its reply names what was removed.
- *Disable* on a deletion card works for these too, with the same replacement.

## Disable instead of delete (owner, 2026-12-23)

A card with exactly one deletion of a subscription, a server (its own or in a
folder) or a rule that is enabled now has a third button, Disable, and a line that
it can be enabled again later. The app sends `PATCH {"enabled": false}` itself; the
other calls of the batch go on as they would. Already disabled, several deletions,
a locked rule, or the state could not be read — the card is as before. The state is
checked again on the press: if it has changed, nothing runs and the button goes.
The step says `delete_choice: "all"` (earlier builds: `true`).

The same day, for everything that has a switch (the owner, on «чтобы везде было
одинаково»: «Да»): also a Direction except `vpn-1`, a chain, a mixin, a DNS server and
a DNS rule. It goes through the same code as the switch on the screen, so references
behave the same: rules on a Direction move to `vpn-1`, rules on a chain stay. A DNS
server in use has the button only when the deletion names a replacement.

## Waiting for the VPN (2026-12-23)

`wait=<1..60>` in the four calls that bring the VPN up: the answer comes after the
connection, so the next call of the batch goes through the new VPN. The flag
`always`, made the same day for a batch that turns the VPN off, was replaced by the
restore below: «нет так не полное решение».

## Own model (owner, 2026-12-23)

«в BYOK режиме инструменты в воркере, но сами запросы к моделе идут от
устройства»; «в приложении должно быть в настройках опции: подключить свою
модель; ввести промокод. промокод — это от меня коды, подключить свою — ввести
api ключ и указать поставщика»; «пока работаем только с гуугл и даем инструкцию
для него».

- Two ways to turn the chat on: **Enter promo code** — the regular mode, and
  **Connect your own model** — a provider and an API key, no promo code. They stand
  on the screen of a chat that is not on yet and first in the chat settings, where
  a radio button says who answers. The words «access code» are gone from the
  screens: it is a promo code. Everything else of turning on is the same
  (statistics, consent, greeting).
- A promo code entered later opens the regular mode; the conversation stays.
  Without one the regular mode is closed, so after a refusal of the model the
  chat offers **Enter promo code** instead of **Use the promo code**.
- A provider is one record of a table (`kAiProviders`: name, address, tested
  models, page for the key, page of the limits, steps of the instruction). There is one, Google. The
  address never comes from the server; a path with `..`, a scheme or a host is
  not executed, redirects are not followed: the key goes to one place.
- **Any service** (owner, 2026-12-24: «просто произвольный URL и ключ, и все»; mockup
  approved: «мне все нравится… Давай, делай»). *Service* is Google, filled in, or *Custom
  address*. The person edits the queue of models of every level; Low needs at least one,
  an empty level is not offered. The level itself is chosen only in the chat, by the piece.
  - The key belongs to a place: scheme, host and port. Another place → the field is empty;
    back → the key is there. Up to 10 places are kept in `own_services` of the chat file,
    erased with the chat. Redirects are not followed.
  - Only `https://` (owner, 2026-12-25: «запретим просто модель по адресу HTTP без HTTPS»;
    before it `http://` was allowed with a warning). An `http://` address, also of the home
    network, is refused under the field, *Connect* stays off. A model saved with it by an
    earlier build is turned off; the address and the key stay on its screen.
  - `GET {address}/models` with the key, when the address and the key are entered (for
    Google, when *Models* is opened). 404 → `/v1` and `/v1beta/openai` of the same host; the
    one that answered is put into the field. `supported_parameters` without `tools` and
    `context_length` under 128000 are marked in the list.
  - *Check connection* asks every model, one by one, each in its own conversation of the
    chat server; stops at 401, at no connection and at a refusal of the chat server.
  - Not Google: 402 and 403 are a refusal of one model, the next one is asked. The words
    of a 401 or 403 are shown by the app, the key hidden; the server does not get them.
  - Models of Google that the person did not change are not written to the file: a new
    version brings its own. Changed → *Restore defaults*.
  - A return to an earlier version keeps Google; a custom address is not understood there,
    the own model has to be connected again.
- Models are a list of names tested by us, without limits («нет, пусть идут
  смотрят лимиты в своих кабинетах не надо писать ограничения»). Instead of the
  chess piece the header shows a letter G; a tap opens the list. *Intelligence* in
  the settings gives way to *Model*. The new model answers from the next step; a
  step in progress is finished by the old one. Turning the mode on or off works at
  once: a step in progress starts again in the new mode.
- **Check connection** has a one-time conversation, does not touch the current one and
  does not turn the chat on. It says so when the model cannot call functions.
- Under an answer — the name of the model. «Limit used» is hidden: this mode does
  not spend the limit of the code.
- The key is kept in `no_backup/ai_chat/state.json` next to the promo code. It is
  labelled like any other key, cut out of the provider's answers before they go
  to our server (from refusals its pieces too; the body of 401 and 403 is not sent), out of
  the shared conversation, and the log gets only the kind of a network failure.
  Turning the chat off erases it.
- A cut: the request to the model is repeated with the same bytes within its time
  limit; answers already received are kept until the step ends, so the model is
  not asked twice. `model_lost` starts the step again, at most five times, and is
  not shown.
- A refusal shows the server's words, the words of the provider, the time of the
  retry; for a used-up limit also a link to the limits at
  the provider. The app does not switch the mode or the model by itself.
- Connecting an own model turns off *Bypass permissions* and *Change configuration*, so
  every change waits for a card: a light model rewrote the DNS rules by itself in the
  owner's trial. Once, at connecting; a new model, a new key or a promo code do not touch
  the person's choice. In a chat already on, a line in the conversation says so.
- The link check around a change asks only our server, directly or by the backup way, in
  both modes (owner, 2026-12-23). When only the provider stops answering after a change,
  the change stays: the person sees the usual refusal, and **Undo all** works. The key
  and the model are not part of a snapshot.
- The way to the model is that of any request of the app: with the VPN on it goes
  into the tunnel, in the allow-list mode too, and the routing rules choose the
  server. It goes past the VPN when L×Box itself is in the deny-list or a rule sends
  the address to `direct`, or in the proxy-only mode.

`stop-vpn` answers when the VPN has stopped, without a parameter: up to 10 s, `wait` changes
the limit; `already_stopped`, `waited_ms`, 504 `not_stopped`. Before, it answered at once: in
the owner's trial the probe of a folder right after it got «VPN is running», the batch
stopped and the phone stayed without the VPN.

### The VPN after a batch that stopped half-way (owner, 2026-12-23)

«делаем да!» A batch may turn the VPN off, do its work and turn it on again. When it stops on
an error before its own start call, the app runs that call itself. All four must hold: the
VPN was on before the batch; the batch turned it off and has a start call further on; it
stopped on an error before that call; nobody touched the VPN meanwhile (the count of
connections has not moved, no other VPN has taken the slot).

- First the VPN, then the check of the link and the decision about a restore. The other
  changes are not undone because of it.
- The same call (`start-vpn`, `start-vpn-headless`, `reconnect`) with its `wait`, 30 s without
  one, one attempt. In `results`: `connection_restored`, on a failure `connection_restore_error`.
- In the chat: «The changes stopped on an error. The app turned the VPN back on.» or «The VPN
  did not turn back on: …».
- The app was closed in the middle — the VPN is not started, the late check works as before.

## Snapshots and the way back (owner, 2026-12-23)

A change by the assistant may cut the person off from the assistant itself. The
app then puts everything back on its own.

**Order of a batch with changes.** Ping → snapshot `ai_step` → the batch → ping.
No answer after it while there was one before → restore `ai_step`. No answer
before the batch → nothing is restored. `no_rollback: true` takes the protection
off one batch, always with a card.

1. **Quiet restore.** The files are those of a Workspaces slot (`kSlotEntries`),
   copied by the same code of `WorkspaceStore`, but kept in a separate folder, so
   Workspaces does not list them. Added to them: the built config, the picks, VPN
   on or off. The write goes through `runExternalWrite`: old controllers go stale,
   `HomeScreen` is recreated under the open screens. What changes is only the hook
   that closes screens: it closes those above the chat and leaves the chat. The
   chat then takes the screens for its buttons from the new `HomeScreen`, not from
   the closed one. The VPN is not stopped by the restore of files.
2. **Picks.** VPN on: the current member of every selector is read from the core.
   VPN off: from the settings and `PendingGroupPicks`. On restore they are written
   as `PendingGroupPicks` pairs for the restored config; the VPN service gives them
   to the core after a start or a restart. `cache.db` is not copied.
3. **The app was closed in the middle.** `ai_step` has a mark on disk «not checked»,
   set before the batch and taken off after a good ping. A mark found at the next
   start of the app → ping → restore if there is no answer. While the app is
   closed nothing happens.
4. **Time.** The copy: 60 MB of rule sets in 40 files take about 0.25 s on the
   emulator, unchanged files are compared and not written again. Ping: directly and through the relay at once, 8 s. After the batch:
   first wait until the VPN has connected or failed (up to 60 s), then ping every
   3 s for 30 s. Usual price of a step — about a second; the longest wait — about
   100 s, plus the restore with a VPN restart. The phone has no network at all →
   no restore: the check waits for the network. The network is there but neither
   the server nor the relay answers → restore, even if the change is not to blame.
   With the person's own model it is the same check: only the chat server, not the
   provider (owner, 2026-12-23).
5. **What comes back.** Settings, sources, rules, rule sets, subscription cache,
   picks, VPN on or off: also after deletions, an imported backup. Another
   Workspace loaded meanwhile: its scene is saved into its own slot first, then the
   mark of the current Workspace comes back. Not back: what was sent out
   (Taildrop, a WARP registration, statistics), saved files, cleared logs, closed
   connections. Tailscale: the node returns; its login returns if its state folder
   is still there, so the clean-up of unused folders counts snapshots as users.
6. **Cut in the middle.** A journal «restoring X» is written before the first file
   and removed after the last; the steps can be repeated, as in `recover()` of
   Workspaces. Found at start → finished before the settings are read. A failed
   copy leaves the snapshot in place, the chat offers to try again.

On the screen:

- «Ну в чате должно быть сообщение» (owner): when `ai_start` is taken, a service
  line stands right before the card of the first change: «Settings saved. You can
  bring them back with Undo all.» One line for one `ai_start`; nothing for
  `ai_step`. When its time is over the line says «The settings were kept until
  HH:MM.» The state could not be saved → the changes do not start, the error is on
  the card and in the results.
- After any restore the green ticks of the undone calls become a gray «undone»
  sign in the same place. After «Undo all» a line «All changes were undone.» is
  added and the button leaves the card. The assistant learns about it with the
  next step: `{"type":"undone_all","runs":["b1","b2"]}`, the runs that were undone.
  With `"reason":"no_connection"` it is a late restore by the app itself, for the named
  runs only. If the results of such a run have not been answered yet, the mark of the
  restore is written into them as well: a step that never arrived must not say that the
  changes are in force. Batches with changes written before a restore are not started
  (409); a waiting card is cancelled, also after a restart of the app.
  The event does not go on its own and stands before the messages.
  A late restore of one step uses the same event with `reason: "no_connection"`.
  It is sent only after a restore that worked; what did not come back is named in
  `error`. `runs` holds only the runs after this `ai_start` and may be empty. While
  a batch is running «Undo all» does not work. The server must know the event
  before a build with it is given to people: an unknown event refuses the step.
- While a check or a restore is going, «Undo all» does not work and a new batch
  does not start; a message waits in the queue.
- No network on the phone at all: the line «Waiting for the network to check the
  connection…» for up to 30 s. Then the wait ends without a restore: the step
  stays «not checked», the usual notice «No connection to the chat server» with
  «Try again» appears and «Undo all» works again. The check runs, and restores if
  needed, when the network is back or on «Try again».

**A change that is not in force yet** proves nothing by a good ping: a rule is saved,
the VPN still runs on the old config, and the link breaks one step later, with the
restart. So `ai_step` is the last state in which the VPN worked and the link was
checked on it:

- It is not taken anew while the assistant's changes wait: the saved config differs
  from the running one (the core compares them), the settings are not built yet, or
  the VPN is off. A new one is taken when the earlier steps are in force and the
  ping passed after that.
- A restore undoes all the steps after it. All their cards get the «undone» sign. The
  results of the last batch carry `rolled_back`, the earlier ones go in
  `undone_all` with `reason: "no_connection"` in the same step.
- The person changed something between the steps, or one of them was a batch without
  the protection → nothing is erased silently, the app asks.
- The person restarted the VPN and the assistant stopped answering → the app checks
  the link and asks, it does not restore by itself.
- The question warns «The settings have changed since then: undoing will remove those
  edits too» only when the settings or the picks did change after the batch. Without
  edits (a batch without the protection, the person switched the VPN) it says only «There is
  no connection to the assistant after its changes.» Edits made while that notice is on
  the screen → «Undo» first shows the warning. The app was killed during a batch and
  the settings cannot be compared → the next batch counts as edited.
- Up to 50 servers go with their bodies, more — a short line for each, none is left out: name, type,
  address and state. The order is the owner's, 25.12: servers, Directions, folders, chains and auto
  groups, subscriptions; inside a kind the enabled ones first. Disabled members of folders are in the
  list too. What does not fit into the step (1.5 MB) goes short; if that is not enough, disabled
  servers leave the list first and are counted by source in `servers.not_listed[]` (`source`,
  `source_id`, `count`, `enabled`). A subscription whose servers are not loaded (after a start or a
  rollback only enabled ones are) is there too, with `not_loaded: true`; `servers.total` counts it. Size, measured with made-up servers: 1000 — 121 KB, 3000 — 365 KB.
- `"full": true` in the server's `request` item: it takes all the servers with their bodies, keys as
  labels. The owner, 25.12: the client does not cut information, saving tokens is the server's task.
  A subscription on a public site (the same list as for links, no key in the link) has an open `url`,
  `bodies: false` and no bodies: the server reads the file itself. A subscription of more than 500
  servers from another source gives only the enabled ones and those in the config, the rest as a number in
  `not_listed[]`, and its link goes open (the owner, 25.12: "it is 100% some public file"), without a name and
  password in the address; 500 servers or fewer — hidden. The link is open in this list only: in the
  short view, messages, logs and API answers it is hidden. The keys are hidden 25 servers at a time, the
  window stays alive (3000 servers: the longest stop is 22 ms on a Mac; not measured on a phone).
- Each server says what became of it: `enabled` (itself and its source), `off_by`
  (`server`, `source`, `both`), `off_reason` (the words of the core, if the app switched it off),
  `in_config` (`true`, `false`; `null` — unknown: there is no config yet),
  `not_in_config_because[]`. `servers.config_stale` — the settings are newer than the built config.
  Each Direction carries `exit_count`, `exits` (up to 20 tags; all of
  them in `GET /directions/{tag}`), `exits_from` (`core` — the running
  config, `config` — the last built one, with the VPN off), `config_stale` and `auto_selected`, the
  same as in `GET /directions`; not known is `null`, not zero.
  The owner, 25.12: it was not clear whether a server is on and would get into the build.
- With the VPN off `nodes_count` of `GET /state` is `null`, not 0;
  `servers_in_settings` counts the servers in the settings, loaded or not.
- The app was closed during reads: when the person opens the chat screen they go on by
  themselves, only if allowed without a question and the conversation is younger than 30 days,
  with a line above. A change is never repeated, the model is told to read the state.
  They wait for the button if the same answer has a change after them: opening the chat is not
  a permission for it. Going on by itself does not remember a consent for the conversation.
- It outlives «Undo all» done to a later state, the 10 minutes after leaving and a
  new conversation, for 24 hours at most. A new conversation does not know the runs
  of the old one, they are not reported. Turning the chat off removes it.
- The link is lost while the changes are not in force, the VPN did not move and the
  picks are the same → the changes are not to blame (a server outage), nothing is
  restored and the protection stays. The late check follows the same rule. A batch with a
  call that acts on the running VPN at once (`/action/*`, `/assistant/*`, `/impair/*`,
  `/snapshots`) does not count here. The core rereads a changed file of a local rule set
  by itself, and the files change only through `/action/download-srs` and `clear-srs`.
- «In force» is asked before a request goes out: an answer over the old config must
  not end the protection.
- `ai_start` newer than the restored `ai_step` (taken in a new conversation) is
  removed: it holds the changes that were just undone.
- After a restore, also after «Undo all», the link is checked again. Still no answer → a notice «The changes
  were undone, but there is still no connection to the assistant.» with «Try again»
  and, when there are earlier steps to undo, «Undo all».

**After a VPN command** one answer is not enough: the first ping may still go the
old way. The app waits until the restart of the core is over and pings once more
3 s later. While the last batch is not checked, no new changes start: their
snapshot would replace the one to go back to.

**The person's own edits during the check** are not erased either: the settings are
compared before the restore, and a write made during the batch by someone else than
the batch is noticed. Then the app asks, as in the late check. The VPN going down
by itself right after the changes is not an edit.

**A late check** (the network came back after the 30 s, the app was started again)
does not erase the person's own edits. At the end of the batch the app keeps a
fingerprint of the settings, the picks and VPN on or off; before a late restore it
compares. The same → restore as usual. Different → a notice with «Undo», the
choice is the person's. Left out of the fingerprint are the fields the app writes
by itself: `meta`, `lastUpdated`, `lastUpdateAttempt`, `lastUpdateStatus`,
`lastNodeCount`, `totalNodeCount`, `consecutiveFails`, `disabledHashes`,
`nodeWarnings` of subscriptions, `last_seen` of Wi-Fi networks. A field missed in
this list costs one extra question and never a lost edit.

With the chat server: the step says `snapshots: true` (a restore of `ai_step`,
`no_rollback`, `wait` and `/snapshots`), only when all of it is in the build.
`safe_batches` and `always` are gone. The event `results` carries, next to `run` and
`results`, `rolled_back` (`true`, `false`), `rollback_reason` (`no_connection`,
`was_offline`) and `rollback_error`.

`ai_start` is taken before the first batch with changes of a conversation, not at
its opening: a conversation without changes costs nothing. It lives until a new
conversation, turning the chat off, or 10 minutes after the person left the chat
screen; coming back within them keeps it.

Two buttons of undoing (owner, 2026-12-24: «Должно быть две кнопки. Откатить то, что
вот на экране, да, вот в этом блоке, и откатить все. Причем, если я любую из этих кнопок
нажимаю, должен уйти запрос помощницы, что пользователь нажал кнопку отката»):
- *Undo these* and *Undo all* are on the last card with changes. *Undo these* returns
  `ai_last`, taken before that card, one for the whole card; the earlier cards stay,
  and the last of them then has *Undo all* only. With one card both give the same.
- What the person changed after the card is undone too; the dialog says so.
- After either button the app sends `undone_all` at once, in a step of its own; with
  *Undo these* it has `scope: "last"`. The server keeps it and answers with no items: the
  assistant speaks of it in its next answer only (owner, 2026-12-24, passed on by the
  server session). No connection → with the next step.
- Could not return → the notice «The changes could not be undone.», its «Try again»
  repeats the same button, not the other one.
- `ai_last` lives as long as `ai_start` at most.

API: `POST /snapshots {"name"}`, `GET /snapshots`, `POST /snapshots/{name}/restore`,
`DELETE /snapshots/{name}`; `ai_step`, `ai_start` and `ai_last` belong to the app,
through the API they are listed and restored only.

## Loading of subscriptions: `wait` (AI PM, 2026-12-24)

A person on rc.6: the assistant added an import rule, called `POST /subs/{id}/refresh`, then
at once `rebuild-config` and `reload-vpn`. The answer had come before the subscription was
loaded, the VPN restarted with the previous servers, and the assistant said «applied».

- `POST /subs/{id}/refresh` and `POST /action/refresh-subs` take `wait`: `true` (45 s) or
  1..60 seconds. The answer comes after loading and parsing, with the result. Without `wait`
  nothing changed. The limit of a request grows by the same time.
- Not loaded → 502, not in time → 504 `still_loading`. Both are errors on purpose: a batch
  stops at them, so the rebuild and the restart that follow are not done over old servers.
- Parameters of every `/action/*` are read from the query and from the JSON body: in the body
  they used to be lost without a word, `force` here and `wait` at `reload-vpn`. Known are the
  ones named in the help; anything else in the body is named in `ignored` of the answer. At
  `/subs/{id}/refresh` an unknown field is 400, as at all `/subs` calls.
- The same at every `DELETE`, but an unknown field is 400 and nothing is deleted:
  `keep_servers` in the body used to be lost, and a folder went away with its servers.
- `POST /subs/{id}/refresh` does not rebuild the config, also when the subscription is set to
  do it on update; `/action/refresh-subs` does, by that setting. The config is marked as
  outdated and is rebuilt on the way back to the home screen or at Start, without a banner.
  After `rebuild-config` with the VPN on the banner «Config changed» is shown.

## The journal of a batch (AI PM, 2026-12-24)

A person on rc.6 got five reads from the server, and no results came back; the app log could not
tell why. Now every batch leaves lines `[ai-chat] batch <id>: …`: received (how many, reads or
changes), refused or not started and why, waits for the card, started, finished (how many are ok),
interrupted (Stop, a new message, a new conversation, the chat turned off, the app closed), the
results are delivered or wait for the server. Never the calls, their bodies or the answers.
A file of the chat that cannot be read leaves an error line: the chat is off then, the code and
the key are lost.

## The Debug API follows the screens (owner, 2026-12-23)

The assistant can do only what the Debug API can: «вкладку диагностика сделать в
api полностью», «проверяй что там надо вынести чего нет». Added: the whole
Diagnostics screen (`/diagnostics/*`), live connections, the reasons why something
is not in the config (`/build`), the catalog of settings (`/catalog/*`), switches of
subscription nodes, the DNS cache, Android permissions.

Not added, found by comparing the screens with the API: Test servers of a
subscription without the VPN, the reply of the subscription server (Source tab),
Tailscale login and logout, the OpenConnect sign-in form, groups made of links, the
readable content of a rule set.

## Retention (owner, 2026-12-22)

The owner's words: «ничего не стирать 30 дней! все будем анализировать!».
Conversations stay on the server for 30 days and the developer reads them in
the admin page. Turning the chat off frees the code and removes the
conversation from the phone only; the confirmation says so. The assistant's
short notes are kept with their conversations, for the same 30 days. The phone
says which conversations were its last ones (`recent`, up to five): it keeps
their numbers, and the list is erased when the chat is turned off or the code is
revoked. Without the list there is no memory: it does not pass to a new or
reinstalled phone.

## Relay (owner, 2026-12-22)

The owner's words: «сделай ретранслятор на гугл для всех! вот это правильно
будет к ней сможет и чел из рф и чел из другого места дойти!»; the order:
«ну сделай так, или если CF ответил что ты из запрещенного региона».

The direct way comes first. The relay on Google is used when a request did not
get through (no connection, a cut, an answer that is not ours, 90 s of silence, or
150 s when the direct way has already answered)
or the server answered `region_unsupported`. Other server errors are final. A
step that was cut on the direct way is repeated through the relay with the same
`seq`. After an answer through the relay the conversation stays on it. The
address is built in next to the server address and is updated by the same file
(`app/assets/ai_chat.json`: `server`, `relay`).

## Server address

A built-in address in the app. When the person opens the chat, the app asks
GitHub once per process for a newer address, without the update-check consent:
the request follows an action of the person, exactly as the list of donation
methods does (`donate_methods.dart`, §423). No background request is added, and
the consent of §422 keeps its meaning. No answer from GitHub — the last known
address, then the built-in one.

One server, no second one with a copy of conversations. If it does not answer,
the message stays on the screen with «Try again»; the repeat is safe by `seq`.
If the address has changed, the old conversation is unknown there
(`unknown_conversation`): the app starts a new one and says so. Codes and
device tokens are moved to the new server, so nobody has to activate again.

## Privacy policy

[PRIVACY_POLICY](../../PRIVACY_POLICY.md) changes: «the developer has no
servers», «the app sends nothing to the developer» and «no browsing history,
domains» are no longer true while the chat is used. A new section *Help
chat* lists what leaves, where (L×Box servers and AI services; the provider is not named), how long it is kept,
that the access code ties the conversations of one device together, and that
nothing leaves before the person activates a code or writes in the chat.

## Owner decisions (2026-12-10)

- Our chat is a separate assistant; it may call **every** route.
- Everything leaves except secrets; secrets are labelled both ways.
- App config, not sing-box config; 50-server rule.
- Consent once per conversation; a new conversation asks again.
- Batches of API calls; changes only through the change card.
- Change card shows the API calls.
- Model: Claude Opus. Chat budget: 5 $ a day, separate from the bot.
- Separate Cloudflare worker; conversations kept there
  30 days (2026-12-22; 7 days before that).

## Owner decisions (2026-12-22)

- The entrance is the left menu, under Diagnostics.
- The mockups and their English texts are approved; the work goes to the 1.15
  line (`develop`).
- Without a code the server does not answer.
- Codes are issued and revoked on an admin page of the chat server, not by
  commands in the bot. The chat server is a separate worker.
- The chat is activated with a code issued on the server, for one device only;
  the owner can issue and revoke codes.
- The chat turns usage statistics on; the box is ticked and cannot be unticked.

## Stop (owner, 2026-12-24)

«кстати нет кнопки остановить?» — after six minutes of one answer; «я хочу, чтобы кнопка «Стоп» вошла
в ближайший релиз».

- While the assistant is busy or a card waits and the input is empty, a square stands in place of
  Send. Text typed — Send again: a new message interrupts as before.
- The requests to the server and to the own model are cut at once. The action in progress is
  finished, the next ones do not start; a VPN the batch turned off is turned on; the check of the
  connection after changes runs as usual. A waiting card is closed as by Cancel, the server is not
  told until the next message.
- The next message carries `stopped` first (chat server c0f25c3): the model learns that its last
  answer was not shown and what was skipped was not done.
- «Stopped» in the chat; what is done stays, with Undo all. The app sends nothing until the person
  writes.
- The step that was cut goes once more, by the same bytes, before the next message: the answer is
  dropped, its requests are not done. With the own model the model is not asked for it again: its
  events go with the new message under the same number.

## AI policy (owner, 2026-12-24)

«нужен отдельный документ… И на него ссылки должны быть», «ссылку, я думаю, нужно оставить в
настройках». `docs/AI_POLICY.md` and `.ru.md`; links — Learn more at the activation and on the data
card, a line in the chat settings, the Privacy Policy. The own key is called BYOK (Bring Your Own
Key) there. The links lead to `main`: the documents must be there before the release.

## Copy a server or a folder by one call (owner, 2026-12-24)

«в интерфейсе есть дублицирование. нам нужно такое в апи?» — «да». `POST /nodes/{tag}/copy` is
Duplicate of the server menu: the next row, disabled, «X #2» or the given name. Before it a copy took
a link with the open key through the conversation with the model. A frequent need: a WARP both
directly and at the exit of a chain, where a server loses its direct path.
«там можно копировать и папки»: `POST /folders/{id}/copy`, the same with a folder.

## A lost request and a refusal by country (2026-12-24)

An answer took six minutes, 153 s of it the app waited for a request that, by the time and the code,
never reached the server. Another conversation was cut by «not supported in your country» after one
break of the relay.

- No answer to a step in 60 s (the owner: «принято»): the same step goes by the other path too, the
  first one is not dropped. The earlier answer wins, a refusal of the model included; the other
  request is closed. The server counts a repeat of a step once. The end of a step is at 150 s, whatever path is
  silent, the app's own retries in the middle of a batch included.
- One way (the owner, 2026-12-24: «переход на запасной путь — маркер на один разговор один раз и
  больше обратно он не переводит. новая попытка только новый разговор»): once an answer came by the
  relay, the conversation stays on it to its end, after a restart of the app too; the direct path is
  not asked, not by the check before an undo either. A new conversation tries the direct path again.
  Only an answer to a step of the conversation moves it: not the activation, not a check.
- The relay broke in such a conversation: it is asked again in 2 and in 5 s, then «no connection»
  with Retry. It is silent for 60 s: the step goes by it once more.
- The direct path refuses by country: the relay is asked again in 2 and in 5 s too, then the refusal
  is shown. One break of the relay is not a refusal (AI PM, the same in the launcher).
- The log has the path and the time of every answer.

## One call to test servers (owner, 2026-12-24)

Asked to compare all servers, the assistant made 80 tests one by one and read the whole state.
«сделать в приложении инструмент апи дать все или не все с фильтрами:
направления/протоколы/маска имени»; «protocol может быть более 1го»; about `limit`: «думается померь 5
первых»; «да, делай с fastest».

- `POST /nodes/test` tests the servers of the running VPN, waits for the end and answers with a
  table: tag and delay, the fastest first, the silent and the not measured by name, a summary.
  Parameters and edge cases — `docs/api/debug-api-reference.md`.
- The test is the one of the button (`_testNodes`), without the choice of a server by the groups
  after it: the call only reads. One test at a time, a running one is never interrupted.
- Measured on the emulator on 2026-12-24, 8 minutes each: Auto switched once with no calls at all,
  not once in 16 calls and not once in 8 runs of the button's test.
- 50 servers — about two thousand characters; 50 rows and 20 names at most, the summary counts all.

## Checks and automatic actions: whose decision (2026-12-23)

| What the app does by itself | Decided by |
|---|---|
| Restore point for up to 24 hours; a late check and restore when the network is back or the app is started again; a question first if the person has made edits since | owner |
| Only the loss of the chat server leads to a restore, not of the model provider | owner |
| The state could not be saved — the changes do not start | AI PM: otherwise there is nothing to go back to |
| The link is not checked after the previous changes — new ones do not start | AI PM: the restore point would be a wrong one |
| Changes proposed before a restore do not run after it | AI PM: they were meant for the undone state |
| A key for an address its record does not have is asked about, unless *Send keys to new addresses* (off at first) or *Bypass permissions* is on | owner: «я бы добавил это в настройки и при обших разрешениях не учитывал бы» |
| A host without a dot or an IP written as a number counts as a new address too | AI PM: without them the question can be bypassed |
| A step the server has lost (`model_lost`) starts again, at most five times | owner |
| No separate warning on the card about a key for another address: the line «uses key: … → address» is enough | owner: «чушь какая-то» |
| Connecting an own model turns off *Bypass permissions* and *Change configuration* once; the person can turn them on again | owner, 2026-12-24: «все да» (passed on by AI PM) |
| *Undo all* goes away 10 minutes after leaving the chat screen; not while a later part of a batch waits for an answer | owner, 2026-12-24: «все да» (passed on by AI PM) |

New checks, bans and automatic actions are first proposed to the owner in one phrase.

## Out of scope

- Voice input, images.
- Running without the app window open.
- Chat history across reinstalls.

## Cost (prices of 2026-12-22)

Claude Opus 5.6: input 4 $, 5-minute cache write 5 $, one-hour cache write 8 $,
cache read 0.20 $, output 20 $ per million tokens. An estimate, not a
measurement. Assumed: help and instructions 20 thousand tokens (the help is
46 KB), 25 thousand tokens of phone data per conversation, 8 model calls,
1 thousand output tokens per call.

| Conversation | Cost | For 5 $ a day |
|---|---|---|
| advice only, 3 calls | 0.1–0.25 $ | 20–50 |
| usual, as assumed | 0.35–0.5 $ | 10–14 |
| large configuration, 60 thousand tokens more | 0.65–0.8 $ | 6–7 |

One code at its hourly limit can spend the whole day's budget alone. The first
real conversations on the test server replace this table.

## Open

1. F-Droid (Anti-Features and Inclusion Policy pages, checked 2026-12-10):
   `NonFreeNet` likely applies; it is a label, not a ground for removal. Ask
   the F-Droid maintainers whether we declare it before the release.
2. Google Play review needs access to every restricted part of the app, so the
   reviewers get a code. One device per code may not be enough for them: this
   code needs a higher device limit — an exception to the owner's rule, his
   word needed before the release.
3. Crash reports and OOM snapshots hold `configuration.json` — the raw core
   config; text replacement covers it, the test must include it.

## Plan

The owner's «go»: 2026-12-22. Everything in `develop` ships with the next
release, so the menu item is added last, when the chat server is running; until
then the code in `develop` is not reachable by a person.

1. **Server, on the computer**: codes (issue, list, unbind, revoke), activation,
   protocol, limits, budget, 30-day cleanup. Tests with a fake model.
2. **App, without the network**: secret labels, route classes, batch runner.
   Unit tests; the largest risk is here, so it goes before the screens.
3. **App, screens**: menu item, code, chat, both cards, errors, report.
4. **Emulator with the server on the computer and a fake model**: every screen
   of the mockups, consent, cancel, red card, connection cut in the middle of a
   batch, revocation, second device. Nothing is published.
5. **Real model**: needs the owner's key and permission to create the server.
   The three scenarios from *Checks*, measured cost of a conversation.
6. **Before the release**: privacy policy (Summary, «None of it is transmitted
   to the developer», automatic requests, browsing history, installed apps,
   third parties, retention, «You can turn them off any time» and
   «Delete my data … turns statistics off» in Usage statistics), Google Play Data safety form, reviewer code,
   F-Droid label, help of the release uploaded to the server.

From the owner: a separate API key with 5 $ a day, permission to create the
server and its database, later permission to publish.

## Checks

- Unit: secret collection over configs of every server type — no secret value
  is found in any outgoing text; a call with a label gives the same result as
  the call with the real value; `<D>` collision is handled.
- Unit: a `vmess://` source, a URL-encoded password and a URL with user-info
  do not leak.
- Unit: a read with a label is refused; the same call in an approved batch
  runs with the real value.
- Unit: every non-`GET` route of the router is named in the read/change table.
- Unit: change batch stops at the first error; skipped calls marked.
- Server: a code activates one device; the second is refused; unbind lets a new
  one in; a revoked code is refused on the next request; a repeated activation
  with the same token succeeds; code guessing is cut off.
- Statistics: activation turns them on after an earlier «off»; the switch is
  locked while the chat is active and unlocked after turning the chat off or a
  revocation; Delete my data gives a new ID and keeps them on.
- Emulator: three scenarios recorded for the owner — «YouTube does not open»,
  «send app X through Germany», «add a mixin».
