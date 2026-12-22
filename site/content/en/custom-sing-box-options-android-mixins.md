---
title: sing-box on Android: add a config option missing from the app
desc: How to use a sing-box option that has no button in the Android app and keep it after subscription updates: Config Editor, Mixins, raw JSON rule, examples.
card: One small edit on top of the generated config. It stays after subscription updates. With an example: a local DNS port for a firewall app.
route: App settings → built config → your mixin → sing-box core
topic: flexibility
kind: article
order: 990
date: 2026-12-22
related: sing-box-android-import-config, control-vpn-with-scripts-ai-agent, migrate-from-other-clients
---
# How do I add a custom sing-box option that the Android app has no setting for?

In [L×Box](https://github.com/Leadaxe/LxBox) you write the option as a mixin: a path in the config, an
action and a piece of JSON. L×Box applies it on top of the config it builds, each time it builds it.
Your servers, rules and subscription updates keep working, and the option stays in place.

## Four ways to edit, and when each fits

| You need | Use | How long it lasts |
|---|---|---|
| Try something once | **Config Editor**, tab **Config** | until the next rebuild |
| A permanent addition | **Config Editor**, tab **Mixins** | through every rebuild |
| One routing rule with an unusual field | rule editor, source **Raw JSON** | while the rule exists |
| Your own finished config as it is | [import it as a file](case:sing-box-android-import-config) | while you use that config |

A rebuild happens when you change a setting or a subscription updates. That is why an edit on the
**Config** tab disappears and a mixin does not.

## Add a mixin

1. Open **≡ → Config Editor** and go to the **Mixins** tab.
2. Press **(+)** and give the mixin a name.
3. In **Target** write the path. Suggestions appear as you type, and the line below shows `✓ 1 match`
   or `✗ no match`.
4. Choose **Action**: `append`, `prepend`, `before`, `after`, `set`, `merge` or `remove`.
5. In **Value** write JSON. Comments and trailing commas are accepted, as in
   [JSON5](https://json5.org/).
6. Look at **Preview**: added lines have `+`, changed ones `~`, removed ones `-`.
7. Press **Save** and restart the VPN when the app offers it.

Three small examples:

| Goal | Target | Action | Value |
|---|---|---|---|
| Turn on TCP Fast Open for VLESS servers | `outbounds[type=vless]` | `merge` | `{"tcp_fast_open": true}` |
| Make a group test its servers more often | `outbounds[tag=S2 Fastest]` | `merge` | `{"interval":"1m","tolerance":100}` |
| Keep only warnings in the core log | `log.level` | `set` | `"warn"` |

Field names come from the sing-box documentation:
[dial fields](https://sing-box.sagernet.org/configuration/shared/dial/),
[urltest groups](https://sing-box.sagernet.org/configuration/outbound/urltest/),
[log](https://sing-box.sagernet.org/configuration/log/). In the second example put the tag of your own
group.

## Example: a DNS port for a firewall app

A firewall app such as [Rethink](https://github.com/celzero/rethink-app) sends DNS queries to an
address you choose. You can point it at L×Box, so the queries are answered by the DNS rules you
already have. This takes two mixins, in this order.

The first one opens a port on the phone. Target `inbounds`, action `append`:

```json
{"type": "direct", "tag": "dns-in", "listen": "127.0.0.1", "listen_port": 5354,
 "override_address": "1.1.1.1", "override_port": 53}
```

The second one hands whatever arrives there to the DNS module. Target
`route.rules[action=hijack-dns]`, action `before`:

```json
{"inbound": ["dns-in"], "action": "hijack-dns"}
```

In the firewall set the DNS server to `127.0.0.1`, port `5354`. Port 5353 is often taken on Android by
the system [mDNS](https://datatracker.ietf.org/doc/html/rfc6762) service. The listener is a
[direct inbound](https://sing-box.sagernet.org/configuration/inbound/direct/), and `hijack-dns` is a
[rule action](https://sing-box.sagernet.org/configuration/route/rule_action/). Turn the two mixins on
and off together.

## How to check

- The **Config** tab shows the config with the mixins already applied. Find your field there.
- The row of a working mixin has no `⚠` line under it.
- For the DNS example, connect the phone to a computer with USB debugging on and run:

```bash
adb forward tcp:5354 tcp:5354
dig +tcp @127.0.0.1 -p 5354 example.com
```

An answer with addresses means the listener works.

## Limits and common mistakes

- **The build stops.** A mixin that cannot be applied stops the build, and the previous config stays
  in use. The reason is in the `⚠` line. Fix the mixin or turn it off.
- **It worked and then showed `no match`.** The path uses a name that changed, for example after you
  renamed a subscription or a group. Choose a path by type where you can.
- **Order matters.** Mixins run from top to bottom. Drag the row by **≡** to move it.
- **The editor accepted the text, the core did not.** **Save** checks only the JSON syntax. The core
  checks the meaning of the fields at the start.
- **Nothing changed.** The running VPN keeps the old config until a restart.
- **The rules stopped reaching the VPN.** Look at **Lock config (debug)** in **App Settings →
  Diagnostics**. It pins the config file, and the settings no longer get into it. The switch is visible
  while Debug API is on.
- **The config is over 1,048,576 characters.** The editor opens it for reading only.

The path language and the error texts are in the
[mixins reference](https://github.com/Leadaxe/LxBox/blob/main/docs/MIXINS.md). The editor itself is
described [in the user guide](guide:config-editor-edits-the-core-config-until-the-next-rebuild).
