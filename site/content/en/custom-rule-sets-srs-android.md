---
title: Custom sing-box rule sets (.srs, .json) on Android
desc: How to add your own sing-box rule-set on Android by link: .srs or .json, what is inside, how often it updates, and what to do with a file of your own.
card: Add a list of domains or addresses by link, look inside it and choose how often it updates.
route: list by link → rule → server, direct or Reject
topic: flexibility
kind: case
order: 1050
date: 2026-12-23
related: domestic-sites-direct-rest-through-vpn, custom-sing-box-options-android-mixins, share-vpn-rules-and-servers-link-qr
---
# How do I add a custom sing-box rule-set (.srs) on Android?

In L×Box you paste the link into a rule. The app downloads the list, shows what is inside and updates
it on a schedule. The rule decides what happens to the matches: a server, `direct` or **Reject**. Both
sing-box formats work, `.srs` and `.json`. A file stored on the phone cannot be picked, so your own
list needs a link.

## Add a list by link

1. Open **Routing → Rules → Add rule** and choose the **Action**.
2. Tap **+ Condition → Destination / Rule sets**.
3. Paste the link into **Rule sets — URL (one per line)**. Several lists go on separate lines.
4. Tap ☁ in the **Rule sets** block and wait for the download.
5. Turn the rule on, save it and drag it above broader rules.
6. Restart the VPN.

Links start with `http://` or `https://`. L×Box reads the format from the ending: `.json` is the
[source format](https://sing-box.sagernet.org/en/docs/configuration/rule-set/source-format/), anything
else is treated as binary. Links to a web page do not work: on GitHub, copy the raw link, for example
`https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-netflix.srs`

You can fill in **Domain suffixes** in the same condition. A match with
[either the domains or a list](guide:a-rule-fires-when-all-its-conditions-match) is enough, so a list
that misses two sites does not need a second rule.

## Where lists come from

- [sing-geosite](https://github.com/SagerNet/sing-geosite): domains by service and category.
- [sing-geoip](https://github.com/SagerNet/sing-geoip): IP ranges by country. An example is in
  [local sites direct, the rest through the VPN](case:domestic-sites-direct-rest-through-vpn).
- Your own list. Put a `.json` file anywhere that gives a direct link, such as a public repository.

A minimal file of your own:

```json
{
  "version": 3,
  "rules": [
    { "domain_suffix": ["example.com", "example.org"] }
  ]
}
```

The fields are listed in the sing-box docs under
[headless rule](https://sing-box.sagernet.org/en/docs/configuration/rule-set/headless-rule/). To turn a
large file into a compact `.srs`, run this on a computer:

```bash
sing-box rule-set compile --output my-list.srs my-list.json
```

An AdGuard filter in `.txt` is not a rule-set. sing-box
[converts it on a computer](https://sing-box.sagernet.org/en/docs/configuration/rule-set/adguard/), and
you publish the resulting `.srs`.

## Look inside

Tap the eye next to the cloud. The window shows how many rules and entries of each kind the list holds,
then the list itself. Long lists are cut to the first 100 entries. The viewer appeared in
[version 2.26.3](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.3).

It also tells you whether any entry is enough or a rule needs several conditions at once. A list can
carry conditions of its own, such as port 443, and then it skips connections to other ports.

## Choose how often it updates

**Check for updates** offers intervals from every day to every year, and **Never**. The default is
every week. **Update now** downloads the list at once.

L×Box checks lists with the window open and with it closed; in the second case Android wakes the app
[about once an hour](guide:subscriptions-sets-when-subscriptions-download-and-which-client-fetches-them).
A new list works from the next VPN start. For a running VPN to restart by itself, turn on
**Auto-restart VPN on settings change**.

## How to check

1. The **Rule sets** block shows when the list was updated.
2. Run **≡ → Diagnostics → URL Check** for a site from the list. The route step
   shows the matched rule and the exit.
3. Look at **Statistics → Stats → All rules**. A rule under **Never matched** is not needed or stands
   below a broader one.

## Limits and common mistakes

**The rule does not turn on.** One of its lists is not downloaded. Check each link in a browser: it
should give a file, not a page.

**The rule turned itself off.** You changed a link. Download the new list and turn the rule on.

**The download failed.** The previous copy stays in use. With the window closed, the next attempt comes
a day later.

**Lists stopped updating.** With **Auto-update subscriptions** off, the app is not woken in the
background, for lists as well. Battery saving can delay the wake-up too.

**The rules moved to another phone, but do not work.** A rule with a list
[arrives turned off](case:share-vpn-rules-and-servers-link-qr) until you download the list there.

**You trust the list's author.** Whoever edits the file decides which sites your rule catches. Look
inside now and then, or set **Never**.

**You need a field that the form lacks.** Write the rule as **Raw JSON**, or use
[a mixin on top of the config](case:custom-sing-box-options-android-mixins).
