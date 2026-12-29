[English](dictionary.md) · [Русский](dictionary.ru.md)

# Dictionary of numbers — what a statistics report may carry

The full list of dictionary entries: every setting, feature, failure and one-off action the report sends as a number. One file for the app, the server and (later) the launcher.

| Field | Value |
|------|----------|
| Feature | [034-USAGE_STATISTICS](../FEATURE.md) |
| Promises | P3 P4 P5 |
| State | ✓ implemented in the app, 2026-12-13; released in v2.27.0-rc.3 |

## Dictionary rules

1. **A number is given once and forever.** An entry is never renumbered, and a number never passes to another entry.
2. **A removed entry stays in the table** marked `retired` in the Queue column; its number is never given again. The dictionary test guards that numbers are unique and that retired ones do not come back.
3. **Values are numbers only.** Variants are coded by a table in the entry; a list (presets, protocols, condition kinds) is one entry per element.
4. **Only a value that differs from the default is sent.** A missing number means "default". An entry with no default is sent always, once, or only when its value was read for certain — the Default column says which.
5. **Every entry carries the app version the number first appeared in** (the Since column). The server uses it to count "share of people with it on" only among versions that know the number. The first queue shipped in 2.27.0; a later entry gets the version it ships in, and the version never changes afterwards.
6. **What the person typed is never a value:** addresses, tags, names, domains, SSIDs, packages, keys. It becomes "custom", a count or a "changed" mark.
7. **Ranges:** 1–999 settings and features, 1000–1999 failures, 2000–2999 one-off actions. Inside 1–999 every area has its own block with room to spare, so a new entry goes next to its relatives.
8. Settings are read from the workspace active at the moment of counting. If the workspace changed during the period: a `flag` is 1 when it was on in any of them; a `choice` and a `bucket` take the latest value.
9. **Upper bounds.** Any `rate` is at most `1000` per day: the app sends a larger value as `1000`, the server drops anything above it. "Servers in total" is at most `50001` (that is, "more than 50,000").
10. **The source of truth is the machine-readable dictionary file in the app** (JSON). This table is built from it; the app takes the names for the "See what is sent" screen from it, the server takes the rules for checking a report.

## Entry types

| Type | What it is | Sent as |
|---|---|---|
| `flag` | on (`1`) / off (`0`); over the period — whether it was on at least once | `1` or `0` when it differs from the entry's default: a flag whose default is on sends `0` when off |
| `choice` | one variant of a fixed list, the latest in the period | variant code |
| `bucket` | how many of something the person has | lower bound of the bucket, everywhere |
| `rate` | how often something happened, per day, averaged over the period | one decimal |
| `share` | share of the VPN time | 0–1, step 0.05 |
| `level` | share of a group's settings that differ from the default | 0, 20, 50, 70, 100 |

The Source column: **saved settings** — visible from data the app already keeps; **new counter** — needs a new record in the code (a counter, a snapshot or a mark).

## The table

### Auto groups (1–99)

