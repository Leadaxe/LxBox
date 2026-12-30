# 826 — The mode screen says who can use the local proxy ports

| Field | Value |
|-------|-------|
| Status | In progress: in the branch `claude/security-proxy-auth-warning`, waits for the owner's look |
| Start date | 2026-12-30 |
| End date | — |
| Commits | see the branch |
| Related specs | [119F](119F-vpn-mode/spec.md) |

## Problem

The password of a proxy open to the local network can be cleared. The proxy then
works without a password, and the screen does not say so.

## Diagnosis

The builder writes `users` only for a non-empty password; the screen shows the
auth switch as on in both cases.

## Solution

Owner's decision, 2026-12-30: show an orange triangle, do not forbid. While the
listen address is not loopback and the password is empty, the password field has
a line under it: an orange triangle and "No password: anyone on this network can
use the proxy". The colours are the shared ones of the app's
warnings (`bannerIconColor`, `hintTextColor`). Saving, the defaults and the built config do not change.

**System HTTP proxy** (owner's decision of the same day). The port has no
password: Android does not hand proxy credentials to apps. Both captions of the
switch now end with a sentence saying that any app on the device can use the
port, even one excluded from the VPN. The behaviour does not change.

## Risks and edge cases

- A loopback address with an empty password: no warning, the port is not visible
  from the network.

## Verification

`vpn_mode_password_test`: the empty password is saved and the warning appears;
it is visible at once for a password empty from before; none on loopback.

## Unresolved / follow-up

- The caption of the auth switch ("Required for LAN-exposed proxy (cannot be
  disabled).") does not hold with an empty password; the wording waits for the
  owner's decision.
