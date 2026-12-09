# 801 — Subscription and rule-set updates without banners

| Field | Value |
|---|---|
| Status | Part 2 (update messages): emulator-verified 2026-12-09 (2.26.4-dev.2, 0112dd604; same-bytes fix: 2.26.4-dev.6, c651b71fd). Part 1 — subscriptions: emulator-verified 2026-12-09 (2.26.3-dev.39); rule sets: emulator-verified 2026-12-09 (2.26.3-dev.44); quiet rebuild snackbar (item 11): emulator-verified 2026-12-09 (2.26.3-dev.46); released in v2.26.4 |
| Date | 2026-12-09 |
| Related specs | [323 subscription on-update action](323-subscription-on-update-action.md), [338 auto-reload](338-auto-reload-on-settings-change.md), [076F settings and config lifecycle](076F-settings-and-config-lifecycle/spec.md) |

## Problem

After a subscription update the home screen shows the blue banner
«Settings changed — tap to rebuild config», and with the tunnel up the
«Config changed — restart VPN to apply» banner after it. The person did not
change anything; the owner wants the update to be silent.

## Diagnosis

- Writing the new node list of an enabled subscription raises the «settings are
  newer than the config» flag right away. The blue banner follows that flag.
- The flag is cleared by the silent rebuild, which runs once at the end of the
  whole update pass. An automatic pass loads subscriptions one by one with a
  ~10 s pause, so the banner stays for the whole pass; ⟳ for all subscriptions
  keeps it until the slowest download ends; ⟳ for one flashes it for the
  rebuild time.
- With «On update: do nothing» the banner stays until the next rebuild
  (Start, return to the home screen); an interrupted pass (workspace switch)
  leaves it too.
- With the tunnel up the default «rebuild» mode writes a config that differs
  from the running one, and the restart banner appears.
- An update that returns the same node list raises nothing.
- Confirmed on the emulator (2.26.3-dev.34, three file subscriptions with a
  changed body): automatic pass on app start — the flag stayed 20.7 s (two
  10 s pauses) and went out after the end-of-pass rebuild; manual ⟳ all —
  under 0.5 s, then the restart banner with the tunnel up; «do nothing» — the
  banner stayed until a rebuild.

## Solution (owner decisions 2026-12-09)

**Banners**

1. A subscription update never shows the blue banner: not on ⟳, not on the
   schedule, not on app start, not from the background. The config is still
   rebuilt silently at the end of the pass; if there was no rebuild (mode «do
   nothing», interrupted pass) it is rebuilt on Start, on return to the home
   screen or on the next app start, as before.
2. The restart banner does not appear when the running config differs from the
   saved one only because of subscription updates. The tunnel keeps the old
   node list; the new one applies on the next VPN start. Exception: the
   subscription is set to «rebuild and reload» or the global auto-reload is on —
   then the tunnel reloads by itself, as before (~3 s break).
3. A change the person made (a rule, a node, a setting), also one made while an
   update is running, shows both banners as now. A rebuild that includes such a
   change is not quiet, and a restart banner already shown for such a change
   stays visible after a later subscription rebuild.
4. A failed config build is not quiet: the blue banner (and the error) shows.
5. Accepted: if the subscription removed the node the tunnel is using, that node
   keeps working until the next VPN start, without a banner.

**Home ⟳ button**

6. The button is tinted only when one of the two banners is visible. What a tap
   does still follows the real state: with a quiet subscription change pending
   it rebuilds and reconnects, as before.

**Short message on manual update**

7. When the person presses update (⟳ for all subscriptions on Servers, «Update»
   in the subscription menu, refresh in the subscription screen, «Reset fail
   count & retry»), a snackbar closes by itself:
   - nodes changed — «Subscriptions updated: N servers» (one subscription:
     «Subscription updated: N servers»); when the tunnel is up and nothing
     reloads it by itself, « — applies on next VPN start» is added;
   - nothing changed — «Subscriptions are up to date» / «Subscription is up
     to date»;
   - nothing changed and a download failed — «Could not update
     subscriptions» / «Could not update the subscription»; when some
     subscriptions changed and others failed, the «updated» text is shown and
     the failed rows show their own status;
   - a file subscription whose file is gone keeps its «choose the file again»
     message instead.
   N is the server count of all enabled sources, as in the config (one
   subscription: its own).
   The «Config generated: N nodes» snackbar of ⟳-all and «Fail count reset,
   retrying…» are replaced by this.
