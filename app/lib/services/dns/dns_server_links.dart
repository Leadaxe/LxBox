/// Все места настроек, где назван DNS-сервер, и перевод их на другой.
///
/// Один обход [DnsServerLinks.visit] и находит ссылки, и переводит их: что
/// перечислено в отказе, то и переедет. Записи `dns.servers[]` и `dns.rules[]`
/// правятся как лежат в хранилище — ключи, которых кодек не знает, остаются.
library;

import 'dart:convert';

import '../../controllers/subscription_controller.dart';
import '../../models/codec/dns_record.dart';
import '../../models/custom_rule.dart';
import '../../models/mixin.dart';
import '../../models/node_spec.dart';
import '../../models/parser_config.dart';
import '../../models/server_list.dart';
import '../../models/template_vars.dart';
import '../../models/ui_msg.dart';
import '../builder/domain_resolver_ref.dart';
import '../builder/post_steps.dart'
    show presetDnsEnableVar, resolveTemplateDnsServerBody;
import '../preset_nodes_view.dart';
import '../settings_storage.dart';
import '../template_loader.dart';
import 'dns_server_holds.dart';

/// Какой сервер может встать на место ссылки: в резолверах ядро не принимает
/// `fakeip` и `hosts`, в ключе `hosts` группы — только `hosts`.
enum DnsLinkNeed { any, resolver, hosts }

class DnsServerLink {
  const DnsServerLink(this.kind, this.name,
      {this.need = DnsLinkNeed.any, this.fixed = false});

  /// `dns_final`, `dns_default_domain_resolver`, `dns_rule`, `rule`,
  /// `dns_group`, `dns_server`, `node`, `mixin`, `preset`.
  final String kind;
  final String name;
  final DnsLinkNeed need;

  /// Стоит в шаблоне приложения или приходит из подписки: перевести нельзя.
  final bool fixed;

  Map<String, Object?> toJson() => {
        'kind': kind,
        if (name.isNotEmpty) 'name': name,
        if (fixed) 'fixed': true,
      };
}

class DnsServerLinks {
  DnsServerLinks._({
    required this.template,
    required this.servers,
    required this.rules,
    required this.customRules,
    required this.presetDns,
    required Map<String, String> vars,
    required List<Mixin> mixins,
    required SubscriptionController? sub,
  })  : _vars = vars,
        _mixins = mixins,
        _sub = sub;

  static Future<DnsServerLinks> load(SubscriptionController? sub) async {
    final template = await TemplateLoader.load();
    final customRules = await SettingsStorage.getCustomRules();
    var servers = await SettingsStorage.dnsRecords('servers');
    if (!await SettingsStorage.hasDnsServersList()) {
      // Список ещё не создан. Записать в него одну запись значило бы лишить
      // человека серверов шаблона: сборка заводит их, только пока списка нет.
      servers = [
        for (final s in template.dnsOptionsModel.servers)
          {'kind': 'template', 'tag': s.tag, 'enabled': s.enabled},
      ];
    }
    return DnsServerLinks._(
      template: template,
      servers: servers,
      rules: await SettingsStorage.dnsRecords('rules'),
      customRules: customRules,
      // Пресет с выключенным DNS в конфиг не даёт ни серверов, ни правил.
      presetDns: activePresetDns(
        [
          for (final r in customRules)
            if (r is CustomRulePreset &&
                template.selectableRules.any((p) =>
                    p.presetId == r.presetId && presetDnsEnableVar(r, p)))
              r,
        ],
        template.selectableRules,
        nodes: sub == null
            ? const []
            : presetNodesForView(
                [for (final e in sub.entries) e.list],
                nodeTypes: presetLoopNodeTypes(template.selectableRules),
                lastEmittedTagMap: sub.lastEmittedTagMap,
              ),
      ),
      vars: await SettingsStorage.getAllVars(),
      mixins: await SettingsStorage.getMixins(),
      sub: sub,
    );
  }

  final WizardTemplate template;

  /// Записи хранилища в его порядке; меняются на месте, пишет [save].
  final List<Object?> servers;
  final List<Object?> rules;
  List<CustomRule> customRules;
  final Map<
      String,
      ({
        List<Map<String, dynamic>> servers,
        List<Map<String, dynamic>> rules
      })> presetDns;

