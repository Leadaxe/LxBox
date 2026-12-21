# 813 — FakeIP hands out IPv6 from a public range

| Field | Value |
|-------|-------|
| Status | Implemented; not checked on the emulator |
| Start date | 2026-12-17 |
| End date | 2026-12-17 |
| Related specs | launcher: [SPEC 214](https://github.com/Leadaxe/singbox-launcher/blob/develop/SPECS/214-F-N-FAKEIP_IPV6_PUBLIC_RANGE/SPEC.md); [launcher issue #177](https://github.com/Leadaxe/singbox-launcher/issues/177) |

## Problem

The FakeIP preset hands out fake IPv6 addresses from `fc00::/18` by default.
These are private (ULA) addresses. Chromium-based browsers treat them as a
local network, while the IPv4 pool `198.18.0.0/15` counts as public. When a
site's HTML came over a fake IPv4 address and its images and scripts over a
fake IPv6 one, the browser blocked them as a request from the internet into
the local network:

```
blocked by CORS policy: Permission was denied for this request to access the 'local' address space.
```

Analysis and reproduction — [SagerNet/sing-box#4473](https://github.com/SagerNet/sing-box/issues/4473);
upstream changed the FakeIP documentation example to `2001:2::/48` on
13.12.2026. Owner's decision 17.12.2026: change the default in both clients.

## Solution

- The default of the `inet6_range` variable of the `fakeip` preset in
  `app/assets/wizard_template.json`: `fc00::/18` → `2001:2::/48` (RFC 5180,
  the benchmarking range; Chromium treats it as public).
- The IPv4 pool and the field tooltip do not change.

## Existing users

- A value equal to the default is not stored in the record (common record-var
  rule). Everyone who did not type their own pool gets `2001:2::/48` after the
  update.
- A pool typed by hand stays.
- The core resets the stored fake addresses when the pool changes (the tooltip
  already says so) — once.

## Verification

- `app/test/services/builder/preset_expand_test.dart`: the default pool in the
  FakeIP expansion expectations is `2001:2::/48`.
