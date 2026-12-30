# AI chat: how it talks to the server

This page is for anyone who wants to check what the AI chat in L×Box does: what leaves the phone, when, where it goes,
and what comes back. It describes protocol version 1.

## In one paragraph

The AI chat is an optional screen. It works only after the person enters a promo code or connects their own model. The person writes a request;
a language model on the L×Box chat server answers in text, asks for data it needs, or proposes actions. Every piece of
data goes out as a visible line or card in the chat. What the assistant may do without asking is set in the chat
settings: by default it reads and changes the settings by itself, and it always asks before deleting data. Keys and passwords are cut out of the settings and configs, also from inside server and subscription links: the app
replaces them with labels before sending. Logs are sent as they are. The server never executes anything on the phone; it only returns
text and a list of calls, and the app decides what to do with them.

## What leaves the phone, and when

| Moment | What is sent | To whom |
|---|---|---|
| The chat is never opened, or it is not turned on | Nothing. The chat makes no request, in the foreground or in the background | — |
| The person opens the chat screen | One request to GitHub for the current address of the chat server. No identifier is sent | GitHub |
| The person presses **Activate** | The promo code, a random token the app has just created, the app version | Chat server |
| The person presses **Check connection** or **Connect** on the *Own model* screen | A random token the app has just created, the app version, the name of the model. **Not the key** | Chat server |
| The same **Check connection**, and every step of a conversation with an own model | The request the chat server has prepared: the conversation with labels instead of secrets | The provider the person has chosen, with their key, directly from the phone |
| The person sends a message | The text of the message, with secrets replaced by labels, the chosen level and permissions | Chat server, then the AI service |
| The assistant asks for data and the kind is allowed in the chat settings, or the person presses **Send** on the data card | Only the kinds of data named in the chat | Chat server, then the AI service |
| The person presses **Decline** | Nothing | — |
| A batch of read calls runs — allowed in the chat settings, or after **Allow** | The answers of those calls, secrets labelled except in logs | Chat server, then the AI service |
| A change runs — allowed in the chat settings, or after **Apply all** | The result of each call (status code and answer), secrets labelled | Chat server, then the AI service |
| The person presses the report flag on an answer | The number of the answer; the server copies that answer and the question to the developer | Chat server |
| The person compresses a conversation | A step with the event `compress` and nothing else from the phone | Chat server, then the AI service |
| The app of a person who has used the AI chat or written to L×Box is started, at most every 2 hours; then once a day (`rest_s`) while it is on the screen. It did not work — once more 2 minutes after the VPN connects, or after the failure if it is already connected | A question whether there is anything new for this device: only the token, no numbers of conversations | Chat server |
| The same while a conversation is not ended or an answer of L×Box is expected: after 10 minutes, then 30, then every 2 hours plus up to 15 minutes at random; a message, an answer or news starts from 10 minutes again | The same question | Chat server |
| The person ends a conversation or deletes one that is not ended | The same question with the number of that conversation and of its last step; after a deletion, with the next question | Chat server |
| The person turns the AI chat off | A request that frees the code; all conversations are removed from the phone, the server keeps them until their term | Chat server |
| The person reads the news in the L×Box chat and has not agreed to write | Nothing: the news come from GitHub or from the app | — |
| The person presses **Write** in the L×Box chat | A question whether messages are accepted (`check`), without the token | Chat server |
| The person who has agreed opens the L×Box chat, at most every 10 minutes | The same question with the token | Chat server |
| The person sends a message to L×Box | Its text as it is, the app version, the platform, the language, the token | Chat server, then an AI model that checks it for rudeness |
| The person turns usage statistics off | A request that unlinks the device (`forget`) | Chat server |

There is no microphone, no camera, no background listening and no periodic upload of data. Messages, settings and logs
leave only while the chat works on a message the person has sent. The question about news carries none of them; the
app does not ask when it is closed or in the background.

The server does not read or store the sender's IP address, and its request logs are switched off. No device identifier
is sent: the token is a random number made by the app for this purpose only, and it is lost when the app is
reinstalled. The AI chat and the messages to L×Box share it.

