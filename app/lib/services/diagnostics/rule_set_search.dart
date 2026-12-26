import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../models/custom_rule.dart';
import '../../models/parser_config.dart';
import '../../models/preset_rule_set.dart';
import '../../vpn/box_vpn_client.dart' show BoxVpnClient, RuleSetInspectResult;
import '../builder/preset_expand.dart' show presetVarsMap;
import '../rule_display_names.dart';
import '../rule_set_downloader.dart';
import '../settings_storage.dart';
import '../storage_migration/rule_set_cache_ids.dart';
import '../template_loader.dart';
import 'net_target.dart';
import 'rule_set_match.dart';

/// Правило, которому принадлежит набор.
typedef RuleSetOwner = ({
  String name,
  bool enabled,
  String action,
  String? direction,
});

/// Правило конфига, у которого имени нет, в ответе Debug API.
final unnamedRuleRe = RegExp(r'^unnamed rule \(route\[\d+\]\)$');

/// Один набор: файл в кэше, [inline] — правила лежат в конфиге. Ни того, ни
/// другого — не скачан.
class RuleSetSource {
  RuleSetSource(this.name, {this.path, this.inline, this.updatedAt});
  final String name;
  final String? path;
  final String? inline;
  final DateTime? updatedAt;
  final List<RuleSetOwner> rules = [];

  /// Тег в конфиге, если набор там есть и его использует хоть одно правило:
  /// остальные ядро выгружает и о них не говорит.
  String? liveTag;
}

enum RuleSetSkipReason {
  notDownloaded('not_downloaded'),
  unreadable('unreadable'),
  tooLarge('too_large');

  const RuleSetSkipReason(this.wire);
  final String wire;
}

/// [ip] — совпал не домен, а этот его адрес (или сам искомый IP).
typedef RuleSetHit = ({RuleSetSource set, String? ip, bool conditional});

class RuleSetSearchResult {
  const RuleSetSearchResult({
    required this.target,
    this.matches = const [],
    this.checked = 0,
    this.skipped = const [],
    this.dnsError = '',
  });
  final NetTarget target;
  final List<RuleSetHit> matches;
  final int checked;
  final List<({RuleSetSource set, RuleSetSkipReason reason})> skipped;

  /// DNS не ответил: сверен только домен.
  final String dnsError;
}

typedef RuleSetReader = Future<RuleSetInspectResult> Function(String path);

Future<RuleSetInspectResult> _readByCore(String path) =>
    BoxVpnClient.I.inspectRuleSet(path, limit: kRuleSetSearchLimit);

/// В каких из [sources] лежит [target]: домен сам и отдельно по его адресам.
Future<RuleSetSearchResult> searchRuleSets(
  NetTarget target,
  List<RuleSetSource> sources, {
  required Future<List<InternetAddress>> Function(String domain) resolve,
  RuleSetReader read = _readByCore,
  Future<Set<String>?> Function(NetTarget target)? askCore,
}) async {
  var dnsError = '';
  // Адреса домена спрашиваются, только когда без них ответа набора нет.
  List<NetTarget>? asked;
  Future<List<NetTarget>> withAddresses() async {
    if (asked case final done?) return done;
    var ips = const <InternetAddress>[];
    if (!target.isIp) {
      try {
        ips = await resolve(target.value);
      } catch (e) {
        dnsError = switch (e) {
          SocketException(:final osError?) => osError.message,
          SocketException(:final message) => message,
          _ => 'DNS did not answer',
        };
      }
    }
    return asked = [target, for (final a in ips) NetTarget(a.address, ip: a)];
  }

  final live = <String, Set<String>?>{};
  // Набор прочитан не целиком: лежит ли в нём адрес, знает ядро.
  Future<(bool known, NetTarget? hit)> byCore(RuleSetSource s) async {
    final tag = s.liveTag;
    if (askCore == null || tag == null) return (false, null);
    // Домен ядро сверяет вместе с его адресами: сначала сами адреса.
    for (final t in (await withAddresses()).reversed) {
      if (!live.containsKey(t.value)) live[t.value] = await askCore(t);
      final tags = live[t.value];
      if (tags == null) return (false, null);
      if (tags.contains(tag)) return (true, t);
    }
    return (true, null);
  }

  final matches = <RuleSetHit>[];
  final skipped = <({RuleSetSource set, RuleSetSkipReason reason})>[];
  var checked = 0;
  for (final s in sources) {
    void skip(RuleSetSkipReason why) => skipped.add((set: s, reason: why));
    var json = s.inline;
    if (json == null) {
      final path = s.path;
      if (path == null) {
        skip(RuleSetSkipReason.notDownloaded);
        continue;
      }
      json = (await read(path)).json;
      if (json == null) {
        skip(RuleSetSkipReason.unreadable);
        continue;
      }
    }
    var targets = [target];
    List<RuleSetVerdict> verdicts;
    try {
      verdicts = await _verdicts(json, targets);
      if (verdicts.single != RuleSetVerdict.yes &&
          (json.contains('"ip_cidr') ||
              verdicts.single == RuleSetVerdict.tooLarge)) {
        targets = await withAddresses();
        if (targets.length > 1) verdicts = await _verdicts(json, targets);
      }
    } catch (_) {
      skip(RuleSetSkipReason.unreadable);
      continue;
    }
    // Точное совпадение любого из адресов важнее совпадения «при условии».
    var at = verdicts.indexOf(RuleSetVerdict.yes);
    final conditional = at < 0;
    if (at < 0) {
      if (verdicts.contains(RuleSetVerdict.tooLarge)) {
        final (known, hit) = await byCore(s);
        if (!known) {
          skip(RuleSetSkipReason.tooLarge);
          continue;
        }
        checked++;
        if (hit != null) {
          matches.add(
              (set: s, ip: hit.isIp ? hit.value : null, conditional: false));
        }
        continue;
      }
      at = verdicts.indexOf(RuleSetVerdict.conditional);
    }
    checked++;
    if (at < 0) continue;
    matches.add((
      set: s,
      ip: targets[at].isIp ? targets[at].value : null,
      conditional: conditional,
    ));
  }
  return RuleSetSearchResult(
    target: target,
    matches: matches,
    checked: checked,
    skipped: skipped,
    dnsError: dnsError,
  );
}