8. Automatic updates (schedule, app start, VPN connected/stopped, resume, the
   forced first pass after a backup restore) show no message.

**Rule sets (owner 2026-12-09: «the same for rule-set updates»)**

9. The automatic rule-set update (app start, VPN connected, retry) never
   raised the blue banner — it writes only the `.srs` cache and asks for the
   same silent rebuild; with items 1–2 its rebuild is quiet as well, so a rule
   whose set appeared on disk does not show the restart banner.
10. «Download» of a rule set on Routing used to mark the settings changed
    (blue banner on the home screen). It now raises the flag quietly: the
    config is rebuilt on return to the home screen or on Start, no banner;
    the «Downloaded …» snackbar stays. Turning a rule on after its download
    is the person's change and shows the banner as before; the download in
    the rule editor belongs to editing the rule and is unchanged.

11. A rebuild started only by such quiet raises (return to the home screen,
    retry when idle, Start) shows no «Config rebuilt: N nodes» snackbar and
    no «— restart VPN to apply» in it; the emulator showed that snackbar after
    a rule-set download with the tunnel up. A failed build stays visible
    through the banner.

## Part 2 — update messages (owner decisions 2026-12-09, after v2.26.4)

The owner asked to say what was updated — subscriptions or rule sets — instead
of «config», and to give every such message a close button.

Owner's words, 2026-12-09 (verbatim):

- «надо аккуратно писать не конфиг обновился а подписки обновили или srs», «и крестик»
- about the tunnel reload case: «тут писать не надо, а давать всплывашку на 5 сек»
- «когда приходит ручное обновление, просто всплывашка. Ну да, можно с крестиком сделать. Но когда происходит автоматическое, вот где раньше писалось, что config changed, теперь нужно писать, что подписки обновились. И тоже и там вот давать крестик на этой плашке. Плашка должна быть не красная, она по идее синяя, просто информационная. И то же самое с SRS.»
- on «a tap on the banner does nothing»: «скрывает»
- on «Subscriptions updated: 24 servers — applies on next VPN start»: «я бы длинный текст не писал»
- on «… — VPN reloaded» as a banner: «это автоматика — всплывашка снизу»
- on the final summary: «все верно»

Decided by the executor (the owner did not answer these points):

- Решено исполнителем: the banner also goes away by itself when the VPN starts or reloads — the update is applied then.
- Решено исполнителем: the manual snackbar loses the «— applies on next VPN start» tail too («длинный текст не писал»); manual snackbars last 5 s, as the reload snackbar.
- Решено исполнителем: an automatic pass while the person is on the subscriptions screen shows only the home banner, no extra snackbar.
- Решено исполнителем: a failed or no-change automatic update shows nothing.
- Решено исполнителем: the reload snackbar has no server count («Subscriptions updated, VPN reloaded»), the banner has it, as the manual snackbar.
- Решено исполнителем: auto-reload on, a rule set downloaded, but the config is identical to the running one (the core reads the new file only on the next start, no reload happens) — the blue banner «Rule sets updated» shows, not the «VPN reloaded» snackbar: the tunnel was not reloaded, and the banner goes away on the next start.
- Found on the emulator: a server without ETag answers 200 with the same bytes on every automatic check, and the banner «Rule sets updated» appeared with nothing changed. Fixed: an automatic (conditional) download whose body equals the saved file counts as «not modified», like 304; a manual download still always rewrites.

