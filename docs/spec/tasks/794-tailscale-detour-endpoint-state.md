# 794 — Tailscale endpoint inside a detour chain loses its state directory

| Field | Value |
|-------|-------|
| Status | Done |
| Start date | 2026-12-07 |
| End date | 2026-12-07 |
| Commits | see `git log --grep "(794)"` |
| Related specs | feature 030 Tailscale → [device identity and state](../features/030-TAILSCALE/FUNCTIONS/device-identity-and-state.md); task [445](445-tailscale-state-dir-lifecycle.md); issue [#242](https://github.com/Leadaxe/LxBox/issues/242); PR [#243](https://github.com/Leadaxe/LxBox/pull/243) |

## Problem

A Tailscale endpoint imported in one JSON document together with an HTTP
outbound whose `detour` points to it lost its enrollment after a stop and
rebuild. With a one-time Headscale key the node stayed in `NeedsLogin`. This is
data loss.

Log of 2.26.2 on such an import:

```
Tailscale node "State-Record-Probe" has no state record, directory named by its final tag
Tailscale state of a removed node deleted: tailscale/<endpoint-tag>
```

## Diagnosis

The reporter's reading was checked against the code. All of it holds.

- The parser turns `detour: "<tag>"` into a nested `chained` link of the owner
  node (`singbox_config.dart`, `_buildChain`). The endpoint is not a top-level
  node of the stored source.
- Splitting a multi-node paste into one server per Tailscale node
  (`subscription_controller.dart`, §437) looks only at top-level
  `TailscaleSpec`. Here the only top-level node is the HTTP outbound, so the
  endpoint stays a link.
- `scanTailscaleStateNodes()` (`state_keys.dart`) walked top-level nodes only.
  The link got no key and no record.
- The builder emits the link as its own endpoint (`getEntries` → `detours`).
  With no record it falls back to the final tag and logs the warning
  (`build_config.dart`).
- `prepareForBuild()` (`state_store.dart`) with the core stopped deletes every
  directory on disk that no record references. The fallback directory is one
  of them.

The same two copies apply to two owners with `detour` on one endpoint: the
parser builds a separate chain per owner, the build emits two endpoints (tag,
tag-1). Each gets its own record.

## Solution

One index lifecycle for top-level nodes and chain links.

- `state_keys.dart`: the scan walks `chained` of every stored node. Each
  Tailscale link is a node of the index with key `<anchor>>tag1>…>tagN`. The
  anchor is the server id, or the container id + the owner's raw tag. `#2` is
  added for namesakes. Keys of top-level nodes are unchanged.
  `hasTailscaleNodes` sees links, and `tailscaleKeyInContainer` accepts the
  `<id>>` form, so removing a source drops the link's record.
- `diffTailscaleStateKeys`: a link is matched through its owner and depth.
  Editing the owner re-parses the chain and `renamed` knows owners only. A link
  with another tag is a different device: its record goes, the identity is not
  inherited.
- `EmitContext.noteEmittedHop` (`server_list_build.dart`, `build_config.dart`):
  the final tag of each link, kept by object identity. The builder takes the
  link's directory from the index. Links are not added to `emittedTagByNode`,
  because the tag → node maps are built from it.
- `prepareForBuild`: a link without a record whose directory named by the final
  tag exists, and is referenced by no slot, takes that directory. Without this,
  users already on 2.26.2 with a live enrollment in the fallback directory
  would lose it on the first stopped build after the update.

The reporter, Alex01d, found the root cause in the issue and sent the same
fix independently in PR #243. Two of its parts were taken into this task: the
hop map drops tags the core rejects (`dropped`) together with the other tag
maps, and its state-store scenario (namesake hops in a subscription, an
explicit `state_directory` on a hop, editing the owner, removing one owner) is
in the test suite. The PR is closed in favour of this task. Its one gap is
that it does not adopt the directory left on 2.26.2.

- Own `state_directory` (found on the emulator, dev.95, before the release).
  A node with its own `state_directory` under `tailscale/` has no record. The
  orphan cleanup protected such directories only while a current node named
  them, so removing the node, or the owner of a link that has one, deleted the
  directory, against feature 030 ("never touched"). Not caused by this task,
  fixed here before the release. The index keeps `explicit`: every directory
  under `tailscale/` that a node's body has ever named, collected by each
  build and by each node operation (from the sources before and after it).
  No cleanup deletes these directories, and a new node is never given such a
  name, neither by allocation nor by adoption (the 2.24.0 directory on the
  first build of a slot, or a link's directory named by the final tag): a new
  link with the tag of a removed link's own directory gets another directory
  (emulator, dev.98). The list only grows; the user owns these directories.

## Risks and edge cases

- Adoption of the fallback directory: an orphan of a deleted top-level node
  with the same final tag, not yet removed (deleted under a running core),
  would pass its identity to the link. This happens only once, for a link with
  no record, and only when the names match. Not adopting would delete live
  enrollments on the update.
- A link reached with "Register detour servers" off or in replace mode is not
  emitted, but it keeps its record, like a disabled node.
- A provider that renames the owner in a subscription body: the anchor holds
  the owner's raw tag, so after ⟳ the link gets a new record and a new
  directory, and the old enrollment goes as an orphan. This is the boundary of
  the key model, not a defect: a top-level Tailscale node of a subscription
  (container id + raw tag) behaves the same when the provider renames it.
  Renames made in the app (folder, raw body, prefix) keep the directory
  (emulator, 07.12).
- `explicit` is learned from a build or a node operation. A directory created
  by hand for a node that is added and removed without either of them stays
  unknown; that node never ran, so nothing of it is in the directory.
- Not covered: the §437 bundle (tailnet route + DNS server of the node) still
  exists only for a top-level Tailscale node. A link carries traffic of its
  owner only.

## Verification

- `test/services/tailscale_state_store_test.dart`: an own `state_directory`
  under `tailscale/` survives removing the node (top-level node, and a link
  whose owner is removed), also when the node is removed before any build
  with it; a new node or link with the same final tag gets another
  directory.

- `test/services/tailscale_state_store_test.dart`, group «звенья
  detour-цепочки»: keys, diff on owner edit and on hop tag change, rebuild with
  new objects, owner rename and prefix change, deletion, adoption on update and
  no adoption of a directory held by another record.
- `test/subscription/tailscale_state_lifecycle_test.dart`: the issue's JSON
  through `addFromInput` → build → sentinel → stopped rebuild → app restart →
  prefix change; a standalone endpoint gets its own directory; removing the
  source removes only its directory.
- Emulator, 2026-12-07, CI build 2.26.2-dev.90 (`05f481de6`), Debug API
  (`POST /subs` with the issue's JSON, `POST /action/rebuild-config`), no
  Headscale. All steps pass:
  - no `has no state record` line; `state_directory` is
    `files/tailscale/State-Record-Probe`, and the index has the hop's key;
  - the directory and a sentinel survive two rebuilds with the VPN off and a
    force-stop with restart;
  - a standalone endpoint gets its own directory, and the hop keeps its own;
  - deleting the source removes the hop's directory and record only;
  - update from 2.26.2 with the VPN on: the log says the detour node's state is
    kept, the record appears, and the core's own `tailscaled.state` is
    unchanged (md5) after the next rebuild.

## Unresolved / follow-up

None.
