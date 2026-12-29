/// Полные имена серверов и наборов пресета в правилах.
///
/// Сервер и набор пресета зовутся `<preset_id>:<тег>` (`ru-direct:yandex_doh`).
/// Решение владельца 29.12.2026: в правиле хранится только полное имя, сборка
/// коротких не угадывает. Однозначное короткое имя заменяется полным при
/// сохранении и один раз в уже сохранённых настройках ([migratePresetNames]).
library;

import 'dart:convert';

import '../../models/codec/rule_record.dart';
import '../../models/custom_rule.dart';
import '../../models/parser_config.dart';
import '../app_log.dart';
import '../builder/post_steps.dart' show customRuleAxisTags;
import '../json_clone.dart' show deepCloneJson;
import '../settings_storage.dart';
import 'dns_server_links.dart';

/// Имя в правиле, которое не удалось понять. [variants] пуст — такого имени
/// нет нигде, иначе оно есть в нескольких пресетах.
typedef UnclearName = ({bool isServer, String name, List<String> variants});

/// Все имена одного рода: свои и пресетов шаблона, включённых и нет.
class KnownNames {
  KnownNames({required Iterable<String> own, required Iterable<String> preset})
      : own = own.toSet(),
        preset = preset.toSet();

  final Set<String> own;
  final Set<String> preset;

  bool has(String name) => own.contains(name) || preset.contains(name);

  /// Полные имена, на которые может указывать короткое [name].
  List<String> variants(String name) =>
      [for (final t in preset) if (shortOf(t) == name) t];

  /// Полное имя: само [name], если оно есть, либо единственный вариант.
  /// Своё имя главнее, в том числе выключенного сервера или правила.
  String? fullOf(String name) {
    if (has(name)) return name;
    final found = variants(name);
    return found.length == 1 ? found.single : null;
  }

  static String shortOf(String full) => full.substring(full.indexOf(':') + 1);
}

class PresetFullNames {
  const PresetFullNames({required this.servers, required this.ruleSets});

  factory PresetFullNames.of(DnsServerLinks links) {
    final template = links.template;
    Set<String> declared(
            List<Map<String, dynamic>> Function(SelectableRule) of) =>
        {
          for (final p in template.selectableRules)
            if (p.presetId.isNotEmpty)
              for (final e in of(p))
                if (e['tag'] case final String t
                    when t.isNotEmpty && !t.contains('@'))
                  '${p.presetId}:$t',
        };
    final serverTags = {
      ...declared((p) => p.dnsServers),
      for (final p in links.presetDns.values)
        for (final s in p.servers)
          if (s['tag'] case final String t) t,
    };
    final route = template.config['route'];
    final templateSets = [
      if (route is Map && route['rule_set'] is List)
        for (final rs in route['rule_set'] as List)
          if (rs is Map && rs['tag'] is String) rs['tag'] as String,
    ];
    final axis = customRuleAxisTags(links.customRules,
        takenTags: templateSets, presets: template.selectableRules);
    return PresetFullNames(
      servers: KnownNames(
        own: [
          for (final s in links.servers)
            if (DnsServerLinks.tagOf(s) case final t
                when t.isNotEmpty && !serverTags.contains(t))
              t,
        ],
        preset: serverTags,
      ),
      ruleSets: KnownNames(
        own: [
          ...templateSets,
          for (final t in axis.values) ...[
            ...t.refTags.values,
            ...t.inlineTags.values,
          ],
          // Набор DNS-правила со скачанным файлом зовётся его именем.
          for (final r in links.rules)
            if (r is Map && r['kind'] == 'srs')
              switch (r['name']) {
                final String n when n.isNotEmpty => n,
                _ => 'dns_srs_${r['id']}',
              },
        ],
        preset: declared((p) => p.ruleSets),
      ),
    );
  }

  static Future<PresetFullNames> load() async =>
      PresetFullNames.of(await DnsServerLinks.load(null));

  final KnownNames servers;
  final KnownNames ruleSets;

  /// Те же имена, где свои серверы — [tags]: список на экране бывает новее
  /// сохранённого, а файл приносит серверы вместе с правилами.
  PresetFullNames withServers(Iterable<String> tags) => PresetFullNames(
        servers: KnownNames(
          own: tags.where((t) => !servers.preset.contains(t)),
          preset: servers.preset,
        ),
        ruleSets: ruleSets,
      );

