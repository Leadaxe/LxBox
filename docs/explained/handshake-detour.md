# Handshake detour: WARP exits in the country of another server

English · [Русский](handshake-detour.ru.md)

Cloudflare WARP gives you an exit in the country the tunnel is opened from. Open it at
home, and websites see your country. Handshake detour opens the tunnel through another
server of yours and then sends the traffic directly. Websites see the country of that
server, and no traffic goes through it. Such a server is called a jump server.

The setting is in L×Box 2.27.0 and newer. It takes an IPv6 address of the WARP server
since 2.27.1.

- [How to turn it on](#how-to-turn-it-on)
- [How it differs from a regular detour](#how-it-differs-from-a-regular-detour)
- [What happens when the tunnel opens](#what-happens-when-the-tunnel-opens)
- [Why the country stays](#why-the-country-stays)
- [What it needs](#what-it-needs)
- [What it costs](#what-it-costs)
- [Who sees what](#who-sees-what)
- [How to check it](#how-to-check-it)
- [If WARP does not connect](#if-warp-does-not-connect)
- [If it is connected but sites do not open](#if-it-is-connected-but-sites-do-not-open)
- [Questions and answers](#questions-and-answers)

## How to turn it on

1. Open a WARP server over MASQUE, the **Node** tab, the **Detour** section.
2. Tap **Handshake detour** and pick a jump server. The line below then says "WARP opens
   through …, then traffic goes directly".
3. Reconnect the VPN: the tunnel opens again, now through the jump server.

Subscription nodes are not in the list. Copy one first: long press the node →
**Duplicate to servers**.

In 2.27.2 and newer the AI chat can do the same. Ask it: "Open WARP through the server …".

## How it differs from a regular detour

A regular **Detour server** gives WARP the country of another server too, but sends all
the traffic through it. Handshake detour uses the jump server only while the tunnel opens.

| | Detour server | Handshake detour |
|---|---|---|
| Exit country | the country of the other server | the country of the jump server |
| Path of the traffic | you → other server → Cloudflare → website | you → Cloudflare → website |
| Speed and traffic limit of the other server | apply all the time | matter only while the tunnel opens |
| The other server goes down | the connection is lost | the tunnel works until it has to open again |
| Cloudflare and your address | does not see it | sees it |
| UDP in your network | not needed if the other server works over TCP | needed |

Choose Detour server if your network does not let UDP through or if Cloudflare must not
see your address. Otherwise, when all you need is the country, Handshake detour is enough.

The two settings do not work together on one server.

## What happens when the tunnel opens

An example: you are in one country, the jump server is in Germany.

1. L×Box opens the main tunnel over HTTP/3, through the UDP of the jump server. Cloudflare
   sees it opened from Germany and gives a German exit.
2. If UDP through the jump server does not work, L×Box opens a temporary tunnel to WARP
   through it over HTTP/2, that is, over TCP, and the main one inside the temporary one.
3. If this attempt goes with the warm-up, L×Box makes one more full handshake with the same
   WARP server, now directly from your address, and drops it. No traffic goes through it,
   and it does not affect the country.
4. L×Box starts to send the packets of the main tunnel directly, from your address.
5. A test DNS query goes through the main tunnel. If the answer comes directly, the move
   has worked.
6. The way through the jump server closes, and the VPN starts to carry your traffic.

The **Mode** line under the warm-up says which way to try:

| Mode | What L×Box does |
|---|---|
| **Auto**, the default | UDP first; if it does not work, the temporary tunnel. That UDP does not work is remembered for an hour. |
| **UDP only** | Never opens the temporary tunnel. If UDP does not get through, WARP does not connect. |
| **Over HTTP/2** | The temporary tunnel at once. A jump server with TCP only is enough. |

The mode needs core 1.15.0-lx.1-rc.19 or newer. Older cores always open the temporary
tunnel.

**What the warm-up is for.** Some networks cut a flow whose beginning they have not seen, and
the main tunnel comes to your line already open. The warm-up shows the network a usual
beginning of a connection. It takes about 0.1 s and never more than 0.4 s; if it fails,
the main tunnel moves anyway.

Other networks, on the contrary, do not let such a beginning through. So the
**Warm up the direct path** line has three choices:

| Choice | What L×Box does |
|---|---|
| **Auto**, the default | Takes turns. If an attempt with the warm-up gave no working tunnel, the next one goes without it, then with it again. After a tunnel that has worked for 30 seconds, the next opening starts the same way. This is remembered until the VPN restarts. |
| **Always** | Warms up at every opening, whatever the previous attempts gave. |
| **Never** | Opens without the warm-up. |

**Cloudflare Zero Trust** needs another order, and L×Box finds it out by itself: the main
connection moves to your line first and asks for the tunnel from there. The first opening
after the start of the VPN takes longer, the next ones do not. This works since L×Box
2.27.6. The usual WARP opens as described above.

This happens at every opening: when you turn the VPN on, after a break, after a change of
network and when the tunnel wakes up after being idle.

## Why the country stays

The main tunnel is one connection of QUIC, the protocol under HTTP/3. A QUIC connection is
not tied to an address: the phone moves from Wi-Fi to mobile data, the address changes,
and the connection goes on. When the server sees a new address, it sends a check there.
Until the answer comes, it sends only a small amount of data to that address.

To Cloudflare, step 4 looks like such a change of address. WARP checks the new address and
goes on with the connection, and it does not reconsider the exit country.

The QUIC standard describes only the check of the address. Keeping the country is the
behavior of Cloudflare itself. We measured it from one home line: with jump servers in
seven countries the exit was in the right country and did not change over 30 minutes.
Cloudflare does not promise this and may change it. Then WARP would stop opening through a
jump server or would exit in your country. L×Box does not verify the country itself;
[checking it](#how-to-check-it) takes a minute.

## What it needs

| Condition | What is needed |
|---|---|
| Server | WARP over MASQUE. WARP over WireGuard and other protocols do not have this setting |
| HTTP version | HTTP/3. With this setting the tunnel never falls back to HTTP/2 |
| Your network | Lets UDP through to Cloudflare |
| Address of the WARP server | IPv4 or IPv6. For IPv6, your network, the jump server and the settings of the WARP server itself all need it |
| Jump server | A standalone server, a server in a folder, a group of servers or a Direction without Block |

Three things are needed from the jump server:

- It carries TCP. UDP is not required, so an HTTP or SOCKS proxy will do. The exception is
  the WARP addresses with HTTP/3 only, `162.159.198.1` and `162.159.199.1`: WARP opens
  through them only if the jump server carries UDP. The Server list marks them “handshake
  detour over UDP only”.
- It exits in the country you want. Cloudflare looks at the exit address, not at the name
  or the flag of the server.
- It is available every time the tunnel opens and does not itself go out through the same
  WARP.

The jump server can also be a WARP server that goes through a NAT64 gateway: the exit
country is then the country of the gateway. **Get WARP → Auto** builds such a pair by itself
since L×Box 2.27.6, no server of your own is needed.

If you pick a group or a Direction, the tunnel opens through the server selected in it at
that moment. To keep the country the same, build the group from servers of one country.

A Direction may have Direct next to the servers. If Direct is selected when WARP opens, WARP
opens from your own address and exits in your country; the line under Handshake detour then
says "Direct is selected: the next time WARP opens, it exits in your country".

A new choice in a group or a Direction does not change a tunnel that is already open: the
country changes the next time WARP opens. To open it at once, restart the VPN.

## What it costs

The tunnel takes longer to open. Measured with the core of L×Box on a home line:

| Case | With Handshake detour | Without it |
|---|---|---|
| ordinary line, jump server in Europe | 1 s | 0.3 s |
| ordinary line, jump server in the USA | 2–3 s | 0.3 s |
| the line does not pass large packets: PPPoE, part of mobile networks, another VPN | 3 s, 10 s at worst | 0.3 s |

On a line of the last kind, only the first opening after a change of network is this long,
and after that no more than one an hour: L×Box remembers such a line. With an IPv6 address
of the server, 5 to 25 openings out of 100 succeed on the second try, which adds 2.4 s.

Speed depends on how far the jump server is, although no traffic goes through it. Inside
Cloudflare the data still travels to the exit country:

| Download of 10 MB | Time |
|---|---|
| without Handshake detour | 1.5–1.8 s |
| jump server in Europe | 1.7–2.0 s |
| jump server in the USA | 3.7–4.3 s |

## Who sees what

| Who | What they see |
|---|---|
| Websites | an address of Cloudflare in the country of the jump server |
| Cloudflare | the address of the jump server while the tunnel opens, yours after that |
| The owner of the jump server | that you opened a connection to Cloudflare through it. Not the websites and not the contents |
| Your provider | a connection to the jump server while the tunnel opens, then a flow of UDP to Cloudflare; with the warm-up, also the name from the **SNI** line |

Handshake detour changes the exit country. It does not hide you from Cloudflare.

## How to check it

The exit country:

1. Turn the VPN on and select the WARP server.
2. Open `https://www.cloudflare.com/cdn-cgi/trace` in a browser.
3. Find the lines `warp=on` and `loc=`. `loc` holds the code of the exit country, for
   example `DE`.

If your rules send the browser past WARP, there is no `warp=on` line.

The server the tunnel was opened through: long press the server on Home → **View details**
→ the **Tunnel** section. It shows the state, the HTTP version and the jump server, and the
reason if the tunnel did not open.

Whether the traffic goes past the jump server: if the server is yours, stop it on its own
side while the tunnel is open. WARP goes on working until the next opening. Do not turn
the jump server off in L×Box itself: WARP leaves the VPN together with it.

## If WARP does not connect

Without the jump server WARP does not open at all. It never goes directly by itself, because
you would then exit in your own country without noticing. L×Box tries again by itself:
after a second, then less often, down to once a minute.

The **Tunnel** section shows the reason and what to do about it. The core log has more:

| Text | What happened | What to do |
|---|---|---|
| `handshake detour …: the temporary tunnel did not open in time` | the jump server is silent | check it or pick another one |
| `handshake detour …: the helper carries no UDP` | the mode is UDP only, and the jump server does not carry UDP | set Auto or pick another jump server |
| `handshake detour …: the server that answered is not WARP` | the jump server did not lead to WARP: it goes by the site name and not by the address, or this address of WARP does not answer over HTTP/2 | pick another jump server or another address of WARP |
| `…the server address is IPv6, the jump server has to support IPv6` | the jump server has no IPv6 | use an IPv4 address of WARP or another jump server |
| `handshake through …` | the temporary tunnel opened, the main one inside it did not | wait for the next try, then change the jump server |
| `move to the direct line: no answer; UDP to the server may be blocked` | your network does not let UDP through to Cloudflare | change the network or set a regular Detour server |

If the line under Handshake detour says that the server is not available, WARP was left out
of the VPN: the jump server is deleted or turned off, or it is a Direction with Block or
without servers. Pick another one or **None**.

## If it is connected but sites do not open

WARP opened through the jump server, but nothing comes over the direct path. Go step by
step and check a website after each step. Every change needs a VPN restart, because the
tunnel has to open again.

1. **Set “Warm up the direct path” to Always.** The line is on the screen of the WARP
   server, right under Handshake detour. It helps when the tunnel opens and then goes
   silent. If nothing changes, set **Auto** back: it tries with the warm-up and without
   it in turn.
2. **Change the name in the SNI line** on the same screen: pick one from the list or type
   your own. Take a name WARP opens with for you without
   Handshake detour, for example `2gis.com`. To find one, set Handshake detour to
   **None** and let Get WARP → **Auto** pick a server: the name is in its SNI line.
3. **Send a report to support:** Debug → **Share dump**. Say which of the steps
   you tried.

The SNI line is in L×Box 2.27.3 and newer. The three choices of the warm-up are in 2.27.6
and newer; before, it was a switch, where on meant Auto and off meant Never. The AI chat and the Debug API can change both.

## Questions and answers

### Will a plain HTTP proxy do

Yes. One TCP connection goes through the jump server, so HTTP, HTTPS and SOCKS proxies all
work. A slow proxy with a small traffic limit is fine too, as long as it answers at every
opening.

### Is UDP needed

Not necessarily on the jump server, though the tunnel opens faster with it. In your network it is. Once open, the tunnel runs from you to
Cloudflare over HTTP/3, and that is UDP.

### How much traffic does the jump server spend

Only the exchange at the opening: the temporary tunnel, the handshake of the main one and a
few test packets. A gigabyte downloaded through WARP does not reach the jump server. The
spending grows only if the tunnel often has to open again.

### Can the jump server be turned off after connecting

On its own side, yes, until the next opening. The tunnel opens again after a break, a
change of network and an idle period, so for everyday use keep the jump server on.

### Why does a website see the wrong country

Look at `loc` on the [check](#how-to-check-it) page. If it is not the country of the jump
server, there are two possible reasons: the jump server does not exit where its name says,
or the tunnel was opened before you set the option. In the second case reconnect the VPN.
If `loc` is right and the website shows another country, the website uses its own database
of addresses.

---

Details for developers:
[the description in the core documents](https://github.com/Leadaxe/sing-box-lx/blob/lx-1.15/docs-lx/protocols-transports.md).
