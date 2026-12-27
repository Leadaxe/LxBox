import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import '../vpn/cc_channel.dart';
import 'builder/rule_origins.dart';
import 'config_dirty_check.dart';
import 'settings_storage.dart';

/// §771 — счёт одного правила с последнего старта ядра.
class RuleHits {
  const RuleHits({
    required this.route,
    this.dns,
    this.upload = 0,
    this.download = 0,
  });

  /// Соединения, которые решило правило: сумма его терминальных записей
  /// `route.rules`; нет терминальных — максимум по остальным.
  final int route;

  /// DNS-запросы по DNS-записям правила; `null` — DNS-записей у правила нет.
  final int? dns;

  /// Байты соединений, которым правило выбрало маршрут (закрытые и открытые):
  /// от клиента и к клиенту.
  final int upload;
  final int download;

  int get traffic => upload + download;

  /// Не сработало ни разу: ни соединений, ни DNS-запросов.
  bool get never => route == 0 && (dns ?? 0) == 0;
}

/// §771 — почему счётчиков нет.
enum RuleHitsStatus {
  /// Счётчики разложены по правилам.
  ready,

  /// Ядро не отдало финала (старое ядро) или правил вовсе — показывать нечего.
  unsupported,

  /// Ядро крутит не тот конфиг, что сохранён, или карта не сошлась с ответом
  /// ядра: счёт есть, но разложить его по текущим правилам нельзя.
  reconnect,
}

/// §771 — счётчики ядра, разложенные по правилам вкладки Rules.
class RuleHitsSnapshot {
  const RuleHitsSnapshot({
    required this.status,
    this.byRule = const {},
    this.routeFinal,
  });

  const RuleHitsSnapshot.unsupported() : this(status: RuleHitsStatus.unsupported);
  const RuleHitsSnapshot.reconnect() : this(status: RuleHitsStatus.reconnect);

  final RuleHitsStatus status;

  /// id правила → его счёт. Правила без записей в работающем конфиге здесь
  /// нет.
  final Map<String, RuleHits> byRule;

  /// Счёт финала маршрутов (Default traffic).
  final RuleHits? routeFinal;
}

/// §771 — короткая запись счёта: до 10 000 как есть, дальше `12.3K`, `4.5M`.
String compactCount(int n) {
  if (n < 10000) return '$n';
  if (n < 1000000) return '${(n / 1000).toStringAsFixed(n < 100000 ? 1 : 0)}K';
  return '${(n / 1000000).toStringAsFixed(1)}M';
}

/// Глаголы, после которых ядро идёт дальше по списку: соединение на такой
/// записи не останавливается.
const _nonTerminalVerbs = {'sniff', 'resolve', 'route-options'};

/// §771 — сопоставить ответ `GetRules` с картой [origins] работающего конфига.
///
/// Сверка: число записей каждого списка (без финала) и тип и глагол каждой
/// записи должны совпасть с картой, иначе [RuleHitsStatus.reconnect].
RuleHitsSnapshot matchRuleHits(RuleOrigins origins, List<CcRule> rules) {
  final route = [for (final r in rules) if (!r.isDNS) r];
  final dns = [for (final r in rules) if (r.isDNS) r];
  final routeFinal = route.where((r) => r.isFinal).firstOrNull;
  if (routeFinal == null) return const RuleHitsSnapshot.unsupported();

  List<CcRule>? ordered(List<CcRule> list, List<RuleOrigin> expected) {
    final body = [for (final r in list) if (!r.isFinal) r]
      ..sort((a, b) => a.index.compareTo(b.index));
    if (body.length != expected.length) return null;
    for (var i = 0; i < body.length; i++) {
      final r = body[i];
      if (r.index != i ||
          r.verb != expected[i].verb ||
          r.type != expected[i].type) {
        return null;
      }
    }
    return body;
  }

  final routeBody = ordered(route, origins.route);
  final dnsBody = ordered(dns, origins.dns);
  if (routeBody == null || dnsBody == null) {
    return const RuleHitsSnapshot.reconnect();
  }

  final terminal = <String, int>{};
  final nonTerminalMax = <String, int>{};
  final hasTerminal = <String>{};
  final owners = <String>{};
  final up = <String, int>{};
  final down = <String, int>{};
  for (var i = 0; i < routeBody.length; i++) {
    final owner = origins.route[i].owner;
    if (owner == null) continue;
    owners.add(owner);
    up[owner] = (up[owner] ?? 0) + routeBody[i].upload;
    down[owner] = (down[owner] ?? 0) + routeBody[i].download;
    final n = routeBody[i].matchCount;
    if (_nonTerminalVerbs.contains(origins.route[i].verb)) {
      final prev = nonTerminalMax[owner] ?? 0;
      if (n > prev) nonTerminalMax[owner] = n;
    } else {
      hasTerminal.add(owner);
      terminal[owner] = (terminal[owner] ?? 0) + n;
    }
  }
  final dnsByOwner = <String, int>{};
  for (var i = 0; i < dnsBody.length; i++) {
    final owner = origins.dns[i].owner;
    if (owner == null) continue;
    owners.add(owner);
    dnsByOwner[owner] = (dnsByOwner[owner] ?? 0) + dnsBody[i].matchCount;
  }
  return RuleHitsSnapshot(
    status: RuleHitsStatus.ready,
    byRule: {
      for (final o in owners)
        o: RuleHits(
          route: hasTerminal.contains(o)
              ? terminal[o] ?? 0
              : nonTerminalMax[o] ?? 0,
          dns: dnsByOwner[o],
          upload: up[o] ?? 0,
          download: down[o] ?? 0,
        ),
    },
    routeFinal: RuleHits(
      route: routeFinal.matchCount,
      upload: routeFinal.upload,
      download: routeFinal.download,
    ),
  );
}