### The way to the server

The app goes to the chat server directly. If the server does not open from the person's network, or answers that the
country is not supported, the app sends the same request through a relay — a script on Google that passes it to the
chat server and brings the answer back. In that case the messages, the settings with labels and the logs pass through
Google. The relay works only with the chat server, talks to no AI service and stores nothing. After an answer through
the relay the app keeps to it until the end of the conversation; if the direct way has worked in this conversation, only
after two cuts in a row. A new conversation starts with the direct way.

### Kinds of data

The person agrees to sending when the code is activated. The chat settings have a switch for each group of actions:
*Read logs*, *Read configs*, *Change configuration*, *Use the app API* (checks, apps, device, network), *Send keys to
new addresses* (off at first), and *Bypass permissions*, which turns on the first four. Even with it, the app asks before it sends a key to a new address (that switch stays on its own) and before it adds a server that opens remote access to the phone, runs a program or writes into a folder of its choice. A switch that is off makes the app ask with a card; a kind agreed to on a card
stays agreed until the end of the conversation.

| Kind | What it contains |
|---|---|
| `config` | App settings: servers with addresses, Directions with the names of their servers, rules, subscriptions, DNS. Keys and passwords are replaced by labels, also inside links; of a subscription link only the host is sent, unless it is on a public site or has more than 500 servers |
| `logs` | The error log, as it is. It may contain addresses of sites and servers |
| `apps` | Installed apps: package name and title |
| `device` | Device model, Android version, app and core version, battery optimisation state |
| `network` | Network type, the Wi-Fi name as a label, whether the VPN is on; whether the network under the VPN has IPv4 and IPv6, whether it is metered; interfaces with addresses, default routes, DNS and MTU. Of a public address of the phone only the beginning is sent |

### Secrets

Before settings, configs or a message leave the phone, the app collects every secret it knows (server credentials and private keys,
account data, its own API token) and replaces each with a label such as `⟦q7x⟧KEY1⟦q7x⟧`. The table that maps labels
back to values stays on the phone, for one conversation.

A new link in the words of the person (one with something to hide, not yet known to the app) is asked about before the
message is sent: *Send with it* — it goes as it was written; *Cut out* — the whole link becomes `⟦q7x⟧URL1⟦q7x⟧`, numbered
apart from `KEYn` and turned back in a call in the same way. With *Always trust* (the permission *Send links from
messages*) or *Bypass permissions* there is no question. What the app already knows is a label in any case.

Links keep everything that is not a key:

| What | What is sent |
|---|---|
| Server link (`vless`, `trojan`, `ss`, `hysteria2`, `tuic`, `anytls`, `wireguard`, `masque`, `ssh`, `socks`, `http`, `naive`) | `vless://<label>@host:443?…&sni=…#name`: the keys are labels, the rest is visible. In `ss` and `socks` a base64 part before `@` is one label |
| A link with the host inside base64 too (`vmess`, `tt`, `vpn`, the fully encoded `ss`, base64 forms of the others), a link the app cannot read | one label for the whole link |
| WireGuard and AmneziaWG INI | labels for `PrivateKey`, `PresharedKey`, `HeaderProtectionKey` |
| Subscription link; in a message, any web link with a path or parameters | `https://host/<label>`: the path and the parameters are one label |
| The same on a public site: `github.com`, `raw.githubusercontent.com`, `*.github.io`, `gitlab.com`, `codeberg.org`, `bitbucket.org`, `*.wikipedia.org`, `t.me`, `4pda.to`, `youtube.com`, `youtu.be`, `play.google.com`, `f-droid.org`, with `www.` or `m.` too; not Gist, where a secret address looks like a public one | visible whole; labels only for a password before the host, for a key in the parameters and for another, not public link inside. A key is a parameter with one of these whole words in its name (`access_token`, `api-key`, `authToken`; not `author`): token, key, secret, pass, password, passwd, pwd, sig, signature, auth, authorization, session, code, or the joined apikey, accesskey, authkey, privatekey, accesstoken, authtoken, privatetoken, sessionid. The name is decoded and split at everything that is not a letter and at a change of case; a name that cannot be decoded counts as a key. Telegram links, also to a proxy, have none. In logs and answers of the API only the links already known as a subscription or sent by the person are treated so |

