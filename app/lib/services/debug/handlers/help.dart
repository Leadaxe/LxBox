import 'dart:convert';

import '../context.dart';
import '../transport/request.dart';
import '../transport/response.dart';

/// `wait` у вызовов, поднимающих VPN, — описание для JSON-справки.
const _kWaitParam =
    '1..60 seconds: answer when the VPN has connected anew → + {connected:true, waited_ms}; '
    'did not connect → 504 {error:{code:not_connected,message}, state, reason?, waited_ms}, '
    'at once if the start failed or the permission is missing. Without it the answer comes before the VPN is up';

/// `GET /help` — самодокументируемая карта Debug API. Без auth (как `/ping`),
/// чтобы агент мог discover-нуть capability-карту до подсовывания токена.
///
/// Два формата:
/// - `?format=text` (default) — markdown-текст, удобно для LLM-агента
///   читать прямо из ответа.
/// - `?format=json` — структурированный JSON со списком endpoint'ов,
///   их методов, параметров и описаний. Для auto-tooling (генерация
///   MCP-обёртки, OpenAPI-spec'а etc.).
///
/// Содержимое hand-maintained — синхронизировано с реальными handler'ами
/// при добавлении endpoint'а. Не auto-generated через reflection: проще
/// отредактировать строку, чем строить interrop с router'ом.
Future<DebugResponse> helpHandler(DebugRequest req, DebugContext ctx) async {
  final format = req.q('format') ?? 'text';
  if (format == 'json') {
    return JsonResponse(_capabilityJson, pretty: true);
  }
  if (format != 'text') {
    return BytesResponse(
      utf8.encode('format must be text|json, got "$format"\n'),
      status: 400,
      contentType: 'text/plain; charset=utf-8',
    );
  }
  return BytesResponse(
    utf8.encode(_capabilityText),
    contentType: 'text/markdown; charset=utf-8',
  );
}

// ─── Hand-maintained capability map ─────────────────────────────────────
//
// При добавлении / удалении / переименовании endpoint'а — обновить здесь.
// Это **единственный источник правды** о публичной поверхности Debug API
// для LLM-агентов, шпаргалок, и потенциальных wrapper'ов (MCP etc.).