/// §771 — отпечаток правил конфига: sha256 канонической формы (ключи
/// отсортированы) пары `[route.rules, dns.rules]`. Не текст всего файла:
/// нативная запись конфига перекодирует JSON (снимает `clash_api`), и хеш
/// текста с собранным не сошёлся бы.
String rulesFingerprint(Map<String, dynamic> config) {
  Object? canon(Object? v) => switch (v) {
        final Map m => {
            for (final k in (m.keys.map((e) => '$e').toList()..sort()))
              k: canon(m[k]),
          },
        final List l => [for (final e in l) canon(e)],
        _ => v,
      };
  List<dynamic> rules(String section) {
    final s = config[section];
    final r = s is Map ? s['rules'] : null;
    return r is List ? r : const [];
  }

  return sha256
      .convert(utf8.encode(jsonEncode(canon([rules('route'), rules('dns')]))))
      .toString();
}

/// §771 — карта происхождения правил рядом с конфигом ядра: по отпечатку
/// правил ([rulesFingerprint]), последние [keep] сборок (сборка для
/// просмотра без сохранения не затирает карту сохранённого конфига).
class RuleOriginsStore {
  RuleOriginsStore._();

  static const fileName = 'rule_origins.json';
  static const keep = 4;


  static Future<File> _file() async =>
      File('${(await ConfigDirtyCheck.configDir()).path}/$fileName');

  static Future<List<Map<String, dynamic>>> _read(File f) async {
    try {
      if (!await f.exists()) return [];
      final j = jsonDecode(await f.readAsString());
      final builds = j is Map ? j['builds'] : null;
      return [
        if (builds is List)
          for (final b in builds)
            if (b is Map) Map<String, dynamic>.from(b),
      ];
    } catch (_) {
      return [];
    }
  }

  /// Записать карту для собранного [config]. Сбой записи не валит сборку:
  /// счётчиков просто не будет.
  static Future<void> save(
      Map<String, dynamic> config, RuleOrigins origins) async {
    if (SettingsStorage.inDraft) {
      SettingsStorage.afterCommit(() => unawaited(save(config, origins)));
      return;
    }
    try {
      final f = await _file();
      final sha = rulesFingerprint(config);
      final builds = [
        {'sha': sha, 'origins': origins.toJson()},
        for (final b in await _read(f))
          if (b['sha'] != sha) b,
      ].take(keep).toList();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode({'builds': builds}), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  /// Карта для сохранённого конфига [savedText]; `null` — карты для него нет
  /// (собран до появления карты или правлен руками).
  static Future<RuleOrigins?> loadFor(String savedText) async {
    final String sha;
    try {
      sha = await Isolate.run(() => rulesFingerprint(
          Map<String, dynamic>.from(jsonDecode(savedText) as Map)));
    } catch (_) {
      return null;
    }
    for (final b in await _read(await _file())) {
      if (b['sha'] == sha && b['origins'] is Map) {
        return RuleOrigins.fromJson(
            Map<String, dynamic>.from(b['origins'] as Map));
      }
    }
    return null;
  }
}