Future<List<RuleSetVerdict>> _verdicts(String json, List<NetTarget> targets) {
  List<RuleSetVerdict> run() => matchRuleSetJsonAll(json, targets);
  return json.length < 200000 ? Future.sync(run) : Isolate.run(run);
}

/// Все наборы приложения: правила человека и пресеты, включённые и нет, и
/// наборы конфига, которых среди них нет (правила подписок, JSON).
Future<List<RuleSetSource>> collectRuleSets({
  Map<String, dynamic> config = const {},
}) async {
  final rules = await SettingsStorage.getCustomRules();
  await migrateRuleSetCacheIds(rules);
  final template = await TemplateLoader.load();
  final vars = await SettingsStorage.getAllVars();
  final names = ruleDisplayNames(rules, template);
  final byFile = <String, RuleSetSource>{};

  Future<RuleSetSource> file(String cacheId, String name) async =>
      byFile[cacheId] ??= RuleSetSource(
        name,
        path: await RuleSetDownloader.cachedPath(cacheId),
        updatedAt: await RuleSetDownloader.lastUpdated(cacheId),
      );

  for (var i = 0; i < rules.length; i++) {
    final r = rules[i];
    if (r is CustomRulePreset) {
      SelectableRule? preset;
      for (final p in template.selectableRules) {
        if (p.presetId == r.presetId) preset = p;
      }
      if (preset == null) continue;
      final owner = _ownerOfPreset(r, preset, names[i], vars);
      for (final rs in remoteRuleSetsOfPreset(preset, r, vars)) {
        final id = RuleSetDownloader.presetCacheId(r.presetId, rs.tag);
        (await file(id, rs.tag)).rules.add(owner);
      }
    } else {
      final owner = _ownerOf(r, names[i], r.outbound);
      final refs = r.allRefs;
      for (var k = 0; k < refs.length; k++) {
        (await file(r.cacheIds[k], _refName(refs[k]))).rules.add(owner);
      }
    }
  }

  final byPath = {
    for (final s in byFile.values)
      ?s.path: s,
  };
  final out = [...byFile.values];
  final route = config['route'];
  final sets = route is Map ? route['rule_set'] : null;
  for (final rs in sets is List ? sets : const []) {
    if (rs is! Map || rs['tag'] is! String) continue;
    final tag = rs['tag'] as String;
    final path = rs['path'];
    final inline = rs['rules'];
    final owners = _ownersInConfig(route as Map, tag);
    final known = byPath[path];
    final source = known ??
        (RuleSetSource(
          tag,
          path: path is String && File(path).existsSync() ? path : null,
          inline: inline is List ? jsonEncode({'rules': inline}) : null,
        )..rules.addAll(owners));
    if (owners.isNotEmpty) source.liveTag = tag;
    if (known == null) out.add(source);
  }
  return out;
}

String _refName(String ref) {
  final path = Uri.tryParse(ref)?.pathSegments ?? const <String>[];
  final last = path.isEmpty ? ref : path.last;
  return last.replaceFirst(RegExp(r'\.(srs|json)$', caseSensitive: false), '');
}

RuleSetOwner _ownerOf(CustomRule r, String name, String out) {
  final reject = out == kOutboundReject || out == 'drop';
  return (
    name: name,
    enabled: r.enabled,
    action: reject ? 'reject' : 'route',
    direction: reject || out.isEmpty ? null : out,
  );
}

/// Куда ведёт пресет: выбор человека, иначе значение шаблона.
RuleSetOwner _ownerOfPreset(CustomRulePreset r, SelectableRule preset,
    String name, Map<String, String> vars) {
  var out = r.outbound;
  if (out.isEmpty) {
    out = presetVarsMap(r, preset, globalVars: vars).vars['outbound'] ?? '';
  }
  if (out.isEmpty && preset.rules.isNotEmpty) {
    final first = preset.rules.first;
    final to = first['outbound'];
    out = first['action'] == 'reject'
        ? kOutboundReject
        : to is String && !to.startsWith('@')
            ? to
            : '';
  }
  return _ownerOf(r, name, out);
}

/// Правила конфига, которые называют набор [tag]: имени у них нет.
List<RuleSetOwner> _ownersInConfig(Map route, String tag) {
  bool names(Object? r) =>
      r is Map &&
      (r['rule_set'] == tag ||
          (r['rule_set'] is List && (r['rule_set'] as List).contains(tag)) ||
          (r['rules'] is List && (r['rules'] as List).any(names)));
  final rules = route['rules'];
  return [
    for (final (i, r) in (rules is List ? rules : const []).indexed)
      if (names(r))
        (
          name: 'unnamed rule (route[$i])',
          enabled: true,
          action: '${(r as Map)['action'] ?? 'route'}',
          direction: r['outbound'] is String ? r['outbound'] as String : null,
        ),
  ];
}

/// Диапазоны FakeIP из [config].
List<String> fakeIpRanges(Map<String, dynamic> config) {
  final dns = config['dns'];
  final servers = dns is Map ? dns['servers'] : null;
  return [
    for (final s in servers is List ? servers : const [])
      if (s is Map && s['type'] == 'fakeip')
        for (final k in const ['inet4_range', 'inet6_range'])
          if (s[k] is String) s[k] as String,
  ];
}
