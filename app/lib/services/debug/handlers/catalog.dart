import '../../../models/parser_config.dart';
import '../../rule_target_facts.dart';
import '../../settings_storage.dart';
import '../../template_loader.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';

/// `GET /catalog/{vars|presets|dns_servers}` — что вообще бывает в настройках:
/// имена, допустимые значения и умолчания шаблона; `rule_targets` — куда
/// можно направить правило и DNS-сервер сейчас ([RuleTargetFacts]).
Future<DebugResponse> catalogHandler(DebugRequest req, DebugContext ctx) async {
  if (req.method != 'GET') {
    throw BadRequest('catalog requires GET, got ${req.method}');
  }
  final t = await TemplateLoader.load();
  final List<Map<String, Object?>> items;
  switch (req.path) {
    case '/catalog/vars':
      final stored = await SettingsStorage.getAllVars();
      items = [
        for (final v in t.vars)
          if (v.name.isNotEmpty)
            {
              ..._var(v),
              // Секрет — только с reveal, как в /state/storage.
              'value': v.type == 'secret' && !req.qBool('reveal')
                  ? (stored[v.name] ?? '').isNotEmpty ? '(set)' : ''
                  : stored[v.name] ?? v.defaultValue,
            },
      ];
    case '/catalog/presets':
      items = [
        for (final p in t.selectableRules)
          {
            'preset_id': p.presetId,
            'title': p.label,
            if (p.description.isNotEmpty) 'description': p.description,
            'default_enabled': p.defaultEnabled,
            if (p.locked) 'locked': true,
            if (p.vars.isNotEmpty) 'vars': [for (final v in p.vars) _var(v)],
          },
      ];
    case '/catalog/dns_servers':
      items = [
        for (final s in t.dnsOptionsModel.servers)
          {
            'tag': s.tag,
            if (s.description.isNotEmpty) 'description': s.description,
            'default_enabled': s.enabled,
            if (s.vars.isNotEmpty) 'vars': [for (final v in s.vars) _var(v)],
          },
      ];
    case '/catalog/rule_targets':
      final entries = ctx.requireSub().entries;
      final lists = [for (final e in entries) e.list];
      final titles = {for (final e in entries) e.id: e.displayName};
      items = (await RuleTargetFacts.load(lists))
          .all(lists, titleOf: (l) => titles[l.id] ?? '');
    default:
      throw NotFound('catalog: ${req.path}; vars, presets, dns_servers, '
          'rule_targets');
  }
  final q = (req.q('q') ?? '').trim().toLowerCase();
  return JsonResponse({
    'items': [
      for (final i in items)
        if (q.isEmpty || '$i'.toLowerCase().contains(q)) i,
    ],
  });
}

Map<String, Object?> _var(WizardVar v) => {
      'name': v.name,
      'type': v.type,
      if (v.type != 'secret') 'default': v.defaultValue,
      if (v.isRef) 'ref': v.ref,
      if (v.options.isNotEmpty)
        'options': [
          for (final o in v.options)
            {'value': o.value, if (o.title != o.value) 'title': o.title},
        ],
      if (v.optionsOpen) 'other_values_allowed': true,
      if (v.title.isNotEmpty) 'title': v.title,
      if (v.tooltip.isNotEmpty) 'tooltip': v.tooltip,
    };
