# 822 — Tailscale AWG on Android with core 1.15

| Field | Value |
|---|---|
| Status | In progress |
| Related specs | [Tailscale](../features/030-TAILSCALE/FEATURE.md), [core port](https://github.com/Alex01d/sing-box-lx/blob/codex/tailscale-awg-1.15/SPECS/TASKS/206-TAILSCALE_AWG_1_15/SPEC.md) |

## Problem

The Android AWG feature branch was written for 1.14. Current Android releases and `develop` use 1.15. Transfer the existing AWG2/3.1 acceptance contract to the 1.15 application and test an engineering build on a physical Android device.

## Implementation

- Use current `develop` as the application base and the desktop launcher's 1.2.0 contract for AWG profiles, capability refusal, split data dialers, protected routes/DNS and versioned backups.
- Keep one VPN service and stable per-node Tailscale identity. Keep dedicated WireGuard-data and DERP dialers independent from the control link. Preserve profile and carrier options through imports, edits, export and config generation.
- Reject an unsupported AWG profile before config pruning or application, including during reload. Keep configured/applied mode distinct from peer reachability in the 1.15 bridge. Use the published rc.12 AAR for ordinary builds on this feature branch. Adopt the rc.12 trial branch's Taildrop adapter because the rc.12 AAR uses a pull API for sending files. Use the AWG-enabled AAR pinned to `b505c8ded` for the engineering APK.

## Verification

Run named profile, backup, builder, bridge and routing checks. Install the matching debug build without clearing data, verify the expected core and capability once installed, then verify ordinary Tailscale and AWG2/3.1 with an independent peer over direct UDP and forced DERP in an isolated tailnet. Verify TLS transfers, UDP, independent VLESS data transport, interactive enrollment, restart and fail-closed routing and DNS. Mobile handoff remains pending. Keep logs, credentials and device identifiers out of published changes.


## Recorded checks

- The published stock rc.12 AAR matched its release checksum. Core `b505c8ded`
  and Tailscale dependency `b7602efa` are the engineering pins. The release
  branch retains the application's own pin.
- The [Android engineering CI run](https://github.com/Alex01d/LxBox/actions/runs/51842491951)
  passed. The signed ARM64 debug APK SHA-256 is
  `c79ec0ecc93c48736ad21caab4b1b38d1c1ca6c19ca2ffb9707f3df9e81f5de6`.
  Android canceled the initial USB installation. Physical validation awaits
  installation approval on the test device.
- Flutter analysis and the contract lock validator passed. Focused Dart tests
  covered profile editing and parsing, unsupported core refusal, protected
  routes and DNS, and both generations of portable backup. Kotlin unit tests
  covered network identity resets without depending on the interface name alone
  and the rc.12 Taildrop adapter (11 tests).
- Linux smoke tests against independent pinned peers covered ordinary WireGuard,
  AWG2 and AWG 3.1 over native UDP and forced DERP, including verified TLS, UDP
  echo and VLESS as a separate carrier.
- The separate Linux compatibility check with LiuTangLei
  `v1.106.6-fix.1` failed to complete an AWG 3.1 handshake with the LX client.
  The published peer reached the pinned reference with verified TLS using the
  same synthetic profile. Keep the published-release pairing pending.
