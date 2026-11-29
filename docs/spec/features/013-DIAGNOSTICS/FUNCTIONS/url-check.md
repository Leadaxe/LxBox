[English](url-check.md) · [Русский](url-check.ru.md)

# URL Check — how one address goes through the running core, and what the server answered

| Field | Value |
|------|----------|
| Feature | [013-DIAGNOSTICS](../FEATURE.md) |
| Promises | P26 |
| State | ✍ written with the code, 2026-11-29 |

## What it does

Answers "this site does not open with the VPN on": the URL Check tab in
Diagnostics runs the core's connection test for one address — the stage tree
(DNS, route, connect, TLS, HTTP) with the stage where it broke — and, at the
Full depth, a separate request from the app to the same address that shows the
server's reply as is: status, response headers, body. A provider stub page, a
redirect to a captcha and a 403 from a CDN all look like "HTTP passed" in the
stage tree; the reply block tells them apart.

## Parameters

| Control | Value |
|---------|-------|
| URL | combo box: free input (`example.com` becomes `https://example.com`); ▾ lists the ready checks by name (Cloudflare trace, Cloudflare trace (hostname), IP & location, IP info) and, below a divider, recent addresses |
| App | "Any app" or one app: the core test runs as that app's traffic |
| Depth | Full / Connect / Route / DNS |
| From scratch | bypass the DNS cache and open new connections |

Reply request: `GET`, redirects not followed, timeout 10 s, body up to
64 KiB, the same User-Agent as node diagnostics.

## Inputs / Outputs

**Inputs:** the address, the controls above, VPN state and VPN mode, the
split-tunneling list.

**Outputs:**

| What is visible | When |
|-----------------|------|
| Summary line, findings, stage tree | every run (the core test) |
| Response block: `<status> · <N>ms`, copy button, a collapsed "Headers (N)" row (tap shows `Name: value` lines), body in a frame | Full depth, the exchange happened (any status) |
| "Response was longer and got cut off." | the body is longer than 64 KiB |
| "Binary body, %s bytes — not shown." | the body is binary (rule below) |
| Error text in red inside the block | the exchange did not happen |
| "Not available when the local proxy is SOCKS only." | Proxy mode with the SOCKS protocol |

## Rules and invariants

- **The reply request is ordinary app traffic**, not a request through a
  chosen node:

  | VPN mode | Path of the reply request |
  |----------|---------------------------|
  | VPN, VPN + Proxy | the device socket; the tunnel catches it and the core routes it by the rules as L×Box traffic |
  | Proxy, protocol Mixed or HTTP | through the local proxy inbound (address, port, login from the mode settings) |
  | Proxy, protocol SOCKS | not sent (line in the block) |

  Split tunneling: off — L×Box is in the tunnel; allow list — L×Box is always
  added; deny list with L×Box in it — the request goes around the tunnel and
  the block says "L×Box is excluded from the tunnel — this request went around
  it.".
- With an app chosen in App the block adds "Sent as L×Box, not as the chosen
  app — routing may differ.": the core test is attributed to that app, the
  reply request is not.
- Redirects are not followed: the block shows the answer to the address itself,
  a 3xx with its `Location`.
- **Binary body** — not drawn: the Content-Type is not textual (not `text/*`
  and not containing `json`, `xml`, `javascript`, `x-www-form-urlencoded`), or
  the body is not valid UTF-8, or it contains a NUL byte.
- A non-2xx is an ordinary result, not a failure.
- Stop, editing the address or a control, the tunnel going down and leaving the
  screen cancel the reply request and remove the block. History keeps no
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
| 4 | [769](../../../tasks/769-diagnostics-reply-headers-combobox.md) | Done | Reply block (status, headers, body); URL combo box with ready checks |
