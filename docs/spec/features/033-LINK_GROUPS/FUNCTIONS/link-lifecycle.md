[English](link-lifecycle.md) · [Русский](link-lifecycle.ru.md)

# Life of links — rename, move, delete, subscription update

A member link lives in the same registry as detours and chain positions: an
edit of the target rewrites it, a deletion removes it, a subscription update
leaves it alone.

| Field | Value |
|------|----------|
| Feature | [033-LINK_GROUPS](../FEATURE.md) |
| Promises | P4 P5 P6 |
| State | ✍ draft, 2026-12-01; not implemented |

## Events

| Event | What happens |
|---|---|
| edit of the original node | the group sees it at once: there is one node |
| rename of a node, chain, group | `type: node` links are rewritten by the same operation as detours and hops |
| move of a node to another folder | the link's `folder_id` is rewritten |
| Direction label | links untouched: a Direction tag is immutable |
| deletion of a node, chain, group | `type: node` links to the target are removed; the delete confirmation names the groups |
| deletion of a Direction | `type: direction` links to it and its `-auto` are removed (not retargeted to `vpn-1`); the confirmation names the groups |
| deletion of a folder or subscription | whole-container links are removed; links to single nodes of the container dangle and drop at build time with ⚠, like the other links of the registry |
| node disabled | the member does not go into the config, the link stays |
| a subscription update took the node away | the member drops at build time with ⚠, the link stays; the tag comes back — the member comes back |
| subscription update, "whole subscription" member | the membership is recomputed on its own |

## Invariants

- A link resolves only among entities of its own kind; the container kind is
  checked (`folder` with a subscription id does not resolve).
- A subscription update never purges links.
- A deletion names the groups in the same confirmation that names chains
  today.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [782](../../../tasks/782-link-groups.md) | In progress | W2: the link registry rewrites and removes members, deleting a Direction removes the member and names the groups; UI — W3 |