What counts as a key is set by the protocol registry; the public key of REALITY and WireGuard is not one. A link with
labels can be changed — another host, port, SNI or name — and sent back in a call: the app puts the keys in, encoded for a
URL. The card names the host each key goes to, as the app itself reads the link.

Labels are turned back into real values in one case only: inside a change the person has approved on the change card. A link the person pasted in the chat is the exception: it
is added without a card if changes are allowed and it goes to its own address.
A read call that carries a label is refused twice — by the server before it reaches the phone, and by the app. This
closes the path where a line planted in a server name or a log would make the model send a key to a foreign address.

## The exchange

Four requests, all JSON over HTTPS.

Through the relay the same request travels inside an envelope, because the relay sees no headers and cannot choose the
status code: `{"path":"/v1/chat", "token":"<token>", "body":{…}}` → `{"status":200, "body":{…}}`; `status: 0` means
the relay did not reach the server.

### Activation

```
POST /v1/activate
{"v":1, "code":"LX7K-94QP-MMA2", "token":"<random, made by the app>", "app":{"version":"2.27.0","locale":"en"}}

200 {"v":1, "ok":true}
```

One code works on one device. The same code with the same token succeeds again (a retry after a lost answer); with
another token it is refused.

Without a promo code, for an own model: `{"v":1, "own_model":true, "token":"…", "app":{…}}`. Such a token works only with
`own_model` in the steps; a promo code entered later with the same token opens the regular mode and keeps the conversations.

### A step of the conversation

```
POST /v1/chat
Authorization: Bearer <token>

{
  "v": 1,
  "conversation": "c_9f2k41ab",
  "seq": 3,
  "app": {"version": "2.27.0", "platform": "android", "locale": "en"},
  "delimiter": "⟦q7x⟧",
  "several_asks": true,
  "progress_steps": true,
  "follow_ups": true,
  "delete_choice": "all",
  "snapshots": true,
  "recent": ["c_71hd02kq"],
  "level": "high",
  "permissions": {"all": true, "logs": true, "config": true, "change": true, "api": true, "keys": true},
  "events": [ … ]
}
```

`conversation` is a random string the app makes for each conversation. `seq` numbers the steps; repeating a step
returns the earlier answer and does not call the model again. `delimiter` is the marker of secret labels in this
conversation. `several_asks` says that the app takes several `request` and `run` items in one answer; without it the
server gives them one by one. `progress_steps` says that the app takes a long step in parts, see `status` below. `follow_ups` says that the app can
ask a question later, see `later`. `delete_choice` says that on a card with one deletion the person
may choose to disable the thing instead, see `results`: `"all"` — anything that has a switch (a subscription, a server,
a rule, a Direction except `vpn-1`, a chain, a mixin, a DNS server, a DNS rule); `true`, from earlier builds —
subscriptions, servers and rules only. `snapshots` says that the app puts its
settings back when a batch of changes cuts it off from the server, takes `no_rollback` in a batch (see `run`), `wait` in the calls that
bring the VPN up, and has `/snapshots`. `recent` — up to five past
conversations of this phone, the newest first: the server gives the assistant its short notes about these and no others. `level` (`low`, `medium`, `high`) and `permissions` are the chat settings; they come with every step and only
tell the server what to expect, the app decides by itself.

**Events — what happened on the phone since the last answer**

