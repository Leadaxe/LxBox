import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart';

import '../../config/consts.dart';
import '../../models/custom_rule.dart';
import '../../models/dns_ref.dart';
import '../../models/parser_config.dart';
import '../../models/source_chain.dart' show kChainOutboundType;
import '../../models/node_warning.dart' show RegistryWarning;
import '../../models/tls_policy.dart';
import '../contract/body_edit.dart' show editBodyPath;
import '../contract/body_sanitizer.dart'
    show coreAtLeast, coreKnownAtLeast, fieldAllowedOn;
import '../contract/successor.dart' show bothTlsFragments;
import '../app_log.dart';
import '../core_duration.dart';
import '../dns/dns_server_holds.dart'
    show DnsHoldKind, DnsServerHold, dnsServerListHolds;
import '../json_clone.dart';
import '../parser/uri_utils.dart' show isValidRealityPublicKey;
import '../parser/utls_fingerprint.dart';
import '../settings_storage.dart' show SettingsStorage, TunAppsConfig;
import 'core_chain_capability.dart'
    show coreSupportsDnsGroupHosts, kDnsGroupHostsMinCoreVersion;
import 'detour_yields.dart' show yieldToBuildDetour;
import 'dns_ip_rules.dart' show dnsEntryName, dnsRulesDisableAddressFilter;
import 'domain_resolver_ref.dart';
import 'handshake_detour.dart';
import 'if_engine.dart' show Dropped, walk;
import 'preset_expand.dart';
import '../../models/rule_tree.dart';
import '../contract/rule_conditions.dart';
import 'rule_origins.dart';
import 'rule_set_registry.dart';
import 'rule_tree_emit.dart';
import 'rule_tree_tags.dart';
import '../tun_route_exclude.dart';
import 'server_list_build.dart' show groupDefaultDropped;
import 'tailscale_direct_detour.dart' show innerDetoursOf, removeInnerDetour;

// Barrel stitching the post-step part files into one library via `part`/`part of`.
// Каждый part = один шаг sing-box config post-processing'а.
//
//   - tls_transforms.dart — applyMixedCaseSni / applyTlsFragment (§028)
//   - tun_packages.dart   — applyTunPackages (§046)
//   - heal_tun_route_exclude.dart — «Bypass the tunnel»: не-CIDR и адрес
//                           самого TUN снимаются (§691)
//   - dns_rules.dart      — applyCustomDns / resolveDnsRulesList (§061+§033)
//   - custom_rules.dart   — applyPresetBundles / applyCustomRules /
//                           applyAllCustomRules / _outboundToRoute (§030+§062)
//   - dns_servers.dart    — resolveDnsServersList / resolveDnsServersBodies
//                           (§043+§044)
//   - heal_detour_dropped_dns.dart — ссылки на DNS-серверы, выпавшие из-за
//                           висячего detour (§441/§443, SPEC 129 Н10)
part 'post_steps/tls_transforms.dart';
part 'post_steps/tun_packages.dart';
part 'post_steps/heal_tun_route_exclude.dart';
part 'post_steps/dns_rules.dart';
part 'post_steps/custom_rules.dart';
part 'post_steps/dns_servers.dart';
part 'post_steps/heal_dangling_resolve_servers.dart';
part 'post_steps/heal_core_strict_options.dart';
part 'post_steps/heal_dangling_dns_resolvers.dart';
part 'post_steps/heal_dangling_dns_server_resolver.dart';
part 'post_steps/heal_detour_dropped_dns.dart';
part 'post_steps/heal_legacy_dns_strategy.dart';
part 'post_steps/heal_unknown_utls_fingerprints.dart';
part 'post_steps/heal_invalid_reality.dart';
part 'post_steps/sanitize_outbound_graph.dart';
part 'post_steps/drop_dangling_rule_targets.dart';
part 'post_steps/sanitize_urltest_timings.dart';