  final Map<String, String> _vars;
  List<Mixin> _mixins;
  final SubscriptionController? _sub;

  final _changedVars = <String>{};
  var _rulesChanged = false;
  var _mixinsChanged = false;
  final _nodeEdits = <Future<UiMsg?> Function()>[];

  late final Map<String, Map<String, dynamic>> _presetBodies = {
    for (final p in presetDns.values)
      for (final s in p.servers)
        if (s['tag'] case final String tag when tag.isNotEmpty) tag: s,
  };

  late final _wrappers = template.dnsOptionsModel.wrappersByTag;

  static String tagOf(Object? record) => record is Map
      ? dnsServerFromRecord(record.cast<String, dynamic>()).value?.tag ?? ''
      : '';

  static bool isOn(Object? record) =>
      record is Map && record['enabled'] != false;

  int indexOf(String tag) => servers.indexWhere((s) => tagOf(s) == tag);

  /// Сервер включённого пресета: приложение держит его в списке само.
  bool isPreset(String tag) => _presetBodies.containsKey(tag);

  /// `preset_id` пресета, который даёт сервер [tag].
  String? presetOf(String tag) => presetDns.entries
      .where((e) => e.value.servers.any((s) => s['tag'] == tag))
      .firstOrNull
      ?.key;

  /// Тело сервера, каким его увидит ядро; `null` — такого сервера не будет.
  Map<String, dynamic>? bodyOf(Object? record) {
    if (record is! Map) return null;
    final tag = tagOf(record);
    return switch (record['kind']) {
      'user' when record['body'] is Map =>
        (record['body'] as Map).cast<String, dynamic>(),
      'preset' => _presetBodies[tag],
      'template' when _wrappers[tag] != null => resolveTemplateDnsServerBody(
          _wrappers[tag]!,
          varValues: record['vars'] is Map
              ? (record['vars'] as Map).cast<String, dynamic>()
              : const {},
          globalVars: {
            for (final v in template.vars)
              if (v.name.isNotEmpty) v.name: _vars[v.name] ?? v.defaultValue,
          },
        ),
      _ => null,
    };
  }

  /// Члены группы [body], которые попадут в конфиг, кроме [except].
  Iterable<String> liveMembers(Map<String, dynamic> body, {String? except}) =>
      dnsListableTags(body['servers']).where((m) {
        final i = m == except ? -1 : indexOf(m);
        return i >= 0 && (isOn(servers[i]) || isPreset(m));
      });

  /// Ссылки на [tag]; с [to] они сразу переведены на него. [disabling] —
  /// только те, что ломает выключение: группа выключенного члена пропускает,
  /// выключенные правила серверу не нужны.
  List<DnsServerLink> visit(String tag, {String? to, bool disabling = false}) {
    final out = <DnsServerLink>[];
    bool hit(DnsServerLink link) {
      out.add(link);
      return to != null && !link.fixed;
    }

    for (final (name, kind) in const [
      ('dns_final', 'dns_final'),
      ('dns_default_domain_resolver', 'dns_default_domain_resolver'),
    ]) {
      var value = _vars[name] ?? '';
      if (value.isEmpty) value = template.globalVar(name)?.defaultValue ?? '';
      if (value != tag) continue;
      if (hit(DnsServerLink(kind, '', need: DnsLinkNeed.resolver))) {
        _vars[name] = to!;
        _changedVars.add(name);
      }
    }

    for (final r in rules) {
      if (r is! Map || disabling && r['enabled'] == false) continue;
      final places = [
        if (r['server'] == tag) r,
        for (final k in const ['body', 'rule'])
          if (r[k] case final Map m when m['server'] == tag) m,
      ];
      if (places.isEmpty) continue;
      if (hit(DnsServerLink('dns_rule', '${r['name'] ?? ''}'))) {
        for (final m in places) {
          m['server'] = to;
        }
      }
    }

    _visitServers(tag, to, disabling, hit);
    final viaVars = _visitCustomRules(tag, to, disabling, hit);

    for (final p in presetDns.entries) {
      if (viaVars.contains(p.key)) continue;
      final uses = p.value.rules.any((r) => r['server'] == tag) ||
          p.value.servers.any((s) =>
              s['tag'] != tag &&
              (domainResolverServer(s['domain_resolver']) == tag ||
                  s['type'] == 'group' &&
                      (dnsListableTags(s['servers']).contains(tag) ||
                          dnsListableTags(s['hosts']).contains(tag))));
      if (uses) hit(DnsServerLink('preset', p.key, fixed: true));
    }

    _mixins = [
      for (final m in _mixins)
        () {
          if (disabling && !m.enabled) return m;
          final value = jsonDecode(jsonEncode(m.value));
          final whole = value == tag && _mixinTargetNames(m.target);
          final places = [
            if (whole) (Object? _) {},
            ..._jsonLinks(value, tag, inDns: m.target == 'dns'),
          ];
          if (places.isEmpty ||
              !hit(DnsServerLink('mixin', m.displayName,
                  need: DnsLinkNeed.resolver))) {
            return m;
          }
          for (final set in places) {
            set(to);
          }
          _mixinsChanged = true;
          return m.copyWith(value: whole ? to : value);
        }(),
    ];

    _visitNodes(tag, to, disabling, hit);
    return out;
  }

