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

Run named profile, backup, builder, bridge and routing checks. Install the matching debug build without clearing data, verify the expected core and capability once installed, then verify ordinary Tailscale and AWG2/3.1 with an independent peer over direct UDP and forced DERP in an isolated tailnet. Verify TLS transfers, UDP, independent VLESS data transport, interactive enrollment, restart and fail-closed routing and DNS. Monitor protected traffic and DNS while handing off to cellular and back to Wi-Fi. Keep logs, credentials and device identifiers out of published changes.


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

## Physical rc.13 AWG2 peer UDP retest

- The [engineering CI run](https://github.com/Alex01d/LxBox/actions/runs/51961585239)
  built the ARM64 debug APK from app `b2237015a` and core `8d37d7d1a`.
  The phone ran the side-by-side APK with its own app storage because the
  CI signing certificate differed from the previous APK. The engineering
  variant was signed with a local test key for future in-place debug updates.
- Verified HTTPS to the independent peer and VLESS origin passed. AWG2 peer UDP
  through the XUDP VLESS profile timed out on 4 of 40 socket probes on the
  first run and 6 of 40 when repeated, including 1,200-byte probes. The
  VLESS-only controls echoed 1,200, 1,282, and 1,314 bytes.
- The lab relay allowed the peer's IPv4 address and rejected its advertised
  IPv6 address. The rejected IPv6 connection returned EOF immediately.
  Tailscale rebuilt both UDP detour sockets about every five seconds, and a
  trace showed a reply going to the previous relay port during the transition.
  A packetaddr comparison completed probes over DERP fallback and did not
  qualify as a direct peer UDP result.
- The lab relay now allows the independent AWG2 peer's exact IPv6 address
  at its test UDP port. The retest uses the same XUDP encoding, AWG2 profile,
  TLS record fragmentation, UDP deadline, and app-scoped routes. The phone
  reported a direct peer path. The capture confirmed IPv6 peer UDP traffic at
  the VLESS relay. The original smoke tests and 60 of 60 independent UDP socket
  probes passed. Another 40 of 40 passed after restarting the app tunnel with
  its normal log settings. Both runs passed all 20 of their 1,200-byte socket
  probes combined. The transport log showed one initial binding and no peer
  read EOF during the traced retest.

## Physical rc.13 Wi-Fi acceptance

- The existing side-by-side APK reported core `8d37d7d1a`. The app-scoped
  VPN, isolated Headscale server and independent peers were used throughout
  the Wi-Fi retest. The app retained its Tailscale state directory across
  profile changes and tunnel restarts.
- Ordinary Tailscale direct UDP, AWG 3.1 direct UDP, and AWG 3.1 forced DERP
  through VLESS passed checksum-verified 16 MiB uploads and downloads. Each
  also passed verified private HTTPS, echoed 64-, 512-, and 1,200-byte
  datagrams, and passed separate VLESS HTTPS and UDP probes.
- AWG 3.1 direct stayed direct in all 22 path samples during the transfer.
  Packet headers also showed the data on the independent peer's native UDP
  port. AWG 3.1 through VLESS stayed on DERP in all 50 path samples. The VLESS
  relay's TCP stream to DERP carried more than 16 MiB in each direction during
  that transfer.
- AWG2 native direct, AWG2 native forced DERP, AWG2 forced DERP through VLESS,
  and AWG 3.1 native forced DERP passed verified HTTPS, UDP echoes of all three
  sizes, and the separate VLESS probes. The AWG2 native forced DERP retest also
  passed both 16 MiB checksum transfers with all 27 path samples on DERP.
- AWG 3.1 peer UDP through VLESS/XUDP passed all 30 echoes from 512 to 1,232
  bytes. The phone reported a direct peer path, and the relay capture showed
  30 data packets in both directions at the reference peer's UDP port. The
  lab extended its IPv6 allowlist to that exact peer address and UDP port.
- A new endpoint without an auth key blocked the protected TLS destination
  and suppressed the private DNS fallback before approval. After approval in
  the isolated Headscale server it reached the destination and resolved
  MagicDNS. An in-place VPN reload preserved its identity and private reachability.
  An invalid AWG version was rejected and the saved profile still worked.
- Targeted ACL denial and a valid but incompatible AWG profile both blocked
  private TLS and returned no answer from the active DNS fallback canary.
  The independent VLESS route stayed reachable. Restoring the ACL or compatible
  profile restored private reachability.
- Admin expiry, an unavailable control server at startup, and an unavailable
  dedicated DERP carrier each blocked private TLS and private DNS fallback.
  Renewed keyless approval or restoring the unavailable component brought back
  private TLS. The separate VLESS HTTPS probe kept passing during those checks.
  After the app UI process was closed and reopened, the same background VPN
  process still carried private TLS.

## Physical rc.13 cellular handoff

- The operator switched from Wi-Fi to cellular and then back to the original
  Wi-Fi with AWG 3.1 forced DERP through VLESS running. Android reported the
  expected sequence of underlay transports. All 56 samples reported the same
  Tailscale identity, running backend and DERP peer path.
- One private HTTPS probe timed out on each transition. The first successful
  private HTTPS probe completed 4.9 seconds after the first cellular observation
  and 5.2 seconds after the first Wi-Fi return observation. Verified 1,200-byte
  UDP echoes and MagicDNS succeeded on both underlays. A separate VLESS HTTPS
  probe timed out once on cellular while private HTTPS still passed.
- The isolated app UID sent guarded TCP and DNS probes throughout both
  transitions. The external lab received none of the protected probes. The
  unscoped TCP and UDP/53 positive controls reached the lab on both underlays,
  and the in-app DNS fallback control answered on both. The temporary probes
  were removed and private HTTPS, UDP and VLESS were rechecked on Wi-Fi.

## Shared Android JSON editor

The embedded JSON editor must open anywhere the app uses it, including AWG
parameters and raw sing-box JSON. Register the drag and long-press recognizers
with distinct factory types so Flutter can create the native editor surface.
Keep text selection and gesture routing between the editor, page and tabs.
Exercise the production factory set on a Flutter platform view in the editor
regression tests.

Flutter 3.47.1 passed all 104 targeted tests, including the native platform
surface regression, editor gestures and commands, and Tailscale profile tests.
