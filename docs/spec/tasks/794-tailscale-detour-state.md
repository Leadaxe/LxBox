# 794 — Preserve Tailscale state for native detour hops

| Field | Value |
|-------|-------|
| Status | Done |
| Start date | 2026-12-07 |
| End date | 2026-12-07 |
| Related specs | [030 / Device identity and state](../features/030-TAILSCALE/FUNCTIONS/device-identity-and-state.md) |
| Issue | [#242](https://github.com/Leadaxe/LxBox/issues/242) |

## Problem and diagnosis

An imported sing-box document may represent a Tailscale endpoint only as
a nested `NodeSpec.chained` of an outbound. The builder emits that endpoint
but the state scan only visits root nodes, and the emitter's alias index
points to the carrier rather than the actual hop. Rebuilding with the core
stopped removes the unindexed directory even though the source stays.
The issue's synthetic-file regression reproduces this without a core or network.

## Solution

- Keep the existing keys for standalone endpoints. Index nested Tailscale hops
  by source/carrier and hop identity, including disabled sources and explicit
  state-directory paths. Follow the same relink and cleanup lifecycle as roots.
- Associate each emitted native detour's final tag with its actual hop for
  state lookup; retain the existing alias-to-carrier mapping for diagnostics
  and management. Do not change import shape or detour routing.
- Test a bundled HTTP/Tailscale document through the real controller, checking
  that running- and stopped-core rebuilds retain state and that removing the
  source still cleans up the directory. Verify a standalone control.

## Risks and boundaries

Unindexed directories from previous releases are handled by the existing
legacy-adoption rules. A directory without a verified ownership record must
not be attached to a different node solely because a tag matches. Already
deleted enrollment files cannot be recovered. A nested hop replaced by a
different raw tag is a new identity, not a silent reuse of another tailnet's
state. No changes to the persisted config format or public API.

## Verification

- Reproduced the failure against v2.26.2 with synthetic state files.
- Focused Flutter tests (41/41 passed): controller lifecycle, state-store,
  Workspace state, node-sections builder. The nested endpoint's state file
  survives while the core is stopped, survives prefix changes, and is cleaned
  up on actual removal. Distinct same-tag hops and explicit paths are covered.
- Whole-project `flutter analyze`: no issues.
- No emulator/APK verification before merge; the test uses the real import,
  config builder and filesystem state store without starting the core.