  /// Полные имена в теле DNS-правила или правила маршрута [body] — на месте.
  /// Ответ — имена, которые не удалось понять.
  List<UnclearName> complete(Object? body) {
    final unclear = <UnclearName>[];
    Object? named(Object? v, KnownNames known, {required bool isServer}) {
      if (v is List) {
        return [for (final x in v) named(x, known, isServer: isServer)];
      }
      if (v is! String || v.isEmpty) return v;
      final full = known.fullOf(v);
      if (full == null) {
        unclear.add((isServer: isServer, name: v, variants: known.variants(v)));
      }
      return full ?? v;
    }

    void walk(Object? v) {
      if (v is List) return v.forEach(walk);
      if (v is! Map) return;
      if (v['rule_set'] != null) {
        v['rule_set'] = named(v['rule_set'], ruleSets, isServer: false);
      }
      if (v['server'] is String) {
        v['server'] = named(v['server'], servers, isServer: true);
      }
      walk(v['rules']);
    }

    walk(body);
    return unclear;
  }

  /// Запись DNS-правила [record] с полными именами — на месте.
  List<UnclearName> completeDnsRecord(Map<dynamic, dynamic> record) => [
        if (record['kind'] == 'srs' && record['server'] is String)
          ...complete(record),
        ...complete(record['body']),
        ...complete(record['rule']),
      ];

  /// Правило маршрута с полными именами; непонятые остаются как есть.
  CustomRule completeRule(CustomRule r) {
    if (r is CustomRulePreset) return r;
    var next = r;
    final record = ruleToRecord(r);
    final body = deepCloneJson(record['body']);
    complete(body);
    if (jsonEncode(body) != jsonEncode(record['body'])) {
      next = ruleFromRecord({...record, 'body': body}, unknownAsVerbatim: true)
              .value ??
          r;
    }
    if (next is! CustomRuleTree) return next;
    String? moved(String? tag) {
      if (tag == null || tag.isEmpty) return null;
      final full = servers.fullOf(tag);
      return full == tag ? null : full;
    }

    final dns = moved(next.dns?.serverTag);
    final resolve = moved(next.resolve?.serverTag);
    if (dns == null && resolve == null) return next;
    return next.copyWith(
      dns: dns == null ? null : next.dns!.copyWith(serverTag: dns),
      resolve:
          resolve == null ? null : next.resolve!.copyWith(serverTag: resolve),
    );
  }
}

/// Правило из редактора с полными именами. Имена вписывают руками только в
/// JSON, поэтому у остальных правил списки не читаются. Не прочитались —
/// правило остаётся как есть: сохранённое человеком не теряется.
Future<CustomRule> withFullPresetNames(CustomRule rule) async {
  if (rule is CustomRulePreset) return rule;
  final body = jsonEncode(ruleToRecord(rule)['body']);
  if (!body.contains('"rule_set"') && !body.contains('"server"')) return rule;
  try {
    return (await PresetFullNames.load()).completeRule(rule);
  } catch (e) {
    AppLog.I.warning('Rule "${rule.name}": names of presets not checked: $e');
    return rule;
  }
}

/// Один раз переписать однозначные короткие имена в сохранённых настройках на
/// полные; неоднозначные и пропавшие остаются. [always] — и после того, как
/// это уже сделано: настройки пришли из копии.
Future<void> migratePresetNames({bool always = false}) async {
  if (!always && await SettingsStorage.presetNamesFull()) return;
  final links = await DnsServerLinks.load(null);
  final names = PresetFullNames.of(links);
  var changed = 0;
  var servers = false;
  for (final full in names.servers.preset) {
    final short = KnownNames.shortOf(full);
    if (names.servers.fullOf(short) != full) continue;
    for (final l in links.visit(short, to: full)) {
      if (l.fixed) continue;
      changed++;
      servers |= l.kind == 'dns_group' || l.kind == 'dns_server';
    }
  }
  changed += links.updateRules(names.completeRule);
  for (final r in links.rules) {
    if (r is! Map) continue;
    final was = jsonEncode(r);
    names.completeDnsRecord(r);
    if (jsonEncode(r) != was) changed++;
  }
  if (changed > 0) {
    await links.save(servers: servers, rules: true);
    SettingsStorage.markConfigDirty();
    AppLog.I.info('Rules: $changed short names of preset DNS servers and '
        'rule sets replaced with full ones');
  }
  await SettingsStorage.markPresetNamesFull();
}