  void _visitServers(String tag, String? to, bool disabling,
      bool Function(DnsServerLink) hit) {
    for (final s in servers) {
      if (s is! Map) continue;
      final own = tagOf(s);
      final body = bodyOf(s);
      if (own.isEmpty || own == tag || body == null) continue;
      final user = s['kind'] == 'user';

      if (body['type'] == 'group') {
        final member = dnsListableTags(body['servers']).contains(tag);
        // Группа без единого живого члена в конфиг не попадёт.
        final empties = isOn(s) && liveMembers(body, except: tag).isEmpty;
        if (member &&
            (!disabling || empties) &&
            s['kind'] != 'preset' &&
            hit(DnsServerLink('dns_group', own,
                need: DnsLinkNeed.resolver, fixed: !user))) {
          body['servers'] = _swapped(body['servers'], tag, to!, own);
        }
        if (dnsListableTags(body['hosts']).contains(tag) &&
            !disabling &&
            s['kind'] != 'preset' &&
            hit(DnsServerLink('dns_group', own,
                need: DnsLinkNeed.hosts, fixed: !user))) {
          body['hosts'] = _swapped(body['hosts'], tag, to!, own);
        }
      }

      if (domainResolverServer(body['domain_resolver']) != tag) continue;
      if (user) {
        if (hit(DnsServerLink('dns_server', own,
            need: DnsLinkNeed.resolver))) {
          body['domain_resolver'] =
              withDomainResolverServer(body['domain_resolver'], to!);
        }
      } else if (s['kind'] == 'template') {
        final stored = s['vars'] is Map ? s['vars'] as Map : const {};
        final names = [
          for (final v in template.dnsOptionsModel.servers
              .firstWhere((e) => e.tag == own)
              .vars)
            if (v.type == 'dns_servers' &&
                ('${stored[v.name] ?? ''}'.trim().isEmpty
                        ? v.defaultValue
                        : '${stored[v.name]}'.trim()) ==
                    tag)
              v.name,
        ];
        if (hit(DnsServerLink('dns_server', own,
            need: DnsLinkNeed.resolver, fixed: names.isEmpty))) {
          s['vars'] = <String, dynamic>{
            ...stored.cast<String, dynamic>(),
            for (final n in names) n: to,
          };
        }
      }
    }
  }

  static Object _swapped(Object? value, String tag, String to, String self) {
    if (value is String) return to;
    final out = <Object?>[];
    for (final m in value as List) {
      final next = m == tag ? to : m;
      if (next != self && !out.contains(next)) out.add(next);
    }
    return out;
  }

