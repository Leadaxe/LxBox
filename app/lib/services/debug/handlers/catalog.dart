import '../../../models/parser_config.dart';
import '../../settings_storage.dart';
import '../../template_loader.dart';
import '../../usage_region.dart';
import '../context.dart';
import '../contract/errors.dart';
import '../transport/request.dart';
import '../transport/response.dart';

/// `GET /catalog/{vars|presets|dns_servers}` — что вообще бывает в настройках:
/// имена, допустимые значения и умолчания шаблона.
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
      final region = await UsageRegion.effective();
      items = [
        for (final p in t.selectableRules)
          {
            'preset_id': p.presetId,
            'title': p.label,
            if (p.description.isNotEmpty) 'description': p.description,
            'default_enabled': p.enabledByDefaultIn(region),
            if (p.defaultRegions.isNotEmpty)
              'default_regions': p.defaultRegions,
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
    default:
      throw NotFound('catalog: ${req.path}; vars, presets, dns_servers');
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