| Case | What the person sees |
|---|---|
| Manual update of subscriptions (⟳ all, Update of one entry, ⟳ on the subscription screen) | Bottom snackbar, 5 s, with a close button. Text as in part 1 without the tail «— applies on next VPN start»: «Subscriptions updated: 24 servers», «Subscription is up to date», «Could not update subscriptions». |
| Manual download of a rule set on Routing | Its snackbars («Downloaded "…"», partial, failed) last 5 s and get a close button. |
| Automatic update (schedule, app start, VPN start, return from background) changed something, the tunnel was not reloaded by it | Blue info banner on the home screen: «Subscriptions updated: 24 servers», «Rule sets updated», or «Subscriptions and rule sets updated: 24 servers» when both happened before the banner was closed. A tap or the close button hides it. It also goes away when the VPN starts or reloads (the update is then applied). |
| Automatic update changed something and the tunnel reloaded by itself (subscription set to «rebuild and reload» or global auto-reload) | No banner: bottom snackbar, 5 s, with a close button: «Subscriptions updated, VPN reloaded» / «Rule sets updated, VPN reloaded». |
| Automatic update changed nothing or failed | Nothing (failures stay visible in the subscription list). |

Conditions:

- «Changed» for subscriptions = at least one subscription changed its node
  list in the pass; for rule sets = at least one file was downloaded (not 304).
- The banner is not stored on disk: a restart of the app forgets it.
- The banner text counts the servers of enabled subscriptions at the moment of
  the last automatic subscription update.
- An automatic pass that runs while the person is on another screen still
  raises the home banner; there is no second snackbar for it.
- If the reload is postponed by the 3 s cooldown and happens later, the
  banner is shown and then removed by that reload.

Implementation: `SourceUpdateNotice` (in-memory notifier: subscriptions with
server count, rule sets); `AutoUpdater` reports a non-manual pass with changes
after its reaction, together with whether a VPN reload happened during it
(`HomeController.reloadCount`); the rule-set updater's `onChanged` does the
same. `HomeController.start`/`reloadVpn` clear the notice on success.
`activeBanners` draws it (key `source_updated`, info palette, tap and close
dismiss).

## Conditions and exceptions

- Quiet = every raise of the flag since the last successful rebuild came from a
  subscription download (its write of the node list and everything that write
  triggers). Any other raise makes the flag visible until the next successful
  rebuild.
- The start-up check «settings file newer than config» (process was killed
  before the rebuild) is not quiet: it is rebuilt at once on start, and when the
  rebuild fails the banner is the only sign.
- The restart banner is quiet only when every write since the tunnel started
  that made the saved config differ from the running one was quiet. A restart
  of the UI process with the tunnel up re-reads the verdict from the core and
  cannot know the cause: the banner shows (not stored on disk, accepted).
- A disabled subscription changes nothing in the config, as before.

## Implementation

- `SettingsStorage`: the download path of a subscription and the rule-set
  download on Routing run in a zone (`asSourceContentUpdate`); a raise of `configDirty` inside it is quiet, any
  other raise (outside the zone and outside the rebuild's own writes) sets
  `configDirtyVisible`. Clearing the flag clears both; `revealConfigDirty`
  makes a quiet flag visible after a failed build or save.
- `SubscriptionController.generateConfig` remembers whether the build started
  with only quiet raises (`lastBuildQuiet`); the home rebuild passes it to
  `saveParsedConfig(quiet:)`, which keeps `HomeState.restartQuiet` only while
  every diverging write was quiet. `markConfigChangedNeedRestart` and the
  verdict after a UI process restart set it to false.
- Banners and the ⟳ tint read the visible flags; rebuild gates, the reload
  gate and the ⟳ action read the real ones.
- `AutoUpdater.lastPass` (changed / failed per pass) and
  `SubscriptionController.updateAt` → `SubscriptionUpdateOutcome` feed the
  snackbar `showSubscriptionUpdateSnack`.

## Verification

- Unit: banner table in `app_banner_test.dart` (quiet / visible dirty, quiet /
  visible restart); zone of the subscription raise in `SettingsStorage`.
- Emulator: ⟳ all and ⟳ one with the tunnel down and up; automatic pass with
  2–3 changing subscriptions; mode «do nothing»; a user edit during an update
  (banner visible); a failed build.
