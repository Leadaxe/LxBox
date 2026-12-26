# 823 — Tailscale AWG on Android with core 1.15

| Field | Value |
|---|---|
| Status | In progress |
| Related specs | [Tailscale](../features/030-TAILSCALE/FEATURE.md), [core port](https://github.com/Alex01d/sing-box-lx/blob/codex/tailscale-awg-1.15/SPECS/TASKS/210-TAILSCALE_AWG_1_15/SPEC.md) |

## Problem

The Android AWG feature branch was written for 1.14. Current Android releases and `develop` use 1.15. Transfer the existing AWG2/3.1 acceptance contract to the 1.15 application and test an engineering build on a physical Android device.

## Implementation

- Use current `develop` as the application base and the desktop launcher's 1.2.0 contract for AWG profiles, capability refusal, split data dialers, protected routes/DNS and versioned backups.
- Keep one VPN service and stable per-node Tailscale identity. Keep dedicated WireGuard-data and DERP dialers independent from the control link. Preserve profile and carrier options through imports, edits, export and config generation.
- Reject an unsupported AWG profile before config pruning or application, including during reload. Keep configured/applied mode distinct from peer reachability in the 1.15 bridge. Use the upstream rc.13 AAR pin for ordinary builds. Keep upstream's Taildrop migration and the MatchRoute API. The engineering build uses the AWG-enabled core from that API lineage.

## Verification

Run named profile, backup, builder, bridge and routing checks. Install the matching debug build without clearing data, verify the expected core and capability once installed, then verify ordinary Tailscale and AWG2/3.1 with an independent peer over direct UDP and forced DERP in an isolated tailnet. Verify TLS transfers, UDP, independent VLESS data transport, interactive enrollment, restart and fail-closed routing and DNS. Mobile handoff remains pending. Keep logs, credentials and device identifiers out of published changes.


## Recorded checks

- The published stock rc.12 AAR matched its release checksum. Core `b505c8ded`
  and Tailscale dependency `b7602efa` are the engineering pins. The release
  branch retains the application's own pin.
- The [Android engineering CI run](https://github.com/Alex01d/LxBox/actions/runs/51842491951)
  passed. The signed ARM64 debug APK SHA-256 is
  `c79ec0ecc93c48736ad21caab4b1b38d1c1ca6c19ca2ffb9707f3df9e81f5de6`.
  Android canceled the first USB installation. The retry installed the APK
  and confirmed the expected engineering core.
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

## Upstream sync and phone results

- The synchronized application follows upstream `86591ee3a` with its stock
  rc.13 pin. The shared launcher contract is sourced from `b60519fa`. The
  refreshed engineering core is `8d37d7d1a` with the same pinned Tailscale
  framing dependency. MatchRoute and the optional AWG status bindings are
  present in the new AAR.
- The refreshed core passed seven isolated Linux cases covering plain Tailscale,
  AWG2 and AWG 3.1 over direct UDP and forced DERP, and VLESS as the data path.
  Focused Flutter tests passed (253 passed, four skipped). Kotlin compilation
  and all 11 targeted tests passed with both the stock rc.13 and the refreshed
  engineering AARs.
- On the installed engineering build, keyless Headscale enrollment succeeded
  and the protected TCP destination refused traffic before approval. Plain
  Tailscale verified checksums for a 16 MiB upload and download. AWG2 and AWG 3.1
  passed verified TLS and UDP over direct and forced DERP paths. AWG2 also
  passed the checksum-verified 16 MiB upload and download over the native path
  with the extended test timeout. Both AWG versions passed verified TLS and
  64-, 512-, and 1,200-byte UDP echoes with native DERP and with DERP through
  VLESS on the phone's separate Wi-Fi network. AWG2 peer UDP through VLESS
  passed TLS and the two smaller UDP echoes on that network. The 1,200-byte
  probe timed out there and succeeded during an earlier retry, so this path
  remains intermittent on the installed build.
- The temporary VLESS endpoint restricts egress to the lab. Its public default
  ping URL produced an error even when the proxy worked. A group ping override
  to the trusted lab origin measured a successful connection. The VLESS node
  appeared in the app and passed a verified HTTPS request with status 200 and
  a 1,200-byte UDP echo. TLS record fragmentation was enabled in the app's
  global settings during the tests.
- Phone results above use the installed `b505c8ded` APK. The refreshed
  engineering AAR passed native build and Linux interoperability checks.
  Physical acceptance of a refreshed APK and mobile handoff remain pending.