  /// Возвращает пресеты, у которых сервер назван переменной правила.
  Set<String> _visitCustomRules(String tag, String? to, bool disabling,
      bool Function(DnsServerLink) hit) {
    final viaVars = <String>{};
    customRules = [
      for (final r in customRules)
        () {
          if (disabling && !r.enabled) return r;
          final name = r.name.isNotEmpty ? r.name : r.id;
          CustomRule changed(CustomRule next) {
            _rulesChanged = true;
            return next;
          }

          switch (r) {
            case CustomRuleTree():
              final dns = r.dns?.serverTag == tag &&
                  (!disabling || r.dnsMirrorActive);
              final resolve = r.resolve?.serverTag == tag;
              if (!dns && !resolve ||
                  !hit(DnsServerLink('rule', name,
                      need: resolve
                          ? DnsLinkNeed.resolver
                          : DnsLinkNeed.any))) {
                return r;
              }
              return changed(r.copyWith(
                dns: dns ? r.dns!.copyWith(serverTag: to) : null,
                resolve: resolve ? r.resolve!.copyWith(serverTag: to) : null,
              ));
            case CustomRulePreset():
              final decls = template.selectableRules
                  .where((p) => p.presetId == r.presetId)
                  .firstOrNull
                  ?.vars;
              final names = [
                for (final v in decls ?? const <WizardVar>[])
                  if (v.type == 'dns_servers' && r.varsValues[v.name] == tag)
                    v.name,
              ];
              if (names.isEmpty) return r;
              viaVars.add(r.presetId);
              if (!hit(DnsServerLink('rule', name))) return r;
              return changed(r.copyWith(varsValues: {
                ...r.varsValues,
                for (final n in names) n: to!,
              }));
            case CustomRuleJson():
              final Object? json;
              try {
                json = jsonDecode(r.json);
              } on FormatException {
                return r;
              }
              final places = _jsonLinks(json, tag);
              if (places.isEmpty ||
                  !hit(DnsServerLink('rule', name,
                      need: DnsLinkNeed.resolver))) {
                return r;
              }
              for (final set in places) {
                set(to);
              }
              return changed(r.copyWith(
                  json: const JsonEncoder.withIndent('  ').convert(json)));
          }
        }(),
    ];
    return viaVars;
  }

  void _visitNodes(String tag, String? to, bool disabling,
      bool Function(DnsServerLink) hit) {
    final sub = _sub;
    if (sub == null) return;
    bool uses(NodeSpec node) {
      try {
        return domainResolverServer(
                node.emit(TemplateVars.empty).map['domain_resolver']) ==
            tag;
      } catch (_) {
        return false; // узел, который не эмитится, в конфиг не попадёт
      }
    }

    String? edited(String raw) {
      if (to == null) return null;
      final Object? doc;
      try {
        doc = jsonDecode(raw);
      } on FormatException {
        return null;
      }
      final places = _jsonLinks(doc, tag, onlyResolver: true);
      if (places.isEmpty) return null;
      for (final set in places) {
        set(to);
      }
      return const JsonEncoder.withIndent('  ').convert(doc);
    }

    for (final e in sub.entries) {
      final list = e.list;
      if (disabling && !list.enabled) continue;
      switch (list) {
        case UserServer():
          for (final n in list.nodes.where(uses)) {
            if (!hit(DnsServerLink('node', n.tag,
                need: DnsLinkNeed.resolver))) {
              continue;
            }
            final raw = edited(list.rawBody);
            if (raw != null) {
              _nodeEdits.add(() => sub.updateConnectionAt(
                  sub.entries.indexOf(e), [raw],
                  dialect: list.dialect));
              break;
            }
          }
        case FolderServers():
          for (final (i, m) in list.members.indexed) {
            final n = m.node;
            if (n == null || disabling && !m.enabled || !uses(n)) continue;
            if (!hit(DnsServerLink('node', n.tag,
                need: DnsLinkNeed.resolver))) {
              continue;
            }
            final raw = edited(m.raw);
            if (raw != null) {
              _nodeEdits.add(() => sub.updateMemberAt(
                  sub.entries.indexOf(e), i, raw,
                  dialect: m.dialect));
            }
          }
        case SubscriptionServers():
          break; // узлы подписки называют серверы своей панели
      }
    }
  }

  /// Правила маршрута через [change]; ответ — сколько из них изменилось.
  int updateRules(CustomRule Function(CustomRule) change) {
    var n = 0;
    customRules = [
      for (final r in customRules)
        () {
          final next = change(r);
          if (!identical(next, r)) n++;
          return next;
        }(),
    ];
    if (n > 0) _rulesChanged = true;
    return n;
  }