| `type` | Fields | When |
|---|---|---|
| `start` | — | the person opened a new conversation and has not written yet |
| `message` | `text` | the person wrote a message |
| `data` | one field per kind: `config`, `logs`, `apps`, `device`, `network` | the kinds are allowed in the settings, or the person pressed **Send** |
| `data_declined` | `what[]` | the person pressed **Decline** |
| `results` | `run`, `results[]` — one `{status, body}` per call, in order; `{status:0, skipped:true}` for calls not run; `{status:0, skipped:true, user_choice:"disable", deleted:false, disable:{status, body}}` in place of a deletion when the person chose **Disable**. After changes also `rolled_back` (`true`, `false`), `rollback_reason` (`no_connection` — the server stopped answering; `was_offline` — it did not answer before the batch either, nothing was put back), `rollback_error`. When a batch turned the VPN off and stopped on an error before its own start call, the app runs that call: `connection_restored` (`true`, `false`), `connection_restore_error`; the call itself stays `skipped`. `declined: true` — the app shows a batch in parts, and the person refused a later one: the calls before it were run, the rest is `skipped` | a batch was run |
| `undone_all` | `runs[]`, `scope`, `error` | the person pressed **Undo all**: the settings are as before the first change of the conversation. With `scope: "last"` — **Undo these**: only the listed run, the last one, was undone, the earlier changes stay. After either button the event goes at once, in a step of its own; if there is no connection, with the next step. With `reason: "no_connection"` — the app itself put back only the listed runs, later than their `results` were sent. Goes with the next step, before the messages |
| `run_cancelled` | `run` | the person pressed **Cancel** on a card |
| `stopped` | — | the person pressed **Stop**: the last answer was not shown, the calls with `skipped` were not done. First in the step and only together with `message` |
| `rating` | `value` (`good`, `bad`), `note` | the person rated the conversation, `good` also ends it; the app asks once, after 30 minutes of silence |
| `continue` | — | the last item of the previous answer was `status` |
| `compress` | — | the person pressed **Compress**; always alone in the step, see [Compressing](#compressing-a-conversation) |
| `report` | `seq` of the answer | the person reported an answer |
| `help` | `routes[]` — the app's own API description with a class for every route | only when the server asks for it (`need_help`) |

One step carries at most 20 events. The person may write while the phone is still working: the answers of the phone
(`results`, `data`, `run_cancelled`) then go first and one or more `message` events after them, in the same step. The
server closes the requests left without an answer.

**Answer**

```
{
  "v": 1,
  "conversation": "c_9f2k41ab",
  "items": [
    {"type": "text", "text": "Checking why YouTube does not open."},
    {"type": "run", "id": "b1", "calls": [
      {"label": "Check youtube.com", "method": "POST", "api": "/assistant/check-url", "body": {"url": "https://youtube.com"}}
    ]}
  ],
  "done": false,
  "limit": {"used_percent": 25}
}
```

| Item `type` | Fields | What the app does |
|---|---|---|
| `text` | `text` | shows the message |
| `request` | `what[]`, `why`, `full` | sends the allowed kinds and says so in a line; otherwise shows a data card with **Send** and **Decline**. `"full": true` — the server takes all the servers of the settings with their bodies, keys as labels; without it more than 50 servers go as a short list of up to 200. All that do not fit into the step go in the short form |
| `run` | `id`, `calls[]`: `label`, `method`, `api`, `body`; `lost`; `no_rollback` | runs what the chat settings allow and shows every call with its status; the rest waits on a card. `lost` — what a deletion loses, in words. `no_rollback: true` — do not put the settings back if the connection is lost after this batch; such a batch always waits on a card |
| `status` | `text` | shows what the assistant is doing now, in place of the previous such line, and sends `continue` at once; the line is not a part of the conversation. A message of the person goes instead of `continue` and stops the work |
| `later` | `after_s` (60–7200), `text` | shows the question in the chat after this time, with an orange dot on the menu; dropped if the person writes earlier. No request to the server, no notification |
| `open` | `label`, `link` | shows a button that opens a screen of the app |

An answer may carry several `request` and `run` items. The app does them in order; one that needs the person stops the
rest until the person answers. The replies to all of them leave together in one step, in the same order. If the person
writes a message instead, the asks not yet done are dropped.

`done: false` means the server waits for the phone (`results`, `data` or `data_declined`). `limit.used_percent` is how
much of the promo code's spending limit is used; the app shows it in the chat.

### Compressing a conversation

An ordinary step with the one event `compress`. The model makes a digest, and the assistant reads it in place of the
earlier messages; the screen, the labels and **Undo all** stay as they are. `items` is empty, the outcome is in
`compressed`: `{"done":true, "was":61000, "now":2400}` (tokens, about) or `{"done":false, "why":"short"}` — `short`: it
is short already, `already`: nothing new since the last time, `busy`: the server waits for an answer of the phone.

The app waits up to three minutes. A cut step is repeated with the same `seq` and gives the same outcome, the model is
not called twice; a message written meanwhile goes after it. After an error the `seq` is free and the conversation has not
changed. With an own model it is one usual request with the key.

### News and the end of a conversation

```
POST /v1/poll
Authorization: Bearer <token>

{"v":1}
{"v":1, "finish":[{"conversation":"c_9f2k41ab", "seq":12}]}

200 {"v":1,
     "dialogs":[
       {"conversation":"c_9f2k41ab", "state":"open", "compressed_at":1798230000,
        "about":"YouTube does not open…", "started":1798190000,
        "messages":[{"id":"m_7hq2", "at":1798230000, "from":"team", "text":"…", "button":{"label":"Update", "url":"https://…"}}]},
       {"conversation":"c_4m1x", "state":"finished", "by":"silence"}],
     "next_s":[600,1800,7200], "rest_s":86400, "spread_s":900}
```

The question is about the device, known by its token; the server names the conversations. It does not call the model and does not count in the limits. `state` of the server
goes before the copy on the phone, unless the person has written in the meantime. `by` — `person`, `rating` (Good),
`silence` (seven days), `admin`. `finish` carries the last `seq` the app knows: if the server has a newer step, the
conversation stays open. An end pressed without a connection goes with the next question; a new message throws it away.
Deleting a conversation that is not ended sends its `finish` too.

`messages` come in every answer, the app shows each `id` once and remembers it for the device, not in the conversation.
They come to an ended conversation, which stays ended, and to one begun with an earlier promo code, which stays read only.
A conversation the phone does not have: the message is shown in the L×Box chat under a line made of `about` and `started`;
without `messages` it is skipped. `from` is `team` (shown as *L×Box team*) or `assistant`.
A button is shown only for `https://` and for `lxbox://` links this version knows. `compressed_at` — the developer has
compressed the conversation; the app shows a line once. `next_s` and `spread_s` set the terms of the often
question in seconds, `rest_s` the term when nothing is awaited; the app keeps them. On an error or a cut nothing is shown, the
app waits for the next term. `code_revoked` acts as in a step. `code_required` and empty `dialogs` mean that the server
remembers nothing: nothing changes on the phone, the next question is in `rest_s`.

### Messages to L×Box

A person answers, no promo code is needed. The token is the one of the AI chat; there is none — the app makes it with the
first message. By itself it gives no access to the assistant. A revoked code does not erase it; turning the AI chat off does,
unless the person has written to L×Box; turning usage statistics off always does.

```
POST /v1/author
Authorization: Bearer <token>

{"v":1, "id":"a_7hq2k9…", "text":"…", "app":{"version":"2.28.0","platform":"android","locale":"en"}}
200 {"v":1, "ok":true, "id":"a_7hq2k9…", "at":1798240000}
200 {"v":1, "ok":true, "id":"a_7hq2k9…", "at":1798240000, "rewritten":true, "text":"…", "note":"…"}

{"v":1, "check":true}    200 {"v":1, "accepts":true}  or  {"v":1, "accepts":false, "why":"off"}
{"v":1, "forget":true}   200 {"v":1, "ok":true}
```

The letter may also have `device` (`manufacturer`, `model`, `android_version`, `abi`, `core_version`, `network_type`,
`is_ignoring_battery_optimizations`, as in `GET /device`) and `stats`: from the report of the usage statistics `ch`,
`days`, `active_days`, `on_share`, `starts_per_day` and `f`, never its `id`. What the app could not find out is left out; the letter goes anyway.

The app makes the `id`; a repeat with it never makes a second message. The app waits 15 s for the direct way and 25 s for
the relay, then shows *Not sent* with *Try again*. `text` is 1–2000 characters, without labels. `rewritten` — the model has
made a rude message polite: the app shows this `text` and `note` and erases what was typed.

`why`: `off` — messages are closed for everyone, `muted` — for this device; an unknown value counts as `off`. No answer
counts as `accepts: true`. The input field is then hidden; the answers of L×Box still come.

The answers are in `/v1/poll`, beside `dialogs`: `"author":{"open":true, "accepts":true, "messages":[…]}`, `messages` as
above. A device without access to the AI chat gets 200 too, with `"chat":"code_required"` or `"code_revoked"`, which changes
nothing in the conversations. No `author` in the answer means that the server keeps nothing any more.

Errors: `rate_limited` and `author_full` (too many messages), `too_many_attempts`, `author_blocked` (as `muted`),
`feedback_off` (as `off`). None of them touches the AI chat.

### Own model

The person may use their own key of a provider (now Google). The server still keeps the conversation and prepares the
requests, but the phone sends them to the provider by itself. The server receives the name of the model and the answers,
never the key. With *Go through the L×Box server* on it is different, see below.

1. Every step carries `"own_model": {"model": "<the first of the queue>", "auto": true}`, the same for the whole step.
   The phone asks its models one after another, only `model` in `body` differs, and sends the good answer or the
   refusal of the last one.
2. Instead of an answer the server may return
   `{"items":[], "done":false, "model_requests":[{"id":"m1_ab12cd34", "path":"chat/completions", "timeout_ms":120000, "body":{…}}]}`.
3. The phone sends all of them at once: `POST <address of the provider>/<path>`, `Authorization: Bearer <key>`, `body` as it is.
   The address is built into the app. A path with `..`, a scheme, a host or a query is not executed, a redirect is not
   followed.
4. The answers go back with the same `seq` and `own_model`: `"events":[], "model_results":[{"id", "status", "body"}]`.
   No answer is `status: 0`. The key is cut out of every body, and the body of a 401 or 403 is not sent at all; the app shows the words of such a refusal to the person itself. For a model whose name does not start with `gemini-`, the first of the queue too, the app leaves out `reasoning_effort` and `messages[].tool_calls[].extra_content`; the models `gemini-…` get both.
5. Steps 2–4 repeat until a usual answer; its `model` is the name shown under the message.

| `code` | HTTP | Meaning |
|---|---|---|
| `own_model_key` | 424 | the provider rejected the key |
| `own_model_limit` | 424 | the limit of the key is used up; `retry_after_s` if the provider named it |
| `own_model_missing` | 424 | the provider does not know the model |
| `own_model_failed` | 424 | the model did not answer; `model_status`, `detail` — the provider's words |
| `model_lost` | 409 | the server has dropped the step; the app sends it again without `model_results` |

**Go through the L×Box server** (off by default, only for the services on the server's list: Google, OpenAI, OpenRouter,
DeepSeek, the last three by the exact address typed by hand; never for another address): the server asks the service itself and there are no `model_requests`. Every request of the step, `continue` too,
carries `"own_model": {"model", "auto":true, "via":"server", "service":"google", "models":["<first>","<next>"], "key":"<key>"}`;
the server does not store the key. The step a refusal has broken is sent again whole: the same `seq` and `events`, no
`model_results`. A refusal by country has `"region": true`: with `own_model_failed` the app offers to turn the setting on,
with `region_unsupported` it repeats the step by the relay, then shows `message` with *Try again*.
Every answer, a refusal too, may have `"own_used": {"<model>": {"requests", "tokens"}}` — the total spent on this `seq`.

**Check connection** is a separate one-time conversation with the event `check_model`; the answer is
`"check":{"ok":true, "tools":true}`. `tools: false` means that the model cannot call functions, so it cannot act.

### Who decides what a call may do

The app, not the model. Every call in a `run` is a call to the app's own local API — the same one the app documents in
`GET /help`. The app classifies each call itself from a table kept next to its router:

| Class | Examples | Runs |
|---|---|---|
| Read | every `GET`; checks that store nothing | at once if *Use the app API* is on, otherwise after **Allow** |
| Change | everything that writes | at once if *Change configuration* is on, otherwise after **Apply all**; also after a card if it sends a stored key to an address its server does not have yet and *Send keys to new addresses* is off (*Bypass permissions* does not turn it on; under it a key the app has just created and that stands nowhere yet needs no card), and always, also under *Bypass permissions*, if it adds a server that opens remote access to the phone, runs a program or writes into a folder of its choice. The card and the finished step name the address |
| Dangerous change | deletions, whole-state writes, anything that sends data off the phone | always after a red card that says what will be lost |

`start-vpn` and `start-vpn-headless` always answer `already_running`: `true` — the VPN was on before the call, nothing was
started and a changed config is not applied. If a connection was still in progress: `false` and `already_connecting: true`.
`stop-vpn` answers when the VPN has stopped (up to 10 s, `wait=<1..60>` changes that), with `already_stopped` and
`waited_ms`; not in time — 504 `not_stopped`. A call that needs the VPN off can be the next one in the same batch.

To change one DNS server or one DNS rule the model uses the calls for one record (`POST`, `PATCH`, `DELETE`,
`…/move` under `/settings/dns_options/servers` and `/settings/dns_options/rules`). A `PUT` of the whole list deletes every
record that is not in the body; its reply names them in `removed`.

The label on a card line is written by the model; the method and path under it are written by the app from the call it
is about to run.

### Errors

An error is the same envelope with `error` instead of `items`:

```
{"v":1, "conversation":"c_9f2k41ab", "error":{"code":"code_limit", "message":"This promo code has used up its limit. Ask the developer to raise it."}}
```

| `code` | HTTP | Meaning |
|---|---|---|
| `code_required` | 401 | no token, or it is unknown |
| `code_invalid` | 404 | no such code |
| `code_used` | 409 | the code is bound to another device |
| `code_revoked` | 403 | the code was revoked |
| `too_many_attempts` | 429 | too many failed activations on the server; try in an hour |
| `code_limit` | 429 | the spending limit of this code is used up |
| `budget_exhausted` | 429 | the server's daily limit is used up; `retry_at` |
| `rate_limited` | 429 | more than 100 messages in an hour with one code; `retry_at`, `limit` |
| `region_unsupported` | 403 | the AI service does not serve the country the request comes from; the app tries the relay, three times at most |
| `chat_off` | 403 | the developer turned the chat off; `scope`: `own` — only for own keys, `all` — for everyone. The app shows `message`, keeps the events of the step for the next message, undoes nothing |
| `too_large` | 413 | the request is over the size limit |
| `bad_request` | 400 | malformed request or wrong order of events |
| `unknown_conversation` | 404 | the conversation is older than 30 days or does not exist |
| `need_help` | 409 | the server does not know the API of this app version; the app repeats the request with `help` |
| `unsupported_version` | 426 | this protocol version is no longer served |
| `refused` | 200 | the model declined to answer |
| `upstream` | 502 | the model did not answer; the request may be repeated |

`retry_at` is Unix time in seconds.

## What the server keeps

- Conversations — messages, settings with labels in place of secrets, logs as they were sent: 30 days, then deleted. The
  developer can read them to improve the assistant. A new conversation gets short notes about up to five past ones named
  by the phone. The notes are kept with their conversations, for 30 days. A new or reinstalled phone does not know the past
  conversations, so the assistant does not remember them. Turning the AI chat off does not delete them earlier.
- Messages to L×Box and the answers: 30 days after the last one. The typed text of a rewritten message is not kept.
- Reported answers (the answer and the question): 30 days.
- For each promo code: when it was activated, when it was last used, how many messages and how much money it spent.
  The token is stored as a hash.
- The AI service keeps requests and answers for up to 30 days under its own rules.

The promo code ties the conversations of one device together and tells the developer whom the code was given to. The
anonymous usage-statistics ID is never sent to the chat server, and the promo code is never sent to the statistics
server.
