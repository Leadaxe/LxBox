[English](url-check.md) · [Русский](url-check.ru.md)

# URL Check — how one address goes through the running core, and what the server answered

| Field | Value |
|------|----------|
| Feature | [013-DIAGNOSTICS](../FEATURE.md) |
| Promises | P26 |
| State | ✍ written with the code, 2026-11-29 |

## What it does

Answers "this site does not open with the VPN on": the Address check tab (URL Check before) in
Diagnostics runs the core's connection test for one address — the stage tree
(DNS, route, connect, TLS, HTTP) with the stage where it broke — and, at the
Full depth, the server's reply to the test's own request as is: status,
response headers, body. A provider stub page, a
redirect to a captcha and a 403 from a CDN all look like "HTTP passed" in the
stage tree; the reply block tells them apart.

## Parameters

| Control | Value |
|---------|-------|
| URL | combo box: free input (`example.com` becomes `https://example.com`); ▾ lists the ready checks by name (Cloudflare trace, Cloudflare trace (hostname), IP & location, IP info, IP & provider (ip.wtf)) and, below a divider, recent addresses |
| App | "Any app" or one app: the core test runs as that app's traffic |
| Depth | Full / Connection only / Route / DNS |
| From scratch | bypass the DNS cache and open new connections |

The reply is the one the core test itself got: `GET`, redirects not followed,
the core test's timeout, body up to 64 KiB, the same User-Agent as node
diagnostics.

## Inputs / Outputs

**Inputs:** the address, the controls above, VPN state; the core connection
test result — status, headers and body of the reply (since core
`v1.14.4-lx.39`).

**Outputs:**

| What is visible | When |
|-----------------|------|
| Summary line, findings, stage tree | every run (the core test) |
| Response block: `<status> · <N>ms`, copy button, a collapsed "Headers (N) · HTTP <code>" row (tap shows `Name: value` lines), a collapsed "Body · <size>" row (tap shows the body in a frame and the cut-off line) | Full depth, the test got an HTTP reply (any status) |
| "(empty response)" without a toggle | the body is empty |
| "Some headers did not fit into 16 KiB and are not shown." | the core dropped whole headers by its limit |
| "Response was longer and got cut off." | the body is longer than 64 KiB |
| "Binary body, %s bytes — not shown." | the body is binary (rule below) |
| No block | the test did not reach an HTTP reply — the stage tree shows where it broke |

## Rules and invariants

- **There is no second request:** the reply is the one the core test got, so
  it takes the test's path: through the core router, as the app chosen in
  App, in any VPN mode (Proxy with SOCKS too). Before core `v1.14.4-lx.39`
  the app sent its own request for the block — it went as L×Box traffic and
  could take a different route than the test.
- Redirects are not followed: the block shows the answer to the address itself,
  a 3xx with its `Location`.
- **Binary body** — not drawn: the Content-Type is not textual (not `text/*`
  and not containing `json`, `xml`, `javascript`, `x-www-form-urlencoded`), or
  the body is not valid UTF-8, or it contains a NUL byte.
- A non-2xx is an ordinary result, not a failure.
- Stop, editing the address or a control, the tunnel going down and leaving the
  screen remove the block. History keeps no
  headers and no body; a saved result opened from history has no reply block.
- Runs only on Run; one run at a time.

## Boundaries

- Does not answer "what does this node answer": that is
  [node diagnostics](../../009-NODE_HEALTH/FUNCTIONS/node-diagnostics.md), a
  request through one node by the core.
- The stage tree and its findings come from the core's connection test; the app
  only draws them.

## Revisions

| # | Revision | Status | Essence |
|---|----------|--------|---------|
| 1 | [687](../../../tasks/687-diagnostics-url-check.md) | Released | URL Check tab: core connection test, stage tree |
| 2 | [688](../../../tasks/688-url-check-stage-details.md) | Released | Stage details |
| 3 | [765](../../../tasks/765-url-check-history.md) | Done | History of checks until app restart |
| 4 | [769](../../../tasks/769-diagnostics-reply-headers-combobox.md) | Done | Reply block (status, headers, body); URL combo box with ready checks; the reply from the core test instead of an own request |
| 5 | [822](../../../tasks/822-network-tools.md) | In progress | The tab is named Address check; "Where it goes" after "Check the site", the way of the real connection; the result by steps; the Route depth does not open the site |