  static bool _mixinTargetNames(String target) =>
      target == 'dns.final' ||
      RegExp(r'domain_resolver(\.server)?$').hasMatch(target);

  /// Места в JSON, где назван сервер [tag], — функции, которые ставят туда
  /// другой. `server` у объекта с `type` — адрес, а не тег.
  static List<void Function(Object?)> _jsonLinks(Object? v, String tag,
      {bool onlyResolver = false, bool inDns = false}) {
    final out = <void Function(Object?)>[];
    void walk(Object? v, bool dns) {
      if (v is List) {
        for (final x in v) {
          walk(x, false);
        }
      }
      if (v is! Map) return;
      for (final k in v.keys.toList()) {
        final x = v[k];
        if (k == 'domain_resolver' || k == 'default_domain_resolver') {
          if (domainResolverServer(x) == tag) {
            out.add((to) => v[k] = withDomainResolverServer(x, '$to'));
          }
          continue;
        }
        if (!onlyResolver &&
            x == tag &&
            (k == 'final' && dns ||
                k == 'server' &&
                    (v['action'] == 'resolve' ||
                        !v.containsKey('type') &&
                            !v.containsKey('server_port')))) {
          out.add((to) => v[k] = to);
          continue;
        }
        walk(x, k == 'dns');
      }
    }

    walk(v, inDns);
    return out;
  }

  /// Теги, на которые можно перевести [links] сервера [tag].
  List<String> targetsFor(String tag, List<DnsServerLink> links) {
    final needs = {for (final l in links) l.need};
    final bodies = {
      for (final s in servers)
        if (tagOf(s) case final t when t.isNotEmpty) t: bodyOf(s),
    };
    Iterable<String> uses(String t, {String? except}) sync* {
      final b = bodies[t];
      if (b == null) return;
      if (b['type'] == 'group') {
        yield* [
          ...dnsListableTags(b['servers']),
          ...dnsListableTags(b['hosts']),
        ].where((m) => m != except);
      }
      if (domainResolverServer(b['domain_resolver']) case final r?) yield r;
    }

    // Замена сама держится на [tag] — получилась бы ссылка по кругу. Группа,
    // где [tag] — один из членов, годится: он из неё уйдёт.
    bool leansOn(String to) {
      final seen = <String>{to};
      final queue = [...uses(to, except: tag)];
      while (queue.isNotEmpty) {
        final t = queue.removeLast();
        if (t == tag) return true;
        if (seen.add(t)) queue.addAll(uses(t));
      }
      return false;
    }

    return [
      for (final s in servers)
        if (tagOf(s) case final t
            when t.isNotEmpty && t != tag && isOn(s) && bodies[t] != null)
          if (switch (bodies[t]!['type']) {
            'hosts' => !needs.contains(DnsLinkNeed.resolver),
            'fakeip' => !needs.contains(DnsLinkNeed.resolver) &&
                !needs.contains(DnsLinkNeed.hosts),
            'group' => !needs.contains(DnsLinkNeed.hosts) &&
                liveMembers(bodies[t]!, except: tag).isNotEmpty,
            _ => !needs.contains(DnsLinkNeed.hosts),
          })
            if (!leansOn(t)) t,
    ];
  }

  /// Записать изменённое. Ответ — почему не записался узел; тогда не записано
  /// и остальное.
  Future<UiMsg?> save({bool servers = false, bool rules = false}) async {
    for (final edit in _nodeEdits) {
      final err = await edit();
      if (err != null) return err;
    }
    if (_rulesChanged) {
      await SettingsStorage.saveCustomRules(customRules, flush: false);
    }
    if (_mixinsChanged) {
      await SettingsStorage.setMixins(_mixins, flush: false);
    }
    for (final v in _changedVars) {
      await SettingsStorage.setVar(v, _vars[v]!, flush: false);
    }
    await SettingsStorage.saveDnsRecords(
      servers: servers ? this.servers : null,
      rules: rules ? this.rules : null,
    );
    return null;
  }
}
