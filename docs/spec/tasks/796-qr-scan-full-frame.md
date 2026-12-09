# 796 — Scan QR codes across the full camera frame

| Field | Value |
|---|---|
| Status | Done — device verified; released in v2.26.4 |
| Date | 2026-12-07 |
| Related tasks | [375](375-qr-scanner-import.md), [382](382-foss-qr-scanner.md), [432](432-flutter-zxing-3.md) |

## Problem

Some relatively dense QR codes are recognized by other clients but not by the
L×Box camera scanner. Two user-supplied JPEGs reproduce the affected class of
codes. The images and decoded contents must not enter the repository.

## Diagnosis

Both images decode with ZXing-C++ 3.1.1, the version used by the pinned
`flutter_zxing` dependency. The original images also decode with the current
scanner options and central 90% crop. However, on a simulated 720 × 1280
portrait camera frame a vertical offset of 30 pixels is sufficient to make
both codes fail with the crop, while full-frame decoding succeeds. Thus the
decoder itself accepts the samples, but the camera search region can clip them.
Physical-device verification was successful with the test build.

## Solution

In `app/lib/screens/qr_scan_screen.dart`, set `ReaderWidget.cropPercent` to zero
to pass the full camera frame to the decoder. The plugin also removes the
misleading square overlay in this mode; the existing instruction, flashlight,
single-scan behavior and QR-only filter stay in place. The import pipeline and
the dependency are unchanged.

## Risks and edge cases

Full-frame decoding examines more pixels per attempt; retain the existing
300 ms retry delay. The scanner may detect a code anywhere in the camera frame.
The existing import confirmation and transfer-code validation still apply.

## Verification

- Both supplied JPEGs decode on Linux with ZXing-C++ 3.1.1. Both fail with
  the old central crop on the shifted simulated portrait frames and pass
  with full-frame decoding; centered examples pass in both modes.
- Synthetic QR versions 10 and 11, containing generic ASCII text: centered
  frames pass in both modes; at vertical offsets of 100 and 150 pixels the
  previous crop fails 40/40 attempts and full-frame decoding passes 40/40.
  Rotated full-frame tests pass as well. Native host decoding takes about
  1.3–2.3 ms per frame; this does not establish Android performance.
- Targeted Dart formatting and Flutter analysis of `qr_scan_screen.dart`
  pass without issues.
- Physical Android phone: the reporter confirmed recognition works with the
  test APK. No emulator check.