const _capabilityText = '''
=== L×Box Debug API ===

Localhost HTTP server for dev introspection and control. Runs inside the
Flutter app when "Debug API toggle" is enabled in App Settings → Developer.
Binds to 127.0.0.1, default port 9269. Auth: `Authorization: Bearer <token>`
(token is shown in App Settings → Developer; copy it via the UI Copy button).

Access from host: `adb forward tcp:9269 tcp:9269`, then curl 127.0.0.1:9269.

Spec: docs/spec/tasks/031F-debug-api/spec.md

=== Request body ===

A body field the route would not apply → 400 that names it, nothing is written:
an unknown field (the answer lists the allowed ones), also inside nested
objects, a field that does not apply to this record or this request. A GET
answer can be sent back to the PATCH/PUT of the same record: computed fields
(counters, states, timestamps) are ignored, an unchanged read-only field is
accepted, a changed one → 400. Not covered: /backup/import drops unknown keys
inside storage / vpn_settings and lists them in "dropped_keys" /
"vpn_settings_dropped"; a setting whose value is outside its closed list keeps
the current value (or the default) and is listed in "dropped_keys" too; /impair/{tag}/set goes to the core as is.

=== Health ===

GET /ping                           Health-check. No auth. → {"pong":true,"server":"lxbox-debug","uptime_seconds":N}
GET /help[?format=text|json]        This map. No auth. text (default) — markdown; json — structured.

=== State (read-only) ===

GET /state                          HomeState dump (tunnel, groups, nodes_count, last_delay, traffic, busy).
                                      nodes_count — nodes of the selected Direction in the running
                                      core, null while the VPN is off; servers_in_settings — all the
                                      servers in the settings, with the VPN on or off
                                      last_start_error / last_start_error_at — last VPN start/stop
                                      failure reason (after a core-reject guard run: the error the
                                      run ended with); cleared only by a successful start; in-memory
                                      (empty after process restart)
GET /state/subs[?reveal=true]       Subscriptions. URL masked default; reveal=true — full URL
GET /state/rules                    CustomRule[] — sealed: inline | srs | preset (with per-kind fields)
GET /state/storage                  Raw SettingsStorage._cache JSON (for debugging)
GET /state/vpn                      { auto_start, keep_on_exit, allow_bypass, current_session_allow_bypass, background_mode, is_ignoring_battery_optimizations }
GET /state/config_locked            { "locked": bool } — auto-rebuild lock state

=== Device ===

GET /device                         Android version / SDK / model / ABI / app version + build / core version (libbox) / locale / timezone / network type / uptime

=== Config ===

GET /config                         Saved sing-box JSON (raw bytes, no re-encode)
PUT /config                         Overwrite config.json + reload sing-box. Body: raw
                                      sing-box JSON (Map). Sing-box validates on reload —
                                      errors arrive via status events / /logs?source=core.
                                      IMPORTANT: this override is temporary — the next
                                      rebuild-config (or any UI action) wipes it.
                                      To pin it permanently — PUT /settings/config_locked
                                      {"locked": true} before the write.
GET /config/pretty                  Same with indent
GET /config/path                    Absolute on-device file path
GET /config/running                 Running kernel snapshot (409 if none)

=== Pool (round_robin balancer) ===

GET /pool?tag=<autoTag>             Snapshot of a round_robin urltest pool (e.g. tag=vpn-1-auto).
                                      → {"tag","count","shiftedKeys","markedKeys","frozen","frozenSeconds",
                                         "slots":[{slot,tag,delay,alive,quarantined,connections,confirmedFailures}]}.
                                      delay=0 → dead/untested; quarantined → out of rotation (delay stays non-zero).
                                      non-round_robin group → 200 slots:[] (pool is empty, not an error).
                                      tunnel down / command client unavailable → 409 Conflict (NOT empty 200).
                                      Works while the app is backgrounded (tunnel must be up).

=== Impair (test outbound, runtime control) ===

GET  /impair/{tag}                  Status of an impair outbound of the running core, as the core returns it:
                                      {tag,link_params,counters,sublinks,schedule}. Tag URL-encoded.
POST /impair/{tag}/set              Body: a schedule entry without "at" (JSON object: link_params, sublinks or both),
                                      applied now on top of the schedule → status. {"sublinks": false} drops sublinks.
POST /impair/{tag}/schedule         Body: {"entries":[...], "start":""|"now"|"first_use", "repeat":""|"60s"}.
                                      Replaces the schedule; entries:[] stops it and restores the config line → status.
                                      Bad body (start outside the three values too) → 400 before the core. Keys are
                                      checked by the core. Tunnel down → 409; core errors: unknown tag 404,
                                      not impair / bad JSON 400, service not started 409, core without it 501.

=== Logs ===

GET /logs?limit=N&source=app|core&q=substr&level=error,warning,info,debug
                                    AppLog entries (per-source quotas:
                                      app=1000, core=500 in-memory).
                                      limit  — default 200, max 1500
                                      source — filter by source
                                      q      — substring search in message
                                      level  — multi-filter, comma-separated
GET /logs/app                       Alias for /logs?source=app. Same query params.
GET /logs/core                      Alias for /logs?source=core. Same query params.
POST /logs/clear[?source=app|core]  Clear AppLog. No source — everything; otherwise only the given one.

=== Actions (mutating, POST) ===

=== wait=<1..60 seconds> on start-vpn, start-vpn-headless, reconnect, reload-vpn ===
Without it these four answer at once, before the VPN is up. With it the answer comes when the VPN has connected
anew → the usual answer + {"connected":true,"waited_ms":N}. Did not connect → 504
{"error":{"code":"not_connected","message"},"state":"<tunnel state>","reason"?:"<why, if known>","waited_ms":N}.
A failed start and a missing VPN permission answer at once, without waiting for the limit. Not 1..60 → 400.
start-vpn and start-vpn-headless always answer "already_running": true — the VPN was on before the call, nothing was
started and a changed config is not applied (use reload-vpn or reconnect); false — it was not. If a connection was
still in progress: "already_running": false, "already_connecting": true, the call joined it.

POST /action/start-vpn[?wait=N]                Start the tunnel (via Activity, may show consent) → {"ok":true,"already_running":bool}
POST /action/start-vpn-headless[?guard=true][&wait=N]  Start WITHOUT Activity/consent (needs permission already granted)
                                                  → {"started":bool,"needs_consent":bool,"already_running":bool}. For automation/self-test.
                                                  guard=true (feature 478): start through the core-reject GUARD —
                                                  the same state machine the Start button runs, but real starts go
                                                  headless (startVpnHeadless, not Activity/startVPN). Returns
                                                  immediately → {guard:true, started:true, async:true}; read
                                                  phase/outcome via GET /core_reject (409 if a run is already in
                                                  flight). A core refusal that names a node disables it and the
                                                  silent checkConfig loop takes over. No round-limit dialog on
                                                  screen — queue POST /core_reject/prompt?answer=keep before or
                                                  while awaiting.
POST /action/check-config[?timeout_ms=N]       Run Libbox.checkConfig — the same check the guard loops on, once,
                                                  without a tunnel. With a request body: checks THAT JSON text;
                                                  without a body: the CURRENTLY BUILT config on disk (not a fresh
                                                  rebuild). → {config_ok:bool, error, ms, bytes}. error is the
                                                  core's RAW text (what PARSING_PRINCIPLES §9 parses). Waits at most timeout_ms
                                                  (default 10000, capped by the request timeout) → 409.
POST /action/stop-vpn[?wait=N]                 Stop it. The answer comes when the VPN HAS STOPPED (up to 10 s, wait=1..60 changes
                                                  that) → {"ok":true,"already_stopped":bool,"waited_ms":N}: calls that need the VPN off
                                                  (POST /folders/{id}/probe) can follow at once. already_stopped=true — it was off
                                                  before the call. Not in time → 504 {"error":{"code":"not_stopped","message"},"state",
                                                  "waited_ms"}: it may still be stopping.
POST /action/force-stop-vpn                    Hard force-stop (doForceStop): teardown→stopSelf, frees CommandServer
                                                  port 63130 when a normal stop hung. Fire-and-forget.
POST /action/set-transient-timeout?connecting=<ms>&stopping=<ms>  Override transient-timeout thresholds (§140).
                                                  Any param optional (unset unchanged), ≥1 required. E.g. connecting=500
                                                  to arm the timeout fast for on-device force-stop testing.
POST /action/set-core-hang-limit?ms=<ms>      Exact limit for the core to come up on start and on restart, kept
                                                  in a file until ms=0 (ms=0: the formula). Over the
                                                  limit VPN stops with the reason; an abandoned core ends the process.
POST /action/reconnect[?wait=N]                Stop→Start under one busy-wrap (delegates to start if down)
POST /action/reload-vpn[?wait=N]               In-place sing-box reload (no service kill). → {"applied":<bool>}
POST /action/clear-error                       Dismiss the lastError banner
POST /action/reset-network                     Light recovery: closeAllConnections + DNS flush + dialer
                                                  rebind. WITHOUT recreating box/Service/TUN. Spec 031.
                                                  Requires tunnel up. → {"ok":true,"action":"reset-network","native_ok":<bool>}
POST /action/quic-knobs?gso=on|off&ecn=on|off  §341: quic-go env knobs (QUIC_GO_DISABLE_GSO/ECN) via static
                                                  Libbox call. off = force-disable offload/marking, on = library
                                                  auto-detect. Affects NEW QUIC sockets only — follow with
                                                  reload-vpn / reset-network. At least one param.
                                                  native_ok=false per knob = AAR older than §341.
POST /action/urltest?tag=<node>                Single-node URLTest (CommandClient urlTestOutbound)
POST /action/urltest?group=<group>             Group URLTest (CommandClient, requires tunnel)
POST /action/urltest?all=true                  Mass URLTest of all nodes in the active group (concurrency 10)
POST /action/urltest?cancel=1                  Cancel in-flight mass URLTest (epoch-bump)
POST /action/urltest-all                       Group URLTest of every urltest group, sequential (requires tunnel)
POST /action/switch-node?tag=<tag>[&group=<g>] HomeController.switchNode; group → selectInGroup. VPN off: only a
                                                 manual group of a folder or subscription; used on the next start.
POST /action/set-group?group=<tag>             Change the active group
POST /action/rebuild-config                    SubscriptionController.generateConfig + saveParsedConfig
POST /action/refresh-subs[?force=true][&wait=true]  Load the subscriptions whose time has come, force=true — all
                                                 the enabled ones (the disabled too if the app is set to
                                                 update them). Without wait the answer comes BEFORE anything is
                                                 loaded. wait=true (45 s, or 1..60) → after loading and parsing:
                                                 {loaded:[{id,title,last_update_status,last_update_at,nodes_count}],
                                                 changed,failed,skipped}; not in time → 504 still_loading.

POST /action/download-srs?ruleId=<id>          Download all rule sets of a rule or of a preset in the rules, then
                                                 rebuild-config. Not loaded → 502 with the names
POST /action/clear-srs?ruleId=<id>             Delete cached SRS
POST /action/pathmtu[?target=<host|ip>][&limit=<576..9000>]  §725: Path MTU past the tunnel (ICMP, DF; default target 8.8.8.8;
                                                 limit — probe up to it even above the interface MTU). Sync, ≤~25 s.
                                                 → {target,ip,iface,transport,iface_mtu,vpn_running,path_mtu,
                                                    status:ok|unreachable|no_network|below_floor|cancelled|error,
                                                    recommend:{wireguard,masque}|null, probes:[{size,status,rtt_ms}]}
POST /action/toast?msg=<text>&duration=short|long  Android Toast (sanity-check "this is my device")
POST /action/emulate-error?kind=<k>            Demo humanizeError in /logs. kind: socket|timeout|http-401|
                                                  http-404|http-410|http-429|http-503|format|fs|plain|all
POST /action/check-updates                     Force update check (bypass 24h cap + auto_check_updates toggle).
POST /action/preview-empty-state?on=true|false UI-only override: render the empty-state without losing data. Useful for screenshots/demos/UX regression.
                                                  Returns {kind, tag, html_url, published_at, ...}. Mirrors UI
                                                  "Check now" button. Uses primary api.github.com → fallback
                                                  raw.githubusercontent.com/.../docs/latest.json.

=== WARP (register Cloudflare WARP node) ===

POST /warp[?rebuild=true]                      Registers a WARP node (same path as the Get WARP button).
                                                  Private key is generated on-device, registration with Cloudflare.
                                                  Node is added to subscriptions automatically. All body fields optional:
                                                  {"licenseKey":"...",       // null/empty → free WARP
                                                   "endpoint":"IP:port",     // default engage.cloudflareclient.com:2408
                                                   "obfuscate":true,         // QUIC masquerade
                                                   "forceNew":false,         // ignore cache, re-register
                                                   // quicParams only with "obfuscate":true, else 400
                                                   "quicParams":{"sni":"www.google.com","ip":"quic",
                                                                 "ib":"chrome","jc":4,"jmin":40,"jmax":70}}
                                                  ?rebuild=true → regenerate config + reload core.
GET  /warp/servers[?tag=<tag>]                 The lists of Server and Port in the settings of a WARP server:
                                                  {network_ipv6, wireguard:{direct:[{server,recommended?,
                                                  needs_ipv6?,http?}], blocks:[{block,needs_ipv6?,
                                                  zero_trust?}], nat64_list:[{server,nat64,country,
                                                  needs_ipv6}], ports,
                                                  fallback_ports?, nat64_ports}, masque:{…, blocks:[{block,
                                                  http,handshake_detour}], reliable_ports}}. http = the HTTP
                                                  versions the address works over; handshake_detour = it can
                                                  be used with one, handshake_detour_udp_only = only if
                                                  the jump server carries UDP (core 1.15.0-lx.1-rc.19,
                                                  not with "handshake_detour_mode":"h2"). block = send it as "server" and a random
                                                  address of it is set. zero_trust = addresses of
                                                  the Cloudflare Zero Trust client: a usual WARP server
                                                  over MASQUE does not open there, the dice never takes them.
                                                  reliable_ports: the others do not open over HTTP/3 on
                                                  every network. Any other address and port may be set too. NAT64 = the same
                                                  WARP server through a public NAT64 gateway: the exit country becomes the
                                                  country of the gateway, all traffic goes through the gateway, and it
                                                  is reached only over IPv6: from the network (network_ipv6,
                                                  null = unknown) or from
                                                  another WARP server set as "detour". With tag: the lists of this
                                                  server, its server, port, vhttp and http_hint (MASQUE, see PATCH
                                                  /nodes/{tag}), nat64 (gateway or null), ipv6_warning (the
                                                  address needs IPv6, the network has none and there is no
                                                  detour) and detour_hint
                                                  {kind: network|noIpv6|detour|detourNoIpv6, text, warning,
                                                  use_as_detour?}. Set: PATCH /nodes/{tag} {"server","port"}, then
                                                  {"detour": use_as_detour}.
POST /warp/quick                               (HTTP version, address, port and SNI of the server: PATCH
                                                 /nodes/{tag})
                                                 WARP quick start headless (the Auto tab of Get WARP): registrations
                                                  (saved accounts reused), 15 candidates per transport tested one after
                                                  another (transports side by side), first that answers is kept, kept
                                                  nodes go to a NEW folder WARP (WARP 2… if taken; auto-select view).
                                                  Then up to three servers through a NAT64 gateway, exit country
                                                  changed: WireGuard and MASQUE behind the gateway (detour = a direct
                                                  server; not in auto-select, choose by hand) and MASQUE that opens
                                                  through them (handshake_detour) and then goes directly. With them the
                                                  folder is a group chosen by hand whose first choice, the auto node
                                                  "WARP auto", takes the rest. nat64:[{name,added,tag?,gateway?,loc?,
                                                  colo?,delay_ms?,reason?,tried?}]: without them the run is still ready.
                                                  VPN is not started; VPN on → 409, outcome vpn_running. Sync, up to
                                                  ~7 min. Body (all optional):
                                                  {"retry":"awg|masque",     // Try again for one transport, into the
                                                                             // folder of the last run
                                                   "url":"https://1.1.1.1/cdn-cgi/trace","timeout_ms":8000}
                                                  → {ok, running, steps:[{id,label,state,from_cache?,bypassed?,error?,
                                                  diagnosis?,attempt?}], transports:[{name,registered,tested:[{index,
                                                  endpoint,domain,result:answered|silent|error,delay_ms?,message?}],
                                                  kept,kept_tag?,summary}], outcome:ready|partly_ready|no_working_server|
                                                  could_not_register|vpn_running|failed, outcome_text, folder?, bypassed?,
                                                 folder_id?, shown_as_group?, note?}. shown_as_group: Directions see the
                                                 folder as one server with that name, not the servers inside

=== Rules CRUD (custom routing rules, spec 030) ===

GET    /rules                                  alias /state/rules
GET    /rules/{id}                             Single rule
POST   /rules[?rebuild=true]                   Create. Body: CustomRule JSON, kind=inline|srs|preset|json
                                                 Match fields and "outbound" go at the top level:
                                                 {"name":"Ads","domain_suffixes":["ads.example.com"],"outbound":"reject"}
                                                 All match fields (inline, srs): domains, domain_suffixes,
                                                 domain_keywords, domain_regexes, ip_cidrs, ip_is_private, ports,
                                                 port_ranges ("1000:2000"), packages, package_regexes, protocols,
                                                 network ["tcp"|"udp"], network_type ["wifi"|"cellular"|"ethernet"|
                                                 "other"], network_is_expensive, wifi_ssids, wifi_bssids, inbounds,
                                                 source_ip_cidrs, source_ip_is_private, srs_urls. Lists are arrays.
                                                 "body" is only for condition groups and "not": sing-box conditions,
                                                 {"type":"logical","mode":"and"|"or","rules":[...]}, "invert":true on
                                                 any of them, rule sets in "refs":["https://….srs"]. It holds ALL the
                                                 conditions: a match field beside it → 400; "outbound" stays outside.
                                                 "outbound" (and "detour" of a DNS server) = direct-out, block, reject
                                                 (a rule), a Direction, or any name of GET /groups, a chain, a single
                                                 server, a server of a folder. A whole folder or subscription is ONE
                                                 target: its "rule_target" in GET /assistant/overview ("sources"),
                                                 /subs and /folders. null there = it is not one group yet: send its
                                                 "make_group" first; the rule can go in the same batch, under the tag
                                                 of that request.
                                                 update_interval_hours = how often the rule sets are downloaded again
                                                 (0 = never).
                                                 An unknown field, a field of another kind or a rule without
                                                 conditions → 400, nothing is written. The exit of a preset is
                                                 "vars_values": {"outbound": "vpn-1"}; a var with a closed
                                                 list takes only its values, else 400 that lists them.
                                                 (409 for a preset already in the rules: one rule per preset).
                                                 A preset with rule sets to download is added turned off unless
                                                 "enabled" is given: POST /action/download-srs?ruleId=<id>, then
                                                 PATCH {"enabled":true} and rebuild-config.
                                                 kind=srs: {"name":"YouTube","kind":"srs","srs_urls":["https://….srs"],
                                                 "outbound":"vpn-1"}. The files are NOT downloaded with the rule: call
                                                 POST /action/download-srs?ruleId=<id>, then rebuild-config; until then
                                                 the rule is left out of the config ("ready": false).
                                                 kind=json: "json" is the rule text — an object, or an array of
                                                 objects = ONE rule of several parts (they go to route.rules in a
                                                 row). Empty array, non-object element or "refs" in an element → 400.
                                                 A part with "outbound": "@outbound" goes to the rule's Direction: field
                                                 "outbound" of the rule (POST and PATCH; "" = none chosen, the build
                                                 leaves the rule out). "outbound" on a json rule without "@outbound" → 400.
PATCH  /rules/{id}[?rebuild=true]              Partial update (any subset of fields, same checks as POST).
                                                 The GET answer can be sent back: id, num, srs, preset, ready and
                                                 effective_outbound are read-only and ignored; "body" (a rule with
                                                 condition groups) is replaced whole.
                                                 resolve, dns and vars_values are replaced whole: send
                                                 their other keys too. IPv4 only for a rule (inline/srs):
                                                 {"resolve":{"strategy":"ipv4_only"}}
DELETE /rules/{id}[?rebuild=true]              Delete. Rule-set files of the rule go only with rebuild=true
                                                 (the saved config uses them until rebuilt)
POST   /rules/reorder                          Body: {"order":[id1,id2,...]} — all ids required; renumbers the num axis
POST   /rules/move                             Body: {"id":"<uuid>","after":"<uuid>"|null} — §370 mirror of the UI drag:
                                                 rule takes target.num+1, neighbours shift only if that number is taken
                                                 (after:null = start of the user zone). Pinned rules refuse to move.

`?rebuild=true` on any write method → automatically triggers rebuild-config.

A change the core does not accept is not saved: 422 {error:{code:core_refused,
message:<the core's words>}, field?}. Not asked: deleting, switching off,
reordering, loading subscriptions, restoring a backup. Saved all the same, with
a note in the answer: core_error_before (the config was not accepted before the
change either), core_check (the core did not answer in 10 s), core_rejected
(some of the servers added or switched on are refused: they are saved switched
off, {tag, reason} each).

=== Subscriptions CRUD (user servers + subscriptions) ===

GET    /subs[?reveal=true]                     alias /state/subs. reveal=true → unmasked URLs
GET    /subs/{id}[?reveal=true][?warnings=true]  Single entry. reveal=true also returns `raw` for a single
                                                 UserServer (the node's own text, as folder members already do —
                                                 it carries credentials, hence reveal only).
                                                 warnings=true adds origin_kind, source_kind and
                                                 `warnings`: {tag: [{code, severity, path, value, params,
                                                 title_en, text_en}]} — parse warnings per node, pinned English.
                                                 Every node is present; nodes without warnings get [].
                                                 code/path/value/title_en are null for app-local warnings;
                                                 text_en is always there.
POST   /subs[?rebuild=true]                    Create. Body {"input":"<url|URI|WG-conf|JSON-outbounds>"}.
                                                 input runs through the parser pipeline (same as UI paste);
                                                 JSON with multiple outbounds may create several entries.
                                                 A subscription URL that is already added → 409 (the
                                                 message names the existing id). A URL whose first update
                                                 runs past the request budget → 202 with id, `pending`
                                                 and empty tags; the update keeps running.
                                                 Rejected input → 400, nothing created; top-level dropped[]
                                                 lists the parse reasons ({code, path, value, title_en}).
                                                 → 201 {id, kind, tags, nodes_count, last_update_status, problem?}
                                                 (one entry) or {ids, count, tags}. 201 only means the address is
                                                 saved: check nodes_count. problem says why there are no servers;
                                                 nodes_total and nodes_cut: the provider sent more than the app
                                                 took (node budget) and why — tell the person. Same in GET /subs,
                                                 GET /subs/{id} and after a refresh with wait;
                                                 GET /subs/{id} has it too. A rule set (.srs) is not a subscription,
                                                 use POST /rules with srs_url. tags = final
                                                 config tags of the created nodes. An impair outbound keeps its tag as written.
PATCH  /subs/{id}[?rebuild=true][?reveal=true] Update, any subset: {raw,enabled,name,url,tag_prefix,
                                                 update_interval_hours,override_detour,register_detour_servers,
                                                 register_detour_in_auto,use_detour_servers,replace_detour_chain,
                                                 detour_only_missing,on_update_action,import_rules_enabled,identity,tls}.
                                                 The whole body is checked first: a bad field → 400 and
                                                 nothing is changed.
                                                 raw = the node's own text, UserServer only: a string with a
                                                 link, WireGuard .conf, or sing-box / Xray JSON (outbound,
                                                 endpoint, or a document with outbounds/endpoints). Same path
                                                 as Save on the node's Source tab: id, position, enabled,
                                                 override_detour and tls stay; a new tag in raw renames the
                                                 node and links to it (rules, DNS, chains, detours) follow; a
                                                 changed body lifts a core_reject verdict and turns the node
                                                 back on (an explicit enabled in the same body wins). Read it
                                                 with GET /subs/{id}?reveal=true, edit, send back. Empty,
                                                 unparsable, several nodes → 400, refused by the core → 422, the
                                                 old node stays. Another node type (vless → trojan) → 409
                                                 unless "force": true is in the body. A name another own
                                                 server, direction, chain or group has → 409 with a free
                                                 one in "suggested". A folder → 409 (use PATCH
                                                 /folders/{id}/members/{idx}), a subscription → 409. Parts
                                                 of a document other than outbounds/endpoints are not kept:
                                                 the response says "raw_extras_dropped": true.
                                                 raw is in the response only with reveal=true.
                                                 replace (a folder or a subscription) = Directions and rules see one
                                                 group instead of its servers: {"mode":"manual|auto|both","tag":
                                                 "<name>","auto":{mode,url,interval,tolerance,idle_timeout,pool,
                                                 pool_tolerance,sticky_hash,interrupt_exist_connections}}; sent fields
                                                 go over the present ones, null = the servers again. A name taken by a
                                                 Direction, chain or group → 409. The group joins the Directions its
                                                 servers were in. null while rules, route_final or DNS servers use the
                                                 group → 409 with the list; repeat with ?target=<replacement>.
                                                 "lost_detours" = who had the group as detour and now goes without it.
                                                 skip_tailscale_presets (tailscale), allow_local, allow_lan,
                                                 allow_gateway, own_routes (WireGuard, Tailscale) = switches of a
                                                 single server; for a server of a folder — PATCH
                                                 /folders/{id}/members/{idx}. On another protocol → 400.
                                                 url, update_interval_hours, on_update_action,
                                                 import_rules_enabled, identity apply to a subscription
                                                 only; for a server or a folder → 400. url equal to the
                                                 masked one of an answer keeps the stored address.
                                                 How override_detour meets a detour a node already has:
                                                 replace_detour_chain=true — replaces it;
                                                 detour_only_missing=true — such a node keeps its own and
                                                 skips override_detour; both false (default) — phone →
                                                 override_detour → existing detour → node. Setting one to
                                                 true clears the other, both true → 400. In a folder a
                                                 member's own detour gives way only to replace. Read them
                                                 in detour_policy of GET /subs, /folders.
                                                 override_detour = node link {"folder_id"?:"...","tag":"..."}
                                                 (null clears): a folder member or subscription node is
                                                 {folder_id, raw tag}, a standalone server or direction is
                                                 {tag}. A string is read as {tag} (for a folder — as its
                                                 member's raw tag when one matches). Responses carry the same
                                                 shape (null when unset). tag_prefix of a standalone server is
                                                 part of its root address: changing it rewrites links to it.
                                                 tag_prefix of a folder: a member whose new final name is
                                                 taken outside the folder gets a free raw tag (-2, -3…);
                                                 links, rules and DNS servers follow it.
                                                 DELETE of a source clears links to its nodes.
                                                 on_update_action: rebuild|reload|none.
                                                 identity is a tristate: omit = keep, null = Default (global
                                                 identity), object = Custom. The object is a PATCH over the
                                                 snapshot (initialised from globals when switching to Custom):
                                                 {user_agent,send_hwid,hwid,device_os,ver_os,device_model}.
                                                 So {"identity":{"send_hwid":true,"hwid":"<uuid>"}} enables
                                                 HWID for this subscription only, leaving globals untouched.
                                                 update_interval_hours: 0 = as the subscription itself says (24 if
                                                 it says nothing), a number of hours = own interval, -1 = never.
                                                 tls = TLS overrides {fragment,record_fragment,fallback_delay,
                                                 mixed_case_sni}: source level for a subscription or folder,
                                                 node level for a standalone server. A missing key keeps the
                                                 field, null resets it to inherit (node → source → global).
                                                 fallback_delay must be a core duration (500ms, 1s) → else 400.
                                                 Responses carry "tls": all four keys, or {} when nothing is set.
DELETE /subs/{id}[?target=T&rebuild=true]      Remove. Rules, route_final and DNS servers on a single server's
                                                 nodes move to target T (direct-out, enabled Directions,
                                                 vpn-1; other → 400), see "healed". In use and no target →
                                                 409 with the references in "conflicts", nothing deleted
POST   /subs/{id}/refresh[?wait=true]          Load the subscription again (SubscriptionServers only). Without wait
                                                 the answer comes BEFORE it is loaded: a rebuild right after takes the
                                                 previous servers. wait=true (45 s, or 1..60) → after loading and
                                                 parsing: {last_update_status,last_update_at,nodes_count,changed}; not
                                                 loaded → 502, not in time → 504 still_loading. The config is not
                                                 rebuilt: POST /action/rebuild-config, then reload-vpn
POST   /subs/reorder                           Body {"order":[id1,id2,...]} — exactly the current ids

Import rules (per subscription, applied to parsed nodes on the NEXT refresh —
existing nodes are not re-parsed in place). Ordered collection without ids:
addressed by position, like folder members. Indexes shift after DELETE/reorder —
build the next call from the snapshot returned in "rules". Non-subscription
entries → 409.
This is the way to replace a value in the servers of a subscription (its
servers cannot be edited one by one) — fingerprint, SNI, port, any field; in
the app: Servers → subscription → Filters. Example, fingerprint qq → chrome:
POST /subs/{id}/rules {"conditions":[{"path":"tls.utls.fingerprint",
"op":"equals","pattern":"qq"}],"action":"replace",
"target_path":"tls.utls.fingerprint","replacement":"chrome"}, then
POST /subs/{id}/refresh?wait=true, POST /action/rebuild-config, reload-vpn.
The rule stays and works on every update. path — as in the server's sing-box
JSON (GET /config).

GET    /subs/{id}/rules                        List: {import_rules_enabled, rules:[{index,usable,...}]}
POST   /subs/{id}/rules[?index=N]              Create (201). ImportRule shape:
                                                 {conditions:[{path,op,pattern,negate,case_sensitive}],
                                                 match:all|any, action:replace|disable|enable, target_path,
                                                 replacement, replace_mode:set|substitute, substitute, create_missing, enabled}.
                                                 op: contains|equals|matches. index inserts at position
                                                 (default: append). "usable":false = rule parses but will be
                                                 skipped on apply (e.g. Replace without target_path) — allowed.
GET    /subs/{id}/rules/{idx}                  Single rule
PATCH  /subs/{id}/rules/{idx}                  Partial update, same field subset
DELETE /subs/{id}/rules/{idx}                  Remove rule
POST   /subs/{id}/rules/reorder                Body {"order":[old indexes in new order]} — full permutation

`?rebuild=true` on any write → auto rebuild-config. Writes go through
SubscriptionController (fetch-state machine + UI notify), not SettingsStorage directly.

=== Nodes (the emitter's side) ===

GET    /nodes/link?tag=<tag>[?reveal=true]     Export the node as a link — exactly what Copy link puts on the
                                                 clipboard (NodeSpec.toUri()). tag is taken either as it stands
                                                 in the config (with the subscription prefix) or bare; chain hops
                                                 are searched too. uri carries credentials → only with reveal=true
                                                 → {tag, protocol, uri, private_key}. Without reveal →
                                                 {tag, protocol, private_key, error:"reveal required"}.
                                                 Found but not expressible as a link (app-built nodes, groups) →
                                                 {tag, protocol, error:"node has no link form"}, not a 404.
                                                 No such node → 404.
PATCH  /nodes/{tag}[?rebuild=true]              Detour of one node by tag (as in the config or bare, URL-encoded):
                                                 body {"detour": "<tag>" | {folder_id?, tag} | null}. Single server →
                                                 its override_detour; folder member → its own detour (self/cycle →
                                                 400). Subscription node → 409 (detour is per subscription:
                                                 PATCH /subs/{id} override_detour). No node → 404.
                                                 → {ok, tag, entry_id, kind, detour}.
                                                 Or {"handshake_detour": same forms} — one field per
                                                 request. Only for Cloudflare WARP over MASQUE (POST /warp/quick
                                                 makes one): WARP opens through that server or group, then its
                                                 traffic goes directly, and sites see that server's country. The
                                                 value: a server, a Direction or a group of servers; a server of a
                                                 folder or a subscription is {folder_id, tag}. 400 with the reason:
                                                 not WARP MASQUE, HTTP/2, a detour of its own or of its folder, a
                                                 loop, no such server, a chain, a Direction with include_block. A
                                                 Direction where no server fits is saved with a warning: the build
                                                 leaves WARP out. A Direction with include_direct is fine: opened
                                                 while Direct is selected in it, WARP exits in the country of the
                                                 phone; the answer says direct_selected: true with a note (absent =
                                                 not known, the VPN is off). A new choice in a Direction or a group
                                                 acts the next time WARP opens, e.g. after a VPN restart. A subscription node → 409 (copy it first).
                                                 "handshake_detour" inside raw → 400. In input (a new server) it
                                                 and "detour" follow the pasted text: the server they name is
                                                 there → the link is kept, it is not → the link is dropped, the
                                                 answer has links_removed:[{tag, field, target}].
                                                 → {ok, tag, entry_id, kind, handshake_detour, direct_selected?,
                                                 note?, warning?}.
                                                 Or {"warp_profile": true|false|null}, only for WARP over WireGuard:
                                                 true = the official WARP format (core key "profile":"cloudflare",
                                                 core 1.15), WARP connects the way the Cloudflare app does; false =
                                                 off, also when the server JSON has the key; null = the default of
                                                 the app, off now. If WARP does not connect, set false.
                                                 Or {"handshake_detour_warmup": "auto"|true|false}, only for
                                                 WARP over MASQUE: before WARP moves from the handshake detour
                                                 to the direct path, it makes a handshake over that path.
                                                 "auto" (default) = with and without it in turn; true = on
                                                 every connect, try it if the tunnel opens and then goes
                                                 silent; false = never. When WARP is connected through a
                                                 handshake detour but sites do not open, change "sni" to the
                                                 name WARP opens with without the detour. Without a handshake
                                                 detour the key does nothing. /subs and /folders show it next
                                                 to handshake_detour.
                                                 Or {"handshake_detour_mode": "auto"|"h3"|"h2"}, only for
                                                 WARP over MASQUE: how WARP opens through the handshake
                                                 detour. "auto" (default) = first over UDP of that server,
                                                 and if that does not work, through a temporary HTTP/2
                                                 tunnel; "h3" = UDP only, without UDP the server does not
                                                 open; "h2" = the temporary tunnel at once, a server with
                                                 TCP only is enough. Needs core 1.15.0-lx.1-rc.19: an
                                                 older one always uses the temporary tunnel, the answer
                                                 then has a warning. Shown in /subs and /folders.
                                                 Or {"vhttp": "auto"|"h3"|"h2"}, only for WARP over MASQUE: the
                                                 HTTP version. "auto" = HTTP/3 first, HTTP/2 if it does not
                                                 connect; "h3" = only HTTP/3, over UDP; "h2" = only HTTP/2, over
                                                 TCP, try it if UDP is blocked. "h2" → 400 with a handshake
                                                 detour; null = "auto". http_hint {text, use:{server,port}} in
                                                 the answer: the address does not take this version, or the
                                                 port may not; the address is not changed by itself. A block
                                                 of GET /warp/servers as "server" sets a random address of
                                                 it. /subs and /folders
                                                 show the version.
                                                 Or {"server": "<address or block>", "port": N}, or one of them:
                                                 the WARP server this node connects to, both transports; the
                                                 known ones and the NAT64 gateways: GET /warp/servers. The rest
                                                 of its text stays; back = the old address.
                                                 Or {"sni": "<domain>"|null}: the SNI of a WARP over MASQUE
                                                 server; the rest of its text stays. null = the name of the core,
                                                 www.cloudflare.com. Acts the next time WARP opens.
                                                 Or {"direct_via_detour": true|false}, only for Tailscale: true =
                                                 the direct connections between devices also go through the detour
                                                 of the node, its own or of its folder; false (default) = they
                                                 bypass it, and the other devices see the real address of this
                                                 one. The detour server must carry UDP. 400 with the reason: a
                                                 listening port (listen_port, relay_server_port) or a
                                                 wireguard_dialer.detour of its own in the server JSON. Without a
                                                 detour it is saved with a warning and acts when one is set.
                                                 /subs and /folders show it.

=== Assistant (§750 — AI assistant functions for an agent on a computer) ===

GET    /assistant/overview                       {vpn_status, default_route, directions:[{tag,name,exit_count,
                                                 current_exit}], connections:[{id,name,type,enabled,state}],
                                                 sources:[{kind: folder|subscription, title, enabled,
                                                 rule_target, make_group?}]}; rule_target = the name to put
                                                 in "outbound" of a rule, null = send make_group first
GET    /assistant/exits?direction=<tag>[&q=sub]  Exit names of a direction as written (flag, city), q = case-
                                                 insensitive substring → {direction, exits[≤200], total, truncated}
POST   /assistant/check-url                      Body {url, app?}: URL Check to depth http, fresh, as package app;
                                                 waits ≤20 s → {outcome, failed_stage, error, http_status,
                                                 elapsed_ms, route:{direction,exit,direct,blocked}, findings, advice}
POST   /assistant/check-exit                     Body {direction: tag}: GET 1.1.1.1/cdn-cgi/trace through it →
                                                 {outcome, country, ip, exit, error}
GET    /assistant/apps?q=<substr>                Installed apps by label/package → [{package, label}] (≤10)
GET    /assistant/app-route?app=<package>        Static route by saved rules → {app, target, target_name,
                                                 rule_name, conditional}
POST   /assistant/exit                           Body {direction: tag, exit}: select the exit in the running core
                                                 (until restart) → {direction, exit, changed}
POST   /assistant/connection                     Body {id, enabled}: turn a WG/AWG/OpenVPN/OpenConnect/Tailscale
                                                 connection on/off (id from overview), rebuild, reload; turning on
                                                 with the tunnel down starts it headless → {status:"applied",
                                                 summary, changed, reload_pending?, vpn_started?, needs_consent?}
Errors of the app: not_found → 404, invalid_argument → 400, vpn_off|busy|locked|source_off → 409,
other → 500; the code is the first word of error.message. App routing changes go through POST /rules.

=== Directions CRUD (routing directions) ===

GET    /directions                               List directions (storage shape, snake_case) + read-only facts:
                                                 (POST, and PATCH of node_filter, also answer servers_match = how
                                                 many servers fit by the present settings, before a build, and
                                                 warning with the reason when none does)
                                                 exit_count, exits (tags, up to 50; up to 1000 for one
                                                 direction) and exits_from: core = the running core, config =
                                                 the last built config (VPN off); null = not known: the
                                                 direction is off or no config yet. config_stale: the settings
                                                 are newer, POST /action/rebuild-config brings the list up to
                                                 date. auto_selected: true = its auto node is selected now,
                                                 false = another exit; absent = VPN off or not known yet
GET    /directions/{tag}                         Single direction (tag = the direction's outbound tag,
                                                 e.g. vpn-1 or a custom one)
POST   /directions[?rebuild=true]                Create. Body optional: {"label":"...","tag":"..."} plus any
                                                 PATCH field below. No tag → first free vpn-N; a custom tag is
                                                 accepted as-is. There is NO cap on the number of directions.
                                                 Rejected tags → 409 with the machine reason in the message:
                                                 empty | reserved (direct-out/block/dns-out/…) | duplicate |
                                                 auto_twin (collides with an existing "<tag>-auto" twin).
PATCH  /directions/{tag}[?rebuild=true]          Partial update: {label,enabled,include_direct,include_block,prefer_block,
                                                 node_filter,node_filter_invert,default_filter,include,
                                                 interrupt_exist_connections,auto,detour}.
                                                 include = tags of OTHER directions offered as options inside
                                                 this one; only targets declared ABOVE in the list are emitted
                                                 (order is set by /directions/reorder).
                                                 auto is MERGED into current urltest options (nested balancer
                                                 merges too); "auto":null disables the urltest twin.
                                                 tag is immutable; vpn-1 cannot be disabled (409).
                                                 node_filter/default_filter are validated as regex (400 on bad).
                                                 detour:true allows picking the direction as a server/folder/
                                                 subscription detour target (gear direction). The direction stays
                                                 a valid rule target (route_final / custom-rule outbound);
                                                 include_block is allowed alongside detour.
                                                 prefer_block:true — with include_direct and include_block
                                                 both on, the direction starts with block until a server is
                                                 chosen (no auto, default_filter matched nothing); without it
                                                 it starts with direct. Set by itself on a new direction;
                                                 older ones do not have it.
                                                 vpn-1 may be a detour direction too; a detour
                                                 save that would leave vpn-1 without servers is
                                                 refused with 409 by PATCH /nodes/{tag}, PATCH
                                                 /subs/{id}, PATCH /folders/{id}/members/{idx} and
                                                 POST/PATCH /chains.
                                                 Toggling detour RENAMES the direction: the reserved gear
                                                 prefix is added to / stripped from the stored label
                                                 (like detour-server tag marks) — responses carry the
                                                 normalized label, which may differ from what was sent.
DELETE /directions/{tag}[?target=T][?rebuild=true]
                                                 Remove. vpn-1 is not deletable (409). Rules (outbound and
                                                 outbound-type preset variables), route_final and DNS servers
                                                 (template outbound variables, body.detour) that name the
                                                 direction or its <tag>-auto switch to one target T (default
                                                 vpn-1; any rule target except the direction itself and its
                                                 -auto, else 400). Detour references reset to None; chain
                                                 positions, auto group members and other directions' include
                                                 entries are removed.
POST   /directions/reorder[?rebuild=true]        Body {"order":["vpn-1",...]} — exactly the current tags.
                                                 Direction order = emit order in the config.

Disabling a direction (enabled:false) degrades rule references to vpn-1 and
resets detour references to None; clearing detour (detour:false) resets
detour references to None. Setting detour:true heals nothing — the direction
stays a rule target. Re-enabling / re-flagging does NOT restore healed
references (same semantics as the UI toggle). Deleting a direction ALSO
strips its tag from the include[] of every other direction; disabling does
not (include survives a disable, the builder just degrades the emitted
group). Every mutation response carries
"healed": {"rules": N, "detours": M, "includes": K, "chain_positions": C,
"dns_servers": D} — how many references were reset. dns_servers counts
DNS servers that named the direction — an outbound-type variable of a
template server, body.detour of a user server: the value degrades to vpn-1
(disable/delete), like a rule target.

=== Snapshots (the whole state under a name, and the way back) ===

GET    /snapshots                                {snapshots:[{name,saved_at,workspace,vpn_up,size_bytes}]}
POST   /snapshots                                Body {"name":"..."}: remember settings, sources, rules, rule sets,
                                                 the built config, the selected servers, VPN on or off → 201.
                                                 Name taken → 409.
POST   /snapshots/{name}/restore                 Put it all back. The app is not restarted, its open screens close,
                                                 a running VPN restarts the core once. Edits made after the snapshot
                                                 are lost. → {ok,restored,vpn_up,"vpn_error"?}: with vpn_error the
                                                 settings are back, the VPN is not. The snapshot stays.
DELETE /snapshots/{name}                         Delete it. ai_step, ai_start and ai_last belong to the AI chat → 409.

=== Workspaces (named copies of all settings) ===

GET    /workspaces                               {current, workspaces:[{name,current,saved_at,size_bytes}]}
POST   /workspaces                               Body {"name":"..."}: copy the current settings, subscriptions and
                                                 rule sets under a new name → 201. The current workspace stays the
                                                 same. Name taken → 409. Make a copy before large changes.
PATCH  /workspaces/{name}                        Body {"name":"new"}: rename. Name taken → 409.
DELETE /workspaces/{name}                        Delete the copy. The current one → 409.
Switching to another workspace is done by the user on the home screen.

=== Mixins CRUD (user inserts into the final config, spec 704) ===

GET    /mixins                                   List mixins in apply order
GET    /mixins/{id}                              Single mixin
POST   /mixins[?rebuild=true]                    Create → 201, appended last. Body {"target":"...","op":"...",
                                                 "value":<json>,"name"?:"...","enabled"?:true}. op =
                                                 append|prepend|before|after|set|merge|remove; remove takes
                                                 value true (whole node) or ["key","a.b"]. A path syntax error
                                                 or an unknown op → 400; a target without matches is accepted
                                                 (the build reports it).
PATCH  /mixins/{id}[?rebuild=true]               Partial update: {name,enabled,target,op,value}; id immutable.
DELETE /mixins/{id}[?rebuild=true]               Remove.
POST   /mixins/reorder[?rebuild=true]            Body {"order":[id,...]} — exactly the current ids.
GET    /mixins/{id}/preview                      What the edit form shows: {matches, issue, fragment:
                                                 {parent_path, rows:[{marker,text,value}]}} — the mixin applied
                                                 to the last built config before mixins plus the mixins above
                                                 it. 409 if nothing was built in this session.

Path language: segments joined by "."; name[N] — list element; name[f=v,g.h=w]
— list elements where every condition holds (number/bool/case-sensitive
string; a list field means "contains"); empty path = the root. Mixins run in
list order as the last build step; a failing mixin (no match, wrong target
type, duplicate tag) is a fatal build issue "Mixin "<name>": <target>: <reason>".

=== Chains CRUD (hop chains — third source kind, SPEC 110) ===

A chain is a ROUTE ("client → hop 1 → hop 2 → … → target"), not a choice
between routes: it lives next to subscriptions and servers as a source, and
for the rest of the app it looks like a NODE (own tag, picked up by direction
filters, emitted as one outbound of type "chain"). Stored as `kind: chain`
records at the tail of `sources[]`; ORDER IS NORMATIVE — a chain may reference
only chains declared ABOVE it, which is what rules out cycles.

GET    /groups                                   Auto groups in the root of the server list (a group picks one of its
                                                 members by itself): [{tag, enabled, group_type, members, strategy}].
                                                 A folder or a subscription replaced with a group is here too, with
                                                 "replaces": {folder_id, kind, name, mode}: ready to use as a target.
                                                 To get an auto group of a whole folder, replace it: PATCH /subs/{id}
                                                 {"replace":{"mode":"auto"}}. PATCH and DELETE of it here → 409.
GET    /groups/{tag}                             One group (404 if unknown)
POST   /groups[?rebuild=true]                    Create → 201. All optional: {tag, enabled, members, strategy}; no
                                                 tag → group-N. members = [{"type":"node","tag":"<server, chain or
                                                 group>"}, {"type":"node","folder_id":"<folder or subscription id>",
                                                 "tag":"<raw tag there>"}, {"type":"direction","tag":"vpn-1"},
                                                 {"type":"folder"|"subscription","folder_id":"<id>","filter"?:
                                                 "<regex>","invert"?:true}]; a string = a root name. strategy = {mode:
                                                 fastest|balancer|hold|failover, url, interval, tolerance,
                                                 idle_timeout, pool, pool_tolerance, sticky_hash,
                                                 interrupt_exist_connections}; new groups are failover (order of
                                                 members = priority). No such member or a loop → 400; taken tag → 409.
                                                 All servers of a source that is already one group: "note" in the
                                                 answer names the ready one; use it instead of a second group.
PATCH  /groups/{tag}[?rebuild=true]              Same fields. members is replaced whole, strategy fields go over the
                                                 present ones. tag renames; rules, detours and chains follow.
DELETE /groups/{tag}[?target=T&rebuild=true]     Remove; rules, route_final and DNS servers on it move to target T
                                                 (default vpn-1), detours through it are cleared, see "healed".
                                                 A group inside a folder: PATCH /folders/{id}/members/{idx} "group".

GET    /chains                                   List chains in storage order: tag, enabled + source_chain.schema.json canon
GET    /chains/{tag}                             Single chain (404 if unknown)
POST   /chains[?rebuild=true]                    Create → 201. Body optional: {"tag":"..."} plus
                                                 any PATCH field below. No tag → first free chain-N. The tag is
                                                 checked against BOTH chains and directions (two outbounds with
                                                 one tag → the core rejects the whole config): rejected → 409
                                                 with the machine reason: empty | reserved | duplicate |
                                                 auto_twin. A body without hops creates an EMPTY chain (same as
                                                 the UI: the record exists, the route is not filled in yet).
PATCH  /chains/{tag}[?rebuild=true]              Partial update: {tag,enabled,hops,rewrite,folder_id}.
                                                 folder_id = move into that folder; null or "" = to the root list.
                                                 tag renames the chain in place (same slot in
                                                 the source list) and rewrites references to the old tag in the
                                                 same write: other chains' positions, rule outbounds and preset
                                                 outbound vars, route_final, detours, DNS detour / vars.outbound.
                                                 Empty or taken tag (chain, direction, config node) → 400
                                                 tagEmpty / tagTaken, or 409 with the storage reason when the
                                                 chain has no positions yet. Response carries the new tag.
                                                 hops = positions IN PACKET ORDER: [0] is the first hop from the
                                                 client, the last one is what the target sees. NOT "who through
                                                 whom" — detour's arrow points the other way.
                                                 Each position is a node link {"folder_id"?:"...","tag":"..."}:
                                                 a folder member or subscription node (and a subscription
                                                 group) is {folder_id: <folder/subscription id>, tag: <raw tag,
                                                 before the prefix>}; a standalone server, direction, direct-out
                                                 or another chain is {tag} with no folder_id. A plain string is
                                                 read as {tag}. The build resolves links to final tags; a
                                                 position that does not resolve drops the whole chain.
                                                 idle_timeout, strip_evasion, strip: removed (core >=
                                                 1.14.4-lx.37-rc.2 rejects them; the filters are
                                                 lx.detour.strip) — not read, not stored.
                                                 rewrite = JSON merge-patch (RFC 7396) per outbound type, kept
                                                 verbatim (a null inside DELETES a key — no "empty cleanup").
DELETE /chains/{tag}[?target=T&rebuild=true]     Remove. Rules, route_final and DNS servers on the chain move to
                                                 target T (default vpn-1; direct-out, enabled Directions, vpn-1;
                                                 other → 400), "healed.target" names it.
                                                 Positions of OTHER chains pointing at the removed tag
                                                 are NOT cleaned up (dropping a position makes it a DIFFERENT
                                                 route) — the build degrades such a chain as a whole
                                                 ("chain_hop_missing"). The response lists them in
                                                 "dangling_refs":[tag,...].
GET    /chains/{tag}/probe[?url=&timeout_ms=]    Layer-by-layer probe: what EACH hop of the route costs.

Layer probe measures PREFIXES, not hops: position i is unreachable except
through i-1, so a hop's price is always a subtraction of two neighbouring
measurements, never a measurement of its own. Layer k is addressed by the tag
the CORE registers for it — `<chain>#<k>` (protocol/chain, `hopTag`) — the
same scheme the desktop launcher uses (`config.ChainLayerTag`), so a probe
reads the same on both apps.

Needs a RUNNING VPN (409 otherwise): those `#k` tags exist only in the running
core, and chain positions reference tags of the BUILT config, so there is no
way to raise a probe-only session for a chain the way single nodes do.
Positions come from the built config, not from storage — the core runs what
was built, and a chain edited without a rebuild is a different route.
Sequential by construction; worst case positions × timeout_ms, so lower
timeout_ms on long chains to stay inside the 30s request timeout. Defaults for
url/timeout_ms are the global ping_options — the same budget as the node test.
Response: {layers:[{pos, tag, probe_tag, cumulative_ms?, delta_ms?, error?,
not_reached?}]}. cumulative_ms is the whole path up to that hop; delta_ms is
what that hop added (absent when it cannot be computed: first layer, or a
broken neighbour — a zero would read as "this hop is free"). The first layer
that fails carries the CORE's own text, and every layer behind it is
not_reached: the packet does not get there, so measuring them would spend the
budget proving what is already known. 409 also when the chain is not in the
built config at all (disabled, degraded at build time, never built).

Writes go through the SAME validation gate as the edit form (`sing-box check`
does NOT catch chain start-up errors — a config with tls.utls stripped off a
reality node passes `check` and dies on `run`, and the core then rejects the
WHOLE config). A blocking finding → 400 carrying its machine code:
tooFewHops (<2 positions) | emptyHop | duplicateHop | selfReference |
nestedNotFirst (a nested chain is only legal at position 0) |
forwardChainReference (referencing a chain declared below) |
tagEmpty | tagTaken. Non-blocking findings (a position that is no longer
among the targets, a first hop with its own detour) do NOT block the write — same line the
form draws.

=== Folders CRUD (server folders) ===

A folder is a /subs entry (kind=FolderServers) — folder meta (name/enabled/
tag_prefix/detour policy) is edited via PATCH /subs/{id}. Members are addressed
by POSITIONAL index (no per-member id): indexes shift after remove/ungroup/
reorder — every write response returns a fresh folder snapshot, use it for
follow-up calls. Member raw carries credentials → hidden unless ?reveal=true.

GET    /folders[?reveal=true]                  List folder entries + members
POST   /folders[?rebuild=true]                 Create empty folder. Body {"name":"..."} → 201
GET    /folders/{id}[?reveal=true]             Single folder + members
POST   /folders/{id}/copy[?rebuild=true]       Copy a folder with its servers, as Duplicate in the app. Body
                                               optional {"name":"...","tag_prefix":"..."}: by default both get
                                               "#2". The copy is the next row, DISABLED (PATCH /subs/{id}
                                               {"enabled":true}); links inside the folder lead to the copy.
                                               → 201 the new folder + from
DELETE /folders/{id}[?keep_servers=true&target=T&rebuild=true]
                                               Delete. keep_servers=true → members become standalone
                                                 single servers in place of the folder (default false);
                                                 auto nodes are deleted either way. Rules, route_final and
                                                 DNS servers on deleted servers move to target T, as in
                                                 DELETE /subs/{id}, see "healed"
POST   /folders/{id}/members[?rebuild=true]    Add members. Body: exactly one of
                                                 {"input":"<uri|WG-ini|JSON>", "name_fallback"?:"..."} (paste)
                                                 or {"url":"..."} (one-shot snapshot: fetch → static members,
                                                 URL is not stored, no auto-update). A list from a file: send its
                                                 text as "input"
PATCH  /folders/{id}/members/{idx}[?rebuild=true]
                                               Subset {raw,enabled,detour,tls} and the switches of a server
                                                 (allow_lan and others, as in PATCH /subs/{id}). An auto node
                                                 takes {tag, group:{members:[{tag}] | members_rule:{include,
                                                 exclude}, strategy, default, pool_badge}}: members are servers
                                                 of this folder, strategy as in /groups. The whole body is checked
                                                 first: any refusal → nothing is changed.
                                                 raw = one node, checked as in PATCH /subs/{id}: empty,
                                                 unparsable, several nodes → 400, refused by the core → 422;
                                                 another node type → 409 unless "force": true is in the
                                                 body; a taken name → 409 with "suggested";
                                                 "raw_extras_dropped" the same. raw for an auto node
                                                 → 409 always: change the group with "group";
                                                 tls = node-level TLS overrides of the member, same shape and
                                                 rules as PATCH /subs/{id} tls;
                                                 detour = personal member detour as a node link
                                                 {"folder_id"?:"...","tag":"..."} (null clears). A plain string
                                                 is read as a sibling member's raw tag when one matches, else as
                                                 a root {tag}. A detour whose target is unavailable at build
                                                 is removed: the node stays and goes direct, marked
                                                 with the detour_unavailable warning.
DELETE /folders/{id}/members/{idx}[?target=T&rebuild=true]
                                               Remove member; target and "healed" as in DELETE /folders/{id}
POST   /folders/{id}/members/reorder[?rebuild=true]
                                               Body {"order":[old indexes in new order]} — full permutation
POST   /folders/{id}/members/{idx}/ungroup[?rebuild=true]
                                               Member → standalone single server right after the folder
                                                 (personal detour becomes its override_detour); 409 for an
                                                 auto node
POST   /folders/{id}/members/{idx}/move[?rebuild=true]
                                               Body {"to":"<folder id>"} — move member to another folder
POST   /folders/{id}/move-server[?rebuild=true]
                                               Body {"server_id":"<subs entry id>"} — move a standalone
                                                 single server INTO the folder (splits 1:1 by nodes; its
                                                 personal override detour moves onto the members)
POST   /folders/{id}/probe                     Headless "Test servers" run; results in the response.
                                                 Body optional {"url":"...","timeout_ms":N} (defaults =
                                                 global ping_options). Per-member statuses: ok|failed|broken|
                                                 invalid|not_in_config|pending (+delay_ms on ok).
                                                 With VPN running, disabled members are not in the live
                                                 config → not_in_config. Synchronous: worst-case
                                                 ~members/6 × timeout_ms; lower timeout_ms for big folders
                                                 to fit the 30s request timeout.

=== Core-rejected nodes (auto-disable guard) ===

When the core refuses a config naming a node, the app disables that node,
records the reason next to it and re-checks silently until the config is
clean. One Start does TWO real core starts (signal + final); between them
runs the silent check loop. Everything the guard does is observable here —
no screen needed.

GET  /core_reject                              Guard state of the current (or last) run:
                                                 {phase, round, round_limit, disabled:[{tag,reason}],
                                                 outcome, error}. phase: idle|signal_start|checking|
                                                 awaiting_prompt|final_start|done. outcome (null until a
                                                 run finished): started_clean|started_with_disabled|
                                                 failed|stopped_by_user. disabled = nodes this RUN
                                                 turned off, in the order the core named them.
GET  /core_reject/nodes                        Every verdict standing in STORAGE (survives a process
                                                 restart, unlike the run state above):
                                                 [{source, tag, reason}]. source = the subscription /
                                                 folder / server name the node belongs to.
GET  /core_reject/banner                       "N disabled" banner: {visible, count, nodes:[{tag,reason}]}.
                                                 Raised only on outcome=started_with_disabled — the VPN
                                                 came up, but not with the set the user asked for.
POST /core_reject/banner/dismiss               Close the banner (idempotent). Verdicts stay — the message
                                                 was dismissed, not the decision. → {ok, action, visible,
                                                 count, nodes}
GET  /core_reject/prompt                       Round-limit dialog: {pending, count, limit}. count is the
                                                 number in the dialog text (the round LIMIT, not the
                                                 disabled tally).
POST /core_reject/prompt?answer=stop|keep      Answer it in place of the user (body {"answer":"..."} also
                                                 works). keep = drop the limit until this Start ends — may be
                                                 sent BEFORE the dialog is pending (queued for the next ask);
                                                 stop = end the run, VPN stays down, disabled nodes stay
                                                 disabled. → {answered:true, answer} (keep early → queued:true).
                                                 409 for stop when nothing is pending.
POST /core_reject/cancel                       Cancel the running guard — the same as tapping the
                                                 button while it says "Checking servers…". The current
                                                 round finishes, the next one does not start; outcome
                                                 = stopped_by_user (VPN stays down, disabled nodes stay
                                                 disabled). → {cancelled:true, phase, round}. 409 when
                                                 no run is in flight.
POST /core_reject/reset                        Reset in-memory run state (phase→idle, round→0).
                                                 Stored verdicts and the banner are NOT cleared.
                                                 → {ok:true, action:"core-reject-reset"}.
                                                 409 if a run is in flight.
POST /core_reject/enable?tag=<tag>             Re-enable a node by its core tag (same as the banner
                                                 button): the verdict is wiped, the node is checked
                                                 again. → {enabled, tag}; 404 when no node carries
                                                 that tag.
GET  /core_reject/notifications[?tag=<tag>]    What the node row and card will render, WITHOUT a
                                                 screenshot: [{code, severity, params, title_en,
                                                 text_en}] for that node. Texts come from the contract
                                                 registry and are pinned English (a machine surface must
                                                 not depend on the device locale). No tag → a map
                                                 {tag: [...]} of every node that has stored warnings.
                                                 404 when the given tag has none.

=== Wi-Fi history (saved networks for routing rule editor) ===

GET    /wifi_history                           list [{ssid, bssid, last_seen}]
POST   /wifi_history                           upsert. body {"ssid": "...", "bssid": "..."}
DELETE /wifi_history                           remove specific. body {"ssid": "...", "bssid": "..."}
DELETE /wifi_history/all                       clear all

Cap 50 entries (LRU evict by last_seen). BSSID is normalized to lower-case.

=== Files (read-only) ===

GET /files/srs/list                            Cached SRS files: [{rule_id, size, mtime}]
GET /files/srs?ruleId=<id>                     Binary SRS dump (octet-stream)
GET /files/local?name=<n>                      Whitelisted internal-storage files (cache.db, stderr.log,
                                               CrashReport-lxbox.log[.old] — Go panics of the core). `/files/external` — legacy alias.
GET /files/crash/list                          Archived core crash reports: [{name, size, mtime}], newest first
GET /files/crash?name=<n>                      Body of an archived crash report
GET /files/oom/list                            Core OOM snapshots: [{name, size, mtime, memory_usage, ...}], newest first
GET /files/oom?name=<n>[&file=<f>]             File of an OOM snapshot; default metadata.json,
                                               &file=heap.pb|allocs.pb|goroutine.pb|go.log|configuration.json

=== Traffic Profiler (system-wide) ===

System-wide (inclusive observer — Live tab in Statistics):
POST   /profiler/live/start                    startGlobalRecording — subscribes to core connections +
                                                 DNS streams. Idempotent. It does not stop by itself: call
                                                 /profiler/live/stop when the check is over.
POST   /profiler/live/stop                     stopGlobalRecording. Idempotent.
GET    /profiler/live/state                    {recording, started_at, buffer_count, unattributed_count, banner_active}.
GET    /profiler/live?seconds=60               Snapshot of the global rolling buffer for the window (default 60s).
                                                 Returns {window_seconds, count, events:[...]}.
GET    /profiler/live/stream                   SSE — all system-wide events live (DNS resolves +
                                                 TCP/UDP open/close across all packages).
GET    /profiler/live/unattributed             Recent unattributed ring (DNS-fail without owner / TCP without
                                                 process attribution). Used for banner detection.

=== Nudges feed (§356/§357) ===

GET  /nudges/state                            Raw nudges_state.json (read/arrived/baseline/active) + app_version + total_active_seconds.
POST /nudges/reset                            Wipe read/arrived/baseline/cache — feed starts over. ?keep_active=false also zeroes the activity counter.
POST /nudges/preview                          Body = ONE feed-format message object → opens the L×Box chat with it at once, ALL gates bypassed.
                                                 ?dry=true (default) — not marked as read; ?dry=false — marked. Requires UI process (409 otherwise).

=== Usage statistics ===

GET  /usage/state                             Switches, has_id (never the ID itself), next attempt, last server code and result.
POST /usage/send                              Check and send now without the random delay; other conditions apply. ?skip_wait=true also lifts the next-attempt time.

=== Tailscale network ===

GET  /tailscale?tag=T                          What the Network tab of a Tailscale node shows: backend_state, health, self, exit_node, devices:
                                                 {name,dns_name,ips,os,online,path,endpoint,derp_region,last_handshake,last_seen}. 409 VPN off.
POST /tailscale/ping?tag=T&peer=P[&seconds=5]  Tailscale ping of a device (id, name, MagicDNS name or IP; 1..20 s) → answers:[{latency_ms,
                                                 direct,via_detour?,endpoint,relay}|{error}]; via_detour = the direct connection goes through the
                                                 detour of the node; empty = no answer. Changes nothing.

=== Taildrop (§707) ===

Names of files and devices, clipboard text and links are hidden unless ?reveal=true.
409 — VPN off, node not running in the core, Taildrop off for the node (core text); 404 — no such Tailscale node.
GET  /taildrop                                 Per Tailscale node of the config: tag, allow (node body), disable_taildrop (built config),
                                                 backend_state, can_share_files, autosave, commands (node record; null for a subscription node),
                                                 autosave_supported, inbox_files, receiving, self_id. Works with VPN off.
GET  /taildrop/peers?tag=T                     Devices: id (stable), os, online, can_receive_files, sharee; name with reveal.
GET  /taildrop/inbox?tag=T                     Received files {index,size,sha256,age_s,sender_id} + receiving {index,size,received_bytes,progress}.
POST /taildrop/send                            {tag,peer,name,content_base64} | {tag,peer,text} (note) | {tag,peer,commands:[...]} (service file).
                                                 peer = stable ID, device name, MagicDNS name or IP. Waits up to 60 s: 200 sent, 202 in_progress, 409 core error.
POST /taildrop/inbox/save                      {tag,index|name} → Downloads (Android 10+); name in Downloads with reveal.
POST /taildrop/inbox/delete                    {tag,index|name}
POST /taildrop/inbox/cancel                    {tag,index} — index into receiving.
PUT  /taildrop/settings[?rebuild=true]         {tag,autosave?,commands?,allow?}. autosave / commands = enabled (default true); stored inverted as
                                                 disable_taildrop_autosave / disable_taildrop_commands (own server or folder member), apply at once;
                                                 allow writes the node body,
                                                 applies after ?rebuild=true + POST /action/reload-vpn.
GET  /taildrop/service-files                   Service-file counters since process start: received, executed{clipboard,open_url},
                                                 skipped_no_permission, expired, invalid, unknown_kind, skipped_scheme, no_handler,
                                                 last{kind,at,sha256} (value with reveal).

=== Diagnostics screen (the same tests; a failed test is 200 with "error") ===

GET  /diagnostics/targets                      Ready-made addresses: url_checks, stun_servers, network_quality_configs,
                                                 speed_test_servers, speed_test_streams, path_mtu_target
POST /diagnostics/url-check                    Body {url, app?, depth?, fresh?, udp?, headers?, exit?, max_bytes?}: how one
                                                 address
                                                 goes through the running core → {ok, failed_at, findings, stages:[{id,parent,
                                                 kind,subject,result,ms,error,attrs}], reply:{status,headers,body}}.
                                                 depth: full (default) | connect | route (which rule and exit, no
                                                 connection) | dns (which DNS server answered and what). app = package
                                                 whose traffic it imitates; url may be host:port or IP:port; udp = the route
                                                 of UDP (calls, games), depth route or dns only; fresh = past the DNS cache; exit = a node or
                                                 group tag instead of the rules: depth full only, WITHOUT app and
                                                 fresh, else 400. 409 VPN off
POST /diagnostics/route                        Body {url, app?, udp?}: where it would go and by which rule, the site is not
                                                 opened → {outcome: ok|failed|vpn_off, dns, rule {index: place in the core
                                                 config, not in GET /rules; text, action, final: no rule matched}, route
                                                 {direction, exit, direct, blocked}, path, rule_set: the set that matched,
                                                 rule_sets: all sets that hold it, findings}. Asks DNS as an app does. Take it
                                                 for the rule, set, server or DNS address; url-check with depth route — for the
                                                 stages of the connection test
POST /diagnostics/stun                         Body {server?, exit?}: UDP and NAT type → {external_addr, latency_ms,
                                                 nat_mapping, nat_filtering, verdict: open|restricted|symmetric|unknown,
                                                 stages}. exit absent = by the rules. ≤30 s. 409 VPN off
POST /diagnostics/network-quality              Body {config?, exit?}: speed and latency under load (RPM), ~20 s, spends tens
                                                 of MB of traffic. 409 VPN off
POST /diagnostics/speed-test                   Body {server?, streams?: 1..10, upload?}: → {ping_ms, download_mbps, upload_mbps,
                                                 exit}. ≤2 min, spends up to hundreds of MB. Works without the VPN too
                                                 Path MTU: POST /action/pathmtu
GET  /diagnostics/time[?server=host]           Phone clock against exact time → {offset_ms (minus = the clock is behind), within_limit
                                                 (under 30 s), source: ntp|https, advice}. Asks time.cloudflare.com, time.google.com,
                                                 pool.ntp.org, then the sites of Cloudflare, Google and Yandex
POST /diagnostics/keys                         Body {kind: wireguard|uuid, private_key?}: new keys, not in the settings → {private_key,
                                                 public_key} | {uuid}; with private_key → its public_key. In the AI chat a new key
                                                 is a label: put it into the answer as it is, the person sees the real key;
                                                 there it stays in the conversation until the person deletes it
POST /diagnostics/rule-sets                    Body {target}: which rule sets hold a domain or an IP → matches:[{rule_set, matched_by:
                                                 domain|ip, conditional (the set also asks for a port, app…), rules}], not_checked.
                                                 A domain is also checked by its addresses: the core's DNS is asked, VPN off —
                                                 the phone's, for FakeIP — Cloudflare
POST /diagnostics/dns                          Body {name, types?, server?, system?}: answers of the phone's network past the VPN (system), of the
                                                 core (core) and of server (https://, tls://, IP; Cloudflare by default) side by side.
                                                 verdict: same|different (normal for big sites)|suspicious (see signs)|incomplete.
                                                 VPN on: system is asked only with system:true (else not_asked) —
                                                 the operator will see the name of the site
POST /diagnostics/whois                        Body {target}: owner, registrar, dates of a domain; owner, network, country of an IP.
                                                 The name or IP goes to its registry (server in the answer)
POST /diagnostics/exits                        Body {url, direction?, exits?, limit?: 1..100 (20), wait?: 1..60 s (25), direct?}: opens the
                                                 address directly and through each server; the choice of servers does not change →
                                                 {direct, results:[{exit, outcome, failed_stage, http_status, elapsed_ms}], summary,
                                                 not_checked}. http_status 403, 407, 429, 451 (the site refused) and 5xx (site error)
                                                 count as summary.refused, not as opened. A few KB per server.
                                                 VPN on: direct is tried only with direct:true (else not_asked) —
                                                 the operator will see the name of the site

=== Connections, build problems, catalog ===

GET  /connections[?q=<substr>][&limit=N]       Live connections of the core, newest first: {id, app, domain, destination,
                                                 network, rule, chain (exit first), up, down, started_at}. q searches
                                                 domain, destination, app, rule and chain; limit 1..500, default 100
POST /connections/close                        Body {"id": "..."} or {"all": true}
POST /nodes/{tag}/copy[?rebuild=true]          Copy a server, as Duplicate in the app; no link with a key needed.
                                                 Body optional {"name":"..."}: no name → "X #2"; taken → 409.
                                                 The copy is the next row, DISABLED: turn it on with PATCH
                                                 /subs/{id} or /folders/{id}/members/{idx} {"enabled":true}. A
                                                 subscription node is copied as a single server. → 201 {tag,
                                                 entry_id, member? (index in the folder), kind, enabled:false}.
                                                 A copy of a WireGuard server works at the same time as the
                                                 original only if the provider allows two sessions of one key
GET  /nodes/status?tag=T                       WireGuard/AWG node in the core: state (never_built|building|up|asleep|torn_down|
                                                 down|disabled), idle_s, peers:[{endpoint, last_handshake_s_ago (null = none
                                                 this session: the server does not answer), rx, tx, session_rx, session_tx}]
                                                 A WARP MASQUE node (type masque-client) answers {type, state (connecting|up|down|asleep),
                                                 transport (h3|h2|h1), connected_s_ago, last_error, last_error_s_ago, http3_error (why
                                                 HTTP/3 gave way to HTTP/2), http3_error_s_ago, handshake_detour (the server it was
                                                 opened through), handshake_detour_udp (ok|failed), handshake_detour_tunnel (the
                                                 temporary HTTP/2 tunnel: failed|open|ok), handshake_detour_moved (true = on the direct
                                                 line), handshake_detour_failure (helper = that server does not connect | no_udp = it
                                                 carries no UDP, set "handshake_detour_mode" to "auto" | server_no_http2 = the WARP
                                                 address opens only through a server with UDP | server_no_http3 = pick another WARP
                                                 address | handshake = WARP did not open the tunnel | direct_line = the network passes
                                                 no UDP to WARP), handshake_detour_stage (udp|tunnel|moving, while it opens; with auto
                                                 udp > moving > tunnel > moving, up to 12 s). These five need core 1.15.0-lx.1-rc.19};
                                                 null = none. Errors
                                                 stay after a success: with state up, last_error is a past one
POST /nodes/test[?direction=D][&source=S][&protocol=vless,trojan][&name=*mask*][&fastest=N][&wait=25]
                                                 Test servers, wait for the end and get a short table. No filters — every
                                                 server of the running VPN. direction (tag or name), source (subscription or
                                                 folder: id or name) and name (mask, * = anything, case does not matter) can be
                                                 repeated; protocol takes a list. Any value of one filter, all filters together.
                                                 fastest=N — show the N fastest (all matching ones are tested); 50 by default.
                                                 → {complete, summary:{total,answered,no_answer,not_measured},
                                                 delays_ms:{tag: ms, fastest first}, no_answer:[…], not_measured:[…]} (up to 20
                                                 names in each list, summary counts all). Not done in wait seconds (1..60) —
                                                 complete=false with what is measured. 409: the VPN is off, or a test is
                                                 already running (it is not interrupted). Changes no setting and
                                                 chooses no server; Auto may still switch by its own checks
GET  /build                                    What the last config build left out and why: nodes (by config tag), sources
                                                 (by source id), chains, rules and DNS servers with a missing target,
                                                 directions without nodes, template. built=false — no build since start
GET  /catalog/vars[?q=][&reveal=true]                        Variables of VPN Settings: name, type, default, value, options, title, tooltip
GET  /catalog/presets[?q=]                     Rule presets: preset_id, title, description, default_enabled (on a new install in the current region), default_regions, locked, vars
GET  /catalog/dns_servers[?q=]                 Ready-made DNS servers: tag, description, default_enabled, vars
GET|POST /subs/{id}/nodes[?rebuild=true]       Nodes of a subscription {node, protocol, enabled, off_reason?}. POST {"enabled": bool,
                                                 "nodes"?: [names]} — without nodes all of them. off_reason of a
                                                 node that is off: off_by_default (Tailscale, OpenConnect or a
                                                 server behind one: a subscription brings them off), core_rejected,
                                                 switched_off (by the user or an import rule)
POST /action/clear-dns-cache                   Drop cached DNS answers of the running core; connections stay. 409 VPN off

=== Diagnostics ===

GET /diag/dump                                 Full JSON pack from DumpBuilder.build (config + vars + subs + log + stderr + exit_info + logcat).
GET /diag/exit-info                            ApplicationExitInfo (up to 16 system exits, with process, pid, self-exit summary); empty array on API <30.
GET /diag/logcat?count=N&level=L               Logcat tail of our process (N=50..5000, default 1000; level=V|D|I|W|E|F, default E).
GET /diag/stderr                               filesDir/stderr.log content (Go panic stacktrace from libbox).
GET /diag/applog?prev=true|false|all           AppLog entries; `prev` filters by fromPreviousSession (default `all`).
GET /diag/pprof?profile=P&query=Q            pprof snapshot via libbox PProfServer (tunnel must be up). P=goroutine|profile|heap|allocs|block|mutex|threadcreate (default goroutine). query=raw pprof query w/o `?` (e.g. gc=1, debug=1, seconds=20); default per profile (goroutine→debug=2, profile→seconds=10, heap→gc=1). Only goroutine?debug=* → text/plain; rest → .pb (go tool pprof). heap inuse_space: go tool pprof -inuse_space heap.pb.

=== Settings (scoped writes) ===

PUT    /settings/route_final                   body {"outbound":"..."}
GET|PUT /settings/node_sort                    body {"mode":"defaultOrder|latencyAsc|nameAsc|manual|", "order"?:["tag",...]};
                                                 another mode → 400
GET /settings/enabled_groups                   Old list, not used by the build. PUT → 409: use PATCH /directions/{tag}
                                                 {"enabled": true|false}
GET|PUT /settings/vpn_mode                     body partial {mode,proxy_protocol,proxy_port,proxy_listen,proxy_auth,proxy_user,proxy_pass,
                                                 system_proxy_enabled} (?rebuild); the names of the answer (proxy_auth_enabled,
                                                 proxy_username, proxy_password) are accepted too;
                                                 mode: vpn|proxy|vpn_proxy, else 400
GET|PUT /settings/ping_options                 URLTest defaults. PUT replaces the whole object: {url?,timeout_ms?,concurrency?,presets?,groups?}
                                                 (groups = per-group overrides map)
GET|PUT|DELETE /settings/ping_options/groups/{tag}  Per-group URLTest override. PUT body {url?,timeout_ms?} (≥1 required); DELETE clears
GET /settings/mtu                              Packet size (MTU) everywhere the app sets it: {tun, nodes:[{node,type,mtu,
                                                 source_id,member?,editable}]}. tun — the VPN interface of the phone, one
                                                 for all traffic; a node (wireguard, masque) has its own, mtu null = not
                                                 set, the core chooses. Other types have no MTU
PUT /settings/mtu[?rebuild=true]               body {"tun":1280..65535} or {"node":"<tag>","mtu":576..9000}. Sites that
                                                 hang through one WireGuard/WARP node: lower the mtu of that node, not
                                                 tun; POST /action/pathmtu gives the sizes (recommend). Works after
                                                 rebuild-config and reload-vpn. A node of a subscription → 409
GET|PUT /settings/tun_apps                     Per-app tunnel list. body {"mode":"off|allow|deny","packages":["pkg",...]} (config-significant, ?rebuild)
PUT    /settings/vars/{key}                    body {"value":"..."}; blocklist: debug_token/debug_enabled/debug_port
                                                 A template var with a closed list takes only its values, else 400
                                                 that lists them (tun_stack: go|system; gvisor and mixed are saved as go)
DELETE /settings/vars/{key}                    Delete var
GET    /settings/dns_options/servers           DNS servers in order: {servers:[{tag,index,kind,enabled,record,used_by:[{kind,name}],
                                                 turn_off_needs_target}]}
GET    /settings/dns_options/servers/{tag}     One DNS server. URL-encode the tag in the path: "Home tailnet-dns" →
                                                 /settings/dns_options/servers/Home%20tailnet-dns
POST   /settings/dns_options/servers           Add one, at the END or after "after":"<tag>"|null (null = first): {"kind":"user","tag":"my-dns","body":{"type":"udp","server":"1.1.1.1"}}
                                                 or {"kind":"template","tag"} from GET /catalog/dns_servers. Tag taken → 409. Reply: index
PATCH  /settings/dns_options/servers/{tag}[?target=T]  Change one, only the fields sent: {enabled, description,
                                                 body (by key, null removes the key), vars (the same), tag (kind
                                                 user; references follow)}. The other servers are not touched
DELETE /settings/dns_options/servers/{tag}[?target=T]  Remove one. A server in use (dns_final,
                                                 dns_default_domain_resolver, DNS rules, rules, groups, domain_resolver
                                                 of servers and nodes, mixins) needs target, the tag that takes the
                                                 references over; without it 409 with "conflicts" and nothing changes.
                                                 The same for "enabled": false. Reply: moved {target, refs}
POST   /settings/dns_options/servers/move      {"tag","after":"<tag>"|null} — null puts it first
GET    /settings/dns_options/rules             DNS rules in order: {rules:[{key,index,kind,name,enabled,record}]}
GET    /settings/dns_options/rules/{key}       One DNS rule. The key comes from the content, not from the place, and
                                                 stays when the rule is moved or turned off; a new name or body gives
                                                 a new key (in the reply), so put all edits of a rule in one PATCH.
                                                 A name or a preset ref works too if only one rule has it, else 409.
                                                 Rules with the same content: r-…-1of2, r-…-2of2
POST   /settings/dns_options/rules             Add one, FIRST or after "after":"<key>" (rules are checked from the top): {"kind":"user","name","body":{"domain_suffix":[".corp"],"server":"<tag>"}}
                                                 A server or rule set of a preset has its full name in a
                                                 rule, "<preset_id>:<tag>" (ru-direct:yandex_doh). A short name
                                                 of one preset becomes full (see the reply), an unknown one or
                                                 one of several presets → 400. A server that is off is accepted,
                                                 the reply has "note"
PATCH  /settings/dns_options/rules/{key}       Change one, only the fields sent: {name, enabled, body (by key)}
DELETE /settings/dns_options/rules/{key}       Remove one
POST   /settings/dns_options/rules/move        {"rule":"<key>","after":"<key>"|null}. Rules of presets move as one group
                                                 A server or a rule of a preset cannot be deleted or turned off here:
                                                 400 with the exact PATCH /rules/{id} that does it. All the calls
                                                 above take ?rebuild=true
PUT    /settings/dns_options/servers           body {"servers":[{"kind":"user|preset|template","tag"?:"...","ref"?:"<preset_id>:<tag>","enabled":bool,"body"?:{...}}]}
                                                 DELETES every server not in the body (reply: removed); for
                                                 one server use PATCH/POST/DELETE.
                                                 storage records only; kind "inline" or no "kind" → 400;
                                                 kind=template: "vars" with a closed list take only its
                                                 values, else 400 that lists them
PUT    /settings/dns_options/rules             body {"rules":[{"kind":"user|preset|srs|template","name"?,"ref"?,"enabled","body"?}]}
                                                 DELETES every rule not in the body (reply: removed); for
                                                 one rule use PATCH/POST/DELETE.
                                                 storage records only; kind "inline", "presetId" or a JSON string → 400
PUT    /settings/config_locked                 toggle auto-rebuild lock. body {"locked":true|false}.
                                                 true → SubscriptionController.generateConfig returns null
                                                 silently, the custom config from PUT /config is not overwritten
                                                 by UI actions. Default false (normal flow).
GET    /settings/core_logs_enabled              current state of forwarding sing-box logs into /logs/core.
                                                 → {"enabled": bool}
PUT    /settings/core_logs_enabled              body {"enabled":true|false}. Default false. Takes effect
                                                 ONLY on a process restart — Libbox.setup is one-shot. Stop/
                                                 start VPN does NOT help (the service is recreated, the Application
                                                 stays alive). Force-stop the app + relaunch, or use the UI button
                                                 "Quit & reopen app" in App Settings → Diagnostics or
                                                 Debug screen → Log tab.
GET|PUT /settings/core_logs_verbose             §345: pass TRACE/DEBUG core lines through (default false —
                                                 they are dropped for volume). body {"enabled":bool}. Applies
                                                 IMMEDIATELY (no restarts); no effect while core_logs_enabled
                                                 is off. Very chatty — enable, reproduce, grab /logs/core, disable.
GET|PUT /settings/app                           App settings, any subset, applied at once: {auto_start: VPN on boot,
                                                 notification_stop, notification_restart, notification_send: buttons of
                                                 the VPN notification, memory_limit: auto|200|384|512|768 (MB, the
                                                 core), theme: system|light|dark}.
GET|PUT /settings/vpn/allow_bypass              VpnService.Builder.allowBypass(). body {"enabled":bool}.
                                                 Effect at next establish() — reload VPN.
GET|PUT /settings/vpn/allow_tailscale_ssh       may a Tailscale server run its SSH server (ssh_server.enabled) on this
                                                 device; off by default, applies after a VPN restart. Not in backups,
                                                 snapshots or workspaces. body {"enabled":bool}.
GET|PUT /settings/vpn/keep_on_exit              keep VPN running when app closed. body {"enabled":bool}.
GET|PUT /settings/vpn/background_mode           foreground-service tunnel sleep mode.
                                                 body {"mode":"never|lazy|always"} = when the tunnel sleeps.
                                                 never (default) — it never sleeps, the VPN always works;
                                                 lazy — pause in deep Doze; always — pause on every screen-off.
                                                 Effect at next VPN connect.
POST   /settings/rebuild-config                Alias /action/rebuild-config

=== Backup ===

GET  /backup/export?include=storage,vpn_settings  Pure-data snapshot for restore (no diag noise). `include` optional; default — both parts.
                                                 `storage` carries `storage_version`. `from=v0_bak` — `storage` from lxbox_settings.json.v0.bak
                                                 (the 2.23.2-form state at migration; importable by 2.23.2); 404 when there is no copy.
POST /backup/import?merge=false&rebuild=false  Accepts the same shape export returns (body {storage?, vpn_settings?}).
                                                 Meant for a WHOLE export. merge=false (default) replaces everything: a
                                                 record sent with a part of its fields loses the rest (prefix, interval,
                                                 HWID, replace…). merge=true only adds what is missing: a subscription or
                                                 server whose id is already here stays as it is. To change one record use
                                                 its PATCH. Nothing in the body (no storage and no vpn_settings, or an
                                                 empty storage) → 400, nothing changes. `rebuild=true` — auto-rebuild config after restore.
                                                 A `storage` block without `storage_version` (2.23.2 form) is migrated first:
                                                 `applied.migrated: true` + `applied.migration` {info, warnings}.

=== Errors ===

All error responses: {"error": {"code": "...", "message": "..."}}. A rejected POST /subs (400)
also carries a top-level "dropped": [...] next to "error" — the parse reasons.
HTTP status codes: 400 BadRequest, 401 Unauthorized (no/wrong token), 403 Forbidden (Host check),
404 NotFound, 409 Conflict (state precondition fail), 500 Internal.

=== Quick Examples ===

# Setup
adb forward tcp:9269 tcp:9269
TOKEN=<your-token-from-app-settings>

# Health (no auth)
curl http://127.0.0.1:9269/ping

# State snapshot
curl -H "Authorization: Bearer \$TOKEN" http://127.0.0.1:9269/state | jq '.tunnel, .groups, .nodes_count'

# Connect
curl -H "Authorization: Bearer \$TOKEN" -X POST http://127.0.0.1:9269/action/start-vpn

# URLTest on ✨auto (emoji gets URL-encoded)
TAG=\$(python3 -c "import urllib.parse; print(urllib.parse.quote('✨auto'))")
curl -H "Authorization: Bearer \$TOKEN" -X POST "http://127.0.0.1:9269/action/urltest?group=\$TAG"

# Create an inline rule + rebuild config
curl -H "Authorization: Bearer \$TOKEN" -H "Content-Type: application/json" \\
  -d '{"name":"Block ads","kind":"inline","domain_suffixes":["ads.example.com"],"outbound":"reject"}' \\
  http://127.0.0.1:9269/rules?rebuild=true

# Logs with a filter
curl -H "Authorization: Bearer \$TOKEN" 'http://127.0.0.1:9269/logs?level=error,warning&q=fetch&limit=20'

=== Notes ===

- emoji in URL path (✨auto etc.) — must be URL-encoded. curl does not do it for you.
- Subscription URLs masked default (`scheme://host/***`); ?reveal=true for full.
- /rules CRUD accepts snake_case (domain_suffixes, ip_cidrs, preset_id, vars_values,
  dns: {enabled, server_tag, force_ipv4, block_https, fixed_ips}) and returns
  snake_case. block_https (§755) answers HTTPS/SVCB queries for the rule's
  domains empty (no ECH); ignored when the rule has no domain condition.
- /rules resolve option (inline/srs): resolve: {only, strategy, server_tag,
  disable_cache, disable_optimistic_cache, rewrite_ttl, timeout, client_subnet}.
  only=false emits a non-terminal resolve rule BEFORE the route rule; only=true
  emits resolve without routing (fall-through). "resolve": null clears it.
  strategy is the rule's IP version: ipv4_only / ipv6_only also answer DNS
  queries for the other IP version empty. dns.force_ipv4 (older form) is read
  as strategy ipv4_only; GET returns it as resolve.strategy.
- All timestamps are ISO-8601 UTC.
- Token stays stable until you Regenerate it in the UI — stable for curl sessions.
''';