Only groups the person made: link groups, auto nodes in folders, automatic replacement in a source. The Direction twin `<tag>-auto` is not counted: every install has one.

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 1 | Auto groups: Fastest | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 2 | Auto groups: Load balance | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 3 | Auto groups: Hold | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 4 | Auto groups: Failover | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 10 | Server pick: Auto or manual | `choice` | `0` Auto · `1` a server picked by hand · `2` direct | `0` | new counter (snapshot of the Direction's selection while the VPN is on) | first | 2.27.0 |

### WARP (100–199)

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 100 | WARP account | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 101 | WARP+ | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 102 | MASQUE account | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 103 | MASQUE servers | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 110 | WARP servers | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings (WireGuard servers recognised by the Cloudflare peer key) | first | 2.27.0 |

### Tailscale and WireGuard (200–299)

Until the WARP servers entry (110) is made, WireGuard servers include WARP ones.

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 200 | Tailscale servers | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 201 | Tailscale exit node | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 202 | Tailscale accept routes | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 250 | WireGuard servers | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings (without AmneziaWG settings) | first | 2.27.0 |
| 251 | AmneziaWG servers | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |

### Apps (300–399)

Package names are never sent, only the mode and counts. In rules a package regex counts as one app.

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 300 | Tunnel apps mode | `choice` | `0` off · `1` allow list · `2` deny list | `0` | saved settings | first | 2.27.0 |
| 301 | Apps in the tunnel list | `bucket` | `0` none · `1` 1–5 · `6` 6–20 · `21` 21–50 · `51` 51+ | `0` | saved settings | first | 2.27.0 |
| 302 | Rules with an app condition | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 303 | Apps named in rules | `bucket` | `0` none · `1` 1–5 · `6` 6–20 · `21` 21–50 · `51` 51+ | `0` | saved settings (distinct apps across all rules) | first | 2.27.0 |

### Rules and presets (400–499)

Presets 400–449 in the template's order, without the locked Traffic Processing; own rules 450–459; condition kinds 460–499. A condition kind counts in rules built in the form and in rules written as JSON; values are never read.

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 400 | Preset: Block HTTPS/SVCB records | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 401 | Preset: Block Ads | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 402 | Preset: Tg => ipv6 | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 403 | Preset: Ru internet segment | `flag` | `0` off · `1` on | `1` | saved settings | first | 2.27.0 |
| 404 | Preset: FakeIP | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 405 | Preset: Russia-only services | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 406 | Preset: BitTorrent | `flag` | `0` off · `1` on | `1` | saved settings | first | 2.27.0 |
| 407 | Preset: Tunnel ingress | `flag` | `0` off · `1` on | `1` | saved settings | first | 2.27.0 |
| 408 | Preset: Tunnel routes | `flag` | `0` off · `1` on | `1` | saved settings | first | 2.27.0 |
| 409 | Preset: Tailscale networks | `flag` | `0` off · `1` on | `1` | saved settings | first | 2.27.0 |
| 410 | Preset: Private IPs | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 411 | Preset: Unknown traffic | `flag` | `0` off · `1` on | `1` | saved settings | first | 2.27.0 |
| 412 | Preset: VoWiFi (carrier calling) | `flag` | `0` off · `1` on | `1` | saved settings | first | 2.27.0 |
| 413 | Preset: Google push (FCM) | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 414 | Preset settings changed: Traffic Processing | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 415 | Preset: China internet segment | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.6 |
| 450 | Own rules built in the form | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 451 | Own rules written as JSON | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 452 | Own rule-set (srs) rules | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 460 | Rule condition: Domains | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 461 | Rule condition: Domain suffixes | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 462 | Rule condition: Domain keywords | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 463 | Rule condition: Domain regex | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 464 | Rule condition: IP addresses / CIDR | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 465 | Rule condition: Ports | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 466 | Rule condition: Port ranges | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 467 | Rule condition: Packages | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 468 | Rule condition: Package regex | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 469 | Rule condition: Protocols | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 470 | Rule condition: Networks | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 471 | Rule condition: Private addresses | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 472 | Rule condition: Source IP addresses / CIDR | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 473 | Rule condition: Private source addresses | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 474 | Rule condition: Inbound tags | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 475 | Rule condition: SSID | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 476 | Rule condition: BSSID | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 477 | Rule condition: Network types | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 478 | Rule condition: Metered network | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 479 | Rule condition: Source ports | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 480 | Rule condition: Source port ranges | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 481 | Rule condition: Process names | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 482 | Rule condition: Process paths | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 483 | Rule condition: Process path regex | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |

Presets by `preset_id`: 400 `block-https`, 401 `block-ads`, 402 `tg-ipv6`, 403 `ru-direct`, 404 `fakeip`, 405 `ru-inside`, 406 `bittorrent`, 407 `tunnel-ingress`, 408 `tunnel-routes`, 409 `tailscale`, 410 `private-ip`, 411 `unknown-traffic`, 412 `vowifi`, 413 `fcm-push`.

Condition kinds by rule key: 460 `domain`, 461 `domain_suffix`, 462 `domain_keyword`, 463 `domain_regex`, 464 `ip_cidr`, 465 `port`, 466 `port_range`, 467 `package_name`, 468 `package_name_regex`, 469 `protocol`, 470 `network`, 471 `ip_is_private`, 472 `source_ip_cidr`, 473 `source_ip_is_private`, 474 `inbound`, 475 `wifi_ssid`, 476 `wifi_bssid`, 477 `network_type`, 478 `network_is_expensive`.

### DNS (500–599)

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 500 | Default DNS server | `choice` | `0` dns_shield · `1` local_dns_resolver · `2` google_udp · `3` google_dot · `4` google_doh · `5` cloudflare_udp · `6` cloudflare_dot · `7` safe_dns_dot · `8` opendns_udp · `9` opendns_doh · `10` quad9_doh · `11` yandex_dot · `20` yandex_udp · `21` yandex_doh · `22` dns_ru · `23` fakeip · `30` a node's own DNS (`<node>-dns` of Tailscale, OpenVPN, OpenConnect) · `99` custom | `0` | saved settings (variable DNS final) | first | 2.27.0 |
| 501 | Own DNS servers | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |

### Servers and protocols (600–699)

Protocols 620–699, one per protocol of the contract registry, in alphabetical order; `chain` and `group` are not protocols — chains and groups are counted by 603–605.

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 600 | Servers in total | `bucket` | `0` none · `1` 1–10 · `11` 11–100 · `101` 101–1000 · then the lower bound of each step of 1000: `1001` 1001–2000, `2001` 2001–3000, … | `0` | saved settings (subscriptions' servers included) | first | 2.27.0 |
| 601 | Subscriptions | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 602 | Single servers | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 603 | Hop chains | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 604 | Folders | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 605 | Link groups | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 620 | Protocol: AnyTLS | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 621 | Protocol: HTTP | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 622 | Protocol: Hysteria | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 623 | Protocol: Hysteria2 | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 624 | Protocol: MASQUE | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 625 | Protocol: NaïveProxy | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 626 | Protocol: OpenConnect | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 627 | Protocol: OpenVPN | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 628 | Protocol: Shadowsocks | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 629 | Protocol: SOCKS | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 630 | Protocol: SSH | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 631 | Protocol: Tailscale | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 632 | Protocol: Trojan | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 633 | Protocol: TrustTunnel | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 634 | Protocol: TUIC | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 635 | Protocol: VLESS | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 636 | Protocol: VMess | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 637 | Protocol: WireGuard | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |

Protocols by node type: 620 `anytls`, 621 `http`, 622 `hysteria`, 623 `hysteria2`, 624 `masque`, 625 `naive`, 626 `openconnect`, 627 `openvpn-client`, 628 `shadowsocks`, 629 `socks`, 630 `ssh`, 631 `tailscale`, 632 `trojan`, 633 `trusttunnel`, 634 `tuic`, 635 `vless`, 636 `vmess`, 637 `wireguard`.

### Subscriptions (700–749)

Formats are read from the saved subscription answers. Panel kinds (720–723) are a guess from the answer's headers; only the kind is sent, never a header value.

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 700 | Subscription auto-update | `flag` | `0` off · `1` on | `1` | saved settings | first | 2.27.0 |
| 701 | Subscription format: links | `flag` | `0` off · `1` on | `0` | saved settings (cached subscription answer) | first | 2.27.0 |
| 702 | Subscription format: sing-box JSON | `flag` | `0` off · `1` on | `0` | saved settings (cached subscription answer) | first | 2.27.0 |
| 703 | Subscription format: Xray JSON | `flag` | `0` off · `1` on | `0` | saved settings (cached subscription answer) | first | 2.27.0 |
| 704 | Subscription format: Clash | `flag` | `0` off · `1` on | `0` | saved settings (cached subscription answer) | first | 2.27.0 |
| 705 | Public test servers list | `flag` | `0` off · `1` on | `0` | saved settings (subscription address equals a list of the manifest) | first | 2.27.0 |
| 706 | Subscription format: WireGuard file | `flag` | `0` off · `1` on | `0` | saved settings (cached subscription answer or server file) | first | 2.27.0 |
| 707 | Subscription format: OpenVPN profile | `flag` | `0` off · `1` on | `0` | saved settings (cached subscription answer) | first | 2.27.0 |
| 710 | Background subscription updates | `rate` | ≥ 0, one decimal | `0` | new counter (passes with the window closed) | first | 2.27.0 |
| 720 | Panel: 3x-ui | `flag` | `0` off · `1` on | `0` | new counter (mark taken at the subscription update) | first | 2.27.0 |
| 721 | Panel: Remnawave | `flag` | `0` off · `1` on | `0` | new counter (mark taken at the subscription update) | first | 2.27.0 |
| 722 | Panel: Marzban family | `flag` | `0` off · `1` on | `0` | new counter (mark taken at the subscription update) | first | 2.27.0 |
| 723 | Panel: unknown | `flag` | `0` off · `1` on | `0` | new counter (mark taken at the subscription update) | first | 2.27.0 |

### Anti-DPI (750–799)

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 750 | TLS Fragment | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 751 | TLS Record Fragment | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 752 | Mixed-case SNI | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |

### Mode (800–849)

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 800 | Mode | `choice` | `0` VPN · `1` proxy · `2` VPN and proxy | `0` | saved settings | first | 2.27.0 |
| 801 | IPv6 | `flag` | `0` off · `1` on | `1` | saved settings | first | 2.27.0 |
| 802 | Background mode | `choice` | `0` Never sleep · `1` Lazy sleep · `2` Aggressive battery saving | `0` | saved settings | first | 2.27.0 |

### App (850–899)

Command contents and the sending app are never recorded, only how often.

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 850 | Workspaces | `bucket` | `0` none · `1` one · `2` 2–5 · `6` 6–20 · `21` 21+ | `0` | saved settings | first | 2.27.0 |
| 851 | Automation API | `flag` | `0` off · `1` on | `0` | saved settings (Accept automation commands) | first | 2.27.0 |
| 852 | Automation commands per day | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 853 | AI assistant control | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 854 | AI assistant calls per day | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 855 | Debug API | `flag` | `0` off · `1` on | `0` | saved settings | first | 2.27.0 |
| 856 | Debug API requests per day | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |

### Level of change in fine settings (900–949)

One entry per group: the share of the group's settings that differ from the default, rounded up to the nearest level; `0` only when nothing is changed. The lists of settings are below the tables.

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 900 | VPN settings changed: General | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 901 | VPN settings changed: Network | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 902 | VPN settings changed: Auto proxy | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 903 | VPN settings changed: DNS | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 904 | VPN settings changed: TUN | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 905 | VPN settings changed: VPN mode | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 906 | VPN settings changed: DPI bypass | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 907 | VPN settings changed: Sniff guard | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 908 | VPN settings changed: WireGuard | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 909 | VPN settings changed: QUIC | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 910 | VPN settings changed: Optimization | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 920 | App settings changed: General | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 921 | App settings changed: Appearance | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 922 | App settings changed: Subscriptions | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 923 | App settings changed: Automation | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |
| 924 | App settings changed: Diagnostics | `level` | `0` nothing changed · `20` up to 20 % · `50` up to 50 % · `70` up to 70 % · `100` more than 70 % | `0` | saved settings | first | 2.27.0 |

#### Group contents

VPN settings are the template variables by section (the `internal` section is not a group); group 910 Optimization is the settings of the block of that name on the VPN settings screen, which are not in the template. App settings are the screen labels, without action rows (tile, shortcut, backup) and system permission rows. † — the person types the value: the group counts only "changed / not changed", the value itself is never read. (→ N) — the setting has its own entry and still counts in its group.

The VPN Mode variables are kept in the mode settings, not in the template variables; "changed" is counted from there.

- **900 · General** (2): `log_level`, `certificate_store`
- **901 · Network** (3): `auto_detect_interface`, `direct_connect_timeout` †, `mtu_align`
- **902 · Auto proxy** (3): `urltest_url` †, `urltest_interval` †, `urltest_tolerance` †
- **903 · DNS** (7): `dns_strategy`, `dns_default_domain_resolver` †, `dns_final` † (→ 500), `dns_cache_capacity` †, `dns_optimistic`, `dns_resolver_no_stale`, `dns_store_cache`
- **904 · TUN** (10): `tun_address` †, `ipv6_enabled` (→ 801), `tun_address6` †, `route_address_enable`, `tun_route_exclude` †, `tun_name` †, `tun_mtu` †, `tun_auto_route`, `tun_strict_route`, `tun_stack`
- **905 · VPN mode** (9): `vpn_mode` (→ 800), `proxy_type`, `proxy_listen` †, `proxy_port` †, `proxy_user` †, `proxy_pass` †, `proxy_auth`, `sys_proxy`, `sys_proxy_port` †
- **906 · DPI bypass** (4): `tls_fragment` (→ 750), `tls_record_fragment` (→ 751), `tls_fragment_fallback_delay` †, `tls_mixed_case_sni` (→ 752)
- **907 · Sniff guard** (4): `sniff_guard_tls`, `sniff_guard_quic`, `sniff_guard_sni_mismatch`, `sniff_guard_persist`
- **908 · WireGuard** (5): `wg_idle_suspend`, `wg_idle_suspend_reachable`, `wg_lazy_build`, `wg_build_max`, `wg_connected_socket`
- **909 · QUIC** (1): `masque_idle_timeout`
- **910 · Optimization** (5): Memory limit, Background mode (→ 802), Keep VPN on exit, Allow VPN bypass, root redirect (`auto_redirect`)
- **920 · General** (11): Usage region, Auto-start on boot, Auto-restart VPN on settings change, VPN notification buttons: Stop, VPN notification buttons: Restart, VPN notification buttons: Send, Check for updates on launch, Auto-ping after connect, Parallel checks, Node budget, Haptic feedback
- **921 · Appearance** (5): Theme (System / Light / Dark), System colors, Allow rotation, Two columns on wide screens, Language
- **922 · Subscriptions** (8): Auto-update subscriptions (→ 700), Update disabled subscriptions, Custom User-Agent †, Send HWID, HWID · x-hwid †, x-device-os †, x-ver-os †, x-device-model †
- **923 · Automation** (6): Accept automation commands (→ 851), AI assistant control (→ 853), Let assistants change settings, Lifecycle, State, Subscription
- **924 · Diagnostics** (6): Debug API, Port (Debug API) †, Lock config (debug), Forward sing-box logs, Verbose (TRACE/DEBUG), Auto-record visited Wi-Fi networks

### How it works for people (950–999)

All need new counters. The two send-once entries go only in the first report after the first connection.

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 950 | VPN time on Wi-Fi | `share` | 0–1, step 0.05 | `0` | new counter | first | 2.27.0 |
| 951 | VPN time on mobile data | `share` | 0–1, step 0.05 | `0` | new counter | first | 2.27.0 |
| 952 | Auto server switches per day | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 953 | Servers not answering the check | `choice` | `0` few (under 30 %) · `1` about half (30–70 %) · `2` almost all (over 70 %) | `0` | new counter | first | 2.27.0 |
| 954 | Device kind | `choice` | `0` phone · `1` tablet · `2` TV | no default: always sent | new counter (read from the system) | first | 2.27.0 |
| 955 | Device memory | `bucket` | `1` up to 2 GB · `3` 3–4 GB · `5` 5–8 GB · `9` more than 8 GB | no default: always sent | new counter (read from the system) | first | 2.27.0 |
| 956 | Battery restriction lifted | `flag` | `0` off · `1` on | `0` | new counter (read from the system) | first | 2.27.0 |
| 957 | System Always-on VPN | `flag` | `0` off · `1` on | no default: sent only when read | new counter (read from the system while the tunnel is on) | first | 2.27.0 |
| 958 | First server came from | `choice` | `1` free WARP · `2` subscription · `3` pasted link · `4` public list · `5` other | no default: sent once | new counter | first | 2.27.0 |
| 959 | Days from install to the first connection | `choice` | `0` same day · `1` 1–3 · `4` 4–7 · `8` longer | no default: sent once | new counter | first | 2.27.0 |
| 960 | CPU time with the screen off | `bucket` | `0` under 2 s per hour · `2` from 2 to 5 s per hour · `5` from 5 to 10 s per hour · `10` from 10 to 15 s per hour · `15` from 15 to 20 s per hour · `20` from 20 to 30 s per hour · `30` from 30 to 45 s per hour · `45` from 45 to 60 s per hour · `60` from 60 to 90 s per hour · `90` from 90 to 120 s per hour · `120` from 120 to 180 s per hour · `180` from 180 to 300 s per hour · `300` from 300 to 600 s per hour · `600` from 600 to 1200 s per hour · `1200` from 1200 to 3600 s per hour · `3600` 3600 s per hour or more | no default: sent only when read | new counter (processor time of the VPN service while the tunnel is on and the screen is off) | first | 2.27.6 |
| 961 | CPU time per day | `bucket` | `0` under 1 min · `1` from 1 to 2 min · `2` from 2 to 3 min · `3` from 3 to 5 min · `5` from 5 to 7 min · `7` from 7 to 10 min · `10` from 10 to 15 min · `15` from 15 to 20 min · `20` from 20 to 30 min · `30` from 30 to 45 min · `45` from 45 to 60 min · `60` from 60 to 90 min · `90` from 90 to 120 min · `120` from 120 to 180 min · `180` from 180 to 300 min · `300` from 300 to 600 min · `600` 600 min or more | no default: sent only when read | new counter (processor time of the window and the VPN service together) | first | 2.27.6 |
| 962 | CPU time with the app open | `bucket` | `0` under 10 s per hour · `10` from 10 to 20 s per hour · `20` from 20 to 30 s per hour · `30` from 30 to 45 s per hour · `45` from 45 to 60 s per hour · `60` from 60 to 90 s per hour · `90` from 90 to 120 s per hour · `120` from 120 to 180 s per hour · `180` from 180 to 300 s per hour · `300` from 300 to 450 s per hour · `450` from 450 to 600 s per hour · `600` from 600 to 900 s per hour · `900` from 900 to 1200 s per hour · `1200` from 1200 to 1800 s per hour · `1800` from 1800 to 2700 s per hour · `2700` from 2700 to 3600 s per hour · `3600` from 3600 to 5400 s per hour · `5400` from 5400 to 7200 s per hour · `7200` 7200 s per hour or more | no default: sent only when read | new counter (processor time of the window while it is on the screen) | first | 2.27.6 |

### Failures (1000–1999)

Every failure takes a block of ten: `+0` all networks, `+1` on Wi-Fi, `+2` on mobile data; `+3…+9` are kept for later splits. `+0` also counts failures with no network or on another network, so `+1` and `+2` need not add up to it. Only the kind and the rate — no texts, no addresses.

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 1000 | VPN start failed: no network | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1001 | VPN start failed: no network — Wi-Fi | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1002 | VPN start failed: no network — mobile data | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1010 | VPN start failed: config refused by the core | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1011 | VPN start failed: config refused by the core — Wi-Fi | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1012 | VPN start failed: config refused by the core — mobile data | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1020 | VPN start failed: start timed out | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1021 | VPN start failed: start timed out — Wi-Fi | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1022 | VPN start failed: start timed out — mobile data | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1030 | VPN start failed: VPN permission revoked | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1031 | VPN start failed: VPN permission revoked — Wi-Fi | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1032 | VPN start failed: VPN permission revoked — mobile data | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1040 | VPN start failed: other | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1041 | VPN start failed: other — Wi-Fi | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1042 | VPN start failed: other — mobile data | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1050 | VPN start failed: no location permission for Wi-Fi rules | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1051 | VPN start failed: no location permission for Wi-Fi rules — Wi-Fi | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1052 | VPN start failed: no location permission for Wi-Fi rules — mobile data | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1100 | Tunnel stopped by itself | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1101 | Tunnel stopped by itself — Wi-Fi | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1102 | Tunnel stopped by itself — mobile data | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1200 | Subscription update failed | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1201 | Subscription update failed — Wi-Fi | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1202 | Subscription update failed — mobile data | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1300 | Config build failed | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1301 | Config build failed — Wi-Fi | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1302 | Config build failed — mobile data | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1400 | App crash | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1401 | App crash — Wi-Fi | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 1402 | App crash — mobile data | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |

### One-off actions (2000–2999)

| № | Name on "See what is sent" | Type | Allowed values | Default | Source | Queue | Since |
|---|---|---|---|---|---|---|---|
| 2000 | Speed tests per day | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 2001 | Backup exports per day | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 2002 | Transfers to another device per day | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |
| 2003 | Diagnostics runs per day | `rate` | ≥ 0, one decimal | `0` | new counter | first | 2.27.0 |

## Not in the table, and why

- **Which public servers list** (index in the manifest): the manifest's lists have no lasting ID, an index would shift when the manifest is edited. Only entry 705 "in use / not" is taken.
- **Debug API token:** generated at random, with no default — "changed" cannot be told, so it is not in the Diagnostics group.

## Totals

Added on the owner's word, 2026-12-13: 414, 479–483, 706, 855, 856. Entry 414 is the share of changed settings of the Traffic Processing preset; the preset itself is locked on, so it has no flag. Added 2026-12-22 with OpenVPN profile import: 707.

- Entries in total: **177** (none retired).
- By type: `flag` — 83, `choice` — 9, `bucket` — 27, `rate` — 39, `share` — 2, `level` — 17.
- By queue: first — 177, second — 0.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [Usage statistics (opt-in)](../../../tasks/809-usage-statistics.md) | Done | First numbering: every entry of the spec, blocks by area, the rules for a number and a retired entry |
