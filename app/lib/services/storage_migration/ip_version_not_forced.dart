/// Перевод сохранённых значений версии IP (`storage_version` 2 → 3): с этой
/// формы версию IP по умолчанию никто не навязывает — IPv6-адрес туннеля
/// по умолчанию выключен (`ipv6_enabled` false), `dns_strategy` и стратегия общего `resolve` не
/// заданы, а стратегия `resolve` — переменная пресета traffic-processing.
///
/// Раньше обе стратегии ставила галка `ipv6_enabled`, и «выбрано руками» от
/// «поставлено галкой» не отличить, поэтому значение читается по правилу:
///
/// | лежит | становится |
/// |---|---|
/// | `prefer_ipv4` (при любом `ipv6_enabled`) | не задано |
/// | `ipv4_only`, `ipv6_enabled` false или нет ключа | не задано |
/// | `ipv4_only`, `ipv6_enabled` true | остаётся |
/// | `prefer_ipv6`, `ipv6_only` | остаются |
/// | `ipv6_enabled` = false | ключ снимается (совпадает с умолчанием false) |
///
/// Правило применяется к `dns_strategy` и к корневой `resolve_strategy`
/// порознь, со значением `ipv6_enabled` до его снятия. Уцелевшая корневая
/// `resolve_strategy` переезжает в `vars` записи пресета traffic-processing
/// (своё значение записи сильнее); записи нет — значение снимается. Корневой
/// ключ снимается всегда.
///
/// Решается версией документа: документ формы 3 сюда не подаётся.
library;

import '../settings_storage_keys.dart' show kRulesKey;

/// `storage_version`, с которой версия IP хранится по этому правилу.
const int kIpVersionNotForcedStorageVersion = 3;

/// Id пресета, которому принадлежит стратегия общего `resolve`.
const String kTrafficProcessingPresetId = 'traffic-processing';

const String _kVars = 'vars';
const String _kDnsStrategy = 'dns_strategy';
const String _kResolveStrategy = 'resolve_strategy';
const String _kIpv6Enabled = 'ipv6_enabled';

/// Значение стратегии [value] по правилу версии IP при значении галки
/// [ipv6Enabled] (как лежало: `true` / `false` / нет ключа). Пусто — «не
/// задано».
String translateIpStrategy(String value, Object? ipv6Enabled) {
  final on = ipv6Enabled == true || ipv6Enabled == 'true';
  if (value == 'prefer_ipv4') return '';
  if (value == 'ipv4_only' && !on) return '';
  return value;
}

/// Запись пресета traffic-processing в списке правил [rules] (первая) или
/// null.
Map<String, dynamic>? trafficProcessingRecord(Object? rules) {
  if (rules is! List) return null;
  for (final r in rules) {
    if (r is Map<String, dynamic> &&
        r['kind'] == 'preset' &&
        r['ref'] == kTrafficProcessingPresetId) {
      return r;
    }
  }
  return null;
}

/// Переносит стратегию [value] в `vars` записи traffic-processing списка
/// [rules]. Своё значение записи сильнее. Возвращает строку отчёта.
String moveResolveStrategyToPreset(Object? rules, String value) {
  final rec = trafficProcessingRecord(rules);
  if (rec == null) {
    return 'resolve_strategy "$value" dropped: no $kTrafficProcessingPresetId '
        'record';
  }
  final vars = rec[_kVars];
  final own = vars is Map ? vars[_kResolveStrategy] : null;
  if (own is String && own.isNotEmpty) {
    return 'resolve_strategy "$value" dropped: '
        '$kTrafficProcessingPresetId has its own "$own"';
  }
  rec[_kVars] = <String, dynamic>{
    if (vars is Map) ...vars.cast<String, dynamic>(),
    _kResolveStrategy: value,
  };
  return 'resolve_strategy "$value" moved to $kTrafficProcessingPresetId';
}

/// Переводит документ [doc] формы 1.0 (`vars`, `rules[]`) на месте. Строки
/// отчёта (старое → новое) — в [info]. Возвращает, изменилось ли что-то.
bool migrateIpVersionNotForced(Map<String, dynamic> doc, List<String> info) {
  final rawVars = doc[_kVars];
  if (rawVars is! Map) return false;
  final vars = rawVars is Map<String, dynamic>
      ? rawVars
      : Map<String, dynamic>.from(rawVars);
  var changed = false;
  final ipv6 = vars[_kIpv6Enabled];

  final dns = vars[_kDnsStrategy];
  if (dns is String && dns.isNotEmpty) {
    final next = translateIpStrategy(dns, ipv6);
    if (next != dns) {
      // Умолчание шаблона — «не задано»: ключ снимается.
      vars.remove(_kDnsStrategy);
      info.add('ip version: dns_strategy "$dns" -> not set');
      changed = true;
    }
  }

  if (vars.containsKey(_kResolveStrategy)) {
    final raw = vars.remove(_kResolveStrategy);
    changed = true;
    final old = raw is String ? raw : '';
    final next = translateIpStrategy(old, ipv6);
    if (next.isEmpty) {
      info.add('ip version: resolve_strategy "$old" -> not set');
    } else {
      info.add('ip version: ${moveResolveStrategyToPreset(doc[kRulesKey], next)}');
    }
  }

  if (ipv6 == false || ipv6 == 'false') {
    vars.remove(_kIpv6Enabled);
    info.add('ip version: ipv6_enabled "false" -> default (true)');
    changed = true;
  }
  doc[_kVars] = vars;
  return changed;
}

/// Корневая `resolve_strategy` файла LX Backup (терпимая форма чтения,
/// контракт 1.1.220): снимается из `vars` разобранного файла [decoded] на
/// месте; значение по правилу версии IP — с `ipv6_enabled` ФАЙЛА — уходит в
/// `vars` записи traffic-processing его `rules[]`, если у записи своего нет.
/// Возвращает null — корневого имени нет; иначе строку отчёта.
/// `dns_strategy` и `ipv6_enabled` файла не переводятся: значения в файле
/// явные.
String? liftBackupRootResolveStrategy(Map<String, dynamic> decoded) {
  final rawVars = decoded[_kVars];
  if (rawVars is! Map || !rawVars.containsKey(_kResolveStrategy)) return null;
  final vars = Map<String, dynamic>.from(rawVars)..remove(_kResolveStrategy);
  decoded[_kVars] = vars;
  final raw = rawVars[_kResolveStrategy];
  final old = raw is String ? raw.trim() : '';
  final next = translateIpStrategy(old, rawVars[_kIpv6Enabled]);
  if (next.isEmpty) return 'resolve_strategy "$old" read as not set';
  return moveResolveStrategyToPreset(decoded[kRulesKey], next);
}