/// Запись справки о вызове; `null` — его там нет. `{…}` в пути записи — любое
/// одно звено, точное совпадение важнее.
Map<String, Object>? helpOf(String method, String path) {
  final want = path.split('/');
  Map<String, Object>? found;
  for (final Map<String, Object> e in _capabilityJson['endpoints'] as List) {
    if (!'${e['method']}'.split('|').contains(method)) continue;
    if (e['path'] == path) return e;
    final parts = '${e['path']}'.split('/');
    if (parts.length == want.length &&
        parts.indexed.every((p) => p.$2.startsWith('{') || p.$2 == want[p.$1])) {
      found ??= e;
    }
  }
  return found;
}

/// Параметры вызова, названные в справке.
Set<String> helpParamsOf(String method, String path) => {
      ...?(helpOf(method, path)?['params'] as Map<String, String>?)?.keys,
    };

const Map<String, dynamic> _capabilityJson = {
  'server': 'lxbox-debug',
  'docs': {
    'spec': 'docs/spec/tasks/031F-debug-api/spec.md',
  },
  'auth': {
    'header': 'Authorization: Bearer <token>',
    'token_source': 'App Settings → Developer (Copy button)',
    'no_auth_paths': ['/ping', '/help'],
  },
  'transport': {
    'bind': '127.0.0.1',
    'default_port': 9269,
    'host_check': 'Host header must be 127.0.0.1 or localhost (DNS-rebind defense)',
  },
  'endpoints': [
    // Health
    {'method': 'GET', 'path': '/ping', 'auth': false, 'description': 'Health-check', 'response': '{"pong":true,"server":"lxbox-debug","uptime_seconds":N}'},
    {'method': 'GET', 'path': '/help', 'auth': false, 'description': 'This capability map', 'params': {'format': 'text|json (default text)'}},
    // State
    {'method': 'GET', 'path': '/state', 'description': 'HomeState dump (tunnel, groups, nodes, traffic). nodes_count: the selected Direction in the running core, null while the VPN is off; servers_in_settings: all the servers in the settings. With the app in the background the group selection is pulled from the core at request time. last_start_error/last_start_error_at — last VPN start/stop failure reason (after a core-reject guard run: the error the run ended with); cleared only by a successful start; in-memory (empty after process restart)'},
    {'method': 'GET', 'path': '/state/subs', 'params': {'reveal': 'true|false (default false → URLs masked)'}, 'description': 'Subscriptions list'},
    {'method': 'GET', 'path': '/state/rules', 'description': 'CustomRule[] sealed (inline|srs|preset)'},
    {'method': 'GET', 'path': '/state/storage', 'description': 'Raw SettingsStorage._cache JSON'},
    {'method': 'GET', 'path': '/state/vpn', 'description': 'auto_start, keep_on_exit, allow_bypass, current_session_allow_bypass, background_mode, is_ignoring_battery_optimizations'},
    {'method': 'GET', 'path': '/state/config_locked', 'description': '{locked: bool} — auto-rebuild lock state'},
    // Device
    {'method': 'GET', 'path': '/device', 'description': 'Android version, model, ABI, app version, network, uptime'},
    // Config
    {'method': 'GET', 'path': '/config', 'description': 'Saved sing-box JSON (raw)'},
    {'method': 'PUT', 'path': '/config', 'body': 'raw sing-box JSON (Map)', 'description': 'Overwrite config.json + reload sing-box. Temporary unless /settings/config_locked=true.'},
    {'method': 'GET', 'path': '/config/pretty', 'description': 'Indent-formatted'},
    {'method': 'GET', 'path': '/config/path', 'description': 'On-device file path'},
    {'method': 'GET', 'path': '/config/running', 'description': 'Config of the running kernel (SPEC 036); 409 when unavailable'},
    // Pool (§208)
    {'method': 'GET', 'path': '/pool', 'params': {'tag': '<autoTag> (e.g. vpn-1-auto)'}, 'description': 'Snapshot of a round_robin urltest pool → {tag,count,shiftedKeys,markedKeys,frozen,frozenSeconds,slots:[{slot,tag,delay,alive,quarantined,connections,confirmedFailures}]}. Non-round_robin group → slots:[]; tunnel down → 409'},
    // Impair (§762)
    {'method': 'GET', 'path': '/impair/{tag}', 'description': 'Status of an impair outbound of the running core, as is → {tag,link_params,counters,sublinks,schedule}. Tunnel down → 409; unknown tag 404; not impair 400'},
    {'method': 'POST', 'path': '/impair/{tag}/set', 'body': 'schedule entry without at: {link_params?, sublinks?}', 'description': 'Change the line or sublinks now, on top of the schedule → status. Keys checked by the core (400 on reject)'},
    {'method': 'POST', 'path': '/impair/{tag}/schedule', 'body': '{entries:[...], start?: ""|now|first_use, repeat?: ""|60s}', 'description': 'Replace the schedule → status; entries:[] stops it and restores the config line. Bad body / start → 400; core without it → 501'},
    // Logs
    {'method': 'GET', 'path': '/logs', 'params': {'limit': 'N (default 200)', 'source': 'app|core', 'q': 'substring search', 'level': 'comma-separated: error,warning,info,debug'}, 'description': 'AppLog entries'},
    {'method': 'GET', 'path': '/logs/app', 'description': 'Alias for /logs?source=app (same params)'},
    {'method': 'GET', 'path': '/logs/core', 'description': 'Alias for /logs?source=core (same params)'},
    {'method': 'POST', 'path': '/logs/clear', 'description': 'Clear AppLog'},
    // Actions
    {'method': 'POST', 'path': '/action/start-vpn', 'params': {'wait': _kWaitParam}, 'description': 'Start tunnel (via Activity, may show consent) → already_running: true if the VPN was on before the call: nothing started, a changed config is not applied'},
    {'method': 'POST', 'path': '/action/start-vpn-headless', 'params': {'guard': 'true|false (default false)', 'wait': _kWaitParam}, 'description': 'Start without Activity/consent (needs permission granted) → {started,needs_consent,already_running}. guard=true (feature 478): start through the core-reject guard asynchronously with headless real starts → {guard:true, started:true, async:true}; read phase/outcome via GET /core_reject (409 if already running). Queue POST /core_reject/prompt?answer=keep before or while awaiting the round-limit dialog.'},
    {'method': 'POST', 'path': '/action/check-config', 'params': {'timeout_ms': 'N (default 10000, capped by the request timeout)'}, 'body': 'optional raw sing-box config JSON (checks this text; omit → built config on disk)', 'description': 'Run Libbox.checkConfig — the same check the guard loops on, once, without a tunnel → {config_ok, error, ms, bytes}. error is the core RAW text (what PARSING_PRINCIPLES §9 parses). 409 on timeout.'},
    {'method': 'POST', 'path': '/action/stop-vpn', 'params': {'wait': '1..60 seconds (default 10): the limit'}, 'description': 'Stop tunnel; answers when it has stopped → {already_stopped, waited_ms}; not in time → 504 not_stopped'},
    {'method': 'POST', 'path': '/action/reconnect', 'params': {'wait': _kWaitParam}, 'description': 'Stop→Start under one busy-wrap (start if down)'},
    {'method': 'POST', 'path': '/action/reload-vpn', 'params': {'wait': _kWaitParam}, 'description': 'In-place sing-box reload (no service kill) → {applied}'},
    {'method': 'POST', 'path': '/action/clear-error', 'description': 'Dismiss lastError banner'},
    {'method': 'POST', 'path': '/action/force-stop-vpn', 'description': 'Hard force-stop (doForceStop path): teardown→stopSelf, frees CommandServer port 63130. fire-and-forget.'},
    {'method': 'POST', 'path': '/action/set-core-hang-limit', 'params': {'ms': 'ms, 0 = formula'}, 'description': 'Exact limit (ms) for the core to come up on start and on restart, kept until ms=0; over it VPN stops with the reason.'},
    {'method': 'POST', 'path': '/action/set-transient-timeout', 'params': {'connecting': 'ms (optional)', 'stopping': 'ms (optional)'}, 'description': 'Override transient-timeout thresholds (ms) for on-device force-stop test. At least one param.'},
    {'method': 'POST', 'path': '/action/reset-network', 'description': 'Light recovery: closeAll + DNS flush + dialer rebind (spec 031). Requires tunnel up.'},
    {'method': 'POST', 'path': '/action/quic-knobs', 'params': {'gso': 'on|off (optional)', 'ecn': 'on|off (optional)'}, 'description': '§341: quic-go env knobs (GSO/ECN) via static Libbox call; affects new QUIC sockets, follow with reload-vpn/reset-network. At least one param.'},
    {'method': 'POST', 'path': '/action/urltest', 'params': {'tag': 'node tag (single)', 'group': 'group tag (group urltest, URL-encode emoji)', 'all': 'true (mass urltest)', 'cancel': '1 (abort in-flight mass urltest)'}, 'description': 'URLTest dispatch by query: one of tag/group/all/cancel'},
    {'method': 'POST', 'path': '/action/urltest-all', 'description': 'Group URLTest of every urltest group, sequential, fire-and-forget (requires tunnel) → {ok,action,groups}'},
    {'method': 'POST', 'path': '/action/switch-node', 'params': {'tag': 'node tag', 'group': 'optional selector tag (e.g. a nested direction); default = home group'}, 'description': 'Selector switch via HomeController'},
    {'method': 'POST', 'path': '/action/set-group', 'params': {'group': 'group tag'}, 'description': 'Change active group'},
    {'method': 'POST', 'path': '/action/rebuild-config', 'description': 'Regenerate sing-box config'},
    {'method': 'POST', 'path': '/action/refresh-subs', 'params': {'force': 'true|false: all the enabled ones (the disabled too if the app is set to update them), not only those whose time has come', 'wait': 'true (45 s) or 1..60 seconds'}, 'description': 'Load the subscriptions. Without wait the answer comes BEFORE anything is loaded; with wait — after loading and parsing: {loaded:[{id,title,last_update_status,last_update_at,nodes_count}],changed,failed,skipped}; not in time → 504 still_loading.'},
    {'method': 'POST', 'path': '/action/download-srs', 'params': {'ruleId': 'id'}, 'description': 'Download the files of all srs_urls of a rule, or all rule sets of a preset in the rules; needed after a rule of kind srs or a preset with rule sets is created or its srs_urls change, then rebuild-config. Not loaded → 502 with the names of the sets.'},
    {'method': 'POST', 'path': '/action/clear-srs', 'params': {'ruleId': 'id'}, 'description': 'Clear cached SRS'},
    {'method': 'POST', 'path': '/action/toast', 'params': {'msg': 'text', 'duration': 'short|long'}, 'description': 'Android toast (sanity-check)'},
    {'method': 'POST', 'path': '/action/emulate-error', 'params': {'kind': 'socket|timeout|http-401|http-404|http-410|http-429|http-503|format|fs|plain|all'}, 'description': 'Demo humanizeError in /logs'},
    {'method': 'POST', 'path': '/action/check-updates', 'description': 'Force update check (bypass cap + toggle); returns {kind,tag,html_url,...}'},
    {'method': 'POST', 'path': '/action/pathmtu', 'params': {'target': 'host or IP (default 8.8.8.8)', 'limit': '576..9000: search ceiling, sizes above the interface MTU are probed too (default: the interface MTU)'}, 'description': '§725: Path MTU past the tunnel (ICMP echo with DF on the physical network, binary search up to the interface MTU or limit). Sync, up to ~25 s → {target,ip,iface,transport,iface_mtu,vpn_running,path_mtu,status:ok|unreachable|no_network|below_floor|cancelled|error,recommend:{wireguard,masque}|null,probes:[{size,status,rtt_ms}]}'},
    // WARP
    {'method': 'POST', 'path': '/warp', 'params': {'rebuild': 'true|false'}, 'body': '{licenseKey?, endpoint?, obfuscate?, forceNew?, quicParams?:{sni,ip,ib,jc,jmin,jmax}}', 'description': 'Register Cloudflare WARP node (same path as Get WARP wizard). All fields optional. obfuscate=true → QUIC masquerade via quicParams. ?rebuild=true regenerates config.'},
    {'method': 'GET', 'path': '/warp/servers', 'params': {'tag': 'tag of a WARP server'}, 'description': 'Servers, NAT64 gateways and ports a WARP server may use → {network_ipv6, wireguard:{direct,blocks,nat64_list,ports,fallback_ports?,nat64_ports}, masque:{…}}; with tag: the lists of that server, its server, port, nat64 and detour_hint {kind,text,warning,use_as_detour?}. block = send it as server, a random address of it is set; zero_trust = addresses of the Cloudflare Zero Trust client. masque also has http and handshake_detour in direct and blocks, and reliable_ports (the others do not open over HTTP/3 on every network); http = the HTTP versions the address works over. Any other address and port may be set too. NAT64 changes the exit country and needs IPv6 from the network or from a WARP server in detour'},
    {'method': 'GET', 'path': '/warp/last-attempt', 'description': 'Last WARP registration attempt → {attempt:{started_at,network_type,ok,final_host,final_mode,split_used,bypassed,attempts:[{host,mode,address,http_status,ok,stages:[{stage:DNS|TCP|TLS|HTTP|Response,ms,error?}]}]}|null}'},
    {'method': 'POST', 'path': '/warp/quick', 'body': '{retry?:awg|masque, url?, timeout_ms?}', 'description': 'WARP quick start headless: registrations (cache first), 15 candidates per transport tested in order, kept nodes into a new folder WARP (WARP 2… if taken; auto-select), plus up to three servers through a NAT64 gateway with another exit country (nat64:[…]); retry adds to the last run\'s folder. VPN not started; VPN on → 409. Sync up to ~7 min → {ok,steps,transports:[{name,tested,kept,summary}],outcome,outcome_text,folder?,bypassed?}'},
    // Rules
    {'method': 'GET', 'path': '/rules', 'description': 'Alias /state/rules'},
    {'method': 'GET', 'path': '/rules/{id}', 'description': 'Single rule'},
    {'method': 'POST', 'path': '/rules', 'params': {'rebuild': 'true|false'}, 'body': '{"name":"...","kind"?:"inline|srs|preset|json","domain_suffixes"?:["..."],"srs_urls"?:["https://….srs"],"outbound"?:"vpn-1"}', 'description': 'Create → 201. kind srs: "srs_urls" is the list of rule-set links; the files are not downloaded with the rule — then POST /action/download-srs?ruleId=<id> and POST /action/rebuild-config, until then the rule is not in the config. kind preset with rule sets to download is added turned off unless "enabled" is given: download-srs, then PATCH {"enabled":true} and rebuild-config. Match fields and "outbound" go at the top level; "body" only for condition groups (and/or) and inverted conditions, sing-box form: {"type":"logical","mode":"and","rules":[{"refs":["https://….srs"]},{"domain_suffix":["example.com"],"invert":true}]}. update_interval_hours = refresh of the rule sets. An unknown field, a field of another kind or a rule without conditions → 400, nothing is written.'},
    {'method': 'PATCH', 'path': '/rules/{id}', 'params': {'rebuild': 'true|false'}, 'body': 'Partial CustomRule', 'description': 'Update, same checks as POST. The GET answer can be sent back: read-only fields are ignored, "body" (condition groups) is replaced whole.'},
    {'method': 'DELETE', 'path': '/rules/{id}', 'params': {'rebuild': 'true|false'}, 'description': 'Delete'},
    {'method': 'POST', 'path': '/rules/reorder', 'body': '{"order":[id,...]}', 'description': 'Reorder (all ids required). Renumbers the num axis so the order survives a reload.'},
    {'method': 'POST', 'path': '/rules/move', 'body': '{"id":"<uuid>","after":"<uuid>"|null}', 'description': '§370 — move one rule along the num axis; mirrors the UI drag (lazy neighbour shift, pinned rules refuse).'},
    // Subscriptions CRUD (user servers + subscriptions)
    {'method': 'GET', 'path': '/subs', 'params': {'reveal': 'true|false (default false → URLs masked)'}, 'description': 'Alias /state/subs'},
    {'method': 'GET', 'path': '/subs/{id}', 'params': {'reveal': 'true|false', 'warnings': 'true|false (default false)'}, 'description': 'Single entry. warnings=true (feature 478): adds origin_kind, source_kind and per-node PARSE warnings under `warnings` — {tag: [{code, severity, path, value, params, title_en, text_en}]}, pinned English; every node present, empty list when none. code/path/value/title_en are null for app-local warnings; text_en is always there. Off by default — on 500 nodes it is dead weight.'},
    {'method': 'POST', 'path': '/subs', 'params': {'rebuild': 'true|false'}, 'body': '{"input":"<url|URI|WG-conf|JSON-outbounds>"}', 'description': 'Create via parser pipeline (JSON may create several entries) → 201 {id, kind, tags} or {ids, count, tags}; tags = final config tags. Rejected input → 400 with top-level dropped[] (parse reasons), nothing created. A detour or handshake_detour in the pasted JSON is kept when the server it names is in the same text; otherwise the link is dropped and the server is still added: "links_removed":[{tag,field,target}] and "links_note" in the answer'},
    {'method': 'PATCH', 'path': '/subs/{id}', 'params': {'rebuild': 'true|false', 'reveal': 'true|false'}, 'body': 'Any subset: {raw,enabled,name,url,tag_prefix,update_interval_hours,override_detour,register_detour_servers,register_detour_in_auto,use_detour_servers,replace_detour_chain,detour_only_missing,on_update_action,import_rules_enabled,identity,tls,replace}; force:true lets raw change the node type', 'description': 'Update an entry. The whole body is checked first: a bad field → 400, nothing changed. raw (UserServer only) = the node\'s own text as a string: link, WireGuard .conf, sing-box/Xray JSON; saved the same way as the Source tab of the node: id, position, enabled, override_detour, tls stay, a new tag renames the node and links to it follow; a changed body lifts a core_reject verdict and turns the node back on unless enabled is sent too. Read it with GET /subs/{id}?reveal=true, edit, send back. Empty, unparsable, several nodes → 400, refused by the core → 422, the old node stays; another node type (vless → trojan) → 409 unless "force": true is in the body; a name another own server, direction, chain or group has → 409 with a free one in "suggested"; folder (use PATCH /folders/{id}/members/{idx}) or subscription → 409. Document parts other than outbounds/endpoints are not kept → "raw_extras_dropped": true. raw is returned only with reveal=true. tls (§636) = {fragment,record_fragment,fallback_delay,mixed_case_sni}: missing key keeps the field, null resets it to inherit (node → source → global); a bad fallback_delay → 400. Source level for a subscription/folder, node level for a standalone server. url is SubscriptionServers-only (no-op for UserServer). override_detour = node link {folder_id?, tag} (null clears; a string is read as {tag}). on_update_action: rebuild|reload|none. identity is a tristate: omit = keep, null = Default (global identity), object = Custom. The object patches the snapshot (initialised from globals on switch to Custom): {user_agent,send_hwid,hwid,device_os,ver_os,device_model} — so {"identity":{"send_hwid":true,"hwid":"<uuid>"}} enables HWID for this subscription only, leaving globals untouched. replace (folder or subscription) = one group instead of its servers: {mode:manual|auto|both,tag,auto}, null = the servers again; "lost_detours" in the answer = who had the group as detour and now goes without it.'},
    {'method': 'DELETE', 'path': '/subs/{id}', 'params': {'target': 'replacement target', 'rebuild': 'true|false'}, 'description': 'Remove entry. A server used by rules, route_final or DNS servers needs target (direct-out, enabled Directions, vpn-1; other → 400); without it → 409 with the references in "conflicts", nothing deleted.'},
    {'method': 'POST', 'path': '/subs/{id}/refresh', 'params': {'wait': 'true (45 s) or 1..60 seconds'}, 'description': 'Load the subscription again (SubscriptionServers only). Without wait the answer comes BEFORE it is loaded: a rebuild right after takes the previous servers. With wait — after loading and parsing: {last_update_status,last_update_at,nodes_count,changed}; not loaded → 502, not in time → 504 still_loading. The config is not rebuilt: POST /action/rebuild-config, then reload-vpn'},
    {'method': 'POST', 'path': '/subs/reorder', 'body': '{"order":[id,...]}', 'description': 'Reorder (exactly the current ids)'},
    // Import rules CRUD (per subscription)
    {'method': 'GET', 'path': '/subs/{id}/rules', 'description': 'List import rules: {import_rules_enabled, rules:[{index,usable,...}]}. Non-subscription entry → 409.'},
    {'method': 'POST', 'path': '/subs/{id}/rules', 'params': {'index': 'insert position (default: append)', 'rebuild': 'true|false'}, 'body': '{conditions:[{path,op:contains|equals|matches,pattern,negate,case_sensitive}],match:all|any,action:replace|disable|enable,target_path,replacement,replace_mode:set|substitute,substitute,create_missing,enabled}', 'description': 'Create rule (201): replace a value in the servers of a subscription (fingerprint, SNI, any field) or turn servers on and off. Example, fingerprint qq → chrome: {"conditions":[{"path":"tls.utls.fingerprint","op":"equals","pattern":"qq"}],"action":"replace","target_path":"tls.utls.fingerprint","replacement":"chrome"}. Applied on the NEXT refresh — existing nodes are not re-parsed. "usable":false = parses but will be skipped on apply (allowed, e.g. Replace without target_path).'},
    {'method': 'GET', 'path': '/subs/{id}/rules/{idx}', 'description': 'Single rule by position'},
    {'method': 'PATCH', 'path': '/subs/{id}/rules/{idx}', 'params': {'rebuild': 'true|false'}, 'body': 'Any subset of the rule shape', 'description': 'Partial update of one rule'},
    {'method': 'DELETE', 'path': '/subs/{id}/rules/{idx}', 'params': {'rebuild': 'true|false'}, 'description': 'Remove rule. Indexes shift — rebuild the next call from the returned "rules".'},
    {'method': 'POST', 'path': '/subs/{id}/rules/reorder', 'params': {'rebuild': 'true|false'}, 'body': '{"order":[old indexes in new order]}', 'description': 'Reorder (full permutation of 0..n-1). Order matters: rules apply sequentially, last enable/disable wins.'},
    // Nodes (the emitter's side)
    {'method': 'GET', 'path': '/nodes/link', 'params': {'tag': '<tag> (required)', 'reveal': 'true|false (default false)'}, 'description': 'Export the node as a link — exactly what Copy link puts on the clipboard (NodeSpec.toUri()). tag is taken either as it stands in the config (with the subscription prefix) or bare; chain hops are searched too. uri carries credentials → only with reveal=true → {tag, protocol, uri, private_key}. Without reveal → {tag, protocol, private_key, error:"reveal required"}. Found but not expressible as a link (app-built nodes, groups) → {tag, protocol, error:"node has no link form"}, not a 404. No such node → 404.'},
    {'method': 'POST', 'path': '/nodes/{tag}/copy', 'params': {'rebuild': 'true|false'}, 'body': 'optional {"name":"..."}', 'description': 'Copy a server, as Duplicate in the app: the next row, disabled, name "X #2" or the given one (taken → 409). A subscription node → a single server → 201 {tag, entry_id, member?, kind, enabled:false}'},
    {'method': 'PATCH', 'path': '/nodes/{tag}', 'params': {'rebuild': 'true|false'}, 'body': '{"detour": "<tag>" | {folder_id?, tag} | null} or {"handshake_detour": same} or {"handshake_detour_warmup": "auto"|true|false} or {"handshake_detour_mode": "auto"|"h3"|"h2"} or {"vhttp": "auto"|"h3"|"h2"} or {"warp_profile": true|false|null} or {"sni": "<domain>"|null} or {"direct_via_detour": true|false} or {"server": "<address or block>", "port": N} (one or both, only WARP; GET /warp/servers)', 'description': 'Detour of one node by tag: single server → override_detour, folder member → its detour; subscription node → 409 (use PATCH /subs/{id}); no node → 404 → {ok, tag, entry_id, kind, detour}. handshake_detour = the server, Direction or group that Cloudflare WARP over MASQUE opens through. warp_profile (only WARP over WireGuard, core 1.15.0-lx.1-rc.15): true = the official WARP format, open connections survive a network change; false = off, also when the server JSON has the key; null = the default of the app, off now. If WARP does not connect, set false. direct_via_detour (only Tailscale): true = direct connections between devices also go through the detour of the node; false = they bypass it'},
    // Assistant (§750)
    {'method': 'GET', 'path': '/assistant/overview', 'description': '{vpn_status, default_route, directions:[{tag,name,exit_count,current_exit}], connections:[{id,name,type,enabled,state}], sources:[{kind: folder|subscription, title, enabled, rule_target, make_group?}]}; rule_target = the name to put in "outbound" of a rule, null = send make_group {method,path,body} first'},
    {'method': 'GET', 'path': '/assistant/exits', 'params': {'direction': 'direction tag', 'q': 'case-insensitive substring (optional)'}, 'description': 'Exit names of a direction as written → {direction, exits (≤200), total, truncated}'},
    {'method': 'POST', 'path': '/assistant/check-url', 'body': '{url, app?}', 'description': 'URL Check (depth http, fresh) as package app; waits ≤20 s → {outcome, failed_stage, error, http_status, elapsed_ms, route, findings, advice}'},
    {'method': 'POST', 'path': '/assistant/check-exit', 'body': '{direction (tag)}', 'description': 'Actual exit of a direction via 1.1.1.1/cdn-cgi/trace → {outcome, country, ip, exit, error}'},
    {'method': 'GET', 'path': '/assistant/apps', 'params': {'q': 'label or package substring'}, 'description': 'Installed apps → [{package, label}] (≤10)'},
    {'method': 'GET', 'path': '/assistant/app-route', 'params': {'app': 'package'}, 'description': 'Route of the app by saved rules → {app, target, target_name, rule_name, conditional}'},
    {'method': 'POST', 'path': '/assistant/exit', 'body': '{direction (tag), exit}', 'description': 'Select the exit in the running core (until restart) → {direction, exit, changed}'},
    {'method': 'POST', 'path': '/assistant/connection', 'body': '{id, enabled}', 'description': 'Turn a WG/AWG/OpenVPN/OpenConnect/Tailscale connection on/off, rebuild, reload; on + tunnel down → headless start → {status, summary, changed, reload_pending?, vpn_started?, needs_consent?}. Errors: not_found 404, invalid_argument 400, vpn_off|busy|locked|source_off 409, other 500'},
    // Directions CRUD (routing directions)
    {'method': 'GET', 'path': '/directions', 'description': 'List routing directions (storage shape, snake_case) + read-only facts: exit_count, exits (tags, up to 50; up to 1000 for one direction), exits_from: core = the running core, config = the last built config (VPN off); null = not known: the direction is off or no config yet; config_stale = the settings are newer, POST /action/rebuild-config brings the list up to date; auto_selected: true = its auto node is selected now, false = another exit; absent = VPN off or not known yet'},
    {'method': 'GET', 'path': '/directions/{tag}', 'description': "Single direction (tag = the direction's outbound tag, e.g. vpn-1 or a custom one)"},
    {'method': 'POST', 'path': '/directions', 'params': {'rebuild': 'true|false'}, 'body': 'optional {"label":"...","tag":"..."} + any PATCH field', 'description': 'Create direction. No tag → first free vpn-N; a custom tag is accepted as-is. No cap on the number of directions. Rejected tag → 409 with the machine reason: empty|reserved|duplicate|auto_twin.'},
    {'method': 'PATCH', 'path': '/directions/{tag}', 'params': {'rebuild': 'true|false'}, 'body': 'Any subset: {label,enabled,include_direct,include_block,prefer_block,node_filter,node_filter_invert,default_filter,include,interrupt_exist_connections,auto,detour}', 'description': 'Partial update. prefer_block: with direct and block both on, the direction starts with block until a server is chosen; set by itself on a new direction, older ones start with direct. auto merges into current urltest options; "auto":null disables the twin. tag immutable; vpn-1 cannot be disabled. detour:true = direction selectable as detour target (stays a valid rule target; include_block allowed), vpn-1 included; detour:false resets detour references to None. Toggling detour renames the direction: the reserved gear prefix is added to/stripped from the stored label — responses carry the normalized label. Mutation responses carry "healed":{rules,detours,includes,chain_positions,dns_servers}.'},
    {'method': 'DELETE', 'path': '/directions/{tag}', 'params': {'target': 'replacement target, default vpn-1', 'rebuild': 'true|false'}, 'description': 'Remove direction. vpn-1 not deletable (409). Rules (outbound and outbound-type preset variables), route_final and DNS servers (outbound-type variables of template servers, body.detour of user servers) that name the direction or its <tag>-auto switch to one target: ?target= (any rule target — direct-out, an enabled direction, block — except the direction itself and its -auto; else 400), default vpn-1. Detour references reset to None; the tag is stripped from every other direction include[], chain positions and auto group members. Response carries "healed":{target,rules,detours,includes,chain_positions,dns_servers} and "link_groups" when groups lost a member.'},
    {'method': 'POST', 'path': '/directions/reorder', 'params': {'rebuild': 'true|false'}, 'body': '{"order":[tag,...]}', 'description': 'Reorder (exactly the current tags). Order = emit order in config.'},
    // Workspaces
    {'method': 'GET', 'path': '/snapshots', 'description': 'Snapshots of the whole state → {snapshots:[{name,saved_at,workspace,vpn_up,size_bytes}]}'},
    {'method': 'POST', 'path': '/snapshots', 'body': '{"name":"..."}', 'description': 'Remember settings, sources, rules, rule sets, the built config, selected servers and VPN on or off under a name → 201. Name taken → 409.'},
    {'method': 'POST', 'path': '/snapshots/{name}/restore', 'description': 'Put the whole state back: edits made after the snapshot are lost, a running VPN restarts the core once, the app is not restarted → {ok,restored,vpn_up,vpn_error?}. vpn_error: the settings are back, the VPN is not. The snapshot stays.'},
    {'method': 'DELETE', 'path': '/snapshots/{name}', 'description': 'Delete a snapshot → the list. ai_step, ai_start and ai_last belong to the AI chat → 409.'},
    {'method': 'GET', 'path': '/workspaces', 'description': 'Named copies of all settings → {current, workspaces:[{name,current,saved_at,size_bytes}]}'},
    {'method': 'POST', 'path': '/workspaces', 'body': '{"name":"..."}', 'description': 'Copy the current settings, subscriptions and rule sets under a new name → 201 + the list. The current workspace stays the same; nothing restarts. Name taken → 409, invalid name → 400. Use it before large changes. Only the user switches workspaces, on the home screen.'},
    {'method': 'PATCH', 'path': '/workspaces/{name}', 'body': '{"name":"new name"}', 'description': 'Rename (the name in the path is URL-encoded) → the list. Unknown → 404, name taken → 409.'},
    {'method': 'DELETE', 'path': '/workspaces/{name}', 'description': 'Delete the copy for good → the list. The current workspace → 409, unknown → 404.'},
    // Mixins CRUD (spec 704)
    {'method': 'GET', 'path': '/mixins', 'description': 'List mixins of the final config in apply order: {id,name,enabled,target,op,value}'},
    {'method': 'GET', 'path': '/mixins/{id}', 'description': 'Single mixin (404 if unknown)'},
    {'method': 'POST', 'path': '/mixins', 'params': {'rebuild': 'true|false'}, 'body': '{"target":"...","op":"append|prepend|before|after|set|merge|remove","value":<json>,"name"?:"...","enabled"?:bool}', 'description': 'Create mixin → 201, appended last. remove takes value true or a list of keys ("a.b" nests). Path syntax error or unknown op → 400; a target without matches is accepted — the build reports it as a fatal issue.'},
    {'method': 'PATCH', 'path': '/mixins/{id}', 'params': {'rebuild': 'true|false'}, 'body': 'Any subset: {name,enabled,target,op,value}', 'description': 'Partial update; id immutable. Same validation as POST.'},
    {'method': 'DELETE', 'path': '/mixins/{id}', 'params': {'rebuild': 'true|false'}, 'description': 'Remove mixin.'},
    {'method': 'POST', 'path': '/mixins/reorder', 'params': {'rebuild': 'true|false'}, 'body': '{"order":[id,...]}', 'description': 'Reorder (exactly the current ids). Order = apply order.'},
    {'method': 'GET', 'path': '/mixins/{id}/preview', 'description': 'Preview as in the edit form: {id, matches, issue:{reason,message}|null, fragment:{parent_path, rows:[{marker: " "|"+"|"~"|"-", text, value}]}|null}. Base = last built config before mixins + enabled mixins above this one; 409 if nothing was built in this session.'},
    // Chains CRUD (hop chains, SPEC 110)
    {'method': 'GET', 'path': '/groups', 'description': 'Auto groups in the root of the server list: [{tag, enabled, group_type, members, strategy}]; a folder or subscription replaced with a group is listed with "replaces": {folder_id, kind, name, mode} and is changed by PATCH /subs/{id} {"replace"}'},
    {'method': 'GET', 'path': '/groups/{tag}', 'description': 'One auto group (404 if unknown)'},
    {'method': 'POST', 'path': '/groups', 'params': {'rebuild': 'true|false'}, 'body': '{"tag"?:"...","enabled"?:true,"members"?:[{"type":"node","folder_id"?:"...","tag":"..."}|{"type":"direction","tag":"vpn-1"}|{"type":"folder|subscription","folder_id":"...","filter"?:"<regex>","invert"?:true}],"strategy"?:{"mode":"fastest|balancer|hold|failover","url","interval","tolerance","idle_timeout","pool","pool_tolerance","sticky_hash","interrupt_exist_connections"}}', 'description': 'Create an auto group → 201. Default mode failover: order of members = priority. No such member or a loop → 400, taken tag → 409'},
    {'method': 'PATCH', 'path': '/groups/{tag}', 'params': {'rebuild': 'true|false'}, 'body': 'Any subset of the POST fields', 'description': 'members is replaced whole, strategy fields go over the present ones; tag renames the group, references follow'},
    {'method': 'DELETE', 'path': '/groups/{tag}', 'params': {'target': 'replacement target (default vpn-1)', 'rebuild': 'true|false'}, 'description': 'Remove the group; rules, route_final and DNS servers on it move to target, detours through it are cleared, see "healed"'},
    {'method': 'GET', 'path': '/chains', 'description': 'List hop chains in storage order: tag, enabled + source_chain.schema.json canon. The list order is normative: a chain may reference only chains declared above it.'},
    {'method': 'GET', 'path': '/chains/{tag}', 'description': 'Single chain (404 if unknown)'},
    {'method': 'POST', 'path': '/chains', 'params': {'rebuild': 'true|false'}, 'body': 'optional {"tag":"..."} + any PATCH field', 'description': 'Create chain → 201. No tag → first free chain-N. Tag is checked against BOTH chains and directions; rejected → 409 with the machine reason: empty|reserved|duplicate|auto_twin. A body without hops creates an empty chain (same as the UI).'},
    {'method': 'PATCH', 'path': '/chains/{tag}', 'params': {'rebuild': 'true|false'}, 'body': 'Any subset: {tag,enabled,hops,rewrite,folder_id}', 'description': 'Partial update. tag renames the chain in place and rewrites references to the old tag (chain positions, rules, route_final, detours, DNS); the response carries the new tag. hops = positions in PACKET order ([0] = first hop from the client), each a node link {folder_id?, tag} (a string is read as {tag}). label, idle_timeout, strip_evasion and strip were removed → 400. rewrite = RFC 7396 merge-patch per outbound type, kept verbatim. Writes pass the same gate as the edit form; a blocking finding → 400 with its code: tooFewHops|emptyHop|duplicateHop|selfReference|nestedNotFirst|forwardChainReference|tagEmpty|tagTaken.'},
    {'method': 'DELETE', 'path': '/chains/{tag}', 'params': {'rebuild': 'true|false'}, 'description': 'Remove chain. Positions of other chains pointing at it are NOT cleaned (the build degrades such a chain as a whole, "chain_hop_missing"); the response lists them in "dangling_refs".'},
    {'method': 'GET', 'path': '/chains/{tag}/probe', 'params': {'url': 'probe URL (default: global ping_options)', 'timeout_ms': 'per-layer budget (default: global ping_options)'}, 'description': 'Layer-by-layer probe: measures PREFIXES of the route (layer k = path from the client through position k) via the tag the core registers for it, "<chain>#<k>" — the same scheme as the launcher (config.ChainLayerTag). A hop price is the difference of neighbouring layers, never a measurement of its own. Needs a running VPN (409 otherwise): those tags exist only in the running core. Positions come from the BUILT config; 409 if the chain is not in it (disabled, degraded, never built). Sequential — worst case positions × timeout_ms. Response: layers[{pos, tag, probe_tag, cumulative_ms?, delta_ms?, error?, not_reached?}]; the first failing layer carries the core text and everything behind it is not_reached.'},
    // Folders CRUD (server folders)
    {'method': 'GET', 'path': '/folders', 'params': {'reveal': 'true|false (raw carries credentials, hidden by default)'}, 'description': 'List folder entries + members (members addressed by positional index)'},
    {'method': 'POST', 'path': '/folders', 'params': {'rebuild': 'true|false'}, 'body': '{"name":"..."}', 'description': 'Create empty folder → 201. Folder meta is edited via PATCH /subs/{id}.'},
    {'method': 'GET', 'path': '/folders/{id}', 'params': {'reveal': 'true|false'}, 'description': 'Single folder + members'},
    {'method': 'POST', 'path': '/folders/{id}/copy', 'params': {'rebuild': 'true|false', 'reveal': 'true|false'}, 'body': 'optional {"name":"...","tag_prefix":"..."}', 'description': 'Copy a folder with its servers, as Duplicate in the app: the next row, disabled, name and tag prefix "X #2" by default → 201 the new folder + from'},
    {'method': 'DELETE', 'path': '/folders/{id}', 'params': {'keep_servers': 'true|false (default false)', 'target': 'replacement target', 'rebuild': 'true|false'}, 'description': 'Delete folder. keep_servers=true → members become standalone single servers in place; auto nodes are deleted either way. Rules, route_final and DNS servers on deleted servers move to target (direct-out, enabled Directions, vpn-1; other → 400), see "healed"; in use and no target → 409, as in DELETE /subs/{id}.'},
    {'method': 'POST', 'path': '/folders/{id}/members', 'params': {'rebuild': 'true|false', 'reveal': 'true|false'}, 'body': 'exactly one of {"input":"<uri|WG-ini|JSON>","name_fallback"?} (paste) or {"url":"..."} (one-shot snapshot)', 'description': 'Add members. Snapshot: fetch → static members, URL not stored. A detour or handshake_detour in the pasted JSON is kept when the server it names is in the same text; otherwise the link is dropped and the server is still added: "links_removed":[{tag,field,target}] and "links_note" in the answer.'},
    {'method': 'PATCH', 'path': '/folders/{id}/members/{idx}', 'params': {'rebuild': 'true|false', 'reveal': 'true|false'}, 'body': 'Any subset: {raw,enabled,detour,tls,allow_local,allow_lan,allow_gateway,own_routes,skip_tailscale_presets}, an auto node: {tag,group}; force:true lets raw change the node type', 'description': 'Edit member. tls = node-level TLS overrides (same rules as PATCH /subs/{id}). The whole body is checked first: any refusal → nothing is changed. raw = one node, checked as in PATCH /subs/{id}: empty, unparsable, several nodes → 400, refused by the core → 422; another node type → 409 unless "force": true is in the body; a taken name → 409 with "suggested"; "raw_extras_dropped" the same; raw for an auto node → 409 always (DELETE it and POST the server); detour = personal member detour, node link {folder_id?, tag} (null clears; a string is read as a sibling raw tag or a root {tag}).'},
    {'method': 'DELETE', 'path': '/folders/{id}/members/{idx}', 'params': {'target': 'replacement target', 'rebuild': 'true|false'}, 'description': 'Remove member; rules, route_final and DNS servers on it move to target, see "healed"; in use and no target → 409 (indexes shift — use the returned folder snapshot)'},
    {'method': 'POST', 'path': '/folders/{id}/members/reorder', 'params': {'rebuild': 'true|false'}, 'body': '{"order":[old indexes in new order]}', 'description': 'Reorder members (full permutation required)'},
    {'method': 'POST', 'path': '/folders/{id}/members/{idx}/ungroup', 'params': {'rebuild': 'true|false'}, 'description': 'Member → standalone single server after the folder (personal detour → override_detour); 409 for an auto node'},
    {'method': 'POST', 'path': '/folders/{id}/members/{idx}/move', 'params': {'rebuild': 'true|false'}, 'body': '{"to":"<folder id>"}', 'description': 'Move member to another folder'},
    {'method': 'POST', 'path': '/folders/{id}/move-server', 'params': {'rebuild': 'true|false'}, 'body': '{"server_id":"<subs entry id>"}', 'description': 'Move a standalone single server INTO the folder (splits 1:1 by nodes)'},
    {'method': 'POST', 'path': '/folders/{id}/probe', 'body': 'optional {"url":"...","timeout_ms":N} (defaults = global ping_options)', 'description': 'Headless Test servers run, results in response. Statuses: ok|failed|broken|invalid|not_in_config|pending. Synchronous — lower timeout_ms for big folders (30s request timeout).'},
    // Core-rejected nodes (auto-disable guard, feature 478)
    {'method': 'GET', 'path': '/core_reject', 'description': 'Guard state of the current/last run: {phase, round, round_limit, disabled:[{tag,reason}], outcome, error}. phase: idle|signal_start|checking|awaiting_prompt|final_start|done. outcome (null until a run finished): started_clean|started_with_disabled|failed|stopped_by_user. disabled = nodes THIS run turned off, in the order the core named them. One Start does two real core starts (signal + final) with a silent check loop between them.'},
    {'method': 'GET', 'path': '/core_reject/nodes', 'description': 'Every verdict standing in storage (survives a process restart, unlike the run state): [{source, tag, reason}]. source = display name of the subscription/folder/server (for a single server — node label/tag, not the empty list.name).'},
    {'method': 'GET', 'path': '/core_reject/banner', 'description': '"N disabled" banner: {visible, count, nodes:[{tag,reason}]}. Raised only on outcome=started_with_disabled.'},
    {'method': 'POST', 'path': '/core_reject/banner/dismiss', 'description': 'Close the banner (idempotent). Verdicts stay — the message was dismissed, not the decision. → {ok, action, visible, count, nodes}'},
    {'method': 'GET', 'path': '/core_reject/prompt', 'description': 'Round-limit dialog: {pending, count, limit}. count is the number in the dialog text (the round LIMIT, not the disabled tally).'},
    {'method': 'POST', 'path': '/core_reject/prompt', 'params': {'answer': 'stop|keep'}, 'body': '{"answer":"stop|keep"} (alternative to the query param)', 'description': 'Answer the round-limit dialog in place of the user. keep = drop the limit until this Start ends — may be sent BEFORE pending (queued for the next ask); stop = end the run (VPN stays down, disabled nodes stay disabled). → {answered:true, answer} (keep early → queued:true). 409 for stop when nothing is pending.'},
    {'method': 'POST', 'path': '/core_reject/cancel', 'description': 'Cancel the running guard — the same as tapping the button while it says "Checking servers…". The current round finishes, the next one does not start; outcome = stopped_by_user (VPN stays down, disabled nodes stay disabled). → {cancelled:true, phase, round}. 409 when no run is in flight.'},
    {'method': 'POST', 'path': '/core_reject/reset', 'description': 'Reset in-memory run state (phase→idle, round→0). Stored verdicts and the banner are NOT cleared. → {ok:true, action:"core-reject-reset"}. 409 if a run is in flight.'},
    {'method': 'POST', 'path': '/core_reject/enable', 'params': {'tag': 'core tag of the node'}, 'body': '{"tag":"..."} (alternative to the query param)', 'description': 'Re-enable a node by its core tag — emitted tag (with subscription prefix) or raw identity tag (same lookup as disable). → {enabled, tag}; 404 when no node carries that tag.'},
    {'method': 'GET', 'path': '/core_reject/notifications', 'params': {'tag': 'core tag (omit for every node with stored warnings)'}, 'description': 'What the node row and card will render, without a screenshot: [{code, severity, params, title_en, text_en}]. Texts come from the contract registry, pinned English (a machine surface must not depend on the device locale). No tag → a map {tag: [...]}. 404 when the given tag has no stored warnings.'},
    // Wi-Fi history (saved networks for routing rule editor)
    {'method': 'GET', 'path': '/wifi_history', 'description': 'List [{ssid, bssid, last_seen}], cap 50'},
    {'method': 'POST', 'path': '/wifi_history', 'body': '{"ssid":"...","bssid":"..."}', 'description': 'Upsert entry; bssid lower-cased'},
    {'method': 'DELETE', 'path': '/wifi_history', 'body': '{"ssid":"...","bssid":"..."}', 'description': 'Remove specific entry'},
    {'method': 'DELETE', 'path': '/wifi_history/all', 'description': 'Clear all entries'},
    // Files
    {'method': 'GET', 'path': '/files/srs/list', 'description': 'Cached SRS [{rule_id,size,mtime}]'},
    {'method': 'GET', 'path': '/files/srs', 'params': {'ruleId': 'id'}, 'description': 'Binary SRS dump'},
    {'method': 'GET', 'path': '/files/local', 'params': {'name': 'cache.db|stderr.log|CrashReport-lxbox.log'}, 'description': 'Whitelisted internal-storage files (filesDir); CrashReport-lxbox.log[.old] = Go panics of the core (§316). `/files/external` — legacy alias.'},
    {'method': 'GET', 'path': '/files/crash/list', 'description': 'Archived core crash reports [{name,size,mtime}], newest first (§316)'},
    {'method': 'GET', 'path': '/files/crash', 'params': {'name': '<file>'}, 'description': 'Body of an archived core crash report (§316)'},
    {'method': 'GET', 'path': '/files/oom/list', 'description': 'Core OOM snapshots [{name,size,mtime,memory_usage,heap_inuse,num_goroutine}], newest first (§318)'},
    {'method': 'GET', 'path': '/files/oom', 'params': {'name': '<snapshot>', 'file': 'metadata.json|heap.pb|allocs.pb|go.log'}, 'description': 'File of an OOM snapshot; default metadata.json (§318)'},
    // Profiler (system-wide)
    {'method': 'POST', 'path': '/profiler/live/start', 'description': 'startGlobalRecording (system-wide). Idempotent.'},
    {'method': 'POST', 'path': '/profiler/live/stop', 'description': 'stopGlobalRecording. Idempotent.'},
    {'method': 'GET', 'path': '/profiler/live/state', 'description': '{recording,started_at,buffer_count,unattributed_count,banner_active}'},
    {'method': 'GET', 'path': '/profiler/live', 'params': {'seconds': 'window (default 60)'}, 'description': 'Global rolling buffer snapshot — TCP/UDP open/close + DNS resolves of all packages.'},
    {'method': 'GET', 'path': '/profiler/live/stream', 'description': 'SSE — system-wide events live.'},
    {'method': 'GET', 'path': '/profiler/live/unattributed', 'description': 'Recent unattributed ring (DNS-fail / TCP without attribution).'},
    // Nudges feed (§356/§357)
    {'method': 'GET', 'path': '/nudges/state', 'description': 'nudges_state.json (read/arrived/baseline/active) + app_version + total_active_seconds'},
    {'method': 'POST', 'path': '/nudges/reset', 'params': {'keep_active': 'true|false'}, 'description': 'Wipe read/arrived/baseline/cache; keep_active=false also zeroes the activity counter'},
    {'method': 'POST', 'path': '/nudges/preview', 'params': {'dry': 'true|false'}, 'description': 'Body = one feed-format message → opens the L×Box chat with it at once, gates bypassed; dry=true (default) does not mark it as read'},
    // Usage statistics
    {'method': 'GET', 'path': '/usage/state', 'description': 'Switches, has_id (never the ID), next attempt, last server code and result'},
    {'method': 'POST', 'path': '/usage/send', 'params': {'skip_wait': 'true|false'}, 'description': 'Check and send now without the random delay; skip_wait=true also lifts the next-attempt time'},
    // Taildrop (§707 итер. 5)
    {'method': 'GET', 'path': '/tailscale', 'params': {'tag': 'node tag'}, 'description': 'Network of a Tailscale node, as on its Network tab: {backend_state, network, magic_dns_suffix, health, self, exit_node, devices:[{id,name,dns_name,ips,os,online,exit_node_option,expired,path,endpoint,peer_relay,derp_region,last_handshake,last_seen}]}. path = direct, through a device or through a DERP relay. 409 VPN off'},
    {'method': 'POST', 'path': '/tailscale/ping', 'params': {'tag': 'node tag', 'peer': 'device id, name, MagicDNS name or IP', 'seconds': '1..20 (default 5)'}, 'description': 'Tailscale ping: does the device answer, how fast, directly or through a relay → {device, ip, answers:[{latency_ms,direct,via_detour?,endpoint,relay}|{error}]} (via_detour = the direct connection goes through the detour of the node); empty answers = no reply. Changes nothing.'},
    {'method': 'GET', 'path': '/taildrop', 'description': 'Tailscale nodes of the config: tag, allow (body), disable_taildrop (built), backend_state, can_share_files, autosave, commands, autosave_supported, inbox_files, receiving, self_id'},
    {'method': 'GET', 'path': '/taildrop/peers', 'params': {'tag': 'node tag', 'reveal': 'true|false'}, 'description': 'Node devices: id, os, online, can_receive_files, sharee; name with reveal. 409 VPN off'},
    {'method': 'GET', 'path': '/taildrop/inbox', 'params': {'tag': 'node tag', 'reveal': 'true|false'}, 'description': 'Received files {index,size,sha256,age_s,sender_id} and receiving with progress; names with reveal'},
    {'method': 'POST', 'path': '/taildrop/send', 'params': {'reveal': 'true|false'}, 'body': '{tag,peer,name,content_base64} | {tag,peer,text} | {tag,peer,commands:[...]}', 'description': 'Send a file, a note or a service file (SERVICE_FILES.md) the same native way as Send file…; waits up to 60 s: 200 sent, 202 in_progress, 409 core error'},
    {'method': 'POST', 'path': '/taildrop/inbox/save', 'params': {'reveal': 'true|false'}, 'body': '{tag,index|name}', 'description': 'Save to Downloads (Android 10+), as the Save button'},
    {'method': 'POST', 'path': '/taildrop/inbox/delete', 'body': '{tag,index|name}', 'description': 'Delete a received file'},
    {'method': 'POST', 'path': '/taildrop/inbox/cancel', 'body': '{tag,index}', 'description': 'Cancel a file being received (index into receiving)'},
    {'method': 'PUT', 'path': '/taildrop/settings', 'params': {'rebuild': 'true|false'}, 'body': '{tag,autosave?,commands?,allow?}', 'description': 'autosave / commands = enabled, stored inverted as node record fields disable_taildrop_autosave / disable_taildrop_commands (at once) and Allow Taildrop (node body; after rebuild + reload-vpn)'},
    {'method': 'GET', 'path': '/taildrop/service-files', 'params': {'reveal': 'true|false'}, 'description': 'Service-file counters since process start; last executed command {kind,at,sha256}, value with reveal'},
    // Diagnostics screen
    {'method': 'GET', 'path': '/diagnostics/targets', 'description': 'Ready-made addresses of the Diagnostics screen'},
    {'method': 'POST', 'path': '/diagnostics/url-check', 'body': '{url, app?, depth?: full|connect|route|dns, fresh?, udp?: bool (route|dns only), headers?: {Name: value}, exit?, max_bytes?: 0..65536}', 'description': 'How one address goes through the running core: stages with the matched rule, DNS answers, exit, errors; findings; the reply. depth route = which rule and exit without a connection, dns = which server answered. app = package to imitate. exit = node or group tag past the rules (depth full only; with app or fresh → 400). 409 VPN off'},
    {'method': 'POST', 'path': '/diagnostics/route', 'body': '{url, app?: package, udp?: bool}', 'description': 'Where the address would go and by which rule, without opening it. First choice for «why does it go past the VPN / through that server»; does it open at all — url-check. → {outcome: ok|failed|vpn_off, dns, rule{index: place in the core config, not in GET /rules; text, action, final: no rule matched}, route{direction,exit,direct,blocked}, path, rule_set: the set that matched, rule_sets: all sets that hold it, findings}. Asks DNS as an app does'},
    {'method': 'POST', 'path': '/diagnostics/stun', 'body': '{server?: host:port, exit?}', 'description': 'UDP check and NAT type → {external_addr,latency_ms,nat_mapping,nat_filtering,verdict,stages}; ≤30 s. 409 VPN off'},
    {'method': 'POST', 'path': '/diagnostics/network-quality', 'body': '{config?: https URL, exit?}', 'description': 'Speed and latency under load (RPM); ~20 s, tens of MB of traffic. 409 VPN off'},
    {'method': 'POST', 'path': '/diagnostics/speed-test', 'body': '{server?, streams?: 1..10, upload?: bool}', 'description': 'Speed Test → {ping_ms,download_mbps,upload_mbps,exit}; ≤2 min, up to hundreds of MB of traffic; works without the VPN'},
    {'method': 'GET', 'path': '/diagnostics/time', 'params': {'server': 'own NTP server, host[:port]'}, 'description': 'Take it when servers refuse to connect for no clear reason, Shadowsocks 2022 first of all. Phone clock against exact time → {offset_ms (minus = behind),within_limit (under 30 s),source,advice}. Asks time.cloudflare.com, time.google.com, pool.ntp.org, then the sites of Cloudflare, Google and Yandex. Works without the VPN'},
    {'method': 'POST', 'path': '/diagnostics/keys', 'body': '{kind: wireguard|uuid, private_key?}', 'description': 'Take it when the person asks for a new key, UUID or WireGuard pair. New WireGuard pair or UUID, not saved in the settings, in the chat it stays in the conversation until that is deleted; with private_key → its public_key. In the chat a new key is a label: put it into the answer exactly as it is, the app shows the person the real key with a Copy button; the label also goes into a server'},
    {'method': 'POST', 'path': '/diagnostics/rule-sets', 'body': '{target: domain or IP}', 'description': 'Take it for «which list holds this site»; which rule wins — route. Which rule sets hold it and whose rules they are → {matches:[{rule_set,matched_by,ip,conditional,rules}],not_checked}. A domain is also checked by its addresses: when a set has them: asks the DNS of the core with the VPN on, of the phone with it off, for FakeIP — Cloudflare. Works without the VPN'},
    {'method': 'POST', 'path': '/diagnostics/dns', 'body': '{name, types?: [A,AAAA,CNAME,MX,TXT,NS,SOA,HTTPS,CAA,PTR], server?: https://… | tls://host | IP[:port], system?: true|false}', 'description': 'Take it for DNS records or for a suspicion that an answer was replaced. DNS answers side by side: system (the network, past the VPN), core (what apps get; A, AAAA, HTTPS), server (Cloudflare by default). verdict: same|different|suspicious|incomplete. With the VPN on system is not asked (outcome not_asked): set system:true only when the person asks to compare with the network without the VPN, the operator will then see the name of the site'},
    {'method': 'POST', 'path': '/diagnostics/whois', 'body': '{target: domain or IP}', 'description': 'Take it for «whose site or address is this» and when a domain expires. Owner, registrar, dates; for an IP owner, network, country. The name or IP goes to its registry (server)'},
    {'method': 'POST', 'path': '/diagnostics/exits', 'body': '{url, direction?, exits?: [tags], limit?: 1..100, wait?: 1..60, direct?: true|false}', 'description': 'Take it for «which server opens this site»; one path — url-check, server latency — /nodes/test. Opens the address directly and through each server, 3 at a time → {direct,results,summary:{total,checked,opened,refused,failed,not_checked},not_checked,complete}. http_status 403, 407, 429, 451 (the site refused) and 5xx (site error) count as refused, any other answer as opened: 401 and 404 mean the site was reached. The choice of servers does not change. Default: 20 servers of the selected group, 25 s. With the VPN on direct is not tried (outcome not_asked): set direct:true only when the person asks to compare with the network without the VPN, the operator will then see the name of the site'},
    // Connections, build problems, catalog
    {'method': 'GET', 'path': '/connections', 'params': {'q': 'substring', 'limit': '1..500 (default 100)'}, 'description': 'Live connections, newest first: {id,app,domain,destination,network,rule,chain,up,down,started_at}'},
    {'method': 'POST', 'path': '/connections/close', 'body': '{id} or {all: true}', 'description': 'Close one connection or all'},
    {'method': 'GET', 'path': '/nodes/status', 'params': {'tag': 'node tag as in the config'}, 'description': 'WireGuard/AWG node in the running core: {state, idle_s, peers:[{public_key,endpoint,last_handshake_s_ago,rx,tx,session_rx,session_tx}]}; last_handshake_s_ago null = no handshake this session. A WARP MASQUE node → {type:"masque-client", state, transport, connected_s_ago, last_error, last_error_s_ago, http3_error, http3_error_s_ago, handshake_detour, handshake_detour_udp, handshake_detour_tunnel, handshake_detour_moved, handshake_detour_failure, handshake_detour_stage}, null = none. 409 VPN off or a node of another type'},
    {'method': 'POST', 'path': '/nodes/test', 'params': {'direction': 'tag or name, repeatable', 'source': 'subscription or folder: id or name, repeatable', 'protocol': 'comma-separated: vless,trojan,hysteria2', 'name': 'mask, * = anything, repeatable', 'fastest': 'show the N fastest; all matching are tested (default 50)', 'wait': '1..60 s (default 25)'}, 'description': 'Test servers and wait for the result; no filters = every server of the running VPN. → {complete,summary:{total,answered,no_answer,not_measured},delays_ms:{tag:ms, fastest first},no_answer,not_measured}. complete=false — out of time, the measured part is there. 409: VPN off or a test already running. Use it instead of many /action/urltest?tag='},
    {'method': 'GET', 'path': '/build', 'description': 'What the last config build left out and why: nodes, sources, chains, rules, route_final, dns_servers, directions_without_nodes, template'},
    {'method': 'GET', 'path': '/catalog/vars', 'params': {'q': 'substring', 'reveal': 'true|false (values of secrets)'}, 'description': 'Variables of VPN Settings: name, type, default, value, options, title, tooltip; write with PUT /settings/vars/{key}'},
    {'method': 'GET', 'path': '/catalog/presets', 'params': {'q': 'substring'}, 'description': 'Rule presets: preset_id, title, description, default_enabled (on a new install in the current region), default_regions, locked, vars'},
    {'method': 'GET', 'path': '/catalog/dns_servers', 'params': {'q': 'substring'}, 'description': 'Ready-made DNS servers: tag, description, default_enabled, vars'},
    {'method': 'GET', 'path': '/subs/{id}/nodes', 'description': 'Nodes of a subscription: {node, protocol, enabled, off_reason?}; off_reason: off_by_default | core_rejected | switched_off'},
    {'method': 'POST', 'path': '/subs/{id}/nodes', 'params': {'rebuild': 'true|false'}, 'body': '{enabled: bool, nodes?: [names as in GET]}', 'description': 'Turn nodes of a subscription on or off; without nodes all of them'},
    {'method': 'POST', 'path': '/action/clear-dns-cache', 'description': 'Drop cached DNS answers of the running core; connections stay. 409 VPN off'},
    // Diagnostics
    {'method': 'GET', 'path': '/diag/dump', 'description': 'Full DumpBuilder JSON-pack'},
    {'method': 'GET', 'path': '/diag/exit-info', 'description': 'ApplicationExitInfo entries (API 30+; empty on lower)'},
    {'method': 'GET', 'path': '/diag/logcat', 'params': {'count': '50..5000', 'level': 'V|D|I|W|E|F'}, 'description': 'Logcat tail of our process'},
    {'method': 'GET', 'path': '/diag/stderr', 'description': 'filesDir/stderr.log content (Go panic stacktrace)'},
    {'method': 'GET', 'path': '/diag/applog', 'params': {'prev': 'true|false|all'}, 'description': 'AppLog entries (filter by fromPreviousSession)'},
    {'method': 'GET', 'path': '/diag/pprof', 'params': {'profile': 'goroutine|profile|heap|allocs|block|mutex|threadcreate', 'query': 'raw pprof query w/o ? (gc=1, debug=1, seconds=20); default per profile'}, 'description': 'pprof snapshot via libbox PProfServer (tunnel must be up)'},
    // Settings (scoped writes)
    {'method': 'PUT', 'path': '/settings/route_final', 'body': '{"outbound":"..."}', 'description': 'Set route.final outbound'},
    {'method': 'GET|PUT', 'path': '/settings/node_sort', 'body': '{"mode":"defaultOrder|latencyAsc|nameAsc|manual|","order"?:[...]}', 'description': 'Node-list sort mode + manual order; another mode → 400'},
    {'method': 'GET', 'path': '/settings/enabled_groups', 'description': 'Old list, not used by the build; a Direction is turned on and off with PATCH /directions/{tag}'},
    {'method': 'GET|PUT', 'path': '/settings/vpn_mode', 'body': 'partial {mode,proxy_protocol,proxy_port,proxy_listen,proxy_auth,proxy_user,proxy_pass,system_proxy_enabled}', 'description': 'VPN/proxy mode vpn|proxy|vpn_proxy, else 400 (config-significant, ?rebuild)'},
    {'method': 'GET|PUT', 'path': '/settings/ping_options', 'body': '{url?,timeout_ms?,concurrency?,presets?,groups?}', 'description': 'URLTest defaults; PUT replaces the whole object (groups = per-group overrides map)'},
    {'method': 'GET|PUT|DELETE', 'path': '/settings/ping_options/groups/{tag}', 'body': '{url?,timeout_ms?} (PUT, ≥1 required)', 'description': 'Per-group URLTest override; DELETE clears it'},
    {'method': 'GET|PUT', 'path': '/settings/tun_apps', 'body': '{"mode":"off|allow|deny","packages":["pkg",...]}', 'description': 'Per-app tunnel list (config-significant, ?rebuild)'},
    {'method': 'GET', 'path': '/settings/mtu', 'description': 'Packet size (MTU) everywhere the app sets it: tun — the VPN interface of the phone, nodes — wireguard and masque nodes with their own mtu (null = not set, the core chooses). → {tun, nodes:[{node,type,mtu,source_id,member?,editable}]}'},
    {'method': 'PUT', 'path': '/settings/mtu', 'params': {'rebuild': 'true|false'}, 'body': '{"tun":1280..65535} or {"node":"<tag>","mtu":576..9000}', 'description': 'Set the packet size (MTU) of the VPN interface or of one node. Sites that hang through one WireGuard/WARP node: lower the mtu of that node, not tun; POST /action/pathmtu gives the sizes in recommend. Works after rebuild-config and reload-vpn. A node of a subscription → 409'},
    {'method': 'PUT', 'path': '/settings/vars/{key}', 'body': '{"value":"..."}', 'description': 'Set var (blocklist: debug_token/debug_enabled/debug_port). A value outside the closed list of a template var → 400 that lists the allowed ones'},
    {'method': 'DELETE', 'path': '/settings/vars/{key}', 'description': 'Delete var'},
    {'method': 'GET', 'path': '/settings/dns_options/servers', 'description': 'DNS servers in order: {servers:[{tag,index,kind,enabled,record,used_by,turn_off_needs_target}]}'},
    {'method': 'GET', 'path': '/settings/dns_options/servers/{tag}', 'description': 'One DNS server. URL-encode the tag in the path: Home%20tailnet-dns.'},
    {'method': 'POST', 'path': '/settings/dns_options/servers', 'params': {'rebuild': 'true|false'}, 'body': 'One record: {kind:user,tag,body} or {kind:template,tag}', 'description': 'Add one DNS server, at the end or after "after":"<tag>"|null (null = first). Tag taken → 409.'},
    {'method': 'PATCH', 'path': '/settings/dns_options/servers/{tag}', 'params': {'target': 'tag that takes the references over, with enabled:false', 'rebuild': 'true|false'}, 'body': 'Any subset: {enabled,description,body,vars,tag}; body and vars are merged by key, null removes a key', 'description': 'Change one DNS server, the others are not touched. Turning off a server in use without target → 409 with conflicts.'},
    {'method': 'DELETE', 'path': '/settings/dns_options/servers/{tag}', 'params': {'target': 'tag that takes the references over', 'rebuild': 'true|false'}, 'description': 'Remove one DNS server. In use and no target → 409 with conflicts. Server of a preset → 400 with the exact call that turns it off.'},
    {'method': 'POST', 'path': '/settings/dns_options/servers/move', 'params': {'rebuild': 'true|false'}, 'body': '{"tag":"...","after":"<tag>"|null}', 'description': 'Move one DNS server; null puts it first.'},
    {'method': 'GET', 'path': '/settings/dns_options/rules', 'description': 'DNS rules in order: {rules:[{key,index,kind,name,enabled,record}]}'},
    {'method': 'GET', 'path': '/settings/dns_options/rules/{key}', 'description': 'One DNS rule by key; a name or a preset ref works if only one rule has it, else 409 with conflicts.'},
    {'method': 'POST', 'path': '/settings/dns_options/rules', 'params': {'rebuild': 'true|false'}, 'body': 'One record: {kind:user,name,body:{...,server}}', 'description': 'Add one DNS rule, first or after "after":"<key>".'},
    {'method': 'PATCH', 'path': '/settings/dns_options/rules/{key}', 'params': {'rebuild': 'true|false'}, 'body': 'Any subset: {name,enabled,body}; body is merged by key, null removes a key', 'description': 'Change one DNS rule, the others are not touched. A new name or body gives a new key, see the reply.'},
    {'method': 'DELETE', 'path': '/settings/dns_options/rules/{key}', 'params': {'rebuild': 'true|false'}, 'description': 'Remove one DNS rule. Rule of a preset → 400 with the exact call that turns it off.'},
    {'method': 'POST', 'path': '/settings/dns_options/rules/move', 'params': {'rebuild': 'true|false'}, 'body': '{"rule":"<key>","after":"<key>"|null}', 'description': 'Move one DNS rule; null puts it first. Rules of presets move as one group.'},
    {'method': 'PUT', 'path': '/settings/dns_options/servers', 'body': '{"servers":[{kind,tag?,ref?,enabled,body?}]}', 'description': 'DELETES every DNS server not in the body (reply: removed); for one server use PATCH/POST/DELETE (storage records; kind user|preset|template, other forms → 400)'},
    {'method': 'PUT', 'path': '/settings/dns_options/rules', 'body': '{"rules":[{kind,name?,ref?,enabled,body?}]}', 'description': 'DELETES every DNS rule not in the body (reply: removed); for one rule use PATCH/POST/DELETE (storage records; kind user|preset|srs|template, other forms → 400)'},
    {'method': 'GET', 'path': '/settings/core_logs_enabled', 'description': 'Whether sing-box logs are forwarded into /logs/core'},
    {'method': 'PUT', 'path': '/settings/core_logs_enabled', 'body': '{"enabled":true|false}', 'description': 'Toggle core-log forwarding (default false)'},
    {'method': 'GET', 'path': '/settings/core_logs_verbose', 'description': 'Whether TRACE/DEBUG core lines pass the volume filter'},
    {'method': 'PUT', 'path': '/settings/core_logs_verbose', 'body': '{"enabled":true|false}', 'description': 'Live toggle for TRACE/DEBUG pass-through (no restart needed)'},
    {'method': 'PUT', 'path': '/settings/config_locked', 'body': '{"locked":true|false}', 'description': 'Toggle auto-rebuild lock — true pins config from UI rebuilds'},
    {'method': 'GET', 'path': '/settings/vpn/allow_bypass', 'description': 'VpnService.Builder.allowBypass() state'},
    {'method': 'PUT', 'path': '/settings/vpn/allow_bypass', 'body': '{"enabled":true|false}', 'description': 'Toggle allowBypass — apply on next establish()'},
    {'method': 'GET', 'path': '/settings/app', 'description': 'App settings: {auto_start, notification_stop, notification_restart, notification_send, memory_limit, theme}'},
    {'method': 'PUT', 'path': '/settings/app', 'body': 'Any subset: {auto_start:bool, notification_stop|notification_restart|notification_send:bool, memory_limit:"auto|200|384|512|768", theme:"system|light|dark"}', 'description': 'Applied at once'},
    {'method': 'GET', 'path': '/settings/vpn/allow_tailscale_ssh', 'description': 'May a Tailscale server run its SSH server (ssh_server.enabled) on this device; off by default'},
    {'method': 'PUT', 'path': '/settings/vpn/allow_tailscale_ssh', 'body': '{"enabled":true|false}', 'description': 'Allow or forbid the Tailscale SSH server — applies after a VPN restart; not in backups, snapshots or workspaces'},
    {'method': 'GET', 'path': '/settings/vpn/keep_on_exit', 'description': 'keep-VPN-on-app-exit state'},
    {'method': 'PUT', 'path': '/settings/vpn/keep_on_exit', 'body': '{"enabled":true|false}', 'description': 'Toggle keep-on-exit'},
    {'method': 'GET', 'path': '/settings/vpn/background_mode', 'description': 'tunnel sleep mode (never|lazy|always)'},
    {'method': 'PUT', 'path': '/settings/vpn/background_mode', 'body': '{"mode":"never|lazy|always"}', 'description': 'Set tunnel sleep mode — apply on next VPN connect'},
    // Backup
    {'method': 'GET', 'path': '/backup/export', 'params': {'include': 'storage,vpn_settings (default both)', 'from': 'v0_bak (storage from lxbox_settings.json.v0.bak, 404 without a copy)'}, 'description': 'Pure-data snapshot (no diag noise)'},
    {'method': 'POST', 'path': '/backup/import', 'params': {'merge': 'true|false', 'rebuild': 'true|false'}, 'body': '{storage?, vpn_settings?}', 'description': 'Restore from a WHOLE export. merge=false replaces everything, a record with a part of its fields loses the rest; merge=true only adds what is missing. To change one record use its PATCH. Nothing in the body (no storage and no vpn_settings, or an empty storage) → 400, nothing changes. A storage block without storage_version is migrated (applied.migrated, applied.migration); unknown keys and settings with a value outside the closed list are not applied and are listed (applied.dropped_keys)'},
    // Action additions
    {'method': 'POST', 'path': '/action/preview-empty-state', 'params': {'on': 'true|false'}, 'description': 'Toggle empty-state preview in HomeScreen UI without losing data'},
  ],
  'errors': {
    'envelope': '{"error": {"code": "...", "message": "..."}}',
    'dropped': 'optional top-level array next to "error" on a rejected POST /subs (400): parse reasons {code, path, value, title_en}',
    // Ключи — строки: JsonEncoder требует String-ключи (int-ключи роняли
    // весь /help?format=json на "Converting object ... failed: _ConstMap").
    'codes': {
      '400': 'BadRequest',
      '401': 'Unauthorized (no/wrong token)',
      '403': 'Forbidden (Host check)',
      '404': 'NotFound',
      '409': 'Conflict (state precondition fail)',
      '500': 'Internal',
    },
  },
  'notes': [
    'A body field the route would not apply → 400 that names it, nothing is written. A GET answer can be sent back to PATCH/PUT of the same record. Not covered: keys inside storage / vpn_settings of /backup/import (listed in the answer) and /impair/{tag}/set',
    'Emoji in URL path (✨auto etc.) — must be URL-encoded',
    'Subscription URLs masked default; ?reveal=true for full URL',
    '/rules CRUD: snake_case both ways (domain_suffixes, preset_id, vars_values, dns.server_tag)',
    '/rules resolve option: {only, strategy, server_tag, disable_cache, disable_optimistic_cache, rewrite_ttl, timeout, client_subnet}; null clears',
    'Timestamps — ISO-8601 UTC',
    '`?rebuild=true` on /rules write → automatically rebuild-config',
  ],
};
