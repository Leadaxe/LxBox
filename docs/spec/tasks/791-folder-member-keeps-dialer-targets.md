# 791 — A folder member lost the entries its node dials through

| Field | Value |
|-------|-------|
| Status | In progress |
| Start date | 2026-12-03 |
| End date | |
| Commits | see `git log --grep "(791)"` |
| Related specs | tasks 234F (server folders), 454/456 (node source), 404 (relay chains), 488 (`freedom` dialer target) |

Reported on 4PDA on 01.12.2026 (post 146294193): an Xray config from the
WARP generator `nellimonix/warp-config-generator-vercel` works in the root
of the servers list and turns into "Unreadable entry" in a folder — both
when pasted into the folder and when moved there from the root.

## Problem

A JSON document may hold a node that dials through another entry of the
same document:

- Xray: `streamSettings.sockopt.dialerProxy` names a sibling outbound — a
  relay (vless, trojan, socks, …) or a `freedom` entry with `fragment` /
  `noises`;
- sing-box: `detour` names a sibling outbound or endpoint.

A server in the root stores the whole document, so the reference resolves.
A folder member stores the text of one node, and that text was the node's
own entry alone (`NodeSpec.rawSource`). The entry still names its target,
the target is not in the text. On the next read the member's text is parsed
alone, the target is not found, and the parser drops the node
(`dialer_proxy_unusable` for Xray, the missing-detour verdict for sing-box):
dropping is the contract rule that keeps traffic from going direct past a
relay. The member has no node and is shown as "Unreadable entry".

All three ways into a folder build the member text the same way and are
affected:

| Way in | Place |
|--------|-------|
| Paste / file into a folder | `addMembersToFolder`, `folder_ops.dart` |
| One-time import by URL | `addUrlSnapshotToFolder`, `folder_ops.dart` |
| Move a server from the root | `moveServerToFolder`, `folder_ops.dart` |

Moving from the root also loses data: the root record with the whole
document is removed, the member keeps one entry, the move has no undo.

The generator's config is one case of it: outbound `warp`
(`protocol: wireguard`) with `dialerProxy: "noise-out"`, and `noise-out` is
a `freedom` entry with `noises`.

## Diagnosis

Reproduced by parsing, not on a device.

- A config built by the generator's `lib/builders/xray.ts`: the document
  gives one `WireguardSpec`; `FolderMember(raw: node.rawSource).node` is
  `null`, the reason in `dropped[]` is `dialer_proxy_unusable`.
- Contract corpus `body/xray`: `dialer_proxy_freedom_fragment`,
  `dialer_chain_hop_freedom_fragment`, `dialer_chain_vless_relay`,
  `dialer_proxy`, `dialer_chain`, `finalmask_tcp_fragment_freedom_dialer` —
  all six give a node from the document and `null` as a folder member.
  Xray entries without `dialerProxy` (`wireguard_settings_full`,
  `no_tag_solo`) read as a member.
- sing-box: a config with a vless outbound and `detour` to a sibling socks
  outbound gives a node with a relay from the document and `null` as a
  folder member.
- A member whose text is a small document — the owner entry followed by the
  entries it dials through — reads back to the same node: same type, same
  chain, same emitted body, no warnings. Checked on the six Xray corpus
  bodies above.

## Solution

One rule for the member text, one helper used by all three ways in.

**Rule.** The text of a folder member made from a node is:

1. the node's own entry (`rawSource`), when the entry names no other entry
   of its document — as before, byte for byte;
2. otherwise a document of the same dialect that holds the owner entry and
   every entry it dials through, following the reference from each target
   to the next, in dial order. Each entry is taken from the source document
   as is. Nothing else of the source document goes into the member: no
   other servers, no `inbounds`, `routing`, `dns`, `log`.

References followed: Xray `streamSettings.sockopt.dialerProxy`, sing-box
`detour`. In a sing-box document an entry stays in its own container
(`outbounds` or `endpoints`).

A `freedom` target is carried like any other target. The app does not make
it a relay; `fragment` set through it is applied to the owner's TLS as
before; `noises` are not read by the app at all. The entry is in the member
so that the reference resolves — the member then reads exactly as the same
document reads in the root.

The source document of a node is its `sourceExtended`; for a move from the
root the server's `rawBody` is the same document. When the document is not
available or the target is not found in it, the text stays the node's own
entry (today's behaviour) — the helper never throws and never invents an
entry.

**Not changed.** The parser, `rawSource` of a node, the drop rule for a
missing target, the registry, the contract, the storage form of a member
(`raw` + `dialect` + record fields), the invariant "one member — one node"
(the document holds one owner, so the member still yields one node),
members built from links and INI.

## Risks and edge cases

- **Members already broken on devices are not repaired**: their target is
  not in storage. They read as "Unreadable entry" and are re-added by the
  user. No migration.
- **Places that take the member text**: the member's Source editor and its
  Save, Masquerade and TLS writes into the member source, rename (`tag` of
  the record), copy / share, move of a member out of the folder, backup
  export and import (dedup by body canon), the Debug API serializers. A
  member with a document as its text already exists (a document typed into
  the member editor, a moved server whose text gave no nodes), so each of
  these is checked on the new text, not rebuilt.
- **Dedup inside a folder**: the same node added twice gives the same text
  both times.
- **A reference ring** (`a → b → a`): the walk stops on a repeated tag.
- **A sing-box `detour` to a group** (`selector` / `urltest`): not in scope.
  If the document parse gives such a node and the member cannot carry it,
  the text stays as today and the case goes into the report.
- `noises` being dropped without a warning is a separate topic and is not
  touched here.

## Verification

Unit tests (new file `app/test/subscription/folder_member_dialer_targets_test.dart`,
registry loaded as in `test/parser/engine_test_setup.dart`):

1. For each of the six Xray corpus bodies listed in Diagnosis and for the
   generator's config: paste into a folder → the member has a node; its
   type, chain and emitted body equal those of the node parsed from the
   document; the member text holds the owner and its targets and no other
   outbound, no `inbounds` / `routing` / `dns`.
2. The same for a sing-box config: outbound with `detour` to a sibling
   outbound; a WireGuard endpoint with `detour` to an outbound.
3. Move from the root: an Xray document with a relay → after the move the
   member has the node with the relay; a rule or chain that pointed to the
   root node now points to the member (the existing relink).
4. One-time import by URL gives the same member text as paste.
5. A document with two servers, one of them with a relay: two members, the
   relay is in the text of its owner only.
6. An entry without a reference: the member text equals `rawSource` byte
   for byte (the corpus bodies `wireguard_settings_full`, `no_tag_solo`).
7. After a storage round trip (write, read) the member still has the node.

On the emulator: the generator's config pasted into a folder and moved from
the root shows the server with its name and `WIREGUARD · host:port`, the
server connects.

## Unresolved / follow-up

- `noises` of an Xray `freedom` entry are not read and the node carries no
  warning about it.
