---
title: Flutter performance with 6000 list items: a case study
desc: Config rebuild with 6000 servers went from 3.9–4.4 s to 0.49–0.82 s on an Android emulator. The causes, the fixes and what is still slow in a Flutter app.
card: What a huge VPN subscription does to a Flutter app, what was fixed and what is still slow.
route: subscription → parsing → config → window
topic: stability
kind: article
order: 200
date: 2026-12-22
related: android-one-vpn-three-networks, vless-over-warp-android
---
# Flutter performance with 6000 list items: what a huge VPN subscription does to an Android app

A [VPN subscription](guide:subscription--a-providers-server-list-that-updates-itself) is a link that returns a list of servers. Public lists reach
thousands of entries, and a client has to download the list, parse every line,
build a config for its networking core and keep the window responsive.

[L×Box](https://github.com/Leadaxe/LxBox) is an open-source VPN client for
Android with a [Flutter](https://flutter.dev/) interface. With 6000 servers and the VPN on, rebuilding its config took
3.9–4.4 seconds, and the window was frozen for 3.2–3.8 of them. The same rebuild
takes 0.49–0.82 seconds after the work described here. This article goes through
the causes, the fixes and what is still slow.

## 1. How it was measured

All figures come from an Android emulator, a release build and server lists from
public sources. The "after" column was measured on 1 December 2026. The "before"
column comes from 30 November 2026 for 1000 servers and from earlier development
builds for 6000 servers. Figures on a phone will differ; phones were not part of
this measurement.

| What was measured | Before | After |
|---|---|---|
| Config rebuild, VPN on, 1000 servers | 5.6–7.5 s | 0.41–1.01 s |
| Config rebuild, VPN on, 6000 servers | 3.9–4.4 s, window frozen 3.2–3.8 s | 0.49–0.82 s, window pauses up to 0.28 s |
| Config rebuild, VPN off, 6000 servers | 0.6–0.7 s | 0.43–0.51 s |
| Window response while all servers are pinged: median / 95th percentile / worst | 75 / 189 / 472 ms | 9 / 92 / 229 ms |
| Parsing a subscription of 4669 lines | 1.84–1.96 s | 1.31–1.52 s |
| Parsing a subscription of 6108 lines | 1.89 s | 0.94–1.57 s |
| Cold start to a ready list | about 3.6 s | 3.1–3.9 s |

The 1000-server row looks worse than the 6000-server row because the "before"
figures come from different builds: the defect from section 2 was already fixed
when the 6000-server list was measured. In both rows the VPN is on, and without it
the same rebuild took well under a second. So the search began with what the app
does only when the VPN is running.

## 2. An error nobody answered

L×Box runs in two Android processes: one holds the Flutter window, the other the
VPN service with the core. The window sends the new config to the service process
for a check. Android
[limits the size of one message between processes](https://developer.android.com/reference/android/os/TransactionTooLargeException), so an
argument above 256 KB goes through a temporary file.

The file was created with
[`File.createTempFile("x-", …)`](https://developer.android.com/reference/java/io/File). Java requires a prefix
of at least three characters and throws an exception for a shorter one. The
exception was thrown before the `try` block, after the call had been registered as
pending. Nobody completed that call. The Dart side waited five seconds for its
timeout and reported the check result as unknown. This was the larger part of the
5.6–7.5 seconds in the table.

The fix has two parts:

- the prefix is long enough;
- packing the arguments happens inside `try`, and any failure before sending
  removes the pending call and returns an error at once.

The second part matters more for other apps with a
[platform channel](https://docs.flutter.dev/platform-integration/platform-channels). A `Future`
that waits for native code needs an answer on every path, including the path where
the request was never sent. A timeout hides such a defect as slowness.

## 3. A linear search inside `build`

The home screen shows a warning icon next to servers with a problem. To find
the owner of a server name, the code walked through the list of all servers. It
did so for each row that could have a warning, during the widget build on the UI
thread. The cost grew as the number of servers multiplied by the number of names:
unnoticeable with a hundred servers, a frozen window with 6000.

The code now builds an index (name → owner) once per pass and looks names up in it.

The same shape turned up in three more places:

- **Group membership.** `list.contains` inside a loop over the same list. A set
  next to the list answers the question, and the list keeps the order.
- **Cycle search in the server graph.** The neighbours of a node were computed
  again on every return to it. They are computed once per call.
- **Health of server groups.** During a mass ping, each dead server caused a walk
  through all groups and all their members. A reverse index (server → its groups)
  and the list of fully dead groups are computed once per batch of results.

None of this shows up on a test list of twenty servers. On 6000 servers, thread
dumps taken one, two and three seconds into the freeze all showed the UI thread
busy inside a widget build.

## 4. Fewer updates of the window

Pinging 1000 servers produces a stream of results. Each batch recomputed the state
of the groups and rebuilt the home screen, so the window's processor load stayed
at about 100 % for the whole run.

Two limits helped. The interval between batches of ping results depends on the
number of servers and stays within 120–500 ms. Group states that come from the
core are applied at most once every 500 ms. The load on the window fell to 9–55 %.

## 5. Parsing: compile once, then split

Each line of a subscription is a link with a protocol, address and parameters.
L×Box parses links by a table of rules, and the table is data: which parameter goes
to which field and under which condition. Reading that data again for each server
was a large part of the parsing time. What changed:

- rule attributes and conditions are turned into ready objects once;
- regular expressions are created once and kept;
- the first lines are read lazily, without splitting the whole document;
- on repeated builds, a server that passed the check without remarks and has not
  changed is not checked again.

The next step is several cores. Lines of a link list do not depend on each other,
so a list of 2000 lines or more is cut into parts of at least 1000 lines. The
number of parts is the number of cores minus one, four at most. The first part is
parsed by the background isolate that already handles the subscription, the others
by [`Isolate.run`](https://api.dart.dev/dart-isolate/Isolate/run.html). The results are joined in the original line order. JSON documents
are not split, because their elements refer to each other.

Parts of 500 lines were tried and rejected: starting an isolate and loading the
rules into it took away most of the gain. The split has a price at any size: on
a computer the result came sooner, but the total processor time grew.

## 6. How the fixes were checked

A faster parser that drops one server in a thousand is a defect. So the
parsing changes were compared with the previous version on a set of 251 result
dumps: parsed servers, warnings and built configs. The dumps had to match byte for
byte. A change with no gain beyond the spread of the measurement did not count as
an optimization.

## 7. What is still slow

- **Updating a subscription.** Downloading takes 70–90 % of the time. In the
  measurement by stages, parsing took 0.33–0.43 s and everything else 0.13 s or
  less. The download time includes the emulator's own network.
- **Cold start.** It did not get faster. With the VPN off, the window is ready
  2.1–2.3 s after launch in the measurement by stages. About 0.8 s of this is
  initialization before `runApp`, and 0.9 s is parsing the saved subscriptions
  again (1.4 s with the VPN on).
- **Rebuilding the config.** It still runs on the UI thread, and with 6000 servers
  the window pauses for up to 0.28 s. In an earlier series on the same day, 3
  rebuilds out of 28 had a longer pause, 473–608 ms. No single place in the code
  was found for it.

L×Box also limits the list by default: **Node budget** in **App Settings →
Subscriptions** is 1000 servers in total. The 6000-server figures were taken with
the budget raised to 6000. The setting's description in the user guide warns that
above 1000 the app may freeze or be closed by the system. The whole subscription
is parsed in any case and cut to the budget afterwards.

## In short

The largest delays had simple causes: a call that never received an answer, and a
linear search inside a widget build. Splitting the parsing between cores came last
and gave less than either of them. Both delays became visible on a release build
with a list as long as the ones people load.

What the app does with those servers: [three networks in one VPN](case:android-one-vpn-three-networks),
[directions](guide:2-directions-sets-the-exits).
